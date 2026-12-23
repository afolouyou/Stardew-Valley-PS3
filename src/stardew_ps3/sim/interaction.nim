## World interactions that are neither movement nor tool use: shipping-bin
## detection, bed lookup, and sleep/day-advance. Extracted verbatim from
## sim/world.nim (Wave 0.5 Lane C) with zero behavior change.
##
## Leaf module: imports ./types for FarmWorld/ActionResult vocabulary and
## ./collision for TileSize/Rect/farmerBox; ./model for FurnitureState/
## BuildingState/GameSave. NEVER redefines shared types. Keep presentation-free.

import std/[options, sets, strutils, tables]
import ../content/map
import ../content/data
import ./[bed, calendar, children, collision, crab_pot, crops, daily_rng,
          farm_day, forage, gifting, items, marriage, model, placement,
          progression, resources, rng, terrain_features, types]
import ./movement

proc shippingBinAt*(world: FarmWorld, tx, ty: int): bool =
  for building in world.state.buildings:
    if building.buildingType != "Shipping Bin":
      continue
    if tx >= building.tileX and tx < building.tileX + building.tilesWide and
       ty >= building.tileY and ty < building.tileY + building.tilesHigh:
      return true

proc greenhouseUnlocked*(mail: MailState): bool =
  ## GreenhouseBuilding.OnUseHumanDoor (GreenhouseBuilding.cs:42-51): the
  ## ruined greenhouse door only warps after the Community Center pantry
  ## reward mail "ccPantry" (or its Joja equivalent) has been received.
  mail.hasOrWillReceiveMail("ccPantry")

proc greenhouseUnlocked*(world: FarmWorld): bool =
  greenhouseUnlocked(world.state.farmer.mail)

proc bedFurniture*(world: FarmWorld): Option[FurnitureState] =
  for furniture in world.state.furniture:
    if furniture.name.toLowerAscii.contains("bed"):
      return some(furniture)
  none(FurnitureState)

proc canSleep*(world: FarmWorld): bool =
  ## GameLocation.checkAction's Sleep branch (GameLocation.cs:3786): the action
  ## only opens after the farmer has moved since the last day advance, and the
  ## farmer must stand on the single bed's Sleep tile. The old generic
  ## bounding-box test accepted any overlap with the bed and ignored hasMoved.
  if not world.hasMoved:
    return false
  let bed = world.bedFurniture
  if bed.isNone:
    return false
  let standing = tileForStanding(int(world.state.farmer.positionX),
                                 int(world.state.farmer.positionY))
  isSleepTile(bed.get, standing.x, standing.y)

proc bedsideClear*(world: FarmWorld, tx, ty: int): bool =
  ## Vanilla CanItemBePlacedHere for the single bed's left tile: the map/
  ## buildings must be walkable and no existing furniture box may overlap the
  ## tile. The bed itself sits to the right of this tile, so it does not block.
  if not movement.isTilePassable(world, tx, ty):
    return false
  let left = tx * TileSize
  let top = ty * TileSize
  for furniture in world.state.furniture:
    if furniture.boxW <= 0 or furniture.boxH <= 0:
      continue
    if left < furniture.boxX + furniture.boxW and
       left + TileSize > furniture.boxX and
       top < furniture.boxY + furniture.boxH and
       top + TileSize > furniture.boxY:
      return false
  true

proc wakePositionForLastSleep*(world: FarmWorld):
    Option[tuple[x, y, facing: int]] =
  ## BedFurniture.ApplyWakeUpPosition's shifted wake for a persisted single
  ## bed. The saved lastSleepPoint must name the bed's GetBedSpot; the same
  ## bedside predicate as sleep decides left/right placement. Returns none
  ## when the point or bed is missing so the caller keeps its legacy raw spawn
  ## fallback (no fabricated bed, no save mutation).
  let spotX = world.state.farmer.lastSleepPointX
  let spotY = world.state.farmer.lastSleepPointY
  if spotX <= 0 or spotY <= 0:
    return none(tuple[x, y, facing: int])
  for bed in world.state.furniture:
    if not bed.name.toLowerAscii.contains("bed"):
      continue
    let spot = bed.getBedSpot
    if spot.x != spotX or spot.y != spotY:
      continue
    return some(shiftPositionForBed(bed,
      proc(tx, ty: int): bool = world.bedsideClear(tx, ty)))
  none(tuple[x, y, facing: int])

