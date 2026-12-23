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
## Leaf module: imports only ./calendar, ./items and ./rng (no render, ui or
## platform).

import std/[algorithm, options, strutils, tables]
import ./[calendar, items, rng]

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
    ## One Data/Fish row (the legacy `/`-joined string). Column indices are the
    ## ones GameLocation.CheckGenericFishRequirements reads
    ## (GameLocation.cs:14071-14200) and BobberBar parses (BobberBar.cs:151-184).
    itemId*: string
    name*: string          ## column 0
    difficulty*: int       ## column 1; for traps the column is the word "trap"
    behavior*: FishBehavior ## column 2
    minSize*: int          ## column 3
    maxSize*: int          ## column 4
    timeSpans*: string     ## column 5, raw "start end ..." pairs (from-inclusive,
                           ## to-exclusive, GameLocation.cs:14107-14122)
    seasons*: string       ## column 6, raw "spring summer ..." (the spawn rule's
                           ## Season is what vanilla filters on; kept for UI)
    weather*: string       ## column 7: "both", "sunny" or "rainy" (:14124-14140)
    baitPreferences*: string ## column 8, "id chance id chance ..." (favBait)
    maxDepth*: int         ## column 9
    chance*: float64       ## column 10, base spawn chance (:14160-14205)
    depthMultiplier*: float64 ## column 11
    minLevel*: int         ## column 12, minimum fishing level (:14141-14146)
    isTutorialFish*: bool  ## column 13
    ## Crab pots: Data/Fish rows whose column 1 is "trap" reuse the other
    ## columns (CrabPot.cs:389-441). Column 2 is the catch chance, column 3 the
    ## bait preferences and column 4 the water types ("ocean"/"freshwater").
    isTrap*: bool
    crabPotChance*: float64
    crabPotBaitPreferences*: string
    crabPotFishTypes*: seq[string]

  FishTable* = Table[string, FishEntry]
    ## Data/Fish keyed by unqualified item id. Runtime data, never saved.

  FishSpot* = object
    ## One Data/Locations fish spawn reduced to the MVP filter
    ## (GameLocation.cs:13974-14042): location, item, chance, season mask and
    ## minimum fishing level. Precedence order is the table order.
    location*: string
    itemId*: string
    chance*: float64
    seasonMask*: int       ## bit 0 spring, 1 summer, 2 fall, 3 winter
    minLevel*: int

  FishSpawnRule* = object
    ## One Data/Locations SpawnFishData row (StardewValley.GameData.Locations/
    ## SpawnFishData.cs), the fields GameLocation.GetFishFromLocationData reads
    ## (GameLocation.cs:13963-14060). Parsed by content/world_data; kept pure
    ## here so the selection can be host-tested without the JSON dump.
    id*: string
    itemId*: string
    randomItemIds*: seq[string] ## RandomItemId: one is picked when itemId is a query
    chance*: float64
    season*: int            ## -1 when the row has no Season
    fishAreaId*: string
    ## BobberPosition / PlayerPosition rectangles; width < 0 means unset.
    bobberX*, bobberY*, bobberW*, bobberH*: int
    playerX*, playerY*, playerW*, playerH*: int
    minFishingLevel*: int
    minDistanceFromShore*: int
    maxDistanceFromShore*: int   ## -1 = no maximum
    applyDailyLuck*: bool
    curiosityLureBuff*: float64 ## -1 = default behaviour
    specificBaitBuff*: float64
    specificBaitMultiplier*: float64
    catchLimit*: int
    isBossFish*: bool
    setFlagOnCatch*: string
    requireMagicBait*: bool
    precedence*: int
    ignoreFishDataRequirements*: bool
    canBeInherited*: bool
    chanceBoostPerLuckLevel*: float64
    useFishCaughtSeededRandom*: bool
    condition*: string

  FishSpawnContext* = object
    ## Everything GetFishFromLocationData reads besides the spawn table.
    season*: Season
    timeOfDay*: int
    dayOfMonth*: int
    fishingLevel*: int
    raining*: bool
    bobberX*, bobberY*: int
    playerX*, playerY*: int
    waterDepth*: int
    fishAreaId*: string
    hasCuriosityLure*: bool
    luckLevel*: int
    dailyLuck*: float64
    targetBaitItemId*: string   ## specific bait's target item, "" otherwise
    magicBait*: bool
    isInherited*: bool
    uniqueIdForGame*: uint64
    preciseFishCaught*: int
    fishCaughtCounts*: Table[string, int]
    tutorialCatch*: bool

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
    ## BobberBar.cs fields used by the minigame, including treasure, tackle,
    ## fish size/quality and challenge bait.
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
    bossFish*: bool          ## BobberBar.cs:96, :679 (fish sprite offset)
    ## Equipped tackle qualified ids (BobberBar.bobbers, :100). Read-only.
    bobbers*: seq[string]
    ## distanceFromCatchPenaltyModifier, :42; Blessing of Waters sets 0.5.
    distanceFromCatchPenaltyModifier*: float64
    ## Treasure chest (BobberBar.cs:60-72, :147, :477-522).
    treasure*: bool
    treasureCaught*: bool
    treasurePosition*: float64
    treasureCatchLevel*: float64
    treasureAppearTimer*: float64
    treasureScale*: float64
    treasureShakeX*, treasureShakeY*: int
    goldenTreasure*: bool
    ## Fish size/quality (BobberBar.cs:90-94, :181-200, :619-622).
    fishSize*: int
    fishQuality*: int
    minFishSize*: int
    maxFishSize*: int
    fishSizeReductionTimer*: int
    ## Challenge bait: 3 fish, a miss spends one and the last zeroes progress
    ## (BobberBar.cs:36, :240-243, :544-551).
    challengeBaitFishes*: int
    finished*: bool
    won*: bool

  FishSplashState* = object
    ## GameLocation.fishSplashPoint / fishSplashPointTime / fishFrenzyFish
    ## (GameLocation.cs:302-307). Runtime only, never saved. The port keeps an
    ## explicit `active` flag instead of vanilla's Point.Zero sentinel, so tile
    ## (0,0) stays a valid splash point.
    active*: bool
    x*, y*: int            ## tile coordinates of the splash
    timeOfDay*: int        ## fishSplashPointTime (HHMM)
    frenzyFish*: string    ## qualified item id, "" when this is no frenzy
    day*: int              ## Game1.Date.TotalDays it belongs to

  FishingState* = object
    phase*: FishingPhase
    rng*: CompatRandom
    ## Data/Fish rows the host loaded (content/fish_data). The built-in
    ## fallback table keeps host tests and pre-dump installs playable.
    fishTable*: FishTable
    ## Data/Locations fish rows for the current location (Default + location),
    ## loaded by the host. Empty keeps the legacy MvpSpots table.
    locationFish*: seq[FishSpawnRule]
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
    ## FishingRod.distanceToLand at the bobber, read by the minigame setup.
    clearWaterDistance*: int
    ## The fish hooked for the current cast, kept for the catch effects.
    hookedFish*: FishEntry
    ## Loot from the treasure chest of the last won minigame, filled by
    ## fishing_flow.catchFish and consumed by the host's ItemGrabMenu.
    treasureLoot*: seq[ItemStack]
    ## Milliseconds spent in fpDone before returning to idle (200 ms recast,
    ## FishingRod.cs:1744, :2304-2353).
    doneMs*: float64
    ## Per-location fish splash points, keyed by the Data/Locations name of the
    ## location. GameLocation keeps fishSplashPoint per location
    ## (GameLocation.cs:302-307) and only the current location ticks, so the
    ## port keeps every visited location's entry and updates the current one.
    splashPoints*: Table[string, FishSplashState]
    ## Index into FarmWorld.state.buildings of the Fish Pond the bobber landed
    ## on, -1 when it is ordinary water. A pond bite is always 1000 ms and
    ## returns the pond's fish (FishingRod.cs:806-810).
    pondIndex*: int

  MinigameContext* = object
    ## Host-supplied state BobberBar/startMinigameEndFunction read besides the
    ## fish data. Passed explicitly so the sim stays pure and so the legacy
    ## 5-argument startMinigame keeps its exact RNG stream.
    clearWaterDistance*: int   ## FishingRod.distanceToLand, :851-889
    baitId*: string            ## qualified id, GetBait()?.QualifiedItemId
    bobbers*: seq[string]      ## GetTackleQualifiedItemIDs, :942-989
    luckLevel*: int
    dailyLuck*: float64
    pirate*: bool              ## profession 9: +baseChanceForTreasure
    bossFish*: bool
    festival*: bool
    blessingOfWaters*: bool    ## BobberBar.cs:201-220
    fishCaughtCount*: int      ## Farmer.fishCaught.Length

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

