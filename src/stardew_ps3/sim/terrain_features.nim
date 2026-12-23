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

import std/tables
import ./[calendar, rng]

type
  TerrainDrop* = object
    itemId*: string
    count*: int

  WildTreeChopItem* = object
    ## One WildTreeChopItemData / WildTreeTapItemData / SeedDrop row
    ## (StardewValley.GameData.WildTrees). Only the fields the port resolves
    ## are typed; conditions are kept as their raw GameStateQuery string.
    id*: string
    itemId*: string
    condition*: string
    season*: int          ## -1 = any
    chance*: float64
    minStack*, maxStack*: int
    minSize*, maxSize*: int   ## 0 = no bound
    forStump*: bool

  WildTreeTapItem* = object
    id*: string
    itemId*: string
    condition*: string
    previousItemIds*: seq[string]
    season*: int
    chance*: float64
    daysUntilReady*: int
    ## QuantityModifier rows on DaysUntilReady (StardewValley.GameData/
    ## QuantityModifier.cs). `condition` is the raw GameStateQuery.
    daysUntilReadyModifiers*: seq[TapDayModifier]

  TapDayModifier* = object
    condition*: string
    modification*: int    ## ModificationType: 0 Add, 1 Subtract, 2 Multiply, 3 Divide, 4 Set
    amount*: float64

  WildTreeData* = object
    ## One Data/WildTrees row (StardewValley.GameData.WildTrees/WildTreeData.cs),
    ## the fields Tree.cs reads. `treeType` is the table key.
    treeType*: string
    seedItemId*: string
    seedPlantable*: bool
    growthChance*: float64
    fertilizedGrowthChance*: float64
    seedSpreadChance*: float64
    seedOnShakeChance*: float64
    seedOnChopChance*: float64
    dropWoodOnChop*: bool
    dropHardwoodOnLumberChop*: bool
    isLeafy*: bool
    isLeafyInWinter*: bool
    isLeafyInFall*: bool
    growsInWinter*: bool
    isStumpDuringWinter*: bool
    growsMoss*: bool
    chopItems*: seq[WildTreeChopItem]
    tapItems*: seq[WildTreeTapItem]
    seedDropItems*: seq[WildTreeChopItem]

  WildTreeTable* = Table[string, WildTreeData]

  TreeState* = object
    tileX*, tileY*: int
    growthStage*: int       ## Tree.growthStage (Tree.cs:94-95): 0 seed .. 5 grown
    treeType*: string       ## Tree.treeType (Tree.cs:97-98), "1" oak by default
    health*: float          ## Tree.health (Tree.cs:100-101), starts at 10
    stump*, tapped*: bool   ## Tree.stump / Tree.tapped (Tree.cs:106-111)
    fertilized*: bool       ## Tree.fertilized: tree fertilizer skips the roll
    hasSeed*: bool          ## Tree.hasSeed (Tree.cs:123-124)
    hasMoss*: bool          ## Tree.hasMoss (Tree.cs:127-128)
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
    datePlanted*: int       ## Bush.datePlanted: age = DaysPlayed - datePlanted
                            ## (Bush.cs:118-126), used by the tea bush bloom.

  FruitTreeState* = object
    ## Typed view of one <FruitTree> terrain feature
    ## (StardewValley.TerrainFeatures.FruitTree). The save layer keeps the
    ## original DOM node, so unknown children (obsolete fields, modData, the
    ## full fruit item payloads) round-trip untouched; this record carries
    ## only the fields the port reads and writes.
    tileX*, tileY*: int
    growthStage*: int       ## growthStage (FruitTree.cs:52-53)
    treeId*: string         ## treeId (FruitTree.cs:59-61), a Data/FruitTrees key
    daysUntilMature*: int   ## daysUntilMature (FruitTree.cs:63-66), 28 at seed
    growthRate*: int        ## growthRate (FruitTree.cs:117-118), default 1
    struckByLightningCountdown*: int  ## FruitTree.cs:75-76
    health*: float          ## health (FruitTree.cs:78-79), starts at 10
    flipped*, stump*, greenHouseTileTree*: bool  ## FruitTree.cs:81-89
    fruit*: seq[string]     ## fruit item ids, max 3 (FruitTree.cs:72-73)

  FruitTreeDayResult* = object
    destroyed*: bool        ## health <= -99: the caller removes the feature
    newFruit*: bool

  FruitTreeChopResult* = object
    acted*: bool
    destroyed*: bool
    becameStump*: bool
    drops*: seq[TerrainDrop]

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
  ## FruitTree constants (FruitTree.cs:34-46).
  FruitTreeMaxStage* = 4
  FruitTreeMaxFruit* = 3
  FruitTreeDaysUntilMaturity* = 28
  ## Data/WildTrees defaults used by Tree.dayUpdate when the entry omits the
  ## field (Tree.cs:912-913: `data?.GrowthChance ?? 0.2f`,
  ## `data?.FertilizedGrowthChance ?? 1f`, `data?.SeedSpreadChance ?? 0.15f`).
  TreeGrowthChance* = 0.2
  TreeFertilizedGrowthChance* = 1.0
  TreeSeedSpreadChance* = 0.15

