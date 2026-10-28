## Crop and HoeDirt state matching the save format and Crop.newDay ordering.

import std/[options, tables]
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

  FarmState* = object
    terrain*: seq[HoeDirtState]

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

proc harvestCrop*(dirt: var HoeDirtState, content: ContentData,
                  rng: var CompatRandom): HarvestResult =
  ## The ordinary-object branch of Crop.harvest. Quality/fertilizer/profession
  ## modifiers and extra-harvest rolls are not implemented yet.
  if dirt.crop.isNone:
    return
  var crop = dirt.crop.get
  if not crop.canHarvest:
    return

  let itemId = crop.harvestItemId
  if itemId.len > 0:
    let objectData = content.objectById(itemId)
    var stack = 1
    if content.crops.hasKey(crop.seedIndex):
      let cropData = content.crops[crop.seedIndex]
      let minimum = max(1, cropData.harvestMinStack)
      let maximum = max(minimum, cropData.harvestMaxStack)
      stack = minimum + rng.nextInt(int32(maximum - minimum + 1))
    var item = ItemStack(
      itemType: "Object",
      itemId: itemId,
      stack: stack,
      quality: 0,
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

