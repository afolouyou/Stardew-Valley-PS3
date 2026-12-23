## Drawing for the perfection tracker panel (Collections page, Square).
##
## Emission only, like render/mastery_view: the host hands in a MenuData
## snapshot already filled from sim/perfection and sim/grandpa, and this module
## pushes rsx2d commands inside the menu body. Layout is authored in 720p UI
## space; quad rects go through uiPx/uiSpan while text origins stay raw so
## textCmds applies the single UI scale.
##
## Vanilla anchors: the perfection percentage is Utility.percentGameComplete
## (Utility.cs:3134-3161); the Grandpa candles are
## Utility.getGrandpaCandlesFromScore (Utility.cs:6198-6213). No new texture is
## bound: rows are blends plus the shared font atlas.

import bones_rhi
import ../ui/[pages_common, perfection_ui, ui_scale]
import ./font

const
  Ink = 0xFF3A2410'u32
  DimInk = 0xFF6A4A28'u32
  GoodInk = 0xFF2A6A2A'u32
  RowBlend = 0x18A07040'u32
  FocusBlend = 0x38C08A3A'u32
  BarBack = 0x503A2410'u32
  BarFill = 0xFFC08A3A'u32
  CandleWax = 0xFFE8D8A8'u32
  CandleFlame = 0xFFF0A030'u32
  CandleGlow = 0x60F0C060'u32

proc textUi(kind: FontKind, text: string, scale: int): int =
  uiScreenWidth(textWidth(kind, text, scale))

proc fit(kind: FontKind, text: string, maxWidthUi, scale: int): string =
  if maxWidthUi <= 0 or text.len == 0:
    return ""
  if textWidth(kind, text, scale) <= uiPx(maxWidthUi):
    return text
  var shortened = text
  while shortened.len > 1 and
      textWidth(kind, shortened & "..", scale) > uiPx(maxWidthUi):
    shortened.setLen(shortened.len - 1)
  shortened & ".."

proc label(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
           x, y: int, text: string, scale: int, argb: uint32) =
  if index >= maxCommands or text.len == 0:
    return
  let kind = if scale <= 1: fontSmall else: fontSprite
  index = textCmds(commands, index, maxCommands, kind, cint(x), cint(y), text,
                   cint(vanillaScale(kind, scale)), argb)

proc bar(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
         x, y, w, h, segments: int) =
  if w <= 0 or h <= 0:
    return
  index = cint(uiFill(commands, int(index), int(maxCommands), cint(uiPx(x)),
                      cint(uiPx(y)), cint(uiSpan(x, x + w)),
                      cint(uiSpan(y, y + h)), BarBack))
  for i in 0 ..< max(0, min(segments, PerfectionBarSegments)):
    let x0 = x + (i * w) div PerfectionBarSegments
    let x1 = x + ((i + 1) * w) div PerfectionBarSegments
    if x1 - x0 > 1:
      index = cint(uiFill(commands, int(index), int(maxCommands),
                          cint(uiPx(x0 + 1)), cint(uiPx(y)),
                          cint(uiSpan(x0 + 1, x1)), cint(uiSpan(y, y + h)),
                          BarFill))

proc drawCandle(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                x, y, scale: int) =
  ## One lit spirit candle: a glow, a wax body and a flame. `y` is the base of
  ## the wax, so the flame sits above it.
  let w = max(3, 4 * scale)
  let h = max(6, 8 * scale)
  index = cint(uiBlend(commands, int(index), int(maxCommands),
                      cint(uiPx(x - w div 2)), cint(uiPx(y - h - w)),
                      cint(uiSpan(x - w div 2, x + w div 2 + w)),
                      cint(uiSpan(y - h - w, y)),
                      CandleGlow))
  index = cint(uiFill(commands, int(index), int(maxCommands),
                      cint(uiPx(x - w div 2)), cint(uiPx(y - h)),
                      cint(uiSpan(x - w div 2, x + w div 2)),
                      cint(uiSpan(y - h, y)), CandleWax))
  index = cint(uiFill(commands, int(index), int(maxCommands),
                      cint(uiPx(x - w div 4)), cint(uiPx(y - h - w div 2)),
                      cint(uiSpan(x - w div 4, x + w div 4)),
                      cint(uiSpan(y - h - w div 2, y - h)), CandleFlame))

