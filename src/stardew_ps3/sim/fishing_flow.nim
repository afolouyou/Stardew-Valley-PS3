## The fishing flow: rod in hand -> cast -> bite -> BobberBar -> catch.
##
## Pure simulation on top of ./fishing (the state machine and the minigame) and
## the world state (inventory, fishCaught, fishing XP). Everything is driven by
## the fixed 60 Hz step with no deltaTime, exactly like the BobberBar.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   StardewValley.Tools/FishingRod.cs   cast, bite, minigame start, catch
##   StardewValley.Menus/BobberBar.cs    the bar itself (see ./fishing)
##   StardewValley/GameLocation.cs      spot selection (see ./fishing.chooseFish)
##   StardewValley/Farmer.cs            fishCaught + XP persistence
##
## Leaf module beside ./world: imports only sim/content modules, never render,
## ui or platform.

import std/[options, sets, strutils, tables]
import ../content/[data, map]
import ./[calendar, collision, event_script, fishing, fish_pond, items, model, professions, rng, skills, types]

const
  StepMs* = 1000.0 / 60.0
    ## One fixed step in milliseconds (FixedStepSeconds at 60 Hz).
  CastPowerPerMs* = 0.001
    ## castingTimerSpeed, FishingRod.cs:2027.
  CastMaxTiles* = 10
    ## MVP reach: the bobber flies 2..10 tiles depending on the power. Vanilla
    ## uses the landing point and isTileFishable (FishingRod.cs:411-413).
  RecastDelayMs* = 200.0
    ## doneFishing returns movement after a short pause
    ## (FishingRod.cs:1744, :2304-2353).

proc isRodItem*(item: ItemStack): bool =
  ## The equipped tool is a fishing rod (FishingRod.cs, Tool type). itemType
  ## is the XML xsi:type; the id suffix covers hand-written fixtures.
  item.itemType == "FishingRod" or item.itemId.endsWith("Rod")

proc isRodSelected*(world: FarmWorld): bool =
  let item = world.selectedItem
  item.isSome and isRodItem(item.get)

proc attachmentSlots*(rod: ItemStack): int =
  ## FishingRod(numAttachmentSlots): bamboo and training rods have none, the
  ## fiberglass rod one (bait) and the iridium rod two (bait + tackle)
  ## (FishingRod.cs:345-349, :1075-1084).
  case rod.upgradeLevel
  of 2: 1
  of 3: 2
  else: 0

proc rodAttachments*(world: FarmWorld): tuple[baitId: string,
                                               bobbers: seq[string]] =
  ## The bait and tackle the rod would carry. The port has no attachment menu,
  ## so the first inventory bait (category -21) and tackles (category -22)
  ## stand in for FishingRod.attachments, bounded by the rod's slot count
  ## (:1075-1084). Read-only: nothing is consumed here.
  let rod = world.selectedItem
  if rod.isNone:
    return
  let slots = attachmentSlots(rod.get)
  if slots <= 0:
    return
  for slot in world.state.farmer.inventory.slots:
    if slot.isNone:
      continue
    let item = slot.get
    if item.category == -21 and result.baitId.len == 0:
      result.baitId = item.qualifiedId
      if slots < 2:
        break
    elif item.category == -22 and result.bobbers.len < slots - 1:
      result.bobbers.add item.qualifiedId
      if result.bobbers.len >= slots - 1:
        break

proc isWaterTile*(map: GameMap, x, y: int): bool =
  ## GameLocation.isWaterTile for the port's map model: the Water tile
  ## property on either layer the world draws.
  map.hasTileProperty("Back", x, y, "Water") or
    map.hasTileProperty("Buildings", x, y, "Water")

proc distanceToLand*(map: GameMap, tileX, tileY: int): int =
  ## FishingRod.distanceToLand (FishingRod.cs:851-889): grow a rectangle from
  ## 3x3 until a border tile is land (or off the map), return width/2 - 1,
  ## capped at 5 (6 - 1 when the rectangle reached 13 wide).
  var width = 3
  while width <= 11:
    let left = tileX - width div 2
    let top = tileY - width div 2
    var found = false
    for i in 0 ..< width:
      for (x, y) in [(left + i, top), (left + i, top + width - 1),
                    (left, top + i), (left + width - 1, top + i)]:
        if not map.isTileOnMap(x, y) or map.isWaterTile(x, y):
          continue
        found = true
        break
      if found:
        break
    if found:
      return width div 2 - 1
    width += 2
  if width > 11:
    return 6 - 1
  0

