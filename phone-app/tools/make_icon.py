#!/usr/bin/env python3
"""Draws the app's icon, a dumbbell under a roof, without any library: python3 phone-app/tools/make_icon.py"""

import math
import struct
import zlib
from pathlib import Path

SIZE = 1024
DARK, AMBER, WHITE = (0x12, 0x14, 0x18), (0xFF, 0xC8, 0x3D), (0xFF, 0xFF, 0xFF)
# Strokes with round ends: from, to, half their width, color. Later ones lie on top. The middle is 512.
STROKES = [
    ((232, 514), (512, 278), 34, AMBER),
    ((512, 278), (792, 514), 34, AMBER),
    ((372, 682), (652, 682), 24, WHITE),
    ((340, 616), (340, 748), 30, AMBER),
    ((684, 616), (684, 748), 30, AMBER),
    ((270, 650), (270, 714), 22, AMBER),
    ((754, 650), (754, 714), 22, AMBER),
]


def cover(x, y, stroke):
    """How much of the pixel the stroke covers, 0 to 1."""
    (ax, ay), (bx, by), half, _ = stroke
    dx, dy = bx - ax, by - ay
    along = min(max(((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy), 0), 1)
    return min(max(half + .5 - math.hypot(x - ax - along * dx, y - ay - along * dy), 0), 1)


def pixel(x, y):
    color = DARK
    for stroke in STROKES:
        much = cover(x + .5, y + .5, stroke)
        if much:
            color = tuple(old + (new - old) * much for old, new in zip(color, stroke[3]))
    return bytes(round(part) for part in color)


def chunk(name, data):
    return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))


def main():
    rows = b"".join(b"\0" + b"".join(pixel(x, y) for x in range(SIZE)) for y in range(SIZE))
    picture = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0)) \
        + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b"")
    path = Path(__file__).resolve().parents[1] / "App/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
    path.write_bytes(picture)
    print(path, len(picture), "bytes")


if __name__ == "__main__":
    main()
