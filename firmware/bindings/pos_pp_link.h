/*
 * The PebbleOS side of pos_pp, kept apart from AtomVM's headers (both
 * define list_* helpers).
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _POS_PP_LINK_H_
#define _POS_PP_LINK_H_

#include <stddef.h>
#include <stdint.h>

enum pos_pp_link_event
{
    POS_PP_LINK_MESSAGE,
    POS_PP_LINK_OPENED,
    POS_PP_LINK_CLOSED,
};

/**
 * Called on PebbleOS's threads for messages of the system session (data
 * valid during the call only) and for its opening and closing.
 */
typedef void (*pos_pp_link_cb_t)(enum pos_pp_link_event event, uint16_t endpoint,
    const uint8_t *data, size_t length);

/** Start the protocol's main thread and deliver to cb from then on. */
void pos_pp_link_start(pos_pp_link_cb_t cb);

/** Queue a message on the system session. 0 or a negative errno. */
int pos_pp_link_send(uint16_t endpoint, const uint8_t *data, size_t length);

#endif