proc defaultWildTreeData*(treeType = "1"): WildTreeData =
  ## WildTreeData's own field defaults (WildTreeData.cs): the values used when
  ## a tree type has no row or a row omits an optional field.
  WildTreeData(
    treeType: treeType,
    seedPlantable: true,
    growthChance: TreeGrowthChance,
    fertilizedGrowthChance: TreeFertilizedGrowthChance,
    seedSpreadChance: TreeSeedSpreadChance,
    seedOnShakeChance: 0.05,
    seedOnChopChance: 0.75,
    dropWoodOnChop: true,
    dropHardwoodOnLumberChop: true,
    isLeafy: true,
    isLeafyInFall: true)

proc tile*(t: TreeState): tuple[x, y: int] = (t.tileX, t.tileY)
proc tile*(g: GrassState): tuple[x, y: int] = (g.tileX, g.tileY)
proc tile*(t: FruitTreeState): tuple[x, y: int] = (t.tileX, t.tileY)

proc wildTreeData*(trees: WildTreeTable, treeType: string): WildTreeData =
  ## The Data/WildTrees row for a tree type, or WildTreeData's own defaults
  ## (Tree.GetData returns null and every read falls back with `?? default`).
  if trees.hasKey(treeType):
    trees[treeType]
  else:
    defaultWildTreeData(treeType)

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
                    winterGrows = false, farmTrees = false,
                    canSpread: proc(x, y: int): bool = nil,
                    onSpread: proc(x, y: int, treeType: string) = nil,
                    growsMoss = false, isRaining = false,
                    data: WildTreeData = WildTreeData()) =
  ## Tree.dayUpdate (Tree.cs:869-995), growth/stump/spread/seed/moss core.
  ##
  ## `data` is the tree type's Data/WildTrees row; an empty record falls back
  ## to defaultWildTreeData, so every field keeps WildTreeData's own default
  ## exactly as vanilla's `data?.X ?? default`.
  ##
  ## Winter blocks growth unless the tree is fertilized, the location ignores
  ## seasons, or the tree type grows in winter (Tree.IsInSeason, Tree.cs:791,
  ## :912-924). `canSpread` enables the Farm seed spread (:929-939): one
  ## NextBool(SeedSpreadChance) draw and, on success, two Next(-3,4) draws for
  ## the target tile. Without the predicate no draws are consumed, so host
  ## fixtures keep their sequence. `hasSeed` is re-rolled every morning for a
  ## grown tree (:945), and moss follows :981-995 (GrowsMoss from the data row).
  let d = if data.treeType.len > 0: data else: defaultWildTreeData(tree.treeType)
  tree.shakenToday = false
  if tree.health <= -100.0:
    return                      # destroy.Value = true; caller removes it
  if tree.growthStage < TreeMaxStage:
    let canGrow = season != Winter or tree.fertilized or
                  seedsIgnoreSeasons or winterGrows or d.growsInWinter
    if canGrow:
      if rng.nextBool(d.growthChance) or
         (tree.fertilized and rng.nextBool(d.fertilizedGrowthChance)):
        inc tree.growthStage
  # Tree.cs:919-927: the mushroom tree is a stump all winter and regrows on
  # the first spring day.
  if season == Winter and d.isStumpDuringWinter and not seedsIgnoreSeasons:
    tree.stump = true
  elif d.isStumpDuringWinter and tree.stump:
    tree.stump = false
    tree.health = 10.0
  # Tree.cs:929-939: only on the Farm, only a grown non-stump tree.
  if tree.growthStage >= TreeMaxStage and not tree.stump and farmTrees and
     not canSpread.isNil and rng.nextBool(d.seedSpreadChance):
    let targetX = tree.tileX + int(rng.nextInt(-3, 4))
    let targetY = tree.tileY + int(rng.nextInt(-3, 4))
    if canSpread(targetX, targetY) and not onSpread.isNil:
      onSpread(targetX, targetY, tree.treeType)
  # Tree.cs:945: hasSeed for a grown tree, one draw every morning.
  tree.hasSeed = d.seedItemId.len > 0 and tree.isGrown and
                 rng.nextBool(d.seedOnShakeChance)
  # Tree.cs:945-995 moss. Winter (outside a Greenhouse) and stumps clear it.
  if not seedsIgnoreSeasons and (season == Winter or tree.stump):
    tree.hasMoss = false
    return
  var chance = if isRaining: 0.2 else: 0.1
  if season == Summer and not isRaining:
    chance = 0.033
  if (growsMoss or d.growsMoss) and tree.growthStage >= 14 and not tree.stump and
     rng.nextBool(chance):
    tree.hasMoss = true

