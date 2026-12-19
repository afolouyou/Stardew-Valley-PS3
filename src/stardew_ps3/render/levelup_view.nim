## Drawing for the level-up / profession chooser
## (StardewValley.Menus/LevelUpMenu.cs). The state lives in ui/levelup_ui.nim;
## this module only paints the panel in the same chrome as the sleep and
## shipping panels. Coordinates are 720p UI space mapped by ui_scale.

import bones_rhi

import std/strutils

import ../ui/ui_scale
import ./font

type
  LevelUpView* = object
    screenWidth*, screenHeight*: int
    title*: string
    hasChoice*: bool
    cursor*: int
    leftName*, leftDesc*, rightName*, rightDesc*: string
    xpText*: string

proc wrapLines(text: string, maxWidth, size: int): seq[string] =
  ## Greedy word wrap for the profession descriptions, which are full
  ## sentences and would otherwise run out of their card into the other one.
  if maxWidth <= 0 or text.len == 0:
    return @[text]
  var line = ""
  for word in text.splitWhitespace():
    let candidate = if line.len == 0: word else: line & " " & word
    if line.len > 0 and textWidth(fontSmall, candidate, size) > maxWidth:
      result.add line
      line = word
    else:
      line = candidate
  if line.len > 0:
    result.add line

proc drawLevelUp*(commands: ptr RhiCmd, count, maxCommands: cint,
                  view: LevelUpView): cint =
  result = count
  let panelW = cint(uiPx(720))
  let panelH = cint(uiPx(if view.hasChoice: 300 else: 180))
  let px = cint((view.screenWidth - int(panelW)) div 2)
  let py = cint((view.screenHeight - int(panelH)) div 2)
  result = cint(uiBlend(commands, int(result), int(maxCommands), px, py,
                        panelW, panelH, 0xE0201810'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px, py,
                       panelW, cint(uiPx(4)), 0xFFC8A060'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px,
                       py + panelH - cint(uiPx(4)), panelW, cint(uiPx(4)),
                       0xFFC8A060'u32))
  let titleSize = vanillaScale(fontSprite, 2)
  let smallSize = vanillaScale(fontSmall, 2)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(uiPx(24)), py + cint(uiPx(16)), view.title,
                    cint(titleSize), 0xFFFFE0A0'u32)
  if view.xpText.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), py + cint(uiPx(52)), view.xpText,
                      cint(smallSize), 0xFFB0A898'u32)
  if view.hasChoice:
    let cardW = cint((int(panelW) - int(uiPx(72))) div 2)
    let cardY = py + cint(uiPx(88))
    let cardH = cint(uiPx(150))
    let leftX = px + cint(uiPx(24))
    let rightX = leftX + cardW + cint(uiPx(24))
    result = cint(uiFill(commands, int(result), int(maxCommands), leftX,
                         cardY, cardW, cardH,
                         if view.cursor == 0: 0xFF504030'u32 else: 0xFF302820'u32))
    result = cint(uiFill(commands, int(result), int(maxCommands), rightX,
                         cardY, cardW, cardH,
                         if view.cursor == 1: 0xFF504030'u32 else: 0xFF302820'u32))
    result = textCmds(commands, result, maxCommands, fontSprite,
                      leftX + cint(uiPx(12)), cardY + cint(uiPx(10)),
                      view.leftName, cint(vanillaScale(fontSprite, 2)),
                      0xFFFFFFFF'u32)
    let descMaxW = int(cardW) - int(uiPx(24))
    let descSize = vanillaScale(fontSmall, 1)
    let descStep = lineHeight(fontSmall, descSize)
    var leftY = cardY + cint(uiPx(44))
    for line in wrapLines(view.leftDesc, descMaxW, descSize):
      result = textCmds(commands, result, maxCommands, fontSmall,
                        leftX + cint(uiPx(12)), leftY, line,
                        cint(descSize), 0xFFD8D0C0'u32)
      leftY += cint(descStep)
    result = textCmds(commands, result, maxCommands, fontSprite,
                      rightX + cint(uiPx(12)), cardY + cint(uiPx(10)),
                      view.rightName, cint(vanillaScale(fontSprite, 2)),
                      0xFFFFFFFF'u32)
    var rightY = cardY + cint(uiPx(44))
    for line in wrapLines(view.rightDesc, descMaxW, descSize):
      result = textCmds(commands, result, maxCommands, fontSmall,
                        rightX + cint(uiPx(12)), rightY, line,
                        cint(descSize), 0xFFD8D0C0'u32)
      rightY += cint(descStep)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), py + panelH - cint(uiPx(30)),
                      "Left/Right choose   Cross confirm",
                      cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)
  else:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), py + cint(uiPx(90)),
                      "You feel more experienced.",
                      cint(smallSize), 0xFFD8D0C0'u32)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), py + panelH - cint(uiPx(30)),
                      "Cross continue",
                      cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)
