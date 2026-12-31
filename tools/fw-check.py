#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Update the watch's firmware as the phone app does, over the emulator's
console, and look at what is in flash afterwards.

    tools/fw-check.py [build/qemu_watch [BUNDLE]]

Starts the emulator itself. It has no bootloader, so the same firmware starts
again: what counts is that the other slot holds the new one, whole, and only
after a complete update. The image is made up, with the header and the reset
vector of one for slot 1; with a bundle of tools/pt2/make-bundle.py, the ones
in there.
"""
import os
import queue
import random
import signal
import struct
import subprocess
import sys
import threading
import time
import warnings
import zipfile
import zlib

warnings.simplefilter("ignore", SyntaxWarning)

from libpebble2.util.stm32_crc import crc32 as stm32_crc
from pblconsole.link import ConsoleLink
from pblconsole.protocol import FrameTransport

HERE = os.path.dirname(os.path.abspath(__file__))
BUILD = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "build", "qemu_watch"))
PORT = os.environ.get("CONSOLE_PORT", "23457")
SYSTEM, PUT_BYTES = 0x0012, 0xBEEF
FIRMWARE, RECOVERY, RESOURCES = 1, 2, 3
# firmware/boards/qemu_pebble_m33.overlay
SLOT, BANK = 0x1B00000, 0x1E00000
CHUNK = 2000  # the phone app's

ok = True


def check(name, cond, detail=""):
    global ok
    ok &= bool(cond)
    print(f"{name}: {'ok' if cond else 'FAILED'} {detail}", flush=True)
    return cond


def image(size, slot=0x320000, seed=1):
    """A slot image: header, vector table, noise."""
    code = 0x12000000 + slot + 4096
    content = struct.pack("<LL", 0x20040000, code + 0x101) + random.Random(seed).randbytes(size - 4096 - 8)
    header = struct.pack("<LLQLLL", 0x96F3B83D, 28, (0x80 << 56) | 1, 4096, len(content), zlib.crc32(content))
    return header.ljust(4096, b"\xff") + content


def flash(offset, length):
    with open(os.path.join(BUILD, "qemu_spi_flash.bin"), "rb") as f:
        f.seek(offset)
        return f.read(length)


class Refused(Exception):
    pass


logs = []
emulator = subprocess.Popen([os.path.join(HERE, "qemu-headless.sh"), BUILD, "110"],
                            env={**os.environ, "CONSOLE_PORT": PORT}, stdout=subprocess.DEVNULL,
                            start_new_session=True)
link = ConsoleLink(f"socket://localhost:{PORT}", on_log=lambda line, m: logs.append(line))
for _ in range(150):
    try:
        link.open()
        break
    except Exception:
        time.sleep(0.2)


def wait_log(text, start=0, timeout=25):
    deadline = time.time() + timeout
    while time.time() < deadline:
        for i, line in enumerate(logs[start:], start):
            if text in line:
                return i + 1
        time.sleep(0.05)
    return None


def answer(endpoint, timeout=35):
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            packet = inbound.get(timeout=0.5)
        except queue.Empty:
            continue
        length, got = struct.unpack(">HH", packet[:4])
        if got == endpoint:
            return packet[4:4 + length]
    raise Refused("no answer")


def read():
    # Not a PebbleConnection's reader: libpebble2 does not know all of these messages.
    while True:
        inbound.put(watch.read_packet()[1])


def send(endpoint, payload):
    watch.send_packet(struct.pack(">HH", len(payload), endpoint) + payload)


def put(payload):
    send(PUT_BYTES, payload)
    result, cookie = struct.unpack(">BL", answer(PUT_BYTES))
    if result != 1:
        raise Refused(f"nack to {payload[0]}")
    return cookie


def start(size):
    send(SYSTEM, struct.pack("<BBLL", 0, 1, 0, size))
    return answer(SYSTEM)


def put_object(kind, data, crc=None):
    cookie = put(struct.pack(">BLBB", 1, len(data), kind, 0))
    for i in range(0, len(data), CHUNK):
        chunk = data[i:i + CHUNK]
        put(struct.pack(">BLL", 2, cookie, len(chunk)) + chunk)
    put(struct.pack(">BLL", 3, cookie, stm32_crc(data) if crc is None else crc))
    return cookie


def refused(name, f):
    try:
        f()
        check(name, False, "it was taken")
    except Refused as e:
        check(name, "nack" in str(e), f"({e})")


try:
    if not check("the watch comes up", wait_log("sandos: system up")):
        sys.exit(1)
    watch = FrameTransport(link)
    watch.connect()
    inbound = queue.Queue()
    threading.Thread(target=read, daemon=True).start()

    send(SYSTEM, b"\x00\x0b")
    check("says that nothing of an update is there", answer(SYSTEM) == b"\x00\x0c" + bytes(18))
    small = image(100_000)
    refused("refused: a firmware out of the blue", lambda: put_object(FIRMWARE, small))

    check("an update starts", start(len(small)) == b"\x00\x0a\x01")
    refused("refused: a recovery firmware", lambda: put_object(RECOVERY, small))
    start(len(small))
    refused("refused: larger than the slot", lambda: put(struct.pack(">BLBB", 1, 0x300001, FIRMWARE, 0)))
    start(len(small))
    refused("refused: a wrong checksum", lambda: put_object(FIRMWARE, small, crc=1))
    start(len(small))
    refused("refused: built for the other slot", lambda: put_object(FIRMWARE, image(100_000, slot=0x20000)))
    start(len(small))
    broken = small[:50_000] + bytes(100) + small[50_100:]
    refused("refused: broken before it was sent", lambda: put_object(FIRMWARE, broken))
    start(len(small))
    put_object(FIRMWARE, small)
    send(SYSTEM, b"\x00\x03")
    check("given up by the phone", wait_log("update failed: :phone"))
    time.sleep(0.5)
    check("none of these can be started", flash(SLOT, 256) == b"\xff" * 256)

    # As large as ours.
    firmware, resources = image(1_700_000, seed=2), random.Random(3).randbytes(300_000)
    if len(sys.argv) > 2:
        with zipfile.ZipFile(sys.argv[2]) as z:
            firmware = z.read("slot1/pebbleos.bin")
            slot0 = z.read("slot0/pebbleos.bin")
        start(len(slot0))
        refused("refused: the bundle's firmware for slot 0", lambda: put_object(FIRMWARE, slot0))
    mark = len(logs)
    check("the update starts", start(len(firmware) + len(resources)) == b"\x00\x0a\x01")
    began = time.time()
    cookies = [put_object(FIRMWARE, firmware), put_object(RESOURCES, resources)]
    print(f"  {len(firmware) + len(resources)} bytes in {time.time() - began:.0f} s")
    for cookie in cookies:
        put(struct.pack(">BL", 5, cookie))
    check("not to be started before it is complete", flash(SLOT, 256) == b"\xff" * 256)
    send(SYSTEM, b"\x00\x02")
    check("complete", wait_log("sandos: update complete", mark))
    check("the watch restarts", wait_log("sandos: rebooting", mark))
    check("and comes up", wait_log("sandos: system up", mark))
    check("the firmware is in the other slot, whole", flash(SLOT, len(firmware)) == firmware)
    check("the resources are in their bank", flash(BANK, len(resources)) == resources)
    check("nothing crashed", not any("crash" in line or "Panic" in line for line in logs))
except Refused as e:
    check("the update", False, f"({e})")
finally:
    if not ok:
        time.sleep(0.5)
        for line in logs[-40:]:
            print("  watch:", line.strip())
    os.killpg(emulator.pid, signal.SIGTERM)  # the script and its QEMU
    emulator.wait()
print("fw-check:", "PASS" if ok else "FAIL")
sys.exit(0 if ok else 1)
