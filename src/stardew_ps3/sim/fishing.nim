## Fishing state machine and the BobberBar minigame, as pure simulation.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   StardewValley.Tools/FishingRod.cs   state machine, bite timing, cast power
##   StardewValley.Menus/BobberBar.cs    the bar minigame
##   StardewValley/Host/...             not needed here
##
## Everything is step-driven, never wall-clock: the minigame runs one update
## per fixed 60 Hz tick with no deltaTime (BobberBar.cs:316-633), and the
## bite/nibble timers consume integer milliseconds. The RNG is the project's
## .NET-compatible generator (sim/rng.nim), injected so tests are exact.
##
## The bar's vanilla fields are C# `float`; this port widens them to float64
## and keeps the exact operation order, so the sequence of states matches and
## only the last-bit rounding differs from the console.
##
## Leaf module: imports only ./rng (no render, ui or platform).

import std/[options, strutils]
import ./[calendar, rng]

const
  MinFishingBiteTime* = 600      ## FishingRod.cs:45
  MaxFishingBiteTime* = 30000    ## FishingRod.cs:47
  MaxTimeToNibble* = 800         ## FishingRod.cs:49
  MinBiteAfterModifiers* = 500   ## FishingRod.cs:834 (Math.Max(500f, num2))
  CastPowerPerMs* = 0.001        ## castingTimerSpeed, FishingRod.cs:2027
  BarTrackHeight* = 568         ## BobberBar.cs:237, :458
  BarFishInit* = 508            ## BobberBar.cs:238
  BarFishBottom* = 548          ## BobberBar.cs:239, :407
  BarFishTopClamp* = 532        ## BobberBar.cs:409-411

type
  FishBehavior* = enum
    ## Data/Fish column 2 (BobberBar.cs:166-179).
    fbMixed = 0
    fbDart = 1
    fbSmooth = 2
    fbSinker = 3
    fbFloater = 4

  FishEntry* = object
    ## The Data/Fish columns this delivery uses (BobberBar.cs:151-184 and
    ## GameLocation.CheckGenericFishRequirements :14071-14160).
    itemId*: string
    name*: string
    difficulty*: int
    behavior*: FishBehavior
    minSize*: int
    maxSize*: int
    timeSpans*: string     ## column 5, raw "start end ..." pairs (from-inclusive,
                           ## to-exclusive, GameLocation.cs:14107-14122)
    weather*: string       ## column 7: "both", "sunny" or "rainy" (:14124-14140)
    minLevel*: int         ## column 12, minimum fishing level (:14141-14146)

  FishSpot* = object
    ## One Data/Locations fish spawn reduced to the MVP filter
    ## (GameLocation.cs:13974-14042): location, item, chance, season mask and
    ## minimum fishing level. Precedence order is the table order.
    location*: string
    itemId*: string
    chance*: float64
    seasonMask*: int       ## bit 0 spring, 1 summer, 2 fall, 3 winter
    minLevel*: int

  FishingPhase* = enum
    ## FishingRod.cs state machine (see the table in EXPANSION_FISHING.md).
    fpIdle
    fpCastTiming
    fpWaiting
    fpNibble
    fpMinigame
    fpHeldFish
    fpDone

  BobberBar* = object
    ## BobberBar.cs fields used by the minigame, without treasure/tackle.
    barHeight*: float64      ## bobberBarHeight, BobberBar.cs:153-157, :232-235
    barPos*: float64         ## bobberBarPos, BobberBar.cs:126
    barSpeed*: float64       ## bobberBarSpeed, BobberBar.cs:128
    fishPos*: float64        ## bobberPosition, BobberBar.cs:52
    fishTarget*: float64     ## bobberTargetPosition, BobberBar.cs:58
    fishSpeed*: float64      ## bobberSpeed, BobberBar.cs:54
    fishAcceleration*: float64 ## bobberAcceleration, BobberBar.cs:56
    floaterSinker*: float64  ## floaterSinkerAcceleration, BobberBar.cs:381-389
    progress*: float64       ## distanceFromCatching, BobberBar.cs:130
    difficulty*: float64     ## BobberBar.cs:40
    motionType*: FishBehavior ## BobberBar.cs:42
    inBar*: bool             ## bobberInBar, BobberBar.cs:74
    perfect*: bool           ## BobberBar.cs:88, :185, :542
    fishShake*: bool         ## fishShake != Vector2.Zero, BobberBar.cs:525-576
    hasCaughtFish*: bool     ## player.fishCaught non-empty, BobberBar.cs:558
    trainingRod*: bool       ## beginnersRod, BobberBar.cs:196-200, :563
    finished*: bool
    won*: bool

  FishingState* = object
    phase*: FishingPhase
    rng*: CompatRandom
    ## Cast power ping-pong (FishingRod.cs:2024-2044).
    power*: float64
    powerDir*: float64
    ## timeUntilFishingBite / fishingBiteAccumulator (FishingRod.cs:2094-2163).
    ## float64 because the fixed step is 1000/60 ms, not a whole millisecond.
    biteTime*: float64
    biteAccum*: float64
    ## timeUntilFishingNibbleDone / fishingNibbleAccumulator, :2122-2163.
    nibbleTime*: float64
    nibbleAccum*: float64
    firstCast*: bool
    bar*: BobberBar
    ## Bobber in the world (tile coordinates), -1 when it is not in the water.
    bobberX*, bobberY*: int
    ## The fish hooked for the current cast, kept for the catch effects.
    hookedFish*: FishEntry
    ## Milliseconds spent in fpDone before returning to idle (200 ms recast,
    ## FishingRod.cs:1744, :2304-2353).
    doneMs*: float64

  BiteParams* = object
    ## Everything calculateTimeUntilFishingBite reads besides the RNG.
    fishingLevel*: int
    bait*: string          ## qualified or bare id; "" = no bait
    tackleBonus*: int      ## 687 x10000 + 686 x5000, FishingRod.cs:812-815
    isFirstCast*: bool
    splashDivisor*: int    ## 4, or 2 in a fish frenzy, FishingRod.cs:437

