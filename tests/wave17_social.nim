## Wave 17 Social page: portraits, Cursors hearts and paging.
##
## The vanilla anchors are SocialPage.cs: five entries per page (:145), the
## 112 px row pitch (:825), the heart cell source rects (:826) and the mug-shot
## draw (:411). The port draws the neutral 64x64 portrait cell 1:1 because
## Data/Characters' MugShotSourceRect is not dumped (NPC.cs:5253), and keeps
## the real Cursors heart cells.

import std/[options, unittest]

import bones_rhi
import text

import stardew_ps3/render/[font, pages_menu, slots, texture]
import stardew_ps3/ui/[game_menu, layout, menu_data, pages_common,
                      pages_options, pages_social, ui_scale]

proc fixtureFont(atlasY: int): RhiFont =
  result = RhiFont(atlasSlot: FontSlot, atlasWidth: 128, atlasHeight: 400,
                   atlasY: atlasY, lineHeight: 12, ascent: 10)
  for cp in 32 .. 126:
    result.glyphs.add RhiGlyph(
      codepoint: int32(cp),
      x: int32(((cp - 32) mod 16) * 8), y: int32(((cp - 32) div 16) * 10),
      w: 8, h: 10, xOffset: 0, yOffset: 2, xAdvance: 8)

proc installFixtureFonts() =
  let atlas = texture.Texture(width: 128, height: 400,
                              rgba: newSeq[uint8](128 * 400 * 4))
  installFont(fontSmall, fixtureFont(atlasY = 272), atlas)
  installFont(fontSprite, fixtureFont(atlasY = 0), atlas)

proc sampleData(): MenuData =
  for i in 0 ..< 7:
    result.social.add SocialEntry(
      name: "Villager" & $i, points: i * 250, hearts: i,
      status: (if i == 1: "Dating" elif i == 2: "Married" else: "Friendly"),
      giftsThisWeek: i mod 3, giftsToday: i mod 2, talkedToToday: i mod 2 == 0,
      birthday: "Fall 13")

suite "wave17 social pure rules":
  test "the vanilla heart cell picks the filled/empty Cursors column":
    # SocialPage.cs:820-826: full while index < heart level, empty after.
    for h in 0 ..< 10:
      let full = heartCell(hearts = 4, index = h)
      check full.srcX == (if h < 4: SocialHeartFilledX else: SocialHeartEmptyX)
      check not full.dim

  test "the romanceable locked pair is filled but darkened":
    # SocialPage.cs:818-820: datable, not dating/married, hearts >= 8.
    let locked = heartCell(hearts = 2, index = 8, romanceable = true)
    check locked.srcX == SocialHeartFilledX
    check locked.dim
    let unlocked = heartCell(hearts = 2, index = 8, romanceable = true,
                             dating = true)
    check unlocked.srcX == SocialHeartEmptyX
    check not unlocked.dim
    # A married NPC never shows the locked pair either.
    let spouse = heartCell(hearts = 10, index = 9, romanceable = true,
                           married = true)
    check spouse.srcX == SocialHeartFilledX
    check not spouse.dim

  test "the row draws ten heart cells and never invents a spouse row":
    check heartCellCount(0) == 10
    check heartCellCount(10) == 10
    check heartCellCount(14, romanceable = true, married = true) == 10

  test "the portrait strip maps row i to cell i":
    check portraitSourceY(0) == 0
    check portraitSourceY(1) == SocialPortraitCellH
    check portraitSourceY(4) == 4 * SocialPortraitCellH
    check portraitSourceY(-3) == 0

  test "paging keeps five slots and scrolls the window":
    var state = SocialPageState()
    var data = sampleData()
    check SocialSlotsPerPage == 5
    check pageCount(data) == 2
    for _ in 0 ..< 5:
      discard handleSocial(state, GameMenuInput(down: true), data)
    check state.nav.cursor == 5
    check state.visibleEntries(data).first == 5
    check state.visibleEntries(data).count == 2

  test "the ASCII heart meter is unchanged for text-only fallback":
    check heartsText(0) == ".........."
    check heartsText(2) == "##........"
    check heartsText(10) == "##########"

suite "wave17 social render":
  setup:
    installFixtureFonts()
  teardown:
    setUiScale(1, 1)

  proc drawSocialPage(screenW, screenH: int,
                      buffer: var seq[RhiCmd]): seq[RhiCmd] =
    if screenH >= 1080: setUiScale(3, 2) else: setUiScale(1, 1)
    let menu = layout.gameMenuRectFor(screenW, screenH, 0)
    let data = sampleData()
    let visible = visibleEntries(SocialPageState(), data)
    let portrait = MapAtlas(slot: SocialPortraitSlot, width: 64,
                            height: SocialPortraitCellH * max(1, visible.count))
    let cursors = MapAtlas(slot: CursorsSlot, width: 640, height: 640)
    let count = int(drawMenuPages(addr buffer[0], 0, cint(buffer.len),
                                 gmSocial, MenuPages(), data,
                                 initMenuOptions(), menu, 0, MapAtlas(),
                                 portrait, cursors))
    buffer[0 ..< count]

  for (w, h) in [(1280, 720), (1920, 1080)]:
    test "portraits and Cursors hearts are emitted at " & $w & "x" & $h:
      var buffer = newSeq[RhiCmd](8192)
      let cmds = drawSocialPage(w, h, buffer)
      var portraitQuads, cursorQuads: int
      var v0s: seq[int]
      for c in cmds:
        if rhiKind(c.kind) == RhiKindTexturedQuadAlpha:
          case rhiCmdSlot(c.kind)
          of SocialPortraitSlot:
            inc portraitQuads
            v0s.add int(c.v0)
          of CursorsSlot:
            inc cursorQuads
          else: discard
      check portraitQuads == 5
      check v0s.len == 5
      # Each row samples its own strip cell: strictly increasing v0.
      for i in 1 ..< v0s.len:
        check v0s[i] > v0s[i - 1]
      # Ten hearts plus three pips per row.
      check cursorQuads >= 5 * 10
      check cmds.len < 8192

  test "a missing portrait strip degrades to the text heart meter":
    var buffer = newSeq[RhiCmd](8192)
    setUiScale(1, 1)
    let menu = layout.gameMenuRectFor(1280, 720, 0)
    let count = int(drawMenuPages(addr buffer[0], 0, cint(buffer.len),
                                 gmSocial, MenuPages(), sampleData(),
                                 initMenuOptions(), menu, 0))
    check count > 0
