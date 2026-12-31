/*
 * Writes a firmware into the slot that is not running. See sandos_fw_flash.h.
 *
 * The bootloader starts the valid slot with the highest priority, which is in
 * the image header at the start of the slot (docs/hardware.md, The stock
 * bootloader). That first page is kept in RAM and written last.
 *
 * Everything but the erase callback runs on the scheduler thread.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "sandos_fw_flash.h"

#include <errno.h>
#include <stdbool.h>
#include <string.h>

#include <pbl/board/partitions.h>
#include <pbl/crc/crc.h>
#include <pbl/drivers/flash.h>
#include <pbl/util/math.h>

#include "boot_bits.h"

#define HEADER_MAGIC 0x96F3B83Du
#define CODE_OFFSET 4096u

#if defined(CONFIG_SANDOS_PBLBOOT) && CONFIG_FIRMWARE_SLOT == 1
#define DEST_OFFSET PART_FIRMWARE_SLOT_0_OFFSET
#define DEST_SIZE PART_FIRMWARE_SLOT_0_SIZE
#else
#define DEST_OFFSET PART_FIRMWARE_SLOT_1_OFFSET
#define DEST_SIZE PART_FIRMWARE_SLOT_1_SIZE
#endif

// Where an image for that slot is linked to run.
#ifdef CONFIG_SANDOS_PBLBOOT
#define DEST_CODE (CONFIG_FLASH_BASE + DEST_OFFSET + CODE_OFFSET)
#else
// The emulator only stores it, elsewhere: it takes the watch's for slot 1.
#define DEST_CODE (0x12320000u + CODE_OFFSET)
#endif

#ifdef CONFIG_SANDOS_PBLBOOT
static_assert(DEST_OFFSET + DEST_SIZE <= CONFIG_FLASH_OFFSET || DEST_OFFSET >= CONFIG_FLASH_OFFSET + CONFIG_FW_FLASH_SIZE,
    "never the running slot");
#endif

// The image header, as PebbleOS's pebble/tools/pblboot.py writes it.
struct __attribute__((packed)) header
{
    uint32_t magic;
    uint32_t header_length;
    uint64_t priority;
    uint32_t start;
    uint32_t length;
    uint32_t crc;
};

static struct
{
    enum sandos_fw_object object;
    uint32_t base;
    size_t size;
    size_t got;
    uint32_t erased_to;
    bool receiving;
    struct pbl_crc32_legacy crc;
} s_rx;

static sandos_fw_erased_t s_erased;
static bool s_erasing;
// The firmware's first page, and whether the rest is in flash and good.
static uint8_t s_head[PAGE_SIZE_BYTES];
static bool s_ready;

static void erased_cb(int status, void *arg)
{
    (void) arg;
    s_erased(status);
}

int sandos_fw_flash_begin(enum sandos_fw_object object, size_t size, sandos_fw_erased_t erased)
{
    if (s_erasing) {
        return -EBUSY;
    }
    s_rx.receiving = false;
    uint32_t base = DEST_OFFSET;
    size_t max = DEST_SIZE;
    if (object == SANDOS_FW_FIRMWARE) {
        s_ready = false;
    } else {
        // Ours does not use them; stock looks in both banks.
        base = PART_SYSTEM_RESOURCES_BANK_0_OFFSET;
        max = PART_SYSTEM_RESOURCES_BANK_0_SIZE;
    }
    if (size == 0 || size > max) {
        return -EFBIG;
    }
    s_rx.object = object;
    s_rx.base = base;
    s_rx.size = size;
    s_rx.got = 0;
    s_rx.erased_to = 0;
    pbl_crc32_legacy_init(&s_rx.crc);
    s_rx.receiving = true;
    s_erased = erased;
    return 0;
}

// A sector at a time: an erase holds up any other, such as the filesystem's.
int sandos_fw_flash_erase_next(int status)
{
    s_erasing = false;
    if (!s_rx.receiving) {
        return -ECANCELED;
    }
    if (status < 0) {
        return status;
    }
    if (s_rx.erased_to >= s_rx.size) {
        return 0;
    }
    s_erasing = true;
    int ret = pbl_flash_erase_async(FLASH, s_rx.base + s_rx.erased_to, SECTOR_SIZE_BYTES, erased_cb, NULL);
    if (ret < 0) {
        s_erasing = false;
        return ret;
    }
    s_rx.erased_to += SECTOR_SIZE_BYTES;
    return 1;
}

int sandos_fw_flash_write(const void *data, size_t len)
{
    if (!s_rx.receiving || s_erasing || s_rx.erased_to < s_rx.size || len > s_rx.size - s_rx.got) {
        return -EINVAL;
    }
    pbl_crc32_legacy_update(&s_rx.crc, data, len);
    const uint8_t *from = data;
    if (s_rx.object == SANDOS_FW_FIRMWARE && s_rx.got < sizeof(s_head)) {
        size_t n = PBL_MIN(len, sizeof(s_head) - s_rx.got);
        memcpy(s_head + s_rx.got, from, n);
        s_rx.got += n;
        from += n;
        len -= n;
    }
    if (len == 0) {
        return 0;
    }
    int ret = pbl_flash_write(FLASH, s_rx.base + s_rx.got, from, len);
    if (ret < 0) {
        return ret;
    }
    s_rx.got += len;
    return 0;
}

static int check_firmware(void)
{
    struct header h;
    memcpy(&h, s_head, sizeof(h));
    if (s_rx.size <= CODE_OFFSET + 8 || h.magic != HEADER_MAGIC || h.header_length != sizeof(h)
        || h.start != CODE_OFFSET || h.length != s_rx.size - CODE_OFFSET) {
        return -ENOEXEC;
    }
    uint32_t crc;
    int ret = pbl_flash_crc32(FLASH, s_rx.base + h.start, h.length, &crc);
    if (ret < 0) {
        return ret;
    }
    if (crc != h.crc) {
        return -EILSEQ;
    }
    uint32_t vectors[2];
    ret = pbl_flash_read(FLASH, s_rx.base + h.start, vectors, sizeof(vectors));
    if (ret < 0) {
        return ret;
    }
    if (!(vectors[1] & 1) || vectors[1] < DEST_CODE || vectors[1] >= DEST_CODE + h.length) {
        return -ENOEXEC; // for the other slot, or for another watch
    }
#ifdef CONFIG_SANDOS_PBLBOOT
    // Whoever installs an older build wants that one to start.
    struct header running;
    ret = pbl_flash_read(FLASH, CONFIG_FLASH_OFFSET, &running, sizeof(running));
    if (ret < 0) {
        return ret;
    }
    if (running.magic == HEADER_MAGIC && h.priority <= running.priority) {
        h.priority = running.priority + 1;
        memcpy(s_head, &h, sizeof(h));
    }
#endif
    s_ready = true;
    return 0;
}

int sandos_fw_flash_commit(uint32_t crc)
{
    if (!s_rx.receiving || s_rx.got != s_rx.size) {
        return -EINVAL;
    }
    s_rx.receiving = false;
    if (pbl_crc32_legacy_finish(&s_rx.crc) != crc) {
        return -EILSEQ;
    }
    if (s_rx.object == SANDOS_FW_FIRMWARE) {
        return check_firmware();
    }
    uint32_t in_flash;
    int ret = pbl_flash_crc32_legacy(FLASH, s_rx.base, s_rx.size, &in_flash);
    return ret < 0 ? ret : in_flash == crc ? 0 : -EILSEQ;
}

int sandos_fw_flash_finish(void)
{
    if (!s_ready) {
        return -EINVAL;
    }
    s_ready = false;
    int ret = pbl_flash_write(FLASH, DEST_OFFSET, s_head, sizeof(s_head));
    if (ret < 0) {
        return ret;
    }
    uint8_t back[sizeof(s_head)];
    ret = pbl_flash_read(FLASH, DEST_OFFSET, back, sizeof(back));
    if (ret < 0) {
        return ret;
    }
    if (memcmp(back, s_head, sizeof(back)) != 0) {
        return -EIO;
    }
    // Those of the firmware that runs now are not the new one's.
    sandos_boot_bits_clear_strikes();
    return 0;
}

void sandos_fw_flash_abort(void)
{
    s_rx.receiving = false;
    s_ready = false;
}