proc resolveChopItems(data: WildTreeData, rng: var CompatRandom,
                      size: int, forStump: bool,
                      season: Season): seq[TerrainDrop] =
  ## Tree.TryGetDrop over WildTreeData.ChopItems (Tree.cs:548-570,
  ## :1473-1485, :1555-1585): skip rows for the wrong stump/size/season, roll
  ## Chance, then a stack in [MinStack, MaxStack] (MaxStack <= 0 keeps MinStack).
  for item in data.chopItems:
    if item.forStump != forStump:
      continue
    if item.season >= 0 and item.season != ord(season):
      continue
    if item.minSize > 0 and size < item.minSize:
      continue
    if item.maxSize > 0 and size > item.maxSize:
      continue
    if not rng.nextBool(item.chance):
      continue
    var count = item.minStack
    if item.maxStack >= item.minStack and item.maxStack > 0:
      count = int(rng.nextInt(int32(item.minStack), int32(item.maxStack + 1)))
    if count > 0:
      result.add TerrainDrop(itemId: item.itemId, count: count)

proc treeChop*(tree: var TreeState, axeUpgrade: int,
               daysPlayed: int, uniqueId: uint64,
               dailyLuck = 0.0, foragingLevel = 0, luckLevel = 0,
               forester = false, lumberjack = false,
               data: WildTreeData = WildTreeData(),
               season: Season = Spring):
               TreeChopResult =
  ## Tree.performToolAction (Tree.cs:1074-1270) for an axe.
  ##
  ## - stage 0 seed is destroyed by axe/pick/hoe (Tree.cs:1258-1270);
  ## - stage 1-4 sapling is destroyed by axe/pick/hoe/melee (:1244-1257);
  ## - stage >= 5 takes health damage scaled by the axe upgrade level
  ##   (:1180-1204), then falls into a stump and finally disappears.
  ##
  ## The fall debris is Tree.cs:514-585:
  ##   wood = 12 + extraWoodCalculator(tile)   (dailyLuck/foraging/luck rolls)
  ##   sap  = 5
  ##   hardwood = Lumberjack (14) NextBool chain
  ## using the day-save random CreateRandom(uniqueID, daysPlayed, x*7, y*11).
  ## Forester (12) multiplies wood by 1.25. The stump yields 5 + extra wood
  ## (:1560-1580). `data` adds the Data/WildTrees ChopItems and honors
  ## DropWoodOnChop / DropHardwoodOnLumberChop; the default record reproduces
  ## the old hardcoded behavior.
  let d = if data.treeType.len > 0: data else: defaultWildTreeData(tree.treeType)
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
    var wood = 12 + extra
    if forester:
      wood = int(1.25 * float64(wood))   # Tree.cs:528
    if d.dropWoodOnChop:
      result.drops.add TerrainDrop(itemId: "388", count: wood)
      result.drops.add TerrainDrop(itemId: "92", count: 5)      # Sap
    var hardwood = 0
    if lumberjack and d.dropHardwoodOnLumberChop:
      while woodRng.nextBool():
        inc hardwood                 # Tree.cs:543
    for drop in resolveChopItems(d, woodRng, tree.growthStage, false, season):
      if drop.itemId == "709":
        hardwood += drop.count
      else:
        result.drops.add drop
    if hardwood > 0:
      hardwood += int(float64(hardwood) * 0.25 + 0.9)  # Tree.cs:568-571
      result.drops.add TerrainDrop(itemId: "709", count: hardwood)
    # Tree.cs:577-585: a seed drops with SeedOnChopChance for a forager.
    if foragingLevel >= 1 and d.seedItemId.len > 0 and
       woodRng.nextDouble() < d.seedOnChopChance:
      result.drops.add TerrainDrop(itemId: d.seedItemId,
                                   count: int(woodRng.nextInt(1, 3)))
  else:
    tree.health = -100.0
    result.destroyed = true
    # Stump debris (Tree.cs:1560-1580): (5 + extra) wood, Forester x1.25.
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
    var wood = 5 + extra
    if forester:
      wood = int(1.25 * float64(wood))
    if d.dropWoodOnChop:
      result.drops.add TerrainDrop(itemId: "388", count: wood)
    for drop in resolveChopItems(d, woodRng, tree.growthStage, true, season):
      result.drops.add drop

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

