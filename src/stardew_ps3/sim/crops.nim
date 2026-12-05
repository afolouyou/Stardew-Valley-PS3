## Crop and HoeDirt state matching the save format and Crop.newDay ordering.

import std/[options, sets, tables]
import ../content/data
import ./[calendar, items, rng]

type
  CropState* = object
    uid*: int
    phaseDays*: seq[int]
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

  MapObjectState* = object
    ## One litter object placed on the Farm (`GameLocation.objects` in
    ## vanilla). Only the resource litter spawned by the Paths layer is typed
    ## today: weeds, twigs and breakable stones. Every other object (chests,
    ## machines, forage) stays byte-for-byte in the save DOM and is not
    ## simulated yet.
    tileX*: int
    tileY*: int
    itemId*: string        ## <itemId>: "676", "343", "294", ...
    spriteIndex*: string   ## <parentSheetIndex>, used for drawing
    name*: string          ## internal Name: "Weeds", "Twig", "Stone"
    category*: int         ## <category>; litter is -999
    health*: int           ## Object.minutesUntilReady
    flipped*: bool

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

proc advanceDay*(crop: var CropState, watered: bool, season: Season,
                 outdoors = true) =
  ## Crop.newDay(), minus giant crops, wild-seed drops and the harvestable
  ## notice, which need location/object context. `season` and `outdoors` drive
  ## the leading seasonal-death gate (Crop.cs:835-839): an outdoor crop that is
  ## already dead or out of season is killed and stops growing that day.
  if crop.dead or crop.phaseDays.len == 0:
    return
  if outdoors and crop.seasons.len > 0 and season notin crop.seasons:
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
                outdoors = true) =
  ## HoeDirt.dayUpdate for ordinary soil (HoeDirt.cs dayUpdate):
  ##   1. crop.newDay(state) — seasonal death, then growth if watered or the
  ##      crop does not need water;
  ##   2. winter cleanup: an outdoor, non-wild crop that is out of season is
  ##      destroyed (dirt stays);
  ##   3. water retention: one NextBool(fertilizer chance) draw, including for
  ##      dirt without a crop. Deluxe retaining soil (920) short-circuits and
  ##      consumes no draw. Paddy water is deferred; the port's Farm is
  ##      outdoors, so greenhouse exemptions are not modelled.
  if dirt.crop.isSome:
    var crop = dirt.crop.get
    crop.advanceDay(dirt.state == DirtWatered, season, outdoors)
    dirt.crop = some(crop)
    if outdoors and season == Winter and dirt.crop.isSome:
      let grown = dirt.crop.get
      # Empty seasons means the crop data was never hydrated (hand-built
      # fixture); keep the crop instead of deleting what we cannot classify.
      if not grown.isWildSeedCrop and grown.seasons.len > 0 and
         season notin grown.seasons:
        dirt.crop = none(CropState)
  if not vanillaNextBool(rng, fertilizerWaterRetentionChance(dirt.fertilizer)):
    dirt.state = DirtDry

proc updateDay*(farm: var FarmState, rng: var CompatRandom, season: Season,
                outdoors = true) =
  ## Farm.DayUpdate's terrain pass. Runs before the day's litter respawn and
  ## before the outdoor rain watering, matching Game1.cs's DayUpdate ordering.
  for dirt in farm.terrain.mitems:
    dirt.dayUpdate(rng, season, outdoors)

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
      if crop.harvestItemId.len == 0:
        crop.harvestItemId = data.harvestItemId
      if data.texture.len > 0 and data.texture != "TileSheets\\crops":
        crop.overrideTexturePath = data.texture
    dirt.crop = some(crop)


proc objectIndexAt*(farm: FarmState, x, y: int): int =
  for i, obj in farm.objects:
    if obj.tileX == x and obj.tileY == y:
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
                tileX, tileY, day: int, rng: var CompatRandom): bool =
  ## Crop(string seedId, ...) for an ordinary crop.
  if dirt.crop.isSome or data.daysInPhase.len == 0:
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
    seasons: data.seasons,
    flip: rng.nextBool()
  )
  crop.phaseDays.add FinalPhaseLength
  if data.texture.len > 0 and data.texture != "TileSheets\\crops":
    crop.overrideTexturePath = data.texture
  dirt.crop = some(crop)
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

proc harvestCrop*(dirt: var HoeDirtState, content: ContentData,
                  farmingLevel, daysPlayed: int,
                  uniqueIdForThisGame: uint64): HarvestResult =
  ## The ordinary-object branch of Crop.harvest (Crop.cs:484-700).
  ##
  ## The yield/quality RNG is per tile, not the world stream:
  ##   Utility.CreateRandom(xTile * 7.0, yTile * 11.0, stats.DaysPlayed,
  ##                        uniqueIDForThisGame)          (Crop.cs:561)
  ## so the same tile gives the same harvest all day and across a reload.
  ## Luck doubling, scythe harvests and colored/program-colored crops are not
  ## modeled yet; fertilizer quality boost and the profession-free quality
  ## formula are.
  if dirt.crop.isNone:
    return
  var crop = dirt.crop.get
  if not crop.canHarvest:
    return

  let itemId = crop.harvestItemId
  if itemId.len > 0:
    let objectData = content.objectById(itemId)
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

    var item = initItemStack("Object", itemId, stack, quality)
    if objectData.isSome:
      # new Object(itemId, ...) data resolution (Object.cs:886-900).
      item.applyObjectData(objectData.get)
    result.items.add item

  if crop.regrowDays > 0:
    crop.fullyGrown = true
    crop.dayOfCurrentPhase = crop.regrowDays
    dirt.crop = some(crop)
    result.regrew = true
  else:
    dirt.crop = none(CropState)
    result.removed = true

