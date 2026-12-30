/*
 * The PebbleOS side of sandos_ams, kept apart from AtomVM's headers (both
 * define list_* helpers).
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _SANDOS_AMS_LINK_H_
#define _SANDOS_AMS_LINK_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/** What is told, each with a status: 0, an ATT error (positive), or a negative errno. */
enum sandos_ams_event
{
    SANDOS_AMS_FOUND, // the phone has the service (0), or not, or no more
    SANDOS_AMS_LISTENING, // failed to listen
    SANDOS_AMS_GONE, // the phone disconnected
    SANDOS_AMS_UPDATE, // data: entity, attribute, flags, value, as the phone sends it
    SANDOS_AMS_COMMAND, // the answer to sandos_ams_link_command()
};

/** Called on PebbleOS's threads. `data` is valid during the call only. */
typedef void (*sandos_ams_link_cb_t)(enum sandos_ams_event event, int status, const uint8_t *data, size_t len);

void sandos_ams_link_init(sandos_ams_link_cb_t cb);

// ---- For sandos_bt_link.c, on the protocol's main thread ------------------

/** The paired phone is there, encrypted: look for its media service. */
void sandos_ams_link_connected(uint16_t conn);
void sandos_ams_link_disconnected(void);
/** The phone's services changed. */
void sandos_ams_link_rediscover(void);

// ---- Requests, from the VM. Outcomes are events. --------------------------

/** Tell SANDOS_AMS_FOUND again, if the service is there. */
void sandos_ams_link_ask_found(void);
/** Have the phone tell what plays, now and as it changes, or stop. */
void sandos_ams_link_listen(bool on);
/** Send a command (enum pbl_bt_ams_command). */
void sandos_ams_link_command(uint8_t command);

#endif
