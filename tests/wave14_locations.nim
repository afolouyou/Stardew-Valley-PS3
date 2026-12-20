## Wave 14 lane LOCATIONS: Night Market attractions (Submarine, Mermaid),
## the Beach Night Market stalls and the Mountain Quarry day update.
##
## Every check is host-only and pure: no map staging is required.

import std/[options, tables, unittest]
import stardew_ps3/sim/[calendar, festival, night_market, quarry, rng]

suite "wave 14 submarine":
  test "ticket costs 1000g and submerges":
    var st = initSubmarineState()
    var money = 1500'i64
    check st.boardSubmarine(money) == sbBoarded
    check money == 500
    check st.submerged
    # A second press while submerged does nothing.
    var money2 = 5000'i64
    check st.boardSubmarine(money2) == sbAlreadySubmerged
    check money2 == 5000

  test "no ticket without enough money":
    var st = initSubmarineState()
    var money = 999'i64
    check st.boardSubmarine(money) == sbNoMoney
    check money == 999
    check not st.submerged

  test "20 s descent then the curtain opens over 5 s":
    var st = initSubmarineState()
    var money = 1000'i64
    discard st.boardSubmarine(money)
    st.stepSubmarine(16)
    check st.hasLitSubmergeLight
    check st.submergeTimer == 20000.0 - 16.0
    check not st.canFishSubmarine()
    # Finish the descent: the curtain starts opening at 0.0002/ms.
    st.stepSubmarine(19984)
    check st.submergeTimer == 0.0
    check st.curtainMovement == CurtainStepPerMs
    st.stepSubmarine(5001)
    check st.curtainOpenPercent == 1.0
    check st.curtainMovement == 0.0
    check st.canFishSubmarine()

  test "ascend needs an open curtain and resets at the surface":
    var st = initSubmarineState()
    var money = 1000'i64
    discard st.boardSubmarine(money)
    check not st.canAscendSubmarine()
    st.stepSubmarine(20000)
    st.stepSubmarine(5001)
    check st.canAscendSubmarine()
    check st.ascendSubmarine()
    st.stepSubmarine(16)
    check st.hasLitAscendLight
    check st.localAscending
    check st.curtainMovement == -CurtainStepPerMs
    st.stepSubmarine(20000)
    check not st.submerged
    check not st.ascending
    check st.curtainOpenPercent == 0.0
    check not st.canFishSubmarine()

suite "wave 14 mermaid":
  test "clam tones are inert for the first 68 s":
    var st = initMermaidState()
    check not st.canPlayClams()
    check not st.playClam(0, alreadyHasPearl = false)
    check st.clamTones.len == 0
    st.stepMermaid(68000)
    check st.canPlayClams()

  test "0,4,3,1,2 awards the pearl once":
    var st = initMermaidState()
    st.stepMermaid(68000)
    var awarded = false
    for tone in [0, 4, 3, 1, 2]:
      awarded = st.playClam(tone, alreadyHasPearl = false)
    check awarded
    check st.pearlAwarded
    check not st.playClam(2, alreadyHasPearl = false)

  test "a wrong fifth tone does not award and the window slides":
    var st = initMermaidState()
    st.stepMermaid(68000)
    for tone in [0, 4, 3, 1, 4]:
      discard st.playClam(tone, alreadyHasPearl = false)
    check not st.pearlAwarded
    # The last five are now 4,3,1,4,...; the sequence must match exactly.
    check not st.playClam(2, alreadyHasPearl = false)
    check st.clamTones == @[4, 3, 1, 4, 2]

  test "an already-received pearl is not handed out again":
    var st = initMermaidState()
    st.stepMermaid(68000)
    var awarded = false
    for tone in [0, 4, 3, 1, 2]:
      awarded = st.playClam(tone, alreadyHasPearl = true)
    check not awarded
    check not st.pearlAwarded

  test "tone pitches match the clam draws":
    check mermaidTonePitch(0) == 300
    check mermaidTonePitch(1) == 600
    check mermaidTonePitch(2) == 800
    check mermaidTonePitch(3) == 1000
    check mermaidTonePitch(4) == 1200
    check mermaidTonePitch(9) == 1200

