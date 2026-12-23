## Wave 18: the movie poster in the cinema panel.
##
## MovieTheater.GetSourceRectForPoster (MovieTheater.cs:685-688) is the 13x19
## cell at (0, movie row * 128) of LooseSprites/Movies, drawn at 4x. The panel
## reserves its width so the title/subtitle never run under it.

import std/[options, unittest]

import bones_rhi
import text

import stardew_ps3/render/[cinema_view, font, texture]
import stardew_ps3/ui/ui_scale

const
  ScreenW = 1280
  ScreenH = 720
  FontSlot = 11
  MoviesSlot = 4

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

proc baseView(): CinemaView =
  CinemaView(screenWidth: ScreenW, screenHeight: ScreenH,
             title: "Movie Theater", subtitle: "summer 8 - The Zuzu City Express",
             rows: @["Buy a movie ticket (500g)", "Invite a guest"], selected: 0,
             footer: "Cross: choose   Circle: leave")

proc record(view: CinemaView): seq[RhiCmd] =
  discard rhiInit(ScreenW, ScreenH, nil, 0)
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  let count = int(drawCinemaMenu(addr buffer[0], 0, cint(buffer.len), view))
  check rhiDraw(addr buffer[0], count) == count
  buffer[0 ..< count]

suite "wave18 cinema poster":
  test "the poster cell is drawn 4x from the movie sheet row":
    var view = baseView()
    view.moviesSlot = MoviesSlot
    view.moviesTexW = 512
    view.moviesTexH = 1024
    view.poster = some((x: 0, y: 3 * 128, w: 13, h: 19))
    let cmds = record(view)
    var poster: RhiCmd
    for c in cmds:
      if rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
         rhiCmdSlot(c.kind) == MoviesSlot:
        poster = c
    check poster.w == int32(13 * 4)
    check poster.h == int32(19 * 4)

  test "without a bound sheet no poster quad is emitted":
    var view = baseView()
    view.poster = some((x: 0, y: 0, w: 13, h: 19))
    for c in record(view):
      check not (rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
                 rhiCmdSlot(c.kind) == MoviesSlot)

  test "the header text stays left of the poster":
    var view = baseView()
    view.moviesSlot = MoviesSlot
    view.moviesTexW = 512
    view.moviesTexH = 1024
    view.poster = some((x: 0, y: 0, w: 13, h: 19))
    let cmds = record(view)
    var posterX = ScreenW
    for c in cmds:
      if rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
         rhiCmdSlot(c.kind) == MoviesSlot:
        posterX = int(c.x)
    # Every text command is a quad of the font slot; none may start at or
    # beyond the poster column.
    for c in cmds:
      if rhiCmdSlot(c.kind) == MoviesSlot:
        continue
      if rhiKind(c.kind) in {RhiKindTexturedQuad, RhiKindTexturedQuadAlpha,
                             RhiKindTexturedQuadUi} and int(c.y) < 120:
        check int(c.x) + int(c.w) <= posterX
