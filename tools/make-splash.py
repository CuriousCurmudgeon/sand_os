#!/usr/bin/env python3
"""Make the icon and the loading screen from one drawing, an hourglass:

    art/icon.svg, art/icon.png, art/icon-48.png
    firmware/assets/splash.bin   the empty glass, and where the sand is

    tools/make-splash.py        # needs rsvg-convert (librsvg) and Pillow

The results are committed: building the firmware needs neither. splash.bin is
SIZE x SIZE bytes, one XRGB2222 pixel each, as the display takes them, then
two bytes a frame: the level of the sand above the neck and below it. The
sand covers the pixels of the glass's inside (INSIDE) that are at or below
the level, see sand_key() here and splash_draw() in
firmware/bindings/sandos_display.c, which must agree.
"""

import io
import os
import subprocess

from PIL import Image

SIZE = 120
FRAMES = 40
FULL = 0.62  # of the upper bulb, at the start
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

BACKGROUND, INSIDE, SAND = "#000055", "#0055AA", "#FFAA00"
GLASS = "M36 24 V34 C36 51 59.500 54 59.500 64 C59.500 74 36 77 36 94 V104 H92 V94 C92 77 68.500 74 68.500 64 C68.500 54 92 51 92 34 V24 Z"
OUTLINE = f"""<path d="{GLASS}" fill="none" stroke="#AAFFFF" stroke-width="5"/>
<path d="M44.500 33 C44.500 41 48 44.500 52 47.500 M44.500 95 C44.500 90 46 87 48 85" fill="none" stroke="#FFFFFF" stroke-width="4" stroke-linecap="round"/>
<g fill="#FFFFFF"><rect x="24" y="11" width="80" height="14" rx="7"/><rect x="24" y="103" width="80" height="14" rx="7"/></g>
<path d="M31 21.500 H97 M31 113.500 H97" stroke="#AAAAAA" stroke-width="3" stroke-linecap="round"/>"""
STILL = f"""<g clip-path="url(#g)" fill="{SAND}"><path d="M30 43 Q64 51 98 43 V64 H30Z"/><rect x="62" y="60" width="4" height="44"/>
<path d="M30 106 V97 C46 95 55 80 64 80 C73 80 82 95 98 97 V106Z"/></g>"""


def svg(view, back, sand):
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="{view}"><title>SandOS</title>
<defs><clipPath id="g"><path d="{GLASS}"/></clipPath></defs>
{back}
<path d="{GLASS}" fill="{INSIDE}"/>
{sand}
{OUTLINE}
</svg>
"""


def render(source, size):
    return subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size)], input=source.encode(),
                          check=True, capture_output=True).stdout


def write(path, data):
    with open(os.path.join(ROOT, path), "wb") as f:
        f.write(data)


def sand_key(x, y):
    """A pixel's place in the order the sand covers them: a hollow above the
    neck, a heap below it. Twice the row, to keep halves."""
    dx = abs(2 * x - (SIZE - 1))  # twice the distance from the middle
    return 2 * y + dx // 4 if y < SIZE // 2 else 2 * y - dx // 2


def level(keys, count):
    """The level that covers about `count` pixels."""
    covered = 0
    for key in sorted(set(keys), reverse=True):
        covered += keys.count(key)
        if covered > count:
            return key + 1
    return 0


icon = svg("0 0 128 128", f'<rect width="128" height="128" rx="28" fill="{BACKGROUND}"/>', STILL)
write("art/icon.svg", icon.encode())
write("art/icon.png", render(icon, 512))
write("art/icon-48.png", render(icon, 48))

glass = svg("7 7 114 114", f'<rect width="128" height="128" fill="{BACKGROUND}"/>', "")
rgb = Image.open(io.BytesIO(render(glass, SIZE))).convert("RGB").tobytes()
levels = [(v + 42) // 85 for v in rgb]
pixels = bytes(0xC0 | levels[i] << 4 | levels[i + 1] << 2 | levels[i + 2] for i in range(0, len(levels), 3))
inside = 0xC6  # INSIDE
upper = [sand_key(i % SIZE, i // SIZE) for i, p in enumerate(pixels) if p == inside and i // SIZE < SIZE // 2]
lower = [sand_key(i % SIZE, i // SIZE) for i, p in enumerate(pixels) if p == inside and i // SIZE >= SIZE // 2]
total = len(upper) * FULL
frames = bytearray()
for f in range(FRAMES):
    done = f / (FRAMES - 1)
    frames += bytes([level(upper, total * (1 - done)), level(lower, total * done)])
write("firmware/assets/splash.bin", pixels + frames)
print(f"{len(pixels)} + {len(frames)} bytes")
