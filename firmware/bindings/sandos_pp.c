/*
 * sandos_pp: the Pebble protocol. PebbleOS's subsys/pp brings the sessions,
 * the transports (PPoGATT, console frames) and the framing; the endpoints
 * are Elixir's (SandOS.Phone).
 *
 *   sandos_pp:subscribe() -> ok
 *       The caller receives
 *         {sandos_pp, Endpoint, Payload}          for the endpoints below
 *         {sandos_pp, session, opened | closed}   for the system session
 *   sandos_pp:send(Endpoint, Payload) -> ok | {error, Errno}
 *       Queues a message on the system session.
 *   sandos_pp:fast(Seconds) -> ok
 *       Asks for the fastest link for that long, 0 to go back. Takes power.
 *
 * The forwarded endpoints are listed in sandos_pp_link.c.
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
#include "sandos_pp_link.h"

static GlobalContext *s_glb;
static int32_t s_pid;
static struct EventListener s_listener;

// A received message on its way to the scheduler thread, on the kernel heap.
struct inbound
{
    uint16_t endpoint;
    size_t length;
    uint8_t data[];
};

// PebbleOS's threads: copy and post.
static void deliver(enum sandos_pp_link_event event, uint16_t endpoint, const uint8_t *data, size_t length)
{
    struct sandos_event ev = { .listener = &s_listener, .a = event };
    if (event == SANDOS_PP_LINK_MESSAGE) {
        struct inbound *in = pbl_malloc(sizeof(*in) + length);
        if (!in) {
            return;
        }
        in->endpoint = endpoint;
        in->length = length;
        memcpy(in->data, data, length);
        ev.ptr = in;
        if (!sys_post_event(s_glb, &ev)) {
            pbl_free(in);
        }
        return;
    }
    sys_post_event(s_glb, &ev);
}

// The phone can connect while the system boots: until SandOS.Phone subscribes,
// the session state is remembered and the first messages are kept.
#define BACKLOG 8
static struct inbound *s_backlog[BACKLOG];
static int s_backlog_len;
static bool s_session_open;

// Scheduler thread. Frees `in`.
static void send_inbound(GlobalContext *glb, struct inbound *in)
{
    // The payload can be large: build the message on a heap fragment.
    Heap heap;
    size_t size = TUPLE_SIZE(3) + term_binary_heap_size(in->length);
    if (memory_init_heap(&heap, size) == MEMORY_GC_OK) {
        term msg = term_alloc_tuple(3, &heap);
        term_put_tuple_element(msg, 0, globalcontext_make_atom(glb, ATOM_STR("\x9", "sandos_pp")));
        term_put_tuple_element(msg, 1, term_from_int(in->endpoint));
        term_put_tuple_element(msg, 2, term_from_literal_binary(in->data, in->length, &heap, glb));
        globalcontext_send_message(glb, s_pid, msg);
        memory_destroy_heap(&heap, glb);
    }
    pbl_free(in);
}

static void send_session(GlobalContext *glb, bool open)
{
    BEGIN_WITH_STACK_HEAP(TUPLE_SIZE(3), heap);
    term msg = term_alloc_tuple(3, &heap);
    term_put_tuple_element(msg, 0, globalcontext_make_atom(glb, ATOM_STR("\x9", "sandos_pp")));
    term_put_tuple_element(msg, 1, globalcontext_make_atom(glb, ATOM_STR("\x7", "session")));
    term_put_tuple_element(msg, 2, open ? globalcontext_make_atom(glb, ATOM_STR("\x6", "opened"))
                                        : globalcontext_make_atom(glb, ATOM_STR("\x6", "closed")));
    globalcontext_send_message(glb, s_pid, msg);
    END_WITH_STACK_HEAP(heap, glb);
}

static void drop_backlog(void)
{
    for (int i = 0; i < s_backlog_len; i++) {
        pbl_free(s_backlog[i]);
    }
    s_backlog_len = 0;
}

static EventListener *pp_handler(GlobalContext *glb, EventListener *listener)
{
    struct PebbleOSPlatformData *platform = glb->platform_data;
    struct sandos_event *ev = &platform->current_event;
    if (ev->a == SANDOS_PP_LINK_MESSAGE) {
        struct inbound *in = ev->ptr;
        if (s_pid) {
            send_inbound(glb, in);
        } else if (s_backlog_len < BACKLOG) {
            s_backlog[s_backlog_len++] = in;
        } else {
            pbl_free(in);
        }
        return listener;
    }
    s_session_open = ev->a == SANDOS_PP_LINK_OPENED;
    if (s_pid) {
        send_session(glb, s_session_open);
    } else if (!s_session_open) {
        drop_backlog();
    }
    return listener;
}

static term nif_subscribe(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    s_pid = ctx->process_id;
    // Also when SandOS.Phone was restarted during a session
    if (s_session_open) {
        send_session(ctx->global, true);
    }
    for (int i = 0; i < s_backlog_len; i++) {
        send_inbound(ctx->global, s_backlog[i]);
    }
    s_backlog_len = 0;
    return OK_ATOM;
}

static term send_with(Context *ctx, term argv[], int (*send)(uint16_t, const uint8_t *, size_t))
{
    if (!term_is_integer(argv[0]) || term_to_int(argv[0]) < 0 || term_to_int(argv[0]) > 0xFFFF
        || !term_is_binary(argv[1])) {
        RAISE_ERROR(BADARG_ATOM);
    }
    int ret = send((uint16_t) term_to_int(argv[0]),
        (const uint8_t *) term_binary_data(argv[1]), term_binary_size(argv[1]));
    if (ret == 0) {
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

static term nif_send(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    return send_with(ctx, argv, sandos_pp_link_send);
}

static term nif_send_bulk(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    return send_with(ctx, argv, sandos_pp_link_send_bulk);
}

static term nif_fast(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (!term_is_integer(argv[0]) || term_to_int(argv[0]) < 0 || term_to_int(argv[0]) > 3600) {
        RAISE_ERROR(BADARG_ATOM);
    }
    sandos_pp_link_fast((uint16_t) term_to_int(argv[0]));
    return OK_ATOM;
}

static const struct Nif fast_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_fast };
static const struct Nif subscribe_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_subscribe };
static const struct Nif send_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_send };
static const struct Nif send_bulk_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_send_bulk };

const struct Nif *sandos_pp_get_nif(const char *name)
{
    if (strcmp(name, "sandos_pp:subscribe/0") == 0) {
        return &subscribe_nif;
    }
    if (strcmp(name, "sandos_pp:fast/1") == 0) {
        return &fast_nif;
    }
    if (strcmp(name, "sandos_pp:send/2") == 0) {
        return &send_nif;
    }
    if (strcmp(name, "sandos_pp:send_bulk/2") == 0) {
        return &send_bulk_nif;
    }
    return NULL;
}

void sandos_pp_init(GlobalContext *glb)
{
    s_glb = glb;
    s_listener.handler = pp_handler;
    s_listener.key = &s_listener;
    sys_register_static_listener(glb, &s_listener);
    sandos_pp_link_start(deliver);
}
