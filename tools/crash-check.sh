#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Checks in the emulator that crashes are kept, of apps and of the firmware
# (elixir/examples/crash_check), with no values in them, and that the
# firmware's addresses lead to the code that crashed.
#
#   tools/crash-check.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$(UNTIL="crash_check: (PASS|FAIL)" \
  "${here}/run-elixir.sh" CrashCheck "${here}/../elixir/examples/crash_check" 60)"
log="$(grep -aoE "crash_check: .*" <<<"${out}" | sed 's/\^M$//' || true)"
echo "${log}"
ok=1
expect() { grep -q "$1" <<<"${2}" || { echo "missing: $1"; ok=0; }; }
expect "PASS" "${log}"
expect "app: CrashCheck.Face :badmatch x2: CrashCheck.Face broken/1" "${log}"
expect "process: a process RuntimeError: CrashCheck" "${log}"
if grep -q "secret" <<<"${log}"; then echo "a value got into the log"; ok=0; fi
for kind in fault panic abort; do
  read -ra at <<<"$(sed -n "s/^crash_check: .*${kind}: *//p" <<<"${log}" | tr -d ,)"
  where="$("${here}/crash-where.sh" "${here}/../build/qemu_crash_check/pebbleos.elf" "${at[@]:-0x2}")"
  echo "${where}"
  expect "sandos_debug_${kind}" "${where}"
  expect "nif_debug_crash" "${where}"
done
# In the whole log: what is printed is only its end.
boots="$(grep -ac Booting "${here}/../build/qemu_crash_check/qemu-out/uart3.log" || true)"
[ "${boots}" -eq 5 ] || { echo "${boots} boots instead of 5"; ok=0; }
if [ "${ok}" -eq 1 ]; then echo "crash-check: PASS"; else echo "crash-check: FAIL"; exit 1; fi
