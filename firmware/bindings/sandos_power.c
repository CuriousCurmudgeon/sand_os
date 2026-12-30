/*
 * sandos_power: backlight, vibration motor, charger.
 *
 *   sandos_power:backlight(Brightness) -> ok | {error, Errno}   0..100
 *   sandos_power:vibe(Strength) -> ok | {error, Errno}          0..100, 0 stops
 *   sandos_power:battery() -> {MilliVolts, MicroAmps, MilliCelsius, Status, Plugged}
 *                        | {error, Errno}
 *       MicroAmps is positive while discharging. Status is unknown | full |
 *       trickle | constant_current | constant_voltage. Plugged is a boolean.
 *   sandos_power:charge() -> 0..100 | undefined | {error, Errno}
 *       Percent, from a fuel gauge that takes in the last battery/0. Call it
 *       after battery/0, about once a minute. undefined without a fuel gauge.
 *   sandos_power:asleep() -> 0..1000 | undefined
 *       Time in the SoC's deepest idle state since boot, in thousandths.
 *   sandos_power:idle_times() -> {UpMs, [Ms]} | undefined
 *       Time since boot, and in each idle state since then, lightest first.
 *   sandos_power:wakes() -> [{Cause, Count, Ms}]
 *       What woke the SoC from its deepest idle state since boot, how often,
 *       and the time until it was back in it. Cause is {pin, N}, {irq, N},
 *       or {aon, N}: an always-on block source with no interrupt pending.
 *   sandos_power:subscribe() -> ok
 *       The caller receives {sandos_power, {charger, plugged | unplugged}} when
 *       external power comes or goes, and answers to light/0.
 *   sandos_power:light() -> ok | {error, Errno}
 *       Measures the light around, which takes 100 ms or more: the subscriber
 *       gets {sandos_power, {light, Lux | undefined}}.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include <stdio.h>
#include <string.h>

#ifdef CONFIG_CPU_IDLE
#include <pbl/kernel/idle.h>
#include <pbl/kernel/time.h>
#endif
#ifdef CONFIG_BACKLIGHT
#include <pbl/drivers/backlight.h>
#endif
#ifdef CONFIG_ALS
#include <pbl/drivers/als.h>
#include <pbl/kernel/work.h>
#endif
#ifdef CONFIG_HAPTICS
#include <pbl/drivers/haptics.h>
#endif
#ifdef CONFIG_CHARGER
#include <pbl/drivers/power/charger.h>
#endif
#include <pbl/kernel/reboot.h>

#include <context.h>
#include <defaultatoms.h>
#include <globalcontext.h>
#include <memory.h>
#include <nifs.h>
#include <term.h>

#include "bindings.h"
#include "pebbleos_sys.h"
#include "wakes.h"
#ifdef CONFIG_SANDOS_FUEL_GAUGE
#include "gauge.h"
#endif

static GlobalContext *s_glb;
static int32_t s_pid;
static struct EventListener s_listener;

// An event's a; b is its value.
enum
{
    EVENT_CHARGER,
    EVENT_LIGHT,
};

static term result(Context *ctx, int ret)
{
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

static term nif_backlight(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (!term_is_integer(argv[0]) || term_to_int(argv[0]) < 0 || term_to_int(argv[0]) > 100) {
        RAISE_ERROR(BADARG_ATOM);
    }
#ifdef CONFIG_BACKLIGHT
    return result(ctx, pbl_backlight_set_brightness(BACKLIGHT, (uint8_t) term_to_int(argv[0])));
#else
    return result(ctx, -134 /* ENOTSUP */);
#endif
}

// Both have their own chips, which carry on when the SoC is off.
static void power_off_prepare(enum pbl_sys_off_mode mode, void *user_data)
{
    UNUSED(mode);
    UNUSED(user_data);
#ifdef CONFIG_BACKLIGHT
    printf("sandos_power: backlight off (%d)\n", pbl_backlight_set_brightness(BACKLIGHT, 0));
#endif
#ifdef CONFIG_HAPTICS
    printf("sandos_power: vibration off (%d)\n", pbl_haptics_off(HAPTICS));
#endif
}

