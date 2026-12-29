/*
 * The PebbleOS side of sandos_storage, kept apart from AtomVM's headers
 * (both define list_* helpers).
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _SANDOS_STORAGE_FLASH_H_
#define _SANDOS_STORAGE_FLASH_H_

#include <stdbool.h>
#include <stddef.h>

#define SANDOS_STORAGE_KEY_MAX 127
#define SANDOS_STORAGE_VAL_MAX 2046

/** Mount the filesystem and open the settings file. 0 or a negative errno. */
int sandos_storage_flash_open(void);
bool sandos_storage_flash_is_open(void);

/** Value length, or a negative errno (-ENOENT if absent). */
int sandos_storage_flash_len(const void *key, size_t key_len);
int sandos_storage_flash_get(const void *key, size_t key_len, void *val, size_t val_len);
int sandos_storage_flash_put(const void *key, size_t key_len, const void *val, size_t val_len);
int sandos_storage_flash_delete(const void *key, size_t key_len);

/** Calls cb for every live key; the key buffer is only valid during the call. */
void sandos_storage_flash_each_key(void (*cb)(const void *key, size_t key_len, void *ctx), void *ctx);

/* Whole files on PFS (app packs). Paths are absolute, e.g. "/app-foo". */
int sandos_storage_file_write(const char *path, const void *data, size_t len);
/** Size of a file, or a negative errno. */
int sandos_storage_file_size(const char *path);
int sandos_storage_file_read(const char *path, void *buf, size_t len);
int sandos_storage_file_delete(const char *path);

#endif
