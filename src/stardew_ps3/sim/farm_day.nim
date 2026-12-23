## Farm.DayUpdate extras that were still deferred: crows, fall mushroom
## trees, mountain-farm ores, beach-farm forage and monthly grass growth.
##
## Vanilla anchors (StardewValley/Farm.cs and GameLocation.cs):
##   Farm.cs:380-465   beach-farm forage loop (ShouldSpawnBeachFarmForage)
##   Farm.cs:517-540   mountain ores, fall trees, crows, weeds, grass
##   Farm.cs:545-615   doDailyMountainFarmUpdate
##   Farm.cs:617-680   addCrows
##   GameLocation.cs:4916-4962   growWeedGrass
##   GameLocation.cs:2038-2095   HandleGrassGrowth
##
## Pure simulation: no renderer, no platform imports. The host supplies map
## predicates and owns the save; spawned runtime objects are not written back
## (the same limitation as the existing forage/litter passes).

import std/[math, options]

import ./[calendar, crops, forage, rng, terrain_features]

type
  ScarecrowSpot* = object
    ## One scarecrow object: its tile and Object.GetRadiusForScarecrow.
    tileX*, tileY*: int
    radius*: int

  TerrainKind* = enum
    tkNone, tkDirt, tkTree, tkGrass, tkBush, tkFruitTree

  TerrainPick* = object
    kind*: TerrainKind
    index*: int

proc terrainCount*(farm: FarmState): int =
  ## Number of entries in vanilla's terrainFeatures dictionary. The port keeps
  ## them in five sequences; dictionary order is not recoverable, so the order
  ## below is the port's stable stand-in for TryGetRandom.
  farm.terrain.len + farm.trees.len + farm.grasses.len + farm.bushes.len +
    farm.fruitTrees.len

proc terrainPick*(farm: FarmState, index: int): TerrainPick =
  var i = index
  if i < farm.terrain.len:
    return TerrainPick(kind: tkDirt, index: i)
  i -= farm.terrain.len
  if i < farm.trees.len:
    return TerrainPick(kind: tkTree, index: i)
  i -= farm.trees.len
  if i < farm.grasses.len:
    return TerrainPick(kind: tkGrass, index: i)
  i -= farm.grasses.len
  if i < farm.bushes.len:
    return TerrainPick(kind: tkBush, index: i)
  i -= farm.bushes.len
  if i < farm.fruitTrees.len:
    return TerrainPick(kind: tkFruitTree, index: i)
  TerrainPick(kind: tkNone, index: -1)

proc spawnFallMushroomTree*(farm: var FarmState, rng: var CompatRandom,
                            season: Season, dayOfMonth: int): bool =
  ## Farm.cs:526-539: in fall after day 1 a 5% roll turns one grown, untapped
  ## tree into a mushroom tree (type 7), after ten random terrain entries.
  ## The roll only happens when the terrain dictionary is non-empty.
  if farm.terrainCount == 0 or season != Fall or dayOfMonth <= 1:
    return false
  if rng.nextDouble() >= 0.05:
    return false
  for _ in 0 ..< 10:
    let pick = farm.terrainPick(int(rng.nextInt(int32(farm.terrainCount))))
    if pick.kind == tkTree:
      if farm.trees[pick.index].growthStage >= 5 and
         not farm.trees[pick.index].tapped:
        farm.trees[pick.index].treeType = "7"
        return true
  false

proc distance(a, b: ScarecrowSpot): float64 =
  let dx = float64(a.tileX - b.tileX)
  let dy = float64(a.tileY - b.tileY)
  sqrt(dx * dx + dy * dy)

proc addCrows*(farm: var FarmState, rng: var CompatRandom,
               scarecrows: openArray[ScarecrowSpot] = []): int =
  ## Farm.addCrows (Farm.cs:617-680): one crow attempt per 16 crop tiles
  ## (max 4), each with a 30% chance; ten tries pick a random terrain entry
  ## and a HoeDirt with a crop past phase 1. A scarecrow in range protects it
  ## and gains a SpecialVariable tick; otherwise the crop is destroyed.
  var cropTiles = 0
  for dirt in farm.terrain:
    if dirt.crop.isSome:
      inc cropTiles
  let attempts = min(4, cropTiles div 16)
  for _ in 0 ..< attempts:
    if rng.nextDouble() >= 0.3:
      continue
    for _ in 0 ..< 10:
      if farm.terrainCount == 0:
        break
      let pick = farm.terrainPick(int(rng.nextInt(int32(farm.terrainCount))))
      if pick.kind != tkDirt:
        continue
      if farm.terrain[pick.index].crop.isNone or
         farm.terrain[pick.index].crop.get.currentPhase <= 1:
        continue
      var protected = false
      for scarecrow in scarecrows:
        if distance(scarecrow,
                    ScarecrowSpot(tileX: farm.terrain[pick.index].tileX,
                                  tileY: farm.terrain[pick.index].tileY)) <
           float64(scarecrow.radius):
          protected = true
          break
      if not protected:
        farm.terrain[pick.index].crop = none(CropState)
        inc result
      break

