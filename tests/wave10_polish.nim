## Wave 10 POLISH: text-layout invariants for the minigame HUD and UI.
##
## These are pure checks on the shared layout helpers: a stacked HUD line must
## never overlap the line above it, and the minigame button column is authored
## in the 720p UI reference no matter what resolution the host passes in.

import std/unittest

import stardew_ps3/sim/minigames
import stardew_ps3/ui/[minigame_ui, ui_scale]
import stardew_ps3/render/[minigame_view, scene, ui_metrics]

suite "wave10 polish: HUD line stacking":
  test "line pitch clears the scaled font line":
    check lineAdvance(1, 28) == 32
    check lineAdvance(2, 28) == 60
    check lineAdvance(3, 28) == 88
    for scale in 1 .. 4:
      check lineAdvance(scale, 28) >= 28 * scale

  test "stacked rows never overlap whatever the scale mix":
    let scales = [1, 2, 1, 3]
    let offsets = stackOffsets(scales, 28)
    check offsets == @[0, 32, 92, 124]
    for i in 1 ..< offsets.len:
      check offsets[i] >= offsets[i - 1] + 28 * scales[i - 1]

  test "an unloaded font still advances":
    check lineAdvance(1, 0) == MinigameLineGap + 1
    check lineAdvance(2, 0) == MinigameLineGap + 2

suite "wave10 polish: minigame buttons stay in UI space":
  test "the column is centred in the 720p reference":
    let layout = layoutActions([maSpin10, maDone], 1280, 720)
    check layout.len == 2
    for button in layout:
      check button.x == 1280 div 2 - MinigameButtonW div 2
    check layout[1].y == layout[0].y + MinigameButtonH + MinigameButtonGap

  test "1920 at the explicit 150% maps to the same UI layout":
    # Auto is 100% (vanilla's default), so a 1920-wide screen at 150% is the
    # case that still has a 1280x720 UI space.
    setUiScale(3, 2)
    defer: setUiScale(1, 1)
    let layout = layoutActions([maSpin10, maDone],
                               uiScreenWidth(1920), uiScreenHeight(1080))
    check layout[0].x == 1280 div 2 - MinigameButtonW div 2
    check layout[0].y == 720 div 2 + 40

  test "hit test matches the drawn rows":
    let layout = layoutActions([maSpin10, maDone], 1280, 720)
    check buttonAt(layout, layout[0].x + 2, layout[0].y + 2) == maSpin10
    check buttonAt(layout, layout[1].x + 2, layout[1].y + 2) == maDone
    check buttonAt(layout, 0, 0) == maNone

suite "wave10 polish: hotbar anchors":
  test "backdrop and cells stay on the bottom edge at 720p and 1080p":
    # Auto (100%) and the explicit 150% both keep the widgets anchored to the
    # real bottom edge; only their size changes.
    for mode in [(height: 720, num: 1, den: 1),
                 (height: 1080, num: 1, den: 1),
                 (height: 1080, num: 3, den: 2)]:
      setUiScale(mode.num, mode.den)
      let height = mode.height
      let width = height * 16 div 9
      let (bx, by, bw, bh) = hotbarBackdropRect(width, height)
      check bx == width div 2 + uiPx(HotbarBackdropXOffset)
      check by == height - uiPx(HotbarBackdropYOffset)
      check bw == uiPx(HotbarBackdropW)
      check bh == uiPx(HotbarBackdropH)
      for index in [0, 5, HotbarSlotCount - 1]:
        let (cx, cy, cw, ch) = hotbarCellRect(width, height, index)
        check cx == width div 2 + uiPx(HotbarCellXOffset + index * HotbarSlotSize)
        check cy == height - uiPx(HotbarCellYOffset)
        check cw == uiPx(HotbarSlotSize)
        check ch == uiPx(HotbarSlotSize)
        # every cell sits inside the backdrop
        check cx >= bx and cx + cw <= bx + bw
        check cy >= by and cy + ch <= by + bh
    setUiScale(1, 1)

suite "wave10 polish: field pixels map to UI text origins":
  test "toUi is the inverse of uiPx at 100% and 150%":
    for scale in [(num: 1, den: 1), (num: 3, den: 2)]:
      setUiScale(scale.num, scale.den)
      for value in [0, 1, 7, 40, 100, 256, 384, 512, 720, 768, 1000]:
        check toUi(uiPx(value)) == value
    setUiScale(1, 1)
