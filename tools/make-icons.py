#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Make the icons the watch draws from the drawings in art/icons.

    tools/make-icons.py [SHEET.png]     # needs rsvg-convert (librsvg) and Pillow

Each art/icons/NAME.svg, black on nothing in a 24 x 24 box, becomes
elixir/sand_os/icons/NAME-SIZE.icon: width, height, then 2 bits a pixel of how
much of it is covered. The colour comes when it is drawn. The results are
committed: building needs neither tool. SHEET.png shows them all, enlarged.
"""
import io
import os
import subprocess
import sys

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, "art", "icons")
OUT = os.path.join(ROOT, "elixir", "sand_os", "icons")
MODULE = os.path.join(ROOT, "elixir", "sand_os", "lib", "sand_os", "ui", "icon.ex")

# For the status bar, and the weather. All others are for lists.
SMALL, LIST, LARGE = 16, 24, 48
SIZES = {
    "moon": [SMALL, LIST],
    "phone_away": [SMALL],
    **{name: [LIST, LARGE] for name in ("sun", "sun_cloud", "cloud", "rain", "snow")},
}


def coverage(path, size):
    png = subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size), path],
                         check=True, capture_output=True).stdout
    alpha = Image.open(io.BytesIO(png)).convert("RGBA").getchannel("A")
    return alpha.point([round(v * 3 / 255) for v in range(256)])


def pack(im):
    out = bytearray([im.width, im.height])
    for y in range(im.height):
        row = [im.getpixel((x, y)) for x in range(im.width)]
        row += [0] * (-len(row) % 4)
        for i in range(0, len(row), 4):
            out.append(row[i] << 6 | row[i + 1] << 4 | row[i + 2] << 2 | row[i + 3])
    return bytes(out)


def main():
    os.makedirs(OUT, exist_ok=True)
    made = {}
    for file in sorted(os.listdir(SOURCE)):
        name = file.removesuffix(".svg")
        for size in SIZES.get(name, [LIST]):
            made[f"{name}-{size}.icon"] = coverage(os.path.join(SOURCE, file), size)
    for old in set(os.listdir(OUT)) - set(made):
        os.remove(os.path.join(OUT, old))
    for name, im in made.items():
        with open(os.path.join(OUT, name), "wb") as f:
            f.write(pack(im))
    # Mix does not notice a new file by itself.
    if os.path.exists(MODULE):
        os.utime(MODULE)
    if len(sys.argv) > 1:
        cell, columns = 200, 8
        sheet = Image.new("L", (cell * columns, cell * -(-len(made) // columns)), 255)
        for i, im in enumerate(made.values()):
            big = im.point([255 - v * 85 for v in range(4)] + [0] * 252)
            big = big.resize((im.width * 192 // max(48, im.width) if im.width == 48 else im.width * 7,) * 2, Image.NEAREST)
            sheet.paste(big, (i % columns * cell + 4, i // columns * cell + 4))
        sheet.save(sys.argv[1])
    print(f"make-icons: {len(made)} icons, {sum(len(pack(im)) for im in made.values())} bytes")


if __name__ == "__main__":
    main()
