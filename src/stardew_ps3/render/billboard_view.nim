## Drawing for the Town bulletin board (calendar and "Help Wanted").
##
## Text-only like the letter viewer: it paints day cells, event tags and the
## selected day's detail with the font atlas the HUD owns, so the panel needs
## no texture slot and cannot overflow the 15-slot budget. The vanilla menu is a
## 301x198 texture drawn at 4x (Billboard.cs:427-429); the port keeps the same
## information in a 720p-friendly text layout instead of shipping that sheet.
## State and navigation live in ui/billboard_ui.nim.

import bones_rhi

import ../ui/[billboard_ui, ui_scale]
import ./font

type
  BillboardView* = object
    screenWidth*, screenHeight*: int
    mode*: BillboardMode
    seasonLabel*: string
    year*, dayOfMonth*: int
    days*: array[CalendarDays, BillboardDay]
    cursor*: int
    detail*: seq[string]
    daily*: DailyQuest
    dailyAccepted*: bool

const
  PanelW = 840
  PanelH = 640
  GridX = 32
  GridY = 96
  CellW = 104
  CellH = 96

proc markerTags(day: BillboardDay): string =
  ## Short tags for the event icons Billboard.cs draws in a day cell
  ## (birthday mugshot, festival flag, wedding hearts, derby fish, bookseller).
  var seen: set[BillboardEventKind]
  for event in day.events:
    if event.kind notin seen:
      seen.incl event.kind
      result.add (case event.kind
        of bekBirthday: "B"
        of bekFestival: "F"
        of bekWedding: "W"
        of bekFishingDerby: "D"
        of bekBookseller: "K")

