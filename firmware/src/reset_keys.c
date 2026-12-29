/*
 * The reset keys: a way out of the firmware that needs neither the VM nor
 * Bluetooth, as in PebbleOS's own firmware (pebble/apps/common/system/reset_keys.c,
 * which our firmware does not include).
 *
 *   Back + Select held 5 s         reboot
 *   Back + Select + Up held 5 s    reboot into the recovery firmware (PRF)
 *
 * It runs in the button ISR and the kernel's tick ISR, below the VM, so it
 * works however wedged Erlang is. It reboots with no orderly shutdown, and is
 * not counted as a firmware failure. 5 s stays well below the PMIC's own
 * long press on Back (~8-11 s), which restarts the watch.
 *
 * Adapted from PebbleOS's:
 * SPDX-FileCopyrightText: 2026 Core Devices LLC
 * SPDX-License-Identifier: Apache-2.0
 */

#include <stdint.h>

#include <pbl/input/input.h>
#include <pbl/kernel/irq.h>
#include <pbl/kernel/timer.h>

#include "boot_bits.h"

#define RESET_KEYS_HOLD_MS 5000U

enum {
    KEY_BACK = 1U << 0,
    KEY_SELECT = 1U << 1,
    KEY_UP = 1U << 2,
};

#define RESET_KEYS (KEY_BACK | KEY_SELECT)

static uint8_t s_held;

// Tick ISR.
static void held(struct pbl_timer *timer)
{
    (void) timer;
    pbl_irq_lock();
    // Up held as well forces PRF.
    sandos_boot_bits_reboot_emergency((s_held & KEY_UP) != 0U);
}

static struct pbl_timer s_timer = PBL_TIMER_INITIALIZER(held);

static uint8_t key_of(uint16_t code)
{
    switch (code) {
        case PBL_INPUT_KEY_BACK:
            return KEY_BACK;
        case PBL_INPUT_KEY_SELECT:
            return KEY_SELECT;
        case PBL_INPUT_KEY_UP:
            return KEY_UP;
        default:
            return 0U;
    }
}

// Button ISR: called for every input event, next to sandos_input's listener.
static void input_cb(const struct pbl_input_event *evt, void *user_data)
{
    (void) user_data;
    if (evt->type != PBL_INPUT_EV_KEY) {
        return;
    }
    uint8_t key = key_of(evt->code);
    if (key == 0U) {
        return;
    }
    if (evt->value) {
        s_held |= key;
    } else {
        s_held &= (uint8_t) ~key;
    }
    if ((s_held & RESET_KEYS) != RESET_KEYS) {
        pbl_timer_stop(&s_timer);
    } else if (!pbl_timer_is_active(&s_timer)) {
        pbl_timer_start(&s_timer, PBL_MSEC(RESET_KEYS_HOLD_MS));
    }
}

PBL_INPUT_CALLBACK_DEFINE(input_cb, nullptr);
