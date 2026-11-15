## Litter objects placed by the map's Paths layer: weeds, twigs and
## breakable stones. Vanilla creates them in GameLocation.loadObjects ->
## loadPathsLayerObjectsInArea, which only runs from the map constructor
## (GameLocation.cs:1549-1566, :17278-17420); loading a save restores the same
## objects from <objects> instead, so this module only spawns for a brand-new
## location and never re-adds cleared litter on load.
##
## Leaf module: no render/platform imports. Keep the spawn and drop rules pure
## so host tests can pin them without a PS3 toolchain.

import std/strutils
import ../content/map
import ./[calendar, crops, rng]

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
                      x, y: int): seq[ResourceDrop] =
  ## Pickaxe.DoFunction -> GameLocation.OnStoneDestroyed -> breakStone for the
  ## small stones 343/450 (GameLocation.cs:14831-14912, :15085-15110).
  ##
  ## Two independent day-save streams are involved:
  ##   OnStoneDestroyed: CreateDaySaveRandom(x * 2000, y)   bonus geode/coal
  ##   breakStone:       CreateDaySaveRandom(x * 1000, y)   5% coal
  ## plus one guaranteed stone debris chunk from createDebris(14, ...).
  ## Profession 21/18 and dwarf-statue buffs are not modeled yet, so the
  ## profession-dependent doubling is skipped.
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
    if bonus.nextDouble() < 0.035:
      result.add ResourceDrop(itemId: "382", count: 1)   # Coal
    if bonus.nextDouble() < 0.01:
      result.add ResourceDrop(itemId: "390", count: 1)   # Stone
  var base = createDaySaveRandom(uint32(daysPlayed), uniqueIdForThisGame,
                                 float64(x * 1000), float64(y))
  result.add ResourceDrop(itemId: "390", count: 1)       # createDebris(14)
  if base.nextDouble() < 0.05:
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
