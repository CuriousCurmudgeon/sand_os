/*
 * AtomVM platform for PebbleOS: the sys.h contract on the pbl kernel.
 *
 * Parts adapted from AtomVM's rp2 and emscripten platforms and from its
 * portnifloader.c:
 * Copyright 2019-2022 Davide Bettio <davide@uninstall.it>
 * Copyright 2022-2023 Paul Guyot <pguyot@kallisys.net>
 *
 * SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
 */

#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include <pbl/kernel/fatal.h>
#include <pbl/kernel/malloc.h>
#include <pbl/kernel/msgq.h>
#include <pbl/kernel/thread.h>
#include <pbl/kernel/time.h>
#include <pbl/kernel/types.h>

#include <avmpack.h>
#include <defaultatoms.h>
#include <globalcontext.h>
#include <memory.h>
#include <term.h>
#include <scheduler.h>
#include <sys.h>
#include <utils.h>

#include "pebbleos_sys.h"
#include "vm_heap.h"

// Platform uses listeners
#include "listeners.h"

#ifndef SANDOS_EVENT_QUEUE_LEN
#define SANDOS_EVENT_QUEUE_LEN 64
#endif

struct PortDriverDefListItem *port_driver_list;
struct NifCollectionDefListItem *nif_collection_list;

static struct pbl_msgq s_event_queue;
static uint32_t s_event_queue_buf[(sizeof(struct sandos_event) * SANDOS_EVENT_QUEUE_LEN + 3) / 4];
static GlobalContext *s_glb;
// The scheduler's own thread, which never needs waking.
static struct pbl_thread *s_scheduler_thread;
// A wakeup is in the queue and not yet drained: one is enough.
static atomic_bool s_wakeup_pending;


GlobalContext *sys_global_context(void)
{
    return s_glb;
}

// libAtomVM's defaultatoms_init() calls this; we have no platform atoms
// that need registering at init.
void platform_defaultatoms_init(GlobalContext *glb)
{
    UNUSED(glb);
}

void sys_init_platform(GlobalContext *glb)
{
    struct PebbleOSPlatformData *platform = calloc(1, sizeof(struct PebbleOSPlatformData));
    if (IS_NULL_PTR(platform)) {
        AVM_ABORT();
    }
    glb->platform_data = platform;
    pbl_msgq_init(&s_event_queue, s_event_queue_buf, sizeof(struct sandos_event), SANDOS_EVENT_QUEUE_LEN);
    s_scheduler_thread = pbl_thread_current();
    atomic_store(&s_wakeup_pending, false);
    s_glb = glb;
}

void sys_free_platform(GlobalContext *glb)
{
    s_glb = NULL;
    pbl_msgq_deinit(&s_event_queue);
    free(glb->platform_data);
    glb->platform_data = NULL;
}

bool sys_post_event(GlobalContext *glb, const struct sandos_event *event)
{
    if (pbl_msgq_put(&s_event_queue, event, PBL_NO_WAIT) != 0) {
        if (glb && glb->platform_data) {
            struct PebbleOSPlatformData *platform = glb->platform_data;
            platform->lost_events++;
        }
        return false;
    }
    return true;
}

void sys_signal(GlobalContext *glb)
{
    UNUSED(glb);
    // libAtomVM signals on every message send, mostly from the scheduler
    // thread itself, which is not waiting.
    if (pbl_thread_current() == s_scheduler_thread) {
        return;
    }
    if (atomic_exchange(&s_wakeup_pending, true)) {
        return;
    }
    // A wakeup that finds the queue full is not lost: the scheduler is
    // going to drain the queue anyway.
    static const struct sandos_event wakeup = { 0 };
    if (pbl_msgq_put(&s_event_queue, &wakeup, PBL_NO_WAIT) != 0) {
        atomic_store(&s_wakeup_pending, false);
    }
}

static void dispatch(GlobalContext *glb, const struct sandos_event *event)
{
    if (event->listener == NULL) {
        atomic_store(&s_wakeup_pending, false);
        return;
    }
    struct PebbleOSPlatformData *platform = glb->platform_data;
    platform->current_event = *event;
    struct ListHead *listeners = synclist_wrlock(&glb->listeners);
    process_listener_handler(glb, event->listener, listeners, NULL, NULL);
    synclist_unlock(&glb->listeners);
}

void sys_poll_events(GlobalContext *glb, int timeout_ms)
{
    struct PebbleOSPlatformData *platform = glb->platform_data;
    struct sandos_event event;

    uint32_t used = pbl_msgq_num_used(&s_event_queue);
    if (used > platform->max_queue_depth) {
        platform->max_queue_depth = used;
    }

    if (timeout_ms != 0) {
        pbl_timeout_t timeout;
        if (timeout_ms < 0) {
            timeout = PBL_FOREVER;
        } else {
            // Round up so a timer is never fired early.
            pbl_tick_t ticks = pbl_ms_to_ticks((uint32_t) timeout_ms);
            if (pbl_ticks_to_ms(ticks) < (uint32_t) timeout_ms) {
                ticks++;
            }
            timeout = PBL_TICKS(ticks);
        }
        if (pbl_msgq_get(&s_event_queue, &event, timeout) == 0) {
            dispatch(glb, &event);
        }
    }

    while (pbl_msgq_get(&s_event_queue, &event, PBL_NO_WAIT) == 0) {
        dispatch(glb, &event);
    }
}

