## Wave 16 lane FISH-FRENZY: the fish splash point and fish frenzy.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   StardewValley.Tools/FishingRod.cs:425-438  splash divisor (4, or 2)
##   StardewValley/GameLocation.cs:13686-13728  ten-minute spawn/expiry
##   StardewValley/GameLocation.cs:13892-13895 frenzy fish wins getFish
##   StardewValley/GameLocation.cs:1507-1517   splash animation

import std/[options, strutils, tables, unittest]
import bones_rhi
import stardew_ps3/content/[data, map]
import stardew_ps3/sim/[calendar, fishing, fishing_flow, model, rng, world]
import stardew_ps3/render/fishing_view

proc splashMapJson(): string =
  ## 16x16: water in the middle (tile code 1 -> sheet index 0 with the Water
  ## property), land ring outside it (tile code 2 -> index 1, no property).
  var tiles: seq[string]
  for y in 0 ..< 16:
    for x in 0 ..< 16:
      let water = x >= 3 and x <= 12 and y >= 3 and y <= 12
      tiles.add(if water: "1" else: "2")
  """{"format":"sdv-map-1","width":16,"height":16,"tileWidth":64,"tileHeight":64,"properties":{},"tileSheets":[{"id":"sheet","image":"test","sheetWidth":1,"sheetHeight":1,"tileWidth":16,"tileHeight":16,"tileCount":2,"tileProperties":{"0":{"Water":"T"}}}],"layers":[{"id":"Back","width":16,"height":16,"properties":{},"tiles":[""" & tiles.join(",") & """]}]}"""

proc testWorld(seed: int32 = 1): FarmWorld =
  var state = initGameSave()
  state.date = initGameDate(5, Spring, 1)
  result = newFarmWorld(loadMapFromString(splashMapJson()), state,
                        ContentData(), seed)
  result.fishing = initFishingState(result.rng)
  result.fishingLocation = "Town"
  result.timeOfDay = 1200

proc splashContext(): FishSplashContext =
  FishSplashContext(location: "Town", outdoors: true, isFarm: false,
                    farmType: 0, festivalDay: false, fishCaughtCount: 5,
                    fishingLevel: 5, season: Spring, raining: false)

proc findSpawn(world: FarmWorld, wantFrenzy: bool, limit = 20000):
    tuple[seed: int, spawned: bool, frenzy: string] =
  ## Deterministically scan seeds for a spawn (and, when asked, a frenzy).
  for seed in 1 .. limit:
    world.fishing.splashPoints.clear()
    var rng = initCompatRandom(int32(seed))
    let res = world.updateFishSplashPoint(rng, splashContext())
    if res.spawned and (not wantFrenzy or res.frenzyFish.len > 0):
      return (seed, true, res.frenzyFish)
  (0, false, "")

suite "wave16 frenzy: splash divisor":
  test "bite time divides by 4 on the splash and 2 in a frenzy":
    ## FishingRod.cs:425-438 divides timeUntilFishingBite after the 500 ms
    ## clamp. The RNG draws once either way, so the same seed gives exact
    ## ratios.
    var plain = initCompatRandom(7)
    let base = calculateTimeUntilFishingBite(plain,
      BiteParams(fishingLevel: 5))
    var quarterRng = initCompatRandom(7)
    let quarter = calculateTimeUntilFishingBite(quarterRng,
      BiteParams(fishingLevel: 5, splashDivisor: 4))
    var halfRng = initCompatRandom(7)
    let half = calculateTimeUntilFishingBite(halfRng,
      BiteParams(fishingLevel: 5, splashDivisor: 2))
    check quarter == base / 4.0
    check half == base / 2.0

  test "same tile hits normally, one tile around hits only in a frenzy":
    let plain = FishSplashState(active: true, x: 5, y: 5)
    check splashDivisorAt(plain, 5, 5) == 4
    check splashDivisorAt(plain, 6, 5) == 0
    let frenzy = FishSplashState(active: true, x: 5, y: 5,
                                 frenzyFish: "(O)143")
    check splashDivisorAt(frenzy, 5, 5) == 2
    check splashDivisorAt(frenzy, 6, 5) == 2
    check splashDivisorAt(frenzy, 4, 4) == 2
    check splashDivisorAt(frenzy, 7, 5) == 0
    check splashDivisorAt(FishSplashState(), 5, 5) == 0

  test "frenzy getFish reach is Euclidean 2 tiles":
    ## GameLocation.cs:13892: Vector2.Distance <= 2.
    check withinFrenzyReach(5, 5, 5, 5)
    check withinFrenzyReach(7, 5, 5, 5)
    check not withinFrenzyReach(8, 5, 5, 5)
    check withinFrenzyReach(6, 6, 5, 5)       # sqrt(2) <= 2
    check not withinFrenzyReach(7, 7, 5, 5)   # sqrt(8) > 2

  test "frenzy fish resolves through Data/Fish":
    let table = defaultFishTable()
    let fish = frenzyFishEntry(table, "(O)143")
    check fish.isSome
    check fish.get.name == "Catfish"
    let unknown = frenzyFishEntry(table, "(O)999999")
    check unknown.isSome
    check unknown.get.itemId == "999999"