proc fishPondAt*(world: FarmWorld, x, y: int): int =
  ## Index of the Fish Pond occupying a tile, or -1. FishPond is a Building;
  ## its footprint is tileX..tileX+tilesWide-1 by tileY..tilesHigh-1.
  for i, building in world.state.buildings:
    if "Fish Pond" notin building.buildingType and
       "FishPond" notin building.buildingType:
      continue
    if x >= building.tileX and x < building.tileX + building.tilesWide and
       y >= building.tileY and y < building.tileY + building.tilesHigh:
      return i
  -1

proc castTarget*(world: FarmWorld, power: float64): tuple[x, y, depth: int] =
  ## The MVP cast: walk along the facing direction up to the power-scaled
  ## reach and stop on the first water tile. Land blocks the line
  ## (GameLocation.isTileFishable, FishingRod.cs:411-413). Returns (-1, -1, 0)
  ## when there is no water in reach; `depth` is distanceToLand at the bobber.
  let dir = directionVector(Direction(world.state.farmer.facing))
  let start = tileForStanding(int(world.state.farmer.positionX),
                              int(world.state.farmer.positionY))
  let reach = 2 + int(power * float64(CastMaxTiles - 2))
  for distance in 1 .. reach:
    let x = start.x + dir.x * distance
    let y = start.y + dir.y * distance
    if not world.map.isTileOnMap(x, y):
      break
    if world.map.isWaterTile(x, y):
      return (x, y, world.map.distanceToLand(x, y))
    if not world.map.isTilePassable(x, y):
      break
  (-1, -1, 0)

proc biteParams(world: FarmWorld, firstCast: bool): BiteParams =
  ## Everything calculateTimeUntilFishingBite reads (FishingRod.cs:805-836):
  ## level, equipped bait and the spinner tackle bonuses
  ## (687 Dressed Spinner 10000 ms, 686 Spinner 5000 ms).
  let attachments = world.rodAttachments()
  var tackleBonus = 0
  for tackle in attachments.bobbers:
    if tackle == "(O)687":
      tackleBonus += 10000
    elif tackle == "(O)686":
      tackleBonus += 5000
  BiteParams(fishingLevel: world.state.farmer.fishingLevel,
             bait: attachments.baitId, tackleBonus: tackleBonus,
             isFirstCast: firstCast)

proc splashAt*(world: FarmWorld): FishSplashState =
  ## The current location's fish splash point (GameLocation.fishSplashPoint,
  ## GameLocation.cs:302-307). Runtime only.
  world.fishing.splashPoints.getOrDefault(world.fishingLocation)

proc splashDivisorAt*(world: FarmWorld, bobberX, bobberY: int): int =
  ## FishingRod.cs:425-438: the splash multiplier for a bobber landing on the
  ## splash tile (4), or next to it during a frenzy (2); 0 without a splash.
  splashDivisorAt(world.splashAt, bobberX, bobberY)

proc totalDays*(date: GameDate): int =
  ## WorldDate.GetDaysPlayed (WorldDate.cs:262-265), zero-based.
  ((date.year - 1) * 4 + ord(date.season)) * 28 + (date.day - 1)

proc fishSpawnContext*(world: FarmWorld, bobberX, bobberY,
                       waterDepth: int): FishSpawnContext =
  ## Everything GetFishFromLocationData reads from the world for one bobber
  ## tile (GameLocation.cs:13963-14060). Shared by the nibble hook and the
  ## fish-frenzy splash so both select with the same rules.
  var caught: Table[string, int]
  for entry in world.state.farmer.fishCaught:
    caught[entry.itemId] = entry.count
  FishSpawnContext(
    season: world.state.date.season,
    timeOfDay: world.timeOfDay,
    dayOfMonth: world.state.date.day,
    fishingLevel: world.state.farmer.fishingLevel,
    raining: world.state.isRaining,
    bobberX: bobberX, bobberY: bobberY,
    playerX: int(world.state.farmer.positionX) div 64,
    playerY: int(world.state.farmer.positionY) div 64,
    waterDepth: waterDepth,
    luckLevel: world.state.farmer.luckLevel,
    dailyLuck: effectiveDailyLuck(world.state),
    uniqueIdForGame: world.state.uniqueIdForThisGame,
    fishCaughtCounts: caught,
    tutorialCatch: world.state.farmer.fishCaught.len == 0)

