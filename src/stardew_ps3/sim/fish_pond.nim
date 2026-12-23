## Fish Pond, as pure simulation.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   StardewValley.Buildings/FishPond.cs        occupancy, gates, day pass
##   StardewValley.GameData.FishPonds/FishPondData.cs  content table shape
##   StardewValley.Menus/PondQueryMenu.cs       what the menu shows
##   StardewValley.Tools/FishingRod.cs:806-810  pond bites in 1000 ms
##
## The pond's persisted NetFields live on BuildingState (sim/model.nim) and
## this module works on the typed PondState view. FishPondData is content
## (Data/FishPondData) and is injected as a Table, never hard-coded here: the
## port has no extracted table yet, so callers pass what they loaded and the
## price-based spawn time (FishPond.cs:181-216) is the only built-in rule.
##
## Leaf module: imports only ./items and ./rng.

import std/[options, strutils, tables]
import ./[items, model, rng]

const
  MaximumOccupancy* = 10          ## FishPond.cs:21
  FishingMilliseconds* = 1000.0   ## FishPond.cs:23
  HarvestBaseExp* = 10            ## FishPond.cs:25
  HarvestOutputExpMultiplier* = 0.04 ## FishPond.cs:27
  QuestBaseExp* = 20              ## FishPond.cs:29
  QuestSpawnrateExpMultiplier* = 5.0 ## FishPond.cs:31
  NumberOfNettingStyleTypes* = 4   ## FishPond.cs:33

type
  PondReward* = object
    ## One FishPondReward row.
    itemId*: string
    requiredPopulation*: int
    chance*: float64
    precedence*: int

  PondWaterColor* = object
    ## One FishPondWaterColor row.
    minPopulation*: int
    minUnlockedPopulationGate*: int
    color*: string

  PondData* = object
    ## FishPondData.cs: the fields the pond logic reads.
    id*: string
    maxPopulation*: int          ## -1 = use PopulationGates
    spawnTime*: int              ## -1 = derive from the fish price
    baseMinProduceChance*: float64
    baseMaxProduceChance*: float64
    producedItems*: seq[PondReward]
    populationGates*: Table[int, seq[string]]
    waterColors*: seq[PondWaterColor]

  PondState* = object
    ## Typed view of the FishPond NetFields persisted on BuildingState.
    fishType*: string            ## <fishType>, "" = empty pond
    fishCount*: int              ## currentOccupants (Building.currentOccupants)
    maxOccupants*: int           ## maxOccupants (Building.maxOccupants)
    lastUnlockedPopulationGate*: int
    hasCompletedRequest*: bool
    goldenAnimalCracker*: bool
    neededItemId*: string
    neededItemCount*: int
    outputItemId*: string
    outputItemCount*: int
    daysSinceSpawn*: int
    nettingStyle*: int
    seedOffset*: int
    hasSpawnedFish*: bool
    overrideWaterColor*: string  ## "" or "R,G,B,A"; "White" means no tint

  PondContext* = object
    ## Values FishPond reads from Game1 statics, passed for purity.
    daysPlayed*: uint32
    uniqueIdForThisGame*: uint64
    tileX*, tileY*: int

  PondDayEvents* = object
    producedOutput*: bool
    spawnedFish*: bool
    questCreated*: bool
    waterColorChanged*: bool

  PondFeedResult* = enum
    pfrNone        ## the held item is not the needed one
    pfrProgress    ## count decremented, quest still open
    pfrResolved    ## the last item was delivered, request completed

proc defaultPondData*(): PondData =
  ## The field initialisers of FishPondData.cs (maxPopulation -1, spawnTime
  ## -1, 0.15..0.95 produce chance).
  PondData(maxPopulation: -1, spawnTime: -1,
           baseMinProduceChance: 0.15, baseMaxProduceChance: 0.95)

proc lerp*(a, b, t: float64): float64 =
  ## Utility.Lerp: a + (b - a) * t.
  a + (b - a) * t

proc spawnTimeForPrice*(price: int): int =
  ## FishPond.cs:189-215, the automatic SpawnTime by fish price.
  if price <= 30: 1
  elif price <= 80: 2
  elif price <= 120: 3
  elif price <= 250: 4
  else: 5

proc effectiveSpawnTime*(data: PondData, price: int): int =
  if data.spawnTime == -1: spawnTimeForPrice(price) else: data.spawnTime

