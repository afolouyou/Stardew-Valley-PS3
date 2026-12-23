## Generic cursor tooltip: the shared stand-in for
## IClickableMenu.drawHoverText / drawToolTip (IClickableMenu.cs:996-1414).
##
## Vanilla builds one box for the hovered item and grows it to fit the text,
## then flips it left/up when it would leave the viewport. This module keeps
## that shape in 720p UI space so every menu can call one helper instead of
## re-implementing its own box (the shop page had the only one so far).
##
## Pure layout + emission: no host or platform imports, so the host suite can
## pin the wrap and the clamp rules without a renderer.

import std/strutils

import bones_rhi
import ./font

type
  TooltipBox* = object
    ## Tooltip rectangle in 720p UI space.
    x*, y*, w*, h*: int

const
  TooltipPadX* = 12
  TooltipPadY* = 8
  TooltipLineGap* = 4
  TooltipMaxWidth* = 420
    ## Wrap width. Vanilla lets the box grow with the longest line; 420 keeps
    ## the box inside the 880 px menu body while covering normal item text.
  TooltipBack* = 0xF0201810'u32
  TooltipAccent* = 0xFFC8A060'u32
  TooltipText* = 0xFFFFD890'u32
  TooltipDim* = 0xFFC8A878'u32

proc wrapLine*(text: string, maxWidth: int,
               measure: proc(t: string): int): seq[string] =
  ## Greedy word wrap. A single overlong word stays whole (vanilla measures
  ## the line and grows the box instead of breaking words).
  if text.len == 0:
    return @[""]
  var line = ""
  for word in text.split(' '):
    let candidate = if line.len == 0: word else: line & " " & word
    if line.len > 0 and measure(candidate) > maxWidth:
      result.add line
      line = word
    else:
      line = candidate
  result.add line

proc tooltipLines*(lines: openArray[string], maxWidth: int,
                   measure: proc(t: string): int): seq[string] =
  ## Wraps every source line, keeping the order.
  for line in lines:
    for part in wrapLine(line, maxWidth, measure):
      result.add part

proc tooltipLayout*(lines: openArray[string], anchorX, anchorY: int,
                    viewportW, viewportH: int, lineH: int,
                    padX = TooltipPadX, padY = TooltipPadY,
                    lineGap = TooltipLineGap,
                    measure: proc(t: string): int): TooltipBox =
  ## Places the box at the anchor (usually the right edge of the focused
  ## cell) and flips it left/up when it would leave the viewport, like
  ## drawHoverText. The result is always fully inside the viewport.
  var maxW = 0
  for line in lines:
    maxW = max(maxW, measure(line))
  result.w = maxW + padX * 2
  result.h = padY * 2 + lines.len * lineH +
    max(0, lines.len - 1) * lineGap
  result.x = anchorX
  if result.x + result.w > viewportW:
    result.x = anchorX - result.w
  result.x = max(0, min(result.x, viewportW - result.w))
  result.y = anchorY
  if result.y + result.h > viewportH:
    result.y = anchorY - result.h
  result.y = max(0, min(result.y, viewportH - result.h))

proc tooltipCmds*(commands: ptr RhiCmd, index, maxCommands: cint,
                  box: TooltipBox, lines: openArray[string], lineH: int,
                  padX = TooltipPadX, padY = TooltipPadY,
                  lineGap = TooltipLineGap, titleLines = 1): cint =
  ## Emits the box (dark backdrop, cream top rule, amber text) and every line.
  ## `titleLines` lines are drawn in the bright title colour.
  result = index
  if box.w <= 0 or box.h <= 0 or lines.len == 0:
    return
  result = cint(uiBlend(commands, int(result), int(maxCommands),
                        int32(box.x), int32(box.y), int32(box.w),
                        int32(box.h), TooltipBack))
  result = cint(uiFill(commands, int(result), int(maxCommands),
                       int32(box.x), int32(box.y), int32(box.w), 2,
                       TooltipAccent))
  var lineY = box.y + padY
  for i, line in lines:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(box.x + padX), cint(lineY), line, 1,
                      if i < titleLines: TooltipText else: TooltipDim)
    lineY += lineH + lineGap

proc measureSmall*(text: string): int =
  ## The measurement most callers pass to the layout helpers.
  textWidth(fontSmall, text, vanillaScale(fontSmall, 1))
