## Drawing for the movie theater panel.
##
## Text-only like the museum and quest panels: the theater interior, screen,
## posters and concessions art are not staged in this checkout (see
## docs/CINEMA.md), so the panel paints the same chrome with the UI font the
## HUD already binds.

import bones_rhi

import std/strutils

import std/options

import ../ui/ui_scale
import ./[font, uv]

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
    ## LooseSprites/Movies bound in the theater: the poster cell of the
    ## current film (MovieTheater.cs:685-688). width 0 = not bound, skip.
    moviesSlot*, moviesTexW*, moviesTexH*: int
    poster*: Option[tuple[x, y, w, h: int]]
    ## Per-row item icon (concession rows) from the Objects atlas.
    rowIcons*: seq[Option[tuple[x, y, w, h: int]]]
    objectsSlot*, objectsTexW*, objectsTexH*: int

proc wrapLines(text: string, maxWidth, size: int): seq[string] =
  ## Greedy word wrap, measured with the same layout the draw uses. The movie
  ## title can be a full sentence, so it must not run past the panel.
  if maxWidth <= 0 or text.len == 0:
    return @[text]
  var line = ""
  for word in text.splitWhitespace():
    let candidate = if line.len == 0: word else: line & " " & word
    if line.len > 0 and textWidth(fontSprite, candidate, size) > maxWidth:
      result.add line
      line = word
    else:
      line = candidate
  if line.len > 0:
    result.add line

proc fit(text: string, maxWidth, size: int): string =
  ## One line trimmed to the panel with an ASCII ellipsis.
  if maxWidth <= 0 or text.len == 0:
    return ""
  if textWidth(fontSmall, text, size) <= maxWidth:
    return text
  var shortened = text
  while shortened.len > 1 and
      textWidth(fontSmall, shortened & "..", size) > maxWidth:
    shortened.setLen(shortened.len - 1)
  shortened & ".."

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
  let innerW = int(panelW) - int(uiPx(48))
  # Poster cell of the current film on the right of the header
  # (MovieTheater.cs:685-688 draws the 13x19 cell at 4x). The header text
  # narrows by the same reservation so the two never overlap.
  const PosterSrcW = 13
  const PosterSrcH = 19
  const PosterScale = 4
  let posterW = PosterSrcW * PosterScale
  let posterH = PosterSrcH * PosterScale
  let showPoster = view.poster.isSome and view.moviesTexW >= PosterSrcW and
                  view.moviesTexH >= PosterSrcH
  let headW = innerW - (if showPoster: posterW + 12 else: 0)
  if showPoster:
    let poster = view.poster.get
    let mapped = spriteUv(poster.x, poster.y, poster.w, poster.h,
                          view.moviesTexW, view.moviesTexH, RhiUvScale)
    if mapped.u1 > mapped.u0 and mapped.v1 > mapped.v0:
      let table = cast[ptr UncheckedArray[RhiCmd]](commands)
      var command = table[int(result)]
      command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, view.moviesSlot)
      command.x = int32(px + panelW - uiPx(24 + posterW))
      command.y = int32(py + uiPx(14))
      command.w = int32(uiPx(posterW))
      command.h = int32(uiPx(posterH))
      command.u0 = mapped.u0
      command.v0 = mapped.v0
      command.u1 = mapped.u1
      command.v1 = mapped.v1
      command.color = 0xFFFFFFFF'u32
      table[int(result)] = command
      inc result
  # Wrap the title instead of letting it run over the panel; when it needs a
  # second line, push the subtitle and rows down by one line height.
  let titleLines = wrapLines(view.title, headW, titleSize)
  var titleY = py + cint(uiPx(14))
  for line in titleLines:
    result = textCmds(commands, result, maxCommands, fontSprite,
                      px + cint(uiPx(24)), titleY, line, cint(titleSize),
                      0xFFFFE0A0'u32)
    titleY += cint(lineHeight(fontSprite, titleSize))
  let headBottom = py + cint(uiPx(48)) +
    cint(lineHeight(fontSprite, titleSize) * max(0, titleLines.len - 1))
  if view.subtitle.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), headBottom,
                      fit(view.subtitle, headW, vanillaScale(fontSmall, 1)),
                      cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)
  var y = max(py + cint(uiPx(78)), headBottom + cint(uiPx(30)))
  if view.showScreen:
    result = cint(uiFill(commands, int(result), int(maxCommands),
                         px + cint(uiPx(24)), y, panelW - cint(uiPx(48)),
                         cint(uiPx(56)), 0xFF101820'u32))
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(36)), y + cint(uiPx(16)),
                      fit(view.screenLine, innerW - int(uiPx(24)),
                          vanillaScale(fontSmall, 2)),
                      cint(vanillaScale(fontSmall, 2)), 0xFFF0F0E8'u32)
    y += cint(uiPx(74))
  for index, row in view.rows:
    let color =
      if index == view.selected: 0xFFFFE0A0'u32
      else: 0xFFFFFFFF'u32
    let prefix = if index == view.selected: "> " else: "  "
    var textX = 26
    var textW = innerW - int(uiPx(2))
    if index < view.rowIcons.len and view.rowIcons[index].isSome and
       view.objectsTexW > 0 and view.objectsTexH > 0:
      # 16x16 item cell at 2x in front of the row text.
      let icon = view.rowIcons[index].get
      let mapped = spriteUv(icon.x, icon.y, icon.w, icon.h, view.objectsTexW,
                            view.objectsTexH, RhiUvScale)
      if mapped.u1 > mapped.u0 and mapped.v1 > mapped.v0:
        let table = cast[ptr UncheckedArray[RhiCmd]](commands)
        var command = table[int(result)]
        command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha,
                                   view.objectsSlot)
        command.x = int32(px + uiPx(24))
        command.y = int32(y)
        command.w = int32(uiPx(32))
        command.h = int32(uiPx(32))
        command.u0 = mapped.u0
        command.v0 = mapped.v0
        command.u1 = mapped.u1
        command.v1 = mapped.v1
        command.color = 0xFFFFFFFF'u32
        table[int(result)] = command
        inc result
        textX = 62
        textW = innerW - int(uiPx(38))
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(textX)), y,
                      fit(prefix & row, textW, rowSize),
                      cint(rowSize), color)
    y += cint(uiPx(44))
  if view.notice.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), py + panelH - cint(uiPx(64)),
                      fit(view.notice, innerW, vanillaScale(fontSmall, 1)),
                      cint(vanillaScale(fontSmall, 1)), 0xFFFFC0C0'u32)
  if view.footer.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), py + panelH - cint(uiPx(34)),
                      fit(view.footer, innerW, vanillaScale(fontSmall, 1)),
                      cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)
