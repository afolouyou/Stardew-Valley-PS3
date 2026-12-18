## Wave 6 lane HUD: the clock/health text must survive the 150% UI scale.
##
## Regression for the 1080p device capture where the DayTimeMoneyBox icons and
## money were painted but the date/time text was missing. emitClockHud built
## its text origin from the device-space clock pin and then textCmds mapped it
## through ui_scale again, so at 150% every glyph landed past the right edge.

import std/[sequtils, unittest]
import bones_rhi
import text
import stardew_ps3/render/[buff_view, font, hud_view, texture]
import stardew_ps3/ui/[hud, ui_scale]

const
  CursorsSlot = 9
  FontSlotLocal = 11

proc fixtureFont(atlasY: int): RhiFont =
  ## Every printable ASCII codepoint in an 8x10 cell with an 8 px advance, the
  ## same deterministic stand-in rhi_golden uses.
  result = RhiFont(atlasSlot: FontSlotLocal, atlasWidth: 128, atlasHeight: 400,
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

proc hudState(): HudViewState =
  HudViewState(
    screenWidth: 1280, screenHeight: 720,
    cursorsSlot: CursorsSlot, cursorsTexW: 640, cursorsTexH: 640,
    timeOfDay: 600, day: 1, season: 0, money: 500,
    stamina: 270, maxStamina: 270, raining: false,
    timePassing: true, machinePrompt: "", machineNoticeTicks: 0,
    volumeHudTicks: 0)

proc fontQuads(cmds: seq[RhiCmd]): seq[RhiCmd] =
  cmds.filterIt(rhiKind(it.kind) == RhiKindTexturedQuadAlpha and
                rhiCmdSlot(it.kind) == FontSlotLocal)

proc recordHud(state: HudViewState): seq[RhiCmd] =
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  var cache = HudClockCache()
  let count = int(drawHud(addr buffer[0], 0, cint(buffer.len), state, cache))
  buffer[0 ..< count]

proc checkOnScreen(cmds: seq[RhiCmd], width, height: int) =
  for q in fontQuads(cmds):
    checkpoint("quad at " & $q.x & "," & $q.y & " " & $q.w & "x" & $q.h)
    check q.x >= 0
    check q.y >= 0
    check q.x + q.w <= width
    check q.y + q.h <= height

suite "wave6 hud: text stays on screen at every UI scale":
  test "clock date and time are drawn inside 1080p":
    installFixtureFonts()
    setUiScaleForScreenHeight(1080)
    defer: setUiScaleForScreenHeight(720)
    var state = hudState()
    state.screenWidth = 1920
    state.screenHeight = 1080
    let cmds = recordHud(state)
    let quads = fontQuads(cmds)
    # Shadow plus lit pass for the date and the time, one quad per glyph.
    check quads.len ==
      2 * (formatDate(state.day).len + formatClock(state.timeOfDay).len)
    checkOnScreen(cmds, 1920, 1080)
    # The clock owns the top-right corner: no clock glyph may drift left of
    # the face or below the money box.
    for q in quads:
      check q.x >= 1920 - uiPx(300) - uiPx(20)
      check q.y < uiPx(300)

  test "clock text keeps its 720p placement":
    installFixtureFonts()
    var state = hudState()
    let cmds = recordHud(state)
    let quads = fontQuads(cmds)
    check quads.len ==
      2 * (formatDate(state.day).len + formatClock(state.timeOfDay).len)
    checkOnScreen(cmds, 1280, 720)
    # At 100% the UI scale is the identity, so the first lit date glyph (after
    # the shadow pass) starts at the anchor minus half the measured width.
    let dateW = 6 * 8 * vanillaScale(fontSmall, 2)   # 6 glyphs, 8 px advance
    check quads[6].x == int32((1280 - 300) + int(DateAnchorX) - dateW div 2)

  test "mine health readout is drawn inside 1080p":
    installFixtureFonts()
    setUiScaleForScreenHeight(1080)
    defer: setUiScaleForScreenHeight(720)
    var state = hudState()
    state.screenWidth = 1920
    state.screenHeight = 1080
    state.inMine = true
    state.health = 50
    state.maxHealth = 100
    let cmds = recordHud(state)
    let hp = "50/100"
    check fontQuads(cmds).len ==
      2 * (formatDate(state.day).len + formatClock(state.timeOfDay).len) + hp.len
    checkOnScreen(cmds, 1920, 1080)

suite "wave6 hud: buff rows":
  test "buff marker and label share one UI space at 1080p":
    installFixtureFonts()
    setUiScaleForScreenHeight(1080)
    defer: setUiScaleForScreenHeight(720)
    let entries = @[
      BuffHudEntry(label: "Coffee", secondsLeft: 90, isDebuff: false),
      BuffHudEntry(label: "Slowed", secondsLeft: -1, isDebuff: true)]
    var buffer = newSeq[RhiCmd](RhiMaxCommands)
    let count = int(drawBuffHud(addr buffer[0], 0, cint(buffer.len),
                               entries, 1920, 1080))
    let cmds = buffer[0 ..< count]
    # One marker per row, at the UI margin scaled once.
    var markers = 0
    for c in cmds:
      if rhiKind(c.kind) == RhiKindBlendRect:
        inc markers
        check c.x == int32(uiPx(BuffHudMargin))
    check markers == entries.len
    checkOnScreen(cmds, 1920, 1080)
