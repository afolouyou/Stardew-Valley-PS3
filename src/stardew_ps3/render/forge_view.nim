## Drawing for the Forge, Geode, Dye and Tailoring overlays.
##
## Emission only: the host resolves every slot label, cost and validity flag
## into the flat view below. No textures are added; the parchment is the shared
## Maps/MenuTiles nine-slice (menu_box) through carpenter_view's panel, and
## everything else is text and fills.
##
## Command budget: the panel is the same <= 30 quads as the carpenter panel
## plus one quad per glyph. A forge page with ten rows of 40 characters stays
## under 1000 commands, well inside the 8192 FIFO (target <= 6000).

import bones_rhi

import ./[carpenter_view, menu_box]

type
  ForgePanelView* = object
    ## The station-shaped projection of ForgeUiState plus the resolved rules.
    screenWidth*, screenHeight*: int
    title*: string
    moneyText*: string
    ## One line per ingredient slot, already formatted by the host.
    slotLines*: seq[string]
    ## Optional per-slot colour preview aligned with slotLines.
    slotSwatches*: seq[uint32]
    ## The action row ("Forge", "Crack", "Dye", "Tailor") and whether it is
    ## currently valid.
    actionLabel*: string
    actionEnabled*: bool
    ## Extra lines under the rule: cost, result, recipe match.
    detailLines*: seq[string]
    resultText*: string
    message*: string
    footer*: string
    menuTiles*: MenuBoxAtlas

proc drawForgePanel*(commands: ptr RhiCmd, count, maxCommands: cint,
                     view: ForgePanelView): cint =
  ## Project onto the shared carpenter panel so all four menus keep one
  ## geometry and one scroll behaviour.
  var panel = CarpenterPanelView(
    screenWidth: view.screenWidth,
    screenHeight: view.screenHeight,
    title: view.title,
    moneyText: view.moneyText,
    cursor: view.slotLines.len,
    scroll: 0,
    message: view.message,
    footer: view.footer,
    menuTiles: view.menuTiles)
  for i, line in view.slotLines:
    panel.rows.add CarpenterRowView(
      label: line, enabled: true,
      swatch: (if i < view.slotSwatches.len: view.slotSwatches[i] else: 0))
  panel.rows.add CarpenterRowView(label: view.actionLabel,
                                 enabled: view.actionEnabled)
  for line in view.detailLines:
    panel.detailLines.add line
  if view.resultText.len > 0:
    panel.detailLines.add view.resultText
  drawCarpenterPanel(commands, count, maxCommands, panel)
