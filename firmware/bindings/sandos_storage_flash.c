/*
 * The PebbleOS side of sandos_storage: one settings file on PFS.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "sandos_storage_flash.h"

#include <errno.h>
#include <stdio.h>

#include <pbl/fs/fs.h>
#include <pbl/fs/pfs.h>
#include <pbl/settings/settings.h>

#define FILE_NAME "/sandos-settings"
#define FILE_SPACE (32 * 1024)

static_assert(SANDOS_STORAGE_KEY_MAX == PBL_SETTINGS_KEY_MAX_LEN, "key limit");
static_assert(SANDOS_STORAGE_VAL_MAX == PBL_SETTINGS_VAL_MAX_LEN, "value limit");

static struct pbl_fs_mount s_mount = { .mnt_point = "/", .ops = &pbl_fs_pfs_ops };
static struct pbl_settings_file s_file;
static bool s_open;

int sandos_storage_flash_open(void)
{
    int ret = pbl_fs_mount(&s_mount);
    if (ret < 0) {
        return ret;
    }
    ret = pbl_settings_open(&s_file, FILE_NAME, FILE_SPACE);
    if (ret < 0) {
        return ret;
    }
    s_open = true;
    return 0;
}

bool sandos_storage_flash_is_open(void)
{
    return s_open;
}

int sandos_storage_flash_len(const void *key, size_t key_len)
{
    if (!pbl_settings_exists(&s_file, key, key_len)) {
        return -ENOENT;
    }
    return (int) pbl_settings_get_len(&s_file, key, key_len);
}

int sandos_storage_flash_get(const void *key, size_t key_len, void *val, size_t val_len)
{
    return pbl_settings_get(&s_file, key, key_len, val, val_len);
}

int sandos_storage_flash_put(const void *key, size_t key_len, const void *val, size_t val_len)
{
    return pbl_settings_set(&s_file, key, key_len, val, val_len);
}

int sandos_storage_flash_delete(const void *key, size_t key_len)
{
    int ret = pbl_settings_delete(&s_file, key, key_len);
    return ret == -ENOENT ? 0 : ret;
}

struct each_ctx
{
    void (*cb)(const void *key, size_t key_len, void *ctx);
    void *ctx;
};

static bool each(struct pbl_settings_file *file, struct pbl_settings_record *info, void *context)
{
    struct each_ctx *e = context;
    if (info->val_len == 0) {
        return true; // deleted
    }
    uint8_t key[SANDOS_STORAGE_KEY_MAX];
    pbl_settings_read_key(file, key, info->key_len);
    e->cb(key, info->key_len, e->ctx);
    return true;
}

void sandos_storage_flash_each_key(void (*cb)(const void *key, size_t key_len, void *ctx), void *ctx)
{
    struct each_ctx e = { cb, ctx };
    pbl_settings_each(&s_file, each, &e);
}

// PFS files have a fixed size, set with pbl_fs_truncate() before writing.
int sandos_storage_file_write(const char *path, const void *data, size_t len)
{
    struct pbl_fs_file file;
    int ret = pbl_fs_open(&file, path, PBL_FS_O_WRITE | PBL_FS_O_CREATE | PBL_FS_O_REPLACE);
    if (ret < 0) {
        return ret;
    }
    ret = pbl_fs_truncate(&file, (off_t) len);
    if (ret == 0) {
        ssize_t written = pbl_fs_write(&file, data, len);
        ret = written == (ssize_t) len ? 0 : (written < 0 ? (int) written : -EIO);
    }
    int closed = pbl_fs_close(&file);
    return ret ? ret : closed;
}

int sandos_storage_file_size(const char *path)
{
    struct pbl_fs_file file;
    int ret = pbl_fs_open(&file, path, PBL_FS_O_READ);
    if (ret < 0) {
        return ret;
    }
    off_t size = pbl_fs_size(&file);
    (void) pbl_fs_close(&file);
    return (int) size;
}

int sandos_storage_file_read(const char *path, void *buf, size_t len)
{
    struct pbl_fs_file file;
    int ret = pbl_fs_open(&file, path, PBL_FS_O_READ);
    if (ret < 0) {
        return ret;
    }
    ssize_t got = pbl_fs_read(&file, buf, len);
    (void) pbl_fs_close(&file);
    return got == (ssize_t) len ? 0 : (got < 0 ? (int) got : -EIO);
}

int sandos_storage_file_delete(const char *path)
{
    int ret = pbl_fs_unlink(path);
    return ret == -ENOENT ? 0 : ret;
}