proc doDailyMountainFarmUpdate*(farm: var FarmState, rng: var CompatRandom,
                                rectX, rectY, rectWidth, rectHeight: int,
                                miningLevel: int,
                                isDirt: proc(x, y: int): bool,
                                canPlace: proc(x, y: int): bool): int =
  ## Farm.doDailyMountainFarmUpdate (Farm.cs:545-615). `num` starts at 1 and
  ## each spawned ore multiplies it by 0.75. Every branch consumes its draws in
  ## vanilla order; the object's MinutesUntilReady is stored in `health`.
  var chance = 1.0
  while rng.nextDouble() < chance:
    let x = rectX + int(rng.nextInt(int32(rectWidth)))
    let y = rectY + int(rng.nextInt(int32(rectHeight)))
    if isDirt(x, y) and canPlace(x, y):
      var itemId = "668"
      var minutesUntilReady = 2
      if rng.nextDouble() < 0.15:
        farm.objects.add MapObjectState(tileX: x, tileY: y, itemId: "590",
                                        spriteIndex: "590", health: 2)
        chance *= 0.75
        continue
      if rng.nextBool():
        itemId = "670"
      if rng.nextDouble() < 0.1:
        if miningLevel >= 8 and rng.nextDouble() < 0.33:
          itemId = "77"
          minutesUntilReady = 7
        elif miningLevel >= 5 and rng.nextBool():
          itemId = "76"
          minutesUntilReady = 5
        else:
          itemId = "75"
          minutesUntilReady = 3
      if rng.nextDouble() < 0.21:
        itemId = "751"
        minutesUntilReady = 3
      if miningLevel >= 4 and rng.nextDouble() < 0.15:
        itemId = "290"
        minutesUntilReady = 4
      if miningLevel >= 7 and rng.nextDouble() < 0.1:
        itemId = "764"
        minutesUntilReady = 8
      if miningLevel >= 10 and rng.nextDouble() < 0.01:
        itemId = "765"
        minutesUntilReady = 16
      farm.objects.add MapObjectState(tileX: x, tileY: y, itemId: itemId,
                                      spriteIndex: itemId,
                                      health: minutesUntilReady)
      inc result
    chance *= 0.75

proc spawnBeachFarmForage*(farm: var FarmState, rng: var CompatRandom,
                           season: Season, daysPlayed: int,
                           uniqueIdForGame: uint64,
                           mapWidth, mapHeight: int,
                           canPlace: proc(x, y: int): bool,
                           hasAlwaysFront: proc(x, y: int): bool,
                           beachSpawnAt: proc(x, y: int): bool,
                           isGrassAt: proc(x, y: int): bool,
                           beachFarmSpawns: var int): int =
  ## Farm.cs:380-465 (ShouldSpawnBeachFarmForage): 90% loop, random tile,
  ## BeachSpawn property first (shells/forage, rare 922-924 objects and their
  ## extra rolls), else the (20,66,33,18) grass rectangle in non-winter.
  ## The spawned objects are the port's runtime forage list.
  while rng.nextDouble() < 0.9:
    let x = int(rng.nextInt(int32(mapWidth)))
    let y = int(rng.nextInt(int32(mapHeight)))
    if not canPlace(x, y) or hasAlwaysFront(x, y):
      continue
    var itemId = ""
    if beachSpawnAt(x, y):
      itemId = "372"
      inc beachFarmSpawns
      case int(rng.nextInt(6)):
      of 0: itemId = "393"
      of 1: itemId = "719"
      of 2: itemId = "718"
      of 3: itemId = "723"
      else: itemId = "152"
      if daysPlayed > 1:
        if rng.nextDouble() < 0.15 or beachFarmSpawns mod 4 == 0:
          let shellId = $int(rng.nextInt(922, 925))
          farm.objects.add MapObjectState(
            tileX: x, tileY: y, itemId: shellId,
            spriteIndex: shellId, health: 3)
          itemId = ""
        elif rng.nextDouble() < 0.1:
          itemId = "397"
        elif rng.nextDouble() < 0.05:
          itemId = "392"
        elif rng.nextDouble() < 0.02:
          itemId = "394"
    elif season != Winter and x >= 20 and x < 53 and y >= 66 and y < 84 and
         isGrassAt(x, y):
      itemId = basicSeasonalForageItem(season, uniqueIdForGame, daysPlayed)
    if itemId.len > 0:
      farm.forage.add ForageState(tileX: x, tileY: y, itemId: itemId)
      inc result