PBL_SYS_OFF_HANDLER_DEFINE(sandos_power, PBL_SYS_OFF_POWER_OFF_PREPARE, PBL_SYS_OFF_PRIO_HIGH, power_off_prepare,
    NULL);

static term nif_vibe(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (!term_is_integer(argv[0]) || term_to_int(argv[0]) < 0 || term_to_int(argv[0]) > 100) {
        RAISE_ERROR(BADARG_ATOM);
    }
#ifdef CONFIG_HAPTICS
    uint8_t strength = (uint8_t) term_to_int(argv[0]);
    return result(ctx, strength == 0 ? pbl_haptics_off(HAPTICS) : pbl_haptics_on(HAPTICS, strength));
#else
    return result(ctx, -134);
#endif
}

#ifdef CONFIG_SANDOS_FUEL_GAUGE
// The last battery/0, for charge/0.
static struct pbl_charger_measurements s_measured;
static enum pbl_charger_status s_status;
static bool s_online, s_have_measured;
#endif

static term nif_battery(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
#ifdef CONFIG_CHARGER
    struct pbl_charger_measurements m;
    enum pbl_charger_status status = PBL_CHARGER_STATUS_UNKNOWN;
    bool online = false;
    int ret = pbl_charger_get_measurements(CHARGER, &m);
    if (ret != 0) {
        return result(ctx, ret);
    }
    (void) pbl_charger_get_status(CHARGER, &status);
    (void) pbl_charger_is_online(CHARGER, &online);
#ifdef CONFIG_SANDOS_FUEL_GAUGE
    s_measured = m;
    s_status = status;
    s_online = online;
    s_have_measured = true;
#endif

    static const char *const statuses[] = {
        ATOM_STR("\x7", "unknown"), ATOM_STR("\x4", "full"), ATOM_STR("\x7", "trickle"),
        ATOM_STR("\x10", "constant_current"), ATOM_STR("\x10", "constant_voltage"),
    };
    if (UNLIKELY(memory_ensure_free(ctx, TUPLE_SIZE(5)) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    term t = term_alloc_tuple(5, &ctx->heap);
    term_put_tuple_element(t, 0, term_from_int(m.voltage_mv));
    term_put_tuple_element(t, 1, term_from_int(m.current_ua));
    term_put_tuple_element(t, 2, term_from_int(m.temp_mc));
    term_put_tuple_element(t, 3,
        globalcontext_make_atom(ctx->global, statuses[(unsigned) status < 5 ? status : 0]));
    term_put_tuple_element(t, 4, online ? TRUE_ATOM : FALSE_ATOM);
    return t;
#else
    return result(ctx, -134);
#endif
}

static term nif_charge(Context *ctx, int argc, term argv[])
{
    UNUSED(ctx);
    UNUSED(argc);
    UNUSED(argv);
#ifdef CONFIG_SANDOS_FUEL_GAUGE
    if (s_have_measured) {
        int percent = gauge_update(&s_measured, s_status, s_online);
        return percent >= 0 ? term_from_int(percent) : result(ctx, percent);
    }
#endif
    return UNDEFINED_ATOM;
}

#ifdef CONFIG_CHARGER
// Thread context, with the charger's lock held: only post.
static void online_changed(const struct pbl_charger *charger, struct pbl_charger_listener *listener)
{
    UNUSED(listener);
    bool online = false;
    (void) pbl_charger_is_online(charger, &online);
    struct sandos_event ev = { .listener = &s_listener, .a = EVENT_CHARGER, .b = online };
    sys_post_event(s_glb, &ev);
}

static struct pbl_charger_listener s_charger_listener = { .online_changed = online_changed };
#endif

#define LIGHT_UNKNOWN UINT32_MAX

#ifdef CONFIG_ALS
// System work queue: the sensor takes 100 ms for a sample.
static void measure_light(void *data)
{
    UNUSED(data);
    uint32_t level;
    // Not corrected for what the screen shows in front of the sensor: that
    // only ever raises it, and stock too rather lights up once too often.
    bool ok = pbl_als_read(ALS, &level) == 0;
    struct sandos_event ev = {
        .listener = &s_listener,
        .a = EVENT_LIGHT,
        .b = ok ? pbl_als_to_lux(ALS, level) : LIGHT_UNKNOWN,
    };
    sys_post_event(s_glb, &ev);
}
#endif

static term nif_light(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
#ifdef CONFIG_ALS
    if (pbl_als_is_ready(ALS)) {
        pbl_sys_work_call(measure_light, NULL);
        return OK_ATOM;
    }
#endif
    return result(ctx, -134 /* ENOTSUP */);
}

static EventListener *power_handler(GlobalContext *glb, EventListener *listener)
{
    if (!s_pid) {
        return listener;
    }
    struct PebbleOSPlatformData *platform = glb->platform_data;
    BEGIN_WITH_STACK_HEAP(TUPLE_SIZE(2) * 2, heap);
    term inner = term_alloc_tuple(2, &heap);
    uint32_t value = platform->current_event.b;
    if (platform->current_event.a == EVENT_LIGHT) {
        term_put_tuple_element(inner, 0, globalcontext_make_atom(glb, ATOM_STR("\x5", "light")));
        term_put_tuple_element(inner, 1,
            value == LIGHT_UNKNOWN ? UNDEFINED_ATOM : term_from_int((avm_int_t) value));
    } else {
        term_put_tuple_element(inner, 0, globalcontext_make_atom(glb, ATOM_STR("\x7", "charger")));
        term_put_tuple_element(inner, 1, value
                ? globalcontext_make_atom(glb, ATOM_STR("\x7", "plugged"))
                : globalcontext_make_atom(glb, ATOM_STR("\x9", "unplugged")));
    }
    term msg = term_alloc_tuple(2, &heap);
    term_put_tuple_element(msg, 0, globalcontext_make_atom(glb, ATOM_STR("\xc", "sandos_power")));
    term_put_tuple_element(msg, 1, inner);
    globalcontext_send_message(glb, s_pid, msg);
    END_WITH_STACK_HEAP(heap, glb);
    return listener;
}

static term nif_subscribe(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    s_pid = ctx->process_id;
    return OK_ATOM;
}

static term nif_asleep(Context *ctx, int argc, term argv[])
{
    UNUSED(ctx);
    UNUSED(argc);
    UNUSED(argv);
#ifdef CONFIG_CPU_IDLE
    uint64_t up_us = pbl_uptime_us();
    uint64_t asleep_us = pbl_idle_residency_us((pbl_idle_state_id_t) (pbl_soc_num_idle_states - 1));
    if (up_us > 0) {
        uint64_t part = asleep_us * 1000U / up_us;
        return term_from_int((int) (part > 1000U ? 1000U : part));
    }
#endif
    return UNDEFINED_ATOM;
}

static term nif_idle_times(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
#ifdef CONFIG_CPU_IDLE
    int n = (int) pbl_soc_num_idle_states;
    if (UNLIKELY(memory_ensure_free(ctx, LIST_SIZE(n, BOXED_INT64_SIZE) + TUPLE_SIZE(2) + BOXED_INT64_SIZE)
            != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    term list = term_nil();
    for (int i = n - 1; i >= 0; i--) {
        avm_int64_t ms = (avm_int64_t) (pbl_idle_residency_us((pbl_idle_state_id_t) i) / 1000U);
        list = term_list_prepend(term_make_maybe_boxed_int64(ms, &ctx->heap), list, &ctx->heap);
    }
    term t = term_alloc_tuple(2, &ctx->heap);
    term_put_tuple_element(t, 0,
        term_make_maybe_boxed_int64((avm_int64_t) (pbl_uptime_us() / 1000U), &ctx->heap));
    term_put_tuple_element(t, 1, list);
    return t;
#else
    UNUSED(ctx);
    return UNDEFINED_ATOM;
#endif
}

static term nif_wakes(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    int n = 0;
    for (int i = 0; i < WAKES_NUM; i++) {
        n += wakes_get(i)->count != 0;
    }
    if (UNLIKELY(memory_ensure_free(ctx,
            LIST_SIZE(n, TUPLE_SIZE(3) + TUPLE_SIZE(2) + 2 * BOXED_INT64_SIZE)) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    term irq = globalcontext_make_atom(ctx->global, ATOM_STR("\x3", "irq"));
    term pin = globalcontext_make_atom(ctx->global, ATOM_STR("\x3", "pin"));
    term aon = globalcontext_make_atom(ctx->global, ATOM_STR("\x3", "aon"));
    term list = term_nil();
    for (int i = 0; i < WAKES_NUM; i++) {
        const struct wake_cause *c = wakes_get(i);
        if (c->count == 0) {
            continue;
        }
        term cause = term_alloc_tuple(2, &ctx->heap);
        term kind = irq;
        int number = i;
        if (i >= WAKES_IRQS + WAKES_PINS) {
            kind = aon;
            number = i - WAKES_IRQS - WAKES_PINS;
        } else if (i >= WAKES_IRQS) {
            kind = pin;
            number = i - WAKES_IRQS;
        }
        term_put_tuple_element(cause, 0, kind);
        term_put_tuple_element(cause, 1, term_from_int(number));
        term t = term_alloc_tuple(3, &ctx->heap);
        term_put_tuple_element(t, 0, cause);
        term_put_tuple_element(t, 1, term_make_maybe_boxed_int64(c->count, &ctx->heap));
        term_put_tuple_element(t, 2,
            term_make_maybe_boxed_int64((avm_int64_t) (c->us / 1000U), &ctx->heap));
        list = term_list_prepend(t, list, &ctx->heap);
    }
    return list;
}

static const struct Nif idle_times_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_idle_times };
static const struct Nif wakes_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_wakes };
static const struct Nif asleep_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_asleep };
static const struct Nif backlight_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_backlight };
static const struct Nif light_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_light };
static const struct Nif vibe_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_vibe };
static const struct Nif battery_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_battery };
static const struct Nif charge_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_charge };
static const struct Nif subscribe_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_subscribe };

