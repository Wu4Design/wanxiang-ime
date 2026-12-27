#!/usr/bin/env python3
"""Generate a clean geometric Wanxiang app icon PNG (pure stdlib, deterministic).

macOS build scripts downsize this master with `sips` and convert with `iconutil`
to `.icns`, or place sizes into Assets.xcassets for iOS.
"""
import argparse
from pathlib import Path
import struct
import zlib

SIZE = 1024


def png_chunk(kind, data):
    body = kind + data
    return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)


def write_png(path, size, rows):
    raw = b"".join(b"\x00" + bytes(row) for row in rows)
    ihdr = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    data = (b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", ihdr)
            + png_chunk(b"IDAT", zlib.compress(raw, 9)) + png_chunk(b"IEND", b""))
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    Path(path).write_bytes(data)


def build_rows(size=SIZE):
    # Brand deep ink-blue rounded square with stylized '万' strokes.
    corner = size * 0.22
    bg_top = (24, 92, 214)
    bg_bottom = (14, 54, 150)
    fg = (255, 255, 255)
    accent = (126, 205, 255)
    rows = []

    # Stroke boxes in normalized coordinates (x0, y0, x1, y1, slant_dx_per_y)
    strokes = [
        (0.20, 0.19, 0.80, 0.26, 0.0),        # top horizontal
        (0.25, 0.37, 0.76, 0.44, 0.0),        # second horizontal
        (0.46, 0.19, 0.56, 0.76, -0.10),      # center vertical with left hook drift
        (0.27, 0.42, 0.34, 0.80, -0.05),      # left leg
        (0.63, 0.43, 0.70, 0.78, 0.06),       # right falling stroke
    ]
    accent_stroke = (0.20, 0.84, 0.56, 0.88, 0.0)

    for y in range(size):
        t = y / size
        r = int(bg_top[0] + (bg_bottom[0] - bg_top[0]) * t)
        g = int(bg_top[1] + (bg_bottom[1] - bg_top[1]) * t)
        b = int(bg_top[2] + (bg_bottom[2] - bg_top[2]) * t)
        row = bytearray(bytes((r, g, b)) * size)
        for x in range(size):
            color = None
            for x0, y0, x1, y1, slant in strokes + [accent_stroke]:
                sx0, sx1 = x0 * size + slant * (y - y0 * size), x1 * size + slant * (y - y0 * size)
                if y0 * size <= y <= y1 * size and sx0 <= x <= sx1:
                    color = accent if (x0, y0, x1, y1, slant) == accent_stroke else fg
                    break
            if color is not None:
                row[x * 3:x * 3 + 3] = bytes(color)
        rows.append(row)
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    write_png(args.output, SIZE, build_rows(SIZE))
    print(f"Wrote {args.output}")


if __name__ == "__main__":
    main()
