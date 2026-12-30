/*
 * sandos_ancs: the notifications of an iPhone (Apple Notification Center
 * Service), through sandos_ancs_link.c. The rules are Elixir's (SandOS.Ancs).
 *
 *   sandos_ancs:subscribe() -> ok
 *       The caller receives {sandos_ancs, Event, Status, Data}. Status is 0, an
 *       ATT error (positive) or a negative errno. Events:
 *         found          the phone has the service; told again to a new caller
 *         listening      the answer to listen/0
 *         gone           the phone disconnected
 *         notification   Data: <<Event, Flags, Category, Count, Uid:4/binary>>
 *         notif_attrs    Data: <<Uid:4/binary, Attributes/binary>>
 *         app_attrs      Data: Attributes
 *       Attributes are <<Id, Len:16/little, Value:Len/binary>> each.
 *   sandos_ancs:listen() -> ok
 *   sandos_ancs:get_notif(Uid) -> ok       answered by notif_attrs
 *   sandos_ancs:get_app(AppId) -> ok       answered by app_attrs
 *   sandos_ancs:cancel() -> ok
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
#include "sandos_ancs_link.h"

static GlobalContext *s_glb;
static int32_t s_pid;
static struct EventListener s_listener;

struct inbound
{
    size_t length;
    uint8_t data[];
};

// PebbleOS's threads: copy and post.
static void deliver(enum sandos_ancs_event event, int status, const uint8_t *data, size_t length)
{
    struct inbound *in = pbl_malloc(sizeof(*in) + length);
    if (!in) {
        return;
    }
    in->length = length;
    if (length > 0) {
        memcpy(in->data, data, length);
    }
    struct sandos_event ev = { .listener = &s_listener, .a = event, .b = (uint32_t) status, .ptr = in };
    if (!sys_post_event(s_glb, &ev)) {
        pbl_free(in);
    }
}

static term event_atom(GlobalContext *glb, enum sandos_ancs_event event)
{
    switch (event) {
        case SANDOS_ANCS_FOUND:
            return globalcontext_make_atom(glb, ATOM_STR("\x5", "found"));
        case SANDOS_ANCS_LISTENING:
            return globalcontext_make_atom(glb, ATOM_STR("\x9", "listening"));
        case SANDOS_ANCS_GONE:
            return globalcontext_make_atom(glb, ATOM_STR("\x4", "gone"));
        case SANDOS_ANCS_NOTIFICATION:
            return globalcontext_make_atom(glb, ATOM_STR("\xC", "notification"));
        case SANDOS_ANCS_NOTIF_ATTRS:
            return globalcontext_make_atom(glb, ATOM_STR("\xB", "notif_attrs"));
        case SANDOS_ANCS_APP_ATTRS:
            return globalcontext_make_atom(glb, ATOM_STR("\x9", "app_attrs"));
        case SANDOS_ANCS_PERFORMED:
            return globalcontext_make_atom(glb, ATOM_STR("\x9", "performed"));
    }
    return UNDEFINED_ATOM;
}

// Scheduler thread. Before SandOS.Ancs subscribes, events are dropped: the
// phone sends nothing until it is asked to, and subscribe/0 tells of the
// service again.
static EventListener *ancs_handler(GlobalContext *glb, EventListener *listener)
{
    struct PebbleOSPlatformData *platform = glb->platform_data;
    struct sandos_event *ev = &platform->current_event;
    struct inbound *in = ev->ptr;
    Heap heap;
    if (s_pid && memory_init_heap(&heap, TUPLE_SIZE(4) + term_binary_heap_size(in->length)) == MEMORY_GC_OK) {
        term msg = term_alloc_tuple(4, &heap);
        term_put_tuple_element(msg, 0, globalcontext_make_atom(glb, ATOM_STR("\xB", "sandos_ancs")));
        term_put_tuple_element(msg, 1, event_atom(glb, ev->a));
        term_put_tuple_element(msg, 2, term_from_int((int32_t) ev->b));
        term_put_tuple_element(msg, 3, term_from_literal_binary(in->data, in->length, &heap, glb));
        globalcontext_send_message(glb, s_pid, msg);
        memory_destroy_heap(&heap, glb);
    }
    pbl_free(in);
    return listener;
}

static term nif_subscribe(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    s_pid = ctx->process_id;
    sandos_ancs_link_ask_found();
    return OK_ATOM;
}

static term nif_listen(Context *ctx, int argc, term argv[])
{
    UNUSED(ctx);
    UNUSED(argc);
    UNUSED(argv);
    sandos_ancs_link_listen(false);
    return OK_ATOM;
}

static term nif_listen_again(Context *ctx, int argc, term argv[])
{
    UNUSED(ctx);
    UNUSED(argc);
    UNUSED(argv);
    sandos_ancs_link_listen(true);
    return OK_ATOM;
}

static term nif_get_notif(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (!term_is_binary(argv[0]) || term_binary_size(argv[0]) != SANDOS_ANCS_UID_SIZE) {
        RAISE_ERROR(BADARG_ATOM);
    }
    sandos_ancs_link_get_notif((const uint8_t *) term_binary_data(argv[0]));
    return OK_ATOM;
}

static term nif_get_app(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (!term_is_binary(argv[0]) || term_binary_size(argv[0]) == 0) {
        RAISE_ERROR(BADARG_ATOM);
    }
    sandos_ancs_link_get_app((const uint8_t *) term_binary_data(argv[0]), term_binary_size(argv[0]));
    return OK_ATOM;
}

static term nif_perform(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (!term_is_binary(argv[0]) || term_binary_size(argv[0]) != SANDOS_ANCS_UID_SIZE) {
        RAISE_ERROR(BADARG_ATOM);
    }
    bool positive = globalcontext_is_term_equal_to_atom_string(ctx->global, argv[1], ATOM_STR("\x8", "positive"));
    sandos_ancs_link_perform((const uint8_t *) term_binary_data(argv[0]), positive);
    return OK_ATOM;
}

static term nif_cancel(Context *ctx, int argc, term argv[])
{
    UNUSED(ctx);
    UNUSED(argc);
    UNUSED(argv);
    sandos_ancs_link_cancel();
    return OK_ATOM;
}

static const struct Nif subscribe_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_subscribe };
static const struct Nif listen_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_listen };
static const struct Nif listen_again_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_listen_again };
static const struct Nif get_notif_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_get_notif };
static const struct Nif get_app_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_get_app };
static const struct Nif perform_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_perform };
static const struct Nif cancel_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_cancel };

const struct Nif *sandos_ancs_get_nif(const char *name)
{
    if (strcmp(name, "sandos_ancs:subscribe/0") == 0) {
        return &subscribe_nif;
    }
    if (strcmp(name, "sandos_ancs:listen/0") == 0) {
        return &listen_nif;
    }
    if (strcmp(name, "sandos_ancs:listen_again/0") == 0) {
        return &listen_again_nif;
    }
    if (strcmp(name, "sandos_ancs:get_notif/1") == 0) {
        return &get_notif_nif;
    }
    if (strcmp(name, "sandos_ancs:get_app/1") == 0) {
        return &get_app_nif;
    }
    if (strcmp(name, "sandos_ancs:perform/2") == 0) {
        return &perform_nif;
    }
    if (strcmp(name, "sandos_ancs:cancel/0") == 0) {
        return &cancel_nif;
    }
    return NULL;
}

void sandos_ancs_init(GlobalContext *glb)
{
    s_glb = glb;
    s_listener.handler = ancs_handler;
    s_listener.key = &s_listener;
    sys_register_static_listener(glb, &s_listener);
    sandos_ancs_link_init(deliver);
}