const
  ## Data/Fish entries referenced by the Town spawn table, extracted from the
  ## 1.6.15 install. Fields are the columns the port reads: name/difficulty/
  ## behavior/minSize/maxSize (:162-184), time spans (column 5), weather
  ## (column 7) and min fishing level (column 12).
  MvpFish*: array[13, FishEntry] = [
    FishEntry(itemId: "137", name: "Smallmouth Bass", difficulty: 28, behavior: fbMixed, minSize: 12, maxSize: 24, timeSpans: "600 2600", weather: "both", minLevel: 0),
    FishEntry(itemId: "132", name: "Bream", difficulty: 35, behavior: fbSmooth, minSize: 12, maxSize: 30, timeSpans: "1800 2600", weather: "both", minLevel: 0),
    FishEntry(itemId: "143", name: "Catfish", difficulty: 75, behavior: fbMixed, minSize: 12, maxSize: 72, timeSpans: "600 2400", weather: "rainy", minLevel: 0),
    FishEntry(itemId: "145", name: "Sunfish", difficulty: 30, behavior: fbMixed, minSize: 5, maxSize: 15, timeSpans: "600 1900", weather: "sunny", minLevel: 0),
    FishEntry(itemId: "153", name: "Green Algae", difficulty: 5, behavior: fbFloater, minSize: 5, maxSize: 30, timeSpans: "600 2600", weather: "both", minLevel: 0),
    FishEntry(itemId: "706", name: "Shad", difficulty: 45, behavior: fbSmooth, minSize: 20, maxSize: 48, timeSpans: "900 2600", weather: "rainy", minLevel: 0),
    FishEntry(itemId: "138", name: "Rainbow Trout", difficulty: 45, behavior: fbMixed, minSize: 10, maxSize: 25, timeSpans: "600 1900", weather: "sunny", minLevel: 0),
    FishEntry(itemId: "144", name: "Pike", difficulty: 60, behavior: fbDart, minSize: 15, maxSize: 60, timeSpans: "600 2600", weather: "both", minLevel: 0),
    FishEntry(itemId: "139", name: "Salmon", difficulty: 50, behavior: fbMixed, minSize: 24, maxSize: 65, timeSpans: "600 1900", weather: "both", minLevel: 0),
    FishEntry(itemId: "140", name: "Walleye", difficulty: 45, behavior: fbSmooth, minSize: 10, maxSize: 40, timeSpans: "1200 2600", weather: "rainy", minLevel: 0),
    FishEntry(itemId: "699", name: "Tiger Trout", difficulty: 60, behavior: fbDart, minSize: 10, maxSize: 20, timeSpans: "600 1900", weather: "both", minLevel: 0),
    FishEntry(itemId: "141", name: "Perch", difficulty: 35, behavior: fbDart, minSize: 10, maxSize: 24, timeSpans: "600 2600", weather: "both", minLevel: 0),
    FishEntry(itemId: "707", name: "Lingcod", difficulty: 85, behavior: fbMixed, minSize: 30, maxSize: 50, timeSpans: "600 2600", weather: "both", minLevel: 0),
  ]

  ## Data/Locations fish spawns for Town (the port's fishing map), in data
  ## order = precedence order. Legendaries (Angler, Ms. Angler) are excluded by
  ## the MVP. Season masks fold spawn.Season and the LOCATION_SEASON condition.
  MvpSpots*: array[13, FishSpot] = [
    FishSpot(location: "Town", itemId: "137", chance: 1.0, seasonMask: 5, minLevel: 0),
    FishSpot(location: "Town", itemId: "132", chance: 1.0, seasonMask: 15, minLevel: 0),
    FishSpot(location: "Town", itemId: "143", chance: 1.0, seasonMask: 13, minLevel: 0),
    FishSpot(location: "Town", itemId: "145", chance: 1.0, seasonMask: 3, minLevel: 0),
    FishSpot(location: "Town", itemId: "153", chance: 1.0, seasonMask: 15, minLevel: 0),
    FishSpot(location: "Town", itemId: "706", chance: 1.0, seasonMask: 7, minLevel: 0),
    FishSpot(location: "Town", itemId: "138", chance: 1.0, seasonMask: 2, minLevel: 0),
    FishSpot(location: "Town", itemId: "144", chance: 1.0, seasonMask: 10, minLevel: 0),
    FishSpot(location: "Town", itemId: "139", chance: 1.0, seasonMask: 4, minLevel: 0),
    FishSpot(location: "Town", itemId: "140", chance: 1.0, seasonMask: 12, minLevel: 0),
    FishSpot(location: "Town", itemId: "699", chance: 1.0, seasonMask: 12, minLevel: 0),
    FishSpot(location: "Town", itemId: "141", chance: 1.0, seasonMask: 8, minLevel: 0),
    FishSpot(location: "Town", itemId: "707", chance: 1.0, seasonMask: 8, minLevel: 0),
  ]

