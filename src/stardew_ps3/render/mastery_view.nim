## Drawing for the MasteryTrackerMenu panel.
##
## Text-only on purpose: the vanilla reward icons live on five different
## sheets (weapons, tools, Objects_2, big craftables, Cursors_1_6), so an icon
## pass would need several extra texture slots for a screen that already reads
## fine with names. The panel reuses the museum/quest chrome and the shared
## font atlas, so it adds no texture binding and stays well under the command
## budget (one fill per row plus the text glyphs).
##
## Layout is authored in 720p UI space. Rects go through uiPx/uiSpan, text
## origins stay raw so rhiTextFont applies the single UI scale.

import bones_rhi

import ../sim/mastery
import ../ui/[mastery_ui, ui_scale]
import ./[font, uv]

type
  MasteryView* = object
    screenWidth*, screenHeight*: int
    page*: MasteryPage
    track*: MasterySkill
    cursor*: int
    exp*, levelsSpent*, available*, currentLevel*: int
    claimed*: set[MasterySkill]
    notice*: string
    ## Milliseconds into the claim animation, -1 when not animating
    ## (MasteryTrackerMenu.cs:280-309; ui/mastery_ui owns the timeline).
    claimElapsedMs*: int
    ## LooseSprites/Cursors (slot 9): the spirit-candle cell. width 0 = unbound.
    cursorsSlot*, cursorsWidth*, cursorsHeight*: int
    ## LooseSprites/Cursors_1_6: hat, plaques and reward icon. width 0 means
    ## the sheet is not bound and the view keeps the procedural fallback.
    sheetSlot*, sheetWidth*, sheetHeight*: int

const
  ## Vanilla draws the shrine at 4x; the panel is a miniature, so one game
  ## pixel becomes two UI pixels.
  ShrineScale = 2
  ShrineOriginX = 50   ## leftmost plaque/candle x in game pixels
  ShrineOriginY = 50

proc emitMasterySprite(commands: ptr RhiCmd, index: cint, maxCommands: cint,
                       slot, sheetWidth, sheetHeight: int,
                       srcX, srcY, srcW, srcH, dx, dy, dw, dh: int): cint =
  ## One textured quad from a 1.6 sheet, same encoding as
  ## menu_view.emitMenuSprite. The index only advances on a written command.
  result = index
  if index >= maxCommands or dw <= 0 or dh <= 0:
    return
  if slot < 0 or sheetWidth <= 0 or sheetHeight <= 0:
    return
  let mapped = spriteUv(srcX, srcY, srcW, srcH, sheetWidth, sheetHeight,
                        RhiUvScale)
  if mapped.u1 <= mapped.u0 or mapped.v1 <= mapped.v0:
    return
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var command = table[int(index)]
  command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, slot)
  command.x = int32(dx)
  command.y = int32(dy)
  command.w = int32(dw)
  command.h = int32(dh)
  command.u0 = mapped.u0
  command.v0 = mapped.v0
  command.u1 = mapped.u1
  command.v1 = mapped.v1
  command.color = 0xFFFFFFFF'u32
  table[int(index)] = command
  inc result

const
  PanelWidth = 900
  PanelHeight = 560
  RowPitch = 62
  RowHeight = 56
  TextColor = 0xFFFFE0A0'u32
  DimText = 0xFFB0A898'u32
  GoodText = 0xFF80E080'u32
  RowBlend = 0x30FFFFFF'u32
  FocusBlend = 0x70E0C060'u32
  BarBack = 0x60202020'u32
  BarFill = 0xFF3CB450'u32

proc fit(kind: FontKind, text: string, maxWidthUi, scale: int): string =
  ## Trims to the panel width. textWidth is in screen pixels, so the UI-space
  ## budget is mapped through uiPx first.
  if maxWidthUi <= 0 or text.len == 0:
    return ""
  if textWidth(kind, text, scale) <= uiPx(maxWidthUi):
    return text
  var shortened = text
  while shortened.len > 1 and
      textWidth(kind, shortened & "..", scale) > uiPx(maxWidthUi):
    shortened.setLen(shortened.len - 1)
  shortened & ".."

