/*
 * Back to the previous build when this one keeps crashing.
 *
 * The bootloader counts crashes, and the 4th in a row starts the recovery
 * firmware, which erases both slots. An install leaves the previous build in
 * the other slot, so at the boot after the 3rd this one steps back.
 *
 * It sets the priority in its own image header to 0: the bootloader starts the
 * valid slot with the higher one. That only clears bits, so it needs no erase,
 * and this build stays valid: should the bootloader not take the other, it
 * still has this one. A build with priority 0 is one that gave up, and is not
 * gone back to. So when the previous one crashes as well, the recovery
 * firmware starts after all.
 *
 * It cannot help a build that crashes before main(), or that hangs so that only
 * the hardware watchdog ends it: the bootloader does not count that.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "fallback.h"

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <pbl/board/partitions.h>
#include <pbl/drivers/flash.h>
#include <pbl/kernel/time.h>
#include <pbl/kernel/work.h>

#include "boot_bits.h"
#include "crash.h"

#define HEADER_MAGIC 0x96F3B83Du
#define CODE_OFFSET 4096u
// Where the slots are mapped to run.
#ifdef CONFIG_SANDOS_PBLBOOT
#define CODE_BASE(slot) (CONFIG_FLASH_BASE + s_slots[slot].offset + CODE_OFFSET)
#else
#define CODE_BASE(slot) (((slot) == 0 ? 0x12020000u : 0x12320000u) + CODE_OFFSET)
#endif

// The image header, as PebbleOS's pebble/tools/pblboot.py writes it.
struct __attribute__((packed)) header
{
    uint32_t magic;
    uint32_t header_length;
    uint64_t priority;
    uint32_t start;
    uint32_t length;
    uint32_t crc;
};

// The rest of the header's page is erased flash. A build that gives up leaves its name there.
#define NAME_OFFSET 32u
#define NAME_SIZE 48u

static const struct
{
    uint32_t offset;
    uint32_t size;
} s_slots[2] = {
    { PART_FIRMWARE_SLOT_0_OFFSET, PART_FIRMWARE_SLOT_0_SIZE },
    { PART_FIRMWARE_SLOT_1_OFFSET, PART_FIRMWARE_SLOT_1_SIZE },
};

static bool read_header(int slot, struct header *h)
{
    return pbl_flash_read(FLASH, s_slots[slot].offset, h, sizeof(*h)) == 0 && h->magic == HEADER_MAGIC
        && h->header_length == sizeof(*h);
}

static int running_slot(void)
{
#ifdef CONFIG_SANDOS_PBLBOOT
    return CONFIG_FIRMWARE_SLOT;
#else
    // The emulator runs neither: it plays the one the bootloader would start.
    struct header h[2];
    return read_header(1, &h[1]) && (!read_header(0, &h[0]) || h[1].priority > h[0].priority);
#endif
}

// What the bootloader checks, and that the image is one for that slot.
static bool can_start(int slot)
{
    struct header h;
    uint32_t crc;
    uint32_t vectors[2];
    if (!read_header(slot, &h) || h.priority == 0 || h.start != CODE_OFFSET || h.length <= sizeof(vectors)
        || h.length > s_slots[slot].size - CODE_OFFSET) {
        return false;
    }
    if (pbl_flash_read(FLASH, s_slots[slot].offset + h.start, vectors, sizeof(vectors)) != 0
        || !(vectors[1] & 1) || vectors[1] < CODE_BASE(slot) || vectors[1] >= CODE_BASE(slot) + h.length) {
        return false;
    }
    return pbl_flash_crc32(FLASH, s_slots[slot].offset + h.start, h.length, &crc) == 0 && crc == h.crc;
}

static bool give_up(int slot)
{
    struct header h;
    if (!read_header(slot, &h)) {
        return false;
    }
    char name[NAME_SIZE] = { 0 };
    strncpy(name, sandos_build(), sizeof(name) - 1);
    (void) pbl_flash_write(FLASH, s_slots[slot].offset + NAME_OFFSET, name, sizeof(name));
    const uint64_t none = 0;
    (void) pbl_flash_write(FLASH, s_slots[slot].offset + offsetof(struct header, priority), &none, sizeof(none));
    return read_header(slot, &h) && h.priority == 0;
}

const char *sandos_fallback_from(void)
{
    static char name[NAME_SIZE];
    int other = !running_slot();
    struct header h;
    if (!read_header(other, &h) || h.priority != 0
        || pbl_flash_read(FLASH, s_slots[other].offset + NAME_OFFSET, name, sizeof(name)) != 0) {
        return NULL;
    }
    name[NAME_SIZE - 1] = '\0';
    for (const char *c = name; *c != '\0'; c++) {
        if (*c < ' ' || *c > '~') {
            return NULL;
        }
    }
    return name[0] == '\0' ? NULL : name;
}

#if CONFIG_SANDOS_TEST_CRASH_S > 0
static void test_crash(struct pbl_work *work)
{
    (void) work;
    printf("sandos: crashing, as built for\n");
    abort();
}

static PBL_DELAYED_WORK_DEFINE(s_test_crash, test_crash);
#endif

void sandos_fallback_boot(void)
{
    int slot = running_slot();
#if CONFIG_SANDOS_TEST_CRASH_S > 0
#ifndef CONFIG_SANDOS_PBLBOOT
    // The emulator has one firmware for both slots. The one gone back to works.
    if (!sandos_fallback_from())
#endif
    pbl_delayed_work_reschedule(&pbl_sys_workq, &s_test_crash, PBL_MSEC(CONFIG_SANDOS_TEST_CRASH_S * 1000));
#endif
    if ((sandos_boot_bits_at_boot() & SANDOS_BOOT_BIT_STRIKES_MASK) != SANDOS_BOOT_BIT_STRIKES_MASK) {
        return;
    }
    if (!can_start(!slot)) {
        printf("sandos: crashed 3 times, and there is no other build to go back to\n");
        return;
    }
    if (!give_up(slot)) {
        printf("sandos: crashed 3 times, but cannot go back to the other build\n");
        return;
    }
    printf("sandos: crashed 3 times: going back to the build in slot %d\n", !slot);
    sandos_crash_hand_over();
    sandos_boot_bits_clear_strikes();
    sandos_boot_bits_reboot(false);
}
