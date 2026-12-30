/*
 * The PebbleOS side of sandos_ams: what plays on an iPhone and commands for
 * it, through PebbleOS's client of the Apple Media Service. It only carries:
 * the rest is Elixir's (SandOS.Music).
 *
 * Threads: the client reports on the NimBLE host task; whatever acts on it
 * runs on the protocol's main thread, as in sandos_bt_link.c, or in its
 * callbacks.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "sandos_ams_link.h"

#include <string.h>

#include <pbl/bluetooth/ams.h>
#include <pbl/bluetooth/clients/ams.h>
#include <pbl/bluetooth/responsiveness.h>
#include <pbl/kernel/malloc.h>
#include <pbl/pp/main.h>
#include <pbl/util/size.h>

// How long the connection stays fast after a command: more may follow.
#define COMMAND_RESPONSE_TIME_S 10

// Not the player's name: PebbleOS found that asking for it crashed iOS's
// Bluetooth server (openradar 6752237204275200).
static const uint8_t s_player_attrs[] = {
    PBL_BT_AMS_PLAYER_ATTR_PLAYBACK_INFO,
    PBL_BT_AMS_PLAYER_ATTR_VOLUME,
};

static const uint8_t s_track_attrs[] = {
    PBL_BT_AMS_TRACK_ATTR_ARTIST,
    PBL_BT_AMS_TRACK_ATTR_ALBUM,
    PBL_BT_AMS_TRACK_ATTR_TITLE,
    PBL_BT_AMS_TRACK_ATTR_DURATION,
};

PBL_BT_AMS_CLIENT_DEFINE(s_client);

static sandos_ams_link_cb_t s_cb;
static struct pbl_bt_responsiveness_req s_response_time;
static volatile bool s_found;
static uint16_t s_conn; // main thread; valid while s_found

// ---- What the client reports. Host task. ----------------------------------

static void discovered(struct pbl_bt_ams_client *client, int status)
{
    (void) client;
    s_found = status == 0;
    s_cb(SANDOS_AMS_FOUND, status, NULL, 0);
}

static void subscribed(struct pbl_bt_ams_client *client, enum pbl_bt_ams_source source, bool enable, int status)
{
    (void) source;
    if (!enable) {
        return;
    }
    if (status == 0) {
        status = pbl_bt_ams_client_register(
            client, PBL_BT_AMS_ENTITY_PLAYER, s_player_attrs, PBL_ARRAY_SIZE(s_player_attrs));
    }
    if (status == 0) {
        status = pbl_bt_ams_client_register(
            client, PBL_BT_AMS_ENTITY_TRACK, s_track_attrs, PBL_ARRAY_SIZE(s_track_attrs));
    }
    if (status != 0) {
        s_cb(SANDOS_AMS_LISTENING, status, NULL, 0);
    }
}

static void registered(struct pbl_bt_ams_client *client, int status)
{
    (void) client;
    if (status != 0) {
        s_cb(SANDOS_AMS_LISTENING, status, NULL, 0);
    }
}

static void update(struct pbl_bt_ams_client *client, const struct pbl_bt_ams_update *update)
{
    (void) client;
    uint8_t *data = pbl_malloc(3 + update->len);
    if (!data) {
        return;
    }
    data[0] = update->entity;
    data[1] = update->attr;
    data[2] = update->flags;
    if (update->len > 0) {
        memcpy(&data[3], update->value, update->len);
    }
    s_cb(SANDOS_AMS_UPDATE, 0, data, 3 + update->len);
    pbl_free(data);
}

static void command_sent(struct pbl_bt_ams_client *client, int status)
{
    (void) client;
    s_cb(SANDOS_AMS_COMMAND, status, NULL, 0);
}

static const struct pbl_bt_ams_client_cb s_client_cb = {
    .discovered = discovered,
    .subscribed = subscribed,
    .registered = registered,
    .update = update,
    .command_sent = command_sent,
};

void sandos_ams_link_init(sandos_ams_link_cb_t cb)
{
    s_cb = cb;
}

// ---- The connection. Main thread. -----------------------------------------

void sandos_ams_link_connected(uint16_t conn)
{
    s_conn = conn;
    int rc = pbl_bt_ams_client_start(&s_client, conn, &s_client_cb);
    if (rc != 0) {
        s_cb(SANDOS_AMS_FOUND, rc, NULL, 0);
    }
}

void sandos_ams_link_disconnected(void)
{
    pbl_bt_ams_client_stop(&s_client);
    s_found = false;
    s_cb(SANDOS_AMS_GONE, 0, NULL, 0);
}

void sandos_ams_link_rediscover(void)
{
    (void) pbl_bt_ams_client_rediscover(&s_client);
}

// ---- Requests -------------------------------------------------------------

static void ask_found_main(void *data)
{
    (void) data;
    if (s_found) {
        s_cb(SANDOS_AMS_FOUND, 0, NULL, 0);
    }
}

void sandos_ams_link_ask_found(void)
{
    pbl_pp_main_call(ask_found_main, NULL);
}

static void listen_main(void *data)
{
    bool on = data != NULL;
    int rc = pbl_bt_ams_client_subscribe(&s_client, PBL_BT_AMS_SOURCE_ENTITY_UPDATE, on);
    if (rc != 0 && on) {
        s_cb(SANDOS_AMS_LISTENING, rc, NULL, 0);
    }
}

void sandos_ams_link_listen(bool on)
{
    pbl_pp_main_call(listen_main, (void *) (uintptr_t) on);
}

static void command_main(void *data)
{
    if (s_found) {
        pbl_bt_responsiveness_request(s_conn, &s_response_time, PBL_BT_RESPONSE_TIME_MIN, COMMAND_RESPONSE_TIME_S);
    }
    int rc = pbl_bt_ams_client_send_command(&s_client, (enum pbl_bt_ams_command) (uintptr_t) data);
    if (rc != 0) {
        s_cb(SANDOS_AMS_COMMAND, rc, NULL, 0);
    }
}

void sandos_ams_link_command(uint8_t command)
{
    pbl_pp_main_call(command_main, (void *) (uintptr_t) command);
}
