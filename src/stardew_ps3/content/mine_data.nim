## Map-backed mine floor construction.
##
## sim/mines owns the rules and stays free of content/ imports; this module is
## the content-side adapter that turns a GameMap into the clear-tile mask the
## generator needs, records the map's special Buildings tiles and preserves a
## ladder the layout map already carries.
##
## Levels are the real `Maps/Mines/<layout>.json` dumps (level 120 has its own
## map; level 30 does not exist in vanilla either). When a level has no map
## (Skull Cavern layouts, a missing dump), the host keeps using the Mine lobby
## as stand-in geometry.

import std/[options, os, sets, tables]
import ./map
import ../sim/[collision, mines, rng]

proc mineMapPath*(assetRoot: string, level: int, layout = -1): string =
  ## Staged path of the layout map for `level`, using MineShaft.loadLevel's
  ## layout number (MineShaft.cs:2714-2719). The caller checks existence.
  ## Skull Cavern levels pass the layout sim/skull_cavern chose, because their
  ## pick is seeded by the port rather than level % 40.
  let num = if layout >= 0: layout else: mineLayoutForLevel(level)
  assetRoot / "maps" / "Mines" / ($num & ".json")

proc loadMineMap*(assetRoot: string, level: int,
                  layout = -1): Option[GameMap] =
  ## The real level map, or none when this level was never dumped (the
  ## procedural fallback then keeps the mine playable).
  let path = mineMapPath(assetRoot, level, layout)
  if not fileExists(path):
    return none(GameMap)
  some(loadMap(path))

proc isMineFloorTile*(map: GameMap, x, y: int): bool =
  ## isTileClearForMineObjects (MineShaft.cs:2610-2643), map-only part:
  ## Back tile with Type "Stone", no Front tile over it (isTileOnClearAndSolid
  ## Ground, :2664-2671), Back index not the void 77 and passable.
  let back = map.tileAt("Back", x, y)
  if not back.present or back.index == 77:
    # 77 is the mine sheet's void tile (isTileOnClearAndSolidGround, :2664).
    return false
  let props = map.tileProperties(back)
  # Older/stand-in maps carry no Type property; treat them as floor rather
  # than silently generating an empty level.
  if props.hasKey("Type") and props["Type"] != "Stone":
    return false
  if map.tileAt("Front", x, y).present:
    return false
  map.isTilePassable(x, y)

proc createMineFloorForMap*(level: int, map: GameMap, daysPlayed: uint32,
                            uniqueIdForThisGame: uint64, luckLevel = 0,
                            dailyLuck = 0.0, spawnMonsters = false): MineFloor =
  ## Builds one floor over `map`. The map's own ladder/exit/elevator tiles are
  ## recorded and removed from the object mask first (tileBeneathLadder and
  ## tileBeneathElevator are never object tiles, MineShaft.cs:2612-2616), then
  ## the random Back-layer pass runs. A map ladder wins over the generated
  ## one, so a floor is never stranded.
  doAssert map.width > 0 and map.height > 0
  var clear = newSeq[bool](map.width * map.height)
  var diggable = newSeq[bool](map.width * map.height)
  var blocked = initHashSet[int]()
  var startX, startY = 0
  var mapLadder, mapShaft, exitTile, elevatorTile: Option[MineTile]
  var coalCartTile, challengeStatueTile: Option[MineTile]

  template record(slot: var Option[MineTile], tileX, tileY: int) =
    if slot.isNone:
      slot = some((x: tileX, y: tileY))
      blocked.incl(tileY * map.width + tileX)
      # The walkable tile beneath the sprite is reserved too (:851/:860).
      if map.isTileOnMap(tileX, tileY + 1):
        blocked.incl((tileY + 1) * map.width + tileX)

  for y in 0 ..< map.height:
    for x in 0 ..< map.width:
      let tile = map.tileAt("Buildings", x, y)
      if not tile.present:
        continue
      case tile.index
      of 112: elevatorTile.record(x, y)
      of 115: exitTile.record(x, y)
      of 173: mapLadder.record(x, y)
      of 174: mapShaft.record(x, y)
      of 194: coalCartTile.record(x, y)
      of 284: challengeStatueTile.record(x, y)
      else: discard
  if mapLadder.isSome:
    # getDistanceFromStart measures from tileBeneathLadder, the walkable tile
    # under the ladder sprite (MineShaft.cs:851).
    startX = mapLadder.get.x
    startY = min(map.height - 1, mapLadder.get.y + 1)

  for y in 0 ..< map.height:
    for x in 0 ..< map.width:
      let index = y * map.width + x
      clear[index] = not blocked.contains(index) and map.isMineFloorTile(x, y)
      diggable[index] = map.hasTileProperty("Back", x, y, "Diggable")

  result = createMineFloor(level, map.width, map.height, clear,
                           daysPlayed, uniqueIdForThisGame, luckLevel, dailyLuck,
                           spawnMonsters = spawnMonsters,
                           diggable = diggable, startX = startX, startY = startY)
  result.mapLadder = mapLadder
  result.mapShaft = mapShaft
  result.exitTile = exitTile
  result.elevatorTile = elevatorTile
  result.coalCartTile = coalCartTile
  result.challengeStatueTile = challengeStatueTile
  if mapLadder.isSome:
    result.ladder = mapLadder
    result.ladderKind = lkLadder
  elif mapShaft.isSome:
    result.ladder = mapShaft
    result.ladderKind = lkShaft

  # Containers are map objects in vanilla (MineShaft platform barrels and the
  # level-5/45/85 treasure rooms). The dumped layers do not carry objects, so
  # place a small deterministic set on clear tiles. A dedicated stream (seed
  # offset 0.5) keeps generateMineLevel's RNG sequence untouched.
  var occupied = initHashSet[int]()
  for obj in result.objects:
    occupied.incl(obj.y * map.width + obj.x)
  if result.ladder.isSome:
    let ladder = result.ladder.get
    occupied.incl(ladder.y * map.width + ladder.x)
  for spawn in result.monsters:
    occupied.incl(spawn.tileY * map.width + spawn.tileX)
  for index in blocked:
    occupied.incl(index)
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
