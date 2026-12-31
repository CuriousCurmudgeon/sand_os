/*
 * What crashed the firmware, kept across the reset it ends in.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _SANDOS_CRASH_H_
#define _SANDOS_CRASH_H_

#include <stdbool.h>
#include <stdint.h>

/** Kept in 3 bits; 0 is none. */
enum sandos_crash_kind {
    /** A CPU fault: `reason` is an enum pbl_fault_reason, `a` its address, `b` who called. */
    SANDOS_CRASH_FAULT = 1,
    /** pbl_panic() or a failed assertion at `a`. */
    SANDOS_CRASH_PANIC,
    /** abort(), called at `a`. */
    SANDOS_CRASH_ABORT,
    /** A thread the task watchdog looks after hung at `a`. */
    SANDOS_CRASH_HANG,
    /** The VM stopped with an error. */
    SANDOS_CRASH_VM_EXIT,
    /** The hardware watchdog reset the watch: nothing else is known. */
    SANDOS_CRASH_WATCHDOG,
};

struct sandos_crash {
    enum sandos_crash_kind kind;
    uint8_t reason;
    /** Offsets into the firmware image, just past the instruction or call; 0 if unknown. */
    uint32_t a;
    uint32_t b;
    /** It was the other slot's build, which gave up (fallback.h). `kind` may be 0 then. */
    bool handed_over;
};

/** This build: its commit, "-dirty" if there was more, and "-slot1" there. */
const char *sandos_build(void);

/** At boot, before Bluetooth starts: take what the last run left, and clear it. */
void sandos_crash_boot(void);

/** Instead of sandos_crash_boot(): leave what the last run left to the other build. */
void sandos_crash_hand_over(void);

/** What ended the last run. False if it did not crash. */
bool sandos_crash_last(struct sandos_crash *crash);

/**
 * Keep a crash for the next boot. From any context; only the first one counts,
 * what follows is its consequence.
 *
 * @param a, b Addresses of code, 0 if unknown.
 */
void sandos_crash_save(enum sandos_crash_kind kind, uint8_t reason, uintptr_t a, uintptr_t b);

/** For pbl_fatal_error_handler() (boot_bits.c): save a panic at `lr`, or the hang behind it. */
void sandos_crash_panic(uintptr_t lr);

#endif
