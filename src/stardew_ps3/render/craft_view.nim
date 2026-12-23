## Pure drawing for the crafting overlay (Circle/Triangle shortcut).
##
## Same split as cooking_view: the host resolves game state (known recipes,
## ingredient ownership, product icons) into flat values and this module owns
## geometry and command emission only, so the host suite can measure the real
## scene's command budget.
##
## Layout mirrors CraftingPage's recipe grid (CraftingPage.cs:205-249):
## 10 columns x 4 rows of 64 px icons with an 8 px gap (72 px pitch) per page
## (`numInRow = 10`, `numInCol = 4`, `howManyRecipesFitOnPage = 40`,
## CraftingPage.cs:16-20; the cell rect is
## `new Rectangle(num + num3 * (64 + num2), craftingPageY() + num4 * 72, 64, ...)`
## at :213). A highlighted recipe expands into the detail block below the grid
## with its ingredient icons and owned/required counts, green when satisfied and
## red when short (CraftingPage.cs:592-603 dims unsatisfied cells instead of
## drawing them at full alpha).
##
## Layout is expressed in 720p UI space. Quad rects are mapped to the screen
## through uiPx/uiSpan; text origins stay in UI space because textCmds applies
## the UI scale to the origin itself.

import bones_rhi

import ../ui/ui_scale
import ./font
import ./ui_metrics
import ./uv
export ui_metrics

type
  CraftIconView* = object
    ## Resolved atlas cell. Zero texW means "no icon": the cell then falls back
    ## to a flat readiness-coloured square instead of drawing garbage UVs.
    slot*: int
    srcX*, srcY*, srcW*, srcH*: int
    texW*, texH*: int
    alpha*: int              ## 0..255; missing recipes draw dimmed (vanilla
                             ## uses Color.DimGray * 0.4, CraftingPage.cs:598)

  CraftRowView* = object
    ## One recipe of the list: display label, readiness and the product icon.
    label*: string
    ready*: bool
    icon*: CraftIconView
    produced*: int           ## numberProducedPerCraft; drawn as "xN" when > 1
                             ## (CraftingPage.cs:601-603)

  CraftIngredientView* = object
    ## One ingredient line of the highlighted recipe's detail block.
    label*: string
    owned*: int
    count*: int
    icon*: CraftIconView

  CraftMenuView* = object
    screenWidth*, screenHeight*: int
    title*: string
    rows*: seq[CraftRowView]
    cursor*: int             ## absolute index of the highlighted recipe
    scroll*: int             ## first recipe of the displayed page
    detailTitle*: string
    detailLines*: seq[CraftIngredientView]
    footer*: string
    heldLabel*: string       ## "Holding: <item>" while a crafted stack is on
                             ## the cursor; empty when the hand is free.

const
  ## CraftingPage.cs:16-20 grid constants.
  CraftColumns* = 10
  CraftGridRows* = 4
  CraftPageRecipes* = CraftColumns * CraftGridRows  ## howManyRecipesFitOnPage

  ## 720p geometry. CraftCell is the 64 px icon cell, the gap is 8 and the row
  ## pitch 72 (CraftingPage.cs:213; `num2 = 8` at :206).
  CraftCell* = 64
  CraftCellGap* = 8
  CraftPitchX* = CraftCell + CraftCellGap   # 72
  CraftPitchY* = 72
  CraftGridX* = 16                          # left margin inside the panel
  CraftGridY* = 48                          # below the title line

  ## Detail block: title, then ingredient lines at 1x small font.
  CraftDetailRuleTop* = CraftGridY + CraftGridRows * CraftPitchY + 4  # 340
  CraftDetailTitleTop* = CraftDetailRuleTop + 8                       # 348
  CraftDetailLineTop* = CraftDetailTitleTop + 34                      # 382
  CraftDetailLineH* = 26
  CraftDetailLines* = 5
  CraftIngredientIcon* = 20

  ## Trash can: vanilla puts it just right of the page, near the bottom:
  ## `(x + width + 4, y + height - 192 - 32 - borderWidth - 104, 64, 104)`
  ## (CraftingPage.cs:67-69). Offsets are panel-relative here.
  CraftTrashX* = CraftPanelW + 8
  CraftTrashY* = CraftPanelH - 192 - 32 - 36 - 104    # 196
  CraftTrashW* = 64
  CraftTrashH* = 104

