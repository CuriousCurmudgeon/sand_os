/*
 * The hardware revision, serial number and colour of the watch, and its
 * recovery firmware's version. The factory's data is only ever read.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "board_info.h"

#include <string.h>

#include <pbl/board/partitions.h>
#include <pbl/drivers/flash.h>
#include <pbl/kernel/compiler.h>
#include <pbl/version.h>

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

uint8_t sandos_watch_color(void)
{
#ifdef PART_MFG_INFO_OFFSET
    // The start of MfgData, pebble/apps/common/services/mfg_info/mfg_info.c.
    struct
    {
        uint32_t data_version;
        uint32_t color;
    } info;
    if (pbl_flash_partition_read(PART_MFG_INFO, 0U, &info, sizeof(info)) == 0 && info.data_version == 0U
        && info.color <= UINT8_MAX) {
        return (uint8_t) info.color;
    }
#endif
    return 0;
}

bool sandos_recovery_version(struct sandos_fw_version *version)
{
    memset(version, 0, sizeof(*version));
#ifdef CONFIG_SANDOS_PBLBOOT
    // FirmwareHeader, pebble/include/pebble/system/firmware_storage.h.
    struct PBL_PACKED
    {
        uint32_t magic;
        uint32_t header_length;
        uint64_t timestamp;
        uint32_t start;
        uint32_t length;
        uint32_t crc;
    } header;
    // FirmwareMetadata, pebble/include/pebble/system/firmware_metadata.h: the
    // last bytes of an image.
    struct PBL_PACKED
    {
        uint32_t timestamp;
        char tag[32];
        char commit[8];
        uint8_t flags;
        uint8_t hw_platform;
        uint8_t version;
    } meta;
    if (pbl_flash_partition_read(PART_SAFE_FIRMWARE, 0U, &header, sizeof(header)) != 0
        || header.magic != 0x96f3b83dU || header.header_length != sizeof(header)
        || header.start > PART_SAFE_FIRMWARE_SIZE || header.length < sizeof(meta)
        || header.length > PART_SAFE_FIRMWARE_SIZE - header.start
        || pbl_flash_partition_read(PART_SAFE_FIRMWARE, header.start + header.length - sizeof(meta), &meta,
               sizeof(meta)) != 0
        || meta.version != 1U) {
        return false;
    }
    version->timestamp = meta.timestamp;
    memcpy(version->tag, meta.tag, sizeof(meta.tag));
    memcpy(version->commit, meta.commit, sizeof(meta.commit));
#else
    // No bootloader, so no recovery firmware: ours, as PebbleOS does, or the
    // phone app takes the watch for a broken one.
    version->timestamp = PBL_VERSION_TIMESTAMP;
    strncpy(version->tag, PBL_VERSION_TAG, sizeof(version->tag) - 1);
    strncpy(version->commit, PBL_VERSION_GIT_SHA, sizeof(version->commit) - 1);
#endif
    return true;
}
