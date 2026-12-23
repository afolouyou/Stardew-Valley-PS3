## Crop and HoeDirt state matching the save format and Crop.newDay ordering.

import std/[math, options, sets, strutils, tables]
import ../content/data
import ./[calendar, forage, items, rng, tappers, terrain_features]

type
  CropState* = object
    uid*: int
    phaseDays*: seq[int]
    ## Crop's pristine DaysInPhase + 99999. HoeDirt.applySpeedIncreases resets
    ## from this before applying fertilizer/paddy boosts, so applying a second
    ## fertilizer can never double-reduce the phases (HoeDirt.cs:618-663).
    basePhaseDays*: seq[int]
    rowInSpriteSheet*: int
    phaseToShow*: int
    currentPhase*: int
    harvestItemId*: string
    dayOfCurrentPhase*: int
    fullyGrown*: bool
    raisedSeeds*: bool
    programColored*: bool
    dead*: bool
    forageCrop*: bool
    seedIndex*: string
    overrideTexturePath*: string
    whichForageCrop*: string
    replaceWithObjectOnFullGrown*: string
    regrowDays*: int
    needsWatering*: bool
    ## CropData.IsPaddyCrop / HarvestMethod resolved from the seed id
    ## (Data/Crops). A paddy crop planted within three tiles of water is
    ## watered automatically and grows 25% faster (HoeDirt.cs:76, :879-921,
    ## :624-643). HarvestMethod 1 is Scythe (Crop.cs:381-384, :604-647).
    isPaddyCrop*: bool
    harvestMethod*: int
    ## CropData.Seasons resolved from the seed id (Data/Crops, via
    ## hydrateCrops/plantCrop). Empty means "unknown/unhydrated" and the
    ## season-death path skips it so hand-built fixtures keep their crop.
    seasons*: set[Season]
    flip*: bool
    tintColor*: string

  HoeDirtState* = object
    uid*: int
    tileX*: int
    tileY*: int
    state*: int            ## 0 dry, 1 watered, 2 invisible
    fertilizer*: string
    crop*: Option[CropState]
    ## HoeDirt.nearWaterForPaddy cache (HoeDirt.cs:156, :890-921): -1 unknown,
    ## 0 no water nearby, 1 water within the 3-tile square. `paddyChecked`
    ## distinguishes the object default (0) from a real "checked, no water".
    nearWaterForPaddy*: int
    paddyChecked*: bool

  PlaceableKind* = enum
    ## Discriminator for MapObjectState. The default 0 keeps every litter
    ## fixture (weeds/twigs/stones) valid without a constructor change.
    pkLitter = 0
    pkSprinkler
    pkTorch
    pkFence
    pkGate

  MapObjectState* = object
    ## One object placed on the Farm (`GameLocation.objects` in vanilla).
    ## Litter (weeds, twigs, breakable stones) and the simple placeables the
    ## placement lane types (sprinklers, torches, fences, gates) live here.
    ## Chests, machines and forage keep their own typed views / DOM nodes.
    tileX*: int
    tileY*: int
    itemId*: string        ## <itemId>: "676", "343", "294", "599", "325", ...
    spriteIndex*: string   ## <parentSheetIndex>, used for drawing
    name*: string          ## internal Name: "Weeds", "Twig", "Stone", "Gate"
    category*: int         ## <category>; litter is -999
    health*: int           ## Object.minutesUntilReady
    flipped*: bool
    ## Placement fields (Object.cs:6194-7065, Fence.cs:14-136,
    ## Torch.cs:11-119). Litter leaves them at their defaults.
    kind*: PlaceableKind
    price*: int            ## Object.price, persisted for newly placed objects
    bigCraftable*: bool    ## (BC) torches (278) are big craftables
    isOn*: bool            ## Torch.isOn
    gateOpen*: bool        ## Fence.gatePosition != 0 (open = 88)
    fenceHealth*: float    ## Fence.health, separate from Object.minutesUntilReady
    fenceMaxHealth*: float

  FarmState* = object
    terrain*: seq[HoeDirtState]
    ## Paths-layer litter. Loaded from the Farm <objects> node when present;
    ## a brand-new location spawns them through sim/resources.spawnPathsLitter
    ## (GameLocation(string,string) -> loadObjects, GameLocation.cs:1565).
    objects*: seq[MapObjectState]
    ## Set as soon as the Farm location is loaded from XML. Vanilla only runs
    ## loadObjects() from the map constructor, never from XML deserialization,
    ## so a save that already has a Farm node must not re-spawn litter.
    objectsLoaded*: bool
    ## Farm.grandpaScore (Farm.cs:90-91): despite the name the save stores the
    ## *candle count* (1..4) written by Event.GrandpaCandles
    ## (Event.cs:3212-3213), not the raw 21-point Utility.getGrandpaScore.
    grandpaScore*: int
    ## Farm.hasSeenGrandpaNote (Farm.cs:106): the shrine interaction shows the
    ## note letter once and records mail "hasSeenGrandpaNote".
    hasSeenGrandpaNote*: bool
    ## Tiles carrying a terrain feature the port does not simulate yet (trees,
    ## grass, flooring). Vanilla's spawnWeedsAndStones refuses to place
    ## overnight debris on any terrainFeatures tile, and the port only types
    ## HoeDirt, so this save-derived set keeps weeds from growing through a
    ## tree that renders/collides elsewhere. Populated by the save loader;
    ## HoeDirt tiles live in `terrain` instead.
    otherTerrainTiles*: HashSet[(int, int)]
    ## Non-litter <objects> tiles (chests, machines, forage). Vanilla removes
    ## most of these when overnight weeds spawn on their tile; without an
    ## object-drop model the port skips those tiles rather than delete an
    ## object it cannot represent.
    otherObjectTiles*: HashSet[(int, int)]
    ## Typed terrain features besides HoeDirt (Tree/Grass/Bush) and seasonal
    ## forage objects. Trees/grass/bushes come from the save and are written
    ## back; forage is runtime-only (see sim/forage.nim).
    trees*: seq[TreeState]
    grasses*: seq[GrassState]
    bushes*: seq[BushState]
    fruitTrees*: seq[FruitTreeState]
    forage*: seq[ForageState]
    ## Data/WildTrees rows for this farm's tree types. Runtime data loaded by
    ## the host; empty falls back to WildTreeData's defaults.
    wildTrees*: WildTreeTable
    ## Tappers on tree tiles, the typed view of their Object heldObject/
    ## minutesUntilReady fields (sim/tappers).
    tappers*: seq[TapperState]
    ## GameLocation.SeedsIgnoreSeasonsHere (HoeDirt.cs:558, Crop.cs:355-365):
    ## the Greenhouse/sunroom sets this, so planting and seasonal death skip
    ## the season check. The Farm outdoors keeps false.
    seedsIgnoreSeasons*: bool
    ## Farm.ShouldSpawnForestFarmForage / map property gate (Farm.cs:465).
    spawnsForage*: bool
    ## Data/Locations forage rows and counters for this location
    ## (GameLocation.spawnObjects, GameLocation.cs:15162-15225).
    forageSettings*: LocationForageSettings
    ## Farm.DayUpdate gates the host resolves from the loaded Farm map:
    ## ShouldSpawnBeachFarmForage (Farm.cs:380, :1683-1690), the
    ## SpawnMountainFarmOreRect property (Farm.cs:1658-1665), the running
    ## beachFarmSpawns stat (Farm.cs:397) and the Meadowlands grass check
    ## (GameLocation.cs:2064-2067). All runtime-only.
    spawnsBeachForage*: bool
    mountainOreRect*: tuple[x, y, width, height: int]
    beachFarmSpawns*: int
    meadowlandsFarm*: bool

  HarvestResult* = object
    items*: seq[ItemStack]
    regrew*: bool
    removed*: bool

