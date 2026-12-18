## Map-backed mine floor construction.
##
## sim/mines owns the rules and stays free of content/ imports; this module is
## the content-side adapter that turns a GameMap into the clear-tile mask the
## generator needs and preserves a ladder the layout map already carries.
##
## The UndergroundMine<level> layouts are not dumped yet, so the host uses the
## staged Mine lobby map as stand-in geometry. The same proc works unchanged
## once content/map can load Maps/Mines/<n>.

import std/[options]
import ./map
import ../sim/mines

proc isMineFloorTile*(map: GameMap, x, y: int): bool =
  ## Port stand-in for isTileClearForMineObjects (MineShaft.cs:2675-2678):
  ## a tile with a Back-layer entry and no Buildings-layer sprite. The real
  ## predicate also consults object/terrain state; until the UndergroundMine
  ## layouts are dumped this is the map-only part, documented rather than
  ## hidden.
  map.tileAt("Back", x, y).present and not map.tileAt("Buildings", x, y).present

proc createMineFloorForMap*(level: int, map: GameMap, daysPlayed: uint32,
                            uniqueIdForThisGame: uint64, luckLevel = 0,
                            dailyLuck = 0.0, spawnMonsters = false): MineFloor =
  ## Builds one floor over `map`, then falls back to the map's own ladder tile
  ## (Buildings 173) when the random pass did not create one, so a floor is
  ## never stranded. `spawnMonsters` is off by default to keep the legacy RNG
  ## stream; the mine session turns it on.
  doAssert map.width > 0 and map.height > 0
  var clear = newSeq[bool](map.width * map.height)
  var diggable = newSeq[bool](map.width * map.height)
  var startX, startY = 0
  for y in 0 ..< map.height:
    for x in 0 ..< map.width:
      let index = y * map.width + x
      clear[index] = map.isMineFloorTile(x, y)
      diggable[index] = map.hasTileProperty("Back", x, y, "Diggable")
      let tile = map.tileAt("Buildings", x, y)
      if tile.present and tile.index == 173:
        startX = x
        startY = y
  result = createMineFloor(level, map.width, map.height, clear,
                           daysPlayed, uniqueIdForThisGame, luckLevel, dailyLuck,
                           spawnMonsters = spawnMonsters,
                           diggable = diggable, startX = startX, startY = startY)
  if result.ladder.isNone:
    for y in 0 ..< map.height:
      for x in 0 ..< map.width:
        let tile = map.tileAt("Buildings", x, y)
        if tile.present and tile.index == 173:
          result.ladder = some((x: x, y: y))
          result.ladderKind = lkLadder
          return
