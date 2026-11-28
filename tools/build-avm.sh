#!/usr/bin/env bash
# Build an AVM pack from Erlang sources plus AtomVM's standard libraries.
#   tools/build-avm.sh NAME START_MODULE SRC_DIR... 
# Output: build/avm/NAME.avm. The start module comes first in the pack.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "${here}/env.sh"
name="$1"; start="$2"; shift 2
out="${PEBBLE_ATOMVM_ROOT}/build/avm"; ebin="${out}/${name}.ebin"
rm -rf "${ebin}"; mkdir -p "${ebin}"
for d in "$@"; do
  erlc -o "${ebin}" "$d"/*.erl
done
packbeam="${ATOMVM_BASE}/build/tools/packbeam/packbeam"
libs="${ATOMVM_BASE}/build/libs"
beams=("${ebin}/${start}.beam")
for b in "${ebin}"/*.beam; do [ "$b" = "${ebin}/${start}.beam" ] || beams+=("$b"); done
"${packbeam}" create "${out}/${name}.avm" "${beams[@]}" \
  "${libs}/estdlib/src/estdlib.avm" "${libs}/eavmlib/src/eavmlib.avm"
ls -l "${out}/${name}.avm"
