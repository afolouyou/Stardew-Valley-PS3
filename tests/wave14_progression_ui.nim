## Wave 14 lane PROGRESSION-UI: the perfection tracker panel, the mastery
## claim presentation and the buff-icon slot manager. Pure state plus a
## command-budget check with fixture fonts; no texture upload, no console.

import std/unittest

import bones_rhi
import text

import stardew_ps3/ui/[mastery_ui, pages_collections, pages_common,
                       perfection_ui]
import stardew_ps3/render/[buff_view, font, perfection_view, texture]
import stardew_ps3/sim/[mastery, perfection]

const
  FontSlotLocal = 11

proc fixtureFont(atlasY, glyphH, lineH: int): RhiFont =
  result = RhiFont(atlasSlot: FontSlotLocal, atlasWidth: 128,
                   atlasHeight: 400, atlasY: atlasY, lineHeight: lineH,
                   ascent: lineH - 2)
  for cp in 32 .. 126:
    result.glyphs.add RhiGlyph(
      codepoint: int32(cp),
      x: int32(((cp - 32) mod 16) * 8), y: int32(((cp - 32) div 16) * glyphH),
      w: 8, h: int32(glyphH), xOffset: 0, yOffset: 0, xAdvance: 8)

proc installFixtureFonts() =
  let atlas = Texture(width: 128, height: 400,
                      rgba: newSeq[uint8](128 * 400 * 4))
  installFont(fontSmall, fixtureFont(atlasY = 272, glyphH = 10, lineH = 28),
              atlas)
  installFont(fontSprite, fixtureFont(atlasY = 0, glyphH = 40, lineH = 42),
              atlas)

proc fullInputs(): PerfectionInputs =
  PerfectionInputs(shippedPercent: 1.0, obeliskTypesBuilt: 4,
                   hasGoldClock: true, completedAllMonsterSlayerQuests: true,
                   maxedFriendshipPercent: 1.0, farmerLevel: 25,
                   foundAllStardrops: true, cookedRecipesPercent: 1.0,
                   craftedRecipesPercent: 1.0, fishCaughtPercent: 1.0,
                   goldenWalnutsFound: 130)

suite "wave14 perfection tracker rows":
  test "an empty save lists every requirement unmet":
    let rows = perfectionRows(PerfectionInputs())
    check rows.len == 11
    for entry in rows:
      check not entry.got
    check percentGameComplete(PerfectionInputs()) == 0.0

  test "a complete save marks every row and scores 100 percent":
    let rows = perfectionRows(fullInputs())
    for entry in rows:
      check entry.got
    check percentGameComplete(fullInputs()) == 1.0
    check perfectionBarSegments(1.0) == PerfectionBarSegments

  test "details carry the raw value, not only a flag":
    let rows = perfectionRows(PerfectionInputs(obeliskTypesBuilt: 2,
                                               farmerLevel: 17,
                                               goldenWalnutsFound: 40))
    check rows[1].detail == "2/4 built"
    check rows[5].detail == "17/25"
    check rows[10].detail == "40/130"
    check not rows[10].got

  test "percent text keeps whole numbers clean and rounds fractions":
    check percentText(0.0) == "0%"
    check percentText(0.5) == "50%"
    check percentText(1.0) == "100%"
    check percentText(0.123) == "12.3%"
    check percentText(2.0) == "100%"   # clamped
    check perfectionSummary(0.5) == "Perfection 50%"

  test "grandpa candles clamp to four and follow the shrine rank":
    check grandpaCandlePositions(0).len == 0
    check grandpaCandlePositions(2).len == 2
    check grandpaCandlePositions(9).len == GrandpaCandleCount
    check grandpaRank(0) == "A humble start"
    check grandpaRank(2) == "A growing farm"
    check grandpaRank(3) == "A thriving farm"
    check grandpaRank(4) == "A perfect farm"
    check grandpaSummary(12, 4, 21) == "Grandpa: 4/4 candles (score 12/21)"

suite "wave14 collections perfection toggle":
  test "Square opens and closes the tracker without touching the tab":
    var state = CollectionsPageState(tab: ctFish)
    check not state.showPerfection
    check state.handleCollections(GameMenuInput(secondary: true), MenuData())
    check state.showPerfection
    check state.tab == ctFish
    # List keys are ignored while the tracker is up.
    check not state.handleCollections(GameMenuInput(right: true), MenuData())
    check state.tab == ctFish
    check state.handleCollections(GameMenuInput(secondary: true), MenuData())
    check not state.showPerfection
    check state.handleCollections(GameMenuInput(right: true), MenuData())
    check state.tab == ctMinerals

  test "the tracker draws inside the page body and stays under budget":
    installFixtureFonts()
    var data = MenuData()
    let inputs = fullInputs()
    data.perfectionPercent = percentGameComplete(inputs)
    data.perfectionRows = perfectionRows(inputs)
    data.grandpaScore = 12
    data.grandpaCandles = 4
    data.grandpaMaxScore = 21
    var buffer = newSeq[RhiCmd](4096)
    let count = int(drawPerfectionPanel(addr buffer[0], 0, cint(buffer.len),
                                       32, 150, 800, 420, data))
    check count > 0
    # 393 commands with the fixture font (one quad per glyph); the real 8192
    # FIFO has plenty of headroom, and this pins a regression to the page.
    check count < 1200

