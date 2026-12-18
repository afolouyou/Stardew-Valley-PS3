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

import std/[options, sets, strutils]
import ../content/[data, map]
import ./[collision, event_script, fishing, items, model, rng, types]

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
  # Fisher (6) +25% and Angler (8) +50% on fish sale price (Object.sellToStorePrice,
  # Object.cs:1099-1120). salePriceOverride carries it without changing
  # sim/items' generic formula.
  if world.state.farmer.professions.contains(8):
    stack.salePriceOverride = int(float64(stack.price) * 1.5)
  elif world.state.farmer.professions.contains(6):
    stack.salePriceOverride = int(float64(stack.price) * 1.25)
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
  world.state.farmer.fishingExperience += xp
  world.state.farmer.fishingLevel =
    levelForFishingXp(world.state.farmer.fishingExperience)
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
        f.biteTime = calculateTimeUntilFishingBite(
          f.rng, world.biteParams(f.firstCast))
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
      let hooked = chooseFish(f.fishTable, f.rng, world.fishingLocation,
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
          dailyLuck: world.state.dailyLuck,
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
  world.fishing = f
