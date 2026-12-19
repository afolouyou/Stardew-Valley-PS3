## Drawing for the New Game character customization form and its on-screen
## keyboard. Emission only: ui/new_game_ui owns the state, this module turns it
## into rsx2d commands. Coordinates are 720p UI space mapped through ui_scale at
## emission time, so the same layout works at 720p and 1080p.
##
## The panel is a plain parchment box (9-slice when the MenuTiles atlas is
## bound, flat fill otherwise) with one row per NewGameRow. Value rows show
## "< label  value >", text rows show the typed text or a placeholder. The
## keyboard is a grid of key cells; the highlighted cell uses the same accent
## as the selected row.

import bones_rhi
import ../ui/[new_game_ui, ui_scale]
import ./[font, menu_box]

type
  CustomizeView* = object
    screenWidth*, screenHeight*: int
    state*: NewGameState
    ## MenuTiles chrome; width == 0 draws a flat fill instead.
    menuAtlas*: MenuBoxAtlas

const
  PanelW* = 760
  PanelH* = 620
  RowH* = 34
  RowGap* = 6
  KeyW* = 62
  KeyH* = 40
  KeyGap* = 6

  BgColor* = 0xD0181010'u32
  PanelColor* = 0xF0403020'u32
  SelectedColor* = 0x60C8A060'u32
  TextColor* = 0xFFFFFFFF'u32
  DimColor* = 0xFFB0A898'u32
  AccentColor* = 0xFFFFE0A0'u32
  NoticeColor* = 0xFFFF8080'u32

proc rowLabel(row: NewGameRow): string =
  case row
  of ngrName: "Name"
  of ngrFarmName: "Farm Name"
  of ngrFavorite: "Favorite Thing"
  of ngrGender: "Gender"
  of ngrSkin: "Skin"
  of ngrHair: "Hair"
  of ngrFarmType: "Farm"
  of ngrPet: "Pet"
  of ngrDifficulty: "Difficulty"
  of ngrSeed: "Seed"
  of ngrStart: "Start"

proc rowValue(state: NewGameState, row: NewGameRow): string =
  case row
  of ngrName:
    (if state.name.len > 0: state.name else: "(press Cross to type)")
  of ngrFarmName:
    (if state.farmName.len > 0: state.farmName & " Farm"
     else: "(press Cross to type)")
  of ngrFavorite:
    (if state.favorite.len > 0: state.favorite else: "(press Cross to type)")
  of ngrGender: (if state.gender == 0: "Male" else: "Female")
  of ngrSkin: "Tone " & $(state.skin + 1)
  of ngrHair: "Style " & $(state.hair + 1)
  of ngrFarmType: $state.farmType
  of ngrPet: $state.pet
  of ngrDifficulty: state.difficultyLabel() & " (" &
                    $state.difficultyModifier() & "x)"
  of ngrSeed:
    (if state.seedText.len > 0: state.seedText else: "(random)")
  of ngrStart: "Begin"

proc isCycling(row: NewGameRow): bool =
  row in {ngrGender, ngrSkin, ngrHair, ngrFarmType, ngrPet, ngrDifficulty}

proc drawCustomize*(commands: ptr RhiCmd, count, maxCommands: cint,
                    view: CustomizeView): cint =
  result = count
  if view.screenWidth <= 0 or view.screenHeight <= 0 or commands.isNil:
    return
  let maxC = int(maxCommands)
  # Full-screen dim so the title artwork does not fight the form.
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
                    cint(px + uiPx(28)), cint(py + uiPx(18)),
                    "New Farm", cint(titleSize), AccentColor)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    cint(px + panelW - uiPx(28) -
                      textWidth(fontSmall, "Character", titleSize)),
                    cint(py + uiPx(24)), "Character", cint(titleSize),
                    AccentColor)

  var y = py + uiPx(66)
  for row in NewGameRow:
    let selected = ord(row) == view.state.row and
                   view.state.mode == ngmForm
    let rowX = px + uiPx(24)
    let rowW = panelW - uiPx(48)
    if selected:
      result = cint(uiBlend(commands, int(result), maxC, cint(rowX),
                      cint(y - uiPx(3)), cint(rowW), cint(uiSpan(0, RowH)),
                      SelectedColor))
    let labelColor = if selected: AccentColor else: TextColor
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(rowX + uiPx(12)), cint(y + uiPx(5)),
                      rowLabel(row), cint(rowSize), labelColor)
    var value = view.state.rowValue(row)
    if isCycling(row):
      value = "<  " & value & "  >"
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(rowX + uiPx(240)), cint(y + uiPx(5)),
                      value, cint(rowSize), DimColor)
    y += uiSpan(0, RowH + RowGap)

  if view.state.notice.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(px + uiPx(28)), cint(py + panelH - uiPx(62)),
                      view.state.notice, cint(smallSize), NoticeColor)
  let hint = if view.state.mode == ngmKeyboard:
               "D-pad move   Cross type   Circle done"
             else:
               "D-pad choose   L/R change   Cross select   Circle back"
  result = textCmds(commands, result, maxCommands, fontSmall,
                    cint(px + uiPx(28)), cint(py + panelH - uiPx(32)),
                    hint, cint(smallSize), DimColor)

  if view.state.mode != ngmKeyboard:
    return

  # Keyboard overlay: a second box on top, centred, with the key grid.
  let kbW = uiSpan(0, 720)
  let kbH = uiSpan(0, 360)
  let kx = (view.screenWidth - kbW) div 2
  let ky = (view.screenHeight - kbH) div 2
  if view.menuAtlas.width > 0:
    result = drawMenuBox(commands, result, maxCommands, view.menuAtlas,
                         kx, ky, kbW, kbH)
  else:
    result = cint(uiBlend(commands, int(result), maxC, cint(kx), cint(ky),
                    cint(kbW), cint(kbH), PanelColor))
  let editing = case view.state.target
    of ngrName: "Name"
    of ngrFarmName: "Farm Name"
    of ngrFavorite: "Favorite Thing"
    of ngrSeed: "Seed"
    else: ""
  result = textCmds(commands, result, maxCommands, fontSmall,
                    cint(kx + uiPx(20)), cint(ky + uiPx(14)),
                    "Type: " & editing & "   [" & view.state.textField(
                      view.state.target) & "]",
                    cint(rowSize), AccentColor)
  var kyRow = ky + uiPx(58)
  for r in 0 ..< LowerKeys.len:
    let keys = keyRowLen(r)
    if keys == 0:
      continue
    var kxCol = kx + uiPx(20)
    for c in 0 ..< keys:
      let key = view.state.keyAt(r, c)
      if key.label.len == 0:
        continue
      let selected = r == view.state.keyRow and c == view.state.keyCol
      let w = if key.kind == keyOk: uiSpan(0, KeyW * 2 + KeyGap)
              else: uiSpan(0, KeyW)
      if selected:
        result = cint(uiBlend(commands, int(result), maxC, cint(kxCol),
                        cint(kyRow), cint(w), cint(uiSpan(0, KeyH)),
                        SelectedColor))
      result = textCmds(commands, result, maxCommands, fontSmall,
                        cint(kxCol + uiPx(6)), cint(kyRow + uiPx(8)),
                        key.label, cint(rowSize),
                        if selected: AccentColor else: TextColor)
      kxCol += w + uiPx(KeyGap)
    kyRow += uiSpan(0, KeyH + KeyGap)