proc defaultFishTable*(): FishTable =
  ## The built-in Data/Fish subset (MvpFish). Used when the host has not
  ## loaded data/fish.json yet and by the host tests.
  result = initTable[string, FishEntry]()
  for fish in MvpFish:
    result[fish.itemId] = fish

proc fishById*(itemId: string): Option[FishEntry] =
  ## Looks the built-in Data/Fish subset up by item id.
  for fish in MvpFish:
    if fish.itemId == itemId:
      return some(fish)
  none(FishEntry)

proc fishById*(table: FishTable, itemId: string): Option[FishEntry] =
  ## Looks a loaded Data/Fish table up by unqualified item id.
  if table.hasKey(itemId):
    some(table[itemId])
  else:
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

proc chooseFish*(table: FishTable, rng: var CompatRandom, location: string,
                 season: Season, timeOfDay: int, fishingLevel: int,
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
  if table.len == 0:
    # A host that has not loaded data/fish.json yet (and every default-
    # constructed FarmWorld) keeps the built-in table.
    return chooseFish(defaultFishTable(), rng, location, season, timeOfDay,
                      fishingLevel, raining)
  for spot in MvpSpots:
    if spot.location != location:
      continue
    if (spot.seasonMask and (1 shl ord(season))) == 0:
      continue
    if fishingLevel < spot.minLevel:
      continue
    if not rng.nextBool(spot.chance):
      continue
    let fish = fishById(table, spot.itemId)
    if fish.isNone or not meetsRequirements(fish.get, timeOfDay, raining,
                                            fishingLevel):
      continue
    return fish
  fishById(table, "145")

proc chooseFish*(rng: var CompatRandom, location: string, season: Season,
                 timeOfDay: int, fishingLevel: int,
                 raining = false): Option[FishEntry] =
  ## Built-in-table variant of the spawn selection above.
  chooseFish(defaultFishTable(), rng, location, season, timeOfDay,
             fishingLevel, raining)

# --- Data/Locations fish selection ------------------------------------------

proc seasonFromName(name: string): int =
  ## Season names as GameStateQuery spells them, -1 when unknown.
  case name.strip.toLowerAscii
  of "spring": 0
  of "summer": 1
  of "fall": 2
  of "winter": 3
  else: -1

proc queryPasses*(query: string, ctx: FishSpawnContext): bool =
  ## Small GameStateQuery subset for spawn conditions
  ## (GameStateQuery.cs CheckConditions). Comma = AND. Supported clauses:
  ##   LOCATION_SEASON Here <season...>   (and the negated ! form)
  ##   TIME <start> <end>
  ##   DAY_OF_MONTH <day...>
  ##   SEASON_DAY <season> <day...>
  ## Anything else is treated as not satisfied when positive and as satisfied
  ## when negated, so unsupported optional rows drop out instead of leaking a
  ## fish whose requirements the port cannot check.
  if query.len == 0:
    return true
  for rawClause in query.split(','):
    let clause = rawClause.strip
    if clause.len == 0:
      continue
    var negated = false
    var text = clause
    if text[0] == '!':
      negated = true
      text = text[1 .. ^1].strip
    let parts = text.splitWhitespace
    var ok: bool
    if parts.len >= 3 and parts[0].toUpperAscii == "LOCATION_SEASON":
      # "Here" is the only target the port has; Target checks are other maps.
      var matches = false
      for i in 2 ..< parts.len:
        if seasonFromName(parts[i]) == ord(ctx.season):
          matches = true
      ok = matches
    elif parts.len >= 3 and parts[0].toUpperAscii == "TIME":
      let start = parseInt(parts[1])
      let stop = parseInt(parts[2])
      ok = ctx.timeOfDay >= start and ctx.timeOfDay < stop
    elif parts.len >= 2 and parts[0].toUpperAscii == "DAY_OF_MONTH":
      ok = false
      for i in 1 ..< parts.len:
        if parseInt(parts[i]) == ctx.dayOfMonth:
          ok = true
    elif parts.len >= 2 and parts[0].toUpperAscii == "SEASON_DAY":
      ok = seasonFromName(parts[1]) == ord(ctx.season)
      if ok and parts.len >= 3:
        ok = false
        for i in 2 ..< parts.len:
          if parseInt(parts[i]) == ctx.dayOfMonth:
            ok = true
    else:
      ok = false
    if negated:
      ok = not ok
    if not ok:
      return false
  true

proc spawnChance*(rule: FishSpawnRule, ctx: FishSpawnContext): float64 =
  ## SpawnFishData.GetChance (SpawnFishData.cs:123-144): base chance, the
  ## curiosity-lure flat buff, daily luck, chance modifiers (not modelled),
  ## then the specific-bait multiplier/buff and the per-luck-level boost.
  result = rule.chance
  if ctx.hasCuriosityLure and rule.curiosityLureBuff > 0:
    result += rule.curiosityLureBuff
  if rule.applyDailyLuck:
    result += ctx.dailyLuck
  if ctx.targetBaitItemId.len > 0 and rule.itemId == ctx.targetBaitItemId:
    result = result * rule.specificBaitMultiplier + rule.specificBaitBuff
  result += rule.chanceBoostPerLuckLevel * float64(ctx.luckLevel)

type
  OrderedSpawn = object
    ruleIndex: int
    precedence: int
    randomKey: int32

proc orderSpawns(rules: openArray[FishSpawnRule],
                 rng: var CompatRandom): seq[OrderedSpawn] =
  ## GameLocation.cs:13966-13968: `orderby p.Precedence, Game1.random.Next()`.
  ## LINQ OrderBy is stable and the random key is drawn once per element in
  ## data order, so the port reproduces both the draws and the ordering.
  for i in 0 ..< rules.len:
    result.add OrderedSpawn(ruleIndex: i, precedence: rules[i].precedence,
                            randomKey: rng.nextInt())
  # Stable insertion sort on (precedence, randomKey); index order breaks ties.
  for i in 1 ..< result.len:
    let key = result[i]
    var j = i - 1
    while j >= 0 and (result[j].precedence > key.precedence or
                     (result[j].precedence == key.precedence and
                      result[j].randomKey > key.randomKey)):
      result[j + 1] = result[j]
      dec j
    result[j + 1] = key

proc inRect(x, y, rx, ry, rw, rh: int): bool =
  rw >= 0 and x >= rx and x < rx + rw and y >= ry and y < ry + rh

proc unqualifiedItemId(id: string): string =
  ## "(O)145" -> "145" for the Data/Fish lookup (ItemRegistry.GetDataOrErrorItem
  ## keys the legacy table by unqualified id).
  if id.startsWith("(O)"): id[3 .. ^1] else: id

proc chooseFishFromSpawns*(table: FishTable, rules: openArray[FishSpawnRule],
                           rng: var CompatRandom,
                           ctx: FishSpawnContext): Option[FishEntry] =
  ## GameLocation.GetFishFromLocationData (GameLocation.cs:13924-14060) for
  ## the fields the port models. The caller passes the concatenated
  ## Default + location rows, exactly like `Game1.locationData["Default"].Fish
  ## .Concat(locationData.Fish)` (:13963-13966).
  let ordered = orderSpawns(rules, rng)
  let passes = if ctx.targetBaitItemId.len > 0: 1 else: 2
  for _ in 0 ..< passes:
    var fallback: Option[FishEntry]
    var fallbackCount = 0
    for entry in ordered:
      let rule = rules[entry.ruleIndex]
      if ctx.isInherited and not rule.canBeInherited:
        continue
      if rule.fishAreaId.len > 0 and rule.fishAreaId != ctx.fishAreaId:
        continue
      if rule.season >= 0 and not ctx.magicBait and rule.season != ord(ctx.season):
        continue
      if rule.bobberW > 0 and
         not inRect(ctx.bobberX, ctx.bobberY, rule.bobberX, rule.bobberY,
                    rule.bobberW, rule.bobberH):
        continue
      if rule.playerW > 0 and
         not inRect(ctx.playerX, ctx.playerY, rule.playerX, rule.playerY,
                    rule.playerW, rule.playerH):
        continue
      if ctx.fishingLevel < rule.minFishingLevel:
        continue
      if ctx.waterDepth < rule.minDistanceFromShore:
        continue
      if rule.maxDistanceFromShore > -1 and
         ctx.waterDepth > rule.maxDistanceFromShore:
        continue
      if rule.requireMagicBait and not ctx.magicBait:
        continue
      let chance = spawnChance(rule, ctx)
      if rule.useFishCaughtSeededRandom:
        var seeded = createRandom(float64(ctx.uniqueIdForGame),
                                  float64(ctx.preciseFishCaught) * 859.0)
        if not seeded.nextBool(chance):
          continue
      elif not rng.nextBool(chance):
        continue
      if not queryPasses(rule.condition, ctx):
        continue
      var itemId = rule.itemId
      if rule.randomItemIds.len > 0:
        itemId = rng.choose(rule.randomItemIds)
      let fish = fishById(table, unqualifiedItemId(itemId))
      if fish.isNone:
        continue
      if rule.catchLimit > 0 and ctx.fishCaughtCounts.getOrDefault(
           unqualifiedItemId(itemId), 0) >= rule.catchLimit:
        continue
      if not rule.ignoreFishDataRequirements and
         not meetsRequirements(fish.get, ctx.timeOfDay, ctx.raining,
                               ctx.fishingLevel):
        continue
      if ctx.targetBaitItemId.len > 0 and itemId != ctx.targetBaitItemId and
         fallbackCount < 2:
        if fallback.isNone:
          fallback = fish
        inc fallbackCount
        continue
      return fish
    if fallback.isSome:
      return fallback
  if ctx.tutorialCatch:
    return fishById(table, "145")
  none(FishEntry)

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

proc minutesBetweenTimes*(startTime, endTime: int): int =
  ## Utility.CalculateMinutesBetweenTimes (Utility.cs:2606-2633) with
  ## ConvertTimeToMinutes (`time / 100 * 60 + time % 100`).
  let startMinutes = startTime div 100 * 60 + startTime mod 100
  let endMinutes = endTime div 100 * 60 + endTime mod 100
  endMinutes - startMinutes

proc splashDivisorAt*(splash: FishSplashState, bobberTileX, bobberTileY: int): int =
  ## FishingRod.cs:425-438 in tile terms. The bobber rectangle is
  ## `(bobber.X - 32, bobber.Y - 32, 64, 64)` around the bobber's pixel centre,
  ## i.e. exactly its 64x64 tile; the splash rectangle is the splash tile,
  ## inflated by 32 px on every side during a frenzy. Intersecting them means
  ## the same tile normally, and any tile within one step (Chebyshev) in a
  ## frenzy. Vanilla then divides the bite time by 2 (frenzy) or 4.
  ## Returns 0 when there is no splash or the bobber is outside it.
  if not splash.active:
    return 0
  let reach = if splash.frenzyFish.len > 0: 1 else: 0
  if abs(bobberTileX - splash.x) <= reach and abs(bobberTileY - splash.y) <= reach:
    if splash.frenzyFish.len > 0: 2 else: 4
  else:
    0

proc withinFrenzyReach*(bobberTileX, bobberTileY, splashX, splashY: int): bool =
  ## `Vector2.Distance(bobberTile, Utility.PointToVector2(fishSplashPoint)) <= 2f`
  ## in GameLocation.getFish (GameLocation.cs:13892): Euclidean, not Chebyshev.
  let dx = float64(bobberTileX - splashX)
  let dy = float64(bobberTileY - splashY)
  dx * dx + dy * dy <= 4.0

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

const BaseChanceForTreasure* = 0.15    ## FishingRod.cs:65

proc bareItemId*(itemId: string): string =
  ## "(O)685" -> "685"; already-bare ids are unchanged.
  if itemId.startsWith("(O)"):
    itemId[3 .. ^1]
  else:
    itemId

proc isFavBait*(fish: FishEntry, baitId: string): bool =
  ## Whether the equipped bait appears in Data/Fish column 8. That column is a
  ## flat "id chance" list; vanilla only needs membership for the 1.2x size
  ## bonus (FishingRod.favBait, :922-925).
  let bait = bareItemId(baitId)
  if bait.len == 0:
    return false
  let parts = fish.baitPreferences.splitWhitespace
  var i = 0
  while i < parts.len:
    if parts[i] == bait:
      return true
    i += 2

proc rollFishSizeFraction*(rng: var CompatRandom, clearWaterDistance,
                           fishingLevel: int, favBait = false): float64 =
  ## The `num` FishingRod.startMinigameEndFunction passes to the BobberBar as
  ## the fish size fraction (FishingRod.cs:906-916), verbatim in float32:
  ##   num = clearWaterDistance/5
  ##   num *= Next(1 + level/2, max(6, 1 + level/2)) / 5
  ##   if (favBait) num *= 1.2
  ##   num *= 1 + Next(-10, 11)/100
  ##   clamp 0..1
  var num = 1.0'f32
  num *= float32(max(0, clearWaterDistance)) / 5.0'f32
  let num2 = 1 + fishingLevel div 2
  num *= float32(rng.nextInt(int32(num2), int32(max(6, num2)))) / 5.0'f32
  if favBait:
    num *= 1.2'f32
  num *= 1.0'f32 + float32(rng.nextInt(-10, 11)) / 100.0'f32
  result = float64(max(0.0'f32, min(1.0'f32, num)))

