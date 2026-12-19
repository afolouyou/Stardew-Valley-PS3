## Drawing for the Load Game screen: a paged save list, the selected row
## highlight and the delete confirmation. Emission only; ui/load_game_ui owns
## the state and save_store owns the filesystem.
##
## Vanilla reference: LoadGameMenu.cs draws four slot buttons per page
## (:338-363), a scrollbar when there are more (:296-371), a "no saves" line and
## a Yes/No confirmation before deleting (:765-807).

import std/strutils

import bones_rhi
import ../ui/[load_game_ui, ui_scale]
import ./[font, menu_box]

type
  LoadGameView* = object
    screenWidth*, screenHeight*: int
    state*: LoadMenuState
    menuAtlas*: MenuBoxAtlas

const
  PanelW* = 860
  PanelH* = 560
  SlotH* = 92
  SlotGap* = 10

  BgColor* = 0xD0181010'u32
  PanelColor* = 0xF0403020'u32
  SelectedColor* = 0x60C8A060'u32
  TextColor* = 0xFFFFFFFF'u32
  DimColor* = 0xFFB0A898'u32
  AccentColor* = 0xFFFFE0A0'u32
  ErrorColor* = 0xFFFF8080'u32

proc seasonLabel(meta: SaveSlotInfo): string =
  if meta.season.len == 0:
    return ""
  meta.season

proc slotTitle(meta: SaveSlotInfo): string =
  if meta.farmerName.len == 0:
    return "Save " & $meta.slot
  result = meta.farmerName
  if meta.farmName.len > 0:
    result.add " - " & meta.farmName & " Farm"

proc slotDetail(meta: SaveSlotInfo): string =
  var parts: seq[string]
  let season = seasonLabel(meta)
  if season.len > 0:
    parts.add season & " " & $meta.day & ", Year " & $meta.year
  parts.add $meta.money & "g"
  if meta.gameVersion.len > 0:
    parts.add "v" & meta.gameVersion
  if meta.tooNew:
    parts.add "newer version"
  if not meta.valid:
    parts.add "unreadable"
  parts.join("   ")

proc drawLoadGame*(commands: ptr RhiCmd, count, maxCommands: cint,
                   view: LoadGameView): cint =
  result = count
  if view.screenWidth <= 0 or view.screenHeight <= 0 or commands.isNil:
    return
  let maxC = int(maxCommands)
  result = cint(uiBlend(commands, int(result), maxC, 0, 0,
                  cint(view.screenWidth), cint(view.screenHeight), BgColor))
  let panelW = uiSpan(0, PanelW)
  let panelH = uiSpan(0, PanelH)
  let px = (view.screenWidth - panelW) div 2
  let py = (view.screenHeight - panelH) div 2
  if view.menuAtlas.width > 0:
    result = drawMenuBox(commands, result, maxCommands, view.menuAtlas,
                         px, py, panelW, panelH)
  else:
    result = cint(uiBlend(commands, int(result), maxC, cint(px), cint(py),
                    cint(panelW), cint(panelH), PanelColor))

  discard beginText(fontSmall)
  let titleSize = vanillaScale(fontSmall, 3)
  let rowSize = vanillaScale(fontSmall, 2)
  let smallSize = vanillaScale(fontSmall, 1)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    cint(px + uiPx(28)), cint(py + uiPx(18)), "Load Game",
                    cint(titleSize), AccentColor)
  if view.state.pageCount() > 1:
    let pageText = $(view.state.page + 1) & "/" & $view.state.pageCount()
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(px + panelW - uiPx(28) -
                        textWidth(fontSmall, pageText, titleSize)),
                      cint(py + uiPx(24)), pageText, cint(titleSize),
                      DimColor)

  let rows = view.state.pageSlots()
  if rows.len == 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(px + uiPx(40)), cint(py + uiPx(120)),
                      "No saved games found.", cint(rowSize), DimColor)
  var y = py + uiPx(74)
  for i in 0 ..< rows.len:
    let meta = rows[i]
    let absolute = view.state.page * LoadItemsPerPage + i
    let selected = absolute == view.state.cursor and
                   not view.state.confirmDelete
    let rowX = px + uiPx(24)
    let rowW = panelW - uiPx(48)
    if selected:
      result = cint(uiBlend(commands, int(result), maxC, cint(rowX),
                      cint(y), cint(rowW), cint(uiSpan(0, SlotH)),
                      SelectedColor))
    let titleColor =
      if meta.tooNew or not meta.valid: ErrorColor
      elif selected: AccentColor
      else: TextColor
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(rowX + uiPx(16)), cint(y + uiPx(12)),
                      slotTitle(meta), cint(rowSize), titleColor)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(rowX + uiPx(16)), cint(y + uiPx(46)),
                      slotDetail(meta), cint(smallSize), DimColor)
    y += uiSpan(0, SlotH + SlotGap)

  if view.state.notice.len > 0 and not view.state.confirmDelete:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(px + uiPx(28)), cint(py + panelH - uiPx(62)),
                      view.state.notice, cint(smallSize), ErrorColor)

  if view.state.confirmDelete:
    # Yes/No confirmation over the list, like LoadGameMenu's delete prompt.
    let cw = uiSpan(0, 420)
    let ch = uiSpan(0, 150)
    let cx = (view.screenWidth - cw) div 2
    let cy = (view.screenHeight - ch) div 2
    if view.menuAtlas.width > 0:
      result = drawMenuBox(commands, result, maxCommands, view.menuAtlas,
                           cx, cy, cw, ch)
    else:
      result = cint(uiBlend(commands, int(result), maxC, cint(cx), cint(cy),
                      cint(cw), cint(ch), PanelColor))
    let meta = view.state.selected()
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(cx + uiPx(20)), cint(cy + uiPx(20)),
                      "Delete " & slotTitle(meta) & "?", cint(rowSize),
                      TextColor)
    for i, label in ["Yes", "No"]:
      let yes = i == 0
      let chosen = view.state.confirmYes == yes
      let bx = cx + uiPx(40 + i * 180)
      if chosen:
        result = cint(uiBlend(commands, int(result), maxC, cint(bx),
                        cint(cy + uiPx(80)), cint(uiSpan(0, 120)),
                        cint(uiSpan(0, 40)), SelectedColor))
      result = textCmds(commands, result, maxCommands, fontSmall,
                        cint(bx + uiPx(28)), cint(cy + uiPx(88)), label,
                        cint(rowSize), if chosen: AccentColor else: DimColor)

  let hint = if view.state.confirmDelete:
               "Left/Right choose   Cross confirm   Circle cancel"
             else:
               "D-pad choose   Cross load   Square delete   Circle back"
  result = textCmds(commands, result, maxCommands, fontSmall,
                    cint(px + uiPx(28)), cint(py + panelH - uiPx(32)),
                    hint, cint(smallSize), DimColor)
