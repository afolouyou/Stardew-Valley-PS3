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

import std/[options, strutils]
import ../content/[data, map]
import ./[collision, fishing, items, model, rng, types]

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

proc castTarget*(world: FarmWorld, power: float64): tuple[x, y: int] =
  ## The MVP cast: walk along the facing direction up to the power-scaled
  ## reach and stop on the first water tile. Land blocks the line
  ## (GameLocation.isTileFishable, FishingRod.cs:411-413). Returns (-1, -1)
  ## when there is no water in reach.
  let dir = directionVector(Direction(world.state.farmer.facing))
  let start = tileForStanding(int(world.state.farmer.positionX),
                              int(world.state.farmer.positionY))
  let reach = 2 + int(power * float64(CastMaxTiles - 2))
  for distance in 1 .. reach:
    let x = start.x + dir.x * distance
    let y = start.y + dir.y * distance
    if not world.map.isTileOnMap(x, y):
      break
    if world.map.hasTileProperty("Back", x, y, "Water") or
       world.map.hasTileProperty("Buildings", x, y, "Water"):
      return (x, y)
    if not world.map.isTilePassable(x, y):
      break
  (-1, -1)

proc biteParams(world: FarmWorld, firstCast: bool): BiteParams =
  BiteParams(fishingLevel: world.state.farmer.fishingLevel,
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

proc catchFish*(world: FarmWorld): ActionResult =
  ## pullFishFromWater (FishingRod.cs:1104-1203): create the fish item, put it
  ## in the inventory, update fishCaught and grant fishing XP.
  let fish = world.fishing.hookedFish
  var stack = initItemStack("Object", fish.itemId, 1)
  stack.name = fish.name
  let objectData = world.content.objectById(fish.itemId)
  if objectData.isSome:
    stack.applyObjectData(objectData.get)
  let remainder = world.state.farmer.inventory.add(stack)
  if remainder > 0:
    # Vanilla opens an ItemGrabMenu; the MVP reports instead of dropping.
    return ActionResult(kind: actionBlocked,
                        message: "Inventory full, the " & fish.name & " got away")
  let size = fish.minSize + int(world.rng.nextInt(int32(fish.maxSize - fish.minSize + 1)))
  world.addFishCaught("(O)" & fish.itemId, size)
  # No treasure/boss in the MVP, so only the perfect flag is passed.
  let xp = catchExperience(fish.difficulty, ord(fish.behavior),
                           perfect = world.fishing.bar.perfect)
  world.state.farmer.fishingExperience += xp
  world.state.farmer.fishingLevel =
    levelForFishingXp(world.state.farmer.fishingExperience)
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
      let hooked = chooseFish(f.rng, world.fishingLocation,
                              world.state.date.season, world.timeOfDay,
                              world.state.farmer.fishingLevel,
                              raining = world.state.isRaining)
      if hooked.isSome:
        f.hookedFish = hooked.get
        f.startMinigame(hooked.get, world.state.farmer.fishingLevel,
                        hasCaughtFish = world.state.farmer.fishCaught.len > 0)
        result = ActionResult(kind: actionHooked, tileX: f.bobberX,
                              tileY: f.bobberY,
                              message: hooked.get.name & " hooked")
    else:
      f.updateWaiting(StepMs, world.biteParams(false))
  of fpMinigame:
    f.updateMinigame(input.useHeld)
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