# --- BobberBar -------------------------------------------------------------

proc safeNext(rng: var CompatRandom, lo, hi: int32): int32 =
  ## BobberBar.SafeNext (BobberBar.cs:306-313).
  if lo >= hi:
    return hi
  rng.nextInt(lo, hi)

proc countInList(bobbers: openArray[string], itemId: string): int =
  ## Utility.getStringCountInList.
  for item in bobbers:
    if item == itemId:
      inc result

proc initBobberBar*(difficulty: float64, behavior: FishBehavior,
                    fishingLevel: int, hasCaughtFish: bool,
                    trainingRod = false, deluxeBait = false,
                    bobbers: seq[string] = @[],
                    baitId = "",
                    fishSizeFraction = 0.5,
                    minFishSize = 1, maxFishSize = 10,
                    blessingOfWaters = false,
                    bossFish = false,
                    treasure = false,
                    treasureAppearTimer = 2000.0,
                    goldenTreasure = false): BobberBar =
  ## BobberBar constructor (BobberBar.cs:145-245). The defaults reproduce the
  ## pre-tackle call sites; the host passes the real fish size fraction and
  ## tackle list through MinigameContext.
  result = BobberBar(
    motionType: behavior,
    difficulty: difficulty,
    hasCaughtFish: hasCaughtFish,
    trainingRod: trainingRod,
    bossFish: bossFish,
    bobbers: bobbers,
    distanceFromCatchPenaltyModifier: 1.0,   # :42
    treasure: treasure,
    goldenTreasure: goldenTreasure,
    treasureAppearTimer: treasureAppearTimer,
    progress: 0.3,                # field initialiser, BobberBar.cs:130
    perfect: true)               # :185
  var height = 96 + fishingLevel * 8                    # :153
  if fishingLevel < 5 and trainingRod:
    height += 40 - fishingLevel * 8                     # :155-157
  # Fish size/quality from the size fraction (:181-200).
  result.minFishSize = minFishSize
  result.maxFishSize = maxFishSize
  result.fishSize = int(float32(minFishSize) +
    float32(maxFishSize - minFishSize) * float32(fishSizeFraction))
  inc result.fishSize                                # :184
  result.fishQuality =
    if fishSizeFraction < 0.33: 0
    elif fishSizeFraction < 0.66: 1
    else: 2                                          # :186-187
  result.fishSizeReductionTimer = 800                 # :188
  for _ in 0 ..< countInList(bobbers, "(O)877"):      # wild bait, :189-195
    inc result.fishQuality
    if result.fishQuality > 2:
      result.fishQuality = 4
  if trainingRod:                                    # :196-200
    result.fishQuality = 0
    result.fishSize = minFishSize
  if blessingOfWaters:                               # :201-220
    if result.difficulty > 20:
      if bossFish:
        result.difficulty *= 0.75
      else:
        result.difficulty /= 2.0
    result.distanceFromCatchPenaltyModifier = 0.5
  if not hasCaughtFish:                                # :222-230
    result.progress = 0.1
    if result.difficulty < 50:
      result.difficulty = 50
  # Cork bobber is added AFTER the first-catch check (:232-235).
  result.barHeight = float64(height + countInList(bobbers, "(O)695") * 24)
  if baitId == "(O)DeluxeBait" or baitId == "DeluxeBait":
    result.barHeight += 12
  if baitId == "(O)ChallengeBait" or baitId == "ChallengeBait":
    result.challengeBaitFishes = 3                    # :240-243
  else:
    result.challengeBaitFishes = -1
  result.barPos = float64(BarTrackHeight) - result.barHeight  # :237
  result.fishPos = float64(BarFishInit)                 # :238
  result.fishTarget =
    (100.0 - result.difficulty) / 100.0 * 548.0         # :239