proc advanceToNextDay*(world: FarmWorld, minutesUntilMorning = 0) =
  ## Game1._newDayAfterFade's day pass for the Farm, in vanilla's consumption
  ## order: date/ bin / crops (model.nim), then the morning `Game1.random`
  ## stream (Game1.cs:7864-7868), then the stochastic weather roll that
  ## consumes it (UpdateWeatherForNewDay, Game1.cs:8359 -> LocationWeather
  ## :8851), then Farm.DayUpdate's litter spawn (Farm.cs:532-539).
  ##
  ## Stream-parity seam: vanilla draws from `random` between its creation and
  ## the weather roll — friendship mail, `Farmer.resetForNewDay`'s rarecrow
  ## NextDouble, and shared daily luck (Game1.cs:7919-7935) — and again inside
  ## Farm.DayUpdate before spawnWeedsAndStones (forage, farm-type variants,
  ## trees, crows). applyPreWeatherDraws reproduces the first group so the
  ## weather evaluator starts at the same stream position as vanilla when the
  ## stochastic hook is installed; the anchor-only host path keeps the legacy
  ## stream position (daily luck still rolls from a same-seed copy). Machine
  ## draws from GameLocation.passTimeForObjects and the later Farm.DayUpdate
  ## consumers remain deferred (see sim/daily_rng.nim); litter and gameplay
  ## draws continue from after the weather roll.
  ## The Farm map comes from dayUpdateMap because sleeping happens in the
  ## FarmHouse, not on the Farm.
  # NewDay clears Farmer.passedOut (Game1.cs:10380); a previous collapse must
  # not leak into an ordinary morning.
  world.passedOut = false
  let previousSeason = world.state.date.season
  world.state.beginNextDay()
  # Game1.random is recreated every morning from the new-day seed and burns
  # dayOfMonth draws before any consumer runs (Game1.cs:7854-7868); the port
  # mirrors that lifecycle on the shared world stream so crafting output
  # picks (CraftingRecipe.cs:194-200) and cutWeed drops draw from a
  # day-deterministic sequence like the PC does.
  world.rng = createDailyRandom(world.state.uniqueIdForThisGame,
                                uint32(world.state.daysPlayed),
                                world.state.farmer.stepsTaken,
                                world.state.date.day)
  # Family day pass. It runs on a COPY of the morning stream so saves without
  # a spouse (every existing fixture) consume nothing and the litter/crafting
  # sequence is unchanged. The wedding state change is deterministic
  # (Game1.cs:7951-7979); children age every day and a due birth consumes the
  # family stream (BirthingEvent.cs:24-30).
  discard marriage.processWeddingDay(world.state)
  if world.state.farmer.spouse.len > 0:
    var familyRng = world.rng
    discard children.dayUpdate(world.state.farmer.children)
    if children.birthDue(world.state):
      discard children.birthChild(world.state, familyRng,
        "Baby" & $(world.state.farmer.children.len + 1))
  # Vanilla consumers between the burn and the weather roll. Daily luck must
  # be rolled for every install, so derive it from a copy of the stream. The
  # world stream itself only advances through these draws when the stochastic
  # weather hook is installed: without Data/LocationContexts the anchor-only
  # roll consumes no shared draws, and keeping world.rng at the post-burn
  # position preserves the legacy litter/crafting sequence host fixtures pin.
  # With the hook installed the evaluator starts at vanilla's stream position.
  var luckRng = world.rng
  world.state.dailyLuck = applyPreWeatherDraws(luckRng,
                                               world.state.friendships.len)
  if world.weatherReroll != nil:
    # One shared stream, exactly like vanilla's UpdateDailyWeather(..., random)
    # call: the evaluator continues from the pre-weather position and replaces
    # the anchor-only result model.nim wrote.
    world.rng = luckRng
    world.state.weatherForTomorrow = world.weatherReroll(world.rng)
  # Location DayUpdate runs after the weather roll and uses the same stream.
  # Overnight machine pass first: Game1.cs:7906 passTimeForObjects runs before
  # the location DayUpdate, so a machine timed to finish before 6am is already
  # ready when the crops/objects update. The caller supplies the minutes from
  # Utility.CalculateMinutesUntilMorning(timeWentToSleep); whole-day outputs
  # complete even when that is zero.
  world.state.advanceMachineOvernight(max(minutesUntilMorning, 0))
  # ShopLocation DayUpdate + Game1.UpdateShopPlayerItemInventory
  # (Game1.cs:8431 then :8446-8447). Runs on a copy of the morning stream so the
  # pinned litter/crafting sequence does not move; the shop draws stay
  # deterministic from the same seed (same seam as the family pass above).
  if world.state.shopPlayerItems.len > 0:
    var shopRng = world.rng
    discard world.state.advanceShopLocations(shopRng)
  # CrabPot.DayUpdate (CrabPot.cs:351-449) runs from the location's DayUpdate
  # on the same shared morning stream. Each pot uses its own location's water
  # types; the Farm map property is the only ocean override the port models
  # (Farm.cs:609-622), plus the Beach convention.
  if world.state.crabPots.len > 0:
    let hasLuremaster = LuremasterProfession in world.state.farmer.professions
    let hasMariner = MarinerProfession in world.state.farmer.professions
    for pot in world.state.crabPots.mitems:
      let ocean = pot.location == "Beach" or
        (pot.location == "Farm" and
         world.dayUpdateMap.properties.hasKey("FarmOceanCrabPotOverride"))
      let waterTypes = crabPotWaterTypes(pot.location, ocean)
      discard crabPotDayUpdate(pot, world.rng, world.fishing.fishTable,
                               waterTypes, hasLuremaster, hasMariner)
  # Farm terrain first: crop newDay (season death/growth), winter cleanup and
  # HoeDirt water retention. Litter respawn follows (Farm.DayUpdate), and only
  # then does outdoor rain water the soil (Game1.cs:8490-8507).
  # Tree seed spread mutates the terrain dictionary in vanilla, so collect the
  # new tiles during the pass (a seq append while iterating would invalidate
  # the iterator) and add them afterwards.
  var spreadTrees: seq[tuple[x, y: int, treeType: string]]
  let updateMap = world.dayUpdateMap
  let fruitContent = world.content.fruitTrees
  proc fruitInSeason(tree: FruitTreeState): bool =
    ## FruitTree.IsInSeasonHere (FruitTree.cs:667-686): a Greenhouse-like
    ## location ignores seasons, otherwise Data/FruitTrees Seasons must match.
    if world.state.farm.seedsIgnoreSeasons:
      return true
    if not fruitContent.hasKey(tree.treeId):
      return false
    world.state.date.season in fruitContent[tree.treeId].seasons
  proc fruitGrowthBlocked(tree: FruitTreeState): bool =
    ## FruitTree.IsGrowthBlocked (FruitTree.cs:464-499): any surrounding tile
    ## with an object or a terrain feature other than HoeDirt/Grass blocks it.
    for dx in -1 .. 1:
      for dy in -1 .. 1:
        if dx == 0 and dy == 0:
          continue
        let x = tree.tileX + dx
        let y = tree.tileY + dy
        if world.state.farm.objectIndexAt(x, y) >= 0:
          return true
        if world.state.farm.dirtIndexAt(x, y) >= 0 or
           world.state.farm.grassIndexAt(x, y) >= 0:
          continue
        if world.state.farm.terrainFeatureAt(x, y):
          return true
    false
  proc fruitItem(tree: FruitTreeState): string =
    ## The first Data/FruitTrees Fruit row whose season gate matches.
    if not fruitContent.hasKey(tree.treeId):
      return ""
    let season = ord(world.state.date.season)
    for drop in fruitContent[tree.treeId].fruits:
      if drop.season < 0 or drop.season == season:
        return drop.itemId
    ""
  proc onSpread(x, y: int, treeType: string) =
    spreadTrees.add (x, y, treeType)
  world.state.farm.updateDay(world.rng, world.state.date.season,
                             dayOfMonth = world.state.date.day,
                             daysPlayed = world.state.daysPlayed,
                             isWater = proc(x, y: int): bool =
                               updateMap.hasTileProperty("Back", x, y, "Water"),
                             treeCanSpread = proc(x, y: int): bool =
                               updateMap.isTileOnMap(x, y) and
                               not isNoSpawnTile(updateMap,
                                                 world.state.buildings, x, y) and
                               updateMap.isTilePassable(x, y) and
                               not updateMap.hasTileProperty("Back", x, y,
                                                             "Water") and
                               not world.state.farm.terrainFeatureAt(x, y) and
                               world.state.farm.objectIndexAt(x, y) < 0,
                             onTreeSpread = onSpread,
                             fruitTreeInSeason = fruitInSeason,
                             fruitTreeGrowthBlocked = fruitGrowthBlocked,
                             fruitTreeItem = fruitItem)
  for spread in spreadTrees:
    world.state.farm.trees.add TreeState(tileX: spread.x, tileY: spread.y,
                                         treeType: spread.treeType,
                                         growthStage: 0, health: 10.0)
  # GameLocation.DayUpdate walks terrain features first and objects afterwards
  # (GameLocation.cs:5098-5138), so sprinklers water the fresh post-growth
  # HoeDirt for the new day. A rainy morning already waters everything in the
  # rain pass below, and Object.DayUpdate skips sprinklers then
  # (Object.cs:1741-1744).
  world.state.farm.sprinklerDayUpdate(world.dayUpdateMap, world.state.isRaining)
  # GameLocation.seasonUpdate: a real outdoor season change removes spawned
  # forage objects (GameLocation.cs:16324-16340). The typed runtime list is
  # cleared; the retained DOM nodes are removed when the save is written.
  discard seasonUpdate(world.state.farm.forage, previousSeason,
                       world.state.date.season)
  # Farm.DayUpdate beach-farm forage (Farm.cs:380-465) runs before the forest
  # loop and the litter tail. The host sets spawnsBeachForage from the map.
  if world.state.farm.spawnsBeachForage:
    let map = world.dayUpdateMap
    discard spawnBeachFarmForage(
      world.state.farm, world.rng, world.state.date.season,
      world.state.daysPlayed, world.state.uniqueIdForThisGame,
      map.width, map.height,
      proc(x, y: int): bool = canPlaceHere(world.state.farm, map,
                                          world.state.buildings, x, y),
      proc(x, y: int): bool = map.tileAt("AlwaysFront", x, y).present,
      proc(x, y: int): bool =
        map.effectiveTileProperty("Back", x, y, "BeachSpawn").len > 0,
      proc(x, y: int): bool =
        map.effectiveTileProperty("Back", x, y, "Type") == "Grass",
      world.state.farm.beachFarmSpawns)
  discard respawnFarmLitter(world.state.farm, world.dayUpdateMap,
                            world.state.buildings,
                            world.state.date, world.state.isRaining,
                            world.rng)
  # Farm.DayUpdate's forage loop (Farm.cs:465-536) runs for farms that spawn
  # forage (Forest Farm / map property). The standard Farm keeps the flag off,
  # so it consumes no draws and its litter sequence is unchanged.
  if world.state.farm.spawnsForage and world.state.date.season != Winter:
    let map = world.dayUpdateMap
    discard spawnFarmForage(world.state.farm.forage, world.state.date.season,
      map.width, map.height,
      proc(x, y: int): bool =
        map.effectiveTileProperty("Back", x, y, "Type") == "Grass" and
          not map.tileAt("AlwaysFront", x, y).present and
          canPlaceHere(world.state.farm, map, world.state.buildings, x, y),
      world.rng)
  # Farm.cs:517-540: mountain-farm ores, fall mushroom trees, crows, grass.
  let farmMap = world.dayUpdateMap
  let oreRect = world.state.farm.mountainOreRect
  if oreRect.width > 0:
    discard doDailyMountainFarmUpdate(
      world.state.farm, world.rng, oreRect.x, oreRect.y,
      oreRect.width, oreRect.height, world.state.farmer.miningLevel,
      proc(x, y: int): bool =
        farmMap.effectiveTileProperty("Back", x, y, "Type") == "Dirt",
      proc(x, y: int): bool =
        canPlaceHere(world.state.farm, farmMap, world.state.buildings, x, y))
  discard spawnFallMushroomTree(world.state.farm, world.rng,
                                world.state.date.season, world.state.date.day)
  discard addCrows(world.state.farm, world.rng)
  discard handleGrassGrowth(
    world.state.farm, world.rng, world.state.date.day,
    isSpring = world.state.date.season == Spring,
    isWinter = world.state.date.season == Winter,
    daysPlayed = world.state.daysPlayed,
    mapWidth = farmMap.width, mapHeight = farmMap.height,
    meadowlandsFarm = world.state.farm.meadowlandsFarm,
    canPlaceGrass = proc(x, y: int): bool =
      farmMap.isTileOnMap(x, y) and
        not farmMap.hasTileProperty("Back", x, y, "Water") and
        farmMap.effectiveTileProperty("Back", x, y, "Diggable").len > 0 and
        not isNoSpawnTile(farmMap, world.state.buildings, x, y) and
        farmMap.isTilePassable(x, y) and
        world.state.farm.objectIndexAt(x, y) < 0 and
        not world.state.farm.terrainFeatureAt(x, y),
    isBlocked = proc(x, y: int): bool =
      not farmMap.isTileOnMap(x, y) or not farmMap.isTilePassable(x, y) or
        farmMap.hasTileProperty("Back", x, y, "Water"),
    isDiggable = proc(x, y: int): bool =
      farmMap.isTileOnMap(x, y) and
        farmMap.effectiveTileProperty("Back", x, y, "Diggable").len > 0,
    isNoSpawn = proc(x, y: int): bool =
      isNoSpawnTile(farmMap, world.state.buildings, x, y))
  # Game1 rain pass: after every location's DayUpdate (and therefore after the
  # Farm litter spawn), outdoor raining locations water each HoeDirt unless it
  # is invisible (state 2). The port only simulates the outdoor Farm.
  if world.state.isRaining:
    for dirt in world.state.farm.terrain.mitems:
      if dirt.state != DirtInvisible:
        dirt.state = DirtWatered
  # Farmer.resetForNewDay clears hasMoved (Farmer.cs:3640), so the next sleep
  # prompt requires another real movement.
  world.hasMoved = false

