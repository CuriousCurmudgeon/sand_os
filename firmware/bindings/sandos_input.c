/*
 * sandos_input: buttons, touch and gestures.
 *
 *   sandos_input:subscribe() -> ok
 *       The calling process receives, from then on (one subscriber; a new
 *       call moves the events to the new caller):
 *         {sandos_input, {button, up | down | select | back, pressed | released}}
 *         {sandos_input, {touch, down | move | up, X, Y}}
 *         {sandos_input, {gesture, tap | double_tap | palm}}
 *
 * Input callbacks run in the context of the report, possibly an interrupt,
 * so they only post events; the messages are built on the scheduler thread.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include <string.h>

#include <stdio.h>

#ifdef CONFIG_TOUCH
#include <pbl/drivers/input/touch.h>
#endif
#include <pbl/input/input.h>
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
static struct EventListener s_listener;
static int32_t s_pid;

// Touch state, on the scheduler thread.
static int s_x, s_y;
static bool s_touching, s_touch_changed, s_contact_changed;

static void input_cb(const struct pbl_input_event *evt, void *user_data)
{
    (void) user_data;
    if (!s_glb || !s_pid) {
        return;
    }
    struct sandos_event ev = {
        .listener = &s_listener,
        .a = ((uint32_t) evt->type << 24) | ((uint32_t) evt->sync << 16) | evt->code,
        .b = (uint32_t) evt->value,
    };
    sys_post_event(s_glb, &ev);
}
PBL_INPUT_CALLBACK_DEFINE(input_cb, NULL);

static term button_atom(GlobalContext *glb, uint16_t code)
{
    switch (code) {
        case PBL_INPUT_KEY_UP:
            return globalcontext_make_atom(glb, ATOM_STR("\x2", "up"));
        case PBL_INPUT_KEY_DOWN:
            return globalcontext_make_atom(glb, ATOM_STR("\x4", "down"));
        case PBL_INPUT_KEY_SELECT:
            return globalcontext_make_atom(glb, ATOM_STR("\x6", "select"));
        case PBL_INPUT_KEY_BACK:
            return globalcontext_make_atom(glb, ATOM_STR("\x4", "back"));
        default:
            return term_invalid_term();
    }
}

// Sends {sandos_input, {Kind, A, B}} or, with arity 4, {sandos_input, {Kind, A, B, C}}.
static void send(GlobalContext *glb, term kind, term a, term b, term c, int arity)
{
    BEGIN_WITH_STACK_HEAP(TUPLE_SIZE(2) + TUPLE_SIZE(4), heap);
    term inner = term_alloc_tuple(arity, &heap);
    term_put_tuple_element(inner, 0, kind);
    term_put_tuple_element(inner, 1, a);
    term_put_tuple_element(inner, 2, b);
    if (arity == 4) {
        term_put_tuple_element(inner, 3, c);
    }
    term msg = term_alloc_tuple(2, &heap);
    term_put_tuple_element(msg, 0, globalcontext_make_atom(glb, ATOM_STR("\xc", "sandos_input")));
    term_put_tuple_element(msg, 1, inner);
    globalcontext_send_message(glb, s_pid, msg);
    END_WITH_STACK_HEAP(heap, glb);
}

static EventListener *input_handler(GlobalContext *glb, EventListener *listener)
{
    if (!s_pid) {
        return listener;
    }
    struct PebbleOSPlatformData *platform = glb->platform_data;
    uint32_t a = platform->current_event.a;
    int32_t value = (int32_t) platform->current_event.b;
    enum pbl_input_type type = (enum pbl_input_type) (a >> 24);
    bool sync = (a >> 16) & 1;
    uint16_t code = a & 0xFFFF;

    switch (type) {
        case PBL_INPUT_EV_KEY:
            if (code == PBL_INPUT_BTN_TOUCH) {
                // Reported with every sample, not only when it changes.
                bool touching = value != 0;
                s_contact_changed |= touching != s_touching;
                s_touching = touching;
            } else {
                term button = button_atom(glb, code);
                if (!term_is_invalid_term(button)) {
                    term state = value ? globalcontext_make_atom(glb, ATOM_STR("\x7", "pressed"))
                                       : globalcontext_make_atom(glb, ATOM_STR("\x8", "released"));
                    send(glb, globalcontext_make_atom(glb, ATOM_STR("\x6", "button")), button, state,
                        term_nil(), 3);
                }
            }
            break;
        case PBL_INPUT_EV_ABS:
            if (code == PBL_INPUT_ABS_X) {
                s_x = value;
            } else if (code == PBL_INPUT_ABS_Y) {
                s_y = value;
            }
            s_touch_changed = true;
            break;
        case PBL_INPUT_EV_GES: {
            term g;
            if (code == PBL_INPUT_GES_TAP) {
                g = globalcontext_make_atom(glb, ATOM_STR("\x3", "tap"));
            } else if (code == PBL_INPUT_GES_DOUBLE_TAP) {
                g = globalcontext_make_atom(glb, ATOM_STR("\xa", "double_tap"));
            } else {
                g = globalcontext_make_atom(glb, ATOM_STR("\x4", "palm"));
            }
            BEGIN_WITH_STACK_HEAP(TUPLE_SIZE(2) * 2, heap);
            term inner = term_alloc_tuple(2, &heap);
            term_put_tuple_element(inner, 0, globalcontext_make_atom(glb, ATOM_STR("\x7", "gesture")));
            term_put_tuple_element(inner, 1, g);
            term msg = term_alloc_tuple(2, &heap);
            term_put_tuple_element(msg, 0, globalcontext_make_atom(glb, ATOM_STR("\xc", "sandos_input")));
            term_put_tuple_element(msg, 1, inner);
            globalcontext_send_message(glb, s_pid, msg);
            END_WITH_STACK_HEAP(heap, glb);
            break;
        }
        default:
            break;
    }

    if (sync && (s_touch_changed || s_contact_changed)) {
        term phase;
        if (s_contact_changed) {
            phase = s_touching ? globalcontext_make_atom(glb, ATOM_STR("\x4", "down"))
                               : globalcontext_make_atom(glb, ATOM_STR("\x2", "up"));
        } else {
            phase = globalcontext_make_atom(glb, ATOM_STR("\x4", "move"));
        }
        send(glb, globalcontext_make_atom(glb, ATOM_STR("\x5", "touch")), phase, term_from_int(s_x),
            term_from_int(s_y), 4);
        s_touch_changed = false;
        s_contact_changed = false;
    }
    return listener;
}

static term nif_subscribe(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    s_pid = ctx->process_id;
    return OK_ATOM;
}

static const struct Nif subscribe_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_subscribe };

// sandos_input:touch(true | false) -> ok | error. On at boot.
static term nif_touch(Context *ctx, int argc, term argv[])
{
    UNUSED(ctx);
    UNUSED(argc);
#ifdef CONFIG_TOUCH
    int ret = argv[0] == TRUE_ATOM ? pbl_touch_enable(TOUCH) : pbl_touch_disable(TOUCH);
    return ret == 0 ? OK_ATOM : ERROR_ATOM;
#else
    UNUSED(argv);
    return ERROR_ATOM;
#endif
}

#ifdef CONFIG_TOUCH
// The touchscreen has power when the SoC is off.
static void power_off_prepare(enum pbl_sys_off_mode mode, void *user_data)
{
    UNUSED(mode);
    UNUSED(user_data);
    (void) pbl_touch_disable(TOUCH);
}

PBL_SYS_OFF_HANDLER_DEFINE(sandos_input, PBL_SYS_OFF_POWER_OFF_PREPARE, PBL_SYS_OFF_PRIO_HIGH, power_off_prepare,
    NULL);
#endif

static const struct Nif touch_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_touch };

const struct Nif *sandos_input_get_nif(const char *name)
{
    if (strcmp(name, "sandos_input:touch/1") == 0) {
        return &touch_nif;
    }
    if (strcmp(name, "sandos_input:subscribe/0") == 0) {
        return &subscribe_nif;
    }
    return NULL;
}

void sandos_input_init(GlobalContext *glb)
{
    s_listener.handler = input_handler;
    s_listener.key = &s_listener;
    sys_register_static_listener(glb, &s_listener);
    s_glb = glb;
#ifdef CONFIG_TOUCH
    // The touchscreen is off until it has a user. The controller sleeps by
    // itself between touches.
    int ret = pbl_touch_enable(TOUCH);
    if (ret != 0) {
        printf("sandos_input: cannot turn the touchscreen on (%d)\n", ret);
    }
#endif
}
