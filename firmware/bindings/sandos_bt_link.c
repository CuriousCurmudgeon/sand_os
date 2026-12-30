/*
 * The PebbleOS side of sandos_bt: starts the stack, advertises, keeps one
 * paired phone, and opens the Pebble protocol (PPoGATT) with it.
 *
 * This follows PebbleOS's own firmware (pebble/apps/common/services/
 * bluetooth), whose services an out-of-tree application cannot use, so that
 * phone apps find, pair with and talk to this watch as to any other.
 *
 * Pairings are in NimBLE's /nimble_store, on the filesystem we share with the
 * stock firmware: its pairing carries over to ours and back. The recovery
 * firmware's own copy, in the shared-prf-storage partition, is neither read
 * nor written.
 *
 * Threads: the stack reports on the NimBLE host task and bonds on the system
 * work queue; whatever acts on the stack runs on the protocol's main thread.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "sandos_bt_link.h"

#include <errno.h>
#include <stdio.h>
#include <string.h>

#include <pbl/bluetooth/adv.h>
#include <pbl/bluetooth/bas.h>
#include <pbl/bluetooth/bond.h>
#include <pbl/bluetooth/clients/service_changed.h>
#include <pbl/bluetooth/dis.h>
#include <pbl/bluetooth/gap.h>
#include <pbl/bluetooth/init.h>
#include <pbl/bluetooth/pairability.h>
#include <pbl/bluetooth/pairing_confirm.h>
#include <pbl/bluetooth/pps.h>
#include <pbl/bluetooth/responsiveness.h>
#include <pbl/drivers/rng.h>
#include <pbl/kernel/compiler.h>
#include <pbl/kernel/mutex.h>
#include <pbl/pp/main.h>
#include <pbl/pp/transports/gatt.h>
#include <pbl/util/size.h>
#include <pbl/version.h>

#include <host/ble_gap.h>
#include <host/ble_hs.h>
#include <services/gap/ble_svc_gap.h>
#include <services/gatt/ble_svc_gatt.h>
#include <syscfg/syscfg.h>

#include "board_info.h"
#ifdef CONFIG_BT_ANCS_CLIENT
#include "sandos_ancs_link.h"
#endif
#ifdef CONFIG_BT_AMS_CLIENT
#include "sandos_ams_link.h"
#endif
#include "sandos_storage_flash.h"

static_assert(SANDOS_BT_NAME_SIZE == PBL_BT_DEVICE_NAME_BUFFER_SIZE, "name size");
static_assert(SANDOS_SERIAL_LEN == PBL_PP_GATT_SERIAL_NUMBER_SIZE, "serial size");

#define IRK_FILE "/sandos-bt-irk"
#define IRK_SIZE 16

// Count this up when a service is added, removed or changed (CONFIG_BT_SERVICE_*).
#define SERVICES_VERSION 2
#define SERVICES_FILE "/sandos-bt-services"

// How long the connection stays fast for the phone's services to be found.
#define DISCOVERY_RESPONSE_TIME_S 30

static sandos_bt_link_cb_t s_cb;

static PBL_MUTEX_DEFINE(s_lock);
// Guarded by s_lock.
static enum sandos_bt_link_state s_state = SANDOS_BT_STARTING;
static char s_name[SANDOS_BT_NAME_SIZE];
static uint8_t s_address[BLE_DEV_ADDR_LEN];
static uint16_t s_conn = BLE_HS_CONN_HANDLE_NONE;
static bool s_is_phone; // s_conn is encrypted, and to the paired phone

static void set_state(enum sandos_bt_link_state state)
{
    pbl_mutex_lock(&s_lock, PBL_FOREVER);
    s_state = state;
    pbl_mutex_unlock(&s_lock);
    s_cb(SANDOS_BT_EV_STATE, state, NULL);
}

static bool is_up(void)
{
    pbl_mutex_lock(&s_lock, PBL_FOREVER);
    bool up = s_state == SANDOS_BT_UP;
    pbl_mutex_unlock(&s_lock);
    return up;
}

// ---- The Pebble protocol with the phone. Main thread. ---------------------

PBL_BT_SERVICE_CHANGED_CLIENT_DEFINE(s_service_changed);
static struct pbl_bt_responsiveness_req s_response_time;
static uint32_t s_generation; // tells a phone that is gone from the current one
static bool s_protocol_up;

static void services_changed_main(void *data)
{
    if (s_protocol_up && (uintptr_t) data == s_generation) {
        pbl_pp_gatt_handle_services_changed();
#ifdef CONFIG_BT_ANCS_CLIENT
        sandos_ancs_link_rediscover();
#endif
#ifdef CONFIG_BT_AMS_CLIENT
        sandos_ams_link_rediscover();
#endif
    }
}

// Host task: the phone's app came or went, or its services moved.
static void services_changed(struct pbl_bt_service_changed_client *client, uint16_t start, uint16_t end)
{
    (void) client;
    (void) start;
    (void) end;
    pbl_pp_main_call(services_changed_main, (void *) (uintptr_t) s_generation);
}

static void protocol_start_main(void *data)
{
    uint16_t conn = (uint16_t) (uintptr_t) data;
    pbl_bt_responsiveness_request(conn, &s_response_time, PBL_BT_RESPONSE_TIME_MIN, DISCOVERY_RESPONSE_TIME_S);
    s_generation++;
    s_protocol_up = true;
    pbl_pp_gatt_create();
    pbl_pp_gatt_discover(conn);
    int rc = pbl_bt_service_changed_client_start(&s_service_changed, conn, services_changed);
    if (rc != 0) {
        printf("sandos_bt: cannot follow the phone's services (%d)\n", rc);
    }
#ifdef CONFIG_BT_ANCS_CLIENT
    sandos_ancs_link_connected(conn); // last: the phone app comes first
#endif
#ifdef CONFIG_BT_AMS_CLIENT
    sandos_ams_link_connected(conn); // last: the phone app comes first
#endif
}

static void protocol_stop_main(void *data)
{
    (void) data;
    if (!s_protocol_up) {
        return;
    }
    s_protocol_up = false;
    pbl_bt_service_changed_client_stop(&s_service_changed);
    pbl_pp_gatt_destroy();
#ifdef CONFIG_BT_ANCS_CLIENT
    sandos_ancs_link_disconnected();
#endif
#ifdef CONFIG_BT_AMS_CLIENT
    sandos_ams_link_disconnected();
#endif
}

static void phone_connected(uint16_t conn)
{
    s_cb(SANDOS_BT_EV_CONNECTED, 1, NULL);
    pbl_pp_main_call(protocol_start_main, (void *) (uintptr_t) conn);
}

static void phone_disconnected(void)
{
    s_cb(SANDOS_BT_EV_CONNECTED, 0, NULL);
    pbl_pp_main_call(protocol_stop_main, NULL);
}

// ---- The connection -------------------------------------------------------

static bool is_bonded(const struct ble_gap_conn_desc *desc)
{
    return pbl_bt_bond_get(&desc->peer_id_addr, NULL) == 0;
}

// The connection is the phone's once encrypted with a bond, in either order.
static void check_phone(void)
{
    struct ble_gap_conn_desc desc;
    pbl_mutex_lock(&s_lock, PBL_FOREVER);
    uint16_t conn = s_conn;
    bool became = !s_is_phone && ble_gap_conn_find(conn, &desc) == 0 && desc.sec_state.encrypted
        && is_bonded(&desc);
    if (became) {
        s_is_phone = true;
    }
    pbl_mutex_unlock(&s_lock);
    if (became) {
        phone_connected(conn);
    }
}

static int gap_event(struct ble_gap_event *event, void *arg)
{
    (void) arg;
    switch (event->type) {
        case BLE_GAP_EVENT_CONNECT:
            if (event->connect.status == 0) {
                pbl_mutex_lock(&s_lock, PBL_FOREVER);
                s_conn = event->connect.conn_handle;
                s_is_phone = false;
                pbl_mutex_unlock(&s_lock);
            }
            break;
        case BLE_GAP_EVENT_DISCONNECT: {
            pbl_mutex_lock(&s_lock, PBL_FOREVER);
            bool was_phone = false;
            if (event->disconnect.conn.conn_handle == s_conn) {
                was_phone = s_is_phone;
                s_conn = BLE_HS_CONN_HANDLE_NONE;
                s_is_phone = false;
            }
            pbl_mutex_unlock(&s_lock);
            if (was_phone) {
                phone_disconnected();
            }
            break;
        }
        case BLE_GAP_EVENT_ENC_CHANGE:
            if (event->enc_change.status == 0) {
                check_phone();
            }
            break;
        default:
            break;
    }
    return 0;
}

static struct ble_gap_event_listener s_gap_listener;

// ---- Advertising ----------------------------------------------------------

// Intervals and times as PebbleOS's firmware: Apple's recommended intervals,
// and long enough at the short one to open the phone app.
#define ADV_SHORT_MS 20
#define ADV_LONG_MS 1022
#define DISCOVERY_SHORT_S (5 * 60)
#define RECONNECT_SHORT_S 30
#define VENDOR_ID 0x0EEA

// What phone apps look for: the pairing service, and which watch this is.
static int set_discovery_data(void)
{
    struct PBL_PACKED
    {
        uint16_t company_id;
        uint8_t payload_type;
        char serial[SANDOS_SERIAL_LEN];
        uint8_t hw_platform;
        uint8_t color;
        uint8_t fw_version[3];
        uint8_t flags;
    } mfg = {
        .company_id = VENDOR_ID,
        .hw_platform = sandos_hw_platform(),
        .color = sandos_watch_color(),
        .fw_version = { PBL_VERSION_MAJOR, PBL_VERSION_MINOR, PBL_VERSION_PATCH },
    };
    memcpy(mfg.serial, sandos_serial_number(), sizeof(mfg.serial));

    static const ble_uuid16_t pairing_service = BLE_UUID16_INIT(PBL_BT_PPS_UUID_16BIT);
    const struct ble_hs_adv_fields fields = {
        .flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP,
        .uuids16 = &pairing_service,
        .num_uuids16 = 1,
        .uuids16_is_complete = 1,
        .name = (const uint8_t *) s_name, // "Pebble XXXX" fits
        .name_len = (uint8_t) strlen(s_name),
        .name_is_complete = 1,
        .tx_pwr_lvl_is_present = 1,
        .tx_pwr_lvl = BLE_HS_ADV_TX_PWR_LVL_AUTO,
    };
    const struct ble_hs_adv_fields response = {
        .mfg_data = (const uint8_t *) &mfg,
        .mfg_data_len = sizeof(mfg),
    };
    int rc = ble_gap_adv_set_fields(&fields);
    return rc != 0 ? rc : ble_gap_adv_rsp_set_fields(&response);
}

// The paired phone knows the address: an empty payload saves power.
static int set_reconnect_data(void)
{
    int rc = ble_gap_adv_set_data(NULL, 0);
    return rc != 0 ? rc : ble_gap_adv_rsp_set_data(NULL, 0);
}

static struct pbl_bt_adv s_discovery = { .set_data = set_discovery_data };
static struct pbl_bt_adv s_reconnect = {
    .set_data = set_reconnect_data,
    .resume_short_secs = RECONNECT_SHORT_S,
};
static struct pbl_bt_adv *const s_advs[] = { &s_discovery, &s_reconnect };

static const struct pbl_bt_adv_config s_adv_config = {
    .advs = s_advs,
    .num_advs = PBL_ARRAY_SIZE(s_advs),
    .short_interval_ms = ADV_SHORT_MS,
    .long_interval_ms = ADV_LONG_MS,
    .churn_threshold = 3,
    .churn_window_secs = 60,
    .gap_event = pbl_bt_gap_event_handler,
};

static void update_reconnect(void)
{
    if (pbl_bt_bond_count() > 0) {
        pbl_bt_adv_enable(&s_reconnect, RECONNECT_SHORT_S);
    } else {
        pbl_bt_adv_disable(&s_reconnect);
    }
}

// ---- Pairing and bonds ----------------------------------------------------

static void pairing_request(uint16_t conn, const char *name, const char *token)
{
    struct sandos_bt_pair_request request = { 0 };
    if (name) {
        strncpy(request.name, name, sizeof(request.name) - 1);
    }
    if (token) {
        strncpy(request.token, token, sizeof(request.token) - 1);
    }
    s_cb(SANDOS_BT_EV_PAIR_REQUEST, conn, &request);
}

static void pairing_completed(uint16_t conn, bool success)
{
    (void) conn;
    s_cb(SANDOS_BT_EV_PAIR_DONE, success, NULL);
}

PBL_BT_PAIRING_LISTENER_DEFINE(sandos_bt, .request = pairing_request, .completed = pairing_completed);

struct others
{
    const ble_addr_t *keep;
    ble_addr_t addrs[MYNEWT_VAL(BLE_STORE_MAX_BONDS)];
    size_t count;
};

static void collect_others(const struct pbl_bt_bond_info *info, void *data)
{
    struct others *others = data;
    if (others->count < PBL_ARRAY_SIZE(others->addrs) && ble_addr_cmp(&info->addr, others->keep) != 0) {
        others->addrs[others->count++] = info->addr;
    }
}

// System work queue. One phone at a time: a new one replaces the last.
static void bond_added(const struct pbl_bt_bond_info *info)
{
    struct others others = { .keep = &info->addr };
    pbl_bt_foreach_bond(collect_others, &others);
    for (size_t i = 0; i < others.count; i++) {
        (void) pbl_bt_unpair(&others.addrs[i]);
    }
    if (!is_up()) {
        return;
    }
    check_phone();
    update_reconnect();
    s_cb(SANDOS_BT_EV_BONDS, pbl_bt_bond_count(), NULL);
}

// System work queue. A connection to the phone that was forgotten goes too.
static void bond_deleted(const ble_addr_t *addr)
{
    if (pbl_bt_bond_get(addr, NULL) == 0 || !is_up()) {
        return; // paired again since
    }
    struct ble_gap_conn_desc desc;
    pbl_mutex_lock(&s_lock, PBL_FOREVER);
    uint16_t conn = s_conn;
    bool drop = s_is_phone && ble_gap_conn_find(conn, &desc) == 0 && !is_bonded(&desc);
    if (drop) {
        s_is_phone = false;
    }
    pbl_mutex_unlock(&s_lock);
    if (drop) {
        phone_disconnected();
        (void) ble_gap_terminate(conn, BLE_ERR_REM_USER_CONN_TERM);
    }
    update_reconnect();
    s_cb(SANDOS_BT_EV_BONDS, pbl_bt_bond_count(), NULL);
}

PBL_BT_BOND_LISTENER_DEFINE(sandos_bt, .added = bond_added, .deleted = bond_deleted);

// ---- Starting. Main thread. -----------------------------------------------

// The key phones recognize the watch by when it uses private addresses: made
// once, and kept. Without it the stack does not start.
static int load_irk(uint8_t irk[IRK_SIZE])
{
    if (sandos_storage_file_size(IRK_FILE) == IRK_SIZE && sandos_storage_file_read(IRK_FILE, irk, IRK_SIZE) == 0) {
        return 0;
    }
    int ret = pbl_rng_read(RNG, irk, IRK_SIZE);
    return ret != 0 ? ret : sandos_storage_file_write(IRK_FILE, irk, IRK_SIZE);
}

// Paired phones remember where our services are, and would talk to the wrong
// ones after an update that moved them: tell them to look again.
static void announce_services(void)
{
    uint8_t version = 0;
    if (sandos_storage_file_size(SERVICES_FILE) == sizeof(version)
        && sandos_storage_file_read(SERVICES_FILE, &version, sizeof(version)) == 0 && version == SERVICES_VERSION) {
        return;
    }
    ble_svc_gatt_changed(0x0001, 0xFFFF);
    version = SERVICES_VERSION;
    (void) sandos_storage_file_write(SERVICES_FILE, &version, sizeof(version));
    printf("sandos_bt: services changed, phones are told\n");
}

static void set_identity(void)
{
    uint8_t type;
    pbl_mutex_lock(&s_lock, PBL_FOREVER);
    if (ble_hs_id_infer_auto(0, &type) != 0 || ble_hs_id_copy_addr(type, s_address, NULL) != 0) {
        printf("sandos_bt: no identity address\n");
    }
    snprintf(s_name, sizeof(s_name), "Pebble %02X%02X", s_address[1], s_address[0]);
    pbl_mutex_unlock(&s_lock);
    (void) ble_svc_gap_device_name_set(s_name);
}

static void start_main(void *data)
{
    (void) data;
    static struct pbl_bt_dis_info dis = {
        .manufacturer = "SandOS",
        .sw_revision = "sandos",
    };
    snprintf(dis.model_number, sizeof(dis.model_number), "%.*s", PBL_BT_DIS_MODEL_NUMBER_LEN - 1, CONFIG_BOARD);
    memcpy(dis.serial_number, sandos_serial_number(), SANDOS_SERIAL_LEN);
    snprintf(dis.fw_revision, sizeof(dis.fw_revision), "v%d.%d.%d-sandos", PBL_VERSION_MAJOR, PBL_VERSION_MINOR,
        PBL_VERSION_PATCH);
    pbl_bt_dis_set_info(&dis);

    const struct pbl_pp_gatt_config gatt = {
        .serial_number = sandos_serial_number(),
        .set_responsiveness = pbl_bt_responsiveness_request,
    };
    pbl_pp_gatt_configure(&gatt);

    uint8_t irk[IRK_SIZE];
    int ret = load_irk(irk);
    if (ret == 0) {
        pbl_bt_init();
        ret = pbl_bt_start(irk);
    }
    memset(irk, 0, sizeof(irk));
    if (ret != 0) {
        // The watch is of use without a phone: carry on.
        printf("sandos_bt: Bluetooth did not start (%d)\n", ret);
        set_state(SANDOS_BT_FAILED);
        return;
    }

    (void) ble_gap_event_listener_register(&s_gap_listener, gap_event, NULL);
    set_identity();
    announce_services();
    pbl_bt_adv_start(&s_adv_config);
    pbl_pp_gatt_reset_disconnect_counter();
    update_reconnect();
    printf("sandos_bt: up as %s, %u paired\n", s_name, (unsigned) pbl_bt_bond_count());
    set_state(SANDOS_BT_UP);
}

void sandos_bt_link_start(sandos_bt_link_cb_t cb)
{
    s_cb = cb;
    pbl_pp_main_call(start_main, NULL);
}

// ---- Requests, from the VM ------------------------------------------------

static void set_pairable_main(void *data)
{
    if (!is_up()) {
        return;
    }
    bool pairable = data != NULL;
    pbl_bt_pairability_set_enabled(pairable);
    if (pairable) {
        pbl_bt_adv_enable(&s_discovery, DISCOVERY_SHORT_S);
    } else {
        pbl_bt_adv_disable(&s_discovery);
    }
}

static void battery_main(void *data)
{
    if (is_up()) {
        pbl_bt_bas_handle_update((uint8_t) (uintptr_t) data);
    }
}

void sandos_bt_link_battery(uint8_t percent)
{
    pbl_pp_main_call(battery_main, (void *) (uintptr_t) percent);
}

void sandos_bt_link_set_pairable(bool pairable)
{
    pbl_pp_main_call(set_pairable_main, (void *) (uintptr_t) pairable);
}

static void confirm_main(void *data)
{
    uintptr_t value = (uintptr_t) data;
    pbl_bt_pairing_confirm((uint16_t) (value >> 1), (value & 1) != 0);
}

void sandos_bt_link_confirm(uint16_t conn, bool accept)
{
    pbl_pp_main_call(confirm_main, (void *) (((uintptr_t) conn << 1) | accept));
}

static void forget_main(void *data)
{
    (void) data;
    if (is_up()) {
        (void) pbl_bt_unpair(NULL);
    }
}

void sandos_bt_link_forget(void)
{
    pbl_pp_main_call(forget_main, NULL);
}

void sandos_bt_link_info(struct sandos_bt_info *info)
{
    memset(info, 0, sizeof(*info));
    pbl_mutex_lock(&s_lock, PBL_FOREVER);
    info->state = s_state;
    memcpy(info->name, s_name, sizeof(info->name));
    memcpy(info->address, s_address, sizeof(info->address));
    info->connected = s_is_phone;
    pbl_mutex_unlock(&s_lock);
    // The store is only there once the stack was set up.
    info->bonds = info->state == SANDOS_BT_UP ? pbl_bt_bond_count() : 0;
}