proc updateBobberBar*(bar: var BobberBar, rng: var CompatRandom,
                      held: bool, elapsedMs = 1000.0 / 60.0) =
  ## One update of BobberBar.update (BobberBar.cs:316-633), including treasure,
  ## tackle and challenge bait. RNG calls happen in vanilla order (and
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
    # Barbed hook (691): weaker held force and a pull toward the fish
    # (BobberBar.cs:433-451).
    num5 *= (if "(O)691" in bar.bobbers: 0.3 else: 0.6)
    if "(O)691" in bar.bobbers:
      let barbed = countInList(bar.bobbers, "(O)691")
      for i in 0 ..< barbed:
        if bar.fishPos + 16.0 < bar.barPos + bar.barHeight / 2.0:
          bar.barSpeed -= (if i > 0: 0.05 else: 0.2)
        else:
          bar.barSpeed += (if i > 0: 0.05 else: 0.2)
        if i > 0:
          num5 *= 0.9

  bar.barSpeed += num5                                     # :456
  bar.barPos += bar.barSpeed                               # :457
  if bar.barPos + bar.barHeight > 568.0:                    # :458-465
    bar.barPos = 568.0 - bar.barHeight
    bar.barSpeed = -bar.barSpeed * 2.0 / 3.0 *
      (if "(O)692" in bar.bobbers:
         float64(countInList(bar.bobbers, "(O)692")) * 0.1 else: 1.0)
  elif bar.barPos < 0.0:                                    # :467-473
    bar.barPos = 0.0
    bar.barSpeed = -bar.barSpeed * 2.0 / 3.0

  # Treasure chest: BobberBar.cs:477-522.
  var treasureOverlap = false
  if bar.treasure:
    let before = bar.treasureAppearTimer
    bar.treasureAppearTimer -= elapsedMs
    if bar.treasureAppearTimer <= 0.0:
      if bar.treasureScale < 1.0 and not bar.treasureCaught:
        if before > 0.0:
          if bar.barPos > 274.0:
            bar.treasurePosition =
              float64(rng.nextInt(8, int32(bar.barPos) - 20))
          else:
            let num8 = min(528, int(bar.barPos) + int(bar.barHeight))
            let num9 = 500
            bar.treasurePosition =
              if num8 > num9: float64(num9 - 1)
              else: float64(rng.nextInt(int32(num8), int32(num9)))
        bar.treasureScale = min(1.0, bar.treasureScale + 0.1)
      treasureOverlap =
        bar.treasurePosition + 12.0 <= bar.barPos - 32.0 + bar.barHeight and
        bar.treasurePosition - 16.0 >= bar.barPos - 32.0
      if treasureOverlap and not bar.treasureCaught:
        bar.treasureCatchLevel += 0.0135
        bar.treasureShakeX = rng.nextInt(-2, 3)
        bar.treasureShakeY = rng.nextInt(-2, 3)
        if bar.treasureCatchLevel >= 1.0:
          bar.treasureCaught = true
      elif bar.treasureCaught:
        bar.treasureScale = max(0.0, bar.treasureScale - 0.1)
      else:
        bar.treasureShakeX = 0
        bar.treasureShakeY = 0
        bar.treasureCatchLevel = max(0.0, bar.treasureCatchLevel - 0.01)

  # Progress: BobberBar.cs:525-576.
  if bar.inBar:
    bar.progress += 0.002                                  # :525
    let dx = rng.nextInt(-10, 11)                          # fishShake.X, :529
    let dy = rng.nextInt(-10, 11)                          # fishShake.Y, :530
    bar.fishShake = dx != 0 or dy != 0
  elif not treasureOverlap or bar.treasureCaught or
       "(O)693" notin bar.bobbers:
    # Treasure Hunter (693) suppresses the whole penalty block while the
    # chest overlaps the bar (:532-535).
    if bar.fishShake:
      bar.perfect = false                                 # :542
      if bar.challengeBaitFishes > 0:                      # :544-551
        dec bar.challengeBaitFishes
        if bar.challengeBaitFishes <= 0:
          bar.progress = 0.0
    bar.fishSizeReductionTimer -= int(elapsedMs)           # :553-561
    if bar.fishSizeReductionTimer <= 0:
      bar.fishSize = max(bar.minFishSize, bar.fishSize - 1)
      bar.fishSizeReductionTimer = 800
    if bar.hasCaughtFish:                                # :558
      if "(O)694" in bar.bobbers:                          # trap bobber, :563-576
        var penalty = 0.003
        var step = 0.001
        for _ in 0 ..< countInList(bar.bobbers, "(O)694"):
          penalty -= step
          step /= 2.0
        penalty = max(0.001, penalty)
        bar.progress -= penalty * bar.distanceFromCatchPenaltyModifier
      else:
        bar.progress -=
          (if bar.trainingRod: 0.002 else: 0.003) *
            bar.distanceFromCatchPenaltyModifier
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
                        biteTime: -1.0, nibbleTime: -1, firstCast: true,
                        fishTable: defaultFishTable(), pondIndex: -1)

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
                    hasCaughtFish = false,
                    context = none(MinigameContext)) =
  ## Opens the BobberBar for a hooked fish (FishingRod.startMinigameEndFunction,
  ## :891-940). The held input is NOT an edge and is handled by
  ## updateMinigame; this only seeds the bar from the fish data.
  ##
  ## With a MinigameContext the vanilla RNG order runs: fish-size fraction
  ## (:906-916), treasure roll (:917-938) and the constructor's treasure timer
  ## (BobberBar.cs:147). Without one, no extra RNG is consumed, preserving the
  ## pre-context stream.
  if context.isNone:
    state.bar = initBobberBar(float64(fish.difficulty), fish.behavior,
                             fishingLevel, hasCaughtFish, trainingRod)
    state.phase = fpMinigame
    return
  let ctx = context.get
  let favBait = isFavBait(fish, ctx.baitId)
  let sizeFraction = rollFishSizeFraction(state.rng, ctx.clearWaterDistance,
                                          fishingLevel, favBait)
  var treasure = false
  var goldenTreasure = false
  if not ctx.festival and ctx.fishCaughtCount > 1:
    let tackleTreasure =
      float64(countInList(ctx.bobbers, "(O)693")) * BaseChanceForTreasure / 3.0
    var chance = BaseChanceForTreasure + float64(ctx.luckLevel) * 0.005
    if bareItemId(ctx.baitId) == "703":
      chance += BaseChanceForTreasure
    chance += tackleTreasure + ctx.dailyLuck / 2.0
    if ctx.pirate:
      chance += BaseChanceForTreasure
    treasure = state.rng.nextDouble() < chance
  # BobberBar constructor rolls Next(1000, 3000) unconditionally (:147).
  let treasureTimer = float64(state.rng.nextInt(1000, 3000))
  state.bar = initBobberBar(
    float64(fish.difficulty), fish.behavior, fishingLevel,
    hasCaughtFish = ctx.fishCaughtCount > 0, trainingRod = trainingRod,
    deluxeBait = bareItemId(ctx.baitId) == "DeluxeBait",
    bobbers = ctx.bobbers, baitId = ctx.baitId,
    fishSizeFraction = sizeFraction,
    minFishSize = fish.minSize, maxFishSize = fish.maxSize,
    blessingOfWaters = ctx.blessingOfWaters, bossFish = ctx.bossFish,
    treasure = treasure, treasureAppearTimer = treasureTimer,
    goldenTreasure = goldenTreasure)
  state.phase = fpMinigame

