## Wave 18: the graphical donation grid of the museum panel.
##
## LibraryMuseum.getMuseumDonationBounds is Rectangle(26, 5, 22, 13)
## (LibraryMuseum.cs:552-555); the saved pieces sit at their tiles and the
## next free spot is highlighted with the held item on it.

import std/[json, options, tables, unittest]

import bones_rhi
import text

import stardew_ps3/render/[font, museum_view, texture]
import stardew_ps3/ui/[museum_ui, ui_scale]
import stardew_ps3/content/npc
import stardew_ps3/sim/museum

const
  ScreenW = 1280
  ScreenH = 720
  FontSlot = 11
  ObjectsSlot = 8

proc fixtureFont(atlasY: int): RhiFont =
  result = RhiFont(atlasSlot: FontSlot, atlasWidth: 128, atlasHeight: 400,
                   atlasY: atlasY, lineHeight: 12, ascent: 10)
  for cp in 32 .. 126:
    result.glyphs.add RhiGlyph(
      codepoint: int32(cp),
      x: int32(((cp - 32) mod 16) * 8), y: int32(((cp - 32) div 16) * 10),
      w: 8, h: 10, xOffset: 0, yOffset: 2, xAdvance: 8)

proc installFixtureFonts() =
  let atlas = Texture(width: 128, height: 400,
                      rgba: newSeq[uint8](128 * 400 * 4))
  installFont(fontSmall, fixtureFont(atlasY = 272), atlas)
  installFont(fontSprite, fixtureFont(atlasY = 0), atlas)

installFixtureFonts()
setUiScale(1, 1)

proc baseView(): MuseumView =
  MuseumView(screenWidth: ScreenW, screenHeight: ScreenH,
             page: mpDonate, title: "Museum", subtitle: "Donations: 2 / 95",
             rows: @["Quartz", "Amethyst"], footer: "Cross: donate")

proc record(view: MuseumView): seq[RhiCmd] =
  discard rhiInit(ScreenW, ScreenH, nil, 0)
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  let count = int(drawMuseumMenu(addr buffer[0], 0, cint(buffer.len), view))
  check rhiDraw(addr buffer[0], count) == count
  buffer[0 ..< count]

suite "wave18 museum donation grid":
  test "donated pieces draw at their grid cells":
    var view = baseView()
    view.gridPieces = @[(x: 26, y: 5, itemId: "24"),
                        (x: 47, y: 17, itemId: "72")]
    let cmds = record(view)
    # The grid starts at the centred 616-wide block, y = panel top + 78:
    # x = 230 + (820 - 616) / 2 = 332, y = 80 + 78 = 158 (the museum panel is
    # 820x560). A piece at tile (26,5) is the first cell and (47,17) the last.
    proc hasCell(x, y: int): bool =
      for c in cmds:
        if int(c.x) == x and int(c.y) == y and int(c.w) == 28 and
           int(c.h) == 28:
          return true
    check hasCell(332, 158)
    check hasCell(332 + 21 * 28, 158 + 12 * 28)

  test "with the object atlas bound the pieces are textured quads":
    var view = baseView()
    view.objects = MuseumTex(slot: ObjectsSlot, width: 384, height: 3664)
    view.gridPieces = @[(x: 26, y: 5, itemId: "24")]
    view.freeSpot = some((27, 5))
    view.heldItemId = "72"
    let cmds = record(view)
    var icons = 0
    for c in cmds:
      if rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
         rhiCmdSlot(c.kind) == ObjectsSlot:
        inc icons
        check c.w == int32(28)
        check c.h == int32(28)
    # One donated piece plus the held item on the free spot.
    check icons == 2

  test "the grid stays inside the panel":
    var view = baseView()
    view.objects = MuseumTex(slot: ObjectsSlot, width: 384, height: 3664)
    view.gridPieces = @[(x: 26, y: 5, itemId: "24")]
    let cmds = record(view)
    for c in cmds:
      if rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
         rhiCmdSlot(c.kind) == ObjectsSlot:
        # 22 * 28 = 616 wide grid centred in the 820 panel.
        check int(c.x) >= (ScreenW - 820) div 2
        check int(c.x) + int(c.w) <= (ScreenW + 820) div 2

  test "the rewards page draws each reward's item icon":
    var view = baseView()
    view.page = mpRewards
    view.objects = MuseumTex(slot: ObjectsSlot, width: 384, height: 3664)
    view.rows = @["Miner's Crest", "Ancient Seed"]
    view.rewardIcons = @[some((x: 16, y: 16, w: 16, h: 16)),
                         none(tuple[x, y, w, h: int])]
    let cmds = record(view)
    var icons = 0
    for c in cmds:
      if rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
         rhiCmdSlot(c.kind) == ObjectsSlot:
        inc icons
        check c.w == int32(32)
    check icons == 1

suite "wave18 mug shot data":
  test "characters.json carries the mug shot cell":
    let root = parseFile("build/ps3/run/assets/data/characters.json")
    let chars = loadCharactersJson(root)
    check chars.len == 48
    for c in chars:
      check c.mugShotW >= 1
      check c.mugShotH >= 1

suite "wave18 museum pieces in the world":
  test "sorted pieces keep tile and item for the scene objects":
    var state = initMuseumState()
    state.pieces[(30, 8)] = "72"
    state.pieces[(26, 5)] = "24"
    let pieces = sortedPieces(state)
    check pieces.len == 2
    check pieces[0] == (x: 26, y: 5, itemId: "24")
    check pieces[1] == (x: 30, y: 8, itemId: "72")
