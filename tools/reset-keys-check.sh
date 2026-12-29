#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Checks the reset keys (firmware/src/reset_keys.c), the way out of our
# firmware that needs neither the VM nor Bluetooth, in the emulator:
#
#   Back+Select held 3 s         no reboot
#   Back+Select held 6 s         reboot
#   Back+Select+Up held 6 s      reboot with FORCE_PRF set (into recovery)
#
# QEMU cannot hold a button from outside, so the check app
# (elixir/examples/reset_keys_check) holds them with sandos_debug:button/2,
# which reports them to the input listeners as the button driver does.
#
#   tools/reset-keys-check.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$(UNTIL="reset_keys_check: (PASS|FAIL)" \
  "${here}/run-elixir.sh" ResetKeysCheck "${here}/../elixir/examples/reset_keys_check" 60)"
grep -aE "reset_keys_check:|Booting" <<<"${out}"
boots="$(grep -ac "Booting" <<<"${out}" || true)"
if grep -q "reset_keys_check: PASS" <<<"${out}" && [ "${boots}" -eq 3 ]; then
  echo "reset-keys-check: PASS"
else
  echo "reset-keys-check: FAIL (${boots} boots)"
  exit 1
fi
