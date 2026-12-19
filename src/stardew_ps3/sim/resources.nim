## Litter objects placed by the map's Paths layer: weeds, twigs and
## breakable stones. Vanilla creates them in GameLocation.loadObjects ->
## loadPathsLayerObjectsInArea, which only runs from the map constructor
## (GameLocation.cs:1549-1566, :17278-17420); loading a save restores the same
## objects from <objects> instead, so this module only spawns for a brand-new
## location and never re-adds cleared litter on load.
##
## Leaf module: no render/platform imports. Keep the spawn and drop rules pure
## so host tests can pin them without a PS3 toolchain.

import std/[options, sets, strutils]
import ../content/map
import ./[calendar, collision, crops, forage, model, profession_effects, rng]

type
  ResourceDrop* = object
    itemId*: string
    count*: int

const
  LitterCategory* = -999   ## Object data "Litter" category (Object.IsWeeds etc.)

proc isWeeds*(obj: MapObjectState): bool =
  ## Object.IsWeeds (Object.cs:6117-6124): category -999 plus a name match.
  obj.category == LitterCategory and
    obj.name.toLowerAscii.contains("weeds")

proc isTwig*(obj: MapObjectState): bool =
  ## Object.IsTwig (Object.cs:6098-6105).
  obj.category == LitterCategory and obj.name == "Twig"

proc isBreakableStone*(obj: MapObjectState): bool =
  ## Object.IsBreakableStone (Object.cs:6082-6089). The map's small stones
  ## (343/450) carry this name; item 390 ("Stone") is category -16 and never
  ## matches.
  obj.category == LitterCategory and obj.name == "Stone"

proc weedForSeason*(season: Season, rng: var CompatRandom): string =
  ## GameLocation.getWeedForSeason (GameLocation.cs:11358-11367). The winter
  ## branch is unreachable for outdoor farms because the caller skips weeds in
  ## winter, but keeps vanilla's fallback id.
  case season
  of Spring: rng.choose(["784", "674", "675"])
  of Summer: rng.choose(["785", "676", "677"])
  of Fall: rng.choose(["786", "678", "679"])
  of Winter: "674"

proc spawnPathsLitter*(map: GameMap, season: Season,
                       rng: var CompatRandom): seq[MapObjectState] =
  ## GameLocation.loadPathsLayerObjectsInArea for the litter subset of the
  ## Paths tile indices (GameLocation.cs:17361-17402):
  ##   13-15 weeds, 16-17 small stones, 18 twigs.
  ## Trees (9-12, 23, 31, 32, 34), grass (22/36), bushes (24-26), brook sounds
  ## (27), cabins (29/30) and resource clumps (19-21) are separate systems and
  ## stay untouched for now.
  ##
  ## Iteration order is x-major then y-minor exactly like vanilla, because the
  ## shared Game1.random stream makes the sprite choices order-dependent.
  let layerIndex = map.findLayer("Paths")
  if layerIndex < 0:
    return
  let layer = map.layers[layerIndex]
  for x in 0 ..< layer.width:
    for y in 0 ..< layer.height:
      let tile = decodeTile(layer.tileCode(x, y))
      if not tile.present:
        continue
      var itemId = ""
      case tile.index
      of 13, 14, 15:
        # (!IsOutdoors || !IsWinter): the Farm is outdoors, so winter has none.
        if season == Winter:
          continue
        itemId = weedForSeason(season, rng)
      of 16, 17:
        itemId = rng.choose(["343", "450"])
      of 18:
        itemId = rng.choose(["294", "295"])
      else:
        continue
      result.add MapObjectState(
        tileX: x,
        tileY: y,
        itemId: itemId,
        spriteIndex: itemId,
        name:
          if tile.index >= 13 and tile.index <= 15: "Weeds"
          elif tile.index >= 16 and tile.index <= 17: "Stone"
          else: "Twig",
        category: LitterCategory,
        # Object's constructor only pre-fills minutesUntilReady for breakable
        # stones (default 1); weeds/twigs keep the NetIntDelta default 0
        # (Object.cs:912-945).
        health: if tile.index >= 16 and tile.index <= 17: 1 else: 0,
        flipped: rng.nextBool()
      )