proc fishById*(itemId: string): Option[FishEntry] =
  ## Looks the extracted Data/Fish table up by item id.
  for fish in MvpFish:
    if fish.itemId == itemId:
      return some(fish)
  none(FishEntry)

proc inTimeSpan*(fish: FishEntry, timeOfDay: int): bool =
  ## Data/Fish column 5 (GameLocation.cs:14107-14122): pairs of start/end,
  ## start inclusive and end exclusive. A blank column means any time.
  let parts = fish.timeSpans.splitWhitespace
  if parts.len == 0:
    return true
  var i = 0
  while i + 1 < parts.len:
    let start = parseInt(parts[i])
    let stop = parseInt(parts[i + 1])
    if timeOfDay >= start and timeOfDay < stop:
      return true
    i += 2
  false

proc meetsRequirements*(fish: FishEntry, timeOfDay: int, raining: bool,
                        fishingLevel: int): bool =
  ## GameLocation.CheckGenericFishRequirements for the fields the MVP models
  ## (GameLocation.cs:14071-14160): the Data/Fish time window
  ## (:14107-14122), the weather column (:14124-14140: "rainy" needs rain,
  ## "sunny" needs clear, anything else always passes) and the minimum
  ## fishing level (:14141-14146).
  if not fish.inTimeSpan(timeOfDay):
    return false
  case fish.weather
  of "rainy":
    if not raining:
      return false
  of "sunny":
    if raining:
      return false
  else:
    discard
  fishingLevel >= fish.minLevel

proc chooseFish*(rng: var CompatRandom, location: string, season: Season,
                 timeOfDay: int, fishingLevel: int,
                 raining = false): Option[FishEntry] =
  ## GameLocation.getFish MVP (GameLocation.cs:13974-14051): walk the spawn
  ## rules in precedence order, keep the ones matching location/season/level,
  ## roll each chance with the project RNG (:14000-14022) and only THEN apply
  ## the Data/Fish requirements (:14071+), exactly the vanilla order so the
  ## RNG stream stays aligned. Nothing matched falls back to the tutorial
  ## Sunfish (:14047-14051).
  ##
  ## The 13 Town chances are all 1.0 because that is the real value in
  ## Data/Locations; the 0.1/0.2 rows belong to junk/legendaries, which the
  ## MVP drops.
  for spot in MvpSpots:
    if spot.location != location:
      continue
    if (spot.seasonMask and (1 shl ord(season))) == 0:
      continue
    if fishingLevel < spot.minLevel:
      continue
    if not rng.nextBool(spot.chance):
      continue
    let fish = fishById(spot.itemId)
    if fish.isNone or not meetsRequirements(fish.get, timeOfDay, raining,
                                            fishingLevel):
      continue
    return fish
  fishById("145")