void sys_register_select_event(GlobalContext *global, ErlNifEvent event, bool is_write)
{
    UNUSED(global);
    UNUSED(event);
    UNUSED(is_write);
}

void sys_unregister_select_event(GlobalContext *global, ErlNifEvent event, bool is_write)
{
    UNUSED(global);
    UNUSED(event);
    UNUSED(is_write);
}

static void event_listener_add_to_polling_set(struct EventListener *listener, GlobalContext *glb)
{
    UNUSED(listener);
    UNUSED(glb);
}

static void listener_event_remove_from_polling_set(listener_event_t event, GlobalContext *glb)
{
    UNUSED(event);
    UNUSED(glb);
}

static bool event_listener_is_event(EventListener *listener, listener_event_t event)
{
    return listener->key == event;
}

void sys_register_listener(GlobalContext *global, struct EventListener *listener)
{
    struct ListHead *listeners = synclist_wrlock(&global->listeners);
    list_append(listeners, &listener->listeners_list_head);
    synclist_unlock(&global->listeners);
}

void sys_unregister_listener(GlobalContext *global, struct EventListener *listener)
{
    struct ListHead *dummy = synclist_wrlock(&global->listeners);
    UNUSED(dummy);
    list_remove(&listener->listeners_list_head);
    synclist_unlock(&global->listeners);
}

// Listeners that are static structs of the bindings, not malloc'd:
// globalcontext_destroy() frees every listener still registered, so these
// are taken off the list first (sys_forget_static_listeners).
#define MAX_STATIC_LISTENERS 16
static struct EventListener *s_static_listeners[MAX_STATIC_LISTENERS];
static int s_static_count;

void sys_register_static_listener(GlobalContext *global, struct EventListener *listener)
{
    bool known = false;
    for (int i = 0; i < s_static_count; i++) {
        known |= s_static_listeners[i] == listener;
    }
    if (!known) {
        if (s_static_count == MAX_STATIC_LISTENERS) {
            AVM_ABORT();
        }
        s_static_listeners[s_static_count++] = listener;
    }
    sys_register_listener(global, listener);
}

void sys_forget_static_listeners(GlobalContext *global)
{
    struct ListHead *list = synclist_wrlock(&global->listeners);
    struct ListHead *item;
    struct ListHead *tmp;
    MUTABLE_LIST_FOR_EACH (item, tmp, list) {
        struct EventListener *listener = GET_LIST_ENTRY(item, struct EventListener, listeners_list_head);
        for (int i = 0; i < s_static_count; i++) {
            if (s_static_listeners[i] == listener) {
                list_remove(item);
                break;
            }
        }
    }
    synclist_unlock(&global->listeners);
}

void sys_unregister_listener_from_key(GlobalContext *global, listener_event_t key)
{
    struct ListHead *list = synclist_wrlock(&global->listeners);
    struct ListHead *item;
    LIST_FOR_EACH (item, list) {
        struct EventListener *listener = GET_LIST_ENTRY(item, struct EventListener, listeners_list_head);
        if (event_listener_is_event(listener, key)) {
            list_remove(&listener->listeners_list_head);
            break;
        }
    }
    synclist_unlock(&global->listeners);
}

// ---- Time -----------------------------------------------------------------

void sys_time(struct timespec *t)
{
    uint64_t ms = pbl_realtime_ms();
    t->tv_sec = (time_t) (ms / 1000);
    t->tv_nsec = (long) ((ms % 1000) * 1000000);
}

uint64_t sys_monotonic_time_u64(void)
{
    return pbl_uptime_ms();
}

void sys_monotonic_time(struct timespec *t)
{
    uint64_t ms = sys_monotonic_time_u64();
    t->tv_sec = (time_t) (ms / 1000);
    t->tv_nsec = (long) ((ms % 1000) * 1000000);
}

uint64_t sys_monotonic_time_ms_to_u64(uint64_t ms)
{
    return ms;
}

uint64_t sys_monotonic_time_u64_to_ms(uint64_t t)
{
    return t;
}

// ---- Code loading ---------------------------------------------------------

enum OpenAVMResult sys_open_avm_from_file(
    GlobalContext *global, const char *path, struct AVMPackData **data)
{
    UNUSED(global);
    UNUSED(path);
    UNUSED(data);
    return AVM_OPEN_NOT_SUPPORTED;
}

Module *sys_load_module_from_file(GlobalContext *global, const char *path)
{
    UNUSED(global);
    UNUSED(path);
    return NULL;
}

// ---- Ports and NIF collections ---------------------------------------------

