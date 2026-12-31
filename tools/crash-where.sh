#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Which code a firmware crash's addresses are, as Hardware test > Crashes shows
# them on the watch.
#
#   tools/crash-where.sh BUILD ADDRESS...
#   tools/crash-where.sh 7127fa7 0x79754 0x53528
#
# BUILD is what the page says (-slot1 included), or the path of a pebbleos.elf. flash-sandos.sh
# keeps the ELF file of every build it makes, in build/obelix_watch.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "${here}/env.sh"
[ $# -ge 2 ] || { sed -n '4,11s/^# \{0,1\}//p' "$0" >&2; exit 2; }
elf="$1"; shift
[ -f "${elf}" ] || elf="${SANDOS_ROOT}/build/obelix_watch/sandos-${elf}.elf"
[ -f "${elf}" ] || { echo "no ${elf}: build that commit again (flash-sandos.sh --build-only)" >&2; exit 1; }
bin="${PEBBLEOS_SDK_ROOT}/arm-pebbleos-eabi/bin/arm-pebbleos-eabi"
base="$("${bin}-nm" "${elf}" | sed -n 's/^\([0-9a-f]*\) . arch_vector_table$/\1/p')"
for a in "$@"; do
  # They are just past the instruction or call (firmware/src/crash.h).
  "${bin}-addr2line" -e "${elf}" -fpi "$(printf '0x%x' $((0x${base} + a - 1)))" | sed "s|^|${a} |"
done
