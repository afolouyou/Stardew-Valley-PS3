## Panning: the ore pan point on a location and the loot rolled from it.
## Pure simulation, no renderer and no map file access.
##
## Vanilla anchors:
##   GameLocation.cs:13766-13793  performOrePanTenMinuteUpdate
##   Pan.cs:107-153               getPanItems (loot table, luck, upgrade level)
##   Pan.cs:64-100                DoFunction: orePanPoint cleared, XP granted
##   Pan.cs:177-205               getPanItems XP: mining (index 3) and foraging
##                                (index 2) through Farmer.gainExperience
##   Pan.cs:32-63                 beginUsing: the pan point must be in reach
##
## The port has no enchantments yet, so every `hasEnchantmentOfType<...>`
## branch is a parameter that defaults to false and consumes no RNG draw when
## off, exactly like the C# short-circuit.

import std/[math, options]
import ./[items, rng]

const
  PanMiningSkill* = 3   ## Farmer.gainExperience(3, ...): mining (Pan.cs:201)
  PanForagingSkill* = 2 ## Farmer.gainExperience(2, ...): foraging (Pan.cs:202)
  PanReachTiles* = 2    ## beginUsing's 4x4 square / bounding box, in tiles

type
  PanLoot* = object
    ## Everything one successful pan produced. The caller adds the items to
    ## the inventory and applies the XP to its own progression model.
    items*: seq[ItemStack]
    miningXp*: int
    foragingXp*: int

  OrePanResult* = object
    ## One ten-minute update of the ore pan point.
    point*: Option[tuple[x, y: int]]
    changed*: bool
    playSlosh*: bool   ## vanilla plays "slosh" when the player is on the map

proc panLoot*(panX, panY, daysPlayed, timesPanned, luckLevel: int,
              dailyLuck: float64, upgradeLevel: int,
              archaeologist = false, generous = false, fisher = false,
              sawQiPlane = false, hasMasteryMining = false,
              cosmetics: openArray[string] = [],
              rng: var CompatRandom): PanLoot =
  ## Pan.getPanItems (Pan.cs:107-153), including its exact RNG draw order.
  ## `upgradeLevel` is the pan's Tool.upgradeLevel (1 for the copper pan).
  ## Deferred branches that need game-wide tables (getRandomCosmeticItem,
  ## getFish, tryGetRandomArtifactFromThisLocation, mystery boxes) consume
  ## their draws but only produce an item when their input is modelled here.
  let level = max(1, upgradeLevel)
  var base = "378"
  var extra = ""
  rng = createRandom(float(panX), float(panY) * 1000.0,
                     float(daysPlayed), float(timesPanned * 77))
  var roll = rng.nextDouble() - float(luckLevel) * 0.001 - dailyLuck
  roll -= float(level - 1) * 0.05
  if roll < 0.01:
    base = "386"
  elif roll < 0.241:
    base = "384"
  elif roll < 0.6:
    base = "380"
  if base != "386" and rng.nextDouble() < 0.1 + (if archaeologist: 0.1 else: 0.0):
    base = "881"
  var count2 = int(rng.nextInt(2, 7)) + 1 +
    int((rng.nextDouble() + 0.1 + float(luckLevel) / 10.0 + dailyLuck) * 2.0)
  var count3 = int(rng.nextInt(5)) + 1 +
    int((rng.nextDouble() + 0.1 + float(luckLevel) / 10.0) * 2.0)
  count2 += level - 1
  roll = rng.nextDouble() - dailyLuck
  var hits = level
  var gotRing = false
  var bonus = float(level - 1) * 0.04
  while rng.nextDouble() - dailyLuck <
        0.4 + float(luckLevel) * 0.04 + bonus and hits > 0:
    roll = rng.nextDouble() - dailyLuck
    roll -= float(level - 1) * 0.005
    extra = "382"
    if roll < 0.02 + float(luckLevel) * 0.002 and rng.nextDouble() < 0.75:
      extra = "72"
      count3 = 1
    elif roll < 0.1 and rng.nextDouble() < 0.75:
      extra = $(60 + int(rng.nextInt(5)) * 2)
      count3 = 1
    elif roll < 0.36:
      extra = "749"
      count3 = max(1, count3 div 2)
    elif roll < 0.5:
      extra = rng.choose(["82", "84", "86"])
      count3 = 1
    if roll < float(luckLevel) * 0.002 and not gotRing and
       rng.nextDouble() < 0.33:
      # new Ring("859") (Pan.cs:133-137).
      result.items.add initItemStack("Ring", "859", 1)
      gotRing = true
    if roll < 0.01:
      # Utility.getRandomCosmeticItem(random): the draw is always consumed so
      # the following rolls stay in sync; a caller that stages a cosmetic list
      # gets the first entry when the roll succeeds.
      if rng.nextDouble() < 0.5 and cosmetics.len > 0:
        result.items.add initItemStack("Hat", cosmetics[0], 1)
    if fisher and rng.nextDouble() < 0.1:
      # location.getFish(...) needs the location's fish table; not modelled.
      discard
    if rng.nextDouble() < 0.02 + (if archaeologist: 0.05 else: 0.0):
      # tryGetRandomArtifactFromThisLocation consumes the location's own RNG.
      discard
    if sawQiPlane:
      # Utility.tryRollMysteryBox (Utility.cs:6593-6605): the mail gate is
      # checked before any draw; Book_Mystery is a stat the port lacks, so the
      # 0.66 multiplier is used.
      if rng.nextDouble() < 0.05 * 0.66:
        result.items.add initItemStack("Object",
          (if hasMasteryMining: "GoldenMysteryBox" else: "MysteryBox"), 1)
    if extra.len > 0:
      result.items.add initItemStack("Object", extra, count3)
    dec hits
  var geodes = 0
  while rng.nextDouble() < 0.05 + (if archaeologist: 0.15 else: 0.0):
    inc geodes
  if geodes > 0:
    result.items.add initItemStack("Object", "275", geodes)
  result.items.add initItemStack("Object", base, count2)
  result.miningXp = count2 + count3
  result.foragingXp = result.items.len * 7

