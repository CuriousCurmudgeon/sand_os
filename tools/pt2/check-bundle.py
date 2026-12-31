#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check a firmware bundle (.pbz) before it goes near the dev watch. Read only.

    tools/pt2/check-bundle.py BUNDLE [--hwrev HWREV]

Passes only for what the stock bootloader and recovery firmware expect: a
normal firmware for slot 0 with system resources, a valid PBLBOOT header and
CRC, and code linked to run from slot 0 (0x12021000); in a bundle for both
slots, also one for slot 1. Works for our bundles and stock ones alike.
install.py runs the same checks.
"""

import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pt2lib  # noqa: E402


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("bundle")
    p.add_argument("--hwrev", help="board the firmware must be for, e.g. obelix_pvt")
    args = p.parse_args()

    summary, problems = pt2lib.check_bundle(args.bundle, args.hwrev)
    pt2lib.print_bundle(summary)
    for problem in problems:
        print(f"  PROBLEM: {problem}")
    print("check-bundle:", "FAIL" if problems else "PASS")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
