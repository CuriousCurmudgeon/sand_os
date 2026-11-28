#!/usr/bin/env bash
# Pack AtomVM's compiled erlang_tests beams (from ../atomvm/build) into
# build/avm/erlang_tests.avm for the test_runner firmware.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "${here}/env.sh"
out="${PEBBLE_ATOMVM_ROOT}/build/avm"; mkdir -p "${out}"
"${ATOMVM_BASE}/build/tools/packbeam/packbeam" create "${out}/erlang_tests.avm" \
  "${ATOMVM_BASE}/build/tests/erlang_tests/"*.beam \
  "${ATOMVM_BASE}/build/libs/estdlib/src/estdlib.avm" \
  "${ATOMVM_BASE}/build/libs/eavmlib/src/eavmlib.avm"
ls -l "${out}/erlang_tests.avm"