suite "wave 14 beach night market":
  proc passives(): Table[string, PassiveFestivalInfo] =
    result = initTable[string, PassiveFestivalInfo]()
    result["NightMarket"] = PassiveFestivalInfo(
      season: Winter, startDay: 15, endDay: 17, condition: "",
      mapReplacements: {"Beach": "BeachNightMarket"}.toTable)

  test "the market runs winter 15-17 and numbers the days":
    let p = passives()
    check nightMarketDayOf(p, initGameDate(14, Winter, 1)) == -1
    check nightMarketDayOf(p, initGameDate(15, Winter, 1)) == 1
    check nightMarketDayOf(p, initGameDate(17, Winter, 1)) == 3
    check nightMarketDayOf(p, initGameDate(18, Winter, 1)) == -1
    check nightMarketDayOf(p, initGameDate(16, Fall, 1)) == -1

  test "Beach is replaced by the Night Market map while it runs":
    let p = passives()
    check mapReplacementFor(p, initGameDate(16, Winter, 1), "Beach") ==
      some("BeachNightMarket")
    check mapReplacementFor(p, initGameDate(16, Winter, 1), "Town") ==
      none(string)
    check mapReplacementFor(p, initGameDate(16, Fall, 1), "Beach") ==
      none(string)

  test "stalls open at 5 pm":
    check not nightMarketShopOpen(1650)
    check not nightMarketShopOpen(1690)
    check nightMarketShopOpen(1700)
    check nightMarketShopOpen(2350)

  test "painting key and furniture id follow day and year":
    check paintingMailKey(1, 1) == "NightMarketYear1Day1_paintingSold"
    check paintingMailKey(3, 2) == "NightMarketYear3Day2_paintingSold"
    check paintingFurnitureItemId(1, 1) == "1838"
    check paintingFurnitureItemId(1, 2) == "1840"
    check paintingFurnitureItemId(1, 3) == "1842"
    # A new year shifts by six furniture ids.
    check paintingFurnitureItemId(2, 1) == "1844"
    check paintingFurnitureItemId(3, 1) == "1850"
    check paintingItemId(1, 2) == "(F)1840"

  test "painting costs 1200g and is once per market day":
    var money = 1300'i64
    check canBuyPainting(money, alreadySold = false)
    check not canBuyPainting(money, alreadySold = true)
    check buyPainting(money)
    check money == 100
    var poor = 1199'i64
    check not buyPainting(poor)
    check poor == 1199

  test "warper costs 250g":
    var money = 250'i64
    check canUseWarper(money)
    check buyWarperWarp(money)
    check money == 0
    check not buyWarperWarp(money)

  test "magic boat stock id is per market day":
    check magicBoatShopId(1) == "Festival_NightMarket_MagicBoat_Day1"
    check magicBoatShopId(3) == "Festival_NightMarket_MagicBoat_Day3"

suite "wave 14 mountain quarry":
  test "attempt count is 5 + 2 per year, capped at 16":
    check quarrySpawnAttempts(1) == 7
    check quarrySpawnAttempts(2) == 9
    check quarrySpawnAttempts(5) == 15
    check quarrySpawnAttempts(6) == 16
    check quarrySpawnAttempts(20) == 16

  test "closed tiles consume draws but place nothing":
    var rng = initCompatRandom(1234)
    let openNone = proc(x, y: int): bool = false
    check quarryDayUpdate(rng, 1, openNone).len == 0

  test "every spawn lands inside the quarry rectangle":
    let openAll = proc(x, y: int): bool = true
    for seed in [1'i32, 7, 99, 1234, 424242]:
      var rng = initCompatRandom(seed)
      for spawn in quarryDayUpdate(rng, 4, openAll):
        check spawn.x >= QuarryRectX
        check spawn.x < QuarryRectX + QuarryRectW
        check spawn.y >= QuarryRectY
        check spawn.y < QuarryRectY + QuarryRectH

  test "the same seed reproduces the same quarry":
    let openAll = proc(x, y: int): bool = true
    var a = initCompatRandom(2026)
    var b = initCompatRandom(2026)
    check quarryDayUpdate(a, 3, openAll) == quarryDayUpdate(b, 3, openAll)

  test "object ids carry the vanilla minutes":
    let openAll = proc(x, y: int): bool = true
    var seenIds: seq[string]
    for seed in 0'i32 .. 200:
      var rng = initCompatRandom(seed)
      for spawn in quarryDayUpdate(rng, 2, openAll):
        if spawn.kind == qsTree:
          check spawn.treeType in 1 .. 2
          check spawn.growthStage == 1
          continue
        seenIds.add spawn.itemId
        case spawn.itemId
        of "46": check spawn.minutesUntilReady == 12
        of "2", "4", "6", "8", "10", "12", "14":
          check spawn.minutesUntilReady == 5
        of "SeedSpot", "590": check spawn.minutesUntilReady == 0
        of "765": check spawn.minutesUntilReady == 16
        of "764": check spawn.minutesUntilReady == 8
        of "290": check spawn.minutesUntilReady == 5
        of "751": check spawn.minutesUntilReady == 3
        of "BasicCoalNode0", "BasicCoalNode1":
          check spawn.minutesUntilReady == 5
        of "32", "38", "40", "42", "668", "670":
          check spawn.minutesUntilReady == 2
        else: check false
    # The 16-attempt cap means the common ore branch must show up.
    check "32" in seenIds or "38" in seenIds or "40" in seenIds or
      "42" in seenIds or "668" in seenIds or "670" in seenIds
