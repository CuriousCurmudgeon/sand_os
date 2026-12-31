#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check in the emulator that a build that keeps crashing makes way for the
previous one (firmware/src/fallback.c), and when it must not.

    . tools/env.sh; tools/fallback-check.py [SCREENSHOT.png]

Needs build/avm/watch.avm (tools/build-avm.sh watch Watch elixir/watch), and
builds three firmwares that crash some seconds after each boot. The emulator has
no bootloader: the firmware counts its crashes as pblboot does, and the slots
hold made-up images, whose headers say which one pblboot would start.
"""
import os
import random
import shutil
import struct
import subprocess
import sys
import threading
import time
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
# firmware/boards/qemu_pebble_m33.overlay, and where the watch maps the slots
SLOTS = (0x1800000, 0x1B00000)
CODE = (0x12021000, 0x12321000)
NONE = b"\xff" * 4096
ok = True
ran = 0


def check(name, cond, detail=""):
    global ok, ran
    ok &= bool(cond)
    ran += 1
    print(f"{name}: {'ok' if cond else 'FAILED'} {detail}", flush=True)


def image(slot, priority, broken=False, linked=None):
    entry = CODE[slot if linked is None else linked] + 0x101
    content = struct.pack("<LL", 0x20040000, entry) + random.Random(slot).randbytes(100_000)
    crc = zlib.crc32(content) ^ broken
    header = struct.pack("<LLQLLL", 0x96F3B83D, 28, priority, 4096, len(content), crc)
    return header.ljust(4096, b"\xff") + content


def build(name, *options):
    path = os.path.join(ROOT, "build", name)
    log = os.path.join(ROOT, "build", name + ".log")
    with open(log, "w") as f:
        for cmd in (["pbl", "configure", "-b", path, "--board", "qemu_pebble/m33", os.path.join(ROOT, "firmware"),
                     f"-DSANDOS_AVM={ROOT}/build/avm/watch.avm", *options],
                    ["pbl", "build", "-b", path],
                    ["cmake", "--build", path, "--target=qemu_image_micro", "--target=qemu_image_spi"]):
            if subprocess.run(cmd, cwd=os.environ["PEBBLEOS_BASE"], stdout=f, stderr=subprocess.STDOUT).returncode:
                sys.exit(f"{name} does not build, see {log}")
    return path


def run(path, slots, until, seconds, env=None):
    """Runs it with these slots. The console, and the slots afterwards."""
    flash = os.path.join(path, "qemu_spi_flash.bin")
    with open(flash, "r+b") as f:
        for at, data in zip(SLOTS, slots):
            f.seek(at)
            f.write(data.ljust(0x300000, b"\xff"))
    subprocess.run([os.path.join(HERE, "qemu-headless.sh"), path, str(seconds)], stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL, env={**os.environ, "KEEP_FLASH": "1", "UNTIL": until, **(env or {})})
    with open(os.path.join(path, "qemu-out", "uart3.log"), errors="replace") as f:
        console = f.read()
    with open(flash, "rb") as f:
        after = []
        for at, data in zip(SLOTS, slots):
            f.seek(at)
            after.append(f.read(len(data)))
    return console, after


def tail(console):
    if not ok:
        print("  " + "\n  ".join(console.splitlines()[-40:]))


CRASHED = "sandos: crashing, as built for"
RECOVERY = "the bootloader would start the recovery"


def goes_back(path):
    shot = {"SHOTS": "30"} if len(sys.argv) > 1 else {}
    slots = [image(0, 7), image(1, 5)]
    console, after = run(path, slots, "never" if shot else "went back from build .* to ", 32 if shot else 45, shot)
    check("goes back after 3 crashes", console.count(CRASHED) == 3 and "back to the build in slot 1" in console)
    check("it is told the other one crashed", "the other build crashed before: kind 3" in console)
    line = next((x for x in console.splitlines() if "went back from build" in x), "")
    check("and says which", "-crashing to " in line, line)
    header = struct.unpack_from("<LLQLLL", after[0])
    check("the bootloader would start the other", header[2] == 0 and after[1] == slots[1])
    check("and could still start this one", header == struct.unpack_from("<LLQLLL", image(0, 0))
          and after[0][4096:] == slots[0][4096:])
    check("without the recovery firmware", RECOVERY not in console)
    tail(console)
    if shot:
        shutil.copy(os.path.join(path, "qemu-out", "shot-30.png"), sys.argv[1])


def stays(path, name, other):
    slots = [image(0, 7), other]
    console, after = run(path, slots, RECOVERY, 45)
    check(f"does not go back to {name}", "there is no other build" in console and after == slots
          and console.count(CRASHED) == 4 and RECOVERY in console)
    tail(console)


def stable(path):
    # Each crash comes after a stable run: they do not add up.
    console, after = run(path, [image(0, 7), image(1, 5)], "never", 34)
    check("crashes far apart do not add up", console.count(CRASHED) >= 5 and "crashed 3 times" not in console
          and RECOVERY not in console, f"({console.count(CRASHED)} crashes)")
    tail(console)


def stay():
    # Before Elixir is up.
    path = build("qemu_fallback_early", "-DCONFIG_SANDOS_TEST_CRASH_S=1")
    stays(path, "a broken build", image(1, 5, broken=True))
    stays(path, "one that gave up itself", image(1, 0))
    stays(path, "one for the other slot", image(1, 5, linked=0))
    stays(path, "an empty slot", NONE)


threads = [threading.Thread(target=t) for t in (
    lambda: goes_back(build("qemu_fallback", "-DCONFIG_SANDOS_TEST_CRASH_S=3")),
    stay,
    lambda: stable(build("qemu_fallback_stable", "-DCONFIG_SANDOS_TEST_CRASH_S=4", "-DCONFIG_SANDOS_STABLE_AFTER_S=2")),
)]
for t in threads:
    t.start()
for t in threads:
    t.join()
# A check that did not run is no pass.
ok &= ran == 11
print("fallback-check:", "PASS" if ok else "FAIL")
sys.exit(0 if ok else 1)