proc cutWeedDrops*(season: Season, rng: var CompatRandom): seq[ResourceDrop] =
  ## Object.cutWeed (Object.cs:1445-1470) up to the deterministic drops:
  ## 50% fiber, else 5% mixed seeds, else 5% mixed flower seeds in summer.
  ## The 0.001% hat, 1% Qi-bean and 2% frog rolls need team/quest state the
  ## port does not model and are omitted.
  if rng.nextBool():
    result.add ResourceDrop(itemId: "771", count: 1)
  elif rng.nextDouble() < 0.05:
    result.add ResourceDrop(itemId: "770", count: 1)
  elif season == Summer and rng.nextDouble() < 0.05:
    result.add ResourceDrop(itemId: "MixedFlowerSeeds", count: 1)

proc breakStoneDrops*(daysPlayed: int, uniqueIdForThisGame: uint64,
                      x, y: int,
                      professions: Professions = default(Professions)):
    seq[ResourceDrop] =
  ## Pickaxe.DoFunction -> GameLocation.OnStoneDestroyed -> breakStone for the
  ## small stones 343/450 (GameLocation.cs:14831-14912, :15085-15110).
  ##
  ## Two independent day-save streams are involved:
  ##   OnStoneDestroyed: CreateDaySaveRandom(x * 2000, y)   bonus geode/coal
  ##   breakStone:       CreateDaySaveRandom(x * 1000, y)   5% coal
  ## plus one guaranteed stone debris chunk from createDebris(14, ...).
  ## Prospector (21) doubles the coal roll (GameLocation.cs:14865-14870); the
  ## geode drop there is not doubled (Excavator only applies to mine stones,
  ## MineShaft.cs:3670). Dwarf-statue buffs are not modeled.
  let prospector = professions.hasProspector()
  if daysPlayed > 1:
    var bonus = createDaySaveRandom(uint32(daysPlayed), uniqueIdForThisGame,
                                    float64(x * 2000), float64(y))
    if bonus.nextDouble() < 0.035:
      var geode = "535"                     # Geode
      if daysPlayed > 60 and bonus.nextDouble() < 0.2:
        geode = "536"                       # Frozen Geode
      elif daysPlayed > 120 and bonus.nextDouble() < 0.2:
        geode = "537"                       # Magma Geode
      result.add ResourceDrop(itemId: geode, count: 1)
    if bonus.nextDouble() < 0.035 * (if prospector: 2.0 else: 1.0):
      result.add ResourceDrop(itemId: "382", count: 1)   # Coal
    if bonus.nextDouble() < 0.01:
      result.add ResourceDrop(itemId: "390", count: 1)   # Stone
  var base = createDaySaveRandom(uint32(daysPlayed), uniqueIdForThisGame,
                                 float64(x * 1000), float64(y))
  result.add ResourceDrop(itemId: "390", count: 1)       # createDebris(14)
  if base.nextDouble() < 0.05 * (if prospector: 2.0 else: 1.0):
    result.add ResourceDrop(itemId: "382", count: 1)     # Coal

proc resourcePropName(itemId: string): string =
  ## Vanilla Object initialisation names these by id; used when a save omits
  ## <name> (hand-written fixtures).
  case itemId
  of "294", "295": "Twig"
  of "343", "450": "Stone"
  of "674", "675", "676", "677", "678", "679", "784", "785", "786": "Weeds"
  else: ""

proc makeLitter*(itemId: string, tileX, tileY: int,
                 health = -1, flipped = false): MapObjectState =
  ## Construct the typed object for a spawn or a fixture. A negative health
  ## means "vanilla default": breakable stones start at 1, weeds/twigs at 0.
  let resolvedHealth =
    if health >= 0: health
    elif itemId == "343" or itemId == "450": 1
    else: 0
  MapObjectState(
    tileX: tileX,
    tileY: tileY,
    itemId: itemId,
    spriteIndex: itemId,
    name: resourcePropName(itemId),
    category: LitterCategory,
    health: resolvedHealth,
    flipped: flipped
  )

