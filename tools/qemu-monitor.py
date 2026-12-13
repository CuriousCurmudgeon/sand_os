#!/usr/bin/env python3
"""Drive a running qemu-pebble through its monitor socket: screenshots and
button presses at given times after start. Used by qemu-headless.sh.

    qemu-monitor.py SOCKET OUTDIR "2 5" "3:up 4:select"

A key can be several buttons pressed together, joined with +, and held for a
time in milliseconds after @: "3:back+select+up@6000".
"""
import os
import socket
import sys
import time

sock_path, outdir, shots, keys = sys.argv[1:5]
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
    else:
        names, _, hold = arg.partition("@")
        combo = "-".join(KEYMAP.get(n, n) for n in names.split("+"))
        cmd(f"sendkey {combo} {hold}".rstrip())
