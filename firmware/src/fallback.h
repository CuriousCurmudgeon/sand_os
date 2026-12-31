/*
 * Back to the previous build when this one keeps crashing.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _SANDOS_FALLBACK_H_
#define _SANDOS_FALLBACK_H_

/**
 * At boot, after sandos_boot_bits_boot(): if the next crash would start the
 * recovery firmware, have the bootloader start the other slot's build from now
 * on, and reboot. Returns if it need not, or cannot.
 */
void sandos_fallback_boot(void);

/** The build in the other slot that gave up, or NULL. */
const char *sandos_fallback_from(void);

#endif
