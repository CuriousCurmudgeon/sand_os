#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Package our obelix firmware into a bundle (.pbz) the Pebble app installs.

    tools/pt2/make-bundle.py [--firmware build/obelix_watch] [--stock build/obelix_stock]

Builds nothing; tools/pt2/flash-sandos.sh builds first. Refuses unless the
firmware build is configured the way the safety of the watch depends on:

  - PBLBOOT image for slot 0 after the 4 KiB header, at 0x20000 (no other
    slot, ever: PRF only writes slot 0);
  - no boot ROM flash table (CONFIG_SF32LB_FTAB), and images.yaml lists only
    our image, so nothing but slot 0 is ever written;
  - boot bits at byte 8 of the retained memory (BKP2R), where pblboot counts
    crashes and reads FORCE_PRF;
  - hardware watchdog on, reboot when the VM exits;
  - the reset keys linked in (Back+Select+Up held 5 s: recovery).

The system resources come from a stock PebbleOS build of the same PebbleOS
commit (--stock): PRF completes an update only with firmware and resources.
Our firmware does not read them. The bundle is written next to the firmware
build as normal_obelix_pvt_sandos-<commit>_slot0.pbz, then checked as
check-bundle.py does.
"""

import argparse
import glob
import os
import re
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
import pt2lib  # noqa: E402

PEBBLEOS = os.environ.get("PEBBLEOS_BASE", os.path.join(os.path.dirname(ROOT), "pebbleos"))
HWREV = "obelix_pvt"

REQUIRED = {
    "CONFIG_BOARD_TARGET": '"obelix@pvt"',
    "CONFIG_SANDOS_PBLBOOT": "y",
    "CONFIG_FIRMWARE_SLOT": "0",
    "CONFIG_FLASH_OFFSET": "0x20000",
    "CONFIG_FIRMWARE_OFFSET": "4096",
    "CONFIG_SANDOS_BOOT_BITS": "y",
    "CONFIG_SANDOS_BOOT_BITS_OFFSET": "8",
    "CONFIG_WATCHDOG": "y",
    "CONFIG_SANDOS_ON_EXIT_REBOOT": "y",
    "CONFIG_INPUT": "y",
}
FORBIDDEN = ("CONFIG_SF32LB_FTAB",)


def read_config(build):
    config = {}
    with open(os.path.join(build, ".config")) as f:
        for line in f:
            m = re.match(r"^(CONFIG_\w+)=(.*)$", line.strip())
            if m:
                config[m.group(1)] = m.group(2)
    return config


def check_build(build):
    problems = []
    config = read_config(build)
    for key, want in REQUIRED.items():
        if config.get(key) != want:
            problems.append(f"{key} is {config.get(key)!r}, must be {want}")
    for key in FORBIDDEN:
        if config.get(key) == "y":
            problems.append(f"{key} is set: it would write the boot ROM flash table")

    with open(os.path.join(build, "images.yaml")) as f:
        files = re.findall(r"^\s+- (\S+)$", f.read(), re.M)
    if [os.path.basename(p) for p in files] != ["pebbleos.hex"]:
        problems.append(f"images.yaml lists {files}, must list only pebbleos.hex")

    nm = subprocess.run(["arm-pebbleos-eabi-nm", os.path.join(build, "pebbleos.elf")],
                        capture_output=True, text=True, check=True).stdout
    if not re.search(r" T sandos_boot_bits_reboot_emergency$", nm, re.M):
        problems.append("the reset keys (src/reset_keys.c) are not in the image")
    return problems


def git(*args, cwd):
    return subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True,
                          check=True).stdout.strip()


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("--firmware", default=os.path.join(ROOT, "build", "obelix_watch"))
    p.add_argument("--stock", default=os.path.join(ROOT, "build", "obelix_stock"))
    args = p.parse_args()

    problems = check_build(args.firmware)
    if problems:
        pt2lib.fail("the firmware build is not safe to bundle:\n  " + "\n  ".join(problems))

    pbpack = os.path.join(args.stock, "system_resources.pbpack")
    if not os.path.exists(pbpack):
        pt2lib.fail(f"no {pbpack}: build stock PebbleOS for obelix@pvt there first")
    # The resources must come from the PebbleOS our firmware is built on: the
    # stock build's own bundle says which commit it is.
    os_commit = git("rev-parse", "--short=9", "HEAD", cwd=PEBBLEOS)
    stock_bundles = sorted(glob.glob(os.path.join(args.stock, "normal_*.pbz")), key=os.path.getmtime)
    if not stock_bundles:
        pt2lib.fail(f"no stock bundle in {args.stock}: run its 'bundle' target")
    stock_commit = pt2lib.check_bundle(stock_bundles[-1])[0].get("commit")
    if stock_commit != os_commit:
        pt2lib.fail(f"stock build is of PebbleOS {stock_commit}, ../pebbleos is at {os_commit}: "
                    "rebuild it")

    # mkbundle and the stm32_crc it imports, as pebble/tools/cmake/bundle.py has them
    sys.path[:0] = [os.path.join(PEBBLEOS, "pebble", "tools"), os.path.join(PEBBLEOS, "tools")]
    import mkbundle  # noqa: E402

    ours = git("rev-parse", "--short=7", "HEAD", cwd=ROOT)
    dirty = "-dirty" if git("status", "--porcelain", "--untracked-files=no", cwd=ROOT) else ""
    version = git("describe", "--tags", cwd=PEBBLEOS)
    timestamp = int(time.time())
    out = os.path.join(args.firmware, f"normal_{HWREV}_sandos-{ours}{dirty}_slot0.pbz")

    bundle = mkbundle.PebbleBundle()
    bundle.add_firmware(os.path.join(args.firmware, "pebbleos.bin"), "normal", timestamp,
                        f"{ours}{dirty}", HWREV, version, 0)
    bundle.add_resources(pbpack, timestamp)
    bundle.add_license(os.path.join(PEBBLEOS, "LICENSE"))
    bundle.write(out)

    summary, problems = pt2lib.check_bundle(out, HWREV)
    pt2lib.print_bundle(summary)
    if problems:
        os.remove(out)
        pt2lib.fail("the bundle failed its checks (removed): " + "; ".join(problems))
    print(f"make-bundle: {out}")


if __name__ == "__main__":
    main()
