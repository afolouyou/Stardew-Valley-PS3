## Static tables for the Volcano Dungeon and the Caldera.
##
## Reference decompilation (read-only):
##   StardewValley.Locations/VolcanoDungeon.cs
##   StardewValley.Locations/Caldera.cs
##   StardewValley.Locations/DwarfGate.cs
##
## This module only holds data: no file IO and no imports beyond the stdlib,
## so both the host and the sim can read it. Procedural rules live in
## sim/volcano.nim.

type
  VolcanoPoint* = tuple[x, y: int]

  VolcanoShopEntry* = object
    ## One row of Data/Shops "VolcanoShop". The shop itself is resolved by
    ## the existing sim/shop machinery from the staged shops.json; this table
    ## exists so a host without content data can still show the counter and
    ## so tests can assert the stock order.
    itemId*: string
    price*: int
    stock*: int          ## -1 = unlimited
    tradeItemId*: string ## empty when the row is priced in gold
    tradeAmount*: int

const
  ## --- dungeon identity -------------------------------------------------
  VolcanoLevelCount* = 10          ## VolcanoDungeon levels 0..9
  VolcanoMaxRoomLayouts* = 30      ## GetMaxRoomLayouts (:2704-2707)
  VolcanoLayoutCount* = 58         ## 0..57: 0..29 rooms, 30 boss, 31 well,
                                   ## 32..37 mushroom/monster, 38..57 shortcut
  VolcanoWellLevel* = 5            ## well + dwarf shop + parrot perch
  VolcanoCalderaLevel* = 9         ## last floor, exit to Caldera
  VolcanoMushroomLayoutFirst* = 32
  VolcanoMushroomLayoutLast* = 34
  VolcanoMonsterLayoutFirst* = 35
  VolcanoMonsterLayoutLast* = 37
  VolcanoShortcutLayoutFirst* = 38
  VolcanoShortcutLayoutLast* = 57
  VolcanoLevelPrefix* = "VolcanoDungeon"
  VolcanoShortcutPosition*: VolcanoPoint = (x: 29, y: 34)

  ## --- fixed warps ------------------------------------------------------
  ## GenerateLevel/CreateExit/CreateEntrance (:700-840) and UseVolcanoShortcut
  ## (:282-289). Coordinates are map tiles.
  VolcanoEntryFromIsland*: VolcanoPoint = (x: 6, y: 50)
  IslandNorthVolcanoDoor*: VolcanoPoint = (x: 12, y: 31)
  ## Island_N.json warps to "VolcanoEntrance"; GameLocation.cs:2152-2155
  ## rewrites that target to VolcanoDungeon0 at the warp's own target tile.
  IslandNorthVolcanoWarpTile*: VolcanoPoint = (x: 40, y: 20)
  VolcanoLevel0CalderaWarp*: VolcanoPoint = (x: 44, y: 48)
  CalderaFromVolcano*: VolcanoPoint = (x: 11, y: 36)
  VolcanoLevel9Exit*: VolcanoPoint = (x: 21, y: 39)
  CalderaToVolcano9*: VolcanoPoint = (x: 21, y: 40)
  CalderaToVolcano0*: VolcanoPoint = (x: 11, y: 37)
  Volcano0FromCaldera*: VolcanoPoint = (x: 20, y: 30)
  VolcanoShortcutOut*: VolcanoPoint = (x: 56, y: 17) ## IslandNorth, :287

  ## --- lava ------------------------------------------------------------
  ## CanRefillWateringCanOnTile (:624-635).
  WellRefillX* = 27
  WellRefillY* = 29
  WellRefillW* = 4
  WellRefillH* = 4
  EntranceRefillMinX* = 23 ## exclusive: x > 23
  EntranceRefillMaxX* = 28 ## exclusive: x < 28
  EntranceRefillMinY* = 42 ## exclusive: y > 42
  EntranceRefillMaxY* = 47 ## exclusive: y < 47

  ## --- set pieces -------------------------------------------------------
  ## Maps/Mines/Volcano_SetPieces_<n>.json, stamped by the yellow pixels.
  VolcanoSetPieceSizes* = [3, 4, 8, 16, 32]

  ## --- Caldera ---------------------------------------------------------
  CalderaForgeTiles* = [123, 124, 133, 134, 156, 157] ## Caldera.cs:160-164
  CalderaChestTile*: VolcanoPoint = (x: 25, y: 28)
  CalderaChestItemId* = "(O)74"
  CalderaMaskTile*: VolcanoPoint = (x: 14, y: 28)
  CalderaMaskItemId* = "(H)92"
  CalderaMonkeyTiles* = [(x: 12, y: 21), (x: 33, y: 21), (x: 18, y: 17)]
  CalderaMonkeyChance* = 0.17

  ## --- mail / flags -----------------------------------------------------
  MailReachedCaldera* = "reachedCaldera"
  MailCalderaTreasure* = "CalderaTreasure"
  MailGotCAMask* = "gotCAMask"
  MailFarmEternal* = "Farm_Eternal"
  MailVolcanoShortcutUnlocked* = "volcanoShortcutUnlocked"
  MailIslandVolcanoBridge* = "Island_VolcanoBridge"
  MailIslandVolcanoShortcutOut* = "Island_VolcanoShortcutOut"
  MailSawFlameSprite* = "Saw_Flame_Sprite_Volcano"

  ## --- VolcanoShop (Data/Shops) ----------------------------------------
  ## Staged shops.json order, condensed to the rows a port cares about.
  VolcanoShopStock* = [
    VolcanoShopEntry(itemId: "(B)853", price: -1, stock: -1,
                     tradeItemId: "(O)848", tradeAmount: 100),
    VolcanoShopEntry(itemId: "(O)Book_Diamonds", price: -1, stock: 1,
                     tradeItemId: "(O)72", tradeAmount: 10),
    VolcanoShopEntry(itemId: "(O)286", price: 450, stock: -1),
    VolcanoShopEntry(itemId: "(O)287", price: 1000, stock: -1),
    VolcanoShopEntry(itemId: "(O)288", price: 1600, stock: -1),
    VolcanoShopEntry(itemId: "(H)77", price: 10000, stock: -1),
    VolcanoShopEntry(itemId: "(O)886", price: 10000, stock: -1),
    VolcanoShopEntry(itemId: "(O)903", price: 1000, stock: -1)
  ]

  ## --- dungeon tilesheet ----------------------------------------------
  ## "dungeon" is Maps/Mines/volcano_dungeon (16 columns).
  VolcanoDungeonSheetColumns* = 16

