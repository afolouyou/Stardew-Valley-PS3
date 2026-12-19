## Wave 11 UI scale: Auto is vanilla's 100% and preferences persist.
##
## Part 1 pins the Auto policy against the decompilation: a fresh 1.6.15
## install has singlePlayerDesiredUIScale = -1f (Options.cs:285), which
## Game1.cs:3745-3749 resolves to desiredBaseZoomLevel, default 1f
## (Options.cs:278). The explicit 150% option stays available.
##
## Part 2 covers host/options_store: a tiny key=value file in the install
## root (same name as vanilla's startup_preferences), independent per-field
## fallbacks and clamping for a missing/corrupt file.

import std/[os, strutils, unittest]

import stardew_ps3/fileio
import stardew_ps3/host/options_store
import stardew_ps3/render/[scene, ui_metrics]
import stardew_ps3/ui/[hud, pages_options, ui_scale]

suite "wave11 ui scale: Auto is vanilla's 100%":
  test "every video height resolves to 100%":
    for height in [480, 720, 1080, 1440, 2160]:
      check uiScaleForScreenHeight(height) == (num: 1, den: 1)

  test "applying Auto leaves the scale point at identity":
    setUiScale(3, 2)                       # start from an explicit choice
    setUiScaleForScreenHeight(1080)
    check not uiScaleActive()
    check uiPx(703) == 703
    check uiSpan(0, 56) == 56

  test "the explicit 150% choice still scales":
    setUiScale(3, 2)
    defer: setUiScale(1, 1)
    check uiScaleActive()
    check uiPx(64) == 96
    check uiScreenWidth(1920) == 1280
    check uiScreenHeight(1080) == 720

suite "wave11 ui scale: 1080p at Auto anchors to the real screen":
  test "UI space is the full 1920x1080 at 100%":
    setUiScale(1, 1)
    check uiScreenWidth(1920) == 1920
    check uiScreenHeight(1080) == 1080

  test "clock and hotbar pin to the 1920x1080 edges":
    setUiScale(1, 1)
    # DayTimeMoneyBox.cs:543-545 pins the clock at viewport.Width - 300, 8.
    check clockOrigin(1920) == (x: 1920 - ClockRightInset, y: ClockTopInset)
    check clockOriginUi(1920) == (x: 1920 - ClockRightInset, y: ClockTopInset)
    let (bx, by, _, _) = hotbarBackdropRect(1920, 1080)
    check bx == 1920 div 2 + HotbarBackdropXOffset
    check by == 1080 - HotbarBackdropYOffset
    let (cx, cy, _, _) = hotbarCellRect(1920, 1080, HotbarSlotCount - 1)
    check cx == 1920 div 2 + HotbarCellXOffset +
                   (HotbarSlotCount - 1) * HotbarSlotSize
    check cy == 1080 - HotbarCellYOffset

suite "wave11 options store: text format":
  test "encode/decode round-trips every persisted field":
    var o = initMenuOptions()
    o.masterVolume = 65
    o.musicVolume = 40
    o.sfxVolume = 15
    o.uiScaleMode = 2
    o.autoRun = false
    let text = encodeOptions(o)
    check text.contains("ui_scale=2")
    check text.contains("auto_run=0")
    let back = decodeOptions(text, initMenuOptions())
    check back == o
    # The cursor is transient, not persisted.
    o.cursor = 4
    check decodeOptions(encodeOptions(o), initMenuOptions()).cursor == 0

  test "encoding is deterministic":
    let o = initMenuOptions()
    check encodeOptions(o) == encodeOptions(o)

  test "empty text keeps the fallback":
    var fallback = initMenuOptions()
    fallback.musicVolume = 33
    fallback.cursor = 2
    let back = decodeOptions("", fallback)
    check back.musicVolume == 33
    check back.cursor == 0

  test "malformed fields fall back or clamp independently":
    var fallback = initMenuOptions()
    fallback.sfxVolume = 70
    let back = decodeOptions(
      "ui_scale=9\nmaster_volume=-5\nmusic_volume=banana\n" &
      "sfx_volume=not-a-number\nauto_run=maybe\nunknown_key=1\n",
      fallback)
    check back.uiScaleMode == UiScaleChoices.high   # clamped to 2
    check back.masterVolume == 0                     # clamped to 0
    check back.musicVolume == fallback.musicVolume    # unparsable -> fallback
    check back.sfxVolume == 70                        # unparsable -> fallback
    check back.autoRun == fallback.autoRun            # unknown bool -> fallback

  test "comments, blank lines and odd spacing are ignored":
    let back = decodeOptions(
      "# comment\n\n  ui_scale = 1  \n#auto_run=0\n", initMenuOptions())
    check back.uiScaleMode == 1
    check back.autoRun

suite "wave11 options store: file boundary":
  test "save/load through fileio round-trips":
    let dir = getTempDir() / "sdv-wave11-options"
    removeDir(dir)
    createDir(dir)
    defer: removeDir(dir)
    var o = initMenuOptions()
    o.masterVolume = 25
    o.musicVolume = 80
    o.sfxVolume = 45
    o.uiScaleMode = 1
    o.autoRun = false
    check saveOptions(dir, o)
    check pathExists(optionsPath(dir))
    check loadOptions(dir, initMenuOptions()) == o

  test "a missing file keeps the defaults":
    let dir = getTempDir() / "sdv-wave11-options-missing"
    removeDir(dir)
    var fallback = initMenuOptions()
    fallback.uiScaleMode = 2
    check loadOptions(dir, fallback) == fallback

  test "a corrupt file restores only the readable fields":
    let dir = getTempDir() / "sdv-wave11-options-corrupt"
    removeDir(dir)
    createDir(dir)
    defer: removeDir(dir)
    check writeTextFile(optionsPath(dir), "ui_scale=2\ngarbage\nmusic_volume=12\n")
    var fallback = initMenuOptions()
    fallback.sfxVolume = 66
    let back = loadOptions(dir, fallback)
    check back.uiScaleMode == 2
    check back.musicVolume == 12
    check back.sfxVolume == 66
