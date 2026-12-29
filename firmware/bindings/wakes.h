/*
 * What wakes the CPU from its deepest idle state, and how long each cause
 * keeps it out of it.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#pragma once

#include <stdbool.h>
#include <stdint.h>

// Causes: an interrupt line, a pin of the SoC's GPIO port, or a wake-up source
// of the SoC's always-on block (AON) with no interrupt line pending.
#define WAKES_IRQS 99
#define WAKES_PINS 48
#define WAKES_AON 8
#define WAKES_NUM (WAKES_IRQS + WAKES_PINS + WAKES_AON)

struct wake_cause
{
    uint32_t count;
    // Time from waking up until the deepest state is entered again.
    uint64_t us;
};

// Starts counting. Does nothing without CONFIG_CPU_IDLE.
void wakes_init(void);

// Cause i of WAKES_NUM: interrupt lines first, then pins, then AON
// sources. The counters move
// only while every thread waits, so a thread that does not block reads them
// consistently.
const struct wake_cause *wakes_get(int i);
