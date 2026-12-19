## Drawing for the movie theater panel.
##
## Text-only like the museum and quest panels: the theater interior, screen,
## posters and concessions art are not staged in this checkout (see
## docs/CINEMA.md), so the panel paints the same chrome with the UI font the
## HUD already binds.

import bones_rhi

import ../ui/ui_scale
import ./font

type
  CinemaView* = object
    screenWidth*, screenHeight*: int
    title*: string
    subtitle*: string
    rows*: seq[string]
    selected*: int
    notice*: string
    footer*: string
    ## When set, the panel draws a dim "screen" band above the rows for the
    ## screening page.
    showScreen*: bool
    screenLine*: string

proc drawCinemaMenu*(commands: ptr RhiCmd, count, maxCommands: cint,
                     view: CinemaView): cint =
  result = count
  let panelW = cint(uiPx(820))
  let panelH = cint(uiPx(600))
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
  if view.subtitle.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), py + cint(uiPx(48)), view.subtitle,
                      cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)
  var y = py + cint(uiPx(78))
  if view.showScreen:
    result = cint(uiFill(commands, int(result), int(maxCommands),
                         px + cint(uiPx(24)), y, panelW - cint(uiPx(48)),
                         cint(uiPx(56)), 0xFF101820'u32))
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(36)), y + cint(uiPx(16)),
                      view.screenLine,
                      cint(vanillaScale(fontSmall, 2)), 0xFFF0F0E8'u32)
    y += cint(uiPx(74))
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
                      0xFFFFC0C0'u32)
  if view.footer.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), py + panelH - cint(uiPx(34)),
                      view.footer, cint(vanillaScale(fontSmall, 1)),
                      0xFFB0A898'u32)
