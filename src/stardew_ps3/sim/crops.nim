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

proc advanceDay*(crop: var CropState, watered: bool) =
  ## Crop.newDay(), minus giant crops and seasonal death, which need location
  ## and Data/Crops context not present in this pure state yet.
  if crop.dead or crop.phaseDays.len == 0:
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

proc dayUpdate*(dirt: var HoeDirtState) =
  ## HoeDirt.dayUpdate for ordinary soil. Paddy water and fertilizer retention
  ## are intentionally deferred until those data-driven systems are ported.
  if dirt.crop.isSome:
    var crop = dirt.crop.get
    crop.advanceDay(dirt.state == DirtWatered)
    dirt.crop = some(crop)
  dirt.state = DirtDry

proc updateDay*(farm: var FarmState) =
  for dirt in farm.terrain.mitems:
    dirt.dayUpdate()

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

    var item = ItemStack(
      itemType: "Object",
      itemId: itemId,
      stack: stack,
      quality: quality,
      price: 0,
      salePriceOverride: -1
    )
    if objectData.isSome:
      item.name = objectData.get.name
      item.price = objectData.get.price
    result.items.add item

  if crop.regrowDays > 0:
    crop.fullyGrown = true
    crop.dayOfCurrentPhase = crop.regrowDays
    dirt.crop = some(crop)
    result.regrew = true
  else:
    dirt.crop = none(CropState)
    result.removed = true