proc volcanoTileIndex*(x, y: int): int =
  ## VolcanoDungeon.GetTileIndex (:2689-2692).
  x + y * VolcanoDungeonSheetColumns

proc volcanoLevelName*(level: int): string =
  ## VolcanoDungeon.GetLevelName (:2738-2741).
  VolcanoLevelPrefix & $level

proc isMushroomLayout*(layout: int): bool =
  ## VolcanoDungeon.isMushroomLevel (:398-405).
  layout >= VolcanoMushroomLayoutFirst and layout <= VolcanoMushroomLayoutLast

proc isMonsterLayout*(layout: int): bool =
  ## VolcanoDungeon.isMonsterLevel (:407-415).
  layout >= VolcanoMonsterLayoutFirst and layout <= VolcanoMonsterLayoutLast

# The blob lookup is VolcanoDungeon.GetBlobLookup (:2040-2063). Index is the
# 4-neighbour bitmask N=1, S=2, E=4, W=8 (plus NW=16/NE=32 for full lava
# pools). (x, y) is the tile inside the 4x4 blob sheet.
const BlobLookup*: array[64, VolcanoPoint] = block:
  var table: array[64, VolcanoPoint]
  for i in 0 ..< table.len:
    table[i] = (x: -1, y: -1)
  template put(mask, tx, ty: int) =
    table[mask] = (x: tx, y: ty)
  put(0, 0, 0)
  put(6, 1, 0)
  put(14, 2, 0)
  put(10, 3, 0)
  put(7, 1, 1)
  put(11, 3, 1)
  put(5, 1, 2)
  put(13, 2, 2)
  put(9, 3, 2)
  put(2, 0, 1)
  put(3, 0, 2)
  put(1, 0, 3)
  put(4, 1, 3)
  put(12, 2, 3)
  put(8, 3, 3)
  put(15, 2, 1)
  table

## GetLavaBlobLookup (:2074-2085): the base table with four full-mask corners.
const LavaBlobLookup*: array[64, VolcanoPoint] = block:
  var table = BlobLookup
  table[63] = (x: 2, y: 1)
  table[47] = (x: 4, y: 3)
  table[31] = (x: 4, y: 2)
  table[15] = (x: 4, y: 1)
  table
