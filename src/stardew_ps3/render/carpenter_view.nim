## Drawing for the carpenter, animal purchase and animal query overlays.
## Emission only: the host resolves every label, price and validity flag into
## the flat view below. No textures are added; the parchment is the shared
## Maps/MenuTiles nine-slice (menu_box) and everything else is text and fills.
##
## Command budget: the panel is <= 30 quads (box + shadows, highlight, two
## rules) plus one quad per glyph. A 20-row page with 40-char rows stays far
## under 1000, well inside the 8192 FIFO.

import bones_rhi

import ../ui/ui_scale
import ./[font, menu_box, ui_metrics]

type
  CarpenterRowView* = object
    label*: string
    detail*: string
    enabled*: bool
    ## Optional colour preview (DyeMenu pot families), ARGB; 0 = none.
    swatch*: uint32

  CarpenterPanelView* = object
    ## Shared shape of the three menus: a title, a money line, a scrolling
    ## row list, a detail block for the focused row and a footer hint.
    screenWidth*, screenHeight*: int
    title*: string
    moneyText*: string
    rows*: seq[CarpenterRowView]
    cursor*: int
    scroll*: int
    detailLines*: seq[string]
    message*: string
    footer*: string
    menuTiles*: MenuBoxAtlas

  PlacementGhostView* = object
    ## World-space ghost for the positioning animation. The host passes the
    ## same camera it gave the scene, so the ghost lines up with the map.
    cameraX*, cameraY*: int
    tileX*, tileY*: int
    tilesWide*, tilesHigh*: int
    valid*: bool
    ticks*: int

const
  PanelW* = 640
  PanelH* = 520
  VisibleRows* = 10
  RowH* = 34
  PanelPad* = 24
  ## Rows live between the title rule (56) and the detail rule (410).
  ListTop* = 70
  ListBottom* = 410
  DetailTop* = 420
  ## Footer/message baseline; the detail block stops above it.
  FooterTop* = PanelH - 36

proc rowWindow(total, cursor, scroll: int): tuple[first, count: int] =
  ## Keeps the focused row visible in the page.
  var first = scroll
  if cursor < first:
    first = cursor
  elif cursor >= first + VisibleRows:
    first = cursor - VisibleRows + 1
  first = max(0, min(first, max(0, total - VisibleRows)))
  (first, min(VisibleRows, max(0, total - first)))

proc fitLine(kind: FontKind, text: string, maxWidth, scale: int): string =
  ## Trims a line to the available pixel width with an ASCII ellipsis. The
  ## width comes from the same text layout the draw pass uses, so a fitted
  ## line can never cross the panel border.
  if maxWidth <= 0 or text.len == 0:
    return ""
  if textWidth(kind, text, scale) <= maxWidth:
    return text
  var shortened = text
  while shortened.len > 1 and
      textWidth(kind, shortened & "..", scale) > maxWidth:
    shortened.setLen(shortened.len - 1)
  shortened & ".."

