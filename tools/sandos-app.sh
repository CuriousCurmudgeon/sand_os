#!/usr/bin/env bash
# Build an installable app pack from a mix project that depends on sand_os.
#
#   tools/sandos-app.sh MIX_PROJECT_DIR ENTRY_MODULE
#   tools/sandos-app.sh elixir/examples/big_seconds BigSeconds
#
# The pack holds only the project's own modules (the watch provides SandOS and
# the standard libraries), entry module first, and is named after it:
# build/apps/Elixir.BigSeconds.avm. Install it with tools/sandos-install.py.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "${here}/env.sh"
proj="$(cd "$1" && pwd)"; entry="Elixir.$2"
app="$(basename "${proj}")"
(cd "${proj}" && MIX_ENV=prod mix compile >/dev/null)
ebin="${proj}/_build/prod/lib/${app}/ebin"
[ -f "${ebin}/${entry}.beam" ] || { echo "no ${entry}.beam in ${ebin}" >&2; exit 1; }
beams=("${ebin}/${entry}.beam")
for b in "${ebin}"/*.beam; do [ "$b" = "${ebin}/${entry}.beam" ] || beams+=("$b"); done
out="${SANDOS_ROOT}/build/apps"; mkdir -p "${out}"
"${ATOMVM_BASE}/build/tools/packbeam/packbeam" create --start "${entry}" "${out}/${entry}.avm" "${beams[@]}"
ls -l "${out}/${entry}.avm"
