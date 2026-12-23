## Wave 15 lane UI-FINAL: real claim sprites for the mastery shrine, the
## buff-icon edge cases and the perfection tracker navigation. Pure state plus
## command-level checks with fixture fonts; no texture upload, no console.

import std/unittest

import bones_rhi
import text

import stardew_ps3/ui/[mastery_ui, pages_collections, pages_common,
                       perfection_ui]
import stardew_ps3/render/[buff_view, font, mastery_view, perfection_view,
                           texture]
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

proc allClaimed(): set[MasterySkill] =
  for skill in MasterySkill:
    result.incl skill

suite "wave15 mastery claim sprites":
  test "source rectangles come from the decompiled sheets":
    # MasteryTrackerMenu.cs:338-406 and :52-181.
    check MasteryCandleSrc == (x: 536, y: 1945, w: 8, h: 8)
    check MasteryHatSrc == (x: 483, y: 0, w: 29, h: 27)
    check MasteryRewardIconSrc == (x: 103, y: 90, w: 17, h: 16)
    check MasteryClaimButtonSrc == (x: 0, y: 123, w: 42, h: 21)

  test "each plaque carries its Cursors_1_6 origin and size":
    check (masteryPlaque(msCombat).srcX, masteryPlaque(msCombat).srcY,
           masteryPlaque(msCombat).w, masteryPlaque(msCombat).h) ==
      (0, 59, 9, 21)
    check (masteryPlaque(msForaging).srcX, masteryPlaque(msForaging).w) ==
      (10, 10)
    check (masteryPlaque(msFarming).srcX, masteryPlaque(msFarming).w) ==
      (21, 15)
    check (masteryPlaque(msFishing).srcX, masteryPlaque(msFishing).w) ==
      (37, 16)
    check (masteryPlaque(msMining).srcX, masteryPlaque(msMining).w) ==
      (54, 16)

  test "the shrine sequence exposes plaques, candles and then the hat":
    let claimed = allClaimed()
    let atStart = masteryShrineSprites(claimed, 0)
    check atStart.len == 5                      # only the five plaques
    for sprite in atStart:
      check sprite.kind == mskPlaque
    let oneCandle = masteryShrineSprites(claimed, 500)
    check oneCandle.len == 7                    # 5 plaques + candle + hat
    check oneCandle[5].kind == mskCandle
    check (oneCandle[5].x, oneCandle[5].y) == (58, 67)
    check oneCandle[6].kind == mskHat
    let finished = masteryShrineSprites(claimed, -1)
    check finished.len == 11                    # 5 plaques + 5 candles + hat
    var candles, hats = 0
    for sprite in finished:
      case sprite.kind
      of mskCandle: inc candles
      of mskHat: inc hats
      of mskPlaque: discard
    check candles == 5
    check hats == 1

  test "an incomplete set shows only its claimed plaques":
    var claimed: set[MasterySkill]
    claimed.incl msMining
    let sprites = masteryShrineSprites(claimed, 5000)
    check sprites.len == 1
    check sprites[0].kind == mskPlaque
    check sprites[0].skill == msMining

  test "the panel emits candle quads on slot 9 and shrine art on slot 14":
    installFixtureFonts()
    var view = MasteryView(
      screenWidth: 1280, screenHeight: 720, page: mpOverview,
      track: msFarming, claimed: allClaimed(), claimElapsedMs: -1,
      cursorsSlot: 9, cursorsWidth: 704, cursorsHeight: 2320,
      sheetSlot: 14, sheetWidth: 512, sheetHeight: 512)
    var buffer = newSeq[RhiCmd](4096)
    let count = int(drawMasteryPanel(addr buffer[0], 0, cint(buffer.len), view))
    check count > 0
    var slot9, slot14 = 0
    for i in 0 ..< count:
      if rhiKind(buffer[i].kind) == RhiKindTexturedQuadAlpha:
        case rhiCmdSlot(buffer[i].kind)
        of 9: inc slot9
        of 14: inc slot14
        else: discard
    check slot9 == 5      # five spirit candles from LooseSprites/Cursors
    check slot14 == 6     # five plaques + the Grandpa hat
    # Without the 1.6 sheet the same sequence stays visible as shapes.
    view.sheetWidth = 0
    let fallback = int(drawMasteryPanel(addr buffer[0], 0, cint(buffer.len),
                                       view))
    check fallback > 0