proc hookFish*(state: var FishingState, fish: FishEntry,
               fishingLevel: int, trainingRod = false,
               hasCaughtFish = false,
               context = none(MinigameContext)): bool =
  ## Cross inside the nibble window hooks the fish; false outside it.
  if state.phase != fpNibble:
    return false
  startMinigame(state, fish, fishingLevel, trainingRod, hasCaughtFish, context)
  true

proc updateMinigame*(state: var FishingState, held: bool,
                     elapsedMs = 1000.0 / 60.0) =
  ## One fixed 60 Hz update of BobberBar (BobberBar.cs:316-633). `held` is the
  ## button STATE (Cross/X/A held), matching BobberBar.cs:423 which reads
  ## `oldPadState.IsButtonDown`, never a press edge.
  if state.phase != fpMinigame:
    return
  updateBobberBar(state.bar, state.rng, held, elapsedMs)
  if state.bar.finished:
    state.phase = if state.bar.won: fpHeldFish else: fpDone

proc collectFish*(state: var FishingState): bool =
  ## Cross while holding the fish ends the sequence (FishingRod.cs:2304).
  if state.phase != fpHeldFish:
    return false
  state.phase = fpDone
  true

# --- crab pots -------------------------------------------------------------

type
  CrabPotCatch* = object
    ## What a crab pot produced overnight (CrabPot.DayUpdate, CrabPot.cs:351).
    itemId*: string
    amount*: int
    quality*: int

