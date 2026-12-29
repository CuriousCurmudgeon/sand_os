/* SPDX-License-Identifier: Apache-2.0 */
#ifndef _SANDOS_BOOT_H_
#define _SANDOS_BOOT_H_

/** Set the kernel's wall clock from the RTC. */
void sandos_boot_clock(void);

/** Start receiving on the console. */
void sandos_boot_console(void);

#endif