proc craftPageOf*(index: int): int =
  ## Zero-based page holding a recipe index (CraftingPage.cs:16-20: 40 per
  ## page). Negative indices clamp to the first page.
  if index <= 0: 0 else: index div CraftPageRecipes

proc craftPageStart*(index: int): int =
  ## First recipe index of the page holding `index`: the scroll window top.
  craftPageOf(index) * CraftPageRecipes

proc emitIcon(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
              icon: CraftIconView, dstX, dstY, dstW, dstH: int) =
  ## One textured quad with texel-centre UVs (same emission as menu_draw).
  ## Advances `index` only when a command was actually written.
  if index >= maxCommands or dstW <= 0 or dstH <= 0:
    return
  if icon.texW <= 0 or icon.texH <= 0 or icon.slot < 0:
    return
  let mapped = spriteUv(icon.srcX, icon.srcY, icon.srcW, icon.srcH,
                        icon.texW, icon.texH, RhiUvScale)
  if mapped.u1 <= mapped.u0 or mapped.v1 <= mapped.v0:
    return
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var command = table[int(index)]
  command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, icon.slot)
  command.x = int32(dstX)
  command.y = int32(dstY)
  command.w = int32(dstW)
  command.h = int32(dstH)
  command.u0 = mapped.u0
  command.v0 = mapped.v0
  command.u1 = mapped.u1
  command.v1 = mapped.v1
  let alpha = uint32(max(0, min(255, icon.alpha)))
  command.color = (alpha shl 24) or 0x00FFFFFF'u32
  table[int(index)] = command
  inc index

proc fitLine(kind: FontKind, text: string, maxWidth, scale: int): string =
  ## Trims a line to the available pixel width with an ASCII ellipsis.
  if maxWidth <= 0 or text.len == 0:
    return ""
  if textWidth(kind, text, scale) <= maxWidth:
    return text
  var shortened = text
  while shortened.len > 1 and
      textWidth(kind, shortened & "..", scale) > maxWidth:
    shortened.setLen(shortened.len - 1)
  shortened & ".."