const
  DirtDry* = 0
  DirtWatered* = 1
  DirtInvisible* = 2
  FinalPhaseLength* = 99999

proc finalPhase*(crop: CropState): int =
  max(0, crop.phaseDays.len - 1)

proc isFullyGrown*(crop: CropState): bool =
  crop.phaseDays.len > 0 and crop.currentPhase >= crop.finalPhase

proc canHarvest*(crop: CropState): bool =
  ## Crop.harvest's outer condition.
  crop.phaseDays.len > 0 and
    crop.currentPhase >= crop.finalPhase and
    (not crop.fullyGrown or crop.dayOfCurrentPhase <= 0)

proc isWildSeedCrop*(crop: CropState): bool =
  ## Crop.isWildSeedCrop (Crop.cs:995-1002): row 23 of the default crop sheet
  ## with no override texture (wild seeds). These survive seasonal death in
  ## the winter removal pass.
  crop.overrideTexturePath.len == 0 and crop.rowInSpriteSheet == 23

proc hasPaddyCrop*(dirt: HoeDirtState): bool =
  ## HoeDirt.hasPaddyCrop (HoeDirt.cs:879-886).
  dirt.crop.isSome and dirt.crop.get.isPaddyCrop

proc paddyWaterCheck*(dirt: var HoeDirtState,
                      isWater: proc(x, y: int): bool,
                      forceUpdate = false): bool =
  ## HoeDirt.paddyWaterCheck (HoeDirt.cs:890-921): a paddy crop is watered
  ## automatically when any tile in the 3-tile square around the dirt is a
  ## water tile. The result is cached in nearWaterForPaddy. The IndoorPot
  ## short-circuit is skipped because the port has no IndoorPot object type.
  if not forceUpdate and dirt.paddyChecked:
    return dirt.nearWaterForPaddy == 1
  if not dirt.hasPaddyCrop:
    dirt.nearWaterForPaddy = 0
    dirt.paddyChecked = true
    return false
  const radius = 3
  for i in -radius .. radius:
    for j in -radius .. radius:
      if isWater(dirt.tileX + i, dirt.tileY + j):
        dirt.nearWaterForPaddy = 1
        dirt.paddyChecked = true
        return true
  dirt.nearWaterForPaddy = 0
  dirt.paddyChecked = true
  false

