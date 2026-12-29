#!/usr/bin/env python3
"""Drive a running qemu-pebble through its monitor socket: screenshots and
button presses at given times after start. Used by qemu-headless.sh.

    qemu-monitor.py SOCKET OUTDIR "2 5" "3:up 4:select" [QMP_SOCKET]

A key can be several buttons pressed together, joined with +, and held for a
time in milliseconds after @: "3:back+select+up@6000". "3:touch=20,30" taps
the screen at a pixel, "3:touch=20,30-180,200" swipes (through QMP_SOCKET).
"""
import json
import os
import socket
import sys
import time

sock_path, outdir, shots, keys = sys.argv[1:5]
qmp_path = sys.argv[5] if len(sys.argv) > 5 else None
WIDTH, HEIGHT = 200, 228
events = []
for s in shots.split():
    events.append((float(s), "shot", s))
for k in keys.split():
    t, name = k.split(":")
    events.append((float(t), "key", name))
events.sort()

# Pebble buttons on the emulator's keyboard: the arrow keys.
KEYMAP = {"up": "up", "down": "down", "select": "right", "back": "left"}

start = time.time()
conn = None
while conn is None and time.time() - start < 10:
    try:
        conn = socket.socket(socket.AF_UNIX)
        conn.connect(sock_path)
    except OSError:
        conn = None
        time.sleep(0.05)
if conn is None:
    sys.exit("monitor socket never came up")
conn.settimeout(0.2)


def cmd(line):
    conn.sendall((line + "\n").encode())
    time.sleep(0.2)
    try:
        conn.recv(65536)
    except OSError:
        pass


class Qmp:
    """The monitor cannot send absolute positions: QMP can."""

    def __init__(self, path):
        self.sock = socket.socket(socket.AF_UNIX)
        self.sock.connect(path)
        self.file = self.sock.makefile("r")
        self.file.readline()  # greeting
        self.execute("qmp_capabilities")

    def execute(self, command, **arguments):
        self.sock.sendall(json.dumps({"execute": command, "arguments": arguments}).encode())
        while True:
            reply = json.loads(self.file.readline())
            if "error" in reply:
                sys.exit(f"qemu-monitor: {command}: {reply['error']}")
            if "return" in reply:
                return

    def finger(self, x, y, down=None):
        events = [{"type": "abs", "data": {"axis": a, "value": int((v + 0.5) / size * 0x7FFF)}}
                  for a, v, size in (("x", x, WIDTH), ("y", y, HEIGHT))]
        if down is not None:
            events.append({"type": "btn", "data": {"button": "left", "down": down}})
        self.execute("input-send-event", events=events)


qmp = None


def touch(spec, steps=10):
    global qmp
    qmp = qmp or Qmp(qmp_path)
    ends = [tuple(map(int, p.split(","))) for p in spec.split("-")]
    (x1, y1), (x2, y2) = ends[0], ends[-1]
    qmp.finger(x1, y1, True)
    for i in range(1, steps + 1) if len(ends) > 1 else ():
        time.sleep(0.03)
        qmp.finger(x1 + (x2 - x1) * i // steps, y1 + (y2 - y1) * i // steps)
    time.sleep(0.05)
    qmp.finger(x2, y2, False)


for t, kind, arg in events:
    delay = start + t - time.time()
    if delay > 0:
        time.sleep(delay)
    if kind == "shot":
        ppm = os.path.join(outdir, f"shot-{arg}.ppm")
        cmd(f"screendump {ppm}")
        for _ in range(20):
            if os.path.exists(ppm) and os.path.getsize(ppm) > 0:
                break
            time.sleep(0.1)
        try:
            from PIL import Image
            Image.open(ppm).save(os.path.join(outdir, f"shot-{arg}.png"))
            os.remove(ppm)
        except Exception as e:  # keep the PPM if Pillow is missing
            print(f"qemu-monitor: {e}", file=sys.stderr)
    elif arg.startswith("touch="):
        touch(arg.removeprefix("touch="))
    else:
        names, _, hold = arg.partition("@")
        combo = "-".join(KEYMAP.get(n, n) for n in names.split("+"))
        cmd(f"sendkey {combo} {hold}".rstrip())
