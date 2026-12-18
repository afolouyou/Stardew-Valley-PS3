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

proc rowWindow(total, cursor, scroll: int): tuple[first, count: int] =
  ## Keeps the focused row visible in the page.
  var first = scroll
  if cursor < first:
    first = cursor
  elif cursor >= first + VisibleRows:
    first = cursor - VisibleRows + 1
  first = max(0, min(first, max(0, total - VisibleRows)))
  (first, min(VisibleRows, max(0, total - first)))

proc drawCarpenterPanel*(commands: ptr RhiCmd, count, maxCommands: cint,
                         view: CarpenterPanelView): cint =
  ## The shared parchment panel. Coordinates are 720p UI space and go through
  ## uiPx/ui_scale exactly like the crafting and shop overlays.
  result = count
  let panelW = cint(uiPx(PanelW))
  let panelH = cint(uiPx(PanelH))
  let px = cint((view.screenWidth - int(panelW)) div 2)
  let py = cint((view.screenHeight - int(panelH)) div 2)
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
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(uiPx(24)), py + cint(uiPx(18)), view.title,
                    cint(titleSize), 0xFF4A2E18'u32)
  if view.moneyText.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + panelW - cint(uiPx(170)), py + cint(uiPx(30)),
                      view.moneyText, cint(textSize), 0xFF6A4A18'u32)
  result = cint(uiFill(commands, int(result), int(maxCommands),
                       px + cint(uiPx(16)), py + cint(uiPx(56)),
                       panelW - cint(uiPx(32)), cint(uiPx(2)),
                       0x804A2E18'u32))
  let window = rowWindow(view.rows.len, view.cursor, view.scroll)
  for i in 0 ..< window.count:
    let index = window.first + i
    let row = view.rows[index]
    let y = py + cint(uiPx(70 + i * RowH))
    if index == view.cursor:
      result = cint(uiBlend(commands, int(result), int(maxCommands),
                            px + cint(uiPx(12)), y - cint(uiPx(4)),
                            panelW - cint(uiPx(24)), cint(uiPx(30)),
                            0x50FFFFFF'u32))
    let tint = if not row.enabled: 0xFF907860'u32
               elif index == view.cursor: 0xFF201408'u32
               else: 0xFF4A3420'u32
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(28)), y, row.label, cint(textSize), tint)
    if row.detail.len > 0:
      result = textCmds(commands, result, maxCommands, fontSmall,
                        px + panelW - cint(uiPx(230)), y,
                        row.detail, cint(smallSize), tint)
  result = cint(uiFill(commands, int(result), int(maxCommands),
                       px + cint(uiPx(16)), py + cint(uiPx(410)),
                       panelW - cint(uiPx(32)), cint(uiPx(2)),
                       0x804A2E18'u32))
  var lineY = py + cint(uiPx(420))
  let lineStep = cint(lineHeight(fontSmall, smallSize))
  for line in view.detailLines:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(28)), lineY, line,
                      cint(smallSize), 0xFF4A3420'u32)
    lineY += lineStep
  if view.message.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(28)), py + panelH - cint(uiPx(36)),
                      view.message, cint(smallSize), 0xFF8A2A1A'u32)
  elif view.footer.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(28)), py + panelH - cint(uiPx(36)),
                      view.footer, cint(smallSize), 0xFF6A4A28'u32)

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