# --- fishing skill ---------------------------------------------------------

const
  ## Cumulative XP for levels 1..10 (Farmer.getBaseExperienceForLevel,
  ## Farmer.cs:3121-3137). Index level-1.
  FishingLevelXp* = [100, 380, 770, 1300, 2150, 3300, 4800, 6900, 10000,
                     15000]

proc levelForFishingXp*(xp: int): int =
  ## Highest level whose threshold the XP reached (0 below level 1).
  result = 0
  for level, threshold in FishingLevelXp:
    if xp >= threshold:
      result = level + 1

# --- bite timing -----------------------------------------------------------

proc calculateTimeUntilFishingBite*(rng: var CompatRandom,
                                    params: BiteParams): float64 =
  ## FishingRod.calculateTimeUntilFishingBite (FishingRod.cs:805-836).
  ## The splash divisor is applied by the caller after the 500 ms clamp
  ## (FishingRod.cs:437), so it is applied last here too.
  let high = max(MinFishingBiteTime,
                 MaxFishingBiteTime - 250 * params.fishingLevel -
                   params.tackleBonus)
  var t = float32(rng.nextInt(int32(MinFishingBiteTime), int32(high)))
  if params.isFirstCast:
    t *= 0.75'f32                      # :818-821
  if params.bait.len > 0:
    t *= 0.5'f32                      # :822-825
    case params.bait
    of "774", "(O)774", "ChallengeBait", "(O)ChallengeBait":
      t *= 0.75'f32                   # :826-829
    of "DeluxeBait", "(O)DeluxeBait":
      t *= 0.66'f32                   # :830-833
    else:
      discard
  result = float64(max(float32(MinBiteAfterModifiers), t))  # :834
  if params.splashDivisor > 1:
    result = result / float64(params.splashDivisor)          # :437

# --- BobberBar -------------------------------------------------------------

proc safeNext(rng: var CompatRandom, lo, hi: int32): int32 =
  ## BobberBar.SafeNext (BobberBar.cs:306-313).
  if lo >= hi:
    return hi
  rng.nextInt(lo, hi)

proc initBobberBar*(difficulty: float64, behavior: FishBehavior,
                    fishingLevel: int, hasCaughtFish: bool,
                    trainingRod = false, deluxeBait = false): BobberBar =
  ## BobberBar constructor (BobberBar.cs:145-245), MVP subset.
  result = BobberBar(
    motionType: behavior,
    difficulty: difficulty,
    hasCaughtFish: hasCaughtFish,
    trainingRod: trainingRod,
    progress: 0.3,                # field initialiser, BobberBar.cs:130
    perfect: true)               # :185
  var height = 96 + fishingLevel * 8                    # :153
  if fishingLevel < 5 and trainingRod:
    height += 40 - fishingLevel * 8                     # :155-157
  if deluxeBait:
    height += 12                                       # :234-235
  result.barHeight = float64(height)
  if not hasCaughtFish:                                # :222-230
    result.progress = 0.1
    if result.difficulty < 50:
      result.difficulty = 50
  result.barPos = float64(BarTrackHeight - height)      # :237
  result.fishPos = float64(BarFishInit)                 # :238
  result.fishTarget =
    (100.0 - result.difficulty) / 100.0 * 548.0         # :239