proc chooseSplashFish(world: FarmWorld, rng: var CompatRandom, waterDepth,
                      tileX, tileY: int): Option[FishEntry] =
  ## The fish-frenzy spawn's getFish call (GameLocation.cs:13709-13714). The
  ## port uses its own fish selection with the shared ten-minute RNG; vanilla
  ## passes `random.Next(500)` as millisecondsAfterNibble and lets
  ## GetFishFromLocationData draw from Game1.random. Same rules, different
  ## stream position, which is documented rather than hidden.
  let ctx = world.fishSpawnContext(tileX, tileY, waterDepth)
  if world.fishing.locationFish.len > 0:
    chooseFishFromSpawns(world.fishing.fishTable, world.fishing.locationFish,
                         rng, ctx)
  else:
    chooseFish(world.fishing.fishTable, rng, world.fishingLocation,
               ctx.season, ctx.timeOfDay, ctx.fishingLevel,
               raining = ctx.raining)

proc frenzyFishEntry*(table: FishTable, qualifiedId: string): Option[FishEntry] =
  ## The hooked entry for a frenzy fish. Data/Fish should know the id; a table
  ## without it still yields a usable entry so the catch keeps the item id.
  let bare = bareItemId(qualifiedId)
  if table.hasKey(bare):
    some(table[bare])
  elif bare.len > 0:
    some(FishEntry(itemId: bare, name: bare))
  else:
    none(FishEntry)

type
  FishSplashContext* = object
    ## Host facts the fish-splash ten-minute update reads besides the map.
    location*: string      ## Data/Locations name of the current map
    outdoors*: bool
    isFarm*: bool
    farmType*: int         ## Game1.whichFarm (Riverland = 1)
    festivalDay*: bool
    fishCaughtCount*: int
    fishingLevel*: int
    season*: Season
    raining*: bool

  FishSplashResult* = object
    ## What changed, for the host's sound and the tests.
    spawned*: bool
    cleared*: bool
    frenzyFish*: string

proc isOpenWater(map: GameMap, x, y: int): bool =
  ## GameLocation.isOpenWater (GameLocation.cs:13251-13263), map half: water,
  ## no bridge tile on Buildings. The objects half is checked by the caller.
  if not map.isWaterTile(x, y):
    return false
  not map.hasTilePropertyAnywhere("Buildings", x, y, "Bridge")