Context *sys_create_port(GlobalContext *glb, const char *port_name, term opts)
{
    for (struct PortDriverDefListItem *item = port_driver_list; item != NULL; item = item->next) {
        if (strcmp(port_name, item->def->port_driver_name) == 0) {
            return item->def->port_driver_create_port_cb(glb, opts);
        }
    }
    return NULL;
}

// A proplist of n {Key, NonNegInteger} pairs; keys are AtomString literals.
static term make_stats(Context *ctx, int n, const char *const keys[], const uint32_t values[])
{
    if (UNLIKELY(memory_ensure_free(ctx, n * (TUPLE_SIZE(2) + CONS_SIZE + BOXED_INT64_SIZE)) != MEMORY_GC_OK)) {
        return OUT_OF_MEMORY_ATOM;
    }
    term list = term_nil();
    for (int i = n - 1; i >= 0; i--) {
        term t = term_alloc_tuple(2, &ctx->heap);
        term_put_tuple_element(t, 0, globalcontext_make_atom(ctx->global, keys[i]));
        term_put_tuple_element(t, 1, term_make_maybe_boxed_int64(values[i], &ctx->heap));
        list = term_list_prepend(t, list, &ctx->heap);
    }
    return list;
}

term sys_get_info(Context *ctx, term key)
{
    GlobalContext *glb = ctx->global;
    if (key == globalcontext_make_atom(glb, ATOM_STR("\xe", "sandos_vm_heap"))) {
        struct sandos_vm_heap_stats st;
        sandos_vm_heap_stats(&st);
        static const char *const keys[] = {
            ATOM_STR("\x4", "size"), ATOM_STR("\x4", "used"), ATOM_STR("\xa", "high_water"),
            ATOM_STR("\x4", "free"), ATOM_STR("\xc", "largest_free"), ATOM_STR("\x6", "allocs"),
            ATOM_STR("\x8", "failures")
        };
        uint32_t values[] = { st.size, st.used, st.high_water, st.free, st.largest_free, st.allocs, st.failures };
        return make_stats(ctx, 7, keys, values);
    }
    if (key == globalcontext_make_atom(glb, ATOM_STR("\x12", "sandos_kernel_heap"))) {
        struct pbl_heap *heap = pbl_malloc_heap();
        static const char *const keys[] = {
            ATOM_STR("\x4", "size"), ATOM_STR("\x4", "used"), ATOM_STR("\xc", "min_headroom")
        };
        uint32_t values[] = { pbl_heap_size(heap), pbl_heap_used(heap), pbl_heap_min_headroom(heap) };
        return make_stats(ctx, 3, keys, values);
    }
    if (key == globalcontext_make_atom(glb, ATOM_STR("\xd", "sandos_events"))) {
        struct PebbleOSPlatformData *platform = glb->platform_data;
        static const char *const keys[] = {
            ATOM_STR("\x4", "lost"), ATOM_STR("\xf", "max_queue_depth"), ATOM_STR("\x8", "capacity")
        };
        uint32_t values[] = { platform->lost_events, platform->max_queue_depth, SANDOS_EVENT_QUEUE_LEN };
        return make_stats(ctx, 3, keys, values);
    }
    return UNDEFINED_ATOM;
}

void port_driver_init_all(GlobalContext *global)
{
    for (struct PortDriverDefListItem *item = port_driver_list; item != NULL; item = item->next) {
        if (item->def->port_driver_init_cb) {
            item->def->port_driver_init_cb(global);
        }
    }
}

void port_driver_destroy_all(GlobalContext *global)
{
    for (struct PortDriverDefListItem *item = port_driver_list; item != NULL; item = item->next) {
        if (item->def->port_driver_destroy_cb) {
            item->def->port_driver_destroy_cb(global);
        }
    }
}

void nif_collection_init_all(GlobalContext *global)
{
    for (struct NifCollectionDefListItem *item = nif_collection_list; item != NULL; item = item->next) {
        if (item->def->nif_collection_init_cb) {
            item->def->nif_collection_init_cb(global);
        }
    }
}

void nif_collection_destroy_all(GlobalContext *global)
{
    for (struct NifCollectionDefListItem *item = nif_collection_list; item != NULL; item = item->next) {
        if (item->def->nif_collection_destroy_cb) {
            item->def->nif_collection_destroy_cb(global);
        }
    }
}

const struct Nif *nif_collection_resolve_nif(const char *name)
{
    for (struct NifCollectionDefListItem *item = nif_collection_list; item != NULL; item = item->next) {
        const struct Nif *res = item->def->nif_collection_resolve_nif_cb(name);
        if (res) {
            return res;
        }
    }
    return NULL;
}

// ---- libc ----------------------------------------------------------------

// abort() and exit() end here. The VM is the whole watch: treat it as a
// fatal error, which logs (and, on hardware, coredumps) and resets.
[[noreturn]] void _exit(int status)
{
    printf("sandos: _exit(%d)\n", status);
    pbl_fatal_error_handler((uintptr_t) __builtin_return_address(0));
}
