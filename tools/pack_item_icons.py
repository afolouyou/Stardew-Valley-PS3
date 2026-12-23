#!/usr/bin/env python3
"""Pack the item icon sheets into one SDVTEX1 atlas.

Vanilla draws item icons from several sheets (Maps/springobjects for objects,
TileSheets/tools for tools, TileSheets/weapons for weapons). The PS3 port has a
fixed 15-slot texture bank and no slot is free in every world/menu state, so
the sheets are stacked vertically into one texture that binds on the existing
ObjectsSlot:

    y =   0 .. 624   Maps/springobjects  (384x624, unchanged coordinates)
    y = 624 .. 1008  TileSheets/tools    (336x384, padded to 384)
    y =1008 .. 1152  TileSheets/weapons  (128x144, padded to 384)

The top region is byte-identical to the vanilla sheet, so every existing
object/parentSheetIndex UV keeps working. render/scene.itemIconSourceRect owns
the matching region constants (ItemAtlasToolsY / ItemAtlasWeaponsY); keep the
two files in sync.

Usage:
  tools/pack_item_icons.py --textures DIR --out DIR

Reads Maps_springobjects.rgba, TileSheets_tools.rgba and TileSheets_weapons.rgba
from --textures, writes Maps_itemIcons.rgba (+ .png for eyeballing) to --out.
All inputs are SDVTEX1 files (7-byte magic, little-endian width/height, RGBA8).
"""

import argparse
import os
import struct
import zlib

MAGIC = b"SDVTEX1"
WIDTH = 384
OBJECTS_H = 624
TOOLS_H = 384
WEAPONS_H = 144
HEIGHT = OBJECTS_H + TOOLS_H + WEAPONS_H


def read_sdvtex(path):
    with open(path, "rb") as handle:
        data = handle.read()
    if not data.startswith(MAGIC) or len(data) < 15:
        raise SystemExit(f"{path}: not an SDVTEX1 texture")
    width, height = struct.unpack("<II", data[7:15])
    pixels = data[15:]
    if len(pixels) != width * height * 4:
        raise SystemExit(
            f"{path}: {width}x{height} needs {width * height * 4} bytes, "
            f"got {len(pixels)}"
        )
    return width, height, pixels


def write_sdvtex(path, width, height, pixels):
    with open(path, "wb") as handle:
        handle.write(MAGIC)
        handle.write(struct.pack("<II", width, height))
        handle.write(pixels)


def write_png(path, width, height, pixels):
    """Minimal RGBA8 PNG writer (no third-party imaging dependency)."""
    raw = bytearray()
    stride = width * 4
    for y in range(height):
        raw.append(0)  # filter: none
        raw.extend(pixels[y * stride : (y + 1) * stride])

    def chunk(tag, payload):
        body = tag + payload
        return (
            struct.pack(">I", len(payload))
            + body
            + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)
        )

    header = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    with open(path, "wb") as handle:
        handle.write(b"\x89PNG\r\n\x1a\n")
        handle.write(chunk(b"IHDR", header))
        handle.write(chunk(b"IDAT", zlib.compress(bytes(raw), 9)))
        handle.write(chunk(b"IEND", b""))


def blit(dst, dst_width, src_w, src_h, src, base_y):
    """Copy a source sheet into dst at x=0, y=base_y, padding the rest."""
    for y in range(src_h):
        src_off = y * src_w * 4
        dst_off = ((base_y + y) * dst_width) * 4
        dst[dst_off : dst_off + src_w * 4] = src[src_off : src_off + src_w * 4]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--textures", default="build/ps3/run/assets/textures")
    parser.add_argument("--out", default=".")
    args = parser.parse_args()

    sources = [
        ("Maps_springobjects.rgba", 0),
        ("TileSheets_tools.rgba", OBJECTS_H),
        ("TileSheets_weapons.rgba", OBJECTS_H + TOOLS_H),
    ]
    packed = bytearray(WIDTH * HEIGHT * 4)
    for name, base_y in sources:
        path = os.path.join(args.textures, name)
        width, height, pixels = read_sdvtex(path)
        if width > WIDTH or base_y + height > HEIGHT:
            raise SystemExit(f"{name}: {width}x{height} does not fit the atlas")
        blit(packed, WIDTH, width, height, pixels, base_y)
        print(f"{name}: {width}x{height} at y={base_y}")

    os.makedirs(args.out, exist_ok=True)
    rgba_path = os.path.join(args.out, "Maps_itemIcons.rgba")
    png_path = os.path.join(args.out, "Maps_itemIcons.png")
    write_sdvtex(rgba_path, WIDTH, HEIGHT, bytes(packed))
    write_png(png_path, WIDTH, HEIGHT, bytes(packed))
    print(f"wrote {rgba_path} and {png_path} ({WIDTH}x{HEIGHT})")


if __name__ == "__main__":
    main()
