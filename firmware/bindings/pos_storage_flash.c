/*
 * The PebbleOS side of pos_storage: one settings file on PFS.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "pos_storage_flash.h"

#include <errno.h>
#include <stdio.h>

#include <pbl/fs/fs.h>
#include <pbl/fs/pfs.h>
#include <pbl/settings/settings.h>

#define FILE_NAME "/pos-settings"
#define FILE_SPACE (32 * 1024)

static_assert(POS_STORAGE_KEY_MAX == PBL_SETTINGS_KEY_MAX_LEN, "key limit");
static_assert(POS_STORAGE_VAL_MAX == PBL_SETTINGS_VAL_MAX_LEN, "value limit");

static struct pbl_fs_mount s_mount = { .mnt_point = "/", .ops = &pbl_fs_pfs_ops };
static struct pbl_settings_file s_file;
static bool s_open;

int pos_storage_flash_open(void)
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

bool pos_storage_flash_is_open(void)
{
    return s_open;
}

int pos_storage_flash_len(const void *key, size_t key_len)
{
    if (!pbl_settings_exists(&s_file, key, key_len)) {
        return -ENOENT;
    }
    return (int) pbl_settings_get_len(&s_file, key, key_len);
}

int pos_storage_flash_get(const void *key, size_t key_len, void *val, size_t val_len)
{
    return pbl_settings_get(&s_file, key, key_len, val, val_len);
}

int pos_storage_flash_put(const void *key, size_t key_len, const void *val, size_t val_len)
{
    return pbl_settings_set(&s_file, key, key_len, val, val_len);
}

int pos_storage_flash_delete(const void *key, size_t key_len)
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
    uint8_t key[POS_STORAGE_KEY_MAX];
    pbl_settings_read_key(file, key, info->key_len);
    e->cb(key, info->key_len, e->ctx);
    return true;
}

void pos_storage_flash_each_key(void (*cb)(const void *key, size_t key_len, void *ctx), void *ctx)
{
    struct each_ctx e = { cb, ctx };
    pbl_settings_each(&s_file, each, &e);
}
