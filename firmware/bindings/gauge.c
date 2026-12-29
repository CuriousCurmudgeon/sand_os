/*
 * The library follows the current in and out of the battery and corrects
 * itself by the voltage, with a model of the Pebble Time 2's own battery. The
 * voltage alone says little: it rises as soon as a charger is connected, and
 * sags under load.
 *
 * Unlike PebbleOS's firmware this keeps no state across restarts: the
 * battery may have been charged or drained under another firmware meanwhile.
 * It starts from the voltage and current at boot.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "gauge.h"

#include <errno.h>
#include <math.h>
#include <stdint.h>

#include <pbl/drivers/power/battery.h>
#include <pbl/kernel/time.h>

#include <nrf_fuel_gauge.h>

// Below this the charger does not measure the current accurately, and
// measuring keeps the CPU awake: the idle current is assumed instead.
#define IDLE_MAX_CURRENT_UA 10000

static const struct battery_model s_model = {
#ifdef CONFIG_BOARD_OBELIX
#include <battery_obelix.inc>
#else
#error "no battery model for this board"
#endif
};

static bool s_started;
static bool s_plugged;
static enum pbl_charger_status s_status;
static uint64_t s_last_ms;

static enum nrf_fuel_gauge_charge_state charge_state(enum pbl_charger_status status)
{
    switch (status) {
        case PBL_CHARGER_STATUS_FULL:
            return NRF_FUEL_GAUGE_CHARGE_STATE_COMPLETE;
        case PBL_CHARGER_STATUS_TRICKLE:
            return NRF_FUEL_GAUGE_CHARGE_STATE_TRICKLE;
        case PBL_CHARGER_STATUS_CONSTANT_CURRENT:
            return NRF_FUEL_GAUGE_CHARGE_STATE_CC;
        case PBL_CHARGER_STATUS_CONSTANT_VOLTAGE:
            return NRF_FUEL_GAUGE_CHARGE_STATE_CV;
        default:
            return NRF_FUEL_GAUGE_CHARGE_STATE_IDLE;
    }
}

static int tell(enum nrf_fuel_gauge_ext_state_info_type type, union nrf_fuel_gauge_ext_state_info_data data)
{
    return nrf_fuel_gauge_ext_state_update(type, &data);
}

static int start(float v, float i, float t)
{
    struct nrf_fuel_gauge_init_parameters init = { .v0 = v, .i0 = i, .t0 = t, .model = &s_model };
    int ret = nrf_fuel_gauge_init(&init, NULL);
    if (ret == 0) {
        ret = tell(NRF_FUEL_GAUGE_EXT_STATE_INFO_CHARGE_CURRENT_LIMIT,
            (union nrf_fuel_gauge_ext_state_info_data) {
                .charge_current_limit = (float) BATTERY->constant_charge_current_ua / 1e6f });
    }
    if (ret == 0) {
        ret = tell(NRF_FUEL_GAUGE_EXT_STATE_INFO_TERM_CURRENT,
            (union nrf_fuel_gauge_ext_state_info_data) {
                .charge_term_current = (float) BATTERY->charge_term_current_ua / 1e6f });
    }
    if (ret == 0) {
        // The charge only goes up while charging.
        struct nrf_fuel_gauge_runtime_parameters runtime = {
            .a = NAN, .b = NAN, .c = NAN, .d = NAN, .discard_positive_deltaz = true
        };
        nrf_fuel_gauge_param_adjust(&runtime);
    }
    return ret;
}

int gauge_update(const struct pbl_charger_measurements *m, enum pbl_charger_status status, bool plugged)
{
    float v = (float) m->voltage_mv / 1e3f;
    float i = (float) m->current_ua / 1e6f;
    float t = (float) m->temp_mc / 1e3f;
    uint64_t now_ms = pbl_uptime_ms();
    bool first = !s_started;
    int ret = 0;

    if (first) {
        ret = start(v, i, t);
        if (ret != 0) {
            return ret;
        }
        s_started = true;
        s_last_ms = now_ms;
    }
    if (first ? plugged : plugged != s_plugged) {
        ret = nrf_fuel_gauge_ext_state_update(plugged ? NRF_FUEL_GAUGE_EXT_STATE_INFO_VBUS_CONNECTED
                                                      : NRF_FUEL_GAUGE_EXT_STATE_INFO_VBUS_DISCONNECTED,
            NULL);
    }
    if (ret == 0 && (first || status != s_status)) {
        ret = tell(NRF_FUEL_GAUGE_EXT_STATE_INFO_CHARGE_STATE_CHANGE,
            (union nrf_fuel_gauge_ext_state_info_data) { .charge_state = charge_state(status) });
    }
    if (ret != 0) {
        return ret;
    }
    s_plugged = plugged;
    s_status = status;

    float percent = nrf_fuel_gauge_process(v, i, t, (float) (now_ms - s_last_ms) / 1e3f, NULL);
    s_last_ms = now_ms;
    if (!plugged && m->current_ua < IDLE_MAX_CURRENT_UA) {
        nrf_fuel_gauge_idle_set(v, t, (float) CONFIG_SANDOS_IDLE_CURRENT_UA / 1e6f);
    }
    if (isnan(percent)) {
        return -EINVAL;
    }
    // Rounded up as PebbleOS's firmware does: 0 is really empty.
    return percent <= 0.0f ? 0 : percent >= 100.0f ? 100 : (int) ceilf(percent);
}
