#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Makes the fonts for what Gothic lacks: Cyrillic, Greek, more Latin letters,
signs. The build runs it (firmware/cmake/atomvm.cmake); nothing of it is kept.

    make-text-fonts.py PEBBLEOS_BASE OUT_DIR

One for each size and weight of Gothic, from Fira Sans Condensed, and for signs
Noto Sans SC, both under the Open Font License and in PebbleOS's submodules.
Capitals are as high as Gothic's and stand on the same line. The format is
PBF (docs/reference/formats/font.md in PebbleOS).
"""
import os
import struct
import sys

import freetype

FIRA = "third_party/moddable/moddable/contributed/somafm/fonts/FiraSansCondensed-{}.ttf"
NOTO = "third_party/lvgl/lvgl/tests/src/test_files/fonts/noto/NotoSansSC-Regular.ttf"
GOTHIC = "pebble/apps/normal/resources/base/pbf/{}.pbf"
FONTS = ["GOTHIC_14", "GOTHIC_18", "GOTHIC_18_BOLD", "GOTHIC_24", "GOTHIC_24_BOLD", "GOTHIC_28", "GOTHIC_28_BOLD"]
# Gothic's lines are one pixel wide here, Fira's nearly two: thinner by so many
# 64ths of a pixel.
THINNER = {"GOTHIC_18": 32, "GOTHIC_24": 32}
LETTERS = [
    (0x00A0, 0x024F),  # Latin
    (0x02B9, 0x02DD),  # accents on their own
    (0x0370, 0x03FF),  # Greek
    (0x0400, 0x045F), (0x048A, 0x04FF),  # Cyrillic
    (0x1E00, 0x1EFF),  # Vietnamese and more Latin
    (0x2010, 0x205E),  # punctuation
    (0x2070, 0x209C),  # small digits
    (0x20A0, 0x20BF),  # currencies
    (0x2100, 0x215F),  # like No. and (TM), fractions
]
SIGNS = LETTERS[5:] + [
    (0x2190, 0x21FF),  # arrows
    (0x2200, 0x22FF),  # mathematics
    (0x2460, 0x2473),  # numbers in circles
    (0x25A0, 0x25FF),  # shapes
    (0x2605, 0x2606), (0x2713, 0x2717),  # stars, ticks and crosses
]
BUCKETS = 255
WILDCARD = 0x25AF


def pbf_glyphs(path):
    """codepoint -> (width, height, left, top) of a font of PebbleOS's."""
    with open(path, "rb") as f:
        d = f.read()
    buckets, cp_bytes, header, features = d[6:10]
    off_bytes = 2 if features & 1 else 4
    tables = header + 4 * buckets
    glyphs = tables + struct.unpack_from("<H", d, 2)[0] * (cp_bytes + off_bytes)
    found = {}
    for b in range(buckets):
        _, count, offset = struct.unpack_from("<BBH", d, header + 4 * b)
        for i in range(count):
            at = tables + offset + i * (cp_bytes + off_bytes)
            cp = int.from_bytes(d[at:at + cp_bytes], "little")
            off = int.from_bytes(d[at + cp_bytes:at + cp_bytes + off_bytes], "little")
            if off:
                found[cp] = struct.unpack_from("<BBbb", d, glyphs + off)
    return found


def render(face, cp, thinner=0):
    face.load_char(chr(cp), freetype.FT_LOAD_NO_BITMAP | freetype.FT_LOAD_TARGET_MONO)
    g = face.glyph
    if thinner:
        freetype.FT_Outline_Embolden(freetype.byref(g._FT_GlyphSlot.contents.outline), -thinner)
    freetype.FT_Render_Glyph(g._FT_GlyphSlot, freetype.FT_RENDER_MODE_MONO)
    rows = [[g.bitmap.buffer[y * g.bitmap.pitch + (x >> 3)] >> (7 - (x & 7)) & 1 for x in range(g.bitmap.width)]
            for y in range(g.bitmap.rows)]
    return rows, g.bitmap_left, g.bitmap_top, g.advance.x >> 6


def fit(face, cap, thinner):
    """The pixel size at which capitals are `cap` high."""
    for px in range(6, 80):
        face.set_pixel_sizes(0, px)
        if len(render(face, ord("H"), thinner)[0]) >= cap:
            return
    sys.exit("make-text-fonts: no size fits")


def make(base, name, out):
    gothic = pbf_glyphs(os.path.join(base, GOTHIC.format(name)))
    _, cap, _, top = gothic[ord("H")]
    line = top + cap  # what letters stand on, from the top of the line
    weight = "Bold" if name.endswith("BOLD") else "Regular"
    glyphs = {}
    for path, ranges in ((FIRA.format(weight), LETTERS), (NOTO, SIGNS)):
        face = freetype.Face(os.path.join(base, path))
        thinner = THINNER.get(name, 0) if ranges is LETTERS else 0
        fit(face, cap, thinner)
        for first, last in ranges:
            for cp in range(first, last + 1):
                if cp not in gothic and cp not in glyphs and face.get_char_index(cp):
                    glyphs[cp] = render(face, cp, thinner)

    table, seen, offsets = bytearray(4), {}, {}
    for cp, (rows, left, above, advance) in sorted(glyphs.items()):
        bits = sum(p << i for i, p in enumerate(p for row in rows for p in row))
        width, height = len(rows[0]) if rows else 0, len(rows)
        data = struct.pack("<BBbbb", width, height, left, line - above, advance)
        data += bits.to_bytes((width * height + 31) // 32 * 4, "little")
        if data not in seen:
            seen[data] = len(table)
            table += data
        offsets[cp] = seen[data]
    assert len(table) < 0x10000, "the offsets have 16 bits"

    heads, entries = bytearray(), bytearray()
    for b in range(BUCKETS):
        mine = [cp for cp in sorted(glyphs) if cp % BUCKETS == b]
        heads += struct.pack("<BBH", b, len(mine), len(entries))
        for cp in mine:
            entries += struct.pack("<HH", cp, offsets[cp])
    size = int(name.split("_")[1])
    header = struct.pack("<BBHHBBBB", 3, size, len(glyphs), WILDCARD, BUCKETS, 2, 10, 1)
    with open(os.path.join(out, name.replace("GOTHIC", "TEXT") + ".pbf"), "wb") as f:
        f.write(header + heads + entries + table)


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    base, out = sys.argv[1:]
    os.makedirs(out, exist_ok=True)
    for name in FONTS:
        make(base, name, out)


if __name__ == "__main__":
    main()
