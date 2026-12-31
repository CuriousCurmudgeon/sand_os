/*
 * The PebbleOS side of sandos_pp: the protocol's main thread, the endpoints
 * forwarded to Elixir and the session listener.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "sandos_pp_link.h"

#include <errno.h>

#include <pbl/bluetooth/responsiveness.h>
#include <pbl/kernel/thread.h>
#include <pbl/kernel/work.h>
#include <pbl/pp/endpoint.h>
#include <pbl/pp/main.h>
#include <pbl/pp/protocol.h>
#include <pbl/pp/send.h>
#include <pbl/pp/session.h>

#define SEND_TIMEOUT_MS 100
#define MAIN_STACK_SIZE 4096
#define MAIN_CALLS 32

static sandos_pp_link_cb_t s_cb;

// PebbleOS's pp subsystem runs some handlers and session events on the
// protocol's main thread: a work queue of ours.
static PBL_WORKQ_DEFINE(s_main_q);
static PBL_WORK_POOL_DEFINE(s_main_pool, MAIN_CALLS);
static struct pbl_thread s_main_thread;
PBL_THREAD_STACK_DEFINE(s_main_stack, MAIN_STACK_SIZE);

void pbl_pp_main_call(void (*fn)(void *data), void *data)
{
    (void) pbl_work_call(&s_main_q, &s_main_pool, fn, data, PBL_FOREVER);
}

bool pbl_pp_main_is_current(void)
{
    return pbl_workq_is_current(&s_main_q);
}

// System work queue.
static void forward(struct pbl_pp_session *session, uint16_t endpoint, const uint8_t *data, size_t length)
{
    if (s_cb && session == pbl_pp_session_get_system()) {
        s_cb(SANDOS_PP_LINK_MESSAGE, endpoint, data, length);
    }
}

// Forwarded endpoints. PebbleOS's subsys/pp handles meta (0x0000) and the
// phone's version (0x0011) itself.
#define FORWARD(id)                                                                          \
    static void forward_##id(struct pbl_pp_session *session, const uint8_t *data, size_t len) \
    {                                                                                        \
        forward(session, id, data, len);                                                     \
    }                                                                                        \
    PBL_PP_ENDPOINT_DEFINE(id, forward_##id);

FORWARD(0x000b) // clock
FORWARD(0x0010) // system version
FORWARD(0x0012) // system message
FORWARD(0x0030) // app message
FORWARD(0x0034) // app run state
FORWARD(0x07d1) // ping
FORWARD(0x07d3) // reset
FORWARD(0x1389) // factory registry
FORWARD(0x1f40) // screenshot
FORWARD(0xb1db) // blob db
FORWARD(0xb2db) // blob db, written by the watch
FORWARD(0xbeef) // put bytes

static void session_cb(struct pbl_pp_session *session, enum pbl_pp_session_event event, void *user_data)
{
    (void) user_data;
    if (!s_cb || session != pbl_pp_session_get_system()) {
        return;
    }
    if (event == PBL_PP_SESSION_OPENED) {
        s_cb(SANDOS_PP_LINK_OPENED, 0, NULL, 0);
    } else if (event == PBL_PP_SESSION_CLOSED) {
        s_cb(SANDOS_PP_LINK_CLOSED, 0, NULL, 0);
    }
}

PBL_PP_SESSION_LISTENER_DEFINE(sandos_pp, session_cb, NULL);

void sandos_pp_link_start(sandos_pp_link_cb_t cb)
{
    s_cb = cb;
    const struct pbl_thread_attr attr = {
        .name = "pp_main",
        .entry = pbl_workq_thread,
        .arg = &s_main_q,
        .prio = CONFIG_KERNEL_MAIN_THREAD_PRIO,
        .privileged = true,
        .stack = s_main_stack,
        .stack_size = sizeof(s_main_stack),
    };
    pbl_thread_create(&s_main_thread, &attr);
    // A development tool on the console can open a session before main().
    if (pbl_pp_session_get_system()) {
        cb(SANDOS_PP_LINK_OPENED, 0, NULL, 0);
    }
}

int sandos_pp_link_send(uint16_t endpoint, const uint8_t *data, size_t length)
{
    struct pbl_pp_session *session = pbl_pp_session_get_system();
    if (!session) {
        return -ENOTCONN;
    }
    return pbl_pp_send(session, endpoint, data, length, SEND_TIMEOUT_MS);
}

void sandos_pp_link_fast(uint16_t seconds)
{
    static struct pbl_bt_responsiveness_req s_req;
    pbl_pp_session_set_responsiveness(pbl_pp_session_get_system(), &s_req,
        seconds ? PBL_BT_RESPONSE_TIME_MIN : PBL_BT_RESPONSE_TIME_MAX, seconds);
}

int sandos_pp_link_send_bulk(uint16_t endpoint, const uint8_t *data, size_t length)
{
    struct pbl_pp_session *session = pbl_pp_session_get_system();
    if (!session) {
        return -ENOTCONN;
    }
    struct pbl_pp_send_buffer *sb = pbl_pp_send_buffer_begin_bulk(session, endpoint, length, 0);
    if (!sb) {
        size_t max = pbl_pp_send_buffer_max_payload(session);
        return max == 0 ? -ENOTCONN : length > max ? -EMSGSIZE : -EAGAIN;
    }
    pbl_pp_send_buffer_write(sb, data, length);
    pbl_pp_send_buffer_end(sb);
    return 0;
}