proc bushInBloom*(bush: BushState, season: Season, dayOfMonth: int,
                  daysPlayed = -1, sheltered = false): bool =
  ## Bush.inBloom (Bush.cs:230-267). A tea bush (size 3) needs age >= 20 and
  ## day >= 22; without a known daysPlayed the age check is treated as met and
  ## the caller gets the day/season gate only (documented).
  case bush.size
  of 4:
    bush.tileSheetOffset == 1
  of 3:
    let oldEnough = daysPlayed < 0 or daysPlayed - bush.datePlanted >= 20
    oldEnough and dayOfMonth >= 22 and (season != Winter or sheltered)
  else:
    (season == Spring and dayOfMonth > 14 and dayOfMonth < 19) or
      (season == Fall and dayOfMonth > 7 and dayOfMonth < 12)

proc bushDayUpdate*(bush: var BushState, season: Season, dayOfMonth: int,
                    daysPlayed = -1, sheltered = false) =
  ## Bush.loadSprite's bloom state (Bush.cs:270-295) for the berry sprite:
  ## spring 15..18, fall 8..11. The tea bush (size 3) sprite is handled by
  ## bushInBloom in the harvest path, not here.
  if bush.size != 3:
    return
  var bloom = false
  if season == Spring and dayOfMonth > 14 and dayOfMonth < 19:
    bloom = true
  elif season == Fall and dayOfMonth > 7 and dayOfMonth < 12:
    bloom = true
  bush.tileSheetOffset = if bloom: 1 else: 0

proc bushShakeItem*(bush: BushState, season: Season): string =
  ## Bush.GetShakeOffItem (Bush.cs:462-476).
  case bush.size
  of 3: "815"
  of 4: "73"
  else:
    case season
    of Spring: "296"
    of Fall: "410"
    else: ""

