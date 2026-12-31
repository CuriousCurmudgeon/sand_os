/*
 * sandos_fw: a firmware from the phone, written into the slot that is not
 * running (SandOS.Phone.Update).
 *
 *   sandos_fw:'begin'(firmware | resources, Size) -> ok | {error, Errno}
 *       Erases its place. The caller then receives
 *         {sandos_fw, erased} | {sandos_fw, {error, Errno}}
 *       and may write.
 *   sandos_fw:write(Binary) -> ok | {error, Errno}
 *   sandos_fw:commit(Crc) -> ok | {error, Errno}
 *       Checks what was written.
 *   sandos_fw:finish() -> ok | {error, Errno}
 *       The next boot starts the committed firmware.
 *   sandos_fw:abort() -> ok
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include <string.h>

#include <context.h>
#include <defaultatoms.h>
#include <globalcontext.h>
#include <memory.h>
#include <nifs.h>
#include <term.h>

#include "bindings.h"
#include "pebbleos_sys.h"
#include "sandos_fw_flash.h"

static GlobalContext *s_glb;
static int32_t s_pid;
static struct EventListener s_listener;

static term result(Context *ctx, int ret)
{
    if (ret >= 0) {
        return OK_ATOM;
    }
    if (UNLIKELY(memory_ensure_free(ctx, TUPLE_SIZE(2)) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    term err = term_alloc_tuple(2, &ctx->heap);
    term_put_tuple_element(err, 0, ERROR_ATOM);
    term_put_tuple_element(err, 1, term_from_int(ret));
    return err;
}

// PebbleOS's thread.
static void erased(int status)
{
    const struct sandos_event ev = { .listener = &s_listener, .a = (uint32_t) status };
    sys_post_event(s_glb, &ev);
}

static EventListener *fw_handler(GlobalContext *glb, EventListener *listener)
{
    struct PebbleOSPlatformData *platform = glb->platform_data;
    int ret = sandos_fw_flash_erase_next((int) platform->current_event.a);
    if (ret > 0) {
        return listener;
    }
    BEGIN_WITH_STACK_HEAP(TUPLE_SIZE(2) * 2, heap);
    term what = globalcontext_make_atom(glb, ATOM_STR("\x6", "erased"));
    if (ret < 0) {
        what = term_alloc_tuple(2, &heap);
        term_put_tuple_element(what, 0, ERROR_ATOM);
        term_put_tuple_element(what, 1, term_from_int(ret));
    }
    term msg = term_alloc_tuple(2, &heap);
    term_put_tuple_element(msg, 0, globalcontext_make_atom(glb, ATOM_STR("\x9", "sandos_fw")));
    term_put_tuple_element(msg, 1, what);
    globalcontext_send_message(glb, s_pid, msg);
    END_WITH_STACK_HEAP(heap, glb);
    return listener;
}

static term nif_begin(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    enum sandos_fw_object object;
    if (argv[0] == globalcontext_make_atom(ctx->global, ATOM_STR("\x8", "firmware"))) {
        object = SANDOS_FW_FIRMWARE;
    } else if (argv[0] == globalcontext_make_atom(ctx->global, ATOM_STR("\x9", "resources"))) {
        object = SANDOS_FW_RESOURCES;
    } else {
        RAISE_ERROR(BADARG_ATOM);
    }
    if (!term_is_any_integer(argv[1])) {
        RAISE_ERROR(BADARG_ATOM);
    }
    avm_int64_t size = term_maybe_unbox_int64(argv[1]);
    if (size < 0 || size > UINT32_MAX) {
        RAISE_ERROR(BADARG_ATOM);
    }
    int ret = sandos_fw_flash_begin(object, (size_t) size, erased);
    if (ret == 0) {
        s_pid = ctx->process_id;
        ret = sandos_fw_flash_erase_next(0);
    }
    return result(ctx, ret);
}

static term nif_write(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    VALIDATE_VALUE(argv[0], term_is_binary);
    return result(ctx, sandos_fw_flash_write(term_binary_data(argv[0]), term_binary_size(argv[0])));
}

static term nif_commit(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    VALIDATE_VALUE(argv[0], term_is_any_integer);
    return result(ctx, sandos_fw_flash_commit((uint32_t) term_maybe_unbox_int64(argv[0])));
}

static term nif_finish(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    return result(ctx, sandos_fw_flash_finish());
}

static term nif_abort(Context *ctx, int argc, term argv[])
{
    UNUSED(ctx);
    UNUSED(argc);
    UNUSED(argv);
    sandos_fw_flash_abort();
    return OK_ATOM;
}

static const struct Nif begin_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_begin };
static const struct Nif write_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_write };
static const struct Nif commit_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_commit };
static const struct Nif finish_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_finish };
static const struct Nif abort_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_abort };

const struct Nif *sandos_fw_get_nif(const char *name)
{
    if (strcmp(name, "sandos_fw:begin/2") == 0) {
        return &begin_nif;
    }
    if (strcmp(name, "sandos_fw:write/1") == 0) {
        return &write_nif;
    }
    if (strcmp(name, "sandos_fw:commit/1") == 0) {
        return &commit_nif;
    }
    if (strcmp(name, "sandos_fw:finish/0") == 0) {
        return &finish_nif;
    }
    if (strcmp(name, "sandos_fw:abort/0") == 0) {
        return &abort_nif;
    }
    return NULL;
}

void sandos_fw_init(GlobalContext *glb)
{
    s_glb = glb;
    s_listener.handler = fw_handler;
    s_listener.key = &s_listener;
    sys_register_static_listener(glb, &s_listener);
}
