#!/usr/bin/env python3
"""Pack the item icon and terrain-feature sheets into one SDVTEX1 atlas.

Vanilla draws item icons from several sheets (Maps/springobjects for objects,
TileSheets/tools for tools, TileSheets/weapons for weapons). The PS3 port has a
fixed 15-slot texture bank and no slot is free in every world/menu state, so
the sheets are stacked vertically into one texture that binds on the existing
ObjectsSlot:

    y =   0 .. 624   Maps/springobjects  (384x624, unchanged coordinates)
    y = 624 .. 1008  TileSheets/tools    (336x384, padded to 384)
    y =1008 .. 1152  TileSheets/weapons  (128x144, padded to 384)

With --terrain the Farm's terrain-feature sheets are appended below them:

    y =1152 .. 2112  TerrainFeatures/tree{1,2,3}_{spring,summer,fall,winter}
                     (12 sheets, 160 px tall, two per row in that order;
                     winter sheets are 48 px wide)
    y =2112 .. 2352  TerrainFeatures/grass   (66x240)
    y =2352 .. 2704  TileSheets/bushes       (128x352)

When TileSheets_fruitTrees.rgba is present (432x720) it is appended after the
bushes at y=2704. The atlas then grows to 432 px wide because the fruit-tree
trunk column starts at x=384; the item/terrain rows are still written at their
old x/y coordinates, only the row stride changes. Without that sheet the atlas
keeps its 384x3664 shape and the fruit-tree sources clamp to nothing.

No world slot is free on the Farm: render/scene binds slots 0..11 (four map
sheets at 2..5, hoeDirt at 6), and slots 12..14 are the overlay pool that
menus, rain and buff icons rebind (RHI_CONTRACT §8.3 R2). Sharing the already
resident ObjectsSlot atlas is therefore the only slot-safe home for tree,
grass and bush art. render/terrain_art.nim owns the matching region constants;
keep the two files in sync.

The top region is byte-identical to the vanilla sheet, so every existing
object/parentSheetIndex UV keeps working. render/scene.itemIconSourceRect owns
the matching item constants (ItemAtlasToolsY / ItemAtlasWeaponsY).

Usage:
  tools/pack_item_icons.py --textures DIR --out DIR [--terrain]

Reads the SDVTEX1 files from --textures and writes Maps_itemIcons.rgba
(+ .png for eyeballing) to --out. A missing tree3_summer sheet falls back to
tree3_spring (vanilla ships no tree3_summer.xnb).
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
ITEMS_H = OBJECTS_H + TOOLS_H + WEAPONS_H

# Terrain block (see render/terrain_art.nim for the matching constants).
TREE_SHEET_H = 160
TREE_SHEETS_PER_ROW = 2
TREE_ROWS = 6
TREE_BLOCK_H = TREE_ROWS * TREE_SHEET_H
GRASS_H = 240
BUSH_H = 352
TERRAIN_H = TREE_BLOCK_H + GRASS_H + BUSH_H
FRUIT_TREE_H = 720
FRUIT_TREE_W = 432
HEIGHT = ITEMS_H + TERRAIN_H

SEASONS = ["spring", "summer", "fall", "winter"]
TREE_SHEETS = [f"TerrainFeatures_tree{t}_{s}.rgba" for t in (1, 2, 3) for s in SEASONS]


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


def blit(dst, dst_width, src_w, src_h, src, base_y, base_x=0):
    """Copy a source sheet into dst at (base_x, base_y), padding the rest."""
    for y in range(src_h):
        src_off = y * src_w * 4
        dst_off = ((base_y + y) * dst_width + base_x) * 4
        dst[dst_off : dst_off + src_w * 4] = src[src_off : src_off + src_w * 4]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--textures", default="build/ps3/run/assets/textures")
    parser.add_argument("--out", default=".")
    parser.add_argument(
        "--terrain",
        action="store_true",
        help="append tree/grass/bush sheets (Farm terrain art)",
    )
    args = parser.parse_args()

    sources = [
        ("Maps_springobjects.rgba", 0),
        ("TileSheets_tools.rgba", OBJECTS_H),
        ("TileSheets_weapons.rgba", OBJECTS_H + TOOLS_H),
    ]
    if args.terrain:
        # Two tree sheets per row: 12 sheets in 6 rows keeps the whole atlas
        # under the 4096 per-axis limit (RHI_CONTRACT §8 R3).
        for i, name in enumerate(TREE_SHEETS):
            sources.append((name,
                            ITEMS_H + (i // TREE_SHEETS_PER_ROW) * TREE_SHEET_H,
                            (i % TREE_SHEETS_PER_ROW) * 144))
        sources.append(("TerrainFeatures_grass.rgba", ITEMS_H + TREE_BLOCK_H))
        sources.append(("TileSheets_bushes.rgba", ITEMS_H + TREE_BLOCK_H + GRASS_H))
        fruit_path = os.path.join(args.textures, "TileSheets_fruitTrees.rgba")
        if os.path.exists(fruit_path):
            sources.append(("TileSheets_fruitTrees.rgba", ITEMS_H + TERRAIN_H))
    height = HEIGHT if args.terrain else ITEMS_H
    width = WIDTH
    if args.terrain and os.path.exists(
        os.path.join(args.textures, "TileSheets_fruitTrees.rgba")
    ):
        height += FRUIT_TREE_H
        width = max(WIDTH, FRUIT_TREE_W)
    packed = bytearray(width * height * 4)
    for entry in sources:
        name, base_y = entry[0], entry[1]
        base_x = entry[2] if len(entry) > 2 else 0
        path = os.path.join(args.textures, name)
        if not os.path.exists(path) and name == "TerrainFeatures_tree3_summer.rgba":
            # Vanilla ships no tree3_summer.xnb; Tree falls back to its first
            # matching texture, which is the spring sheet for this type.
            fallback = "TerrainFeatures_tree3_spring.rgba"
            print(f"{name}: missing, using {fallback}")
            path = os.path.join(args.textures, fallback)
        src_width, src_height, pixels = read_sdvtex(path)
        if src_width > width or base_y + src_height > height:
            raise SystemExit(f"{name}: {src_width}x{src_height} does not fit the atlas")
        blit(packed, width, src_width, src_height, pixels, base_y, base_x)
        print(f"{name}: {src_width}x{src_height} at ({base_x},{base_y})")

    os.makedirs(args.out, exist_ok=True)
    rgba_path = os.path.join(args.out, "Maps_itemIcons.rgba")
    png_path = os.path.join(args.out, "Maps_itemIcons.png")
    write_sdvtex(rgba_path, width, height, bytes(packed))
    write_png(png_path, width, height, bytes(packed))
    print(f"wrote {rgba_path} and {png_path} ({width}x{height})")


if __name__ == "__main__":
    main()
