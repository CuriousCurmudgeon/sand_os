/*
 * sandos_bt: Bluetooth. PebbleOS's stack (NimBLE) and sandos_bt_link.c advertise,
 * pair and connect; the Pebble protocol over the connection is sandos_pp's.
 * Who may pair, and asking the user, is Elixir's (SandOS.Bluetooth).
 *
 *   sandos_bt:subscribe() -> ok
 *       The caller receives
 *         {sandos_bt, state, up | failed}
 *         {sandos_bt, connected, boolean()}      the paired phone, encrypted
 *         {sandos_bt, bonds, Count}
 *         {sandos_bt, pair_request, {Conn, Name | undefined, Code}}
 *         {sandos_bt, pair_done, boolean()}
 *   sandos_bt:info() -> {starting | up | failed, Name, Address, Connected, Bonds}
 *   sandos_bt:set_pairable(boolean()) -> ok
 *   sandos_bt:confirm(Conn, boolean()) -> ok
 *   sandos_bt:forget() -> ok
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include <string.h>

#include <pbl/kernel/malloc.h>

#include <context.h>
#include <defaultatoms.h>
#include <globalcontext.h>
#include <memory.h>
#include <nifs.h>
#include <term.h>

#include "bindings.h"
#include "pebbleos_sys.h"
#include "sandos_bt_link.h"

static GlobalContext *s_glb;
static int32_t s_pid;
static struct EventListener s_listener;

// PebbleOS's threads: copy and post.
static void deliver(enum sandos_bt_link_event event, uint32_t value, const struct sandos_bt_pair_request *request)
{
    struct sandos_event ev = { .listener = &s_listener, .a = event, .b = value };
    if (request) {
        struct sandos_bt_pair_request *copy = pbl_malloc(sizeof(*copy));
        if (!copy) {
            return; // unanswered, the pairing times out
        }
        *copy = *request;
        ev.ptr = copy;
    }
    if (!sys_post_event(s_glb, &ev)) {
        pbl_free(ev.ptr);
    }
}

static term state_atom(GlobalContext *glb, enum sandos_bt_link_state state)
{
    switch (state) {
        case SANDOS_BT_UP:
            return globalcontext_make_atom(glb, ATOM_STR("\x2", "up"));
        case SANDOS_BT_FAILED:
            return globalcontext_make_atom(glb, ATOM_STR("\x6", "failed"));
        default:
            return globalcontext_make_atom(glb, ATOM_STR("\x8", "starting"));
    }
}

// Scheduler thread. Before SandOS.Bluetooth subscribes, events are dropped: it
// starts from info/0.
static EventListener *bt_handler(GlobalContext *glb, EventListener *listener)
{
    struct PebbleOSPlatformData *platform = glb->platform_data;
    struct sandos_event *ev = &platform->current_event;
    struct sandos_bt_pair_request *request = ev->ptr;
    if (!s_pid) {
        pbl_free(request);
        return listener;
    }

    BEGIN_WITH_STACK_HEAP(TUPLE_SIZE(3) * 2 + TERM_BINARY_HEAP_SIZE(SANDOS_BT_NAME_SIZE)
            + TERM_BINARY_HEAP_SIZE(SANDOS_BT_TOKEN_SIZE),
        heap);
    term tag = UNDEFINED_ATOM;
    term value = UNDEFINED_ATOM;
    switch ((enum sandos_bt_link_event) ev->a) {
        case SANDOS_BT_EV_STATE:
            tag = globalcontext_make_atom(glb, ATOM_STR("\x5", "state"));
            value = state_atom(glb, ev->b);
            break;
        case SANDOS_BT_EV_CONNECTED:
            tag = globalcontext_make_atom(glb, ATOM_STR("\x9", "connected"));
            value = ev->b ? TRUE_ATOM : FALSE_ATOM;
            break;
        case SANDOS_BT_EV_BONDS:
            tag = globalcontext_make_atom(glb, ATOM_STR("\x5", "bonds"));
            value = term_from_int(ev->b);
            break;
        case SANDOS_BT_EV_PAIR_REQUEST:
            tag = globalcontext_make_atom(glb, ATOM_STR("\xC", "pair_request"));
            value = term_alloc_tuple(3, &heap);
            term_put_tuple_element(value, 0, term_from_int(ev->b));
            term_put_tuple_element(value, 1,
                request->name[0]
                    ? term_from_literal_binary(request->name, strlen(request->name), &heap, glb)
                    : UNDEFINED_ATOM);
            term_put_tuple_element(value, 2,
                term_from_literal_binary(request->token, strlen(request->token), &heap, glb));
            break;
        case SANDOS_BT_EV_PAIR_DONE:
            tag = globalcontext_make_atom(glb, ATOM_STR("\x9", "pair_done"));
            value = ev->b ? TRUE_ATOM : FALSE_ATOM;
            break;
    }
    term msg = term_alloc_tuple(3, &heap);
    term_put_tuple_element(msg, 0, globalcontext_make_atom(glb, ATOM_STR("\x9", "sandos_bt")));
    term_put_tuple_element(msg, 1, tag);
    term_put_tuple_element(msg, 2, value);
    globalcontext_send_message(glb, s_pid, msg);
    END_WITH_STACK_HEAP(heap, glb);
    pbl_free(request);
    return listener;
}

static term nif_subscribe(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    s_pid = ctx->process_id;
    return OK_ATOM;
}

static term nif_info(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    struct sandos_bt_info info;
    sandos_bt_link_info(&info);
    size_t name_len = strlen(info.name);
    if (UNLIKELY(memory_ensure_free(ctx, TUPLE_SIZE(5) + term_binary_heap_size(name_len)
                + term_binary_heap_size(sizeof(info.address)))
            != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    term t = term_alloc_tuple(5, &ctx->heap);
    term_put_tuple_element(t, 0, state_atom(ctx->global, info.state));
    term_put_tuple_element(t, 1, term_from_literal_binary(info.name, name_len, &ctx->heap, ctx->global));
    term_put_tuple_element(t, 2,
        term_from_literal_binary(info.address, sizeof(info.address), &ctx->heap, ctx->global));
    term_put_tuple_element(t, 3, info.connected ? TRUE_ATOM : FALSE_ATOM);
    term_put_tuple_element(t, 4, term_from_int(info.bonds));
    return t;
}

static term nif_set_pairable(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (argv[0] != TRUE_ATOM && argv[0] != FALSE_ATOM) {
        RAISE_ERROR(BADARG_ATOM);
    }
    sandos_bt_link_set_pairable(argv[0] == TRUE_ATOM);
    return OK_ATOM;
}

static term nif_confirm(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (!term_is_integer(argv[0]) || term_to_int(argv[0]) < 0 || term_to_int(argv[0]) > 0xFFFF
        || (argv[1] != TRUE_ATOM && argv[1] != FALSE_ATOM)) {
        RAISE_ERROR(BADARG_ATOM);
    }
    sandos_bt_link_confirm((uint16_t) term_to_int(argv[0]), argv[1] == TRUE_ATOM);
    return OK_ATOM;
}

static term nif_forget(Context *ctx, int argc, term argv[])
{
    UNUSED(ctx);
    UNUSED(argc);
    UNUSED(argv);
    sandos_bt_link_forget();
    return OK_ATOM;
}

static term nif_battery(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (!term_is_integer(argv[0]) || term_to_int(argv[0]) < 0 || term_to_int(argv[0]) > 100) {
        RAISE_ERROR(BADARG_ATOM);
    }
    sandos_bt_link_battery((uint8_t) term_to_int(argv[0]));
    return OK_ATOM;
}

static const struct Nif battery_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_battery };
static const struct Nif subscribe_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_subscribe };
static const struct Nif info_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_info };
static const struct Nif set_pairable_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_set_pairable };
static const struct Nif confirm_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_confirm };
static const struct Nif forget_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_forget };

const struct Nif *sandos_bt_get_nif(const char *name)
{
    if (strcmp(name, "sandos_bt:subscribe/0") == 0) {
        return &subscribe_nif;
    }
    if (strcmp(name, "sandos_bt:info/0") == 0) {
        return &info_nif;
    }
    if (strcmp(name, "sandos_bt:set_pairable/1") == 0) {
        return &set_pairable_nif;
    }
    if (strcmp(name, "sandos_bt:confirm/2") == 0) {
        return &confirm_nif;
    }
    if (strcmp(name, "sandos_bt:battery/1") == 0) {
        return &battery_nif;
    }
    if (strcmp(name, "sandos_bt:forget/0") == 0) {
        return &forget_nif;
    }
    return NULL;
}

void sandos_bt_init(GlobalContext *glb)
{
    s_glb = glb;
    s_listener.handler = bt_handler;
    s_listener.key = &s_listener;
    sys_register_static_listener(glb, &s_listener);
    sandos_bt_link_start(deliver);
}
