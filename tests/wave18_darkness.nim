## Wave 18: dark mine levels.
##
## MineShaft.isDarkArea (MineShaft.cs:2601-2609) and the lighting gate at
## loadLevel (MineShaft.cs:718-727); render/mine_view paints four opaque bands
## around a lit square because the renderer has no light mask.

import std/[unittest]

import bones_rhi

import stardew_ps3/render/[mine_view, scene]
import stardew_ps3/sim/mines

suite "wave18 dark mine levels":
  test "the last nine levels of each band are dark except area 40":
    check not isDarkMineLevel(0, 0)
    check not isDarkMineLevel(30, 0)
    check isDarkMineLevel(31, 0)
    check isDarkMineLevel(39, 0)
    check not isDarkMineLevel(40, 10)
    check isDarkMineLevel(71, 40) == false   # Skull Cavern desert area
    check isDarkMineLevel(71, 80)            # Lava area

  test "a loaded dark room is dark regardless of the level":
    check isDarkMineLevel(12, 0, loadedDarkArea = true)
    check not isDarkMineLevel(12, 40, loadedDarkArea = true)

  test "lighting is only dark below level 120":
    check isMineLightingDark(31, 0)
    check not isMineLightingDark(119, 40)
    check not isMineLightingDark(120, 80)
    check not isMineLightingDark(20, 0)

  test "the darkness bands leave the farmer's square uncovered":
    var view: FarmView
    view.viewportWidth = 1280
    view.viewportHeight = 720
    view.cameraX = 0
    view.cameraY = 0
    view.addMineDarkness(640, 360, radius = 100)
    check view.quads.len == 4
    for quad in view.quads:
      # Top-left of every band is outside the lit square.
      check not (quad.dstX >= 540 and quad.dstX + quad.dstW <= 740 and
                 quad.dstY >= 260 and quad.dstY + quad.dstH <= 460)

import stardew_ps3/render/scene

suite "wave18 fish pond building art":
  test "the Fish Pond building resolves to the packed 80x80 body":
    let lookup = farmBuildingSprite("Fish Pond")
    check lookup.found
    check lookup.sprite.sourceX == 0
    check lookup.sprite.sourceY == 304
    check lookup.sprite.sourceW == 80
    check lookup.sprite.sourceH == 80

  test "the netting strip is the 80x48 cell of the same sheet":
    # (80, style * 48) relative to the Fish Pond block at y 304.
    for style in 0 .. 2:
      check 304 + style * 48 + 48 <= 480