proc updateBobberBar*(bar: var BobberBar, rng: var CompatRandom,
                      held: bool) =
  ## One update of BobberBar.update (BobberBar.cs:316-633) without treasure,
  ## tackle, bait or boss modifiers. RNG calls happen in vanilla order (and
  ## unconditionally where C# evaluates them before a `&&`), so a seeded
  ## stream stays aligned.
  if bar.finished:
    return

  # Fish target roll: BobberBar.cs:374-380. C# evaluates NextDouble() first.
  let roll = rng.nextDouble()
  let chance = float64(float32(bar.difficulty) *
    (if bar.motionType != fbSmooth: 1.0'f32 else: 20.0'f32) / 4000.0'f32)
  if roll < chance and (bar.motionType != fbSmooth or bar.fishTarget == -1.0):
    let num = 548.0 - bar.fishPos
    let num2 = bar.fishPos
    let num3 = float64(min(99.0'f32, float32(bar.difficulty) +
      float32(rng.nextInt(10, 45))) / 100.0'f32)
    let lo = int32(min(0.0 - num2, num))
    let hi = int32(num)
    bar.fishTarget = bar.fishPos + float64(rng.nextInt(lo, hi)) * num3

  # Floater/sinker gravity: BobberBar.cs:381-389.
  case bar.motionType
  of fbFloater:
    bar.floaterSinker = max(bar.floaterSinker - 0.01, -1.5)
  of fbSinker:
    bar.floaterSinker = min(bar.floaterSinker + 0.01, 1.5)
  else:
    discard

  # Fish acceleration: BobberBar.cs:390-401.
  if abs(bar.fishPos - bar.fishTarget) > 3.0 and bar.fishTarget != -1.0:
    bar.fishAcceleration = (bar.fishTarget - bar.fishPos) /
      (float64(rng.nextInt(10, 30)) + (100.0 - min(100.0, bar.difficulty)))
    bar.fishSpeed += (bar.fishAcceleration - bar.fishSpeed) / 5.0
  elif bar.motionType != fbSmooth and
       rng.nextDouble() < float64(float32(bar.difficulty) / 2000.0'f32):
    if rng.nextBool():
      bar.fishTarget = bar.fishPos + float64(rng.nextInt(-100, -51))
    else:
      bar.fishTarget = bar.fishPos + float64(rng.nextInt(50, 101))
  else:
    bar.fishTarget = -1.0

  # Dart jitter: BobberBar.cs:403-406.
  if bar.motionType == fbDart and
     rng.nextDouble() < float64(float32(bar.difficulty) / 1000.0'f32):
    if rng.nextBool():
      bar.fishTarget = bar.fishPos +
        float64(safeNext(rng, -100 - int32(bar.difficulty) * 2, -51))
    else:
      bar.fishTarget = bar.fishPos +
        float64(safeNext(rng, 50, 101 + int32(bar.difficulty) * 2))

  bar.fishTarget = max(-1.0, min(bar.fishTarget, 548.0))   # :407
  bar.fishPos += bar.fishSpeed + bar.floaterSinker          # :408
  if bar.fishPos > float64(BarFishTopClamp):                # :409-411
    bar.fishPos = float64(BarFishTopClamp)
  elif bar.fishPos < 0.0:
    bar.fishPos = 0.0                                       # :413-415

  # bobberInBar: BobberBar.cs:417-421.
  bar.inBar = bar.fishPos + 12.0 <= bar.barPos - 32.0 + bar.barHeight and
              bar.fishPos - 16.0 >= bar.barPos - 32.0
  if bar.fishPos >= 548.0 - bar.barHeight and
     bar.barPos >= 568.0 - bar.barHeight - 4.0:
    bar.inBar = true

  # Held input: BobberBar.cs:422-423 reads the pad STATE (X/A down).
  var num5 = if held: -0.25 else: 0.25                      # :428
  if held and num5 < 0.0 and
     (bar.barPos == 0.0 or bar.barPos == float64(BarTrackHeight) - bar.barHeight):
    bar.barSpeed = 0.0                                      # :429-432
  if bar.inBar:
    num5 *= 0.6                                            # :433-435

  bar.barSpeed += num5                                     # :456
  bar.barPos += bar.barSpeed                               # :457
  if bar.barPos + bar.barHeight > 568.0:                    # :458-465
    bar.barPos = 568.0 - bar.barHeight
    bar.barSpeed = -bar.barSpeed * 2.0 / 3.0
  elif bar.barPos < 0.0:                                    # :467-473
    bar.barPos = 0.0
    bar.barSpeed = -bar.barSpeed * 2.0 / 3.0

  # Progress: BobberBar.cs:525-576 (no treasure, no tackle).
  if bar.inBar:
    bar.progress += 0.002                                  # :525
    let dx = rng.nextInt(-10, 11)                          # fishShake.X, :529
    let dy = rng.nextInt(-10, 11)                          # fishShake.Y, :530
    bar.fishShake = dx != 0 or dy != 0
  else:
    if bar.fishShake:
      bar.perfect = false                                 # :542
    if bar.hasCaughtFish:                                # :558
      bar.progress -= (if bar.trainingRod: 0.002 else: 0.003)  # :563-576
    discard rng.nextInt(-10, 11)                           # barShake.X, :570
    discard rng.nextInt(-10, 11)                           # barShake.Y, :571
    bar.fishShake = false
  bar.progress = max(0.0, min(1.0, bar.progress))          # :589
  if bar.progress <= 0.0:                                  # :594-602
    bar.finished = true
    bar.won = false
  elif bar.progress >= 1.0:                                # :603-623
    bar.finished = true
    bar.won = true

# --- state machine ---------------------------------------------------------

proc initFishingState*(rng: CompatRandom): FishingState =
  result = FishingState(phase: fpIdle, rng: rng, powerDir: 1.0,
                        biteTime: -1.0, nibbleTime: -1, firstCast: true)

proc startCharging*(state: var FishingState) =
  ## Cross while idle starts the timing cast (FishingRod.cs:383, :2024).
  if state.phase == fpIdle:
    state.phase = fpCastTiming
    state.power = 0.0
    state.powerDir = 1.0

proc updateCastPower*(state: var FishingState, elapsedMs: int) =
  ## FishingRod.cs:2026-2034: ping-pong at 0.001 per ms, clamped to 0..1.
  if state.phase != fpCastTiming:
    return
  state.power = max(0.0, min(1.0,
    state.power + state.powerDir * CastPowerPerMs * float64(elapsedMs)))
  if state.power == 1.0 or state.power == 0.0:
    state.powerDir = -state.powerDir

proc releaseCast*(state: var FishingState, params: BiteParams) =
  ## Releasing the button starts the cast; the bite timer is rolled once the
  ## bobber lands (FishingRod.cs:425-438), which this pure model folds here.
  if state.phase != fpCastTiming:
    return
  var p = params
  p.isFirstCast = state.firstCast
  state.biteTime = calculateTimeUntilFishingBite(state.rng, p)
  state.biteAccum = 0
  state.phase = fpWaiting

proc updateWaiting*(state: var FishingState, elapsedMs: float64,
                     params: BiteParams) =
  ## FishingRod.cs:2094-2163: accumulate until the bite, then open the
  ## 800 ms nibble window; letting it expire re-rolls the bite.
  case state.phase
  of fpWaiting:
    if state.biteTime >= 0:
      state.biteAccum += elapsedMs
      if float64(state.biteAccum) > state.biteTime:
        state.biteAccum = 0
        state.biteTime = -1
        state.nibbleTime = MaxTimeToNibble
        state.nibbleAccum = 0
        state.phase = fpNibble
  of fpNibble:
    state.nibbleAccum += elapsedMs
    if state.nibbleAccum > state.nibbleTime:
      state.nibbleAccum = 0
      state.nibbleTime = -1
      var p = params
      p.isFirstCast = false
      state.biteTime = calculateTimeUntilFishingBite(state.rng, p)
      state.biteAccum = 0
      state.phase = fpWaiting
  else:
    discard

proc startMinigame*(state: var FishingState, fish: FishEntry,
                    fishingLevel: int, trainingRod = false,
                    hasCaughtFish = false) =
  ## Opens the BobberBar for a hooked fish (FishingRod.startMinigameEndFunction,
  ## :891-940). The held input is NOT an edge and is handled by
  ## updateMinigame; this only seeds the bar from the fish data.
  state.bar = initBobberBar(float64(fish.difficulty), fish.behavior,
                           fishingLevel, hasCaughtFish, trainingRod)
  state.phase = fpMinigame

proc hookFish*(state: var FishingState, fish: FishEntry,
               fishingLevel: int, trainingRod = false,
               hasCaughtFish = false): bool =
  ## Cross inside the nibble window hooks the fish; false outside it.
  if state.phase != fpNibble:
    return false
  startMinigame(state, fish, fishingLevel, trainingRod, hasCaughtFish)
  true

proc updateMinigame*(state: var FishingState, held: bool) =
  ## One fixed 60 Hz update of BobberBar (BobberBar.cs:316-633). `held` is the
  ## button STATE (Cross/X/A held), matching BobberBar.cs:423 which reads
  ## `oldPadState.IsButtonDown`, never a press edge.
  if state.phase != fpMinigame:
    return
  updateBobberBar(state.bar, state.rng, held)
  if state.bar.finished:
    state.phase = if state.bar.won: fpHeldFish else: fpDone

proc collectFish*(state: var FishingState): bool =
  ## Cross while holding the fish ends the sequence (FishingRod.cs:2304).
  if state.phase != fpHeldFish:
    return false
  state.phase = fpDone
  true
