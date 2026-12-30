/*
 * The PebbleOS side of sandos_ancs, kept apart from AtomVM's headers (both
 * define list_* helpers).
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _SANDOS_ANCS_LINK_H_
#define _SANDOS_ANCS_LINK_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define SANDOS_ANCS_UID_SIZE 4

/** What is told, each with a status: 0, an ATT error (positive), or a negative errno. */
enum sandos_ancs_event
{
    SANDOS_ANCS_FOUND, // the phone has the service (0), or not, or no more
    SANDOS_ANCS_LISTENING, // the answer to sandos_ancs_link_listen()
    SANDOS_ANCS_GONE, // the phone disconnected
    SANDOS_ANCS_NOTIFICATION, // data: event, flags, category, count, uid, as the phone sends it
    SANDOS_ANCS_NOTIF_ATTRS, // data: uid, then the attributes as the phone sends them
    SANDOS_ANCS_APP_ATTRS, // data: the attributes
    SANDOS_ANCS_PERFORMED, // the answer to sandos_ancs_link_perform()
};

/** Called on PebbleOS's threads. `data` is valid during the call only. */
typedef void (*sandos_ancs_link_cb_t)(enum sandos_ancs_event event, int status, const uint8_t *data, size_t len);

void sandos_ancs_link_init(sandos_ancs_link_cb_t cb);

// ---- For sandos_bt_link.c, on the protocol's main thread ------------------

/** The paired phone is there, encrypted: look for its notification service. */
void sandos_ancs_link_connected(uint16_t conn);
void sandos_ancs_link_disconnected(void);
/** The phone's services changed. */
void sandos_ancs_link_rediscover(void);

// ---- Requests, from the VM. Outcomes are events. --------------------------

/** Tell SANDOS_ANCS_FOUND again, if the service is there. */
void sandos_ancs_link_ask_found(void);
/** Have the phone send its notifications. `again` tells it to stop first: it may have forgotten that it should. */
void sandos_ancs_link_listen(bool again);
/** Get what a notification says. One request at a time, this or one of the next two. */
void sandos_ancs_link_get_notif(const uint8_t uid[SANDOS_ANCS_UID_SIZE]);
/** Get the name of an app. */
void sandos_ancs_link_get_app(const uint8_t *app_id, size_t len);
/** Do what the phone offers for a notification: the positive action (answer a call) or the negative (decline, clear). */
void sandos_ancs_link_perform(const uint8_t uid[SANDOS_ANCS_UID_SIZE], bool positive);
/** Give up on the request in progress: its outcome is not told. */
void sandos_ancs_link_cancel(void);

#endif