proc overnightMachineMinutes(timeWentToSleep: int): int =
  ## Utility.CalculateMinutesUntilMorning for callers that know the sleep time.
  ## A negative time is the compatibility sentinel for old callers that have
  ## not threaded the clock yet; it skips the overnight machine pass instead of
  ## guessing a wrong number of minutes.
  if timeWentToSleep < 0:
    return 0
  calculateMinutesUntilMorning(timeWentToSleep)

proc sleep*(world: FarmWorld, timeWentToSleep = -1): bool =
  ## Sleep at the parsed single bed. The PC loader resumes at lastSleepLocation
  ## and the GetBedSpot lastSleepPoint; the runtime wake position uses the
  ## vanilla ShiftPositionForBed left-side predicate and Y+32/facing.
  if not world.canSleep:
    return false
  let bed = world.bedFurniture.get
  let spot = bed.getBedSpot
  let wake = shiftPositionForBed(bed,
    proc(tx, ty: int): bool = world.bedsideClear(tx, ty))
  world.advanceToNextDay(overnightMachineMinutes(timeWentToSleep))
  world.state.farmer.lastSleepLocation = "FarmHouse"
  world.state.farmer.lastSleepPointX = spot.x
  world.state.farmer.lastSleepPointY = spot.y
  world.state.farmer.positionX = float32(wake.x)
  world.state.farmer.positionY = float32(wake.y)
  world.state.farmer.facing = wake.facing
  true

