## Trees, grass and bushes on the Farm, ported from
## StardewValley.TerrainFeatures/{Tree,Grass,Bush}.cs (1.6.15).
##
## Scope: the gameplay core that the Farm needs - daily growth, chopping,
## scything and collision - plus the state that has to survive a save.
## Visual-only systems (leaves, shake animation, moss sprites, tappers) are
## deliberately left out; each omission is marked below with the OG lines.
##
## Leaf module: imports only calendar/rng. It must stay free of crops, render,
## platform and content modules so crops.nim can own the FarmState without a
## circular import (resources.nim already depends on crops.nim).

import ./[calendar, rng]

type
  TerrainDrop* = object
    itemId*: string
    count*: int

  TreeState* = object
    tileX*, tileY*: int
    growthStage*: int       ## Tree.growthStage (Tree.cs:94-95): 0 seed .. 5 grown
    treeType*: string       ## Tree.treeType (Tree.cs:97-98), "1" oak by default
    health*: float          ## Tree.health (Tree.cs:100-101), starts at 10
    stump*, tapped*: bool   ## Tree.stump / Tree.tapped (Tree.cs:106-111)
    fertilized*: bool       ## Tree.fertilized: tree fertilizer skips the roll
    hasSeed*: bool          ## Tree.hasSeed (Tree.cs:123-124)
    shakenToday*: bool

  GrassState* = object
    tileX*, tileY*: int
    grassType*: int         ## Grass.grassType (Grass.cs:39-40)
    numberOfWeeds*: int     ## Grass.numberOfWeeds (Grass.cs:50-51), 0..4

  BushState* = object
    tileX*, tileY*: int
    size*: int              ## Bush.size (Bush.cs:34-35)
    tileSheetOffset*: int   ## Bush.tileSheetOffset (Bush.cs:40-41)
    health*: int

  TreeChopResult* = object
    acted*: bool            ## the axe swing had an effect on this tile
    destroyed*: bool        ## the feature must be removed from the Farm
    becameStump*: bool
    drops*: seq[TerrainDrop]

  GrassCutResult* = object
    acted*: bool
    destroyed*: bool
    drops*: seq[TerrainDrop]

const
  TreeMaxStage* = 5
  ## Data/WildTrees defaults used by Tree.dayUpdate when the entry omits the
  ## field (Tree.cs:918-920: `data?.GrowthChance ?? 0.2f`,
  ## `data?.FertilizedGrowthChance ?? 1f`, `data?.SeedSpreadChance ?? 0.15f`).
  TreeGrowthChance* = 0.2
  TreeFertilizedGrowthChance* = 1.0
  TreeSeedSpreadChance* = 0.15

proc tile*(t: TreeState): tuple[x, y: int] = (t.tileX, t.tileY)
proc tile*(g: GrassState): tuple[x, y: int] = (g.tileX, g.tileY)

proc isGrown*(t: TreeState): bool = t.growthStage >= TreeMaxStage

proc treeBlocks*(t: TreeState): bool =
  ## Tree.isPassable (Tree.cs:737-745): only a seed (stage 0) is walkable;
  ## a stump of a grown tree still blocks. health <= -99 (gone) is passable,
  ## but such a tree is removed from the Farm in the same tick.
  if t.health <= -99.0:
    return false
  t.growthStage != 0

proc grassBlocks*(g: GrassState): bool =
  ## Grass is a walkable terrain feature (Grass has no collision box), so it
  ## never blocks the farmer. Kept as an explicit predicate so callers do not
  ## have to remember that.
  false

proc bushBlocks*(b: BushState): bool =
  ## Bush.getBoundingBox (Bush.cs:302-320) covers at least one tile for every
  ## size except 4 (the tea bush is walkable).
  b.size != 4

proc treeDayUpdate*(tree: var TreeState, rng: var CompatRandom,
                    season: Season, seedsIgnoreSeasons = false,
                    winterGrows = false) =
  ## Tree.dayUpdate (Tree.cs:869-935), growth/stump core only.
  ##
  ## Winter blocks growth unless the tree is fertilized or the location
  ## ignores seasons (Tree.IsInSeason, Tree.cs:802-812). Moss, tappers,
  ## green-rain trees and the data-driven seasonal texture swap are omitted.
  tree.shakenToday = false
  if tree.health <= -100.0:
    return                      # destroy.Value = true; caller removes it
  if tree.growthStage < TreeMaxStage:
    let canGrow = season != Winter or tree.fertilized or
                  seedsIgnoreSeasons or winterGrows
    if canGrow:
      if rng.nextBool(TreeGrowthChance) or
         (tree.fertilized and rng.nextBool(TreeFertilizedGrowthChance)):
        inc tree.growthStage
  # Tree.cs:929-939 also rolls a seed spread (0.15) and two offset draws for a
  # grown tree. That placement needs the map and would shift the shared RNG
  # stream, so it is deliberately omitted (documented in the lane report);
  # hasSeed stays whatever the save carried.

