/* SPDX-License-Identifier: Apache-2.0 */
#ifndef _POS_BOOT_H_
#define _POS_BOOT_H_

/** Set the kernel's wall clock from the RTC. */
void pos_boot_clock(void);

/** Start receiving on the console. */
void pos_boot_console(void);

#endif
