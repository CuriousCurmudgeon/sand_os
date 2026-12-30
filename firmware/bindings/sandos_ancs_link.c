/*
 * The PebbleOS side of sandos_ancs: the notifications of an iPhone, through
 * PebbleOS's client of the Apple Notification Center Service. It only
 * carries: what to ask, and what to do with the answers, is Elixir's
 * (SandOS.Ancs).
 *
 * Threads: the client reports on the NimBLE host task; whatever acts on it
 * runs on the protocol's main thread, as in sandos_bt_link.c.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "sandos_ancs_link.h"

#include <errno.h>
#include <stdbool.h>
#include <string.h>

#include <pbl/bluetooth/ancs.h>
#include <pbl/bluetooth/clients/ancs.h>
#include <pbl/kernel/malloc.h>
#include <pbl/pp/main.h>
#include <pbl/util/size.h>

#define APP_ID_MAX 128
#define TITLE_MAX 128
#define SUBTITLE_MAX 64
#define MESSAGE_MAX 512
#define DATE_LEN 15

static const struct pbl_bt_ancs_attr_req s_notif_attrs[] = {
    { .id = PBL_BT_ANCS_NOTIF_ATTR_APP_IDENTIFIER },
    { .id = PBL_BT_ANCS_NOTIF_ATTR_TITLE, .max_len = TITLE_MAX },
    { .id = PBL_BT_ANCS_NOTIF_ATTR_SUBTITLE, .max_len = SUBTITLE_MAX },
    { .id = PBL_BT_ANCS_NOTIF_ATTR_MESSAGE, .max_len = MESSAGE_MAX },
    // Not limited: iOS sends some with an odd length, which would fail the whole request.
    { .id = PBL_BT_ANCS_NOTIF_ATTR_DATE },
};

static const struct pbl_bt_ancs_attr_req s_app_attrs[] = {
    { .id = PBL_BT_ANCS_APP_ATTR_DISPLAY_NAME },
};

// The longest response: its header, then each attribute with its own.
PBL_BT_ANCS_CLIENT_DEFINE(s_client,
    5 + PBL_ARRAY_SIZE(s_notif_attrs) * sizeof(struct pbl_bt_ancs_attr) + APP_ID_MAX + TITLE_MAX + SUBTITLE_MAX
        + MESSAGE_MAX + 2 * DATE_LEN);

static sandos_ancs_link_cb_t s_cb;
static volatile bool s_found;

// ---- What the client reports. Host task. ----------------------------------

static void discovered(struct pbl_bt_ancs_client *client, int status)
{
    (void) client;
    s_found = status == 0;
    s_cb(SANDOS_ANCS_FOUND, status, NULL, 0);
}

static void subscribed(struct pbl_bt_ancs_client *client, enum pbl_bt_ancs_source source, bool enable, int status)
{
    (void) client;
    // The Notification Source is asked for last: with it, both are there.
    if (enable && (source == PBL_BT_ANCS_SOURCE_NOTIFICATION || status != 0)) {
        s_cb(SANDOS_ANCS_LISTENING, status, NULL, 0);
    }
}

static void put_uid(uint8_t *out, uint32_t uid)
{
    for (int i = 0; i < SANDOS_ANCS_UID_SIZE; i++) {
        out[i] = (uint8_t) (uid >> (8 * i));
    }
}

static void notification(struct pbl_bt_ancs_client *client, const struct pbl_bt_ancs_notif *notif)
{
    (void) client;
    uint8_t data[4 + SANDOS_ANCS_UID_SIZE] = { notif->event, notif->flags, notif->category, notif->category_count };
    put_uid(&data[4], notif->uid);
    s_cb(SANDOS_ANCS_NOTIFICATION, 0, data, sizeof(data));
}

// The attributes one after the other, as they came, after `prefix`.
static void deliver_attrs(enum sandos_ancs_event event, int status, const uint8_t *prefix, size_t prefix_len,
    const struct pbl_bt_ancs_attr *const *attrs, uint8_t num_attrs)
{
    size_t len = prefix_len;
    if (status != 0) {
        num_attrs = 0;
    }
    for (uint8_t i = 0; i < num_attrs; i++) {
        len += attrs[i] ? sizeof(*attrs[i]) + attrs[i]->len : 0;
    }
    uint8_t *data = len > 0 ? pbl_malloc(len) : NULL;
    if (len > 0 && !data) {
        return; // SandOS.Ancs times out and goes on
    }
    if (prefix_len > 0) {
        memcpy(data, prefix, prefix_len);
    }
    size_t at = prefix_len;
    for (uint8_t i = 0; i < num_attrs; i++) {
        if (attrs[i]) {
            size_t size = sizeof(*attrs[i]) + attrs[i]->len;
            memcpy(&data[at], attrs[i], size);
            at += size;
        }
    }
    s_cb(event, status, data, len);
    pbl_free(data);
}

static void notif_attrs(struct pbl_bt_ancs_client *client, int status, uint32_t uid,
    const struct pbl_bt_ancs_attr *const *attrs, uint8_t num_attrs)
{
    (void) client;
    uint8_t prefix[SANDOS_ANCS_UID_SIZE];
    put_uid(prefix, uid);
    deliver_attrs(SANDOS_ANCS_NOTIF_ATTRS, status, prefix, sizeof(prefix), attrs, num_attrs);
}

static void app_attrs(struct pbl_bt_ancs_client *client, int status, const struct pbl_bt_ancs_attr *const *attrs,
    uint8_t num_attrs)
{
    (void) client;
    deliver_attrs(SANDOS_ANCS_APP_ATTRS, status, NULL, 0, attrs, num_attrs);
}

static void action_performed(struct pbl_bt_ancs_client *client, int status, uint32_t uid)
{
    (void) client;
    (void) uid;
    s_cb(SANDOS_ANCS_PERFORMED, status, NULL, 0);
}

static const struct pbl_bt_ancs_client_cb s_client_cb = {
    .discovered = discovered,
    .subscribed = subscribed,
    .notification = notification,
    .notif_attrs = notif_attrs,
    .app_attrs = app_attrs,
    .action_performed = action_performed,
};

void sandos_ancs_link_init(sandos_ancs_link_cb_t cb)
{
    s_cb = cb;
}

// ---- The connection. Main thread. -----------------------------------------

void sandos_ancs_link_connected(uint16_t conn)
{
    int rc = pbl_bt_ancs_client_start(&s_client, conn, &s_client_cb);
    if (rc != 0) {
        s_cb(SANDOS_ANCS_FOUND, rc, NULL, 0);
    }
}

void sandos_ancs_link_disconnected(void)
{
    pbl_bt_ancs_client_stop(&s_client);
    s_found = false;
    s_cb(SANDOS_ANCS_GONE, 0, NULL, 0);
}

void sandos_ancs_link_rediscover(void)
{
    (void) pbl_bt_ancs_client_rediscover(&s_client);
}

// ---- Requests -------------------------------------------------------------

static void ask_found_main(void *data)
{
    (void) data;
    if (s_found) {
        s_cb(SANDOS_ANCS_FOUND, 0, NULL, 0);
    }
}

void sandos_ancs_link_ask_found(void)
{
    pbl_pp_main_call(ask_found_main, NULL);
}

static void listen_main(void *data)
{
    if (data) {
        (void) pbl_bt_ancs_client_subscribe(&s_client, PBL_BT_ANCS_SOURCE_DATA, false);
        (void) pbl_bt_ancs_client_subscribe(&s_client, PBL_BT_ANCS_SOURCE_NOTIFICATION, false);
    }
    // The Data Source first, so that no answer is missed.
    int rc = pbl_bt_ancs_client_subscribe(&s_client, PBL_BT_ANCS_SOURCE_DATA, true);
    if (rc == 0) {
        rc = pbl_bt_ancs_client_subscribe(&s_client, PBL_BT_ANCS_SOURCE_NOTIFICATION, true);
    }
    if (rc != 0) {
        s_cb(SANDOS_ANCS_LISTENING, rc, NULL, 0);
    }
}

void sandos_ancs_link_listen(bool again)
{
    pbl_pp_main_call(listen_main, again ? &s_client : NULL);
}

static void get_notif_main(void *data)
{
    uint32_t uid = (uint32_t) (uintptr_t) data;
    int rc = pbl_bt_ancs_client_get_notif_attrs(&s_client, uid, s_notif_attrs, PBL_ARRAY_SIZE(s_notif_attrs));
    if (rc != 0) {
        notif_attrs(&s_client, rc, uid, NULL, 0);
    }
}

static uint32_t get_uid(const uint8_t uid[SANDOS_ANCS_UID_SIZE])
{
    uint32_t value = 0;
    for (int i = 0; i < SANDOS_ANCS_UID_SIZE; i++) {
        value |= (uint32_t) uid[i] << (8 * i);
    }
    return value;
}

void sandos_ancs_link_get_notif(const uint8_t uid[SANDOS_ANCS_UID_SIZE])
{
    pbl_pp_main_call(get_notif_main, (void *) (uintptr_t) get_uid(uid));
}

static void perform(uint32_t uid, enum pbl_bt_ancs_action action)
{
    int rc = pbl_bt_ancs_client_perform_action(&s_client, uid, action);
    if (rc != 0) {
        action_performed(&s_client, rc, uid);
    }
}

static void perform_positive_main(void *data)
{
    perform((uint32_t) (uintptr_t) data, PBL_BT_ANCS_ACTION_POSITIVE);
}

static void perform_negative_main(void *data)
{
    perform((uint32_t) (uintptr_t) data, PBL_BT_ANCS_ACTION_NEGATIVE);
}

void sandos_ancs_link_perform(const uint8_t uid[SANDOS_ANCS_UID_SIZE], bool positive)
{
    pbl_pp_main_call(positive ? perform_positive_main : perform_negative_main, (void *) (uintptr_t) get_uid(uid));
}

struct app_request
{
    size_t len;
    uint8_t app_id[];
};

static void get_app_main(void *data)
{
    struct app_request *request = data;
    int rc = pbl_bt_ancs_client_get_app_attrs(
        &s_client, request->app_id, request->len, s_app_attrs, PBL_ARRAY_SIZE(s_app_attrs));
    pbl_free(request);
    if (rc != 0) {
        app_attrs(&s_client, rc, NULL, 0);
    }
}

void sandos_ancs_link_get_app(const uint8_t *app_id, size_t len)
{
    struct app_request *request = pbl_malloc(sizeof(*request) + len);
    if (!request) {
        s_cb(SANDOS_ANCS_APP_ATTRS, -ENOMEM, NULL, 0);
        return;
    }
    request->len = len;
    memcpy(request->app_id, app_id, len);
    pbl_pp_main_call(get_app_main, request);
}

static void cancel_main(void *data)
{
    (void) data;
    pbl_bt_ancs_client_cancel(&s_client);
}

void sandos_ancs_link_cancel(void)
{
    pbl_pp_main_call(cancel_main, NULL);
}
