#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Put the dev watch back on stock PebbleOS.

    tools/pt2/restore-stock.py --address PHONE_IP                 # through the app's own update
    tools/pt2/restore-stock.py --address PHONE_IP --bundle FILE   # an official .pbz

Our firmware has no Bluetooth, so the way back always starts on the watch:
hold Back + Select + Up for 5 seconds (our reset keys), or hold Back + Up +
Select while it boots (the bootloader's), until the recovery firmware (PRF)
shows. From PRF:

  - by default, the Pebble app installs the current official firmware, as it
    does for any watch in PRF. This tool waits for the watch to show up in
    PRF, checks it is the dev watch, has you start the update in the app,
    and follows it until the watch runs a stock firmware again.
  - with --bundle, it installs that file instead, through install.py's
    checks. Only release builds are accepted: a dev build (any build not of
    an exact release tag, such as one of PebbleOS main) gets a boot priority
    above every release, so later official updates would install into the
    other slot and never boot. --allow-dev-build overrides that.

See docs/flashing.md.
"""

import argparse
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pt2lib  # noqa: E402

POLL = 10
TIMEOUT = 30 * 60


def is_ours(version):
    """SandOS ends its version in -sandos; until 2026-12-29 it was -pos."""
    return (version or "").endswith(("-sandos", "-pos"))


def poll(address, identity, done, what):
    """Ask the connected watch who and what it is until done(info)."""
    deadline = time.monotonic() + TIMEOUT
    last = None
    while time.monotonic() < deadline:
        try:
            pebble, info = pt2lib.connect(address)
            pt2lib.disconnect(pebble)
        except Exception:
            info = None
        state = None if info is None else (info["running"], info["in_recovery"])
        if state != last:
            print(f"  [{time.strftime('%H:%M:%S')}] " + (
                "no watch connected to the app" if info is None else
                f"{info['serial']}: {'PRF ' if info['in_recovery'] else ''}{info['running']}"))
            last = state
        if info is not None:
            problems = pt2lib.check_identity(info, identity)
            if problems:
                raise pt2lib.Refused("the app is connected to another watch: " + "; ".join(problems)
                                     + ". Turn that watch's Bluetooth off.")
            if done(info):
                return info
        time.sleep(POLL)
    raise RuntimeError(f"gave up waiting for {what} after {TIMEOUT // 60} minutes")


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("--address", required=True, help="phone address from the Developer Connection")
    p.add_argument("--bundle", help="an official firmware bundle to install instead")
    p.add_argument("--allow-dev-build", action="store_true",
                   help="accept a bundle with a dev boot priority (see above)")
    args = p.parse_args()
    identity = pt2lib.load_identity()

    if args.bundle:
        summary, problems = pt2lib.check_bundle(args.bundle, "obelix_pvt")
        pt2lib.print_bundle(summary)
        if summary.get("priority") != "release" and not args.allow_dev_build:
            problems.append(f"boot priority is {summary.get('priority')!r}, not 'release': "
                            "later official updates would never boot")
        if problems:
            raise pt2lib.Refused("; ".join(problems))

    print("1. On the watch: hold Back + Select + Up for 5 seconds, until the recovery\n"
          "   screen, a QR code, shows (already there? leave it). If the firmware hangs,\n"
          "   hold Back + Up + Select while the watch boots instead. Keep the\n"
          "   Pebble app open on the phone. Waiting for the watch in PRF...")
    info = poll(args.address, identity, lambda i: i["in_recovery"], "the watch in PRF")
    print("The dev watch is in PRF:")
    pt2lib.print_watch(info)

    if args.bundle:
        pt2lib.confirm(info["serial"], f"install {os.path.basename(args.bundle)} on watch {info['serial']}")
        pt2lib.install_bundle(args.address, args.bundle, identity)
    else:
        print("\n2. In the Pebble app, start the firmware update it offers for this watch\n"
              "   (or, on its watch card, check for a firmware update). Waiting for the\n"
              "   watch to run stock firmware...")

    info = poll(args.address, identity,
                lambda i: not i["in_recovery"] and not is_ours(i["running"]),
                "the watch on stock firmware")
    print("The dev watch runs stock firmware again:")
    pt2lib.print_watch(info)


if __name__ == "__main__":
    try:
        main()
    except pt2lib.Refused as e:
        pt2lib.fail(str(e))
    except RuntimeError as e:
        print(f"FAILED: {e}", file=sys.stderr)
        sys.exit(1)
