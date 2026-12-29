/*
 * What this watch is: its hardware revision and serial number, as the phone
 * app expects them.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _SANDOS_BOARD_INFO_H_
#define _SANDOS_BOARD_INFO_H_

#include <stdbool.h>
#include <stdint.h>

/** Characters in a serial number, without a terminator. */
#define SANDOS_SERIAL_LEN 12

/** PebbleOS's FirmwareMetadataPlatform number of the board, 0 if unknown. */
uint8_t sandos_hw_platform(void);

/**
 * The serial number written at the factory, or a placeholder where there is
 * none (the emulator). NUL-terminated, valid for ever.
 */
const char *sandos_serial_number(void);

/**
 * The colour of the case as written at the factory, a WatchInfoColor of
 * pebble/include/pebble/applib/app_watch_info.h. 0 if unknown.
 */
uint8_t sandos_watch_color(void);

struct sandos_fw_version
{
    uint32_t timestamp;
    char tag[33]; // NUL-terminated
    char commit[9]; // NUL-terminated
};

/** The version of the recovery firmware (PRF). false if there is none. */
bool sandos_recovery_version(struct sandos_fw_version *version);

#endif