proc pondDataFor*(table: Table[string, PondData], itemId: string,
                  price = 0): PondData =
  ## GetFishPondData: the content row for the fish, or a default row. The
  ## port has no extracted FishPondData table yet; an absent row still gets
  ## the price-derived spawn time so the pond can grow.
  result = if table.hasKey(itemId): table[itemId] else: defaultPondData()
  if result.spawnTime == -1:
    result.spawnTime = spawnTimeForPrice(price)

proc updateMaximumOccupancy*(state: var PondState, data: PondData) =
  ## FishPond.cs:153-180. A data MaxPopulation wins; otherwise the highest
  ## gate the player has unlocked (or a gate-less level) is the cap.
  if data.maxPopulation > 0:
    state.maxOccupants = min(data.maxPopulation, MaximumOccupancy)
    return
  state.maxOccupants = 0
  for i in 1 .. MaximumOccupancy:
    if i <= state.lastUnlockedPopulationGate or
       not data.populationGates.hasKey(i):
      state.maxOccupants = i
    else:
      break

proc isLegalFishForPonds*(table: Table[string, PondData],
                          itemId: string): bool =
  ## isLegalFishForPonds: a fish with pond data (fish_pond_ignore rows are
  ## simply absent from the injected table).
  itemId.len > 0 and table.hasKey(itemId)

proc addFish*(state: var PondState, itemId: string, data: PondData): bool =
  ## addFishToPond (FishPond.cs:599-611): always accepted by the caller once
  ## the type/capacity checks passed; the first fish sets the pond type.
  if state.fishCount >= state.maxOccupants and state.fishCount > 0:
    return false
  inc state.fishCount
  if state.fishCount == 1:
    state.fishType = itemId
    state.maxOccupants = 0
    state.updateMaximumOccupancy(data)
  true

proc catchFish*(state: var PondState): Option[string] =
  ## CatchFish (FishPond.cs:881-889): one occupant leaves, the fish item is
  ## the pond's species.
  if state.fishCount <= 0:
    return none(string)
  dec state.fishCount
  some(state.fishType)

proc spawnFish*(state: var PondState): bool =
  ## SpawnFish (FishPond.cs:715-727).
  if state.fishCount <= 0 or state.fishCount >= state.maxOccupants:
    return false
  state.hasSpawnedFish = true
  state.daysSinceSpawn = 0
  inc state.fishCount
  if state.fishCount > state.maxOccupants:
    state.fishCount = state.maxOccupants
  true

proc harvestOutput*(state: var PondState): Option[ItemStack] =
  ## doAction's output branch (FishPond.cs:307-325): take the item and clear.
  if state.outputItemId.len == 0:
    return none(ItemStack)
  result = some(initItemStack("Object", state.outputItemId,
                              max(1, state.outputItemCount)))
  state.outputItemId = ""
  state.outputItemCount = 0

proc harvestExperience*(itemPrice: int): int =
  ## HARVEST_BASE_EXP + sellToStorePrice * HARVEST_OUTPUT_EXP_MULTIPLIER
  ## (FishPond.cs:315-319).
  int(float64(itemPrice) * HarvestOutputExpMultiplier) + HarvestBaseExp

proc questExperience*(data: PondData, price: int): int =
  ## ResolveNeeds (FishPond.cs:450-465): SpawnTime * 5 + QUEST_BASE_EXP.
  int(float64(data.effectiveSpawnTime(price)) * QuestSpawnrateExpMultiplier) +
    QuestBaseExp

proc produceChanceRoll*(rng: var CompatRandom, data: PondData,
                        fishCount: int): bool =
  ## dayUpdate (FishPond.cs:630-633): a flat NextBool when min >= max,
  ## otherwise NextDouble against the population-lerped chance.
  if data.baseMinProduceChance >= data.baseMaxProduceChance:
    rng.nextBool(data.baseMinProduceChance)
  else:
    rng.nextDouble() < lerp(data.baseMinProduceChance,
                           data.baseMaxProduceChance,
                           float64(fishCount) / 10.0)

proc getFishProduce*(rng: var CompatRandom, data: PondData,
                     fishCount: int, fishType: string,
                     goldenAnimalCracker = false): Option[ItemStack] =
  ## GetFishProduce (FishPond.cs:240-281). Conditions are not evaluated
  ## (GameStateQuery is out of scope); every reward whose other checks pass
  ## can be selected, highest precedence last. Roe (812) keeps the fish in
  ## <preserve> so flavored roe survives.
  var selected = -1
  for i, reward in data.producedItems:
    if selected >= 0 and
       data.producedItems[selected].precedence <= reward.precedence:
      continue
    if fishCount >= reward.requiredPopulation and rng.nextBool(reward.chance):
      selected = i
  if selected < 0:
    return none(ItemStack)
  let reward = data.producedItems[selected]
  let itemId = if reward.itemId == "(O)812": "812" else: reward.itemId
  var stack = 1
  if reward.itemId == "(O)812":
    # Roe: while (random.NextDouble() < 0.2) item.Stack++ (:263-269).
    while rng.nextDouble() < 0.2:
      inc stack
  if goldenAnimalCracker:
    stack *= 2
  var item = initItemStack("Object", itemId, stack)
  if reward.itemId == "(O)812":
    item.preserve = fishType
  some(item)

