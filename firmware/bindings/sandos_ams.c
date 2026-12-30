/*
 * sandos_ams: what plays on an iPhone, and commands for it (Apple Media
 * Service), through sandos_ams_link.c. The rest is Elixir's (SandOS.Music).
 *
 *   sandos_ams:subscribe() -> ok
 *       The caller receives {sandos_ams, Event, Status, Data}. Status is 0, an
 *       ATT error (positive) or a negative errno. Events:
 *         found       the phone has the service; told again to a new caller
 *         listening   listen(true) failed
 *         gone        the phone disconnected
 *         update      Data: <<Entity, Attribute, Flags, Value/binary>>
 *         command     the answer to command/1
 *   sandos_ams:listen(boolean()) -> ok     updates: all now, then changes
 *   sandos_ams:command(0..13) -> ok        see pbl_bt_ams_command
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
#include "sandos_ams_link.h"

static GlobalContext *s_glb;
static int32_t s_pid;
static struct EventListener s_listener;

struct inbound
{
    size_t length;
    uint8_t data[];
};

// PebbleOS's threads: copy and post.
static void deliver(enum sandos_ams_event event, int status, const uint8_t *data, size_t length)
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

static term event_atom(GlobalContext *glb, enum sandos_ams_event event)
{
    switch (event) {
        case SANDOS_AMS_FOUND:
            return globalcontext_make_atom(glb, ATOM_STR("\x5", "found"));
        case SANDOS_AMS_LISTENING:
            return globalcontext_make_atom(glb, ATOM_STR("\x9", "listening"));
        case SANDOS_AMS_GONE:
            return globalcontext_make_atom(glb, ATOM_STR("\x4", "gone"));
        case SANDOS_AMS_UPDATE:
            return globalcontext_make_atom(glb, ATOM_STR("\x6", "update"));
        case SANDOS_AMS_COMMAND:
            return globalcontext_make_atom(glb, ATOM_STR("\x7", "command"));
    }
    return UNDEFINED_ATOM;
}

// Scheduler thread. Before SandOS.Music subscribes, events are dropped: the
// phone sends nothing until it is asked to, and subscribe/0 tells of the
// service again.
static EventListener *ams_handler(GlobalContext *glb, EventListener *listener)
{
    struct PebbleOSPlatformData *platform = glb->platform_data;
    struct sandos_event *ev = &platform->current_event;
    struct inbound *in = ev->ptr;
    Heap heap;
    if (s_pid && memory_init_heap(&heap, TUPLE_SIZE(4) + term_binary_heap_size(in->length)) == MEMORY_GC_OK) {
        term msg = term_alloc_tuple(4, &heap);
        term_put_tuple_element(msg, 0, globalcontext_make_atom(glb, ATOM_STR("\xA", "sandos_ams")));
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
    sandos_ams_link_ask_found();
    return OK_ATOM;
}

static term nif_listen(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (argv[0] != TRUE_ATOM && argv[0] != FALSE_ATOM) {
        RAISE_ERROR(BADARG_ATOM);
    }
    sandos_ams_link_listen(argv[0] == TRUE_ATOM);
    return OK_ATOM;
}

static term nif_command(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (!term_is_integer(argv[0]) || term_to_int(argv[0]) < 0 || term_to_int(argv[0]) > 13) {
        RAISE_ERROR(BADARG_ATOM);
    }
    sandos_ams_link_command((uint8_t) term_to_int(argv[0]));
    return OK_ATOM;
}

static const struct Nif subscribe_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_subscribe };
static const struct Nif listen_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_listen };
static const struct Nif command_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_command };

const struct Nif *sandos_ams_get_nif(const char *name)
{
    if (strcmp(name, "sandos_ams:subscribe/0") == 0) {
        return &subscribe_nif;
    }
    if (strcmp(name, "sandos_ams:listen/1") == 0) {
        return &listen_nif;
    }
    if (strcmp(name, "sandos_ams:command/1") == 0) {
        return &command_nif;
    }
    return NULL;
}

void sandos_ams_init(GlobalContext *glb)
{
    s_glb = glb;
    s_listener.handler = ams_handler;
    s_listener.key = &s_listener;
    sys_register_static_listener(glb, &s_listener);
    sandos_ams_link_init(deliver);
}
