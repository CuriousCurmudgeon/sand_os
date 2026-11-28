#!/usr/bin/env bash
# Run a qemu_emery build headless, capturing all three UARTs to files.
#   tools/qemu-headless.sh BUILD_DIR [SECONDS]
# Prints the console UART when done. Exit status is the timeout's.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "${here}/env.sh"
build="$(cd "$1" && pwd)"; secs="${2:-10}"
cmake --build "${build}" --target=qemu_image_micro --target=qemu_image_spi >/dev/null
out="${build}/qemu-out"; mkdir -p "${out}"; rm -f "${out}"/*.log
set +e
timeout --foreground "${secs}" qemu-pebble \
  -rtc base=localtime -monitor none -nographic -display none \
  -serial file:"${out}/uart1.log" -serial file:"${out}/uart2.log" -serial file:"${out}/uart3.log" \
  -machine pebble-emery,audiodev=snd0 -audiodev none,id=snd0 \
  -kernel "${build}/pebbleos.elf" \
  -drive if=mtd,format=raw,file="${build}/qemu_spi_flash.bin" </dev/null
rc=$?
set -e
for f in "${out}"/uart*.log; do
  if [ -s "$f" ]; then echo "=== $(basename "$f")"; cat -v "$f" | tail -n 200; fi
done
exit $rc