proc growWeedGrass*(farm: var FarmState, rng: var CompatRandom,
                    iterations, mapWidth, mapHeight: int,
                    isBlocked: proc(x, y: int): bool,
                    isDiggable: proc(x, y: int): bool,
                    isNoSpawn: proc(x, y: int): bool): int =
  ## GameLocation.growWeedGrass (GameLocation.cs:4916-4962). Vanilla iterates a
  ## snapshot of terrainFeatures in dictionary order; the port uses its stable
  ## combined order (see terrainCount). The `isTileOnMap(x, y)` check in
  ## vanilla tests the grass tile, not the adjacent vector (a vanilla bug the
  ## port keeps), so only the vector's own predicates matter here.
  for _ in 0 ..< iterations:
    # Vanilla snapshots terrainFeatures.Pairs before the pass; later additions
    # must not shift the entries still to visit.
    var picks: seq[TerrainPick]
    for entry in 0 ..< farm.terrainCount:
      picks.add farm.terrainPick(entry)
    for pick in picks:
      if pick.kind != tkGrass:
        continue
      if rng.nextDouble() >= 0.65:
        continue
      var grass = farm.grasses[pick.index]
      if grass.numberOfWeeds < 4:
        grass.numberOfWeeds =
          max(0, min(4, grass.numberOfWeeds + int(rng.nextInt(3))))
        farm.grasses[pick.index] = grass
      else:
        for adj in [(-1, 0), (1, 0), (0, 1), (0, -1)]:
          let nx = grass.tileX + adj[0]
          let ny = grass.tileY + adj[1]
          if isBlocked(nx, ny) or not isDiggable(nx, ny) or isNoSpawn(nx, ny):
            continue
          if rng.nextDouble() < 0.25:
            farm.grasses.add GrassState(tileX: nx, tileY: ny,
              grassType: grass.grassType, numberOfWeeds: int(rng.nextInt(1, 3)))
            inc result

proc handleGrassGrowth*(farm: var FarmState, rng: var CompatRandom,
                         dayOfMonth: int, isSpring: bool, isWinter: bool,
                         daysPlayed, mapWidth, mapHeight: int,
                         meadowlandsFarm: bool,
                         canPlaceGrass: proc(x, y: int): bool,
                         isBlocked: proc(x, y: int): bool,
                         isDiggable: proc(x, y: int): bool,
                         isNoSpawn: proc(x, y: int): bool): int =
  ## GameLocation.HandleGrassGrowth (GameLocation.cs:2038-2095) for the Farm.
  ## Day 1 clears empty HoeDirt (80% each), spawns the 15 random grass tufts
  ## and runs growWeedGrass(40); every day (except winter) runs
  ## growWeedGrass(1). The day-1 spawnWeedsAndStones calls are already covered
  ## by respawnFarmLitter's first-of-month multiplier; this proc does not
  ## duplicate their RNG.
  if dayOfMonth == 1:
    var kept: seq[HoeDirtState]
    for dirt in farm.terrain:
      if dirt.crop.isNone and rng.nextDouble() < 0.8:
        continue
      kept.add dirt
    farm.terrain = kept
    if isSpring and daysPlayed > 1:
      for _ in 0 ..< 15:
        let x = int(rng.nextInt(int32(mapWidth)))
        let y = int(rng.nextInt(int32(mapHeight)))
        if not canPlaceGrass(x, y):
          continue
        let which = if meadowlandsFarm and rng.nextDouble() < 0.2: 7 else: 1
        farm.grasses.add GrassState(tileX: x, tileY: y, grassType: which,
                                    numberOfWeeds: 4)
      result += growWeedGrass(farm, rng, 40, mapWidth, mapHeight, isBlocked,
                              isDiggable, isNoSpawn)
  if not isWinter:
    result += growWeedGrass(farm, rng, 1, mapWidth, mapHeight, isBlocked,
                            isDiggable, isNoSpawn)