proc drawTrashCan(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                  px, py: int) =
  ## Procedural trash can (64x104): lid bar with a handle, then the body with
  ## three vertical ribs. Vanilla draws the Cursors sprite
  ## `(564 + trashCanLevel * 18, 102, 18, 26)` at 4x (CraftingPage.cs:67-69);
  ## the port has no Cursors binding in the crafting overlay, so the shape is
  ## emitted with plain quads in the same footprint.
  let x = px + uiPx(CraftTrashX)
  let y = py + uiPx(CraftTrashY)
  let w = uiSpan(CraftTrashX, CraftTrashX + CraftTrashW)
  let h = uiSpan(CraftTrashY, CraftTrashY + CraftTrashH)
  # Lid.
  index = cint(uiFill(commands, int(index), int(maxCommands),
                      int32(x), int32(y + h div 4), int32(w),
                      int32(max(1, h div 12)), 0xFF8A9A8A'u32))
  index = cint(uiFill(commands, int(index), int(maxCommands),
                      int32(x + w div 4), int32(y + h div 8), int32(w div 2),
                      int32(max(1, h div 10)), 0xFF6A7A6A'u32))
  # Body.
  let bodyW = w - w div 6
  index = cint(uiBlend(commands, int(index), int(maxCommands),
                       int32(x + w div 12), int32(y + h div 3), int32(bodyW),
                       int32(h - h div 3), 0xC0506050'u32))
  for rib in 0 ..< 3:
    let rx = x + w div 12 + (rib + 1) * bodyW div 4
    index = cint(uiFill(commands, int(index), int(maxCommands),
                        int32(rx), int32(y + h div 3 + h div 16),
                        int32(max(1, w div 24)),
                        int32(h - h div 3 - h div 8), 0xFF3A4A3A'u32))

proc drawPageArrows(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                    px, py: int, page, pageCount: int) =
  ## Up/down chevrons beside the grid, drawn only on the side that can move,
  ## mirroring `if (downButton != null && currentCraftingPage < pages.Count-1)`
  ## and the up counterpart (CraftingPage.cs:669-676).
  if pageCount <= 1:
    return
  let cx = px + uiPx(CraftPanelW - 18)
  let step = max(2, uiPx(6))
  if page > 0:
    let topY = py + uiPx(CraftGridY - 24)
    for row in 0 ..< 3:
      let w = uiSpan(0, 12 - row * 4)
      if w > 0:
        index = cint(uiFill(commands, int(index), int(maxCommands),
                            int32(cx - w div 2), int32(topY + row * step),
                            int32(w), int32(step), 0xFFC8A050'u32))
  if page < pageCount - 1:
    let topY = py + uiPx(CraftGridY + CraftGridRows * CraftPitchY + 6)
    for row in 0 ..< 3:
      let w = uiSpan(0, 12 - row * 4)
      if w > 0:
        index = cint(uiFill(commands, int(index), int(maxCommands),
                            int32(cx - w div 2), int32(topY + (2 - row) * step),
                            int32(w), int32(step), 0xFFC8A050'u32))

proc drawCraftMenu*(commands: ptr RhiCmd, count, maxCommands: cint,
                    view: CraftMenuView): cint =
  ## Graphical recipe grid: 10x4 cells per page, product icon per cell, a
  ## detail block for the highlighted recipe with ingredient icons and counts,
  ## page chevrons, the trash can and the footer hint.
  result = count
  let panelW = cint(uiPx(CraftPanelW))
  let panelH = cint(uiPx(CraftPanelH))
  let px = cint((view.screenWidth - int(panelW)) div 2)
  let py = cint((view.screenHeight - int(panelH)) div 2)
  ## Text-space origin and inner right edge (720p UI units).
  let ux = uiScreenWidth(int(px))
  let uy = uiScreenHeight(int(py))
  let rightUi = ux + CraftPanelW - 24

  result = cint(uiBlend(commands, int(result), int(maxCommands), px, py,
                        panelW, panelH, 0xE0201810'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px, py,
                       panelW, cint(uiPx(4)), 0xFFC8A050'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px,
                       py + panelH - cint(uiPx(4)), panelW, cint(uiPx(4)),
                       0xFFC8A050'u32))

  discard beginText(fontSprite)
  let titleSize = vanillaScale(fontSprite, 2)
  let rowSize = vanillaScale(fontSmall, 2)
  let smallSize = vanillaScale(fontSmall, 1)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    cint(ux + CraftGridX), cint(uy + 12),
                    fitLine(fontSprite, view.title,
                            uiSpan(ux + CraftGridX, rightUi), titleSize),
                    cint(titleSize), 0xFFFFE0A0'u32)

  # --- recipe grid ---------------------------------------------------------
  let pageSize = CraftPageRecipes
  let page = view.scroll div pageSize
  let pageCount = (view.rows.len + pageSize - 1) div pageSize
  let pageStart = page * pageSize
  let pageEnd = min(pageStart + pageSize, view.rows.len)
  if pageCount > 1:
    let text = "Page " & $(page + 1) & "/" & $pageCount
    let w = textWidth(fontSmall, text, smallSize)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(rightUi - uiScreenWidth(w)), cint(uy + 18),
                      text, cint(smallSize), 0xFFB0A898'u32)
  for i in pageStart ..< pageEnd:
    let slot = i - pageStart
    let col = slot mod CraftColumns
    let row = slot div CraftColumns
    let cellX = px + uiPx(CraftGridX + col * CraftPitchX)
    let cellY = py + uiPx(CraftGridY + row * CraftPitchY)
    let cellW = uiSpan(CraftGridX + col * CraftPitchX,
                       CraftGridX + col * CraftPitchX + CraftCell)
    let cellH = uiSpan(CraftGridY + row * CraftPitchY,
                       CraftGridY + row * CraftPitchY + CraftCell)
    let entry = view.rows[i]
    let highlighted = i == view.cursor
    if highlighted:
      result = cint(uiBlend(commands, int(result), int(maxCommands),
                            int32(cellX - uiPx(2)), int32(cellY - uiPx(2)),
                            int32(cellW + uiPx(4)), int32(cellH + uiPx(4)),
                            0x70D8B060'u32))
    elif entry.ready:
      result = cint(uiBlend(commands, int(result), int(maxCommands),
                            int32(cellX), int32(cellY), int32(cellW),
                            int32(cellH), 0x14FFFFFF'u32))
    var icon = entry.icon
    icon.alpha = if entry.ready or highlighted: 255 else: 110
    if icon.texW > 0:
      emitIcon(commands, result, maxCommands, icon,
               int(cellX), int(cellY), int(cellW), int(cellH))
    else:
      # No product icon resolved: a flat square keeps the cell readable and
      # never borrows an unrelated atlas cell (menu_view does the same for
      # tools without a springobjects entry).
      result = cint(uiBlend(commands, int(result), int(maxCommands),
                            int32(cellX + uiPx(8)), int32(cellY + uiPx(8)),
                            int32(cellW - uiPx(16)), int32(cellH - uiPx(16)),
                            if entry.ready: 0x8080C060'u32
                            else: 0x60A05050'u32))
    if entry.produced > 1:
      let badge = "x" & $entry.produced
      let bw = textWidth(fontSmall, badge, smallSize)
      result = textCmds(commands, result, maxCommands, fontSmall,
                        cint(ux + CraftGridX + col * CraftPitchX + CraftCell -
                             uiScreenWidth(bw) - 2),
                        cint(uy + CraftGridY + row * CraftPitchY + CraftCell -
                             lineHeight(fontSmall, smallSize)),
                        badge, cint(smallSize),
                        if entry.ready: 0xFFFFFFFF'u32 else: 0xFFB0A898'u32)

  drawPageArrows(commands, result, maxCommands, int(px), int(py), page,
                 pageCount)

  # --- highlighted recipe detail ------------------------------------------
  result = cint(uiFill(commands, int(result), int(maxCommands),
                       int32(px) + int32(uiPx(16)),
                       int32(py) + int32(uiPx(CraftDetailRuleTop)),
                       int32(panelW) - int32(uiPx(32)), int32(uiPx(2)),
                       0x60C8A050'u32))
  let selected =
    if view.cursor >= 0 and view.cursor < view.rows.len: view.cursor else: -1
  let title =
    if view.detailTitle.len > 0: view.detailTitle
    elif selected >= 0: view.rows[selected].label
    else: ""
  if title.len > 0:
    result = textCmds(commands, result, maxCommands, fontSprite,
                      cint(ux + 24), cint(uy + CraftDetailTitleTop),
                      fitLine(fontSprite, title, uiSpan(ux + 24, rightUi),
                              titleSize),
                      cint(titleSize), 0xFFFFE0A0'u32)
  let shown = min(CraftDetailLines, view.detailLines.len)
  for lineIndex in 0 ..< shown:
    let line = view.detailLines[lineIndex]
    let ly = uy + CraftDetailLineTop + lineIndex * CraftDetailLineH
    var textX = ux + 32
    if line.icon.texW > 0:
      let iconTop = CraftDetailLineTop + lineIndex * CraftDetailLineH +
                    (CraftDetailLineH - CraftIngredientIcon) div 2
      let iconSize = uiSpan(0, CraftIngredientIcon)
      emitIcon(commands, result, maxCommands, line.icon,
               int(px) + uiPx(32), int(py) + uiPx(iconTop),
               iconSize, iconSize)
      textX = ux + 32 + CraftIngredientIcon + 8
    let countText = $line.owned & "/" & $line.count
    let label = fitLine(fontSmall, line.label,
                        uiSpan(textX, rightUi - textWidth(fontSmall,
                                                         countText,
                                                         smallSize) - 8),
                        smallSize)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(textX), cint(ly), label, cint(smallSize),
                      0xFFE8DCC8'u32)
    let cw = textWidth(fontSmall, countText, smallSize)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(rightUi - uiScreenWidth(cw)), cint(ly),
                      countText, cint(smallSize),
                      if line.owned >= line.count: 0xFF80E080'u32
                      else: 0xFFE08080'u32)

  drawTrashCan(commands, result, maxCommands, int(px), int(py))

  if view.heldLabel.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(ux + 24), cint(uy + CraftPanelH - 54),
                      fitLine(fontSmall, view.heldLabel,
                              uiSpan(ux + 24, rightUi), smallSize),
                      cint(smallSize), 0xFFFFE0A0'u32)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    cint(ux + 24), cint(uy + CraftPanelH - 28),
                    fitLine(fontSmall, view.footer,
                            uiSpan(ux + 24, rightUi), smallSize),
                    cint(smallSize), 0xFFB0A898'u32)
