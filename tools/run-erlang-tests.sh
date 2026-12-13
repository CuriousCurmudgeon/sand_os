#!/usr/bin/env bash
# Build and run AtomVM's erlang_tests on qemu_pebble/m33 (M2).
# Pass: every test that is not skipped returns what upstream expects and
# leaves the VM heap as it found it. Exit status 0 on pass.
#   tools/run-erlang-tests.sh [extra pbl configure args, e.g. -DCONFIG_POS_VM_HEAP_TRACE=y]
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "${here}/env.sh"
build="${PEBBLE_ATOMVM_ROOT}/build/qemu_tests"
"${here}/build-erlang-tests.sh" >/dev/null
(cd "${PEBBLEOS_BASE}" && pbl configure -b "${build}" --board qemu_pebble/m33 "${PEBBLE_ATOMVM_ROOT}/firmware" \
   -DPOS_MAIN=test_runner -DPOS_AVM="${PEBBLE_ATOMVM_ROOT}/build/avm/erlang_tests.avm" "$@" >/dev/null \
 && pbl build -b "${build}" | grep -E "FLASH|RAM")
UNTIL="^erlang_tests: (PASS|FAIL)" "${here}/qemu-headless.sh" "${build}" 600 >/dev/null 2>&1 || true
log="${build}/qemu-out/uart3.log"
tr -d '\r' < "${log}" | grep -aE "FAILED|LEAK|SKIPPED \(platform\)" || true
tr -d '\r' < "${log}" | grep -a "^erlang_tests: [0-9]"
tr -d '\r' < "${log}" | grep -aq "^erlang_tests: PASS"
