#!/usr/bin/env python3
"""Draws the Pelotonal icon, the "oto" in the name that is also a bike and a barbell, without any library.

python3 make_icon.py OUT.png [SIZE]"""

import math
import struct
import sys
import zlib
from pathlib import Path

BOX = 1024
CREAM, INK, ORANGE = (0xF5, 0xF2, 0xEC), (0x15, 0x17, 0x1B), (0xFF, 0x4B, 0x2B)
LEFT, RIGHT, AXLE, RADIUS, HALF = 268, 756, 584, 132, 36    # the two wheels, and half the width of every line


def wheel(x, y, middle):
    return HALF - abs(math.hypot(x - middle, y - AXLE) - RADIUS)


def bar(x, y):
    return HALF - math.hypot(x - min(max(x, LEFT), RIGHT), y - (AXLE - RADIUS))


def stem(x, y):
    return HALF - math.hypot(x - (LEFT + RIGHT) / 2, y - min(max(y, 300), AXLE + RADIUS))


def pixel(x, y, scale):
    color = CREAM
    for inside, new in ((max(wheel(x, y, LEFT), wheel(x, y, RIGHT), bar(x, y)), INK), (stem(x, y), ORANGE)):
        much = min(max(inside * scale + .5, 0), 1)
        if much:
            color = tuple(old + (n - old) * much for old, n in zip(color, new))
    return bytes(round(part) for part in color)


def chunk(name, data):
    return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))


def picture(size):
    scale = size / BOX
    rows = b"".join(b"\0" + b"".join(pixel((x + .5) / scale, (y + .5) / scale, scale) for x in range(size)) for y in range(size))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)) \
        + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b"")


if __name__ == "__main__":
    out = Path(sys.argv[1])
    out.write_bytes(picture(int(sys.argv[2]) if len(sys.argv) > 2 else BOX))
    print(out)
