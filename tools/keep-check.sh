#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Checks in the emulator that what the watch knows outlasts a restart
# (elixir/examples/keep_check).
#
#   tools/keep-check.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$(UNTIL="keep_check: (PASS|FAIL)" \
  "${here}/run-elixir.sh" KeepCheck "${here}/../elixir/examples/keep_check" 60 || true)"
log="${here}/../build/qemu_keep_check/qemu-out/uart3.log"
grep -aoE "keep_check: .*" "${log}" | sed 's/\^M$//' || true
if grep -aq "keep_check: PASS" "${log}" && [ "$(grep -ac Booting "${log}")" -eq 4 ]; then
  echo "keep-check: PASS"
else
  echo "keep-check: FAIL"
  exit 1
fi
