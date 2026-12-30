/*
 * sandos_accel: accelerometer gestures the driver detects in hardware.
 *
 *   sandos_accel:subscribe() -> ok | {error, Errno}
 *       Turns shake and double tap detection on. The caller receives
 *       {sandos_accel, {shake | double_tap, Axis, Direction}} with Axis x | y | z
 *       and Direction 1 or -1.
 *
 * Raw samples (for apps that want them) are not exposed yet.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include <string.h>

#include <pbl/drivers/sensor.h>
#include <pbl/kernel/reboot.h>

#include <context.h>
#include <defaultatoms.h>
#include <globalcontext.h>
#include <memory.h>
#include <nifs.h>
#include <term.h>

#include "bindings.h"
#include "pebbleos_sys.h"

static GlobalContext *s_glb;
static int32_t s_pid;
static struct EventListener s_listener;

// Driver context: only post.
static void accel_event(const struct pbl_sensor *sensor, const struct pbl_sensor_event *event, void *user_data)
{
    UNUSED(sensor);
    UNUSED(user_data);
    struct sandos_event ev = {
        .listener = &s_listener,
        // Axis modifiers run X, Y, Z from PBL_SENSOR_MOD_X: 0..2 here.
        .a = ((uint32_t) event->type << 8) | (uint32_t) (event->mod - PBL_SENSOR_MOD_X),
        .b = (uint32_t) event->direction,
    };
    sys_post_event(s_glb, &ev);
}

static const struct pbl_sensor_listener s_accel_listener = { .event = accel_event };

static EventListener *accel_handler(GlobalContext *glb, EventListener *listener)
{
    if (!s_pid) {
        return listener;
    }
    struct PebbleOSPlatformData *platform = glb->platform_data;
    uint32_t type = platform->current_event.a >> 8;
    uint32_t axis = platform->current_event.a & 0xFF;
    int32_t dir = (int32_t) platform->current_event.b;
    static const char *const axes[] = { ATOM_STR("\x1", "x"), ATOM_STR("\x1", "y"), ATOM_STR("\x1", "z") };

    BEGIN_WITH_STACK_HEAP(TUPLE_SIZE(3) + TUPLE_SIZE(2), heap);
    term inner = term_alloc_tuple(3, &heap);
    term_put_tuple_element(inner, 0, type == PBL_SENSOR_EVENT_SHAKE
            ? globalcontext_make_atom(glb, ATOM_STR("\x5", "shake"))
            : globalcontext_make_atom(glb, ATOM_STR("\xa", "double_tap")));
    term_put_tuple_element(inner, 1, globalcontext_make_atom(glb, axes[axis < 3 ? axis : 2]));
    term_put_tuple_element(inner, 2, term_from_int(dir < 0 ? -1 : 1));
    term msg = term_alloc_tuple(2, &heap);
    term_put_tuple_element(msg, 0, globalcontext_make_atom(glb, ATOM_STR("\xc", "sandos_accel")));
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
    int ret = pbl_sensor_set_listener(ACCEL, &s_accel_listener);
    if (ret == 0) {
        ret = pbl_sensor_set_event(ACCEL, PBL_SENSOR_EVENT_SHAKE, true);
    }
    if (ret == 0) {
        ret = pbl_sensor_set_event(ACCEL, PBL_SENSOR_EVENT_DOUBLE_TAP, true);
    }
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

// sandos_accel:shake(true | false) -> ok | error. On once subscribed.
static term nif_shake(Context *ctx, int argc, term argv[])
{
    UNUSED(ctx);
    UNUSED(argc);
    int ret = pbl_sensor_set_event(ACCEL, PBL_SENSOR_EVENT_SHAKE, argv[0] == TRUE_ATOM);
    return ret == 0 ? OK_ATOM : ERROR_ATOM;
}

// The sensor has power when the SoC is off.
static void power_off_prepare(enum pbl_sys_off_mode mode, void *user_data)
{
    UNUSED(mode);
    UNUSED(user_data);
    (void) pbl_sensor_set_event(ACCEL, PBL_SENSOR_EVENT_SHAKE, false);
    (void) pbl_sensor_set_event(ACCEL, PBL_SENSOR_EVENT_DOUBLE_TAP, false);
}

PBL_SYS_OFF_HANDLER_DEFINE(sandos_accel, PBL_SYS_OFF_POWER_OFF_PREPARE, PBL_SYS_OFF_PRIO_HIGH, power_off_prepare,
    NULL);

static const struct Nif shake_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_shake };
static const struct Nif subscribe_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_subscribe };

const struct Nif *sandos_accel_get_nif(const char *name)
{
    if (strcmp(name, "sandos_accel:shake/1") == 0) {
        return &shake_nif;
    }
    return strcmp(name, "sandos_accel:subscribe/0") == 0 ? &subscribe_nif : NULL;
}

void sandos_accel_init(GlobalContext *glb)
{
    s_glb = glb;
    s_listener.handler = accel_handler;
    s_listener.key = &s_listener;
    sys_register_static_listener(glb, &s_listener);
}
