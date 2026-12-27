#!/usr/bin/env python3
"""Draws the icon of the phone and watch apps, a wheel with a barbell through it, without any library: python3 phone-app/tools/make_icon.py"""

import math
import struct
import zlib
from pathlib import Path

BOX, MIDDLE = 1024, 512
DARK, BLUE, DIM, AMBER, WHITE = (0x0E, 0x10, 0x14), (0x50, 0xA5, 0xFF), (0x36, 0x6A, 0xA4), (0xFF, 0xC8, 0x3D), (0xFF, 0xFF, 0xFF)
RIM, OPEN = 296, 36     # the wheel's radius, and how many degrees above and below the bar it is open


def spoke(degrees, side):
    a = math.radians(degrees)
    return (MIDDLE + 84 * math.cos(a), MIDDLE + side * 84 * math.sin(a)), (MIDDLE + 236 * math.cos(a), MIDDLE + side * 236 * math.sin(a)), 12, DIM


# Strokes with round ends: from, to, half their width, color.
STROKES = [spoke(d, side) for d in (50, 90, 130) for side in (-1, 1)] + [
    ((212, 512), (812, 512), 23, WHITE),
    ((206, 410), (206, 614), 35, AMBER),
    ((818, 410), (818, 614), 35, AMBER),
    ((118, 458), (118, 566), 26, AMBER),
    ((906, 458), (906, 566), 26, AMBER),
]


def line(x, y, stroke):
    (ax, ay), (bx, by), half, _ = stroke
    dx, dy = bx - ax, by - ay
    along = min(max(((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy), 0), 1)
    return half - math.hypot(x - ax - along * dx, y - ay - along * dy)


def rim(x, y, half=29):
    dx, dy = abs(x - MIDDLE), abs(y - MIDDLE)
    if math.degrees(math.atan2(dy, dx)) >= OPEN:
        return half - abs(math.hypot(dx, dy) - RIM)
    a = math.radians(OPEN)
    return half - math.hypot(dx - RIM * math.cos(a), dy - RIM * math.sin(a))


def pixel(x, y, scale):
    color = DARK
    for inside, new in [(rim(x, y), BLUE)] + [(line(x, y, s), s[3]) for s in STROKES]:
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
    for app in ("phone-app", "watch-app"):
        path = Path(__file__).resolve().parents[2] / app / "App/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
        path.write_bytes(picture(BOX))
        print(path)
