/*
 * What crashed the firmware, kept across the reset it ends in.
 *
 * A reset of the SF32LB52 is a power cycle, RAM included: what lasts is the
 * RTC's ten backup registers. Two of them are free, BKP3R and BKP4R (the chip
 * vendor's library calibrates the RC oscillator with them, which neither
 * PebbleOS nor the bootloader does). They are written when the firmware
 * crashes and cleared early at the next boot, so they are 0 while it runs.
 *
 *   word 0: magic (8 bits), kind (3), address a (21)
 *   word 1: check (8 bits), reason (3), address b (21)
 *
 * Addresses are offsets into the image, halved, so they are the same in both
 * firmware slots. The check covers the build too: a crash of another build
 * is dropped, as its addresses would mislead, unless that one handed it over
 * (fallback.c).
 *
 * Not in the registers where stock keeps its reboot reason (BKP5R to BKP8R),
 * nor its core dump partition: stock and the recovery firmware report what
 * they find there to Core Devices, whom our crashes do not concern.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "crash.h"

#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>

#include <pbl/kernel/fatal.h>
#include <pbl/kernel/thread.h>
#include <pbl/task_wdt/task_wdt.h>
#ifdef CONFIG_RESET_CAUSE
#include <pbl/drivers/reset_cause.h>
#endif
#ifdef CONFIG_SANDOS_BOOT_BITS
#include <pbl/drivers/nvmem.h>
#endif

#include "sandos_build.h"

// The code is not at the same offsets in both slots.
#if CONFIG_FIRMWARE_SLOT == 1
#define SLOT "-slot1"
#else
#define SLOT ""
#endif
#if CONFIG_SANDOS_TEST_CRASH_S > 0
#define BUILD SANDOS_BUILD "-crashing" SLOT
#else
#define BUILD SANDOS_BUILD SLOT
#endif
// Instead of the build, in what a build that gives up leaves for the other one.
#define HANDED_OVER "handed over"

#define MAGIC 0xC5U
#define OFFSET_BITS 21U
#define OFFSET_MASK ((1U << OFFSET_BITS) - 1U)

// The first thing in the image.
extern const uint32_t arch_vector_table[];

static struct sandos_crash s_last;
static bool s_saved;
static struct pbl_task_wdt_stall s_stall;

const char *sandos_build(void)
{
    return BUILD;
}

static void words_read(uint32_t words[2])
{
#ifdef CONFIG_SANDOS_BOOT_BITS
    if (pbl_nvmem_device_read(RETAINED, CONFIG_SANDOS_CRASH_OFFSET, 2 * sizeof(uint32_t), words) == 0) {
        return;
    }
#endif
    words[0] = 0;
    words[1] = 0;
}

static void words_write(const uint32_t words[2])
{
#ifdef CONFIG_SANDOS_BOOT_BITS
    (void) pbl_nvmem_device_write(RETAINED, CONFIG_SANDOS_CRASH_OFFSET, 2 * sizeof(uint32_t), words);
#else
    (void) words;
#endif
}

// FNV-1a over the build and both words but for the check itself, folded.
static uint32_t check(const char *build, const uint32_t words[2])
{
    uint32_t h = 2166136261U;
    for (const char *s = build; *s != '\0'; s++) {
        h = (h ^ (uint8_t) *s) * 16777619U;
    }
    h = (h ^ words[0]) * 16777619U;
    h = (h ^ (words[1] & 0x00FFFFFFU)) * 16777619U;
    return (h ^ (h >> 8) ^ (h >> 16) ^ (h >> 24)) & 0xFFU;
}

static uint32_t to_offset(uintptr_t addr)
{
    uintptr_t half = (addr - (uintptr_t) arch_vector_table) >> 1;
    return (addr < (uintptr_t) arch_vector_table || half > OFFSET_MASK) ? 0U : (uint32_t) half;
}

void sandos_crash_boot(void)
{
    uint32_t words[2];
    words_read(words);
    bool ours = (words[0] >> 24) == MAGIC && (words[1] >> 24) == check(BUILD, words);
    bool handed_over = (words[0] >> 24) == MAGIC && (words[1] >> 24) == check(HANDED_OVER, words);
    if (ours || handed_over) {
        s_last = (struct sandos_crash) {
            .handed_over = !ours,
            .kind = (enum sandos_crash_kind) ((words[0] >> OFFSET_BITS) & 7U),
            .reason = (uint8_t) ((words[1] >> OFFSET_BITS) & 7U),
            .a = (words[0] & OFFSET_MASK) << 1,
            .b = (words[1] & OFFSET_MASK) << 1,
        };
    }
    // Only our own: after a power-on they may hold anything.
    if (words[0] != 0U || words[1] != 0U) {
        words_write((const uint32_t[2]) { 0U, 0U });
    }
#ifdef CONFIG_RESET_CAUSE
    pbl_reset_cause_t causes;
    if (pbl_reset_cause_get(RESET_CAUSE, &causes) == 0) {
        (void) pbl_reset_cause_clear(RESET_CAUSE);
        if (s_last.kind == 0 && !s_last.handed_over && (causes & PBL_RESET_CAUSE_WATCHDOG) != 0U) {
            s_last.kind = SANDOS_CRASH_WATCHDOG;
        }
    }
#endif
    printf("sandos: build " BUILD "\n");
    if (s_last.kind != 0 || s_last.handed_over) {
        printf("sandos: %s before: kind %d, reason %d, at 0x%lx, 0x%lx\n", s_last.handed_over ? "the other build crashed" : "crashed",
            (int) s_last.kind,
            s_last.reason, (unsigned long) s_last.a, (unsigned long) s_last.b);
    }
}

bool sandos_crash_last(struct sandos_crash *crash)
{
    *crash = s_last;
    return s_last.kind != 0 || s_last.handed_over;
}

void sandos_crash_hand_over(void)
{
    uint32_t words[2];
    words_read(words);
    if ((words[0] >> 24) != MAGIC || (words[1] >> 24) != check(BUILD, words)) {
        words[0] = MAGIC << 24;
        words[1] = 0;
    }
    words[1] = (words[1] & 0x00FFFFFFU) | (check(HANDED_OVER, words) << 24);
    words_write(words);
}

void sandos_crash_save(enum sandos_crash_kind kind, uint8_t reason, uintptr_t a, uintptr_t b)
{
    if (s_saved) {
        return;
    }
    s_saved = true;
    uint32_t words[2] = {
        (MAGIC << 24) | ((uint32_t) kind << OFFSET_BITS) | to_offset(a),
        ((reason & 7U) << OFFSET_BITS) | to_offset(b),
    };
    words[1] |= check(BUILD, words) << 24;
    words_write(words);
}

// As if it were a return address, which all others are: just past the instruction.
static uintptr_t after(uintptr_t pc)
{
    return pc == 0U ? 0U : pc + 2U;
}

// Whether the instruction before `addr` is a call, which makes `addr` a return address.
static bool follows_call(uintptr_t addr)
{
    if ((addr & 1U) == 0U || to_offset(addr) < 4U) {
        return false;
    }
    const uint16_t *next = (const uint16_t *) (addr & ~(uintptr_t) 1U);
    bool bl = (next[-2] & 0xF800U) == 0xF000U && (next[-1] & 0xD000U) == 0xD000U;
    bool blx = (next[-1] & 0xFF87U) == 0x4780U;
    return bl || blx;
}

// Who called the function `lr` is in, from what is on the stack above `sp`: the
// first return address after `lr` itself, or 0 if that was not kept there. Our
// own frames may hold `lr` too, below its place, so the last one counts.
static uintptr_t caller_of(uintptr_t lr, uintptr_t sp)
{
    const struct pbl_thread *t = pbl_thread_current();
    if (!t) {
        return 0;
    }
    uintptr_t end = (uintptr_t) t->stack + t->stack_size;
    if (sp < (uintptr_t) t->stack || sp >= end) {
        return 0; // An interrupt's.
    }
    bool found = false;
    uintptr_t caller = 0;
    for (const uint32_t *p = (const uint32_t *) (sp & ~(uintptr_t) 3U); (uintptr_t) p < end; p++) {
        if (*p == lr) {
            found = true;
            caller = 0;
        } else if (found && caller == 0U && follows_call(*p)) {
            caller = *p;
        }
    }
    return caller;
}

// Instead of libc's, whose own address is all that would be known.
[[noreturn]] void abort(void)
{
    uintptr_t lr = (uintptr_t) __builtin_return_address(0);
    sandos_crash_save(SANDOS_CRASH_ABORT, 0, lr, caller_of(lr, (uintptr_t) __builtin_frame_address(0)));
    printf("sandos: abort()\n");
    pbl_fatal_error_handler(lr);
}

void sandos_crash_panic(uintptr_t lr)
{
    if (s_stall.active_mask != 0U) {
        sandos_crash_save(SANDOS_CRASH_HANG, 0, after(s_stall.pc), s_stall.lr);
    } else {
        sandos_crash_save(SANDOS_CRASH_PANIC, 0, lr, caller_of(lr, (uintptr_t) __builtin_frame_address(0)));
    }
}

// Called ahead of the fault's log, which may fault itself.
void pbl_fault_fatal_record(const struct pbl_fault_info *info)
{
    sandos_crash_save(SANDOS_CRASH_FAULT, (uint8_t) info->reason, after(info->pc), info->lr);
}

void pbl_task_wdt_stalled(const struct pbl_task_wdt_stall *stall)
{
    s_stall = *stall;
}

void pbl_task_wdt_recovered(void)
{
    s_stall = (struct pbl_task_wdt_stall) { 0 };
}