proc advanceDay*(crop: var CropState, watered: bool, season: Season,
                 outdoors = true, seedsIgnoreSeasons = false) =
  ## Crop.newDay(), minus giant crops, wild-seed drops and the harvestable
  ## notice, which need location/object context. `season` and `outdoors` drive
  ## the leading seasonal-death gate (Crop.cs:835-839): an outdoor crop that is
  ## already dead or out of season is killed and stops growing that day.
  ## IsInSeason returns true for a Greenhouse/sunroom (Crop.cs:355-365).
  if crop.dead or crop.phaseDays.len == 0:
    return
  if outdoors and not seedsIgnoreSeasons and crop.seasons.len > 0 and
     season notin crop.seasons:
    # Crop.Kill (Crop.cs:824-828).
    crop.dead = true
    crop.raisedSeeds = false
    return
  if crop.needsWatering and not watered:
    return

  let phaseLen = crop.phaseDays[min(crop.currentPhase, crop.phaseDays.high)]
  if not crop.fullyGrown:
    crop.dayOfCurrentPhase = min(crop.dayOfCurrentPhase + 1, phaseLen)
  else:
    dec crop.dayOfCurrentPhase

  if crop.dayOfCurrentPhase >= phaseLen and
     crop.currentPhase < crop.phaseDays.high:
    inc crop.currentPhase
    crop.dayOfCurrentPhase = 0

  while crop.currentPhase < crop.phaseDays.high and
        crop.phaseDays[crop.currentPhase] <= 0:
    inc crop.currentPhase

proc fertilizerWaterRetentionChance*(fertilizer: string): float64 =
  ## HoeDirt.GetFertilizerWaterRetentionChance (HoeDirt.cs:1103-1121). The
  ## deluxe retaining soil's 1.0 is important: RandomExtensions.NextBool
  ## short-circuits and consumes NO draw when chance >= 1 (RandomExtensions.cs
  ## NextBool), unlike the port's generic nextBool.
  case fertilizer
  of "370", "(O)370": 0.33
  of "371", "(O)371": 0.66
  of "920", "(O)920": 1.0
  else: 0.0

proc vanillaNextBool(rng: var CompatRandom, chance: float64): bool =
  ## RandomExtensions.NextBool(double chance): chance >= 1 returns true without
  ## touching the stream. Every smaller chance consumes exactly one NextDouble.
  if chance >= 1.0:
    return true
  rng.nextDouble() < chance

