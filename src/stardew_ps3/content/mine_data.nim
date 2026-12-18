## Map-backed mine floor construction.
##
## sim/mines owns the rules and stays free of content/ imports; this module is
## the content-side adapter that turns a GameMap into the clear-tile mask the
## generator needs and preserves a ladder the layout map already carries.
##
## The UndergroundMine<level> layouts are not dumped yet, so the host uses the
## staged Mine lobby map as stand-in geometry. The same proc works unchanged
## once content/map can load Maps/Mines/<n>.

import std/[options, sets]
import ./map
import ../sim/[mines, rng]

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
    var foundLadder = false
    for y in 0 ..< map.height:
      for x in 0 ..< map.width:
        let tile = map.tileAt("Buildings", x, y)
        if tile.present and tile.index == 173:
          result.ladder = some((x: x, y: y))
          result.ladderKind = lkLadder
          foundLadder = true
          break
      if foundLadder:
        break
  # Containers are map objects in vanilla (MineShaft platform barrels and the
  # level-5/45/85 treasure rooms). The stand-in lobby map has none, so place a
  # small deterministic set on clear tiles. A dedicated stream (seed offset
  # 0.5) keeps generateMineLevel's RNG sequence untouched, so every existing
  # mine golden still holds.
  var occupied = initHashSet[int]()
  for obj in result.objects:
    occupied.incl(obj.y * map.width + obj.x)
  if result.ladder.isSome:
    let ladder = result.ladder.get
    occupied.incl(ladder.y * map.width + ladder.x)
  for spawn in result.monsters:
    occupied.incl(spawn.tileY * map.width + spawn.tileX)
  var containerRng = createDaySaveRandom(daysPlayed, uniqueIdForThisGame,
                                         float64(level) + 0.5)
  template placeContainer(containerKind: MineContainerKind, id: string,
                          hp: int) =
    ## One container on a free clear tile; the 32 attempts match the retry
    ## loop the old barrel pass used and keep the stream deterministic.
    block placeOnce:
      for _ in 0 ..< 32:
        let x = int(containerRng.nextInt(int32(map.width)))
        let y = int(containerRng.nextInt(int32(map.height)))
        let index = y * map.width + x
        if not clear[index] or occupied.contains(index):
          continue
        occupied.incl(index)
        result.containers.add MineContainer(
          x: x, y: y, kind: containerKind, itemId: id, health: hp)
        break placeOnce
  # Barrels scale with depth: the deeper areas (frost at 40, lava at 80) carry
  # more breakables, mirroring MineShaft's platform barrels (MineShaft.cs:767-
  # 784 canAdd) without claiming an exact per-level count.
  let area = result.area
  let barrelCount = 3 + level mod 4 +
    (if area >= 40: 2 else: 0) + (if area >= 80: 2 else: 0)
  for _ in 0 ..< barrelCount:
    placeContainer(mcBarrel, barrelIdForArea(area), 3)
  if level mod 10 == 0:
    # One basic treasure chest per tenth floor (MineShaft treasure rooms).
    placeContainer(mcChest, "130", 1)
  elif level in [5, 45, 85]:
    # Platform room on 5/45/85: a treasure chest plus two extra barrels
    # (MineShaft.preparePlatform room; yearUpdate refreshes it at :750-765).
    placeContainer(mcChest, "130", 1)
    for _ in 0 ..< 2:
      placeContainer(mcBarrel, barrelIdForArea(area), 3)
