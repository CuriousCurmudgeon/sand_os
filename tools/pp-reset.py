#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
#
# Ask the watch to reboot into the recovery firmware, as the phone app does
# before installing a firmware, and check the boot bits it comes back with.
# In QEMU there is no bootloader to consume FORCE_PRF, so the firmware boots
# again and reports the bit as it found it.
#
#   CONSOLE_PORT=23456 KEEP_FLASH=1 tools/qemu-headless.sh build/qemu_emery_watch 40 &
#   tools/pp-reset.py [host:port]

import re
import sys
import time

from libpebble2.communication import PebbleConnection
from libpebble2.protocol.system import Reset
from pblconsole.link import ConsoleLink
from pblconsole.protocol import FrameTransport

FORCE_PRF = 1 << 17
RESET_LOOP = 7 << 11

addr = sys.argv[1] if len(sys.argv) > 1 else "localhost:23456"
logs = []
link = ConsoleLink(f"socket://{addr}", on_log=lambda line, m: logs.append(line))
for _ in range(50):
    try:
        link.open()
        break
    except Exception:
        time.sleep(0.2)


def wait_for(pattern, start=0, timeout=20):
    deadline = time.time() + timeout
    while time.time() < deadline:
        for i, line in enumerate(logs[start:], start):
            m = re.search(pattern, line)
            if m:
                return i, m
        time.sleep(0.1)
    return None, None


up, _ = wait_for("pos: system up")
if up is None:
    print("pp-reset: FAILED, the watch did not come up")
    sys.exit(1)
pebble = PebbleConnection(FrameTransport(link))
pebble.connect()
pebble.run_async()
pebble.send_packet(Reset(command=Reset.Command.PRF))

ok = True
i, _ = wait_for("rebooting into the recovery firmware", up)
print(f"reboot into recovery requested: {'ok' if i is not None else 'FAILED'}")
ok &= i is not None
i, m = wait_for(r"pos: boot bits 0x([0-9a-f]+)", (i or up) + 1)
bits = int(m.group(1), 16) if m else None
good = bits is not None and bits & FORCE_PRF
print(f"FORCE_PRF set across the reboot: {'ok' if good else 'FAILED'} "
      f"({'0x%08x' % bits if bits is not None else 'no boot bits line'})")
ok &= bool(good)
print("pp-reset:", "PASS" if ok else "FAIL")
if not ok:
    for line in logs:
        print("  watch:", line.strip())
sys.exit(0 if ok else 1)
