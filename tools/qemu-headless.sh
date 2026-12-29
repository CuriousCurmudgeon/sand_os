#!/usr/bin/env bash
# Run a qemu_pebble build headless, capturing all three UARTs to files.
#   tools/qemu-headless.sh BUILD_DIR [SECONDS]
# Prints the console UART when done. Exit status is the timeout's.
#
# SHOTS="2 5" takes screenshots that many seconds after boot, into
# BUILD_DIR/qemu-out/shot-<s>.png. KEYS="3:up 4:select" presses buttons
# (up, down, select, back) at those seconds; "3:back+select@6000" holds
# two together for 6 s; "3:touch=20,30" taps the screen at a pixel and
# "3:touch=20,30-180,200" swipes. KEEP_FLASH=1 keeps the SPI
# flash image of the previous run. UNTIL=regex stops when the console
# matches it.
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
# BT_PORT=n connects the watch's Bluetooth to the HCI controller served on
# TCP port n, for a build with CONFIG_NIMBLE_HCI_DRIVER (tools/bt-check.py).
bt_args=()
[ -n "${BT_PORT:-}" ] && bt_args=(-serial "tcp:127.0.0.1:${BT_PORT}")
# WINDOW=1 shows the screen in a window (keys: arrows; right is select,
# left is back), for playing with the watch while tools talk to it.
display="-nographic -display none"
[ -n "${WINDOW:-}" ] && display="-display sdl"
# The machine, CPU and RAM come from the build's Kconfig, as pbl run does.
kconf() { sed -n "s/^set(CONFIG_$1 \"\(.*\)\")$/\1/p" "${build}/config.cmake"; }
machine="$(kconf QEMU_MACHINE)"
machine_args=(-machine "${machine}")
if [ "$(kconf DT_HAS_QEMU_PEBBLE_AUDIO_ENABLED)" = y ]; then
  machine_args=(-machine "${machine},audiodev=snd0" -audiodev none,id=snd0)
fi
cpu="$(kconf QEMU_CPU)"; [ -n "${cpu}" ] && machine_args+=(-cpu "${cpu}")
ram="$(kconf QEMU_RAM_SIZE)"; [ -n "${ram}" ] && machine_args+=(-m "${ram}B")
mon="${out}/mon.sock"; qmp="${out}/qmp.sock"
rm -f "${mon}" "${qmp}"
if [ -n "${SHOTS:-}${KEYS:-}" ]; then
  python3 "${here}/qemu-monitor.py" "${mon}" "${out}" "${SHOTS:-}" "${KEYS:-}" "${qmp}" &
fi
# UNTIL=regex stops as soon as the console log matches it (console to file
# only), instead of running for the whole timeout.
set +e
timeout --foreground "${secs}" qemu-pebble \
  -rtc base=localtime -monitor unix:"${mon}",server=on,wait=off \
  -qmp unix:"${qmp}",server=on,wait=off ${display} \
  -serial file:"${out}/uart1.log" -serial file:"${out}/uart2.log" -serial "${console}" \
  "${bt_args[@]}" \
  "${machine_args[@]}" \
  -kernel "${build}/pebbleos.elf" \
  -drive if=mtd,format=raw,file="${build}/qemu_spi_flash.bin" </dev/null &
qpid=$!
if [ -n "${UNTIL:-}" ] && [ -z "${CONSOLE_PORT:-}" ]; then
  while kill -0 "${qpid}" 2>/dev/null; do
    if tr -d '\r' < "${out}/uart3.log" 2>/dev/null | grep -aqE "${UNTIL}"; then
      sleep 0.2
      kill "${qpid}" 2>/dev/null
      break
    fi
    sleep 0.2
  done
fi
wait "${qpid}"
rc=$?
set -e
wait 2>/dev/null || true
for f in "${out}"/uart*.log; do
  if [ -s "$f" ]; then echo "=== $(basename "$f")"; cat -v "$f" | tail -n 200; fi
done
exit $rc