proc dayUpdate*(dirt: var HoeDirtState, rng: var CompatRandom, season: Season,
                outdoors = true, seedsIgnoreSeasons = false,
                isWater: proc(x, y: int): bool = nil) =
  ## HoeDirt.dayUpdate for ordinary soil (HoeDirt.cs:923-950):
  ##   0. paddy crops near water are watered automatically and then skip the
  ##      water-retention roll entirely (HoeDirt.cs:924-933);
  ##   1. crop.newDay(state) — seasonal death, then growth if watered or the
  ##      crop does not need water;
  ##   2. winter cleanup: an outdoor, non-wild crop that is out of season is
  ##      destroyed (dirt stays);
  ##   3. water retention: one NextBool(fertilizer chance) draw, including for
  ##      dirt without a crop. Deluxe retaining soil (920) short-circuits and
  ##      consumes no draw. `isWater` is the map predicate; a nil predicate
  ##      keeps the pre-paddy behavior for host fixtures.
  var paddyActive = false
  if not isWater.isNil and dirt.hasPaddyCrop:
    paddyActive = dirt.paddyWaterCheck(isWater, forceUpdate = true)
    if paddyActive and dirt.state == DirtDry:
      dirt.state = DirtWatered
  if dirt.crop.isSome:
    var crop = dirt.crop.get
    crop.advanceDay(dirt.state == DirtWatered, season, outdoors,
                    seedsIgnoreSeasons)
    dirt.crop = some(crop)
    if outdoors and not seedsIgnoreSeasons and season == Winter and
       dirt.crop.isSome:
      let grown = dirt.crop.get
      # Empty seasons means the crop data was never hydrated (hand-built
      # fixture); keep the crop instead of deleting what we cannot classify.
      if not grown.isWildSeedCrop and grown.seasons.len > 0 and
         season notin grown.seasons:
        dirt.crop = none(CropState)
  if paddyActive:
    return
  if not vanillaNextBool(rng, fertilizerWaterRetentionChance(dirt.fertilizer)):
    dirt.state = DirtDry

proc updateDay*(farm: var FarmState, rng: var CompatRandom, season: Season,
                outdoors = true, dayOfMonth = 0, daysPlayed = -1,
                isWater: proc(x, y: int): bool = nil,
                treeCanSpread: proc(x, y: int): bool = nil,
                onTreeSpread: proc(x, y: int, treeType: string) = nil,
                timeOfDay = 600, uniqueIdForGame: uint64 = 0,
                fruitTreeInSeason: proc(t: FruitTreeState): bool = nil,
                fruitTreeGrowthBlocked: proc(t: FruitTreeState): bool = nil,
                fruitTreeItem: proc(t: FruitTreeState): string = nil) =
  ## Farm.DayUpdate's terrain pass. Runs before the day's litter respawn and
  ## before the outdoor rain watering, matching Game1.cs's DayUpdate ordering.
  ## Trees/grass/bushes follow the HoeDirt loop (GameLocation.DayUpdate walks
  ## every terrain feature, GameLocation.cs:5065-5140). `isWater` enables the
  ## paddy auto-water check; `treeCanSpread`/`onTreeSpread` enable Tree's seed
  ## spread (Tree.cs:929-939) without this pure module needing the map.
  ##
  ## Trees read their Data/WildTrees row from farm.wildTrees (growth, winter
  ## stump, spread, seed, moss: Tree.cs:892-995) and a tapped tree refills an
  ## empty tapper (Tree.cs:900-910, sim/tappers).
  for dirt in farm.terrain.mitems:
    dirt.dayUpdate(rng, season, outdoors, farm.seedsIgnoreSeasons, isWater)
  for tree in farm.trees.mitems:
    let treeData = farm.wildTrees.wildTreeData(tree.treeType)
    tree.treeDayUpdate(rng, season, farm.seedsIgnoreSeasons,
                       farmTrees = outdoors,
                       canSpread = treeCanSpread,
                       onSpread = onTreeSpread,
                       data = treeData)
    if tree.tapped:
      for tap in farm.tappers.mitems:
        if tap.tileX == tree.tileX and tap.tileY == tree.tileY:
          tap.startTapper(treeData, season, dayOfMonth, max(daysPlayed, 0),
                          uniqueIdForGame, timeOfDay)
  for grass in farm.grasses.mitems:
    grass.grassDayUpdate(rng, season)
  for bush in farm.bushes.mitems:
    bush.bushDayUpdate(season, dayOfMonth, daysPlayed,
                       sheltered = not outdoors)
  # Fruit trees are terrain features too (GameLocation.DayUpdate walks the
  # whole dictionary, GameLocation.cs:5065-5140). The optional callbacks
  # supply the map/content answers the leaf module cannot know; without them
  # the tree still matures and its lightning countdown still runs.
  var fruitIndex = 0
  while fruitIndex < farm.fruitTrees.len:
    var tree = farm.fruitTrees[fruitIndex]
    let inSeason = if fruitTreeInSeason.isNil: true
                   else: fruitTreeInSeason(tree)
    let winterHere = season == Winter and not farm.seedsIgnoreSeasons
    let blocked = if fruitTreeGrowthBlocked.isNil: false
                  else: fruitTreeGrowthBlocked(tree)
    let item = if fruitTreeItem.isNil: "" else: fruitTreeItem(tree)
    let day = tree.fruitTreeDayUpdate(rng, inSeason, winterHere, blocked, item)
    if day.destroyed:
      farm.fruitTrees.delete(fruitIndex)
    else:
      farm.fruitTrees[fruitIndex] = tree
      inc fruitIndex

