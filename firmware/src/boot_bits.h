/*
 * The handshake with the stock bootloader (pblboot) on PBLBOOT boards.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _SANDOS_BOOT_BITS_H_
#define _SANDOS_BOOT_BITS_H_

#include <stdbool.h>
#include <stdint.h>

/* As pblboot and PebbleOS's firmware (pebble/include/pebble/boot/bootbit.h) number them. */
#define SANDOS_BOOT_BIT_INITIALIZED (1u << 0)
/* How often the firmware crashed, up to 3: the 4th time starts the recovery firmware. */
#define SANDOS_BOOT_BIT_STRIKES_SHIFT 3u
#define SANDOS_BOOT_BIT_STRIKES_MASK (3u << SANDOS_BOOT_BIT_STRIKES_SHIFT)
#define SANDOS_BOOT_BIT_SOFTWARE_FAILURE_OCCURRED (1u << 9)
#define SANDOS_BOOT_BIT_RESET_LOOP_MASK (7u << 11)
#define SANDOS_BOOT_BIT_FW_STABLE (1u << 14)
#define SANDOS_BOOT_BIT_FORCE_PRF (1u << 17)

/** Whether this build has boot bits to talk to (hardware or QEMU). */
bool sandos_boot_bits_supported(void);

/** The boot bits register as it was when the firmware started. */
uint32_t sandos_boot_bits_at_boot(void);

/** The boot bits register now. */
uint32_t sandos_boot_bits(void);

/**
 * At boot, once the kernel is up: clear the bootloader's reset-loop count and
 * set the stable bit after 15 minutes of uptime, as PebbleOS's firmware does.
 * Then the strikes are forgotten too.
 */
void sandos_boot_bits_boot(void);

/** Record a firmware failure, which the bootloader counts towards recovery. */
void sandos_boot_bits_failure(void);

/** Forget the strikes: another firmware starts next. */
void sandos_boot_bits_clear_strikes(void);

/** Reboot. With `recovery`, have the bootloader start the recovery firmware. */
[[noreturn]] void sandos_boot_bits_reboot(bool recovery);

/**
 * Reboot at once, with no orderly shutdown, from any context (ISRs included):
 * the reset keys' back door (src/reset_keys.c). With `recovery`, have the
 * bootloader start the recovery firmware. Not counted as a failure.
 */
[[noreturn]] void sandos_boot_bits_reboot_emergency(bool recovery);

#endif
