/*
 * State of charge, from Nordic's nRF Fuel Gauge library as in PebbleOS's own
 * firmware (pebble/apps/common/services/battery/fuel_gauge).
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#pragma once

#include <stdbool.h>

#include <pbl/drivers/power/charger.h>

// Takes a new measurement and returns the charge in percent, 0..100, or a
// negative errno. To be called about once a minute, and when the charger comes
// or goes: from one thread only.
int gauge_update(const struct pbl_charger_measurements *m, enum pbl_charger_status status, bool plugged);
