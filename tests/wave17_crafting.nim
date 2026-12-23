## Wave 17 crafting page: the recipe grid geometry and command budget.
##
## Numbers come from the decompiled CraftingPage (10x4 cells of 64 px icons,
## 8 px gap, 72 px pitch, 40 recipes per page), so this suite pins the port's
## grid against those constants without needing a screen.

import std/unittest

import bones_rhi
import text

import stardew_ps3/render/[craft_view, font, texture]
import stardew_ps3/ui/ui_scale

const
  ScreenW = 1280
  ScreenH = 720
  ObjectsSlotLocal = 8       # render/slots.ObjectsSlot
  FontSlotLocal = 11

proc fixtureFont(atlasY: int): RhiFont =
  ## Every printable ASCII codepoint in an 8x10 cell with an 8 px advance, so
  ## the measured counts depend on layout, not on the extracted font data.
  result = RhiFont(atlasSlot: FontSlotLocal, atlasWidth: 128, atlasHeight: 400,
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

installFixtureFonts()

proc icon(index: int): CraftIconView =
  ## A 16x16 cell of a fake 24-column springobjects sheet.
  CraftIconView(slot: ObjectsSlotLocal,
                srcX: (index mod 24) * 16, srcY: (index div 24) * 16,
                srcW: 16, srcH: 16, texW: 384, texH: 624, alpha: 255)

proc recipeRows(n: int, withIcons = true): seq[CraftRowView] =
  for i in 0 ..< n:
    result.add CraftRowView(
      label: "Recipe " & $i,
      ready: i mod 3 == 0,
      icon: (if withIcons: icon(i) else: CraftIconView()),
      produced: (if i mod 5 == 0: 5 else: 1))

proc ingredientLines(n: int, withIcons = true): seq[CraftIngredientView] =
  for i in 0 ..< n:
    result.add CraftIngredientView(
      label: "Material " & $i, owned: i * 4, count: 10,
      icon: (if withIcons: icon(100 + i) else: CraftIconView()))

proc sampleView(n = 40, withIcons = true): CraftMenuView =
  CraftMenuView(
    screenWidth: ScreenW, screenHeight: ScreenH,
    title: "Crafting  (" & $n & " recipes)",
    rows: recipeRows(n, withIcons),
    cursor: 5, scroll: 0,
    detailTitle: "Ingredients: Recipe 5",
    detailLines: ingredientLines(5, withIcons),
    footer: "[X] craft  [C] close")

proc drawOnce(view: CraftMenuView, maxCommands = RhiMaxCommands):
    tuple[count: int, cmds: seq[RhiCmd]] =
  discard rhiInit(ScreenW, ScreenH, nil, 0)
  var buffer = newSeq[RhiCmd](maxCommands)
  let count = int(drawCraftMenu(addr buffer[0], 0, cint(maxCommands), view))
  buffer.setLen(count)
  if count > 0:
    discard rhiDraw(addr buffer[0], count)
  (count, buffer)

proc icons(cmds: seq[RhiCmd]): seq[RhiCmd] =
  for c in cmds:
    if rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
       rhiCmdSlot(c.kind) == ObjectsSlotLocal:
      result.add c

suite "wave17 crafting grid":
  test "grid constants match CraftingPage.cs:16-20 and :213":
    # numInRow = 10, numInCol = 4, howManyRecipesFitOnPage = 40, 64 px cells
    # with num2 = 8 gap and 72 px row pitch.
    check CraftColumns == 10
    check CraftGridRows == 4
    check CraftPageRecipes == 40
    check CraftCell == 64
    check CraftCellGap == 8
    check CraftPitchX == 72
    check CraftPitchY == 72

  test "page math keeps the cursor inside its 40-cell page":
    check craftPageOf(0) == 0
    check craftPageOf(39) == 0
    check craftPageOf(40) == 1
    check craftPageOf(81) == 2
    check craftPageOf(-3) == 0
    check craftPageStart(0) == 0
    check craftPageStart(45) == 40
    check craftPageStart(-1) == 0

  test "cells land on the 72 px grid at 720p":
    let (count, cmds) = drawOnce(sampleView())
    check count > 0
    let quads = icons(cmds)
    # 40 product icons plus 5 ingredient icons in the detail block.
    check quads.len == 45
    # Panel origin (260, 80) plus the grid margin (16, 48), identity scale.
    let panelX = (ScreenW - CraftPanelW) div 2
    let panelY = (ScreenH - CraftPanelH) div 2
    check int(quads[0].x) == panelX + CraftGridX
    check int(quads[0].y) == panelY + CraftGridY
    check int(quads[0].w) == CraftCell
    check int(quads[0].h) == CraftCell
    # Second column is one pitch right; index 10 starts the second row.
    check int(quads[1].x) == panelX + CraftGridX + CraftPitchX
    check int(quads[1].y) == panelY + CraftGridY
    check int(quads[10].x) == panelX + CraftGridX
    check int(quads[10].y) == panelY + CraftGridY + CraftPitchY

  test "missing recipes draw dimmed, ready ones opaque":
    let (_, cmds) = drawOnce(sampleView())
    let quads = icons(cmds)
    # Recipe 0 is ready (0 mod 3 == 0), recipe 1 is not.
    check (quads[0].color shr 24) == 255'u32
    check (quads[1].color shr 24) == 110'u32

  test "the grid scales with the UI scale point":
    setUiScale(3, 2)
    let expectedX = (1920 - uiPx(CraftPanelW)) div 2 + uiPx(CraftGridX)
    let expectedW = uiSpan(0, CraftCell)
    let (_, cmds) = drawOnce(CraftMenuView(
      screenWidth: 1920, screenHeight: 1080,
      rows: recipeRows(40), cursor: 0,
      detailLines: ingredientLines(5), footer: "x"))
    setUiScale(1, 1)
    let quads = icons(cmds)
    check quads.len == 45
    check int(quads[0].x) == expectedX
    check int(quads[0].w) == expectedW

  test "a full page fits the FIFO with headroom":
    let (count, _) = drawOnce(sampleView())
    # The whole scene is a panel, 40 cells, the detail block, the trash can and
    # a footer; well under the 8192 FIFO and the 6000 target.
    check count <= 6000
    let stats = rhiStats()
    check stats.dropped == 0
    check stats.submitted == int32(count)

  test "no icon resolved: flat squares, never garbage UVs":
    let (count, cmds) = drawOnce(sampleView(withIcons = false))
    check count > 0
    check icons(cmds).len == 0

  test "a cramped budget truncates instead of overflowing":
    var buffer = newSeq[RhiCmd](40)
    discard rhiInit(ScreenW, ScreenH, nil, 0)
    let count = int(drawCraftMenu(addr buffer[0], 0, cint(buffer.len),
                                 sampleView()))
    check count == buffer.len
