#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Take the README's screenshots, docs/images/*.png, in the emulator.

    tools/run-elixir.sh Watch elixir/watch 5     # build it
    tools/bt-check.py                            # leaves the pairing screen
    tools/sandos-app.sh elixir/examples/big_seconds BigSeconds
    tools/screenshots.py

Run with PebbleOS's venv (tools/env.sh). It sets the watch's clock as a phone
would, walks through the screens, undoes the emulator's backlight (which dims
and tints the picture) and puts each screen in a frame.

Show only what works on a real watch, and neither the Jira app nor its name.
"""
import os
import socket
import subprocess
import sys
import time
import warnings

warnings.simplefilter("ignore", SyntaxWarning)

from PIL import Image, ImageDraw, ImageSequence
from libpebble2.communication import PebbleConnection
from libpebble2.protocol.system import SetUTC, TimeMessage
from libpebble2.services.putbytes import PutBytes, PutBytesType
from pblconsole.link import ConsoleLink
from pblconsole.protocol import FrameTransport

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD = os.path.join(ROOT, "build", "qemu_watch")
OUT = os.path.join(ROOT, "docs", "images")
APP = os.path.join(ROOT, "build", "apps", "Elixir.BigSeconds.avm")
PAIRING = os.path.join(ROOT, "build", "qemu_bt", "bt-check", "pairing.png")
PORT = 23459
CLOCK = 1798538976  # Tuesday 29 December 2026, 10:09:36
KEYS = {"up": "up", "down": "down", "select": "right", "back": "left"}


def true_colors(im):
    """The display has four levels per channel. The backlight scales each
    channel, so the brightest level found (white is on every screen) gives
    the scale."""
    channels = []
    for name, ch in zip("RGB", im.convert("RGB").split()):
        top = ch.getextrema()[1]
        used = [v for v, n in enumerate(ch.histogram()) if n]
        for v in used:
            if abs(v - round(3 * v / top) * top / 3) > 3:
                sys.exit(f"screenshots: {name} levels {used} are not a scaled 64-color picture")
        channels.append(ch.point([min(3, round(3 * v / top)) * 85 for v in range(256)]))
    return Image.merge("RGB", channels)


def frame(screen, bezel=24, scale=2, smooth=4):
    """The screen, pixels doubled, in a rounded dark frame on transparency."""
    w, h = screen.width * scale, screen.height * scale
    size = (w + 2 * bezel, h + 2 * bezel)

    def rounded(box, radius):
        mask = Image.new("L", (size[0] * smooth, size[1] * smooth))
        ImageDraw.Draw(mask).rounded_rectangle([v * smooth for v in box[:2]] +
                                               [v * smooth - 1 for v in box[2:]],
                                               radius * smooth, fill=255)
        return mask.resize(size, Image.LANCZOS)

    im = Image.new("RGBA", size)
    # A lighter edge, to be seen on GitHub's dark theme too.
    im.paste((110, 110, 118, 255), mask=rounded((0, 0, *size), 56))
    body = Image.new("RGBA", size, (24, 24, 27, 255))
    im = Image.composite(body, im, rounded((3, 3, size[0] - 3, size[1] - 3), 53))
    full = Image.new("RGBA", size)
    full.paste(screen.convert("RGBA").resize((w, h), Image.NEAREST), (bezel, bezel))
    return Image.composite(full, im, rounded((bezel, bezel, bezel + w, bezel + h), 20))


def save(name, screen):
    frame(screen).save(os.path.join(OUT, name + ".png"), optimize=True)
    print("screenshots:", name)


class Watch:
    def __init__(self):
        env = dict(os.environ, CONSOLE_PORT=str(PORT))
        self.run = subprocess.Popen([os.path.join(ROOT, "tools", "qemu-headless.sh"), BUILD, "75"],
                                    env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.logs = []
        link = ConsoleLink(f"socket://localhost:{PORT}", on_log=lambda l, m: self.logs.append(l))
        for _ in range(100):
            try:
                link.open()
                break
            except Exception:
                time.sleep(0.2)
        self.wait_log("sandos: system up")
        self.phone = PebbleConnection(FrameTransport(link))
        self.phone.connect()
        self.phone.run_async()
        self.monitor = socket.socket(socket.AF_UNIX)
        self.monitor.connect(os.path.join(BUILD, "qemu-out", "mon.sock"))

    def wait_log(self, text, seconds=30):
        end = time.time() + seconds
        while not any(text in line for line in self.logs):
            if time.time() > end:
                sys.exit(f"screenshots: the watch never said {text!r}")
            time.sleep(0.1)

    def set_clock(self):
        self.phone.send_packet(TimeMessage(kind=3, message=SetUTC(unix_time=CLOCK, utc_offset=0,
                                                                  tz_name="UTC")))
        time.sleep(1)

    def press(self, *names):
        for name in names:
            self.monitor.sendall(f"sendkey {KEYS[name]}\n".encode())
            time.sleep(0.5)

    def shot(self):
        path = os.path.join(BUILD, "qemu-out", "readme.ppm")
        if os.path.exists(path):
            os.remove(path)
        time.sleep(0.7)
        self.monitor.sendall(f"screendump {path}\n".encode())
        time.sleep(0.7)
        return true_colors(Image.open(path))

    def open(self, index):
        """Opens the launcher and picks its entry number `index`."""
        self.press("select", *["down"] * index, "select")


def entries():
    """The apps in the launcher's order, and the watchfaces, as in elixir/watch."""
    source = open(os.path.join(ROOT, "elixir", "watch", "lib", "watch.ex")).read()
    lists = {key: [m.strip() for m in source.split(f"{key}: [")[1].split("]")[0].split(",")]
             for key in ("watchfaces", "apps")}
    return lists["apps"], lists["watchfaces"]