# --- fertilizer -----------------------------------------------------------

type
  FertilizerApplyStatus* = enum
    ## HoeDirt.CheckApplyFertilizerRules (HoeDirt.cs:1066-1083).
    fasOkay
    fasHasAnotherFertilizer
    fasHasThisFertilizer
    fasCropAlreadySprouted

proc sameItemId*(a, b: string): bool =
  ## The save stores either "465" or "(O)465"; vanilla qualifies both sides
  ## before comparing (HoeDirt.cs:1070-1077).
  proc bare(id: string): string =
    if id.startsWith("(O)"): id[3 .. ^1] else: id
  bare(a) == bare(b)

proc checkApplyFertilizerRules*(dirt: HoeDirtState,
                                fertilizerId: string): FertilizerApplyStatus =
  if dirt.fertilizer.len > 0:
    if not sameItemId(fertilizerId, dirt.fertilizer):
      return fasHasAnotherFertilizer
    return fasHasThisFertilizer
  if dirt.crop.isSome and dirt.crop.get.currentPhase != 0 and
     (sameItemId(fertilizerId, "368") or sameItemId(fertilizerId, "369")):
    # Basic and quality fertilizer cannot be applied after the first phase.
    return fasCropAlreadySprouted
  fasOkay

proc canApplyFertilizer*(dirt: HoeDirtState, fertilizerId: string): bool =
  dirt.checkApplyFertilizerRules(fertilizerId) == fasOkay

proc fertilizerSpeedBoost*(fertilizer: string): float =
  ## HoeDirt.GetFertilizerSpeedBoost (HoeDirt.cs:1085-1101).
  if sameItemId(fertilizer, "465"): 0.1
  elif sameItemId(fertilizer, "466"): 0.25
  elif sameItemId(fertilizer, "918"): 0.33
  else: 0.0

proc applySpeedIncreases*(dirt: var HoeDirtState, hasAgriculturist = false,
                          paddyWater = false) =
  ## HoeDirt.applySpeedIncreases (HoeDirt.cs:618-663). Resets from the
  ## pristine phase days, then removes ceil(totalDays * boost) days, at most
  ## one pass per phase and at most three passes. A phase stays >= 1 (or the
  ## first phase > 1) and 99999 is never touched.
  if dirt.crop.isNone:
    return
  var crop = dirt.crop.get
  let boost = fertilizerSpeedBoost(dirt.fertilizer)
  if boost == 0.0 and not hasAgriculturist and not paddyWater:
    return
  if crop.basePhaseDays.len == 0:
    return
  crop.phaseDays = crop.basePhaseDays
  var total = 0
  for i in 0 ..< crop.phaseDays.len - 1:
    total += crop.phaseDays[i]
  var multiplier = boost
  if paddyWater:
    multiplier += 0.25
  if hasAgriculturist:
    multiplier += 0.1
  var remaining = int(ceil(float64(total) * float64(multiplier)))
  var passes = 0
  while remaining > 0 and passes < 3:
    for j in 0 ..< crop.phaseDays.len:
      if (j > 0 or crop.phaseDays[j] > 1) and crop.phaseDays[j] != 99999 and
         crop.phaseDays[j] > 0:
        dec crop.phaseDays[j]
        dec remaining
      if remaining <= 0:
        break
    inc passes
  dirt.crop = some(crop)

proc applyFertilizer*(dirt: var HoeDirtState, fertilizerId: string,
                      hasAgriculturist = false,
                      isWater: proc(x, y: int): bool = nil):
                      FertilizerApplyStatus =
  ## HoeDirt.plant(itemId, who, isFertilizer: true) (HoeDirt.cs:536-551).
  result = dirt.checkApplyFertilizerRules(fertilizerId)
  if result != fasOkay:
    return
  dirt.fertilizer = fertilizerId
  var paddy = false
  if not isWater.isNil and dirt.hasPaddyCrop:
    paddy = dirt.paddyWaterCheck(isWater)
  dirt.applySpeedIncreases(hasAgriculturist, paddy)

