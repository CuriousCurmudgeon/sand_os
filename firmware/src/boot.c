/*
 * Boot steps shared by main.c and test_runner.c.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "boot.h"

#include <stdio.h>
#include <time.h>

#include <pbl/kernel/time.h>

#ifdef CONFIG_RTC
#include <pbl/drivers/rtc.h>
#endif
#ifdef CONFIG_CONSOLE_INPUT
#include <pbl/console/console.h>
#endif

void sandos_boot_clock(void)
{
#ifdef CONFIG_RTC
    // The RTC keeps UTC across resets; the kernel's wall clock starts at 0.
    time_t now;
    int ret = pbl_rtc_get_time(RTC, &now);
    if (ret == 0) {
        pbl_realtime_set(now);
    } else {
        printf("sandos: cannot read the RTC (%d)\n", ret);
    }
#endif
}

void sandos_boot_console(void)
{
#ifdef CONFIG_CONSOLE_INPUT
    // Receive on the console: Pebble protocol frames from development
    // tools (and the shell, when enabled).
    pbl_console_enable_prompt();
#endif
}
