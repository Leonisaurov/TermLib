#!/usr/bin/env python3
"""Minimal PNG decoder for CI evidence checks (no third-party modules).

usage: png_stats.py <png> [<png> ...]
Prints: <path>: WxH colors=N bytes=...
Exits non-zero if the PNG cannot be decoded or has <= 3 unique colors.
"""
import struct
import sys
import zlib


def decode_png(path):
    with open(path, "rb") as handle:
        data = handle.read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG")
    pos = 8
    width = height = bit_depth = color_type = None
    idat = bytearray()
    while pos + 8 <= len(data):
        length, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        pos += 12 + length
        if kind == b"IHDR":
            width, height, bit_depth, color_type, comp, filt, interlace = struct.unpack(">IIBBBBB", body)
            if bit_depth != 8 or interlace != 0 or comp != 0 or filt != 0:
                raise ValueError("unsupported PNG format")
        elif kind == b"IDAT":
            idat += body
        elif kind == b"IEND":
            break
    if color_type == 6:
        bpp = 4
    elif color_type == 2:
        bpp = 3
    elif color_type == 0:
        bpp = 1
    elif color_type == 4:
        bpp = 2
    else:
        raise ValueError("unsupported color type %r" % (color_type,))
    raw = zlib.decompress(bytes(idat))
    stride = width * bpp
    out = bytearray(height * stride)
    prev = bytearray(stride)
    src = 0
    for y in range(height):
        ftype = raw[src]
        src += 1
        row = bytearray(raw[src:src + stride])
        src += stride
        if ftype == 1:
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 0xFF
        elif ftype == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xFF
        elif ftype == 3:
            for i in range(stride):
                left = row[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif ftype == 4:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pred = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                row[i] = (row[i] + pred) & 0xFF
        elif ftype != 0:
            raise ValueError("bad filter %d" % ftype)
        out[y * stride:(y + 1) * stride] = row
        prev = row
    # Sample a grid (bounded work) for unique colors.
    colors = set()
    step_y = max(1, height // 120)
    step_x = max(1, width // 160)
    for y in range(0, height, step_y):
        base = y * stride
        for x in range(0, width, step_x):
            off = base + x * bpp
            if bpp == 4:
                px = (out[off], out[off + 1], out[off + 2], out[off + 3])
            elif bpp == 3:
                px = (out[off], out[off + 1], out[off + 2], 255)
            elif bpp == 2:
                px = (out[off], out[off], out[off], out[off + 1])
            else:
                px = (out[off], out[off], out[off], 255)
            colors.add(px)
            if len(colors) > 4096:
                break
    return width, height, len(colors), len(data)


def main(argv):
    if len(argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    failed = 0
    for path in argv[1:]:
        try:
            w, h, colors, size = decode_png(path)
            print("%s: %dx%d colors=%d bytes=%d" % (path, w, h, colors, size))
            if colors <= 3:
                print("png_stats: %s looks blank (%d colors)" % (path, colors), file=sys.stderr)
                failed = 1
        except Exception as exc:  # noqa: BLE001
            print("png_stats: %s: %s" % (path, exc), file=sys.stderr)
            failed = 1
    return failed


if __name__ == "__main__":
    sys.exit(main(sys.argv))