proc hydrateCrops*(farm: var FarmState, content: ContentData) =
  ## Save XML carries growth state but not CropData fields like regrow days.
  ## Resolve those after the content tables are loaded.
  for dirt in farm.terrain.mitems:
    if dirt.crop.isNone:
      continue
    var crop = dirt.crop.get
    let key =
      if crop.seedIndex.len > 0: crop.seedIndex
      else: ""
    if content.crops.hasKey(key):
      let data = content.crops[key]
      crop.regrowDays = data.regrowDays
      crop.needsWatering = data.needsWatering
      crop.seasons = data.seasons
      crop.isPaddyCrop = data.isPaddyCrop
      crop.harvestMethod = data.harvestMethod
      if crop.harvestItemId.len == 0:
        crop.harvestItemId = data.harvestItemId
      if data.texture.len > 0 and data.texture != "TileSheets\\crops":
        crop.overrideTexturePath = data.texture
    dirt.crop = some(crop)


proc objectIndexAt*(farm: FarmState, x, y: int): int =
  ## Movement's object check goes through this lookup (movement.nim), so an
  ## open gate (Fence.gatePosition 88) is deliberately skipped: vanilla's
  ## Fence.isPassable is true while the gate is open. Explicit interaction and
  ## tool use find gates through sim/placement.gateIndexAt, which ignores the
  ## skip so an open gate can still be closed or removed.
  for i, obj in farm.objects:
    if obj.tileX == x and obj.tileY == y:
      if obj.kind == pkGate and obj.gateOpen:
        continue
      return i
  -1

proc objectAt*(farm: FarmState, x, y: int): Option[MapObjectState] =
  let index = farm.objectIndexAt(x, y)
  if index >= 0:
    some(farm.objects[index])
  else:
    none(MapObjectState)

proc removeObjectAt*(farm: var FarmState, x, y: int): bool =
  let index = farm.objectIndexAt(x, y)
  if index < 0:
    return false
  farm.objects.delete(index)
  true

proc treeIndexAt*(farm: FarmState, x, y: int): int =
  for i, tree in farm.trees:
    if tree.tileX == x and tree.tileY == y:
      return i
  -1

proc grassIndexAt*(farm: FarmState, x, y: int): int =
  for i, grass in farm.grasses:
    if grass.tileX == x and grass.tileY == y:
      return i
  -1

proc bushIndexAt*(farm: FarmState, x, y: int): int =
  for i, bush in farm.bushes:
    if bush.tileX == x and bush.tileY == y:
      return i
  -1

proc fruitTreeIndexAt*(farm: FarmState, x, y: int): int =
  for i, tree in farm.fruitTrees:
    if tree.tileX == x and tree.tileY == y:
      return i
  -1

proc terrainFeatureAt*(farm: FarmState, x, y: int): bool =
  ## Any typed or untyped terrain feature on the tile, for placement checks.
  for dirt in farm.terrain:
    if dirt.tileX == x and dirt.tileY == y: return true
  farm.treeIndexAt(x, y) >= 0 or farm.grassIndexAt(x, y) >= 0 or
    farm.bushIndexAt(x, y) >= 0 or farm.fruitTreeIndexAt(x, y) >= 0 or
    farm.otherTerrainTiles.contains((x, y))

proc blocksMovement*(farm: FarmState, x, y: int): bool =
  ## GameLocation.isCollidingPosition's terrain-feature branch: trees,
  ## fruit trees and bushes block, grass does not.
  let tree = farm.treeIndexAt(x, y)
  if tree >= 0 and farm.trees[tree].treeBlocks:
    return true
  let fruitTree = farm.fruitTreeIndexAt(x, y)
  if fruitTree >= 0 and farm.fruitTrees[fruitTree].fruitTreeBlocks:
    return true
  let bush = farm.bushIndexAt(x, y)
  if bush >= 0 and farm.bushes[bush].bushBlocks:
    return true
  false

proc dirtIndexAt*(farm: FarmState, x, y: int): int =
  for i, dirt in farm.terrain:
    if dirt.tileX == x and dirt.tileY == y:
      return i
  -1

proc dirtAt*(farm: FarmState, x, y: int): Option[HoeDirtState] =
  let index = farm.dirtIndexAt(x, y)
  if index >= 0:
    some(farm.terrain[index])
  else:
    none(HoeDirtState)

proc ensureDirt*(farm: var FarmState, x, y: int): int =
  ## Adds a dry HoeDirt if the tile has none. The caller performs all placement
  ## checks (Diggable, water, buildings) against the map.
  result = farm.dirtIndexAt(x, y)
  if result >= 0:
    return
  result = farm.terrain.len
  farm.terrain.add HoeDirtState(tileX: x, tileY: y, state: DirtDry)