proc crabPotCatch*(rng: var CompatRandom, fish: openArray[FishEntry],
                   waterTypes: openArray[string], baitId = "",
                   specificBaitTarget = "", noJunk = false): CrabPotCatch =
  ## CrabPot.DayUpdate (CrabPot.cs:351-449). `fish` is the Data/Fish rows in
  ## the order vanilla iterates them, `waterTypes` is
  ## GameLocation.GetCrabPotFishForTile ("ocean"/"freshwater"), `noJunk` is the
  ## Mariner/Luremaster profession slot the code reads as profession 10.
  var junkChance = if noJunk: 0.0 else: 0.2
  result = CrabPotCatch(amount: 1, quality: 0)
  let bait = bareItemId(baitId)
  case bait
  of "DeluxeBait":
    result.quality = 1
    junkChance /= 2.0
  of "774":
    junkChance /= 2.0
    if rng.nextBool(0.25):
      result.amount = 2
  of "SpecificBait":
    if specificBaitTarget.len > 0:
      junkChance /= 2.0
  else:
    discard
  var candidates: seq[string]
  if not rng.nextBool(junkChance):
    for entry in fish:
      if not entry.isTrap:
        continue
      var matches = false
      for typeName in entry.crabPotFishTypes:
        for water in waterTypes:
          if typeName == water:
            matches = true
            break
        if matches:
          break
      if not matches:
        continue
      if noJunk:
        candidates.add entry.itemId
        continue
      var chance = entry.crabPotChance
      if specificBaitTarget.len > 0 and specificBaitTarget == entry.itemId:
        chance *= (if chance < 0.1: 4.0 elif chance < 0.2: 3.0 else: 2.0)
      if rng.nextDouble() < chance:
        result.itemId = entry.itemId
        return
  if result.itemId.len == 0 and candidates.len > 0:
    result.itemId = candidates[rng.nextInt(int32(candidates.len))]
  if result.itemId.len == 0:
    result.itemId = $rng.nextInt(168, 173)   # junk (CrabPot.cs:447)

proc crabPotCatch*(rng: var CompatRandom, table: FishTable,
                   waterTypes: openArray[string], baitId = "",
                   specificBaitTarget = "", noJunk = false): CrabPotCatch =
  ## FishTable overload. Iterates ids in sorted order so the RNG stream does
  ## not depend on hash-table layout; the vanilla order is Data/Fish order.
  var ids: seq[string]
  for id in table.keys:
    ids.add id
  ids.sort()
  var ordered: seq[FishEntry]
  for id in ids:
    ordered.add table[id]
  crabPotCatch(rng, ordered, waterTypes, baitId, specificBaitTarget, noJunk)