proc drawMasteryPanel*(commands: ptr RhiCmd, count, maxCommands: cint,
                       view: MasteryView): cint =
  result = count
  let screenW = uiScreenWidth(view.screenWidth)
  let screenH = uiScreenHeight(view.screenHeight)
  let px = max(0, (screenW - PanelWidth) div 2)
  let py = max(0, (screenH - PanelHeight) div 2)

  result = cint(uiBlend(commands, int(result), int(maxCommands), cint(uiPx(px)),
                        cint(uiPx(py)), cint(uiSpan(px, px + PanelWidth)),
                        cint(uiSpan(py, py + PanelHeight)), 0xE0201810'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), cint(uiPx(px)),
                       cint(uiPx(py)), cint(uiSpan(px, px + PanelWidth)),
                       cint(uiSpan(py, py + 4)), 0xFFC8A060'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), cint(uiPx(px)),
                       cint(uiPx(py + PanelHeight - 4)),
                       cint(uiSpan(px, px + PanelWidth)),
                       cint(uiSpan(py + PanelHeight - 4, py + PanelHeight)),
                       0xFFC8A060'u32))

  discard beginText(fontSprite)
  let titleSize = vanillaScale(fontSprite, 2)
  let headingSize = vanillaScale(fontSprite, 1)
  let smallSize = vanillaScale(fontSmall, 1)
  let left = px + 32
  let right = px + PanelWidth - 32
  let innerW = PanelWidth - 64

  let title =
    if view.page == mpOverview: "Mastery"
    else: masterySkillName(view.track) & " Mastery"
  result = textCmds(commands, result, maxCommands, fontSprite, cint(left),
                    cint(py + 18), title, cint(titleSize), TextColor)

  let progress = masteryProgress(view.exp)
  let barText =
    if view.currentLevel >= MasteryMaxLevel: "MAX"
    else: $progress.intoLevel & "/" & $progress.span
  result = textCmds(commands, result, maxCommands, fontSmall, cint(left),
                    cint(py + 58),
                    "Level " & $view.currentLevel & "/" & $MasteryMaxLevel &
                    "   spent " & $view.levelsSpent &
                    "   available " & $view.available &
                    "   " & barText,
                    cint(smallSize), DimText)

  let barY = py + 86
  result = cint(uiFill(commands, int(result), int(maxCommands),
                       cint(uiPx(left)), cint(uiPx(barY)),
                       cint(uiSpan(left, right)), cint(uiSpan(barY, barY + 10)),
                       BarBack))
  let filled = int(float64(innerW) * progress.ratio)
  if filled > 0:
    result = cint(uiFill(commands, int(result), int(maxCommands),
                         cint(uiPx(left)), cint(uiPx(barY)),
                         cint(uiSpan(left, left + filled)),
                         cint(uiSpan(barY, barY + 10)), BarFill))

  var y = py + 118
  if view.page == mpOverview:
    for skill in MasterySkill:
      let focused = skill == view.track
      result = cint(uiBlend(commands, int(result), int(maxCommands),
                            cint(uiPx(left)), cint(uiPx(y)),
                            cint(uiSpan(left, right)),
                            cint(uiSpan(y, y + RowHeight)),
                            if focused: FocusBlend else: RowBlend))
      let claimed = skill in view.claimed
      let claimable = view.available > 0 and not claimed
      let marker = if claimed: "[x] " else: "[ ] "
      result = textCmds(commands, result, maxCommands, fontSprite,
                        cint(left + 12), cint(y + 4),
                        (if focused: "> " else: "  ") & marker &
                        masterySkillName(skill), cint(headingSize),
                        if focused: TextColor else: DimText)
      let rewardNames =
        if claimable: "CLAIM AVAILABLE"
        elif claimed: "claimed"
        else: $masteryRewards(skill).len & " rewards"
      result = textCmds(commands, result, maxCommands, fontSmall,
                        cint(left + 320), cint(y + 12),
                        rewardNames, cint(smallSize),
                        if claimable: GoodText else: DimText)
      y += RowPitch
    result = textCmds(commands, result, maxCommands, fontSmall, cint(left),
                      cint(py + PanelHeight - 36),
                      "Left/Right: track   Cross: open   Circle: leave",
                      cint(smallSize), DimText)
  else:
    let rewards = masteryRewards(view.track)
    let claimed = view.track in view.claimed
    for i, reward in rewards:
      let focused = i == view.cursor
      result = cint(uiBlend(commands, int(result), int(maxCommands),
                            cint(uiPx(left)), cint(uiPx(y)),
                            cint(uiSpan(left, right)),
                            cint(uiSpan(y, y + RowHeight)),
                            if focused: FocusBlend else: RowBlend))
      let tag =
        case reward.kind
        of mrItem: "item"
        of mrCraftingRecipe: "recipe"
        of mrPerk: "perk"
      result = textCmds(commands, result, maxCommands, fontSprite,
                        cint(left + 12), cint(y + 2),
                        (if focused: "> " else: "  ") & reward.name,
                        cint(headingSize), TextColor)
      result = textCmds(commands, result, maxCommands, fontSmall,
                        cint(left + 12), cint(y + 34),
                        fit(fontSmall, tag & ": " & reward.description,
                            innerW - 24, smallSize),
                        cint(smallSize), DimText)
      if reward.kind == mrPerk:
        # The third row is the mastery perk itself; vanilla draws its icon
        # from Cursors_1_6 (MasteryTrackerMenu.cs:52-144).
        result = emitMasterySprite(commands, result, maxCommands,
          view.sheetSlot, view.sheetWidth, view.sheetHeight,
          MasteryRewardIconSrc.x, MasteryRewardIconSrc.y,
          MasteryRewardIconSrc.w, MasteryRewardIconSrc.h,
          uiPx(right - 40), uiPx(y + 12), uiPx(34), uiPx(32))
      y += RowPitch
    let claimLine =
      if claimed: "This track is already claimed."
      elif view.available > 0: "Cross: claim this track"
      else: "No mastery level available to spend."
    result = textCmds(commands, result, maxCommands, fontSprite, cint(left),
                      cint(y + 6), claimLine, cint(headingSize),
                      if not claimed and view.available > 0: GoodText
                      else: DimText)
    result = textCmds(commands, result, maxCommands, fontSmall, cint(left),
                      cint(py + PanelHeight - 36),
                      "Up/Down: reward   Cross: claim   Circle: leave",
                      cint(smallSize), DimText)

  if view.notice.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(left), cint(py + PanelHeight - 66),
                      fit(fontSmall, view.notice, innerW, smallSize),
                      cint(smallSize), GoodText)

  # Claim presentation (MasteryTrackerMenu.cs:311-416): one candle per delay,
  # the Grandpa hat after 250 ms, the theme at 2 s and the toast at 4 s. The
  # sprite rects and positions come from ui/mastery_ui; here they are scaled
  # into the panel's bottom-right corner so they never cover the reward rows.
  # The candles are a Cursors cell (slot 9, always bound in the world), the
  # hat and plaques a Cursors_1_6 cell (bound only while the overlay slot is
  # free). Unbound sheets keep the procedural fallback.
  let presentation = masteryPresentation(view.claimed, view.claimElapsedMs)
  if presentation.completed:
    let shrineX = right - 320
    let shrineY = py + PanelHeight - 160
    for sprite in masteryShrineSprites(view.claimed, view.claimElapsedMs):
      let dx = shrineX + (sprite.x - ShrineOriginX) * ShrineScale
      let dy = shrineY + (sprite.y - ShrineOriginY) * ShrineScale
      let dw = sprite.srcW * ShrineScale
      let dh = sprite.srcH * ShrineScale
      let before = result
      case sprite.kind
      of mskCandle:
        result = emitMasterySprite(commands, result, maxCommands,
          view.cursorsSlot, view.cursorsWidth, view.cursorsHeight,
          sprite.srcX, sprite.srcY, sprite.srcW, sprite.srcH,
          uiPx(dx), uiPx(dy), uiPx(dw), uiPx(dh))
      of mskHat, mskPlaque:
        result = emitMasterySprite(commands, result, maxCommands,
          view.sheetSlot, view.sheetWidth, view.sheetHeight,
          sprite.srcX, sprite.srcY, sprite.srcW, sprite.srcH,
          uiPx(dx), uiPx(dy), uiPx(dw), uiPx(dh))
      if result == before and result < maxCommands:
        # Fallback shape keeps the sequence readable without the sheets.
        let color =
          case sprite.kind
          of mskCandle: 0xFFF0A030'u32
          of mskHat: 0xFF8A5A2A'u32
          of mskPlaque: 0xFFC8A060'u32
        result = cint(uiBlend(commands, int(result), int(maxCommands),
                             cint(uiPx(dx)), cint(uiPx(dy)),
                             cint(uiSpan(dx, dx + dw)),
                             cint(uiSpan(dy, dy + dh)), color))
    if presentation.showToast:
      result = textCmds(commands, result, maxCommands, fontSprite,
                        cint(left), cint(py + PanelHeight - 96),
                        "Mastery complete!", cint(headingSize), GoodText)
