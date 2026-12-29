/*
 * sandos_time: wall clock ticks and clock access.
 *
 *   sandos_time:start_ticks(UnitSeconds) -> ok | {error, Reason}
 *       The calling process receives {sandos_tick, UnitSeconds, UtcSeconds}
 *       at every boundary of the wall clock's UnitSeconds (1 = every second,
 *       60 = every minute). One process per unit; starting again moves the
 *       ticks to the new caller.
 *   sandos_time:stop_ticks(UnitSeconds) -> ok
 *   sandos_time:utc_ms() -> integer()      wall clock, ms since the epoch
 *   sandos_time:set_utc(Seconds) -> ok     sets the wall clock and the RTC
 *
 * Ticks come from pbl_wallclock_work on the system work queue: the kernel
 * wakes once per boundary for all of them, and never polls.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include <string.h>

#include <pbl/kernel/time.h>
#include <pbl/kernel/work.h>
#include <pbl/util/misc.h>
#ifdef CONFIG_RTC
#include <pbl/drivers/rtc.h>
#endif

#include <context.h>
#include <defaultatoms.h>
#include <globalcontext.h>
#include <memory.h>
#include <nifs.h>
#include <term.h>

#include "bindings.h"
#include "pebbleos_sys.h"

#define MAX_TICK_SLOTS 4

struct tick_slot
{
    struct pbl_wallclock_work work;
    struct EventListener listener;
    uint32_t unit_s;
    int32_t pid; /* 0 when free */
};

static struct tick_slot s_slots[MAX_TICK_SLOTS];
static GlobalContext *s_glb;

// Work queue thread: hand the tick to the scheduler thread.
static void tick_work(struct pbl_work *work)
{
    struct tick_slot *slot = PBL_CONTAINER_OF(work, struct tick_slot, work.work);
    struct sandos_event ev = {
        .listener = slot,
        .a = (uint32_t) (pbl_realtime_ms() / 1000),
        .b = slot->unit_s,
    };
    sys_post_event(s_glb, &ev);
}

// Scheduler thread.
static EventListener *tick_handler(GlobalContext *glb, EventListener *listener)
{
    struct tick_slot *slot = PBL_CONTAINER_OF(listener, struct tick_slot, listener);
    struct PebbleOSPlatformData *platform = glb->platform_data;
    if (slot->pid == 0 || platform->current_event.b != slot->unit_s) {
        return listener; // stale event from a stopped or reused slot
    }
    BEGIN_WITH_STACK_HEAP(TUPLE_SIZE(3) + BOXED_INT64_SIZE, heap);
    term msg = term_alloc_tuple(3, &heap);
    term_put_tuple_element(msg, 0, globalcontext_make_atom(glb, ATOM_STR("\xb", "sandos_tick")));
    term_put_tuple_element(msg, 1, term_from_int(slot->unit_s));
    term_put_tuple_element(msg, 2, term_make_maybe_boxed_int64(platform->current_event.a, &heap));
    globalcontext_send_message(glb, slot->pid, msg);
    END_WITH_STACK_HEAP(heap, glb);
    return listener;
}

static struct tick_slot *find_slot(uint32_t unit_s)
{
    for (int i = 0; i < MAX_TICK_SLOTS; i++) {
        if (s_slots[i].pid && s_slots[i].unit_s == unit_s) {
            return &s_slots[i];
        }
    }
    return NULL;
}

static term nif_start_ticks(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (!term_is_integer(argv[0]) || term_to_int(argv[0]) <= 0) {
        RAISE_ERROR(BADARG_ATOM);
    }
    uint32_t unit_s = (uint32_t) term_to_int(argv[0]);
    struct tick_slot *slot = find_slot(unit_s);
    if (slot) {
        slot->pid = ctx->process_id;
        return OK_ATOM;
    }
    for (int i = 0; i < MAX_TICK_SLOTS; i++) {
        if (s_slots[i].pid == 0) {
            slot = &s_slots[i];
            break;
        }
    }
    if (!slot) {
        if (UNLIKELY(memory_ensure_free(ctx, TUPLE_SIZE(2)) != MEMORY_GC_OK)) {
            RAISE_ERROR(OUT_OF_MEMORY_ATOM);
        }
        term err = term_alloc_tuple(2, &ctx->heap);
        term_put_tuple_element(err, 0, ERROR_ATOM);
        term_put_tuple_element(err, 1, globalcontext_make_atom(ctx->global, ATOM_STR("\xe", "too_many_ticks")));
        return err;
    }
    slot->unit_s = unit_s;
    slot->pid = ctx->process_id;
    slot->listener.handler = tick_handler;
    slot->listener.key = slot;
    sys_register_static_listener(ctx->global, &slot->listener);
    pbl_wallclock_work_init(&slot->work, tick_work);
    pbl_wallclock_work_start(&pbl_sys_workq, &slot->work, unit_s, 1);
    return OK_ATOM;
}

static term nif_stop_ticks(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (!term_is_integer(argv[0])) {
        RAISE_ERROR(BADARG_ATOM);
    }
    struct tick_slot *slot = find_slot((uint32_t) term_to_int(argv[0]));
    if (slot) {
        pbl_wallclock_work_stop(&slot->work);
        pbl_work_cancel_sync(&slot->work.work);
        sys_unregister_listener(ctx->global, &slot->listener);
        slot->pid = 0;
    }
    return OK_ATOM;
}

static term nif_utc_ms(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    if (UNLIKELY(memory_ensure_free(ctx, BOXED_INT64_SIZE) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    return term_make_maybe_boxed_int64((avm_int64_t) pbl_realtime_ms(), &ctx->heap);
}

static term nif_set_utc(Context *ctx, int argc, term argv[])
{
    UNUSED(ctx);
    UNUSED(argc);
    if (!term_is_any_integer(argv[0])) {
        RAISE_ERROR(BADARG_ATOM);
    }
    time_t t = (time_t) term_maybe_unbox_int64(argv[0]);
    pbl_realtime_set(t);
#ifdef CONFIG_RTC
    pbl_rtc_set_time(RTC, t);
#endif
    return OK_ATOM;
}

static const struct Nif start_ticks_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_start_ticks };
static const struct Nif stop_ticks_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_stop_ticks };
static const struct Nif utc_ms_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_utc_ms };
static const struct Nif set_utc_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_set_utc };

const struct Nif *sandos_time_get_nif(const char *name)
{
    if (strncmp(name, "sandos_time:", 12) != 0) {
        return NULL;
    }
    name += 12;
    if (strcmp(name, "start_ticks/1") == 0) {
        return &start_ticks_nif;
    }
    if (strcmp(name, "stop_ticks/1") == 0) {
        return &stop_ticks_nif;
    }
    if (strcmp(name, "utc_ms/0") == 0) {
        return &utc_ms_nif;
    }
    if (strcmp(name, "set_utc/1") == 0) {
        return &set_utc_nif;
    }
    return NULL;
}

void sandos_time_init(GlobalContext *glb)
{
    s_glb = glb;
}
