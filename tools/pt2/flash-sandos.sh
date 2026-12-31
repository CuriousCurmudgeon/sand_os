#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Build our firmware for the Pebble Time 2 and install it on the dev watch.
#
#   tools/pt2/flash-sandos.sh --address PHONE_IP           # build, check, install
#   tools/pt2/flash-sandos.sh --address PHONE_IP --dry-run # build, check, ask the watch; send nothing
#   tools/pt2/flash-sandos.sh --build-only                 # build and check; no phone
#   ... --crashing                     # a build that crashes 20 s after each boot, to see
#                                      # the watch go back to the one before it
#   ... --recovery                     # install through the recovery firmware in any case
#
# Steps, each stopping everything on failure:
#   1. the system pack from elixir/watch
#   2. our firmware for obelix@pvt, for each slot
#                                           -> build/obelix_watch, build/obelix_watch_slot1
#   3. stock PebbleOS of the same commit,   -> build/obelix_stock
#      for its system resources (PRF wants firmware and resources)
#   4. the bundle, refused unless the build has every safety property
#      (tools/pt2/make-bundle.py) and the bundle passes check-bundle.py
#   5. install.py: only on the recorded dev watch, after you type the last 4
#      characters of its serial
#
# Read docs/flashing.md first: the way back must be proven before this runs.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "${here}/../.." && pwd)"
. "${root}/tools/env.sh"

address=""; dry_run=""; build_only=""; recovery=""; crash=0
while [ $# -gt 0 ]; do
  case "$1" in
    --address) address="$2"; shift 2 ;;
    --dry-run) dry_run="--dry-run"; shift ;;
    --build-only) build_only=1; shift ;;
    --recovery) recovery="--recovery"; shift ;;
    --crashing) crash=20; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
if [ -z "${build_only}" ] && [ -z "${address}" ]; then
  echo "give --address PHONE_IP (the Developer Connection's), or --build-only" >&2
  exit 2
fi
need="$(cat "${PEBBLEOS_BASE}/SDK_VERSION")"; have="${PEBBLEOS_SDK_ROOT##*-}"
if [ "$(printf '%s\n' "${need}" "${have}" | sort -V | head -1)" != "${need}" ]; then
  echo "SDK ${PEBBLEOS_SDK_ROOT} is older than ${need}: install it (docs/building.md), open a new shell" >&2
  exit 2
fi

watch="${root}/build/obelix_watch"; slot1="${watch}_slot1"; stock="${root}/build/obelix_stock"
log="${root}/build/flash-sandos.log"; : > "${log}"
step() { echo "== $*"; }
run() { "$@" >>"${log}" 2>&1 || { echo "failed: $*  (log: ${log})" >&2; tail -20 "${log}" >&2; exit 1; }; }

step "1/5 system pack"
run "${root}/tools/build-avm.sh" watch Watch "${root}/elixir/watch"

step "2/5 our firmware for obelix@pvt"
(cd "${PEBBLEOS_BASE}" && run pbl configure -b "${watch}" --board obelix@pvt "${root}/firmware" \
    -DSANDOS_AVM="${root}/build/avm/watch.avm" -DCONFIG_SANDOS_TEST_CRASH_S="${crash}" && run pbl build -b "${watch}" \
  && run pbl configure -b "${slot1}" --board obelix@pvt "${root}/firmware" \
    -DSANDOS_AVM="${root}/build/avm/watch.avm" -DCONFIG_SANDOS_TEST_CRASH_S="${crash}" -DCONFIG_FIRMWARE_SLOT=1 && run pbl build -b "${slot1}")

step "3/5 stock PebbleOS resources"
(cd "${PEBBLEOS_BASE}" && run pbl configure -b "${stock}" --board obelix@pvt pebble/apps/normal \
    && run pbl build -b "${stock}" && run cmake --build "${stock}" --target bundle)

step "4/5 bundle"
"${here}/make-bundle.py" --firmware "${watch}" --slot1 "${slot1}" --stock "${stock}" | tee -a "${log}"
bundle="$(ls -t "${watch}"/normal_obelix_pvt_sandos-*.pbz | head -1)"

# For tools/crash-where.sh. The firmware's build is in the bundle's name.
name="$(basename "${bundle}" .pbz)"; name="sandos-${name##*sandos-}"
cp "${watch}/pebbleos.elf" "${watch}/${name}.elf"
cp "${slot1}/pebbleos.elf" "${watch}/${name}-slot1.elf"

if [ -n "${build_only}" ]; then
  echo "Built and checked: ${bundle}"
  exit 0
fi
step "5/5 install"
"${here}/install.py" --address "${address}" ${dry_run} ${recovery} "${bundle}"