suite "wave14 mastery claim presentation":
  test "the plaque positions come from addSkillFlairPlaque":
    let farming = masteryPlaque(msFarming)
    check (farming.x, farming.y, farming.w, farming.h) == (113, 61, 15, 21)
    let combat = masteryPlaque(msCombat)
    check (combat.x, combat.y) == (53, 75)

  test "all five plaques gate the candle sequence":
    var claimed: set[MasterySkill]
    check not allMasteryPlaquesClaimed(claimed)
    for skill in MasterySkill:
      claimed.incl skill
    check allMasteryPlaquesClaimed(claimed)
    check masteryPresentation(claimed, 0).visibleCandles == 0
    check masteryPresentation(claimed, 499).visibleCandles == 0
    check masteryPresentation(claimed, 500).visibleCandles == 1
    check masteryPresentation(claimed, 1299).visibleCandles == 4
    check masteryPresentation(claimed, 1300).visibleCandles == 5

  test "hat, theme and toast keep their vanilla delays":
    var claimed: set[MasterySkill]
    for skill in MasterySkill:
      claimed.incl skill
    check not masteryPresentation(claimed, 249).showHat
    check masteryPresentation(claimed, 250).showHat
    check not masteryPresentation(claimed, 1999).playTheme
    check masteryPresentation(claimed, 2000).playTheme
    check not masteryPresentation(claimed, 3999).showToast
    check masteryPresentation(claimed, 4000).showToast
    # Not animating: the finished shrine is shown at once.
    let instant = masteryPresentation(claimed, -1)
    check instant.visibleCandles == 5
    check instant.showHat
    check not instant.showToast

  test "an incomplete set shows nothing":
    var claimed: set[MasterySkill]
    claimed.incl msFarming
    let p = masteryPresentation(claimed, 5000)
    check not p.completed
    check p.visibleCandles == 0

suite "wave14 buff icon slot manager":
  test "slot 12 is only borrowed when every owner is idle":
    check planBuffIconSlot(false, false, false, false, false, false).useIcons
    for reason in [
        planBuffIconSlot(true, false, false, false, false, false),
        planBuffIconSlot(false, true, false, false, false, false),
        planBuffIconSlot(false, false, true, false, false, false),
        planBuffIconSlot(false, false, false, true, false, false),
        planBuffIconSlot(false, false, false, false, true, false),
        planBuffIconSlot(false, false, false, false, false, true)]:
      check not reason.useIcons
    check planBuffIconSlot(true, false, false, false, false, false).reason ==
      "menu"

  test "the 16x16 cell is read row-major from the sheet":
    # TileSheets/BuffsIcons is 192x64: 12 columns by 4 rows.
    check buffIconSrcRect(0, 192, 64) == (0, 0, 16, 16)
    check buffIconSrcRect(11, 192, 64) == (176, 0, 16, 16)
    check buffIconSrcRect(12, 192, 64) == (0, 16, 16, 16)
    check buffIconSrcRect(47, 192, 64) == (176, 48, 16, 16)
    # Out of range or an unbound sheet draws nothing.
    check buffIconSrcRect(48, 192, 64).w == 0
    check buffIconSrcRect(-1, 192, 64).w == 0
    check buffIconSrcRect(0, 0, 0).w == 0

  test "icon rows emit slot 12 quads; text rows do not":
    installFixtureFonts()
    let entries = @[BuffHudEntry(label: "Coffee", secondsLeft: 60,
                                 iconIndex: 0)]
    var buffer = newSeq[RhiCmd](256)
    let iconCount = int(drawBuffHud(addr buffer[0], 0, cint(buffer.len),
                                   entries, 1280, 720, iconSlot = 12,
                                   iconSheetWidth = 192, iconSheetHeight = 64))
    check iconCount > 0
    var slot12 = 0
    for i in 0 ..< iconCount:
      if rhiKind(buffer[i].kind) == RhiKindTexturedQuadAlpha and
         rhiCmdSlot(buffer[i].kind) == 12:
        inc slot12
    check slot12 == 1
    let textCount = int(drawBuffHud(addr buffer[0], 0, cint(buffer.len),
                                   entries, 1280, 720))
    check textCount > 0
    for i in 0 ..< textCount:
      check not (rhiKind(buffer[i].kind) == RhiKindTexturedQuadAlpha and
                 rhiCmdSlot(buffer[i].kind) == 12)