proc passOutFee(world: FarmWorld, locationName: string): int64 =
  ## performPassoutWarp's fee (Farmer.cs:5868-5876). Safe locations and maps
  ## carrying a non-empty PassOutSafe property are exempt; otherwise the fee is
  ## Min(LocationContexts.Default.MaxPassOutCost, Money / 10). The cap comes
  ## from world.maxPassOutCost (ps3_main copies the loaded Default value); an
  ## older dump without it leaves none and no fee is charged.
  let safe = locationName == "FarmHouse" or
             locationName == "IslandFarmHouse" or
             locationName == "Cellar" or
             world.map.properties.getOrDefault("PassOutSafe", "").len > 0
  if safe or world.maxPassOutCost.isNone:
    return 0
  let cap = world.maxPassOutCost.get
  if cap < 0:
    return 0
  min(int64(cap), world.state.farmer.money div 10)

proc passOut*(world: FarmWorld, locationName: string,
              timeWentToSleep = -1): bool =
  ## Faithful single-player pass-out hand-off: performPassoutWarp moves the
  ## farmer to the FarmHouse bed before PassOutNewDay records lastSleep* and
  ## runs the same day advance as sleep. The visible wake then applies the
  ## ordinary ShiftPositionForBed rule (bed edge, Y+32/facing), just like the
  ## sleep path. With no persisted bed the old same-tile hand-off is the
  ## explicit fallback.
  ##
  ## The map/location switch itself belongs to the caller (ps3_main owns the
  ## loaded location); this proc only warps the coordinates and records
  ## FarmHouse. Hospital/bed-choice, mail and "found by someone" stay seams.
  let bed = world.bedFurniture
  if bed.isSome:
    let b = bed.get
    let spot = b.getBedSpot
    # performPassoutWarp: Position = bed spot before the new day.
    world.state.farmer.positionX = float32(spot.x * TileSize)
    world.state.farmer.positionY = float32(spot.y * TileSize)
    # PassOutNewDay reads the already-warped location/tile.
    world.state.farmer.lastSleepLocation = "FarmHouse"
    world.state.farmer.lastSleepPointX = spot.x
    world.state.farmer.lastSleepPointY = spot.y
    world.advanceToNextDay(overnightMachineMinutes(timeWentToSleep))
    let fee = passOutFee(world, locationName)
    if fee > 0:
      world.state.farmer.money -= fee
    # ApplyWakeUpPosition: the same shifted bed-edge placement as sleep.
    let wake = shiftPositionForBed(b,
      proc(tx, ty: int): bool = world.bedsideClear(tx, ty))
    world.state.farmer.positionX = float32(wake.x)
    world.state.farmer.positionY = float32(wake.y)
    world.state.farmer.facing = wake.facing
  else:
    # No persisted bed to warp to: keep the previous same-tile behavior and
    # record where the farmer fell, so a save still resumes somewhere valid.
    let tile = tileForStanding(int(world.state.farmer.positionX),
                               int(world.state.farmer.positionY))
    world.state.farmer.lastSleepLocation = locationName
    world.state.farmer.lastSleepPointX = tile.x
    world.state.farmer.lastSleepPointY = tile.y
    world.advanceToNextDay(overnightMachineMinutes(timeWentToSleep))
    let fee = passOutFee(world, locationName)
    if fee > 0:
      world.state.farmer.money -= fee
  # advanceToNextDay clears the flag for the new day; mark the transition after
  # it so the caller can distinguish a collapse from a normal sleep.
  world.passedOut = true
  true

