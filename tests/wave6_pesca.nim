## Wave 6 lane PESCA: Data/Fish loading, tackle and treasure in the BobberBar,
## fish size/quality, crab pots and the fishing view.
##
## Anchors: StardewValley.Menus/BobberBar.cs, StardewValley.Tools/FishingRod.cs,
## StardewValley.Objects/CrabPot.cs, StardewValley/GameLocation.cs.

import std/[json, options, strutils, tables, unittest]
import bones_rhi
import stardew_ps3/sim/[calendar, fishing, fishing_flow, items, model, rng]
import stardew_ps3/content/fish_data
import stardew_ps3/render/fishing_view

proc bite(seed: uint64, params: BiteParams): float64 =
  var r = createDailyRandom(seed, 1, 0, 1)
  calculateTimeUntilFishingBite(r, params)

suite "wave6 pesca: Data/Fish":
  test "normal rows map every column the game reads":
    let fish = parseFishEntry("143", "Catfish/75/mixed/12/72/600 2400/" &
      "spring fall winter/rainy/689 .4 680 .1/4/.4/.1/0/true")
    check fish.name == "Catfish"
    check fish.difficulty == 75
    check fish.behavior == fbMixed
    check fish.minSize == 12 and fish.maxSize == 72
    check fish.timeSpans == "600 2400"
    check fish.seasons == "spring fall winter"
    check fish.weather == "rainy"
    check fish.baitPreferences == "689 .4 680 .1"
    check fish.maxDepth == 4
    check abs(fish.chance - 0.4) < 1e-9
    check abs(fish.depthMultiplier - 0.1) < 1e-9
    check fish.minLevel == 0
    check fish.isTutorialFish
    check not fish.isTrap

  test "trap rows reuse the columns for crab pots":
    # CrabPot.cs:395-400: column 2 chance, column 3 bait, column 4 water type.
    let crab = parseFishEntry("717",
      "Crab/trap/.1/684 .45/ocean/1/20/false")
    check crab.isTrap
    check crab.name == "Crab"
    check abs(crab.crabPotChance - 0.1) < 1e-9
    check crab.crabPotBaitPreferences == "684 .45"
    check crab.crabPotFishTypes == @["ocean"]

  test "the JSON dictionary loads into a FishTable":
    let node = parseJson("""{"145":"Sunfish/30/mixed/5/15/600 1900/spring summer/sunny/683 .2/1/.45/.1/0/true","717":"Crab/trap/.1/684 .45/ocean/1/20/false"}""")
    let table = parseFishJson(node)
    check table.len == 2
    check table["145"].name == "Sunfish"
    check table["717"].isTrap
    check fishById(table, "145").get.behavior == fbMixed
    check fishById(table, "999").isNone

  test "favourite bait is a membership check on column 8":
    let catfish = parseFishEntry("143",
      "Catfish/75/mixed/12/72/600 2400/spring/rainy/689 .4 680 .1/4/.4/.1/0/true")
    check catfish.isFavBait("(O)689")
    check catfish.isFavBait("689")
    check not catfish.isFavBait("(O)685")
    check not catfish.isFavBait("")

  test "behavior names map like BobberBar.cs:166-179":
    for (raw, expected) in [("mixed", fbMixed), ("dart", fbDart),
                            ("smooth", fbSmooth), ("sinker", fbSinker),
                            ("floater", fbFloater), ("bogus", fbMixed)]:
      check parseFishEntry("1", "Fish/10/" & raw & "/1/2//both///0/0/0").behavior ==
        expected

