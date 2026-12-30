#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Checks in the emulator that the watch goes on when one of its services
# crashes (elixir/examples/restart_check).
#
#   tools/restart-check.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$(UNTIL="restart_check: (PASS|FAIL)" \
  "${here}/run-elixir.sh" RestartCheck "${here}/../elixir/examples/restart_check" 90 || true)"
grep -aE "restart_check:|Booting|^sandos: (Bluetooth|phone)" <<<"${out}" | sed 's/\^M$//'
if grep -aq "restart_check: PASS" <<<"${out}" && [ "$(grep -ac Booting <<<"${out}")" -eq 1 ]; then
  echo "restart-check: PASS"
else
  echo "restart-check: FAIL"
  exit 1
fi
