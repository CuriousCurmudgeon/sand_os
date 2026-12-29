/*
 * sandos_storage: a key-value store on the flash filesystem (PFS), kept
 * across reboots. One PebbleOS settings file holds every key; Elixir
 * serializes the values (SandOS.Storage).
 *
 *   sandos_storage:get(Key) -> {ok, Value} | not_found | {error, Errno}
 *   sandos_storage:put(Key, Value) -> ok | {error, Errno}
 *   sandos_storage:delete(Key) -> ok | {error, Errno}
 *   sandos_storage:keys() -> [Key]
 *
 *   sandos_storage:write_file(Name, Binary) -> ok | {error, Errno}
 *   sandos_storage:read_file(Name) -> {ok, Binary} | {error, Errno}
 *   sandos_storage:delete_file(Name) -> ok | {error, Errno}
 *       Whole files (app packs). Name is a binary of at most 64 bytes,
 *       without slashes; files live at the root of PFS.
 *
 * Keys are binaries of at most 127 bytes, values binaries of at most 2046.
 * Writes go to flash on the calling (scheduler) thread: fine for settings,
 * not for bulk data.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include <errno.h>
#include <stdio.h>
#include <string.h>


#include <context.h>
#include <defaultatoms.h>
#include <globalcontext.h>
#include <memory.h>
#include <nifs.h>
#include <term.h>

#include "bindings.h"
#include "sandos_storage_flash.h"

static term error(Context *ctx, int ret)
{
    if (UNLIKELY(memory_ensure_free(ctx, TUPLE_SIZE(2)) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    term err = term_alloc_tuple(2, &ctx->heap);
    term_put_tuple_element(err, 0, ERROR_ATOM);
    term_put_tuple_element(err, 1, term_from_int(ret));
    return err;
}

static bool valid_key(term k)
{
    return term_is_binary(k) && term_binary_size(k) > 0 && term_binary_size(k) <= SANDOS_STORAGE_KEY_MAX;
}

static term nif_get(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (!valid_key(argv[0])) {
        RAISE_ERROR(BADARG_ATOM);
    }
    if (!sandos_storage_flash_is_open()) {
        return error(ctx, -ENODEV);
    }
    const void *key = term_binary_data(argv[0]);
    size_t key_len = term_binary_size(argv[0]);
    int found = sandos_storage_flash_len(key, key_len);
    if (found == -ENOENT) {
        return globalcontext_make_atom(ctx->global, ATOM_STR("\x9", "not_found"));
    }
    if (found < 0) {
        return error(ctx, found);
    }
    size_t len = (size_t) found;
    if (UNLIKELY(memory_ensure_free(ctx, term_binary_heap_size(len) + TUPLE_SIZE(2)) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    // The GC may have moved the key: read it again.
    key = term_binary_data(argv[0]);
    term val = term_create_uninitialized_binary(len, &ctx->heap, ctx->global);
    int ret = sandos_storage_flash_get(key, key_len, (void *) term_binary_data(val), len);
    if (ret < 0) {
        return error(ctx, ret);
    }
    term t = term_alloc_tuple(2, &ctx->heap);
    term_put_tuple_element(t, 0, OK_ATOM);
    term_put_tuple_element(t, 1, val);
    return t;
}

static term nif_put(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (!valid_key(argv[0]) || !term_is_binary(argv[1]) || term_binary_size(argv[1]) == 0
        || term_binary_size(argv[1]) > SANDOS_STORAGE_VAL_MAX) {
        RAISE_ERROR(BADARG_ATOM);
    }
    if (!sandos_storage_flash_is_open()) {
        return error(ctx, -ENODEV);
    }
    int ret = sandos_storage_flash_put(term_binary_data(argv[0]), term_binary_size(argv[0]),
        term_binary_data(argv[1]), term_binary_size(argv[1]));
    return ret < 0 ? error(ctx, ret) : OK_ATOM;
}

static term nif_delete(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (!valid_key(argv[0])) {
        RAISE_ERROR(BADARG_ATOM);
    }
    if (!sandos_storage_flash_is_open()) {
        return error(ctx, -ENODEV);
    }
    int ret = sandos_storage_flash_delete(term_binary_data(argv[0]), term_binary_size(argv[0]));
    return ret < 0 ? error(ctx, ret) : OK_ATOM;
}

struct keys_acc
{
    Context *ctx;
    size_t words;
    term list;
};

static void count_key(const void *key, size_t key_len, void *context)
{
    UNUSED(key);
    struct keys_acc *acc = context;
    acc->words += term_binary_heap_size(key_len) + CONS_SIZE;
}

// Room for every key was reserved before: see nif_keys.
static void collect_key(const void *key, size_t key_len, void *context)
{
    struct keys_acc *acc = context;
    term k = term_from_literal_binary(key, key_len, &acc->ctx->heap, acc->ctx->global);
    acc->list = term_list_prepend(k, acc->list, &acc->ctx->heap);
}

static term nif_keys(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    if (!sandos_storage_flash_is_open()) {
        return term_nil();
    }
    struct keys_acc acc = { ctx, 0, term_nil() };
    sandos_storage_flash_each_key(count_key, &acc);
    if (UNLIKELY(memory_ensure_free(ctx, acc.words) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    sandos_storage_flash_each_key(collect_key, &acc);
    return acc.list;
}

#define MAX_FILE_NAME 64

// "/<name>" from a binary name, or false if it is not a valid name.
static bool file_path(term name, char path[MAX_FILE_NAME + 2])
{
    if (!term_is_binary(name) || term_binary_size(name) == 0 || term_binary_size(name) > MAX_FILE_NAME) {
        return false;
    }
    const char *s = term_binary_data(name);
    size_t len = term_binary_size(name);
    if (memchr(s, '/', len) || memchr(s, 0, len)) {
        return false;
    }
    path[0] = '/';
    memcpy(path + 1, s, len);
    path[len + 1] = 0;
    return true;
}

static term nif_write_file(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    char path[MAX_FILE_NAME + 2];
    if (!file_path(argv[0], path) || !term_is_binary(argv[1])) {
        RAISE_ERROR(BADARG_ATOM);
    }
    if (!sandos_storage_flash_is_open()) {
        return error(ctx, -ENODEV);
    }
    int ret = sandos_storage_file_write(path, term_binary_data(argv[1]), term_binary_size(argv[1]));
    return ret < 0 ? error(ctx, ret) : OK_ATOM;
}

static term nif_read_file(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    char path[MAX_FILE_NAME + 2];
    if (!file_path(argv[0], path)) {
        RAISE_ERROR(BADARG_ATOM);
    }
    if (!sandos_storage_flash_is_open()) {
        return error(ctx, -ENODEV);
    }
    int size = sandos_storage_file_size(path);
    if (size < 0) {
        return error(ctx, size);
    }
    if (UNLIKELY(memory_ensure_free(ctx, term_binary_heap_size(size) + TUPLE_SIZE(2)) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    term bin = term_create_uninitialized_binary(size, &ctx->heap, ctx->global);
    int ret = sandos_storage_file_read(path, (void *) term_binary_data(bin), size);
    if (ret < 0) {
        return error(ctx, ret);
    }
    term t = term_alloc_tuple(2, &ctx->heap);
    term_put_tuple_element(t, 0, OK_ATOM);
    term_put_tuple_element(t, 1, bin);
    return t;
}

static term nif_delete_file(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    char path[MAX_FILE_NAME + 2];
    if (!file_path(argv[0], path)) {
        RAISE_ERROR(BADARG_ATOM);
    }
    if (!sandos_storage_flash_is_open()) {
        return error(ctx, -ENODEV);
    }
    int ret = sandos_storage_file_delete(path);
    return ret < 0 ? error(ctx, ret) : OK_ATOM;
}

static const struct Nif write_file_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_write_file };
static const struct Nif read_file_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_read_file };
static const struct Nif delete_file_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_delete_file };
static const struct Nif get_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_get };
static const struct Nif put_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_put };
static const struct Nif delete_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_delete };
static const struct Nif keys_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_keys };

const struct Nif *sandos_storage_get_nif(const char *name)
{
    if (strncmp(name, "sandos_storage:", 15) != 0) {
        return NULL;
    }
    name += 15;
    if (strcmp(name, "get/1") == 0) {
        return &get_nif;
    }
    if (strcmp(name, "put/2") == 0) {
        return &put_nif;
    }
    if (strcmp(name, "delete/1") == 0) {
        return &delete_nif;
    }
    if (strcmp(name, "keys/0") == 0) {
        return &keys_nif;
    }
    if (strcmp(name, "write_file/2") == 0) {
        return &write_file_nif;
    }
    if (strcmp(name, "read_file/1") == 0) {
        return &read_file_nif;
    }
    if (strcmp(name, "delete_file/1") == 0) {
        return &delete_file_nif;
    }
    return NULL;
}

void sandos_storage_init(GlobalContext *glb)
{
    UNUSED(glb);
    int ret = sandos_storage_flash_open();
    if (ret < 0) {
        printf("sandos_storage: cannot open the settings (%d)\n", ret);
    }
}