proc drawCarpenterPanel*(commands: ptr RhiCmd, count, maxCommands: cint,
                         view: CarpenterPanelView): cint =
  ## The shared parchment panel. Quad coordinates are screen pixels (720p UI
  ## space mapped through uiPx); text origins are raw 720p UI coordinates,
  ## because textCmds applies the UI scale to the origin itself. Mixing the two
  ## was what pushed labels off the panel at 1080p.
  result = count
  let panelW = cint(uiPx(PanelW))
  let panelH = cint(uiPx(PanelH))
  let px = cint((view.screenWidth - int(panelW)) div 2)
  let py = cint((view.screenHeight - int(panelH)) div 2)
  ## Text-space origin and right edge (720p UI units).
  let ux = uiScreenWidth(int(px))
  let uy = uiScreenHeight(int(py))
  let rightUi = ux + PanelW - PanelPad
  result = cint(drawMenuBox(commands, result, maxCommands, view.menuTiles,
                            int(px), int(py), int(panelW), int(panelH)))
  if view.menuTiles.width <= 0:
    # No MenuTiles bound (headless capture): a flat parchment still gives the
    # layout an opaque background so text stays readable.
    result = cint(uiBlend(commands, int(result), int(maxCommands), px, py,
                          panelW, panelH, 0xE8F0E0C0'u32))
  discard beginText(fontSprite)
  let titleSize = vanillaScale(fontSprite, 2)
  let textSize = vanillaScale(fontSmall, 2)
  let smallSize = vanillaScale(fontSmall, 1)

  # Title, then the money line right-aligned inside the panel.
  var moneyUiX = rightUi
  if view.moneyText.len > 0:
    moneyUiX = rightUi - uiScreenWidth(
      textWidth(fontSmall, view.moneyText, textSize))
  result = textCmds(commands, result, maxCommands, fontSprite,
                    cint(ux + PanelPad), cint(uy + 18),
                    fitLine(fontSprite, view.title,
                            uiSpan(ux + PanelPad, moneyUiX - 12), titleSize),
                    cint(titleSize), 0xFF4A2E18'u32)
  if view.moneyText.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(moneyUiX), cint(uy + 30),
                      fitLine(fontSmall, view.moneyText,
                              uiSpan(ux + PanelPad, rightUi), textSize),
                      cint(textSize), 0xFF6A4A18'u32)
  result = cint(uiFill(commands, int(result), int(maxCommands),
                       px + cint(uiPx(16)), py + cint(uiPx(56)),
                       panelW - cint(uiPx(32)), cint(uiPx(2)),
                       0x804A2E18'u32))
  let window = rowWindow(view.rows.len, view.cursor, view.scroll)
  for i in 0 ..< window.count:
    let index = window.first + i
    let row = view.rows[index]
    let y = py + cint(uiPx(ListTop + i * RowH))
    let rowUiY = uy + ListTop + i * RowH
    if index == view.cursor:
      result = cint(uiBlend(commands, int(result), int(maxCommands),
                            px + cint(uiPx(12)), y - cint(uiPx(4)),
                            panelW - cint(uiPx(24)), cint(uiPx(30)),
                            0x50FFFFFF'u32))
    let tint = if not row.enabled: 0xFF907860'u32
               elif index == view.cursor: 0xFF201408'u32
               else: 0xFF4A3420'u32
    # The detail column is right-aligned against the panel's inner edge, is
    # capped at half the panel so it can never starve the label, and the label
    # is fitted into what is left. Neither can cross the border.
    var detail = row.detail
    let detailCap = (PanelW - 2 * PanelPad) div 2
    if detail.len > 0:
      detail = fitLine(fontSmall, detail, uiSpan(0, detailCap), smallSize)
    var detailUiX = rightUi
    if detail.len > 0:
      detailUiX = rightUi - uiScreenWidth(
        textWidth(fontSmall, detail, smallSize))
    var labelX = ux + 28
    if row.swatch != 0:
      # 16x16 colour chip in front of the label (the DyeMenu pots).
      result = cint(uiFill(commands, int(result), int(maxCommands),
                           cint(uiPx(labelX)), cint(uiPx(rowUiY + 2)),
                           cint(uiSpan(0, 16)), cint(uiSpan(0, 16)),
                           row.swatch))
      labelX += 22
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(labelX), cint(rowUiY),
                      fitLine(fontSmall, row.label,
                              uiSpan(labelX, detailUiX - 10), textSize),
                      cint(textSize), tint)
    if detail.len > 0:
      result = textCmds(commands, result, maxCommands, fontSmall,
                        cint(detailUiX), cint(rowUiY),
                        fitLine(fontSmall, detail,
                                uiSpan(detailUiX, rightUi), smallSize),
                        cint(smallSize), tint)
  # Scroll indicator: a thin track and a proportional thumb on the right edge
  # of the list area, only while the list actually scrolls.
  if view.rows.len > VisibleRows:
    let trackX = px + panelW - cint(uiPx(14))
    let trackY = py + cint(uiPx(ListTop))
    let trackH = uiPx(ListBottom - ListTop)
    let thumbH = max(uiPx(24), trackH * VisibleRows div view.rows.len)
    let denom = max(1, view.rows.len - VisibleRows)
    let thumbY = trackY + (trackH - thumbH) * window.first div denom
    result = cint(uiFill(commands, int(result), int(maxCommands),
                         trackX, trackY, cint(uiPx(4)), cint(trackH),
                         0x30301808'u32))
    result = cint(uiFill(commands, int(result), int(maxCommands),
                         trackX, cint(thumbY), cint(uiPx(4)), cint(thumbH),
                         0xA04A2E18'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands),
                       px + cint(uiPx(16)), py + cint(uiPx(410)),
                       panelW - cint(uiPx(32)), cint(uiPx(2)),
                       0x804A2E18'u32))
  var lineY = uy + DetailTop
  let lineStep = fontLineHeight(fontSmall) * smallSize
  # Stop before the footer/message line so a long detail list can never paint
  # over it.
  let maxLines = max(0, (FooterTop - DetailTop) div max(1, lineStep))
  for line in view.detailLines:
    if maxLines > 0 and lineY >= uy + DetailTop + maxLines * lineStep:
      break
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(ux + 28), cint(lineY),
                      fitLine(fontSmall, line,
                              uiSpan(ux + 28, rightUi), smallSize),
                      cint(smallSize), 0xFF4A3420'u32)
    lineY += lineStep
  if view.message.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(ux + 28), cint(uy + FooterTop),
                      fitLine(fontSmall, view.message,
                              uiSpan(ux + 28, rightUi), smallSize),
                      cint(smallSize), 0xFF8A2A1A'u32)
  elif view.footer.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(ux + 28), cint(uy + FooterTop),
                      fitLine(fontSmall, view.footer,
                              uiSpan(ux + 28, rightUi), smallSize),
                      cint(smallSize), 0xFF6A4A28'u32)

proc drawPlacementGhost*(commands: ptr RhiCmd, count, maxCommands: cint,
                         view: PlacementGhostView,
                         viewportWidth, viewportHeight: int): cint =
  ## Pulsing footprint outline. The animation is the vanilla placement
  ## highlight; the exact alpha curve is a port choice, documented here.
  result = count
  let originX = view.tileX * 64 - view.cameraX
  let originY = view.tileY * 64 - view.cameraY
  let w = view.tilesWide * 64
  let h = view.tilesHigh * 64
  if originX + w < 0 or originY + h < 0 or
     originX > viewportWidth or originY > viewportHeight:
    return
  let pulse = 0x30 + 0x20 * ((view.ticks div 12) mod 2)
  let fill = if view.valid: (uint32(pulse) shl 24) or 0x50C040'u32
             else: (uint32(pulse) shl 24) or 0xC04030'u32
  let edge = if view.valid: 0xFF70E070'u32 else: 0xFFE06050'u32
  result = cint(uiBlend(commands, int(result), int(maxCommands),
                        int32(originX), int32(originY), int32(w), int32(h),
                        fill))
  let thickness = 4
  result = cint(uiFill(commands, int(result), int(maxCommands),
                       int32(originX), int32(originY), int32(w),
                       int32(thickness), edge))
  result = cint(uiFill(commands, int(result), int(maxCommands),
                       int32(originX), int32(originY + h - thickness),
                       int32(w), int32(thickness), edge))
  result = cint(uiFill(commands, int(result), int(maxCommands),
                       int32(originX), int32(originY), int32(thickness),
                       int32(h), edge))
  result = cint(uiFill(commands, int(result), int(maxCommands),
                       int32(originX + w - thickness), int32(originY),
                       int32(thickness), int32(h), edge))