proc bushShake*(bush: var BushState, rng: var CompatRandom, season: Season,
                dayOfMonth, daysPlayed, foragingLevel: int,
                uniqueId: uint64, botanist = false,
                sheltered = false): seq[TerrainDrop] =
  ## Bush.shake (Bush.cs:403-460): only a ready bush in bloom gives items.
  ## Quantity for ordinary berry bushes is a per-tile
  ## CreateRandom(x, y*5000, uniqueID, daysPlayed).Next(1,2) + Foraging/4; each
  ## item consumes one Next(1,4) for its debris direction, and Botanist (16)
  ## forces iridium quality (only the count matters to TerrainDrop).
  if (bush.tileSheetOffset != 1 and bush.size != 3) or
     not bush.bushInBloom(season, dayOfMonth, daysPlayed, sheltered):
    return
  let itemId = bush.bushShakeItem(season)
  if itemId.len == 0:
    return
  bush.tileSheetOffset = 0
  if bush.size == 3 or bush.size == 4:
    result.add TerrainDrop(itemId: itemId, count: 1)
    return
  var quantityRng = createRandom(float64(bush.tileX),
                                 float64(bush.tileY) * 5000.0,
                                 float64(uniqueId), float64(daysPlayed))
  let total = int(quantityRng.nextInt(1, 2)) + foragingLevel div 4
  for _ in 0 ..< total:
    discard rng.nextInt(1, 4)   # debris direction draw (Game1.random)
    result.add TerrainDrop(itemId: itemId, count: 1)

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

# --- fruit trees -----------------------------------------------------------
# StardewValley.TerrainFeatures.FruitTree (1.6.15): growth is day-count driven
# (daysUntilMature), fruit is added in season and dropped by shake/axe, and an
# axe fells the tree to a stump before removing it.

proc fruitTreeBlocks*(t: FruitTreeState): bool =
  ## FruitTree.isPassable (FruitTree.cs:438-441): only a tree at health
  ## <= -99 (already gone) is walkable; every stage blocks.
  t.health > -99.0

proc fruitTreeIsGrown*(t: FruitTreeState): bool =
  t.growthStage >= FruitTreeMaxStage

proc fruitTreeStageToDays*(growthStage: int): int =
  ## FruitTree.GrowthStageToDaysUntilMature (FruitTree.cs:576-590).
  case min(growthStage, FruitTreeMaxStage)
  of 4: 0
  of 3: 7
  of 2: 14
  of 1: 21
  else: 28

proc fruitTreeDaysToStage*(daysUntilMature: int): int =
  ## FruitTree.DaysUntilMatureToGrowthStage (FruitTree.cs:594-604).
  for stage in countdown(FruitTreeMaxStage, 0):
    if daysUntilMature <= fruitTreeStageToDays(stage):
      return stage
  0

proc fruitTreeQuality*(t: FruitTreeState): int =
  ## FruitTree.GetQuality (FruitTree.cs:346-359).
  if t.struckByLightningCountdown > 0 or t.daysUntilMature >= 0:
    return 0
  case t.daysUntilMature div -112
  of 0: 0
  of 1: 1
  of 2: 2
  else: 4

