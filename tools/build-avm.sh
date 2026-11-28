#!/usr/bin/env bash
# Build an AVM pack from Elixir mix projects plus AtomVM's libraries.
#
#   tools/build-avm.sh NAME START_MODULE MIX_PROJECT_DIR...
#
#   tools/build-avm.sh hello Hello elixir/examples/hello
#
# START_MODULE is an Elixir module name with a start/0; it goes first in the
# pack, which is how AtomVM picks the entry point. Output: build/avm/NAME.avm.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "${here}/env.sh"
name="$1"; start="Elixir.$2"; shift 2
out="${PEBBLE_ATOMVM_ROOT}/build/avm"; mkdir -p "${out}"

beams=()
for proj in "$@"; do
  proj="$(cd "${proj}" && pwd)"
  (cd "${proj}" && MIX_ENV=prod mix compile >/dev/null)
  # The project and its path dependencies.
  for b in "${proj}/_build/prod/lib/"*/ebin/*.beam; do beams+=("$b"); done
done

startbeam=""
rest=()
for b in "${beams[@]}"; do
  if [ "$(basename "$b")" = "${start}.beam" ]; then startbeam="$b"; else rest+=("$b"); fi
done
if [ -z "${startbeam}" ]; then echo "start module ${start} not found" >&2; exit 1; fi

libs="${ATOMVM_BASE}/build/libs"
"${ATOMVM_BASE}/build/tools/packbeam/packbeam" create "${out}/${name}.avm" \
  "${startbeam}" "${rest[@]}" \
  "${libs}/exavmlib/lib/exavmlib.avm" \
  "${libs}/estdlib/src/estdlib.avm" \
  "${libs}/eavmlib/src/eavmlib.avm"
ls -l "${out}/${name}.avm"