suite "wave6 pesca: size, quality and tackle":
  test "size fraction reproduces FishingRod.cs:906-916 deterministically":
    var a = createDailyRandom(42, 1, 0, 1)
    var b = createDailyRandom(42, 1, 0, 1)
    let first = rollFishSizeFraction(a, 4, 10, favBait = true)
    check first == rollFishSizeFraction(b, 4, 10, favBait = true)
    check first >= 0.0 and first <= 1.0
    var c = createDailyRandom(42, 1, 0, 1)
    var d = createDailyRandom(42, 1, 0, 1)
    # Same draws, the favourite-bait 1.2x applies before the jitter roll.
    check rollFishSizeFraction(d, 4, 10, favBait = true) >=
      rollFishSizeFraction(c, 4, 10, favBait = false)

  test "fish size and quality follow the constructor (:181-200)":
    # fraction .5 -> int(5 + 10*.5) + 1 = 11, quality 1.
    var bar = initBobberBar(10, fbMixed, 0, true, minFishSize = 5,
                           maxFishSize = 15, fishSizeFraction = 0.5)
    check bar.fishSize == 11
    check bar.fishQuality == 1
    var low = initBobberBar(10, fbMixed, 0, true, minFishSize = 5,
                           maxFishSize = 15, fishSizeFraction = 0.1)
    check low.fishQuality == 0
    var high = initBobberBar(10, fbMixed, 0, true, minFishSize = 5,
                            maxFishSize = 15, fishSizeFraction = 0.9)
    check high.fishQuality == 2

  test "training rod zeroes quality and pins the minimum size":
    var bar = initBobberBar(10, fbMixed, 0, true, trainingRod = true,
                           minFishSize = 5, maxFishSize = 15,
                           fishSizeFraction = 0.9)
    check bar.fishQuality == 0
    check bar.fishSize == 5

  test "quality bobber (877) raises quality, cork (695) the bar height":
    var wild = initBobberBar(10, fbMixed, 0, true,
                            bobbers = @["(O)877"], minFishSize = 5,
                            maxFishSize = 15, fishSizeFraction = 0.9)
    check wild.fishQuality == 4        # 2 -> 3 clamped to 4 (:192-195)
    var cork = initBobberBar(10, fbMixed, 0, true, bobbers = @["(O)695"])
    check cork.barHeight == 96.0 + 24.0
    check cork.barPos == 568.0 - cork.barHeight
    var deluxe = initBobberBar(10, fbMixed, 0, true, baitId = "(O)DeluxeBait")
    check deluxe.barHeight == 96.0 + 12.0

  test "lead bobber damps the bottom bounce (:458-465)":
    var rng = createDailyRandom(5, 1, 0, 1)
    var plain = initBobberBar(0, fbMixed, 0, true)
    plain.barPos = 568 - plain.barHeight - 0.1
    plain.barSpeed = 5
    plain.updateBobberBar(rng, held = false)
    var lead = initBobberBar(0, fbMixed, 0, true, bobbers = @["(O)692"])
    lead.barPos = 568 - lead.barHeight - 0.1
    lead.barSpeed = 5
    lead.updateBobberBar(rng, held = false)
    check lead.barSpeed > plain.barSpeed   # bounce multiplied by 0.1

  test "barbed hook (691) pulls the bar toward the fish":
    var rngA = createDailyRandom(9, 1, 0, 1)
    var rngB = createDailyRandom(9, 1, 0, 1)
    # bar 368..464, fish above the bar centre -> the hook pulls the bar down.
    var bar = initBobberBar(0, fbMixed, 0, true, bobbers = @["(O)691"])
    bar.barPos = 400
    bar.fishPos = 400
    bar.updateBobberBar(rngA, held = false)
    var plain = initBobberBar(0, fbMixed, 0, true)
    plain.barPos = 400
    plain.fishPos = 400
    plain.updateBobberBar(rngB, held = false)
    check bar.barSpeed < plain.barSpeed