proc drawCalendar(commands: ptr RhiCmd, count, maxCommands: cint,
                  view: BillboardView, px, py, panelW, panelH: cint): cint =
  result = count
  # Header: season and year (Billboard.cs:441-443).
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(GridX), py + cint(18), view.seasonLabel,
                    cint(vanillaScale(fontSprite, 3)), 0xFFFFE0A0'u32)
  let yearText = "Year " & $view.year
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + panelW - cint(GridX) -
                      cint(textWidth(fontSprite, yearText,
                                     vanillaScale(fontSprite, 3))),
                    py + cint(18), yearText,
                    cint(vanillaScale(fontSprite, 3)), 0xFFFFE0A0'u32)
  # 7x4 day grid. Billboard.cs lays it out as 32*4 px cells from
  # (x+152, y+200); the port keeps 7 columns x 4 rows.
  for index in 0 ..< CalendarDays:
    let day = index + 1
    let col = index mod 7
    let row = index div 7
    let cx = px + cint(GridX) + cint(col * CellW)
    let cy = py + cint(GridY) + cint(row * CellH)
    if index == view.cursor:
      # Selected cell frame (the snap cursor).
      result = cint(uiFill(commands, int(result), int(maxCommands), cx, cy,
                           cint(CellW - 4), cint(3), 0xFFFFE0A0'u32))
      result = cint(uiFill(commands, int(result), int(maxCommands), cx,
                           cy + cint(CellH - 7), cint(CellW - 4), cint(3),
                           0xFFFFE0A0'u32))
      result = cint(uiFill(commands, int(result), int(maxCommands), cx, cy,
                           cint(3), cint(CellH - 4), 0xFFFFE0A0'u32))
      result = cint(uiFill(commands, int(result), int(maxCommands),
                           cx + cint(CellW - 7), cy, cint(3),
                           cint(CellH - 4), 0xFFFFE0A0'u32))
    if day == view.dayOfMonth:
      # Today gets the blue box vanilla draws around the current day
      # (Billboard.cs:453-457).
      result = cint(uiFill(commands, int(result), int(maxCommands), cx, cy,
                           cint(CellW - 4), cint(2), 0xFF4080FF'u32))
      result = cint(uiFill(commands, int(result), int(maxCommands), cx,
                           cy + cint(CellH - 6), cint(CellW - 4), cint(2),
                           0xFF4080FF'u32))
      result = cint(uiFill(commands, int(result), int(maxCommands), cx, cy,
                           cint(2), cint(CellH - 4), 0xFF4080FF'u32))
      result = cint(uiFill(commands, int(result), int(maxCommands),
                           cx + cint(CellW - 6), cy, cint(2),
                           cint(CellH - 4), 0xFF4080FF'u32))
    let dayColor =
      if day < view.dayOfMonth: 0xFF808080'u32   # past days are dimmed
      elif day == view.dayOfMonth: 0xFF9FC0FF'u32
      else: 0xFFFFFFFF'u32
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cx + cint(8), cy + cint(8), $day,
                      cint(vanillaScale(fontSmall, 3)), dayColor)
    let tags = markerTags(view.days[index])
    if tags.len > 0:
      result = textCmds(commands, result, maxCommands, fontSmall,
                        cx + cint(10), cy + cint(56), tags,
                        cint(vanillaScale(fontSmall, 2)), 0xFFE0C080'u32)
  # Icon legend under the grid.
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(GridX), py + cint(GridY + 4 * CellH + 6),
                    "B birthday  F festival  W wedding  D derby  K bookseller",
                    cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)
  # Selected day detail (BillboardDay.HoverText).
  var dy = py + cint(GridY + 4 * CellH + 40)
  for line in view.detail:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(GridX), dy, line,
                      cint(vanillaScale(fontSmall, 2)), 0xFFFFE0A0'u32)
    dy += cint(34)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(GridX), py + panelH - cint(34),
                    "D-pad select   Circle close",
                    cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)

proc drawDailyQuest(commands: ptr RhiCmd, count, maxCommands: cint,
                    view: BillboardView, px, py, panelW, panelH: cint): cint =
  result = count
  let title = "Help Wanted"
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(28), py + cint(20), title,
                    cint(vanillaScale(fontSprite, 3)), 0xFFFFE0A0'u32)
  if view.daily.kind == dqkNone:
    result = textCmds(commands, result, maxCommands, fontSprite,
                      px + cint(28), py + cint(120),
                      "Nothing is posted today.",
                      cint(vanillaScale(fontSprite, 2)), 0xFFFFFFFF'u32)
  else:
    result = textCmds(commands, result, maxCommands, fontSprite,
                      px + cint(28), py + cint(96), view.daily.title,
                      cint(vanillaScale(fontSprite, 2)), 0xFFFFFFFF'u32)
    var y = py + cint(150)
    for line in wrapText(view.daily.description, 52):
      result = textCmds(commands, result, maxCommands, fontSmall,
                        px + cint(28), y, line,
                        cint(vanillaScale(fontSmall, 2)), 0xFFE0D8C0'u32)
      y += cint(34)
    y += cint(10)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(28), y, view.daily.objective,
                      cint(vanillaScale(fontSmall, 2)), 0xFF9FD0FF'u32)
    y += cint(38)
    if view.daily.reward > 0:
      result = textCmds(commands, result, maxCommands, fontSmall,
                        px + cint(28), y, "Reward: " & $view.daily.reward & "g",
                        cint(vanillaScale(fontSmall, 2)), 0xFFE0C060'u32)
  let acceptLine =
    if view.dailyAccepted: "Quest accepted"
    elif view.daily.kind == dqkNone: ""
    else: "Cross accept"
  if acceptLine.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(28), py + panelH - cint(64), acceptLine,
                      cint(vanillaScale(fontSmall, 2)), 0xFF80E080'u32)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(28), py + panelH - cint(34),
                    "Circle close",
                    cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)

proc drawBillboard*(commands: ptr RhiCmd, count, maxCommands: cint,
                    view: BillboardView): cint =
  ## One pass for either board page. Coordinates are 720p UI space; ui_scale
  ## maps them to the screen like every other panel.
  result = count
  let panelW = cint(uiPx(PanelW))
  let panelH = cint(uiPx(PanelH))
  let px = cint((view.screenWidth - int(panelW)) div 2)
  let py = cint((view.screenHeight - int(panelH)) div 2)
  # The vanilla menu darkens the world behind the 4x board
  # (Billboard.cs:425-427).
  result = cint(uiBlend(commands, int(result), int(maxCommands),
                       cint(0), cint(0), cint(view.screenWidth),
                       cint(view.screenHeight), 0x60000000'u32))
  result = cint(uiBlend(commands, int(result), int(maxCommands), px, py,
                        panelW, panelH, 0xF0302820'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px, py,
                       panelW, cint(uiPx(4)), 0xFFC8A060'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px,
                       py + panelH - cint(uiPx(4)), panelW, cint(uiPx(4)),
                       0xFFC8A060'u32))
  discard beginText(fontSprite)
  case view.mode
  of bmCalendar:
    result = drawCalendar(commands, result, maxCommands, view, px, py,
                          panelW, panelH)
  of bmDailyQuest:
    result = drawDailyQuest(commands, result, maxCommands, view, px, py,
                            panelW, panelH)
