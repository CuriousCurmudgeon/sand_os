/*
 * The PebbleOS side of sandos_fw: a firmware on its way into the slot that is
 * not running.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _SANDOS_FW_FLASH_H_
#define _SANDOS_FW_FLASH_H_

#include <stddef.h>
#include <stdint.h>

enum sandos_fw_object
{
    SANDOS_FW_FIRMWARE,
    SANDOS_FW_RESOURCES,
};

/** Called for each erased piece, on a PebbleOS thread. */
typedef void (*sandos_fw_erased_t)(int status);

/**
 * Begin receiving an object of `size` bytes. Its place in flash is then to be
 * erased with sandos_fw_flash_erase_next() before the first write.
 * -EFBIG if it does not fit, -EBUSY while an erase is going on.
 */
int sandos_fw_flash_begin(enum sandos_fw_object object, size_t size, sandos_fw_erased_t erased);

/**
 * The status of the piece that was erased comes back in: starts on the next.
 * 1 when one was started, 0 when there is nothing left to erase.
 */
int sandos_fw_flash_erase_next(int status);

/** The object's next bytes. */
int sandos_fw_flash_write(const void *data, size_t len);

/**
 * All of the object was written: check it, by the CRC of Put Bytes and by
 * what is now in flash. A firmware must have an image header the bootloader
 * takes, and be linked for the slot it is in.
 */
int sandos_fw_flash_commit(uint32_t crc);

/**
 * Make the bootloader start the committed firmware from now on. Until this
 * the slot has no image header, so whatever goes wrong before, the running
 * firmware is the one that starts.
 */
int sandos_fw_flash_finish(void);

/** Forget what was received. */
void sandos_fw_flash_abort(void);

#endif
