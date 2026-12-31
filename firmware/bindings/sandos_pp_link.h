/*
 * The PebbleOS side of sandos_pp, kept apart from AtomVM's headers (both
 * define list_* helpers).
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _SANDOS_PP_LINK_H_
#define _SANDOS_PP_LINK_H_

#include <stddef.h>
#include <stdint.h>

enum sandos_pp_link_event
{
    SANDOS_PP_LINK_MESSAGE,
    SANDOS_PP_LINK_OPENED,
    SANDOS_PP_LINK_CLOSED,
};

/**
 * Called on PebbleOS's threads for messages of the system session (data
 * valid during the call only) and for its opening and closing.
 */
typedef void (*sandos_pp_link_cb_t)(enum sandos_pp_link_event event, uint16_t endpoint,
    const uint8_t *data, size_t length);

/** Start the protocol's main thread and deliver to cb from then on. */
void sandos_pp_link_start(sandos_pp_link_cb_t cb);

/** Queue a message on the system session. 0 or a negative errno. */
int sandos_pp_link_send(uint16_t endpoint, const uint8_t *data, size_t length);

/**
 * As sandos_pp_link_send(), for one message of many: without waiting for room
 * (-EAGAIN: try again later) and leaving room for other messages.
 */
int sandos_pp_link_send_bulk(uint16_t endpoint, const uint8_t *data, size_t length);

/** Ask for the fastest link for so many seconds, 0 to go back. */
void sandos_pp_link_fast(uint16_t seconds);

#endif