proc treeChop*(tree: var TreeState, axeUpgrade: int,
               daysPlayed: int, uniqueId: uint64,
               dailyLuck = 0.0, foragingLevel = 0, luckLevel = 0):
               TreeChopResult =
  ## Tree.performToolAction (Tree.cs:1074-1270) for an axe.
  ##
  ## - stage 0 seed is destroyed by axe/pick/hoe (Tree.cs:1258-1270);
  ## - stage 1-4 sapling is destroyed by axe/pick/hoe/melee (:1244-1257);
  ## - stage >= 5 takes health damage scaled by the axe upgrade level
  ##   (:1180-1204), then falls into a stump and finally disappears.
  ##
  ## The fall debris is the generic wood drop at Tree.cs:521-538:
  ##   wood = 12 + extraWoodCalculator(tile)   (dailyLuck/foraging/luck rolls)
  ##   sap  = 5
  ## using the day-save random CreateRandom(uniqueID, daysPlayed,
  ## x * 7, y * 11) (:514-521). Data/WildTrees per-tree chop items are not
  ## loaded by the port, so only this generic drop is produced.
  result.acted = true
  if tree.growthStage < TreeMaxStage:
    if tree.growthStage >= 1:
      if axeUpgrade <= 0 and tree.growthStage >= 3:
        # Axe swing still chops a sapling; only the health path needs an axe.
        discard
      result.destroyed = true
    else:
      result.destroyed = true
    return
  if tree.tapped:
    result.acted = false
    return
  let damage =
    if axeUpgrade <= 0: 1.0
    else:
      case axeUpgrade
      of 1: 1.25
      of 2: 1.67
      of 3: 2.5
      of 4: 5.0
      else: float(axeUpgrade + 1)
  tree.health -= damage
  if tree.health > 0.0:
    return
  if not tree.stump:
    # First fall: kept as a stump with 5 health (Tree.cs:1466-1475).
    tree.stump = true
    tree.health = 5.0
    result.becameStump = true
    var woodRng = createRandom(
      float64(uniqueId), float64(daysPlayed),
      float64(tree.tileX) * 7.0, float64(tree.tileY) * 11.0)
    var extra = 0
    if woodRng.nextDouble() < dailyLuck:
      inc extra
    if woodRng.nextDouble() < float64(foragingLevel) / 12.5:
      inc extra
    if woodRng.nextDouble() < float64(foragingLevel) / 12.5:
      inc extra
    if woodRng.nextDouble() < float64(luckLevel) / 25.0:
      inc extra
    result.drops.add TerrainDrop(itemId: "388", count: 12 + extra)  # Wood
    result.drops.add TerrainDrop(itemId: "92", count: 5)            # Sap
  else:
    tree.health = -100.0
    result.destroyed = true

proc grassDayUpdate*(grass: var GrassState, rng: var CompatRandom,
                     season: Season, allowWinterGrowth = false) =
  ## Grass.dayUpdate (Grass.cs:316-330): types 1 and 7 grow up to 4 weeds.
  if (grass.grassType == 1 or grass.grassType == 7) and
     (season != Winter or allowWinterGrowth) and grass.numberOfWeeds < 4:
    grass.numberOfWeeds = min(4, grass.numberOfWeeds + int(rng.nextInt(1, 4)))

proc grassCut*(grass: var GrassState, rng: var CompatRandom,
               scytheItemId: string, season: Season): GrassCutResult =
  ## Grass.performToolAction + TryDropItemsOnCut (Grass.cs:365-517) for a
  ## scythe. A golden scythe (53) cuts 2 blades, the iridium scythe (66) 4,
  ## the plain scythe 1; type-6 grass has a 50% chance of resisting.
  result.acted = true
  var blades = 1
  if scytheItemId == "53":
    blades = 2
  elif scytheItemId == "66":
    blades = 4
  if grass.grassType == 6 and rng.nextBool():
    blades = 0
  grass.numberOfWeeds -= blades
  if grass.numberOfWeeds > 0:
    return
  grass.numberOfWeeds = 0
  result.destroyed = true
  if grass.grassType == 1 or grass.grassType == 7:
    # TryDropItemsOnCut hay roll (Grass.cs:488-516): scythe factor 0.5/0.75/1.0
    # by item id, x0.33 in winter. The port has no silo, so the hay is handed
    # to the farmer instead of a silo (documented deviation).
    var chance =
      if scytheItemId == "66": 1.0
      elif scytheItemId == "53": 0.75
      else: 0.5
    if season == Winter:
      chance *= 0.33
    if rng.nextDouble() < chance:
      result.drops.add TerrainDrop(itemId: "178",
                                    count: (if grass.grassType != 7: 1 else: 2))
  else:
    # Wild grass drops use the day-save random at Grass.cs:459-486; the port
    # uses the shared stream it was handed (the caller owns the day seed).
    if rng.nextDouble() < 0.005:
      result.drops.add TerrainDrop(itemId: "114", count: 1)
    elif rng.nextDouble() < 0.01:
      result.drops.add TerrainDrop(itemId: "92", count: 1)
    elif rng.nextDouble() < 0.02:
      result.drops.add TerrainDrop(itemId: "92", count: int(rng.nextInt(2, 4)))

proc bushDayUpdate*(bush: var BushState, season: Season, dayOfMonth: int) =
  ## Bush.loadSprite's bloom state (Bush.cs:270-295): size-3 bushes show
  ## berries in season (spring 15..18, fall 8..11).
  if bush.size != 3:
    return
  var bloom = false
  if season == Spring and dayOfMonth > 14 and dayOfMonth < 19:
    bloom = true
  elif season == Fall and dayOfMonth > 7 and dayOfMonth < 12:
    bloom = true
  bush.tileSheetOffset = if bloom: 1 else: 0

proc bushChop*(bush: var BushState, axeUpgrade: int): TreeChopResult =
  ## Bush.performToolAction (Bush.cs:538-632): on the Farm only size 3 is
  ## destroyable, and it needs an axe. It drops tea leaves (251).
  if bush.size != 3 or axeUpgrade < 1:
    return
  result.acted = true
  bush.health -= 1
  if bush.health <= -1:
    result.destroyed = true
    result.drops.add TerrainDrop(itemId: "251", count: 1)