proc updateFishSplashPoint*(world: FarmWorld, rng: var CompatRandom,
                            ctx: FishSplashContext): FishSplashResult =
  ## GameLocation.performTenMinuteUpdate's fish-splash block
  ## (GameLocation.cs:13686-13728), driven by the same ten-minute Random as the
  ## ore-pan update (Utility.CreateDaySaveRandom(timeOfDay, map width)).
  ##
  ## `ctx` supplies the location identity and the few host facts the port does
  ## not keep on FarmWorld. The frenzy-fish selection is the documented MVP
  ## above; everything else (draw order, thresholds, probabilities, timer) is
  ## vanilla's.
  result = FishSplashResult()
  if not ctx.outdoors or ctx.location.len == 0:
    return
  var splash = world.fishing.splashPoints.getOrDefault(ctx.location)
  let today = totalDays(world.state.date)
  if splash.day != today:
    # GameLocation.DayUpdate clears the splash at 5242-5244.
    splash = FishSplashState(day: today)
  let minutes = minutesBetweenTimes(splash.timeOfDay, world.timeOfDay)
  let frenzy = splash.frenzyFish.len > 0
  if not splash.active and rng.nextBool() and
     (not ctx.isFarm or ctx.farmType == 1):
    for _ in 0 ..< 2:
      let x = int(rng.nextInt(0, int32(world.map.width)))
      let y = int(rng.nextInt(0, int32(world.map.height)))
      if not isOpenWater(world.map, x, y) or
         world.map.hasTilePropertyAnywhere("Back", x, y, "NoFishing"):
        continue
      var occupied = false
      for machine in world.state.machines:
        if machine.tileX == x and machine.tileY == y:
          occupied = true
          break
      if occupied:
        continue
      let depth = distanceToLand(world.map, x, y)
      if depth <= 1 or depth >= 5:
        continue
      if rng.nextDouble() < (if ctx.location == "Beach": 0.008 else: 0.01) and
         today > 3 and
         ctx.location in ["Town", "Mountain", "Forest", "Beach"] and
         world.timeOfDay < 2300 and
         (ctx.fishCaughtCount > 2 or today > 14) and
         not ctx.festivalDay:
        let fish = chooseSplashFish(world, rng, depth, x, y)
        if fish.isSome and not fish.get.isTrap:
          splash.frenzyFish = "(O)" & fish.get.itemId
          result.frenzyFish = splash.frenzyFish
      splash.timeOfDay = world.timeOfDay
      splash.x = x
      splash.y = y
      splash.active = true
      splash.day = today
      result.spawned = true
      break
  elif splash.active and
       rng.nextDouble() < 0.1 + float64(minutes) / 1800.0 and
       minutes > (if frenzy: 120 else: 60):
    splash = FishSplashState(day: today)
    result.cleared = true
  world.fishing.splashPoints[ctx.location] = splash

