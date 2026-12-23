## Credits list and paging state.
##
## Ported from StardewValley.Menus.AboutMenu (1.6.15): SetUpCredits parses
## `Strings\credits` into text/image/link blocks (:34-98) and the menu pages
## through them with the up/down buttons or the scroll wheel (:128-198,
## :160-258). This module owns that parsing and paging; the drawing lives in
## render/credits_view.nim.
##
## Pure simulation module: std only.

import std/[strutils]

type
  CreditsBlockKind* = enum
    cbText, cbImage, cbLink

  CreditsBlock* = object
    ## One ICreditsBlock. `text` is the display text for text/link blocks; an
    ## image keeps its asset name and source rectangle.
    kind*: CreditsBlockKind
    text*: string
    url*: string
    asset*: string
    srcX*, srcY*, srcW*, srcH*: int
    pixelZoom*: int
    animationFrames*: int
    colorIndex*: int          ## SpriteText palette index, -1 = default.

  CreditsState* = object
    ## AboutMenu's credit list plus currentCreditsIndex.
    blocks*: seq[CreditsBlock]
    index*: int

const
  CreditsLineHeight* = 16
  CreditsBlockGap* = 8
  ## TextCreditsBlock.getHeight returns 64 for an empty line
  ## (TextCreditsBlock.cs:71-77); the port keeps that spacing.
  CreditsBlankHeight* = 64

proc parseTextBlock(raw: string): CreditsBlock =
  ## TextCreditsBlock constructor: `[3]text` selects a palette colour, anything
  ## else is the whole string (TextCreditsBlock.cs:16-35).
  result = CreditsBlock(kind: cbText, text: raw, colorIndex: -1)
  if raw.startsWith("[") and raw.find(']') > 1:
    let close = raw.find(']')
    let code = raw[1 ..< close]
    if code.len > 0 and code.allCharsInSet({'0' .. '9', '-'}):
      result.colorIndex = parseInt(code)
      result.text = raw[close + 1 .. ^1]

proc parseCredits*(lines: seq[string]): CreditsState =
  ## AboutMenu.SetUpCredits (:34-98) over the raw `Strings\credits` list.
  result = CreditsState()
  for line in lines:
    if line.startsWith("[image"):
      let parts = line.splitWhitespace()
      if parts.len >= 6:
        var entry = CreditsBlock(kind: cbImage, colorIndex: -1)
        entry.asset = parts[1].replace("\\", "/")
        entry.srcX = parseInt(parts[2])
        entry.srcY = parseInt(parts[3])
        entry.srcW = parseInt(parts[4])
        entry.srcH = parseInt(parts[5])
        entry.pixelZoom = if parts.len >= 7: parseInt(parts[6]) else: 1
        entry.animationFrames = if parts.len >= 8: parseInt(parts[7]) else: 1
        result.blocks.add entry
    elif line.startsWith("[link"):
      let parts = line.splitWhitespace(maxsplit = 2)
      if parts.len >= 3:
        result.blocks.add CreditsBlock(kind: cbLink, text: parts[2],
                                       url: parts[1], colorIndex: -1)
    else:
      result.blocks.add parseTextBlock(line)

proc moveCredits*(state: var CreditsState; delta: int): bool =
  ## AboutMenu.receiveLeftClick/update/receiveScrollWheelAction clamp
  ## (:128-198, :160-180). Returns true when the index moved.
  let target = max(0, min(state.blocks.len - 1, state.index + delta))
  if target != state.index:
    state.index = target
    return true
  false

proc blockHeight*(entry: CreditsBlock; maxWidth: int): int =
  ## ICreditsBlock.getHeight. Text is measured by the view's font; this pure
  ## estimate wraps on an average character width so paging matches the drawn
  ## rows closely enough without importing the renderer.
  const AvgCharWidth = 8
  case entry.kind
  of cbImage:
    max(0, entry.srcH * max(1, entry.pixelZoom))
  of cbText, cbLink:
    if entry.text.len == 0:
      CreditsBlankHeight
    else:
      let perLine = max(1, max(1, maxWidth) div AvgCharWidth)
      max(1, (entry.text.len + perLine - 1) div perLine) * CreditsLineHeight

proc visibleCredits*(state: CreditsState; maxWidth, viewHeight: int): seq[int] =
  ## The blocks AboutMenu.draw puts on the page (:218-231): from the current
  ## index until the panel runs out, with the 8 px gap (0 before an image).
  result = @[]
  var used = 0
  var i = state.index
  while i < state.blocks.len and used < viewHeight:
    result.add i
    used += state.blocks[i].blockHeight(maxWidth)
    let nextIsImage = i + 1 < state.blocks.len and
                      state.blocks[i + 1].kind == cbImage
    used += (if nextIsImage: 0 else: CreditsBlockGap)
    inc i

proc creditsColor*(entry: CreditsBlock): uint32 =
  ## SpriteText.getColorFromIndex (SpriteText.cs:228-240), ARGB.
  if entry.kind == cbLink:
    return 0xFF00FFFF'u32          # color_Cyan
  case entry.colorIndex
  of 0: 0xFF000000'u32             # Black
  of 1: 0xFF87CEEB'u32             # SkyBlue
  of 2: 0xFFFF0000'u32             # Red
  of 3: 0xFF6E2BFF'u32             # Purple (110,43,255)
  of 4: 0xFFFFFFFF'u32             # White
  of 5: 0xFFFF4500'u32             # OrangeRed
  of 6: 0xFF32CD32'u32             # LimeGreen
  of 7: 0xFF00FFFF'u32             # Cyan
  of 8: 0xFF3C3C3C'u32             # Gray (60,60,60)
  of 9: 0xFF34327A'u32             # JojaBlue (52,50,122)
  else: 0xFFFFFFFF'u32
