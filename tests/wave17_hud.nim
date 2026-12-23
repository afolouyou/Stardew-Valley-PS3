## Wave 17 HUD parity: toolbar placement and HUD anchors against vanilla.
##
## Every expectation is derived from the decompilation, not from the port's
## current output: Toolbar.cs:162-205 for the bar position, DayTimeMoneyBox.cs:
## 543-545 for the clock pin and Game1.cs:14501-14528 for the gauges. The
## geometry is asserted in 720p UI units and through the 150% scale point so a
## regression at either resolution fails here.

import std/[strutils, unittest]

import stardew_ps3/render/[scene, hud_view]
import stardew_ps3/ui/[hud, pages_common, pages_options, ui_scale]
import stardew_ps3/host/options_store

suite "wave17 hud: toolbar follows the farmer (Toolbar.cs:162-189)":
  test "the flip threshold is the viewport middle plus 64":
    # Strict `>`: exactly at the threshold the bar stays at the bottom.
    for height in [720, 1080]:
      let threshold = height div 2 + 64
      check not toolbarAtTop(threshold, height, pinned = false)
      check toolbarAtTop(threshold + 1, height, pinned = false)
      check not toolbarAtTop(0, height, pinned = false)

  test "pin toolbar keeps it at the bottom at any player Y":
    for height in [720, 1080]:
      check not toolbarAtTop(0, height, pinned = true)
      check not toolbarAtTop(height, height, pinned = true)

  test "a pinned bar fades near the bottom edge, an unpinned one never does":
    check toolbarTransparency(100, 720, pinned = true) == 100
    # Toolbar.cs:166: `vector.Y > viewport.Height - 192`.
    check toolbarTransparency(720 - 192, 720, pinned = true) == 100
    check toolbarTransparency(720 - 191, 720, pinned = true) ==
      ToolbarPinnedMinTransparency
    check toolbarTransparency(720, 720, pinned = false) == 100

  test "transparency only scales the alpha byte":
    check scaleAlpha(0xA0101010'u32, 100) == 0xA0101010'u32
    check scaleAlpha(0xA0101010'u32, 50) == 0x50101010'u32
    check scaleAlpha(0xFFFFFFFF'u32, 33) == 0x54FFFFFF'u32
    check scaleAlpha(0xFF123456'u32, 0) == 0x00123456'u32

suite "wave17 hud: toolbar geometry at both edges":
  test "720p bottom and top":
    # Toolbar.cs:197-200 / :31-36: backdrop (W/2-400, y-104), cells y-88.
    check hotbarBackdropRect(1280, 720) == (240, 616, 800, 96)
    check hotbarCellRect(1280, 720, 0) == (256, 632, 64, 64)
    check hotbarCellRect(1280, 720, 11) == (960, 632, 64, 64)
    # Top: yPositionOnScreen 112 => backdrop 8, cells 24.
    check hotbarBackdropRect(1280, 720, atTop = true) == (240, 8, 800, 96)
    check hotbarCellRect(1280, 720, 0, atTop = true) == (256, 24, 64, 64)
    check hotbarCellRect(1280, 720, 11, atTop = true) == (960, 24, 64, 64)

  test "1080p at the default 100% keeps the same UI offsets":
    check hotbarBackdropRect(1920, 1080) == (560, 976, 800, 96)
    check hotbarCellRect(1920, 1080, 0) == (576, 992, 64, 64)
    check hotbarBackdropRect(1920, 1080, atTop = true) == (560, 8, 800, 96)
    check hotbarCellRect(1920, 1080, 0, atTop = true) == (576, 24, 64, 64)

  test "the 150% scale point scales the toolbar offsets by 3/2":
    setUiScale(3, 2)
    defer: setUiScale(1, 1)
    check hotbarBackdropRect(1920, 1080) == (360, 924, 1200, 144)
    check hotbarCellRect(1920, 1080, 0) == (384, 948, 96, 96)
    check hotbarCellRect(1920, 1080, 11) == (1440, 948, 96, 96)
    check hotbarBackdropRect(1920, 1080, atTop = true) == (360, 12, 1200, 144)
    check hotbarCellRect(1920, 1080, 0, atTop = true) == (384, 36, 96, 96)

suite "wave17 hud: clock pin (DayTimeMoneyBox.cs:543-545)":
  test "the clock anchors 300 from the right and 8 from the top":
    check clockOrigin(1280) == (980, 8)
    check clockOrigin(1920) == (1620, 8)
    check clockOriginUi(1280) == (980, 8)

  test "at 150% the device pin scales but the UI pin does not":
    setUiScale(3, 2)
    defer: setUiScale(1, 1)
    check clockOrigin(1920) == (1470, 12)
    check clockOriginUi(1920) == (980, 8)

suite "wave17 hud: pin toolbar option":
  test "the row exists, toggles, and starts off like Options.cs:685":
    var o = initMenuOptions()
    check not o.pinToolbar
    let rows = o.optionRows
    check rows.len == 6
    check rows[^1].id == optPinToolbar
    o.cursor = rows.high
    check o.handleOptions(GameMenuInput(confirm: true))
    check o.pinToolbar
    check o.handleOptions(GameMenuInput(left: true))
    check not o.pinToolbar

  test "the value round-trips through the preferences text":
    var o = initMenuOptions()
    o.pinToolbar = true
    let text = encodeOptions(o)
    check text.contains("pin_toolbar=1")
    check decodeOptions(text, initMenuOptions()).pinToolbar
    # An old file without the key keeps the default (off).
    check not decodeOptions("auto_run=0\n", initMenuOptions()).pinToolbar
    # Garbage keeps the fallback.
    var fallback = initMenuOptions()
    fallback.pinToolbar = true
    check decodeOptions("pin_toolbar=maybe\n", fallback).pinToolbar
