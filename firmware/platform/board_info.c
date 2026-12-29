/*
 * The hardware revision and serial number of the watch.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "board_info.h"

#include <string.h>

#include <pbl/drivers/flash.h>

#define PLACEHOLDER_SERIAL "POS000000001"
#define CELL_LEN 32

static_assert(sizeof(PLACEHOLDER_SERIAL) == SANDOS_SERIAL_LEN + 1, "serial length");

uint8_t sandos_hw_platform(void)
{
    // pebble/include/pebble/system/firmware_metadata.h, which is not on an
    // out-of-tree application's include path.
    static const struct
    {
        const char *board;
        uint8_t platform;
    } platforms[] = {
        // Builds Emery: it reports the Emery emulator.
        { "qemu_pebble/m33", 0xF5 },
        { "obelix@dvt", 17 },
        { "obelix@pvt", 18 },
        { "obelix@pvt2", 22 },
    };
    for (size_t i = 0; i < sizeof(platforms) / sizeof(platforms[0]); i++) {
        if (strcmp(platforms[i].board, CONFIG_BOARD_TARGET) == 0) {
            return platforms[i].platform;
        }
    }
    return 0;
}

const char *sandos_serial_number(void)
{
#ifdef CONFIG_FLASH_OTP
    static char serial[CELL_LEN];
    if (serial[0] != '\0') {
        return serial;
    }
    // Only ever read: the cell is one-time programmable.
    char buf[CELL_LEN];
    const struct pbl_flash_otp_cell *cell = pbl_flash_otp_cell_get(FLASH, "serial-number");
    if (cell && pbl_flash_otp_cell_get_size(cell) == CELL_LEN
        && pbl_flash_otp_cell_read(FLASH, cell, buf, CELL_LEN) == 0
        && memchr(buf, '\0', CELL_LEN) && strlen(buf) == SANDOS_SERIAL_LEN) {
        memcpy(serial, buf, CELL_LEN);
        return serial;
    }
#endif
    return PLACEHOLDER_SERIAL;
}