# --- gift giving ----------------------------------------------------------

type
  GiftResult* = object
    ## One offering of the selected inventory item to an NPC.
    attempted*: bool      ## there was an item in the selected slot
    outcome*: GiftOutcome
    npcName*: string
    itemName*: string
    reaction*: string     ## dialogue line to show ("" when nothing to say)

proc giftReaction*(taste: GiftTaste): string =
  ## Stand-in reaction lines until assetdump emits Data/NPCGiftTastes: in
  ## vanilla the reaction is the even entry of each NPC's taste string
  ## (NPC.cs:5039-5059) plus AcceptGift_* dialogue overrides, neither of which
  ## the port has yet. A case, not an array: GiftTaste carries vanilla's
  ## non-consecutive codes and cannot index an array.
  case taste
  of gtLove: "This is exactly what I hoped for! Thank you!"
  of gtLike: "Oh, that's a lovely gift. Thank you!"
  of gtDislike: "Hmm... I'm not sure what to do with this."
  of gtHate: "Why would you give me this?"
  of gtStardropTea: "Stardrop tea! I feel warmer already."
  of gtNeutral: "A gift? Thank you."

proc isGiftableItem*(item: ItemStack): bool =
  ## Vanilla hands `who.ActiveObject` to the NPC and that is null for a Tool,
  ## so only Objects are gifted (NPC.cs:2383-2402, :2781-2786). The port keeps
  ## the XML xsi:type in itemType; big craftables are Objects in vanilla
  ## (Object with bigCraftable = true), just a separate id space here.
  item.itemType == "Object" or item.itemType == "BigCraftable"