proc plantCrop*(dirt: var HoeDirtState, data: CropData, seedItemId: string,
                tileX, tileY, day: int, rng: var CompatRandom,
                season = Spring, seedsIgnoreSeasons = false,
                hasAgriculturist = false,
                isWater: proc(x, y: int): bool = nil): bool =
  ## Crop(string seedId, ...) for an ordinary crop, plus HoeDirt.plant's
  ## season gate (HoeDirt.cs:592-615): an out-of-season seed is refused unless
  ## the location ignores seasons (Greenhouse/sunroom, Crop.cs:355-365).
  ## A crop with no season set is left plantable so hand-built fixtures keep
  ## their historical behavior; vanilla would reject data.Seasons.Count == 0.
  if dirt.crop.isSome or data.daysInPhase.len == 0:
    return false
  if not seedsIgnoreSeasons and data.seasons.len > 0 and
     season notin data.seasons:
    return false
  var crop = CropState(
    phaseDays: data.daysInPhase,
    rowInSpriteSheet: data.spriteIndex,
    phaseToShow: -1,
    harvestItemId: data.harvestItemId,
    seedIndex: seedItemId,
    raisedSeeds: data.isRaised,
    regrowDays: data.regrowDays,
    needsWatering: data.needsWatering,
    isPaddyCrop: data.isPaddyCrop,
    harvestMethod: data.harvestMethod,
    seasons: data.seasons,
    flip: rng.nextBool()
  )
  crop.phaseDays.add FinalPhaseLength
  crop.basePhaseDays = crop.phaseDays
  if data.texture.len > 0 and data.texture != "TileSheets\\crops":
    crop.overrideTexturePath = data.texture
  dirt.crop = some(crop)
  # HoeDirt.plant ends with applySpeedIncreases(who) (HoeDirt.cs:601); the
  # paddy bonus needs the freshly planted crop, so the check runs here.
  var paddy = false
  if not isWater.isNil and dirt.hasPaddyCrop:
    paddy = dirt.paddyWaterCheck(isWater)
  dirt.applySpeedIncreases(hasAgriculturist, paddy)
  true

proc fertilizerQualityBoostLevel*(fertilizer: string): int =
  ## HoeDirt.GetFertilizerQualityBoostLevel (HoeDirt.cs:1124-1142): basic,
  ## quality and deluxe fertilizers map to 1/2/3; both qualified and bare ids
  ## are accepted because the save stores whichever form was applied.
  case fertilizer
  of "368", "(O)368": 1
  of "369", "(O)369": 2
  of "919", "(O)919": 3
  else: 0

proc makeHarvestItem(content: ContentData, itemId: string, stack, quality: int):
    ItemStack =
  result = initItemStack("Object", itemId, stack, quality)
  let objectData = content.objectById(itemId)
  if objectData.isSome:
    # new Object(itemId, ...) data resolution (Object.cs:886-900).
    result.applyObjectData(objectData.get)

