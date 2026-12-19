## Drawing for the quest journal / Community Center panel.
##
## The rows are already resolved by the host from the pure models
## (sim/quests, sim/community_center) and by ui/quest_log; this module only
## paints the page in the same chrome as the shipping summary. Text-only, so
## it needs no texture slot beyond the font atlas the HUD already uses.

import bones_rhi

import ../ui/[quest_log, ui_scale]
import ./font

type
  QuestLogView* = object
    screenWidth*, screenHeight*: int
    page*: QuestLogPage
    title*: string
    subtitle*: string
    rows*: seq[string]
    selected*: int
    notice*: string
    footer*: string
    ## Community Center plaque stars (CommunityCenter.cs:1184-1208 draws one
    ## per complete area). Zero on every other page.
    stars*: int

proc drawQuestLog*(commands: ptr RhiCmd, count, maxCommands: cint,
                   view: QuestLogView): cint =
  result = count
  let panelW = cint(uiPx(760))
  let panelH = cint(uiPx(520))
  let px = cint((view.screenWidth - int(panelW)) div 2)
  let py = cint((view.screenHeight - int(panelH)) div 2)
  result = cint(uiBlend(commands, int(result), int(maxCommands), px, py,
                        panelW, panelH, 0xE0201810'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px, py,
                       panelW, cint(uiPx(4)), 0xFFC8A060'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px,
                       py + panelH - cint(uiPx(4)), panelW, cint(uiPx(4)),
                       0xFFC8A060'u32))
  discard beginText(fontSprite)
  let titleSize = vanillaScale(fontSprite, 2)
  let rowSize = vanillaScale(fontSmall, 2)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(uiPx(24)), py + cint(uiPx(14)), view.title,
                    cint(titleSize), 0xFFFFE0A0'u32)
  # Plaque stars: one 8x8 gold square per completed area, top-right of the
  # panel (the world-space positions are CommunityCenter.cs:1184-1208).
  for i in 0 ..< min(view.stars, 6):
    result = cint(uiFill(commands, int(result), int(maxCommands),
                         px + panelW - cint(uiPx(32)) - cint(i) * cint(uiPx(16)),
                         py + cint(uiPx(18)), cint(uiPx(8)), cint(uiPx(8)),
                         0xFFFFE060'u32))
  if view.subtitle.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), py + cint(uiPx(48)), view.subtitle,
                      cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)
  var y = py + cint(uiPx(78))
  for index, row in view.rows:
    let color =
      if index == view.selected: 0xFFFFE0A0'u32
      else: 0xFFFFFFFF'u32
    let prefix = if index == view.selected: "> " else: "  "
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(26)), y, prefix & row, cint(rowSize),
                      color)
    y += cint(uiPx(44))
  if view.notice.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), py + panelH - cint(uiPx(64)),
                      view.notice, cint(vanillaScale(fontSmall, 1)),
                      0xFF80E080'u32)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(uiPx(24)), py + panelH - cint(uiPx(32)),
                    view.footer, cint(vanillaScale(fontSmall, 1)),
                    0xFFB0A898'u32)
