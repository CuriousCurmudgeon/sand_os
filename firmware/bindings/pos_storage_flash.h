/*
 * The PebbleOS side of pos_storage, kept apart from AtomVM's headers
 * (both define list_* helpers).
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _POS_STORAGE_FLASH_H_
#define _POS_STORAGE_FLASH_H_

#include <stdbool.h>
#include <stddef.h>

#define POS_STORAGE_KEY_MAX 127
#define POS_STORAGE_VAL_MAX 2046

/** Mount the filesystem and open the settings file. 0 or a negative errno. */
int pos_storage_flash_open(void);
bool pos_storage_flash_is_open(void);

/** Value length, or a negative errno (-ENOENT if absent). */
int pos_storage_flash_len(const void *key, size_t key_len);
int pos_storage_flash_get(const void *key, size_t key_len, void *val, size_t val_len);
int pos_storage_flash_put(const void *key, size_t key_len, const void *val, size_t val_len);
int pos_storage_flash_delete(const void *key, size_t key_len);

/** Calls cb for every live key; the key buffer is only valid during the call. */
void pos_storage_flash_each_key(void (*cb)(const void *key, size_t key_len, void *ctx), void *ctx);

#endif