proc giftToNpc*(world: FarmWorld, npcName: string,
                birthday = false, spouse = false,
                datable = false,
                itemTags: openArray[string] = [],
                reactionLookup: proc(key: string): string = nil): GiftResult =
  ## Offers the item in the selected slot to `npcName`: applies the gift
  ## through sim/gifting, consumes the item when accepted and returns the
  ## reaction line. Mirrors NPC.tryToReceiveActiveObject's gift branch
  ## (NPC.cs:2383-2402, :2781-2786); the caller gives it priority over the
  ## conversation, like the vanilla checkAction order.
  ##
  ## `reactionLookup` resolves a dialogue key against the speaker's sheet.
  ## When supplied, the accepted-gift line follows NPC.GetGiftReaction's key
  ## order (item id -> taste tag + context tag -> context tag -> taste tag ->
  ## generic) and a divorced NPC uses RejectGift_Divorced. Without it the
  ## generic taste line stays.
  result.npcName = npcName
  let slot = world.state.farmer.currentToolIndex
  if slot < 0 or slot >= world.state.farmer.inventory.slots.len or
     world.state.farmer.inventory.slots[slot].isNone:
    return
  let item = world.state.farmer.inventory.slots[slot].get
  # A tool is not a gift: never consume it, never touch friendship. Not
  # attempted, so the host falls back to the conversation.
  if not isGiftableItem(item):
    return
  result.attempted = true
  result.itemName = item.name
  var friendship = world.state.friendships.getOrDefault(npcName)
  # The spouse flag is the married friendship status (only the spouse carries
  # Married in friendshipData), and Book_Friendship is a player stat
  # (Farmer.cs:5565-5582). Both feed changeFriendship inside giveGift.
  let isSpouse = spouse or friendship.status == friendMarried
  let bookFriendship =
    world.state.farmer.playerStats.getOrDefault("Book_Friendship", 0) != 0
  result.outcome = giveGift(friendship, world.state.farmer.inventory, slot,
                            world.content.giftTastes, npcName,
                            birthday = birthday, spouse = isSpouse,
                            datable = datable, bookFriendship = bookFriendship,
                            today = some(world.state.date), itemTags = itemTags)
  if result.outcome.accepted:
    # Written only on acceptance: vanilla creates the entry after the limit
    # check passes (NPC.cs:2391-2394).
    world.state.friendships[npcName] = friendship
    # Farmer.onGiftGiven (Farmer.cs:3154-3166) records accepted non-big-
    # craftable gifts; the count is what reveals the taste in ProfileMenu.
    if item.itemType != "BigCraftable":
      recordGiftGiven(world.state, npcName, item.itemId)
    result.reaction = giftReaction(result.outcome.taste)
    if reactionLookup != nil:
      for key in giftReactionKeys(result.outcome.taste,
                                  qualifiedItemId(item), itemTags, birthday):
        let line = reactionLookup(key)
        if line.len > 0:
          result.reaction = line
          break
  else:
    let refused = refusalDialogueKey(result.outcome.refusal)
    let refusedLine =
      if reactionLookup != nil and refused.len > 0: reactionLookup(refused)
      else: ""
    result.reaction =
      case result.outcome.refusal
      of grDailyLimit: npcName & " already got a gift today."
      of grWeeklyLimit: npcName & " already got two gifts this week."
      of grDivorced:
        if refusedLine.len > 0: refusedLine
        else: npcName & " doesn't want gifts from you anymore."
      else: ""
