/*
 * The PebbleOS side of sandos_bt, kept apart from AtomVM's headers (both
 * define list_* helpers).
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _SANDOS_BT_LINK_H_
#define _SANDOS_BT_LINK_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define SANDOS_BT_NAME_SIZE 20
#define SANDOS_BT_TOKEN_SIZE 7

enum sandos_bt_link_state
{
    SANDOS_BT_STARTING,
    SANDOS_BT_UP,
    SANDOS_BT_FAILED,
};

enum sandos_bt_link_event
{
    SANDOS_BT_EV_STATE, // value: enum sandos_bt_link_state
    SANDOS_BT_EV_CONNECTED, // value: 1 or 0
    SANDOS_BT_EV_BONDS, // value: how many phones are paired
    SANDOS_BT_EV_PAIR_REQUEST, // value: connection; request
    SANDOS_BT_EV_PAIR_DONE, // value: 1 or 0
};

/** A phone to confirm: its name ("" if unknown) and the code it shows. */
struct sandos_bt_pair_request
{
    char name[SANDOS_BT_NAME_SIZE];
    char token[SANDOS_BT_TOKEN_SIZE];
};

struct sandos_bt_info
{
    enum sandos_bt_link_state state;
    char name[SANDOS_BT_NAME_SIZE]; // what the watch advertises as
    uint8_t address[6]; // least significant byte first, as phones get it
    bool connected; // to the paired phone, encrypted
    unsigned bonds;
};

/** Called on PebbleOS's threads. `request` is valid during the call only. */
typedef void (*sandos_bt_link_cb_t)(enum sandos_bt_link_event event, uint32_t value,
    const struct sandos_bt_pair_request *request);

/**
 * Start Bluetooth, on the protocol's main thread: after sandos_pp_link_start()
 * and once the filesystem is mounted. Paired phones can reconnect as soon as
 * it is up; new ones only pair once sandos_bt_link_set_pairable() allows it.
 */
void sandos_bt_link_start(sandos_bt_link_cb_t cb);

/** Let new phones find the watch and pair with it, or not. */
void sandos_bt_link_set_pairable(bool pairable);

/** Answer a pairing request. */
void sandos_bt_link_confirm(uint16_t conn, bool accept);

/** Forget the paired phone, and drop its connection. */
void sandos_bt_link_forget(void);

/** Tell phones the battery level, 0 to 100. */
void sandos_bt_link_battery(uint8_t percent);

void sandos_bt_link_info(struct sandos_bt_info *info);

#endif
