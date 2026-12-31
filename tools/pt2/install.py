#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Install a firmware bundle on the dev watch through the Pebble app.

    tools/pt2/install.py --address PHONE_IP BUNDLE [--dry-run]

The only tool that writes to a watch. Before anything is sent:

  1. the bundle passes check-bundle.py's checks (PBLBOOT header and CRC, code
     linked for its slot, system resources included);
  2. the watch the Pebble app is connected to has the serial and Bluetooth
     address recorded by identify.py --save, so it cannot be another watch;
  3. you type the last 4 characters of that serial.

--dry-run does 1 and 2 and stops. The app then installs the bundle as it
does any firmware update: into the slot that is not running if the bundle is
for both and the watch runs a SandOS that takes updates, otherwise through the
recovery firmware (PRF), which writes slot 0. --recovery goes that way in any
case. See docs/flashing.md.
"""

import argparse
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pt2lib  # noqa: E402

HWREV = "obelix_pvt"


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("--address", required=True, help="phone address from the Developer Connection")
    p.add_argument("--hwrev", default=HWREV, help=f"board the firmware must be for ({HWREV})")
    p.add_argument("--dry-run", action="store_true", help="check everything, send nothing")
    p.add_argument("--recovery", action="store_true", help="install through the recovery firmware")
    p.add_argument("bundle")
    args = p.parse_args()

    print("Bundle:")
    summary, problems = pt2lib.check_bundle(args.bundle, args.hwrev)
    pt2lib.print_bundle(summary)
    if problems:
        raise pt2lib.Refused("the bundle failed its checks: " + "; ".join(problems))

    identity = pt2lib.load_identity()
    pebble, info = pt2lib.connect(args.address)
    print("Connected watch:")
    pt2lib.print_watch(info)
    problems = pt2lib.check_identity(info, identity)
    if problems:
        raise pt2lib.Refused("the connected watch is not the dev watch: " + "; ".join(problems))
    print("It is the recorded dev watch.")
    problems = pt2lib.check_hardware(info, summary.get("hwrev"))
    if problems:
        raise pt2lib.Refused("the bundle is for other hardware: " + "; ".join(problems))
    print(f"The bundle is for its hardware revision, {summary['hwrev']}.")
    both = summary["slot"] != 0
    direct = both and not args.recovery and pt2lib.updates_itself(pebble, info)
    if direct:
        print("The watch takes the update while it runs, and restarts at the end.")
    else:
        print("The app reboots the watch into the recovery firmware, which installs it.")

    if args.dry_run:
        print("\nDry run: all checks passed, nothing sent.")
        return

    print("\nBefore going on: the watch is charged (over 50%), your primary watch's "
          "Bluetooth is off, and the Pebble app stays in the foreground until this ends.")
    pt2lib.confirm(info["serial"], f"install {os.path.basename(args.bundle)} "
                   f"({summary.get('version')}) on watch {info['serial']}")
    if both and not direct and not info["in_recovery"]:
        # Without one for the other slot, the app takes the recovery firmware.
        with tempfile.TemporaryDirectory() as tmp:
            only = os.path.join(tmp, os.path.basename(args.bundle))
            pt2lib.slot0_only(args.bundle, only)
            problems = pt2lib.check_bundle(only, args.hwrev)[1]
            if problems:
                raise pt2lib.Refused("its slot 0 part failed its checks: " + "; ".join(problems))
            pt2lib.install_bundle(args.address, only, identity)
    else:
        pt2lib.install_bundle(args.address, args.bundle, identity)


if __name__ == "__main__":
    try:
        main()
    except pt2lib.Refused as e:
        pt2lib.fail(str(e))
    except RuntimeError as e:
        print(f"FAILED: {e}", file=sys.stderr)
        sys.exit(1)