def main():
    for path in (APP, PAIRING):
        if not os.path.exists(path):
            sys.exit(f"screenshots: no {path}, see the top of this script")
    order, faces = entries()
    chooser = order.index("SandOS.Watchfaces")
    watch = Watch()
    try:
        watch.set_clock()
        save("digital", watch.shot())

        # Far enough down that the apps we do not show are off the top.
        watch.press("select", *["down"] * order.index("SandOS.Bluetooth.App"))
        save("launcher", watch.shot())
        watch.press("back")

        watch.open(order.index("Stopwatch"))
        watch.press("select")
        time.sleep(6)
        watch.press("select")
        save("stopwatch", watch.shot())
        watch.press("back")

        watch.open(chooser)
        watch.press(*["down"] * faces.index("Clock.Analog"), "select")
        watch.set_clock()
        save("analog", watch.shot())

        PutBytes(watch.phone, PutBytesType.File, open(APP, "rb").read(), bank=0,
                 filename=os.path.basename(APP)).send()
        watch.wait_log("sandos: installed")
        # The new one is the last, up from the first; the one shown is Analog.
        watch.open(chooser)
        watch.press(*["up"] * (faces.index("Clock.Analog") + 1), "select")
        watch.set_clock()
        save("big_seconds", watch.shot())
    finally:
        # Ends the emulator, and with it the script that runs it.
        watch.monitor.sendall(b"quit\n")
        watch.run.wait(10)

    save("pairing", true_colors(Image.open(PAIRING)))
    gif = Image.open(os.path.join(OUT, "loading.gif"))
    frames, times = [], []
    for f in ImageSequence.Iterator(gif):
        times.append(f.info.get("duration", 100))
        frames.append(frame(true_colors(f)))
    frames[0].save(os.path.join(OUT, "loading.png"), save_all=True, append_images=frames[1:],
                   duration=times, loop=0, optimize=True)
    print("screenshots: loading,", len(frames), "frames")


if __name__ == "__main__":
    main()