suite "wave15 buff icon edge cases":
  test "events and dialogue also own the overlay slot":
    check not planBuffIconSlot(false, false, false, false, false, false,
                               eventOpen = true).useIcons
    check planBuffIconSlot(false, false, false, false, false, false,
                           eventOpen = true).reason == "event"
    check planBuffIconSlot(false, false, false, false, false, false,
                           dialogueOpen = true).reason == "dialogue"
    # A menu still wins over an event reason (the menu chrome binds first).
    check planBuffIconSlot(true, false, false, false, false, false,
                           eventOpen = true).reason == "menu"
    check planBuffIconSlot(false, false, false, false, false, false).useIcons

suite "wave15 perfection tracker navigation":
  test "the layout splits eleven rows into two columns of eight":
    let layout = perfectionLayout(11, PerfectionBodyHeight)
    check layout.perColumn == 8
    check layout.columns == 2
    check perfectionCell(0, layout.perColumn) == (column: 0, row: 0)
    check perfectionCell(7, layout.perColumn) == (column: 0, row: 7)
    check perfectionCell(8, layout.perColumn) == (column: 1, row: 0)
    check perfectionCell(10, layout.perColumn) == (column: 1, row: 2)
    # A shorter body keeps one row per column instead of dividing by zero.
    let tight = perfectionLayout(11, 120)
    check tight.perColumn == 1
    check tight.columns == 11

  test "the cursor clamps to the row count":
    check clampPerfectionCursor(-3, 11) == 0
    check clampPerfectionCursor(5, 11) == 5
    check clampPerfectionCursor(99, 11) == 10
    check clampPerfectionCursor(4, 0) == 0

  test "Up/Down walk rows and Left/Right hop a column":
    var state = CollectionsPageState(showPerfection: true)
    let data = MenuData(perfectionRows: perfectionRows(PerfectionInputs()))
    check data.perfectionRows.len == 11
    check state.handleCollections(GameMenuInput(down: true), data)
    check state.perfectionCursor == 1
    check state.handleCollections(GameMenuInput(right: true), data)
    check state.perfectionCursor == 9
    check state.handleCollections(GameMenuInput(right: true), data)
    check state.perfectionCursor == 10
    # At the last row nothing changes.
    check not state.handleCollections(GameMenuInput(down: true), data)
    check state.handleCollections(GameMenuInput(up: true), data)
    check state.perfectionCursor == 9
    check state.handleCollections(GameMenuInput(left: true), data)
    check state.perfectionCursor == 1

  test "reopening the tracker resets the cursor":
    var state = CollectionsPageState(showPerfection: true, perfectionCursor: 7)
    let data = MenuData(perfectionRows: perfectionRows(PerfectionInputs()))
    check state.handleCollections(GameMenuInput(secondary: true), data)
    check not state.showPerfection
    check state.handleCollections(GameMenuInput(secondary: true), data)
    check state.showPerfection
    check state.perfectionCursor == 0

  test "the panel draws the focused row and stays under budget":
    installFixtureFonts()
    var data = MenuData()
    data.perfectionPercent = 0.5
    data.perfectionRows = perfectionRows(PerfectionInputs())
    data.grandpaScore = 8
    data.grandpaCandles = 3
    data.grandpaMaxScore = 21
    var buffer = newSeq[RhiCmd](4096)
    let count = int(drawPerfectionPanel(addr buffer[0], 0, cint(buffer.len),
                                       32, 150, 800, 470, data, cursor = 8))
    check count > 0
    check count < 1200