suite "wave6 pesca: treasure and challenge bait":
  test "the chest fills and is caught while the bar overlaps it":
    var rng = createDailyRandom(21, 1, 0, 1)
    # No first-catch penalty, so progress cannot end the minigame early.
    var bar = initBobberBar(0, fbMixed, 0, false, treasure = true,
                           treasureAppearTimer = 0.1)
    bar.treasureScale = 1.0   # already appeared: do not re-roll the position
    bar.treasurePosition = 300.0
    var steps = 0
    while not bar.treasureCaught and steps < 200:
      bar.barPos = 300       # hold the bar steady over the chest
      bar.barSpeed = 0
      bar.updateBobberBar(rng, held = false)
      inc steps
    check bar.treasureCaught
    check steps == 75        # 1/0.0135 rounded up

  test "trap bobber (694) reduces the out-of-bar penalty":
    var rngA = createDailyRandom(31, 1, 0, 1)
    var rngB = createDailyRandom(31, 1, 0, 1)
    var plain = initBobberBar(0, fbMixed, 0, true)
    plain.fishPos = 100
    plain.progress = 0.5
    plain.updateBobberBar(rngA, held = false)
    var trap = initBobberBar(0, fbMixed, 0, true, bobbers = @["(O)694"])
    trap.fishPos = 100
    trap.progress = 0.5
    trap.updateBobberBar(rngB, held = false)
    check trap.progress > plain.progress
    check abs((0.5 - trap.progress) - 0.002) < 1e-9

  test "treasure hunter (693) suppresses the miss penalty while overlapping":
    var rng = createDailyRandom(33, 1, 0, 1)
    var bar = initBobberBar(0, fbMixed, 0, true, treasure = true,
                           treasureAppearTimer = 0.0,
                           bobbers = @["(O)693"])
    bar.barPos = 300
    bar.treasureScale = 1.0
    bar.treasurePosition = 300.0
    bar.fishPos = 100
    bar.progress = 0.5
    bar.fishShake = true
    bar.updateBobberBar(rng, held = false)
    check bar.progress == 0.5
    check bar.perfect

  test "challenge bait spends fish and zeroes progress on the last miss":
    var rng = createDailyRandom(35, 1, 0, 1)
    var bar = initBobberBar(0, fbMixed, 0, true, baitId = "(O)ChallengeBait")
    check bar.challengeBaitFishes == 3
    bar.challengeBaitFishes = 1
    bar.fishPos = 100
    bar.progress = 0.5
    bar.fishShake = true
    bar.updateBobberBar(rng, held = false)
    check bar.progress == 0.0
    check bar.finished and not bar.won

  test "fish size shrinks outside the bar every 800 ms (:553-561)":
    var rng = createDailyRandom(37, 1, 0, 1)
    var bar = initBobberBar(0, fbMixed, 0, true, minFishSize = 5,
                           maxFishSize = 15, fishSizeFraction = 0.9)
    let start = bar.fishSize
    bar.fishPos = 100
    bar.fishSizeReductionTimer = 1
    bar.updateBobberBar(rng, held = false, elapsedMs = 10)
    check bar.fishSize == start - 1
    check bar.fishSizeReductionTimer == 800

suite "wave6 pesca: crab pots":
  let traps = @[
    parseFishEntry("715", "Lobster/trap/.05/688 .45/ocean/2/20/false"),
    parseFishEntry("717", "Crab/trap/.1/684 .45/ocean/1/20/false"),
    parseFishEntry("721", "Snail/trap/.25/680 .35/freshwater/1/5/false")]

  test "ocean water only rolls ocean trap fish":
    for seed in 1'u64 .. 30'u64:
      var rng = createDailyRandom(seed, 1, 0, 1)
      let caught = crabPotCatch(rng, traps, ["ocean"], noJunk = true)
      check caught.itemId in ["715", "717"]

  test "freshwater water only rolls freshwater trap fish":
    for seed in 1'u64 .. 30'u64:
      var rng = createDailyRandom(seed, 1, 0, 1)
      let caught = crabPotCatch(rng, traps, ["freshwater"], noJunk = true)
      check caught.itemId == "721"

  test "a pot without bait can still produce junk (CrabPot.cs:447)":
    var sawJunk = false
    for seed in 1'u64 .. 40'u64:
      var rng = createDailyRandom(seed, 1, 0, 1)
      let caught = crabPotCatch(rng, traps, ["ocean"])
      if caught.itemId.len > 0 and parseInt(caught.itemId) in 168 .. 172:
        sawJunk = true
    check sawJunk

suite "wave6 pesca: view":
  test "the treasure chest and its meter emit draw commands":
    var commands = newSeq[RhiCmd](128)
    let base = FishingViewState(screenWidth: 1280, screenHeight: 720,
                                playerX: 640, playerY: 400, facing: 2,
                                cursorsSlot: 9, cursorsTexW: 4096,
                                cursorsTexH: 4096)
    var plain = base
    plain.bar = initBobberBar(0, fbMixed, 0, true)
    let plainCount = drawFishingBar(addr commands[0], 0, cint(commands.len),
                                   plain)
    var withChest = base
    withChest.bar = initBobberBar(0, fbMixed, 0, true, treasure = true)
    withChest.bar.treasureScale = 1.0
    withChest.bar.treasureCatchLevel = 0.5
    withChest.bar.treasurePosition = 100.0
    let chestCount = drawFishingBar(addr commands[0], 0, cint(commands.len),
                                    withChest)
    check chestCount > plainCount