proc isNoSpawnTile*(map: GameMap, buildings: seq[BuildingState],
                   tileX, tileY: int): bool =
  ## GameLocation.IsNoSpawnTile with the default type "All"
  ## (GameLocation.cs:13148-13174). A "Grass"/"Tree" value only matches a
  ## matching type, so it falls through; "true" blocks, "false" does not, and
  ## any other present value (including the bare "T" maps use) fails
  ## bool.TryParse and therefore blocks. Absent means "check buildings".
  let present =
    map.hasLayerTileProperty("Back", tileX, tileY, "NoSpawn") or
    map.hasTileProperty("Back", tileX, tileY, "NoSpawn")
  if present:
    let text = map.effectiveTileProperty("Back", tileX, tileY, "NoSpawn")
    if text == "Grass" or text == "Tree":
      discard
    elif text.toLowerAscii == "true":
      return true
    elif text.toLowerAscii != "false":
      return true
  buildingOccupies(buildings, tileX, tileY)

proc canPlaceHere*(farm: FarmState, map: GameMap,
                  buildings: seq[BuildingState], tileX, tileY: int): bool =
  ## GameLocation.CanItemBePlacedHere for an ordinary object with the default
  ## collision masks (GameLocation.cs:7311-7342): on-map, Back tile present,
  ## not water, no NoFurniture, no crop, no object, non-passable building
  ## tiles block, and the map itself must be passable.
  if not map.isTileOnMap(tileX, tileY):
    return false
  if not map.tileAt("Back", tileX, tileY).present:
    return false
  if map.hasTileProperty("Back", tileX, tileY, "Water"):
    return false
  if map.effectiveTileProperty("Back", tileX, tileY, "NoFurniture").len > 0:
    return false
  let dirt = farm.dirtAt(tileX, tileY)
  if dirt.isSome and dirt.get.crop.isSome:
    return false
  if farm.objectIndexAt(tileX, tileY) >= 0:
    return false
  if farm.treeIndexAt(tileX, tileY) >= 0 or
     farm.bushIndexAt(tileX, tileY) >= 0:
    return false
  if farm.otherObjectTiles.contains((tileX, tileY)):
    return false
  if not isBuildingPassable(buildings, tileX, tileY):
    return false
  map.isTilePassable(tileX, tileY)

proc spawnFarmDayLitter*(farm: var FarmState, map: GameMap,
                         buildings: seq[BuildingState],
                         season: Season, dayOfMonth: int, isRaining: bool,
                         rng: var CompatRandom): int =
  ## GameLocation.spawnWeedsAndStones with spawnFromOldWeeds=true, as called by
  ## Farm.DayUpdate for a non-winter morning (Farm.cs:532-539,
  ## GameLocation.cs:15266-15420).
  ##
  ## Each iteration picks an existing object, then an adjacent tile, and grows
  ## fresh litter there. Vanilla draws from the full `objects` dictionary; the
  ## port only types Paths litter, so non-litter object tiles are tracked in
  ## farm.otherObjectTiles and skipped instead of being removed (vanilla
  ## destroys everything except fences, chests, 590 and Mushroom Logs -
  ## GameLocation.cs:15408-15420). Tilled soil (HoeDirt) is destroyed exactly
  ## like vanilla, including a crop on it, and other terrain features block
  ## placement instead of being overwritten.
  ##
  ## RNG order is faithful: two Next(-1,2) rolls per offset (re-rolled only on
  ## (0,0)), one Next(objects.Count) for TryGetRandom, one NextBool for the
  ## stone/twig gate, one Choose for the item id, and one NextBool for the
  ## Object constructor's flipped roll (Object.cs:904). Green rain is not
  ## modelled, so that day is treated as ordinary rain.
  result = 0
  if season == Winter:
    return
  if map.width <= 0 or farm.objects.len == 0:
    return
  var num = if season == Summer: 30 else: 20
  if isRaining:
    num *= 2
  if dayOfMonth == 1:
    num *= 5
  for _ in 0 ..< num:
    var offsetX = int(rng.nextInt(-1, 2))
    var offsetY = int(rng.nextInt(-1, 2))
    while offsetX == 0 and offsetY == 0:
      offsetX = int(rng.nextInt(-1, 2))
      offsetY = int(rng.nextInt(-1, 2))
    let base = farm.objects[int(rng.nextInt(int32(farm.objects.len)))]
    let tileX = base.tileX + offsetX
    let tileY = base.tileY + offsetY
    if map.effectiveTileProperty("Back", tileX, tileY, "Diggable").len == 0:
      continue
    if map.effectiveTileProperty("Back", tileX, tileY, "Type") == "Wood":
      continue
    if isNoSpawnTile(map, buildings, tileX, tileY):
      continue
    let dirtIndex = farm.dirtIndexAt(tileX, tileY)
    let hasOtherTerrain = farm.otherTerrainTiles.contains((tileX, tileY))
    var canSpawn = false
    if dirtIndex < 0 and not hasOtherTerrain and
       canPlaceHere(farm, map, buildings, tileX, tileY):
      canSpawn = true
    elif farm.objectIndexAt(tileX, tileY) >= 0 and not hasOtherTerrain:
      # spawnFromOldWeeds accepts an occupied tile unless an unmodelled
      # terrain feature would stop vanilla at the later terrain check.
      canSpawn = true
    elif dirtIndex >= 0:
      # HoeDirt/Flooring is destroyed by the weed that grows here.
      canSpawn = true
    if not canSpawn:
      continue
    var itemId = ""
    let wantsStoneOrTwig = rng.nextBool()
    if wantsStoneOrTwig and (base.isBreakableStone or base.isTwig):
      itemId = rng.choose(["294", "295", "343", "450"])
    elif base.isWeeds:
      itemId = weedForSeason(season, rng)
    else:
      continue
    # Vanilla removes the old object/terrain feature before creating the new
    # one (GameLocation.cs:15408-15432).
    discard farm.removeObjectAt(tileX, tileY)
    let removedDirt = farm.dirtIndexAt(tileX, tileY)
    if removedDirt >= 0:
      farm.terrain.delete(removedDirt)
    let flipped = rng.nextBool()   # Object(string) ctor, Object.cs:904
    # Object(string) leaves minutesUntilReady at the NetIntDelta default 0 for
    # weeds/twigs and sets 1 only in the IsBreakableStone branch
    # (Object.cs:912-945), so the vanilla-default health resolution lives in
    # makeLitter, not here.
    farm.objects.add makeLitter(itemId, tileX, tileY,
                                flipped = flipped)
    inc result