proc panLootWithLocation*(panX, panY, daysPlayed, timesPanned, luckLevel: int,
                          dailyLuck: float64, upgradeLevel: int,
                          isIslandLocation, isIslandNorth, bridgeFixed: bool,
                          rng: var CompatRandom): PanLoot =
  ## getPanItems' location-dependent tail (Pan.cs:188-199). Kept separate so
  ## the common Farm/Town call does not carry island flags.
  result = panLoot(panX, panY, daysPlayed, timesPanned, luckLevel, dailyLuck,
                   upgradeLevel, rng = rng)
  if not isIslandNorth:
    if isIslandLocation and rng.nextDouble() < 0.2:
      result.items.add initItemStack("Object", "831", int(rng.nextInt(2, 6)))
  elif bridgeFixed and rng.nextDouble() < 0.2:
    result.items.add initItemStack("Object", "822", 1)
  # getPanItems grants XP after the island tail, from the final list count
  # (Pan.cs:201-202).
  result.foragingXp = result.items.len * 7

proc performOrePanTenMinuteUpdate*(
    hasFishTankMail, isBeach: bool,
    current: Option[tuple[x, y: int]],
    mapWidth, mapHeight: int,
    isOpenWater: proc(x, y: int): bool {.closure.},
    distanceToLand: proc(x, y: int): int {.closure.},
    hasBuildings: proc(x, y: int): bool {.closure.},
    playerOnMap: bool,
    rng: var CompatRandom): OrePanResult =
  ## GameLocation.performOrePanTenMinuteUpdate (GameLocation.cs:13766-13793).
  ## The port keeps the point for the currently loaded location, so the caller
  ## passes it in and stores `result.point` back.
  result.point = current
  if hasFishTankMail and not isBeach and current.isNone and
     rng.nextDouble() < 0.5:
    for _ in 0 ..< 8:
      let x = int(rng.nextInt(int32(mapWidth)))
      let y = int(rng.nextInt(int32(mapHeight)))
      if isOpenWater(x, y) and distanceToLand(x, y) <= 1 and
         not hasBuildings(x, y):
        result.point = some((x, y))
        result.changed = true
        result.playSlosh = playerOnMap
        return
  elif current.isSome and rng.nextDouble() < 0.1:
    result.point = none(tuple[x, y: int])
    result.changed = true

proc panSpotInReach*(spotX, spotY, targetX, targetY: int): bool =
  ## Pan.beginUsing (Pan.cs:32-63) accepts the pan point when the farmer's
  ## bounding box intersects the square centred on it. The port compares tile
  ## distance to the farmer's standing tile, which is the same square at the
  ## port's 4-tile tool rect.
  abs(spotX - targetX) <= PanReachTiles and abs(spotY - targetY) <= PanReachTiles