suite "wave16 frenzy: ten-minute update":
  test "a splash can spawn on open water 2..4 tiles from land":
    let world = testWorld()
    let found = findSpawn(world, wantFrenzy = false)
    check found.spawned
    let splash = world.fishing.splashPoints["Town"]
    check splash.active
    check splash.x >= 3 and splash.x <= 12
    check splash.y >= 3 and splash.y <= 12
    check splash.timeOfDay == 1200
    check splash.day == totalDays(world.state.date)

  test "a frenzy fish can spawn and carries a qualified id":
    let world = testWorld()
    let found = findSpawn(world, wantFrenzy = true)
    check found.spawned
    check found.frenzy.len > 0
    check found.frenzy.startsWith("(O)")
    check world.fishing.splashPoints["Town"].frenzyFish == found.frenzy

  test "an old splash expires once it is old enough":
    ## GameLocation.cs:13723-13727: 10% + minutes/1800 after 60 minutes
    ## (120 in a frenzy).
    let world = testWorld()
    world.fishing.splashPoints["Town"] = FishSplashState(
      active: true, x: 7, y: 7, timeOfDay: 1000, day: totalDays(world.state.date))
    var cleared = false
    for seed in 1 .. 500:
      var rng = initCompatRandom(int32(seed))
      let res = world.updateFishSplashPoint(rng, splashContext())
      if res.cleared:
        cleared = true
        break
    check cleared
    check not world.fishing.splashPoints["Town"].active

  test "yesterday's splash is dropped before the roll":
    ## GameLocation.DayUpdate clears it (:5242-5244), so a stale entry can
    ## never be hit by the bobber on the next day.
    let world = testWorld()
    world.fishing.splashPoints["Town"] = FishSplashState(
      active: true, x: 7, y: 7, timeOfDay: 2300,
      day: totalDays(world.state.date) - 1)
    # Find a seed that neither spawns nor clears: the entry must still be
    # gone, which proves the reset happened before either roll.
    var sawStale = false
    for seed in 1 .. 200:
      var rng = initCompatRandom(int32(seed))
      let res = world.updateFishSplashPoint(rng, splashContext())
      if not res.spawned and not res.cleared:
        sawStale = true
        break
    check sawStale
    check not world.fishing.splashPoints["Town"].active

  test "interior or unnamed locations never spawn":
    let world = testWorld()
    var ctx = splashContext()
    ctx.outdoors = false
    var rng = initCompatRandom(1)
    check not world.updateFishSplashPoint(rng, ctx).spawned
    ctx = splashContext()
    ctx.location = ""
    rng = initCompatRandom(1)
    check not world.updateFishSplashPoint(rng, ctx).spawned

  test "the Farm only splashes on the Riverland layout":
    ## GameLocation.cs:13688: `(!(this is Farm) || Game1.whichFarm == 1)`.
    var ctx = splashContext()
    ctx.location = "Farm"
    ctx.isFarm = true
    ctx.farmType = 0
    var sawSpawn = false
    for seed in 1 .. 300:
      let world = testWorld()
      var rng = initCompatRandom(int32(seed))
      if world.updateFishSplashPoint(rng, ctx).spawned:
        sawSpawn = true
        break
    check not sawSpawn
    ctx.farmType = 1
    var riverSpawn = false
    for seed in 1 .. 300:
      let world = testWorld()
      var rng = initCompatRandom(int32(seed))
      if world.updateFishSplashPoint(rng, ctx).spawned:
        riverSpawn = true
        break
    check riverSpawn

suite "wave16 frenzy: splash render":
  test "the splash ripple emits quads and a frenzy emits more":
    var commands = newSeq[RhiCmd](64)
    let base = FishingViewState(splashActive: true, splashX: 100,
                                splashY: 200, splashMs: 500)
    let plain = drawFishSplash(addr commands[0], 0, cint(commands.len), base)
    check plain > 0
    var frenzyState = base
    frenzyState.splashFrenzy = true
    let frenzy = drawFishSplash(addr commands[0], 0, cint(commands.len),
                               frenzyState)
    check frenzy > plain

  test "an inactive splash draws nothing":
    var commands = newSeq[RhiCmd](8)
    let state = FishingViewState(splashActive: false)
    check drawFishSplash(addr commands[0], 0, cint(commands.len), state) == 0