proc canSpawnForageHere(farm: FarmState, map: GameMap,
                        buildings: seq[BuildingState], x, y: int): bool =
  ## The tile checks of GameLocation.spawnObjects' forage loop
  ## (GameLocation.cs:15186-15192): Spawnable Back property (not "F"),
  ## CanItemBePlacedHere, no AlwaysFront/Front layer tile, no typed forage.
  if not map.isTileOnMap(x, y):
    return false
  let spawnable = map.effectiveTileProperty("Back", x, y, "Spawnable")
  if spawnable.len == 0 or spawnable == "F":
    return false
  if map.tileAt("AlwaysFront", x, y).present or
     map.tileAt("AlwaysFront2", x, y).present or
     map.tileAt("AlwaysFront3", x, y).present or
     map.tileAt("Front", x, y).present:
    return false
  if not canPlaceHere(farm, map, buildings, x, y):
    return false
  for entry in farm.forage:
    if entry.tileX == x and entry.tileY == y:
      return false
  true

proc respawnFarmLitter*(farm: var FarmState, map: GameMap,
                        buildings: seq[BuildingState],
                        date: GameDate, isRaining: bool,
                        rng: var CompatRandom): int =
  ## The Farm.DayUpdate tail for the new date, drawing from the caller's
  ## morning Game1.random stream — vanilla passes its single shared stream
  ## through every DayUpdate consumer, so this proc must not reseed.
  ## Host tests that want a known seed call createDailyRandom themselves and
  ## hand it in; the caller also decides which map is today's Farm.
  result = spawnFarmDayLitter(farm, map, buildings, date.season, date.day,
                              isRaining, rng)
  # GameLocation.spawnObjects location forage (GameLocation.cs:15162-15225).
  # Empty settings (the default, and every existing fixture) consume no RNG.
  if farm.forageSettings.rules.len > 0:
    # canPlace is a closure: capture a value snapshot, never the var parameter
    # (Nim rejects captures of var/lent params). Spawned duplicates are then
    # rejected inside spawnLocationForage against the live list.
    let snapshot = farm
    result += spawnLocationForage(
      farm.forage, farm.forageSettings.rules, date.season, map.width,
      map.height, farm.forageSettings.maxSpawnedAtOnce,
      farm.forageSettings.minDaily, farm.forageSettings.maxDaily,
      farm.forage.len,
      proc(x, y: int): bool = canSpawnForageHere(snapshot, map, buildings, x, y),
      rng)