const struct Nif *sandos_power_get_nif(const char *name)
{
    if (strncmp(name, "sandos_power:", 13) != 0) {
        return NULL;
    }
    name += 13;
    if (strcmp(name, "backlight/1") == 0) {
        return &backlight_nif;
    }
    if (strcmp(name, "light/0") == 0) {
        return &light_nif;
    }
    if (strcmp(name, "vibe/1") == 0) {
        return &vibe_nif;
    }
    if (strcmp(name, "battery/0") == 0) {
        return &battery_nif;
    }
    if (strcmp(name, "charge/0") == 0) {
        return &charge_nif;
    }
    if (strcmp(name, "idle_times/0") == 0) {
        return &idle_times_nif;
    }
    if (strcmp(name, "wakes/0") == 0) {
        return &wakes_nif;
    }
    if (strcmp(name, "asleep/0") == 0) {
        return &asleep_nif;
    }
    if (strcmp(name, "subscribe/0") == 0) {
        return &subscribe_nif;
    }
    return NULL;
}

void sandos_power_init(GlobalContext *glb)
{
    s_glb = glb;
    wakes_init();
    s_listener.handler = power_handler;
    s_listener.key = &s_listener;
    sys_register_static_listener(glb, &s_listener);
#ifdef CONFIG_CHARGER
    pbl_charger_add_listener(CHARGER, &s_charger_listener);
    // The driver starts with charging off, and leaves turning it on to the
    // firmware. The charger does the rest: current, end of charge, and the
    // battery's temperature limit.
    int ret = pbl_charger_enable(CHARGER, true);
    if (ret != 0) {
        printf("sandos_power: cannot turn charging on (%d)\n", ret);
    }
#endif
}
