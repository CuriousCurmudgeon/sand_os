#!/usr/bin/env python3
"""Install an app pack on the watch over Put Bytes, as a file object.

    tools/sandos-install.py build/apps/Elixir.BigSeconds.avm [localhost:23456]

Talks over the emulator's console (CONSOLE_PORT on qemu-headless.sh). Run
with PebbleOS's venv (tools/env.sh).
"""
import os
import sys
import time
import warnings

warnings.simplefilter("ignore", SyntaxWarning)

from libpebble2.communication import PebbleConnection
from libpebble2.services.putbytes import PutBytes, PutBytesType
from pblconsole.link import ConsoleLink
from pblconsole.protocol import FrameTransport

path = sys.argv[1]
addr = sys.argv[2] if len(sys.argv) > 2 else "localhost:23456"
logs = []
link = ConsoleLink(f"socket://{addr}", on_log=lambda line, m: logs.append(line))
for _ in range(50):
    try:
        link.open()
        break
    except Exception:
        time.sleep(0.2)
deadline = time.time() + 20
while not any("sandos: system up" in l for l in logs) and time.time() < deadline:
    time.sleep(0.1)
pebble = PebbleConnection(FrameTransport(link))
pebble.connect()
pebble.run_async()

data = open(path, "rb").read()
name = os.path.basename(path)
t0 = time.time()
try:
    PutBytes(pebble, PutBytesType.File, data, bank=0, filename=name).send()
except Exception as e:
    print(f"install: FAILED {e!r}")
    time.sleep(0.5)
    for line in logs:
        print("  watch:", line.strip())
    sys.exit(1)
print(f"sent {name}: {len(data)} bytes in {time.time() - t0:.1f} s")
time.sleep(1)
for line in logs:
    if "sandos:" in line and ("install" in line or "error" in line.lower()):
        print("  watch:", line.strip())
ok = any("sandos: installed" in l for l in logs)
print("install:", "ok" if ok else "FAILED")
sys.exit(0 if ok else 1)