proc catchExperience*(difficulty, behavior: int, perfect = false,
                       treasure = false, boss = false): int =
  ## XP of one catch, verbatim from doPullFishFromWater
  ## (FishingRod.cs:1190-1201):
  ##   int num5 = Math.Max(1, (num2 + 1) * 3 + num3 / 3);
  ##   if (treasure) num5 += (int)((float)num5 * 1.2f);
  ##   if (perfect)  num5 += (int)((float)num5 * 1.4f);
  ##   if (boss)     num5 *= 5;
  ## The perfect bonus is ADDED to the base (a perfect catch grants ~2.4x),
  ## it does not replace the base with 1.4x.
  result = max(1, (difficulty + 1) * 3 + behavior div 3)
  if treasure:
    result += int(float32(result) * 1.2'f32)
  if perfect:
    result += int(float32(result) * 1.4'f32)
  if boss:
    result *= 5

proc rollTreasureLoot*(rng: var CompatRandom, clearWaterDistance,
                       fishingLevel, luckLevel: int,
                       dailyLuck: float64, spring = false,
                       onBeach = false, hasWildBait = false,
                       lostBooksFound = 0,
                       hasLostBookMail = false): seq[ItemStack] =
  ## FishingRod.openTreasureMenuEndFunction loot loop (:2547-2885), MVP subset.
  ## Implemented with vanilla's draw order and constants for the common
  ## branches; content that needs systems the port lacks (QI beans, mystery
  ## boxes, mastery, golden treasure, lost books, archaeology, special items)
  ## is skipped and documented rather than invented. The fallback bait at
  ## :2841-2844 keeps the chest non-empty.
  var multiplier = 1.0'f32
  while rng.nextDouble() <= float64(multiplier):
    multiplier *= 0.4'f32
    # :2561-2564 spring dandelions outside the Beach.
    if spring and not onBeach and rng.nextDouble() < 0.1:
      result.add initItemStack("Object", "273", int(rng.nextInt(2, 6)) +
        (if rng.nextDouble() < 0.25: 5 else: 0))
    case int(rng.nextInt(4))
    of 0:
      # :2620-2648 geodes / minerals.
      var ids: seq[string]
      if clearWaterDistance >= 4:
        ids.add "384"
      if clearWaterDistance >= 3 and (ids.len == 0 or rng.nextDouble() < 0.6):
        ids.add "380"
      if ids.len == 0 or rng.nextDouble() < 0.6:
        ids.add "378"
      if ids.len == 0 or rng.nextDouble() < 0.6:
        ids.add "388"
      if ids.len == 0 or rng.nextDouble() < 0.6:
        ids.add "390"
      ids.add "382"
      let chosen = ids[int(rng.nextInt(int32(ids.len)))]
      var stack = int(rng.nextInt(2, 7))
      if rng.nextDouble() < 0.05 + float64(luckLevel) * 0.015:
        stack *= 2
      var item = initItemStack("Object", chosen, stack)
      if rng.nextDouble() < 0.05 + float64(luckLevel) * 0.03:
        item.stack *= 2
      result.add item
    of 1:
      # :2649-2666 bait and tackle.
      if clearWaterDistance >= 4 and rng.nextDouble() < 0.1 and
         fishingLevel >= 6:
        result.add initItemStack("Object", "687", 1)
      else:
        # The Wild Bait arm still draws before checking the recipe (:2655).
        let wildRoll = rng.nextDouble()
        if wildRoll < 0.25 and hasWildBait:
          result.add initItemStack("Object", "774", 5 +
            (if rng.nextDouble() < 0.25: 5 else: 0))
        elif rng.nextDouble() < 0.11 and fishingLevel >= 6:
          result.add initItemStack("Object", "SonarBobber", 1)
        elif fishingLevel >= 6:
          result.add initItemStack("Object", "DeluxeBait", 5)
        else:
          result.add initItemStack("Object", "685", 10)
    of 2:
      # :2667-2690 books / artifacts / coal.
      let lostBookRoll = rng.nextDouble()
      if lostBookRoll < 0.1 and lostBooksFound < 21 and hasLostBookMail:
        result.add initItemStack("Object", "102", 1)
      else:
        result.add initItemStack("Object", "382", int(rng.nextInt(1, 3)))
    of 3:
      # :2691-2838 the three-way object table.
      case int(rng.nextInt(3))
      of 0:
        var id = "535"
        var stack = int(rng.nextInt(1, 4))
        if clearWaterDistance >= 4:
          id = $ (537 + (if rng.nextDouble() < 0.4: int(rng.nextInt(-2, 0)) else: 0))
        elif clearWaterDistance >= 3:
          id = $ (536 + (if rng.nextDouble() < 0.4: -1 else: 0))
        var item = initItemStack("Object", id, stack)
        if rng.nextDouble() < 0.05 + float64(luckLevel) * 0.03:
          item.stack *= 2
        result.add item
      of 1:
        if fishingLevel < 2:
          result.add initItemStack("Object", "382", int(rng.nextInt(1, 4)))
        else:
          var id: string
          if clearWaterDistance >= 4:
            id = if rng.nextDouble() < 0.3: "82"
                 elif rng.nextBool(): "64" else: "60"
          elif clearWaterDistance >= 3:
            id = if rng.nextDouble() < 0.3: "84"
                 elif rng.nextBool(): "70" else: "62"
          else:
            id = if rng.nextDouble() < 0.3: "86"
                 elif rng.nextBool(): "66" else: "68"
          var item = initItemStack("Object", id, int(rng.nextInt(1, 3)))
          result.add item
          if rng.nextDouble() < 0.028 * (float64(clearWaterDistance) / 5.0):
            result.add initItemStack("Object", "72", 1)
          if rng.nextDouble() < 0.05:
            result[^1].stack *= 2
      of 2:
        if fishingLevel < 2:
          result.add initItemStack("Object", "770", int(rng.nextInt(1, 4)))
        else:
          let chance = (1.0 + dailyLuck) * (float64(clearWaterDistance) / 5.0)
          if rng.nextDouble() < 0.05 * chance:
            result.add initItemStack("MeleeWeapon", "14", 1)
          if rng.nextDouble() < 0.05 * chance:
            result.add initItemStack("MeleeWeapon", "51", 1)
          if rng.nextDouble() < 0.07 * chance:
            case int(rng.nextInt(3))
            of 0:
              let extra = if rng.nextDouble() < float64(luckLevel) / 11.0: 1 else: 0
              result.add initItemStack("Ring", $(516 + extra), 1)
            of 1:
              let extra = if rng.nextDouble() < float64(luckLevel) / 11.0: 1 else: 0
              result.add initItemStack("Ring", $(518 + extra), 1)
            else:
              result.add initItemStack("Ring", $int(rng.nextInt(529, 535)), 1)
          if rng.nextDouble() < 0.02 * chance:
            result.add initItemStack("Object", "166", 1)
          if fishingLevel > 5 and rng.nextDouble() < 0.001 * chance:
            result.add initItemStack("Object", "74", 1)
          if rng.nextDouble() < 0.01 * chance:
            result.add initItemStack("Object", "127", 1)
          if rng.nextDouble() < 0.01 * chance:
            result.add initItemStack("Object", "126", 1)
          if rng.nextDouble() < 0.01 * chance:
            result.add initItemStack("Ring", "527", 1)
          if rng.nextDouble() < 0.01 * chance:
            result.add initItemStack("Boots", $int(rng.nextInt(504, 514)), 1)
          if result.len == 1:
            result.add initItemStack("Object", "72", 1)
      else: discard
    else: discard
  if result.len == 0:
    # :2841-2844.
    result.add initItemStack("Object", "685", int(rng.nextInt(1, 4)) * 5)

proc addFishCaught(world: FarmWorld, itemId: string, size: int) =
  ## Farmer.caughtFish (Farmer.cs:2993-3024): count + max size per item id.
  for entry in world.state.farmer.fishCaught.mitems:
    if entry.itemId == itemId:
      inc entry.count
      if size > entry.maxSize:
        entry.maxSize = size
      return
  world.state.farmer.fishCaught.add FishCaughtEntry(
    itemId: itemId, count: 1, maxSize: size)

proc consumeBait(world: FarmWorld) =
  ## doneFishing consumes one bait (FishingRod.cs:1749-1782). Tackle
  ## durability (`uses`/maxTackleUses) has no ItemStack field yet, so only the
  ## bait stack is spent; documented rather than silently pretending.
  let attachments = world.rodAttachments()
  if attachments.baitId.len == 0:
    return
  for slot in world.state.farmer.inventory.slots.mitems:
    if slot.isSome and slot.get.qualifiedId == attachments.baitId:
      var item = slot.get
      dec item.stack
      slot = if item.stack <= 0: none(ItemStack) else: some(item)
      return

proc catchFish*(world: FarmWorld): ActionResult =
  ## pullFishFromWater (FishingRod.cs:1104-1203): create the fish item, put it
  ## in the inventory, update fishCaught and grant fishing XP. Size and quality
  ## come from the BobberBar (BobberBar.cs:181-200, :619-622), and the treasure
  ## flag from the chest.
  let fish = world.fishing.hookedFish
  let bar = world.fishing.bar
  var stack = initItemStack("Object", fish.itemId, 1, quality = bar.fishQuality)
  stack.name = fish.name
  let objectData = world.content.objectById(fish.itemId)
  if objectData.isSome:
    stack.applyObjectData(objectData.get)
    stack.quality = bar.fishQuality
  # Fisher (6) +25% and Angler (8) +50% on fish sale price, plus quality
  # (Object.sellToStorePrice -> getPriceAfterMultipliers, Object.cs:7304-7308).
  stack.salePriceOverride =
    professionAwareSellPrice(world.state.farmer.professions, stack)
  let remainder = world.state.farmer.inventory.add(stack)
  if remainder > 0:
    # Vanilla opens an ItemGrabMenu; the MVP reports instead of dropping.
    return ActionResult(kind: actionBlocked,
                        message: "Inventory full, the " & fish.name & " got away")
  let size = max(1, bar.fishSize)
  world.addFishCaught("(O)" & fish.itemId, size)
  let xp = catchExperience(fish.difficulty, ord(fish.behavior),
                           perfect = bar.perfect, treasure = bar.treasureCaught,
                           boss = bar.bossFish)
  discard world.state.farmer.gainExperience(skFishing, xp)
  # Keep the level derived from XP (the old direct assignment did the same;
  # a hand-written save can carry a level that does not match its XP).
  world.state.farmer.fishingLevel =
    levelForFishingXp(world.state.farmer.fishingExperience)
  # The treasure chest opens after the fish is pulled in (:2368-2390): its loot
  # goes to the host's ItemGrabMenu, not to the player's bag.
  world.fishing.treasureLoot = @[]
  if bar.treasureCaught:
    world.fishing.treasureLoot = rollTreasureLoot(
      world.rng, world.fishing.clearWaterDistance,
      world.state.farmer.fishingLevel, world.state.farmer.luckLevel,
      effectiveDailyLuck(world.state),
      spring = world.state.date.season == Spring,
      onBeach = world.fishingLocation == "Beach",
      hasWildBait = world.state.farmer.knownRecipes.contains("Wild Bait"),
      lostBooksFound = 0,
      hasLostBookMail = world.state.farmer.mail.received.contains(
        "lostBookFound"))
  world.consumeBait()
  ActionResult(kind: actionFishCaught, tileX: world.fishing.bobberX,
               tileY: world.fishing.bobberY, items: @[stack],
               message: "Caught " & fish.name & " (+" & $xp & " XP)")

proc fishingStep*(world: FarmWorld, input: PlayerInput): ActionResult =
  ## One fixed tick of the rod flow. Callers only invoke it when the rod owns
  ## the tick (rod selected with use, or a cast already active); the bar
  ## physics then runs inside this proc with the HELD button state
  ## (BobberBar.cs:423, oldPad.X/A down).
  result = ActionResult(kind: actionNone)
  let rodSelected = world.isRodSelected
  var f = world.fishing
  case f.phase
  of fpIdle:
    if rodSelected and input.use:
      f.startCharging()                    # FishingRod.cs:383, :2024
  of fpCastTiming:
    # castingPower ping-pong at 0.001/ms (:2027-2044).
    f.power = max(0.0, min(1.0, f.power + f.powerDir * StepMs * CastPowerPerMs))
    if f.power == 1.0 or f.power == 0.0:
      f.powerDir = -f.powerDir
    if not input.useHeld:                  # release -> startCasting()
      let target = world.castTarget(f.power)
      if target.x < 0:
        f.phase = fpIdle
        result = ActionResult(kind: actionBlocked,
                              message: "No water in reach")
      else:
        f.bobberX = target.x
        f.bobberY = target.y
        f.clearWaterDistance = target.depth
        f.pondIndex = world.fishPondAt(target.x, target.y)
        if f.pondIndex >= 0 and
           world.state.buildings[f.pondIndex].currentOccupants <= 0:
          f.pondIndex = -1
        if f.pondIndex >= 0:
          # FishingRod.cs:806-810: a stocked pond always bites in 1000 ms.
          f.biteTime = FishingMilliseconds
        else:
          var params = world.biteParams(f.firstCast)
          # FishingRod.cs:425-438: a bobber landing on the splash divides the
          # bite time by 4, or by 2 during a fish frenzy. Only this first roll
          # is affected; the nibble re-roll at :2122 does not apply the splash.
          params.splashDivisor = splashDivisorAt(world, f.bobberX, f.bobberY)
          f.biteTime = calculateTimeUntilFishingBite(f.rng, params)
        f.biteAccum = 0
        f.phase = fpWaiting             # cast anim folded into the landing
        result = ActionResult(kind: actionCast, tileX: target.x,
                              tileY: target.y, message: "Cast")
  of fpWaiting:
    f.updateWaiting(StepMs, world.biteParams(false))
    if f.phase == fpNibble:
      result = ActionResult(kind: actionBite, tileX: f.bobberX,
                            tileY: f.bobberY, message: "A bite!")
  of fpNibble:
    if input.use:                          # Cross inside the 800 ms window
      var hooked: Option[FishEntry]
      if f.pondIndex >= 0:
        # The pond's species is what bites (FishingRod.cs:806-810); its
        # Data/Fish row supplies the minigame difficulty/behavior.
        let fishType = world.state.buildings[f.pondIndex].pondFishType
        hooked = fishById(f.fishTable, fishType)
        if hooked.isNone and fishType.len > 0:
          hooked = some(FishEntry(itemId: fishType, name: "Fish",
                                  difficulty: 15, behavior: fbMixed,
                                  minSize: 1, maxSize: 10))
      elif world.splashAt.active and world.splashAt.frenzyFish.len > 0 and
           withinFrenzyReach(f.bobberX, f.bobberY, world.splashAt.x,
                             world.splashAt.y):
        # GameLocation.getFish returns the frenzy fish before the location
        # spawn table (GameLocation.cs:13892-13895), so no spawn draws happen.
        hooked = frenzyFishEntry(f.fishTable, world.splashAt.frenzyFish)
      elif f.locationFish.len > 0:
        var caught: Table[string, int]
        for entry in world.state.farmer.fishCaught:
          caught[entry.itemId] = entry.count
        let ctx = FishSpawnContext(
          season: world.state.date.season,
          timeOfDay: world.timeOfDay,
          dayOfMonth: world.state.date.day,
          fishingLevel: world.state.farmer.fishingLevel,
          raining: world.state.isRaining,
          bobberX: f.bobberX, bobberY: f.bobberY,
          playerX: int(world.state.farmer.positionX) div 64,
          playerY: int(world.state.farmer.positionY) div 64,
          waterDepth: f.clearWaterDistance,
          luckLevel: world.state.farmer.luckLevel,
          dailyLuck: effectiveDailyLuck(world.state),
          uniqueIdForGame: world.state.uniqueIdForThisGame,
          fishCaughtCounts: caught,
          tutorialCatch: world.state.farmer.fishCaught.len == 0)
        hooked = chooseFishFromSpawns(f.fishTable, f.locationFish, f.rng, ctx)
      else:
        hooked = chooseFish(f.fishTable, f.rng, world.fishingLocation,
                            world.state.date.season, world.timeOfDay,
                            world.state.farmer.fishingLevel,
                            raining = world.state.isRaining)
      if hooked.isSome:
        f.hookedFish = hooked.get
        let attachments = world.rodAttachments()
        let context = MinigameContext(
          clearWaterDistance: f.clearWaterDistance,
          baitId: attachments.baitId,
          bobbers: attachments.bobbers,
          luckLevel: world.state.farmer.luckLevel,
          dailyLuck: effectiveDailyLuck(world.state),
          pirate: world.state.farmer.professions.contains(9),
          festival: festivalActive(world.festival),
          fishCaughtCount: world.state.farmer.fishCaught.len)
        f.startMinigame(hooked.get, world.state.farmer.fishingLevel,
                        trainingRod = world.selectedItem.isSome and
                          world.selectedItem.get.upgradeLevel == 1,
                        hasCaughtFish = world.state.farmer.fishCaught.len > 0,
                        context = some(context))
        result = ActionResult(kind: actionHooked, tileX: f.bobberX,
                              tileY: f.bobberY,
                              message: hooked.get.name & " hooked")
    else:
      f.updateWaiting(StepMs, world.biteParams(false))
  of fpMinigame:
    f.updateMinigame(input.useHeld, StepMs)
    if f.phase == fpHeldFish:
      if f.pondIndex >= 0 and
         f.pondIndex < world.state.buildings.len and
         world.state.buildings[f.pondIndex].currentOccupants > 0:
        # FishPond.CatchFish: the pulled fish leaves the pond.
        dec world.state.buildings[f.pondIndex].currentOccupants
      result = ActionResult(kind: actionFishCaught, tileX: f.bobberX,
                            tileY: f.bobberY,
                            message: world.fishing.hookedFish.name & " pulled in")
    elif f.phase == fpDone:
      result = ActionResult(kind: actionFishEscaped, tileX: f.bobberX,
                            tileY: f.bobberY, message: "The fish got away")
  of fpHeldFish:
    if input.use:                          # doneHoldingFish (:2304)
      result = world.catchFish()
      f.phase = fpDone
      f.doneMs = 0
  of fpDone:
    f.doneMs += StepMs
    # 200 ms is exactly 12 steps of 1000/60 ms; the epsilon keeps the
    # floating-point sum from landing a hair below the threshold.
    if f.doneMs >= RecastDelayMs - 0.001:
      f.phase = fpIdle
      f.bobberX = -1
      f.bobberY = -1
      f.pondIndex = -1
  world.fishing = f
