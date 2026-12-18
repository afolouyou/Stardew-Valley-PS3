## Wave 4 memory lane: sparse map tables and deferred shop content.
##
## These pin the two behaviours the heap work introduced:
##   * an empty per-tile property Table is read-safe without being allocated
##     for every tile index (the old initTable loop was the biggest single
##     map allocation);
##   * Data/Shops can be deferred at boot and filled on the first shop open.

import std/[json, os, tables, unittest]

import stardew_ps3/content/[data, map]

suite "wave4 memory: map tables":
  test "unallocated tile-property entries stay readable":
    let root = parseJson("""{
      "format": "sdv-map-1",
      "width": 2, "height": 1, "tileWidth": 64, "tileHeight": 64,
      "tileSheets": [
        {"id": "sheet", "tileCount": 4,
         "tileProperties": {"1": {"Passable": "T"}}}
      ],
      "layers": [
        {"id": "Back", "width": 2, "height": 1, "tiles": [2, 0],
         "tileProperties": {"0": {"Action": "Door"}}}
      ]
    }""")
    let m = parseMap(root)
    check m.layerIndex.hasKey("Back")
    check m.tileSheets[0].tileProperties.len == 4
    # Every tile index exists in the sequence, but only index 1 carries data.
    check m.tileSheets[0].tileProperties[0].len == 0
    check m.tileSheets[0].tileProperties[1]["Passable"] == "T"
    check m.tileProperty("Back", 0, 0, "Passable") == "T"
    check m.tileProperty("Back", 1, 0, "Passable") == ""
    # Per-layer overrides still resolve through the default Table.
    check m.hasLayerTileProperty("Back", 0, 0, "Action")
    check m.layerTileProperty("Back", 0, 0, "Action") == "Door"
    check m.effectiveTileProperty("Back", 0, 0, "Passable") == "T"
    check not m.hasLayerTileProperty("Back", 1, 0, "Action")

suite "wave4 memory: deferred shops":
  test "ensureShops fills Data/Shops once and then is a no-op":
    let dir = getTempDir() / "sdv-wave4-shops"
    createDir(dir)
    writeFile(dir / "shops.json", """{
      "TestShop": {"Currency": 0,
                   "Items": [{"ItemId": "(O)472", "Price": 100}]}
    }""")
    var content = ContentData()
    check not content.shopsLoaded
    check content.shops.len == 0
    ensureShops(content, dir)
    check content.shopsLoaded
    check content.shops.hasKey("TestShop")
    check content.shops["TestShop"].items.len == 1
    # A second call must not reparse (or clear) the table, even with a bogus
    # directory: the flag is the guard.
    ensureShops(content, dir / "does-not-exist")
    check content.shops.hasKey("TestShop")
    removeFile(dir / "shops.json")
    removeDir(dir)