proc waterColorFor*(data: PondData, state: PondState): string =
  ## doFishSpecificWaterColoring (FishPond.cs:666-692). The first rule whose
  ## population/gate (and ignored condition) match wins.
  for rule in data.waterColors:
    if state.fishCount >= rule.minPopulation and
       state.lastUnlockedPopulationGate >= rule.minUnlockedPopulationGate:
      return rule.color
  ""

proc reseed*(state: var PondState, seed: int) =
  ## Reseed (FishPond.cs:143-146): seedOffset = now.Millisecond. The clock is
  ## host state, so the caller supplies the millisecond value.
  state.seedOffset = seed

proc tryGetNeededItemData*(state: PondState, data: PondData,
                           ctx: PondContext): Option[tuple[itemId: string,
                                                           count: int]] =
  ## TryGetNeededItemData (FishPond.cs:803-838).
  if state.fishCount < state.maxOccupants:
    return none(tuple[itemId: string, count: int])
  if state.maxOccupants + 1 <= state.lastUnlockedPopulationGate:
    return none(tuple[itemId: string, count: int])
  if not data.populationGates.hasKey(state.maxOccupants + 1):
    return none(tuple[itemId: string, count: int])
  var rng = createDaySaveRandom(
    ctx.daysPlayed, ctx.uniqueIdForThisGame,
    float64(createRandomSeed(float64(ctx.tileX) * 1000.0,
                             float64(ctx.tileY) * 2000.0)))
  let gate = rng.choose(data.populationGates[state.maxOccupants + 1])
  let parts = gate.splitWhitespace()
  if parts.len < 1:
    return none(tuple[itemId: string, count: int])
  var lo, hi = 1
  try:
    if parts.len >= 2:
      lo = parseInt(parts[1])
    hi = lo
    if parts.len >= 3:
      hi = parseInt(parts[2])
  except ValueError:
    return none(tuple[itemId: string, count: int])
  var count = lo
  if parts.len >= 3:
    count = int(rng.nextInt(int32(lo), int32(hi + 1)))
  some((itemId: parts[0], count: count))

proc hasUnresolvedNeeds*(state: PondState, data: PondData,
                        ctx: PondContext): bool =
  ## HasUnresolvedNeeds (FishPond.cs:794-801).
  state.neededItemId.len > 0 and
    state.tryGetNeededItemData(data, ctx).isSome and
    not state.hasCompletedRequest

proc resolveNeeds*(state: var PondState, data: PondData, ctx: PondContext,
                   seed: int) =
  ## ResolveNeeds (FishPond.cs:442-458): unlock the next gate, reset the
  ## spawn timer and reseed.
  state.reseed(seed)
  state.hasCompletedRequest = true
  state.lastUnlockedPopulationGate = state.maxOccupants + 1
  state.updateMaximumOccupancy(data)
  state.daysSinceSpawn = 0

proc feedNeededItem*(state: var PondState, data: PondData, ctx: PondContext,
                     itemId: string, seed: int): PondFeedResult =
  ## doAction's needed-item branch (FishPond.cs:326-372): only the exact
  ## needed item counts. Vanilla resolves the request on the last unit.
  if not state.hasUnresolvedNeeds(data, ctx) or
     itemId != state.neededItemId:
    return pfrNone
  dec state.neededItemCount
  if state.neededItemCount <= 0:
    state.resolveNeeds(data, ctx, seed)
    state.neededItemCount = -1
    return pfrResolved
  pfrProgress