proc fruitTreeDayUpdate*(t: var FruitTreeState, rng: var CompatRandom,
                         inSeason: bool, winterHere: bool,
                         growthBlocked: bool,
                         fruitItemId = ""): FruitTreeDayResult =
  ## FruitTree.dayUpdate (FruitTree.cs:530-572) plus TryAddFruit
  ## (:607-626) for the fields the port models.
  ##
  ## - health <= -99 destroys the feature (:533-536);
  ## - a positive lightning countdown decrements and clears the fruit at zero
  ##   (:537-544);
  ## - a tree that is not growth-blocked (or is already mature) loses
  ##   growthRate days of maturity, clamped at 28 (:545-558);
  ## - a stump never bears fruit (:564-571), otherwise one fruit is added when
  ##   the tree is mature, in season (or struck and not winter), has room and
  ##   the Data/FruitTrees chance roll passes.
  if t.health <= -99.0:
    result.destroyed = true
    return
  if t.struckByLightningCountdown > 0:
    dec t.struckByLightningCountdown
    if t.struckByLightningCountdown <= 0:
      t.fruit.setLen(0)
  if not growthBlocked or t.daysUntilMature <= 0:
    if t.daysUntilMature > FruitTreeDaysUntilMaturity:
      t.daysUntilMature = FruitTreeDaysUntilMaturity
    t.daysUntilMature -= max(1, t.growthRate)
    t.growthStage = fruitTreeDaysToStage(t.daysUntilMature)
  if t.stump:
    t.fruit.setLen(0)
  elif t.fruitTreeIsGrown and t.fruit.len < FruitTreeMaxFruit and
       (inSeason or (t.struckByLightningCountdown > 0 and not winterHere)) and
       fruitItemId.len > 0 and rng.nextBool(1.0):
    # Default Data/FruitTrees rows have Chance 1: RandomExtensions.NextBool
    # short-circuits at chance >= 1 and consumes no draw (crops.vanillaNextBool).
    t.fruit.add fruitItemId
    result.newFruit = true

proc fruitTreeShake*(t: var FruitTreeState): seq[TerrainDrop] =
  ## FruitTree.performUseAction -> shake (FruitTree.cs:222-231, :361-421):
  ## only a stage>=3, non-stump tree shakes, and every fruit drops. A tree
  ## under a lightning countdown drops rot (382) instead of its fruit
  ## (:400-415). The leaf/shake animation draws are visual-only and skipped.
  if t.growthStage < 3 or t.stump:
    return
  for id in t.fruit:
    if t.struckByLightningCountdown > 0:
      result.add TerrainDrop(itemId: "382", count: 1)
    else:
      result.add TerrainDrop(itemId: id, count: 1)
  t.fruit.setLen(0)

proc fruitTreeChop*(t: var FruitTreeState, axeUpgrade: int,
                    season: Season): FruitTreeChopResult =
  ## FruitTree.performToolAction for an axe (FruitTree.cs:708-958).
  ##
  ## - stage >= 4: an axe first drops every fruit (:729-767), then damages
  ##   health by the axe table (:785-795); the first break turns the tree into
  ##   a 5-health stump (:803-818), the second removes it with sap and one
  ##   sapling of its treeId (:820-850);
  ## - stage 3 sapling: any axe fells it (:853-911);
  ## - stage 1-2: an axe/pick/hoe removes it (:913-937);
  ## - stage 0 seed: an axe/pick/hoe removes it (:939-955).
  result.acted = true
  if t.health <= -99.0:
    result.acted = false
    return
  if t.growthStage >= FruitTreeMaxStage:
    if t.fruit.len > 0:
      for id in t.fruit:
        if t.struckByLightningCountdown > 0:
          result.drops.add TerrainDrop(itemId: "382", count: 1)
        else:
          result.drops.add TerrainDrop(itemId: id, count: 1)
      t.fruit.setLen(0)
    let damage =
      case axeUpgrade
      of 0: 1.0
      of 1: 1.25
      of 2: 1.67
      of 3: 2.5
      of 4: 5.0
      else: float(axeUpgrade + 1)
    t.health -= damage
    if t.health > 0.0:
      return
    if not t.stump:
      t.stump = true
      t.health = 5.0
      result.becameStump = true
    else:
      t.health = -100.0
      result.destroyed = true
      result.drops.add TerrainDrop(itemId: "92", count: 1)   # Sap
      if t.treeId.len > 0:
        result.drops.add TerrainDrop(itemId: t.treeId, count: 1)
  elif t.growthStage >= 3:
    t.health -= 1.0
    if t.health <= 0.0:
      result.destroyed = true
      if t.treeId.len > 0:
        result.drops.add TerrainDrop(itemId: t.treeId, count: 1)
  else:
    result.destroyed = true
    if t.treeId.len > 0:
      result.drops.add TerrainDrop(itemId: t.treeId, count: 1)
