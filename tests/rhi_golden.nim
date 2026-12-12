## Golden command-list tests for the render views against bones_rhi's
## headless backend:
##
##   nim c -r -d:bonesRhiNull --path:src --path:../bones_rhi/src \
##     tests/rhi_golden.nim
##
## The null backend records every accepted command, so the tests pin each
## view's stream shape (kinds, slots, fixed-point UV bounds, key sprites)
## without a GPU. They complement tests/all.nim, which stays platform-free.

import std/[options, sequtils, unittest]

import bones_rhi

import stardew_ps3/render/[hud_view, menu_view, title_view]
import stardew_ps3/render/uv
import stardew_ps3/sim/items
import stardew_ps3/ui/[game_menu, hud, layout]

const
  ScreenW = 1280
  ScreenH = 720
  MaxCmds = RhiMaxCommands

  # Real atlas sizes from build/ps3/run/assets/textures (SDVTEX1 headers), so
  # the source rects stay inside them exactly like on device.
  TitleTexW = 400
  TitleTexH = 655
  CloudsTexW = 512
  CloudsTexH = 1002
  CursorsTexW = 704
  CursorsTexH = 2256
  ObjectsTexW = 384
  ObjectsTexH = 624

var commands: array[MaxCmds, RhiCmd]

template buffer: ptr RhiCmd = cast[ptr RhiCmd](addr commands[0])

template runView(expr: untyped): seq[RhiCmd] =
  ## Emit one view into the shared table, hand it to the null backend and
  ## return what the backend recorded. Re-init resets its stats and log.
  block:
    discard rhiInit(ScreenW, ScreenH, nil, 0)
    let count = int(expr)
    doAssert count <= MaxCmds
    discard rhiDraw(buffer, count)
    doAssert rhiStats().drawn == count
    doAssert rhiStats().dropped == 0
    rhiRecordedCommands()

proc kindOf(c: RhiCmd): uint32 =
  c.kind and 0xFF'u32

proc slotOf(c: RhiCmd): int =
  int(c.kind shr RhiSlotShift) - 1

proc isTextured(c: RhiCmd): bool =
  kindOf(c) in [RhiKindTexturedQuad, RhiKindTexturedQuadUi, RhiKindTexturedQuadAlpha]

proc checkStream(cmds: seq[RhiCmd]) =
  ## Invariants every view stream must keep: known kinds, legal slots and
  ## monotone fixed-point UVs inside [0, scale].
  check cmds.len <= MaxCmds
  for c in cmds:
    check kindOf(c) in [RhiKindFillRect, RhiKindBlendRect, RhiKindTexturedQuad,
                        RhiKindTexturedQuadUi, RhiKindTexturedQuadAlpha]
    if isTextured(c):
      check slotOf(c) in 0 .. RhiTextureSlots - 1
      check 0 <= c.u0 and c.u0 <= c.u1 and c.u1 <= RhiUvScale
      check 0 <= c.v0 and c.v0 <= c.v1 and c.v1 <= RhiUvScale

proc hasSprite(cmds: seq[RhiCmd], slot: int, uv: SpriteUv): bool =
  cmds.anyIt(isTextured(it) and slotOf(it) == slot and
             it.u0 == uv.u0 and it.v0 == uv.v0 and
             it.u1 == uv.u1 and it.v1 == uv.v1)

proc restTitle(ready = true, white = 0): TitleView =
  ## Title after the entrance: viewport landed, sign swipe and button pops
  ## finished, clouds mid-drift (leaf gust window is 18000..19200 ms).
  TitleView(
    screenWidth: ScreenW, screenHeight: ScreenH,
    selected: 1,
    titleButtons: TitleAtlas(slot: 13, width: TitleTexW, height: TitleTexH),
    clouds: TitleAtlas(slot: 12, width: CloudsTexW, height: CloudsTexH),
    cursors: TitleAtlas(slot: 9, width: CursorsTexW, height: CursorsTexH),
    viewportY: -1000, logoSwipe: 1.0, buttonsDX: 1.0, ready: ready,
    whiteAlpha: white, cloudPhaseMs: 15000)

