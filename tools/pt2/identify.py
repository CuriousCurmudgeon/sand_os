#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Ask the watch the Pebble app is connected to who it is. Read only.

    tools/pt2/identify.py --address PHONE_IP          # show it
    tools/pt2/identify.py --address PHONE_IP --save   # record it as the dev watch

PHONE_IP is the address the Pebble app shows when its Developer Connection
is on. --save writes the serial and Bluetooth address to
~/.config/sandos/dev-watch.json, outside the repository; install.py
refuses any other watch. Save only with the primary watch out of reach of the
phone (its Bluetooth off), so the connected watch can only be the dev watch.
"""

import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pt2lib  # noqa: E402


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("--address", required=True, help="phone address from the Developer Connection")
    p.add_argument("--save", action="store_true", help="record this watch as the dev watch")
    args = p.parse_args()

    _, info = pt2lib.connect(args.address)
    print("The Pebble app is connected to:")
    pt2lib.print_watch(info)

    try:
        identity = pt2lib.load_identity()
    except pt2lib.Refused:
        identity = None
    if identity:
        problems = pt2lib.check_identity(info, identity)
        print("\nThis is the recorded dev watch." if not problems else
              "\nThis is NOT the recorded dev watch: " + "; ".join(problems))

    if args.save:
        if identity and not pt2lib.check_identity(info, identity):
            print("Already recorded; nothing to do.")
            return
        if identity:
            pt2lib.fail(f"another dev watch is recorded in {pt2lib.IDENTITY_PATH}: "
                        "remove that file first if the dev watch really changed")
        print("\nRecord it as the dev watch only if your primary watch's Bluetooth is off.")
        if input("Is the watch above the dev watch? [yes/no] ").strip().lower() != "yes":
            pt2lib.fail("not recorded")
        pt2lib.save_identity(info)
        print(f"Recorded in {pt2lib.IDENTITY_PATH}")


if __name__ == "__main__":
    try:
        main()
    except pt2lib.Refused as e:
        pt2lib.fail(str(e))
    except RuntimeError as e:
        print(f"FAILED: {e}", file=sys.stderr)
        sys.exit(1)