proc dayUpdate*(state: var PondState, data: PondData, ctx: PondContext,
                fishPrice: int, nettingSeed = 0): PondDayEvents =
  ## FishPond.dayUpdate (FishPond.cs:613-664). The caller runs this once per
  ## in-game day for each pond.
  state.hasSpawnedFish = false
  if state.hasCompletedRequest:
    state.neededItemId = ""
    state.neededItemCount = -1
    state.hasCompletedRequest = false
  if state.fishCount <= 0:
    return
  var rng = createDaySaveRandom(ctx.daysPlayed, ctx.uniqueIdForThisGame,
                               float64(ctx.tileX) * 1000.0,
                               float64(ctx.tileY) * 2000.0)
  if rng.produceChanceRoll(data, state.fishCount):
    let produced = rng.getFishProduce(data, state.fishCount, state.fishType,
                                     state.goldenAnimalCracker)
    if produced.isSome:
      state.outputItemId = produced.get.itemId
      state.outputItemCount = produced.get.stack
      result.producedOutput = true
  inc state.daysSinceSpawn
  let spawnTime = data.effectiveSpawnTime(fishPrice)
  if state.daysSinceSpawn > spawnTime:
    state.daysSinceSpawn = spawnTime
  if state.daysSinceSpawn >= spawnTime:
    let needed = state.tryGetNeededItemData(data, ctx)
    if needed.isSome:
      if state.fishCount >= state.maxOccupants and
         state.neededItemId.len == 0:
        state.neededItemId = needed.get.itemId
        state.neededItemCount = needed.get.count
        result.questCreated = true
    else:
      if state.spawnFish():
        result.spawnedFish = true
  let color = waterColorFor(data, state)
  if color != state.overrideWaterColor:
    state.overrideWaterColor = color
    result.waterColorChanged = true
  discard nettingSeed

proc clearPond*(state: var PondState, seed: int) =
  ## ClearPond (FishPond.cs:840-879): every fish has been thrown out.
  state.fishCount = 0
  state.daysSinceSpawn = 0
  state.neededItemId = ""
  state.neededItemCount = -1
  state.lastUnlockedPopulationGate = 0
  state.fishType = ""
  state.outputItemId = ""
  state.outputItemCount = 0
  state.goldenAnimalCracker = false
  state.hasSpawnedFish = false
  state.overrideWaterColor = ""
  state.reseed(seed)

proc nettingStyleFor*(tileX, tileY: int): int =
  ## performActionOnConstruction/Placement (FishPond.cs:781-792):
  ## (tileX / 3 + tileY / 3) % 3. The query menu cycles through all 4 styles
  ## (PondQueryMenu changeNettingButton, `% NumberOfNettingStyleTypes`).
  ((tileX div 3) + (tileY div 3)) mod 3

proc canPondBeFished*(state: PondState): bool =
  ## FishingRod.cs:806-810: a pond with at least one fish returns
  ## FISHING_MILLISECONDS and the pond's fish.
  state.fishCount > 0

proc toPondState*(building: BuildingState): PondState =
  ## Bridge from the persisted Building fields to the typed pond view.
  ## fishCount IS Building.currentOccupants (FishPond.FishCount =>
  ## currentOccupants, FishPond.cs:100).
  PondState(fishType: building.pondFishType,
            fishCount: building.currentOccupants,
            maxOccupants: building.maxOccupants,
            lastUnlockedPopulationGate:
              building.pondLastUnlockedPopulationGate,
            hasCompletedRequest: building.pondHasCompletedRequest,
            goldenAnimalCracker: building.pondGoldenAnimalCracker,
            neededItemId: building.pondNeededItemId,
            neededItemCount: building.pondNeededItemCount,
            outputItemId: building.pondOutputItemId,
            outputItemCount: building.pondOutputItemCount,
            daysSinceSpawn: building.pondDaysSinceSpawn,
            nettingStyle: building.pondNettingStyle,
            seedOffset: building.pondSeedOffset,
            hasSpawnedFish: building.pondHasSpawnedFish)

proc applyPondState*(building: var BuildingState, pond: PondState) =
  ## Writes the typed pond view back to the Building. currentOccupants and
  ## maxOccupants stay the single persisted copies of the fish count/cap.
  building.currentOccupants = pond.fishCount
  building.maxOccupants = pond.maxOccupants
  building.pondFishType = pond.fishType
  building.pondLastUnlockedPopulationGate = pond.lastUnlockedPopulationGate
  building.pondHasCompletedRequest = pond.hasCompletedRequest
  building.pondGoldenAnimalCracker = pond.goldenAnimalCracker
  building.pondNeededItemId = pond.neededItemId
  building.pondNeededItemCount = pond.neededItemCount
  building.pondOutputItemId = pond.outputItemId
  building.pondOutputItemCount = pond.outputItemCount
  building.pondDaysSinceSpawn = pond.daysSinceSpawn
  building.pondNettingStyle = pond.nettingStyle
  building.pondSeedOffset = pond.seedOffset
  building.pondHasSpawnedFish = pond.hasSpawnedFish
