## Pure drawing for the crafting overlay (Circle shortcut). Game rules stay in
## ps3_main: which recipes are known, their readiness and the owned ingredient
## counts are computed there and handed over as flat values, exactly like
## menu_view receives the GameMenu state. This module owns only geometry and
## emission, so the host suite can measure the real scene's command budget.

import bones_rhi

import ../ui/ui_scale
import ./font
import ./ui_metrics
export ui_metrics

type
  CraftRowView* = object
    ## One recipe row of the list: display label plus the Ready/Missing state.
    label*: string
    ready*: bool

  CraftIngredientView* = object
    ## One ingredient line of the highlighted recipe's detail block.
    label*: string
    owned*: int
    count*: int

  CraftMenuView* = object
    screenWidth*, screenHeight*: int
    title*: string
    rows*: seq[CraftRowView]
    cursor*: int        ## absolute index of the highlighted recipe
    scroll*: int        ## first visible row
    detailTitle*: string
    detailLines*: seq[CraftIngredientView]
    footer*: string

proc drawCraftMenu*(commands: ptr RhiCmd, count, maxCommands: cint,
                    view: CraftMenuView): cint =
  ## Text-only recipe list until the object/portrait atlases carry icons, so
  ## each row is the recipe name plus a Ready/Missing marker and the panel
  ## footer expands the highlighted recipe's ingredient counts. Emission order
  ## and geometry are unchanged from when this lived in ps3_main.
  result = count
  # The panel is centred on the screen; its size and every inner offset are
  # 720p values mapped once by the UI scale point (identity at 100%).
  let panelW = cint(uiPx(CraftPanelW))
  let panelH = cint(uiPx(CraftPanelH))
  let px = cint((view.screenWidth - int(panelW)) div 2)
  let py = cint((view.screenHeight - int(panelH)) div 2)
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
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(uiPx(24)), py + cint(uiPx(16)), view.title,
                    cint(titleSize),
                    0xFFFFE0A0'u32)
  let last = min(view.scroll + CraftVisibleRows, view.rows.len)
  for i in view.scroll ..< last:
    let row = view.rows[i]
    let y = py + cint(uiPx(56 + (i - view.scroll) * CraftRowH))
    let highlighted = i == view.cursor
    if highlighted:
      result = cint(uiBlend(commands, int(result), int(maxCommands),
                            px + cint(uiPx(12)), y - cint(uiPx(4)),
                            panelW - cint(uiPx(24)), cint(uiPx(36)),
                            0x40FFFFFF'u32))
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), y, row.label, cint(rowSize),
                      if highlighted: 0xFFFFFFFF'u32 else: 0xFFD0C0A8'u32)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + panelW - cint(uiPx(140)), y,
                      if row.ready: "Ready" else: "Missing", cint(rowSize),
                      if row.ready: 0xFF80E080'u32 else: 0xFFE08080'u32)
  # Divider between the list and the selected recipe's ingredient detail.
  result = cint(uiFill(commands, int(result), int(maxCommands),
                       px + cint(uiPx(16)), py + cint(uiPx(330)),
                       panelW - cint(uiPx(32)), cint(uiPx(2)),
                       0x60C8A050'u32))
  if view.detailTitle.len > 0:
    result = textCmds(commands, result, maxCommands, fontSprite,
                      px + cint(uiPx(24)), py + cint(uiPx(340)),
                      view.detailTitle,
                      cint(titleSize), 0xFFFFE0A0'u32)
    let ingStep = lineHeight(fontSmall, rowSize)
    # Start below the "Ingredients" line box: SpriteFont1 is 42 px tall, so
    # the old fixed 368 put the first ingredient row on top of the title.
    var lineY = py + cint(uiPx(340)) +
                cint(lineHeight(fontSprite, titleSize)) + cint(uiPx(2))
    for line in view.detailLines:
      result = textCmds(commands, result, maxCommands, fontSmall,
                        px + cint(uiPx(32)), lineY,
                        line.label & "   " & $line.owned & "/" & $line.count,
                        cint(rowSize),
                        if line.owned >= line.count: 0xFF80E080'u32
                        else: 0xFFE08080'u32)
      lineY += cint(ingStep)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(uiPx(24)), py + panelH - cint(uiPx(32)),
                    view.footer,
                    cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)