suite "title view":
  test "at rest: sky first, then sign and the four buttons":
    let view = restTitle()
    let cmds = runView(drawTitle(buffer, 0, cint(MaxCmds), view))
    checkStream(cmds)
    check cmds.len > 0
    # The painted sky is the first command and covers the whole frame.
    check kindOf(cmds[0]) == RhiKindFillRect
    check (cmds[0].x, cmds[0].y, cmds[0].w, cmds[0].h) ==
      (0'i32, 0'i32, int32(ScreenW), int32(ScreenH))
    check cmds[0].color == SkyRgb
    # Sign cell (0,0,400,187) from the TitleButtons atlas.
    let signUv = spriteUv(0, 0, LogoCellW, LogoCellH,
                         TitleTexW, TitleTexH, RhiUvScale)
    check hasSprite(cmds, 13, signUv)
    # Four button cells; the selected one uses the hover row.
    for i in 0 ..< TitleButtonCount:
      let row = if i == view.selected: TitleButtonHoverY else: TitleButtonRowY
      check hasSprite(cmds, 13,
                      spriteUv(i * TitleButtonCellW, row,
                               TitleButtonCellW, TitleButtonCellH,
                               TitleTexW, TitleTexH, RhiUvScale))
    # Order: sign before the button row.
    let signIdx = cmds.findIt(it.isTextured and it.u0 == signUv.u0)
    let buttonIdx = cmds.findIt(it.isTextured and it.v0 ==
      spriteUv(0, TitleButtonRowY, TitleButtonCellW, TitleButtonCellH,
               TitleTexW, TitleTexH, RhiUvScale).v0)
    check signIdx >= 0 and buttonIdx > signIdx
    # Ready draws the footer hint once per glyph (shadow + text).
    check cmds.countIt(kindOf(it) == RhiKindBlendRect and it.color == HintColor) ==
      titleHint().len

  test "not ready: no hint and no hover row":
    let view = restTitle(ready = false)
    let cmds = runView(drawTitle(buffer, 0, cint(MaxCmds), view))
    checkStream(cmds)
    check cmds.countIt(kindOf(it) == RhiKindBlendRect and it.color == HintColor) == 0
    let hoverUv = spriteUv(view.selected * TitleButtonCellW, TitleButtonHoverY,
                          TitleButtonCellW, TitleButtonCellH,
                          TitleTexW, TitleTexH, RhiUvScale)
    check not hasSprite(cmds, 13, hoverUv)

  test "white fade is painted last over the frame":
    let cmds = runView(drawTitle(buffer, 0, cint(MaxCmds), restTitle(white = 255)))
    checkStream(cmds)
    check cmds.len > 0
    let last = cmds[^1]
    check kindOf(last) == RhiKindBlendRect
    check (last.x, last.y, last.w, last.h) ==
      (0'i32, 0'i32, int32(ScreenW), int32(ScreenH))
    check last.color == 0xFFFFFFFF'u32

  test "maxCommands truncates without writing past the buffer":
    let cmds = runView(drawTitle(buffer, 0, cint(8), restTitle()))
    check cmds.len == 8
    checkStream(cmds)

suite "hud view":
  test "clock: face, date, time and money from the cursors slot":
    var cache: HudClockCache
    let state = HudViewState(
      screenWidth: ScreenW, screenHeight: ScreenH,
      cursorsSlot: 9, cursorsTexW: CursorsTexW, cursorsTexH: CursorsTexH,
      timeOfDay: 620, day: 8, season: 1, money: 500,
      stamina: 270, maxStamina: 270, raining: false, timePassing: true)
    let cmds = runView(drawHud(buffer, 0, cint(MaxCmds), state, cache))
    checkStream(cmds)
    check cmds.len > 0
    # Clock face first, 4x, from the Cursors atlas.
    check isTextured(cmds[0]) and slotOf(cmds[0]) == 9
    check hasSprite(cmds, 9,
                    spriteUv(ClockFaceSrc.x, ClockFaceSrc.y,
                             ClockFaceSrc.w, ClockFaceSrc.h,
                             CursorsTexW, CursorsTexH, RhiUvScale))
    # Date and time are drawn twice (shadow + text).
    let dateText = formatDate(state.day)
    let timeText = formatClock(state.timeOfDay)
    check cmds.countIt(kindOf(it) == RhiKindBlendRect and
                       it.color == TextColor) ==
      dateText.len + timeText.len
    check cmds.countIt(kindOf(it) == RhiKindBlendRect and
                       it.color == TextShadowColor) ==
      dateText.len + timeText.len
    # Only Cursors sprites: face, two icons, money box plus one per digit.
    check cmds.countIt(it.isTextured) == 4 + moneyDigits(state.money).len
    check cmds.filterIt(it.isTextured).allIt(slotOf(it) == 9)
    # Stamina bar chrome.
    # uiFill stores RGB only (the null backend masks the alpha byte).
    check cmds.anyIt(kindOf(it) == RhiKindFillRect and it.color == 0x00C8A060'u32)

  test "notice: one panel plus shadow and text":
    let notice = "Saved"
    let cmds = runView(drawNotice(buffer, 0, cint(MaxCmds), notice, "",
                                  ScreenW, ScreenH))
    checkStream(cmds)
    check cmds.len == 1 + notice.len
    check kindOf(cmds[0]) == RhiKindBlendRect

suite "game menu view":
  test "open inventory: dim bands, cream panel and 12 grid cells":
    var inv: Inventory
    inv.slots = @[some(initItemStack("Object", "24", 1))]
    let view = GameMenuView(
      open: true, screenWidth: ScreenW, screenHeight: ScreenH,
      tab: gmInventory, selected: 0, inventory: inv,
      objects: MenuIconTex(slot: 8, width: ObjectsTexW, height: ObjectsTexH))
    let cmds = runView(drawGameMenu(buffer, 0, cint(MaxCmds), view))
    checkStream(cmds)
    let menu = layout.gameMenuRect(ScreenW, ScreenH)
    # The bands outside the panel dim first.
    check kindOf(cmds[0]) == RhiKindBlendRect
    check cmds[0].color == 0x70000000'u32
    # Opaque cream panel at the layout rect.
    check cmds.anyIt(kindOf(it) == RhiKindBlendRect and
                     it.color == 0xFFF3E6C8'u32 and
                     it.x == int32(menu.x) and it.y == int32(menu.y) and
                     it.w == int32(menu.w) and it.h == int32(menu.h))
    # Every inventory cell is a blend, selected or not.
    check cmds.countIt(kindOf(it) == RhiKindBlendRect and
                       (it.color == 0x70D8B060'u32 or
                        it.color == 0x28A07040'u32)) == game_menu.GridCapacity
    # Only the Objects atlas is sampled.
    check cmds.filterIt(it.isTextured).allIt(slotOf(it) == 8)

  test "closed menu emits nothing":
    let view = GameMenuView(open: false, screenWidth: ScreenW,
                            screenHeight: ScreenH)
    let cmds = runView(drawGameMenu(buffer, 0, cint(MaxCmds), view))
    check cmds.len == 0

when isMainModule:
  discard
