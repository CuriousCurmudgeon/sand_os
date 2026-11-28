#!/usr/bin/env bash
# Run a qemu_emery build headless, capturing all three UARTs to files.
#   tools/qemu-headless.sh BUILD_DIR [SECONDS]
# Prints the console UART when done. Exit status is the timeout's.
#
# SHOTS="2 5" takes screenshots that many seconds after boot, into
# BUILD_DIR/qemu-out/shot-<s>.png. KEYS="3:up 4:select" presses buttons
# (up, down, select, back) at those seconds. KEEP_FLASH=1 keeps the SPI
# flash image of the previous run.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "${here}/env.sh"
build="$(cd "$1" && pwd)"; secs="${2:-10}"
# The SPI flash image (filesystem, settings) is rebuilt every run unless
# KEEP_FLASH=1, like pbl run --keep-flash-image.
targets=(--target=qemu_image_micro)
if [ -z "${KEEP_FLASH:-}" ] || [ ! -f "${build}/qemu_spi_flash.bin" ]; then
  targets+=(--target=qemu_image_spi)
fi
cmake --build "${build}" "${targets[@]}" >/dev/null
out="${build}/qemu-out"; mkdir -p "${out}"; rm -f "${out}"/*.log "${out}"/*.png "${out}"/*.ppm
# CONSOLE_PORT=n serves the console (logs, shell, Pebble protocol frames)
# on TCP port n instead of writing it to uart3.log, for tools/pp-check.py.
console="file:${out}/uart3.log"
[ -n "${CONSOLE_PORT:-}" ] && console="tcp::${CONSOLE_PORT},server=on,wait=off,nodelay=on"
mon="${out}/mon.sock"
rm -f "${mon}"
if [ -n "${SHOTS:-}${KEYS:-}" ]; then
  python3 "${here}/qemu-monitor.py" "${mon}" "${out}" "${SHOTS:-}" "${KEYS:-}" &
fi
set +e
timeout --foreground "${secs}" qemu-pebble \
  -rtc base=localtime -monitor unix:"${mon}",server=on,wait=off -nographic -display none \
  -serial file:"${out}/uart1.log" -serial file:"${out}/uart2.log" -serial "${console}" \
  -machine pebble-emery,audiodev=snd0 -audiodev none,id=snd0 \
  -kernel "${build}/pebbleos.elf" \
  -drive if=mtd,format=raw,file="${build}/qemu_spi_flash.bin" </dev/null
rc=$?
set -e
wait 2>/dev/null || true
for f in "${out}"/uart*.log; do
  if [ -s "$f" ]; then echo "=== $(basename "$f")"; cat -v "$f" | tail -n 200; fi
done
exit $rc
