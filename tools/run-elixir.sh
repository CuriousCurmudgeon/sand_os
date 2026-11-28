#!/usr/bin/env bash
# Build an Elixir mix project into the firmware and run it on qemu_emery,
# headless, printing the console.
#
#   tools/run-elixir.sh START_MODULE MIX_PROJECT_DIR [SECONDS] [-- pbl configure args]
#
#   tools/run-elixir.sh PlatformCheck elixir/examples/platform_check 60
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "${here}/env.sh"
start="$1"; proj="$2"; secs="${3:-20}"; shift 2; [ $# -gt 0 ] && shift
[ "${1:-}" = "--" ] && shift
name="$(basename "${proj}")"
build="${PEBBLE_ATOMVM_ROOT}/build/qemu_emery_${name}"
"${here}/build-avm.sh" "${name}" "${start}" "${proj}" >/dev/null
(cd "${PEBBLEOS_BASE}" && pbl configure -b "${build}" --board qemu_emery "${PEBBLE_ATOMVM_ROOT}/firmware" \
   -DPOS_AVM="${PEBBLE_ATOMVM_ROOT}/build/avm/${name}.avm" "$@" >/dev/null \
 && pbl build -b "${build}" | grep -E "FLASH|RAM")
"${here}/qemu-headless.sh" "${build}" "${secs}" 2>/dev/null | tr -d '\r' || true
