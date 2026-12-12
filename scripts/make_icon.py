#!/usr/bin/env python3
"""Draws the 1024px app icon without third-party packages: the app's mark, ten rounded rays, on the clay accent."""
import math
import struct
import sys
import zlib

SIZE = 1024
# The clay accent, a little lighter towards the top.
CLAY_TOP = (226, 132, 100)
CLAY_BOTTOM = (196, 94, 60)
# The mark, in the paper colour.
MARK_TOP = (253, 251, 246)
MARK_BOTTOM = (244, 238, 226)

CENTER = SIZE / 2
RADIUS = 318.0
HALF_WIDTH = RADIUS * 0.1


def rays():
    """The centre line of every ray, as in Spark.swift: ten rays, every other one shorter."""
    lines = []
    for index in range(10):
        length = RADIUS * (1.0 if index % 2 == 0 else 0.76)
        angle = index / 10 * 2 * math.pi
        dx, dy = math.sin(angle), -math.cos(angle)
        start, end = length * 0.22 + HALF_WIDTH, length - HALF_WIDTH
        lines.append((CENTER + dx * start, CENTER + dy * start, dx * (end - start), dy * (end - start)))
    return lines


RAYS = rays()


def mix(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def coverage(x, y):
    """How much of the pixel the mark covers, 0 to 1, from the distance to the nearest ray."""
    nearest = 1e9
    for ax, ay, dx, dy in RAYS:
        t = ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy)
        t = 0.0 if t < 0.0 else 1.0 if t > 1.0 else t
        px, py = x - ax - t * dx, y - ay - t * dy
        distance = px * px + py * py
        if distance < nearest:
            nearest = distance
    return max(0.0, min(1.0, HALF_WIDTH + 0.5 - math.sqrt(nearest)))


def main(path):
    reach = (RADIUS + 2) ** 2
    rows = bytearray()
    for y in range(SIZE):
        rows.append(0)
        clay = mix(CLAY_TOP, CLAY_BOTTOM, y / (SIZE - 1))
        mark = mix(MARK_TOP, MARK_BOTTOM, min(1.0, max(0.0, (y - (CENTER - RADIUS)) / (2 * RADIUS))))
        cy = y + 0.5 - CENTER
        for x in range(SIZE):
            cx = x + 0.5 - CENTER
            if cx * cx + cy * cy > reach:
                rows.extend(clay)
                continue
            cover = coverage(x + 0.5, y + 0.5)
            rows.extend(clay if cover <= 0.0 else mark if cover >= 1.0 else mix(clay, mark, cover))

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(rows), 9))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as handle:
        handle.write(png)


if __name__ == "__main__":
    main(sys.argv[1])