proc harvestCrop*(dirt: var HoeDirtState, content: ContentData,
                  farmingLevel, daysPlayed: int,
                  uniqueIdForThisGame: uint64,
                  scythe = false, luckLevel = 0, dailyLuck = 0.0,
                  foragingLevel = 0, botanist = false): HarvestResult =
  ## The ordinary-object branch of Crop.harvest (Crop.cs:484-748).
  ##
  ## The yield/quality RNG is per tile, not the world stream:
  ##   Utility.CreateRandom(xTile * 7.0, yTile * 11.0, stats.DaysPlayed,
  ##                        uniqueIDForThisGame)          (Crop.cs:561)
  ## so the same tile gives the same harvest all day and across a reload.
  ##
  ## `scythe` (or a Scythe HarvestMethod) mirrors Crop.cs:604-647: the item is
  ## dropped as debris instead of added straight to the inventory, and the
  ## luck-doubling draw is skipped. The port has no debris layer, so the item
  ## still goes through HarvestResult.items and the caller picks it up.
  if dirt.crop.isNone:
    return
  var crop = dirt.crop.get
  # Crop.harvest's first guard (Crop.cs:485-492): a dead crop never yields.
  if crop.dead:
    return
  if crop.forageCrop:
    # Forage crops ignore the growth phase entirely (Crop.cs:493-553): the
    # "1" variant drops a (O)399 with a foraging-quality roll, the "2" variant
    # only shakes the soil. The harvest always consumes the crop.
    if crop.whichForageCrop == "2":
      return
    if crop.whichForageCrop != "1":
      return
    var quality = 0
    var forageRng = createDaySaveRandom(uint32(daysPlayed),
                                        uniqueIdForThisGame,
                                        float64(dirt.tileX) * 1000.0,
                                        float64(dirt.tileY) * 2000.0)
    # Botanist (profession 16) short-circuits both draws (Crop.cs:513-525).
    if botanist:
      quality = 4
    elif forageRng.nextDouble() < float64(foragingLevel) / 30.0:
      quality = 2
    elif forageRng.nextDouble() < float64(foragingLevel) / 15.0:
      quality = 1
    result.items.add makeHarvestItem(content, "399", 1, quality)
    dirt.crop = none(CropState)
    result.removed = true
    return
  if not crop.canHarvest:
    return

  var itemId = crop.harvestItemId
  if itemId.len > 0:
    let hasData = content.crops.hasKey(crop.seedIndex)
    var data: CropData
    if hasData:
      data = content.crops[crop.seedIndex]

    var harvestRng = createRandom(
      float64(dirt.tileX) * 7.0,
      float64(dirt.tileY) * 11.0,
      float64(daysPlayed),
      float64(uniqueIdForThisGame))

    # Quality roll (Crop.cs:562-578). The three NextDouble draws are
    # deliberately ordered: the gold branch only runs for deluxe fertilizer,
    # and a failed first draw still consumes the second and third.
    let boost = fertilizerQualityBoostLevel(dirt.fertilizer)
    let chance = 0.2 * (float64(farmingLevel) / 10.0) +
                 0.2 * float64(boost) * ((float64(farmingLevel) + 2.0) / 12.0) +
                 0.01
    let lowChance = min(0.75, chance * 2.0)
    var quality = 0
    if boost >= 3 and harvestRng.nextDouble() < chance / 2.0:
      quality = 4
    elif harvestRng.nextDouble() < chance:
      quality = 2
    elif harvestRng.nextDouble() < lowChance or boost >= 3:
      quality = 1
    let minQuality = if hasData: data.harvestMinQuality else: 0
    let maxQuality =
      if hasData and data.harvestMaxQuality.isSome: data.harvestMaxQuality.get
      else: quality
    quality = max(minQuality, min(maxQuality, quality))

    # Stack roll (Crop.cs:579-594): min..max inclusive through Random.Next,
    # widened by the data's per-farming-level bonus, then the extra-harvest
    # loop at a 0.9 cap. A flat 1-yield crop consumes no draws, like vanilla.
    var stack = 1
    if hasData:
      let minimum = data.harvestMinStack
      var maximum = max(minimum, data.harvestMaxStack)
      if data.harvestMaxIncreasePerFarmingLevel > 0:
        maximum += farmingLevel * data.harvestMaxIncreasePerFarmingLevel
      if minimum > 1 or maximum > 1:
        stack = harvestRng.nextInt(int32(minimum), int32(maximum + 1))
      if data.extraHarvestChance > 0.0:
        let cap = min(0.9, data.extraHarvestChance)
        while harvestRng.nextDouble() < cap:
          inc stack

    result.items.add makeHarvestItem(content, itemId, stack, quality)

    let isScytheHarvest = scythe or crop.harvestMethod == 1
    if isScytheHarvest:
      # Scythe debris path (Crop.cs:605-620) never rolls the luck doubling.
      discard
    else:
      # Luck doubling (Crop.cs:630-645): one draw on every grabbed harvest.
      if harvestRng.nextDouble() <
         float64(luckLevel) / 1500.0 + dailyLuck / 1200.0 + 0.0001:
        inc result.items[^1].stack, result.items[^1].stack

    # Sunflower seeds (Crop.cs:648-657): the harvest index flips 421 -> 431
    # and the yield becomes Next(1,4).
    if itemId == "421":
      itemId = "431"
      crop.harvestItemId = itemId
      let flowerStack = harvestRng.nextInt(1, 4)
      result.items[^1] = makeHarvestItem(content, itemId, flowerStack, quality)
    elif itemId == "771":
      # Mixed seeds sometimes drop from mixed-seed harvest (Crop.cs:659-681).
      if harvestRng.nextDouble() < 0.1:
        result.items.add makeHarvestItem(content, "770", 1, 0)
    elif itemId == "262":
      # Wheat sometimes drops hay (Crop.cs:682-703).
      if harvestRng.nextDouble() < 0.4:
        result.items.add makeHarvestItem(content, "178", 1, 0)

  if crop.regrowDays > 0:
    crop.fullyGrown = true
    crop.dayOfCurrentPhase = crop.regrowDays
    dirt.crop = some(crop)
    result.regrew = true
  else:
    dirt.crop = none(CropState)
    result.removed = true