proc drawPerfectionPanel*(commands: ptr RhiCmd, count, maxCommands: cint,
                          x, y, w, h: int, data: MenuData,
                          cursor = 0): cint =
  ## Draws the tracker inside the page body rect (720p UI space). Returns the
  ## new command count; every emission is bounded by maxCommands.
  result = count
  let small = vanillaScale(fontSmall, 1)
  let heading = vanillaScale(fontSprite, 2)
  label(commands, result, maxCommands, x, y, "Perfection", 2, Ink)
  let pct = percentText(data.perfectionPercent)
  let pctW = textUi(fontSprite, pct, heading)
  label(commands, result, maxCommands, x + w - pctW, y,
        pct, 2, if data.perfectionPercent >= 1.0: GoodInk else: Ink)

  bar(commands, result, maxCommands, x, y + 34, w, 8,
      perfectionBarSegments(data.perfectionPercent))

  # Column-major requirement rows, two columns visible. The layout is shared
  # with the input handler (ui/perfection_ui) so the highlighted row is always
  # on screen; when the rows overflow the window follows the cursor.
  let colW = max(80, (w - 16) div 2)
  let rowH = 30
  let rowsTop = y + PerfectionRowsTop
  let rows = data.perfectionRows
  let layout = perfectionLayout(rows.len, h)
  let visible = layout.perColumn * 2
  let focus = clampPerfectionCursor(cursor, rows.len)
  let first =
    if rows.len <= visible: 0
    else: max(0, min(focus - visible + 1, rows.len - visible))
  for i in first ..< min(rows.len, first + visible):
    let entry = rows[i]
    let cell = perfectionCell(i - first, layout.perColumn)
    let rx = x + cell.column * (colW + 16)
    let ry = rowsTop + cell.row * PerfectionRowPitch
    result = cint(uiBlend(commands, int(result), int(maxCommands),
                          cint(uiPx(rx)), cint(uiPx(ry)),
                          cint(uiSpan(rx, rx + colW)),
                          cint(uiSpan(ry, ry + rowH)),
                          if i == focus: FocusBlend else: RowBlend))
    label(commands, result, maxCommands, rx + 6, ry + 1,
          (if entry.got: "[x] " else: "[ ] ") &
          fit(fontSmall, entry.name, colW div 2, small), 1,
          if entry.got: GoodInk else: Ink)
    label(commands, result, maxCommands, rx + colW div 2,
          ry + 1, fit(fontSmall, entry.detail, colW div 2 - 8, small), 1,
          DimInk)

  # Full text of the focused row: the two columns truncate long names, so the
  # selected requirement is repeated unclipped above the shrine.
  if rows.len > 0 and h >= 400:
    let entry = rows[focus]
    label(commands, result, maxCommands, x, y + 344,
          fit(fontSmall, (if entry.got: "[x] " else: "[ ] ") & entry.name &
              ": " & entry.detail, w, small), 1,
          if entry.got: GoodInk else: Ink)

  # Grandpa shrine: candles on an arc plus the raw score.
  let gy = y + h - 92
  result = cint(uiFill(commands, int(result), int(maxCommands), cint(uiPx(x)),
                       cint(uiPx(gy)), cint(uiSpan(x, x + w)),
                       cint(uiSpan(gy, gy + 1)), BarBack))
  label(commands, result, maxCommands, x, gy + 8, "Grandpa's shrine", 2, Ink)
  let candles = grandpaCandlePositions(data.grandpaCandles, spacing = 26,
                                      height = 22)
  var cx = x + 10
  for candle in candles:
    drawCandle(commands, result, maxCommands, cx + candle.x, gy + 44 + candle.y,
               scale = 1)
  if candles.len == 0:
    label(commands, result, maxCommands, cx, gy + 40, "no candles", 1, DimInk)
  label(commands, result, maxCommands, x + 140, gy + 12,
        grandpaSummary(data.grandpaScore, data.grandpaCandles,
                       data.grandpaMaxScore), 1, DimInk)
  label(commands, result, maxCommands, x + 140, gy + 34,
        grandpaRank(data.grandpaCandles), 1, GoodInk)
