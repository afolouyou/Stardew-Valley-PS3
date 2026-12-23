## HUD command building, extracted verbatim from ps3_main (refactor stage 2).
##
## The HUD is pure presentation: it reads one snapshot of world/clock/audio
## values and appends rsx2d commands in the same order the old ps3_main procs
## did. Keeping it in render/ lets the host suite exercise the command list
## without the PS3 entry point, and keeps ps3_main to wiring.
##
## Nothing here mutates the world. The only cross-frame state is the vanilla
## clock cache (DayTimeMoneyBox), whose keys and rebuilt command list live in
## HudClockCache and are passed in by the caller.

import std/unicode
import bones_rhi
import text
import ../ui/[hud, stamina_hud, ui_scale]
import ./tracker_view
import ./[font, scene, ui_metrics, uv]

const
  ## Clock text shadow offset in 720p UI units. Utility.drawTextWithShadow
  ## (Utility.cs:5341-5345) uses (-3, +3) for the dialogue font the clock
  ## draws with; the pre-UI-space layout had the sign flipped.
  ClockShadowDx = -3
  ClockShadowDy = 3

type
  HudViewState* = object
    ## Every input the HUD reads from the live game, flattened so the module
    ## never touches ps3_main globals. Percentages are pre-rounded by the
    ## caller from the audio backend.
    screenWidth*, screenHeight*: int
    cursorsSlot*: int
    cursorsTexW*, cursorsTexH*: int
    timeOfDay*: int
    day*: int
    season*: int
    money*: int
    stamina*, maxStamina*: int
    health*, maxHealth*: int
    inMine*: bool
    ## Tracker profession (id 17): off-screen forage/pan-point tiles to point
    ## at, plus the world camera the HUD is drawn over.
    trackerTargets*: seq[tuple[x, y: int]]
    cameraX*, cameraY*: int
    raining*: bool
    ## Remaining updateWeatherIcon inputs (Game1.cs:9068-9099). Kept separate
    ## from `raining` so the clock can show snow, debris, a wedding, a festival
    ## or green rain exactly like vanilla instead of collapsing to rain/sun.
    snowing*, lightning*, debris*: bool
    greenRain*, wedding*, festival*: bool
    timePassing*: bool
    machinePrompt*: string
    machineNoticeTicks*: int
    volumeHudTicks*: int
    volumeMasterPercent*, volumeMusicPercent*, volumeSfxPercent*: int

  HudClockCache* = object
    ## DayTimeMoneyBox command cache. Rebuilt only when a key changes and
    ## replayed verbatim otherwise, exactly like the old ps3_main globals.
    commands*: seq[RhiCmd]
    length*: int
    valid*: bool
    keyTime*, keyDay*, keyMoney*, keySeason*: int
    keyRaining*, keyPassing*: bool
    keySnowing*, keyLightning*, keyDebris*: bool
    keyGreenRain*, keyWedding*, keyFestival*: bool

proc emitSceneQuad*(commands: ptr RhiCmd, index: int, quad: SceneQuad) =
  ## Encode one scene quad as an rsx2d command. Shared by the world pass, the
  ## GameMenu sprites and the HUD; the encoding is unchanged from ps3_main.
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var command = table[index]
  command.x = int32(quad.dstX)
  command.y = int32(quad.dstY)
  command.w = int32(quad.dstW)
  command.h = int32(quad.dstH)
  command.u0 = 0
  command.v0 = 0
  command.u1 = int32(RhiUvScale)
  command.v1 = int32(RhiUvScale)
  case quad.kind
  of quadFill:
    command.kind = RhiKindFillRect
    command.color = quad.color and 0x00FFFFFF'u32
  of quadBlend:
    command.kind = RhiKindBlendRect
    command.color = quad.color
  of quadSprite:
    command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, quad.slot)
    command.color = (uint32(quad.alpha) shl 24) or
      (quad.color and 0x00FFFFFF'u32)
    # Point sampling must not touch the neighbouring atlas cell. render/uv maps
    # both ends to texel centers, instead of the old lower bound that truncated
    # below the cell and picked the previous row/column at the first pixel.
    let mapped = spriteUv(quad.srcX, quad.srcY, quad.srcW, quad.srcH,
                          quad.texW, quad.texH, RhiUvScale, quad.flipX)
    command.u0 = mapped.u0
    command.v0 = mapped.v0
    command.u1 = mapped.u1
    command.v1 = mapped.v1
  table[index] = command

proc textWidthUi(kind: FontKind, s: string, scale: int): int =
  ## Text width in 720p UI space. textWidth() returns the width already snapped
  ## to the screen, which must never be mixed with a UI-space origin.
  rhiTextWidth(fontOf(kind), s, scale, 1, 1)

proc textHeightUi(kind: FontKind, s: string, scale: int): int =
  ## Tallest glyph box in 720p UI space (textHeight's yOffset cancels before
  ## the snap, leaving glyph height * scale).
  if scale <= 0:
    return 0
  let f = fontOf(kind)
  for rune in s.runes:
    let i = f.rhiGlyphIndex(int32(rune))
    if i >= 0:
      result = max(result, int(f.glyphs[i].h) * scale)

proc emitCursorSprite(commands: ptr RhiCmd, index: var cint,
                       maxCommands: cint, slot, texW, texH: int,
                       dstX, dstY: int, src: SrcRect,
                       color: uint32, alpha: uint8) =
  ## Emit one Cursors-atlas sprite at 4x (the DayTimeMoneyBox scale) into the
  ## command buffer. Reuses emitSceneQuad's texel-center UV mapping so the point
  ## sampler cannot bleed into the neighbouring cell.
  if index >= maxCommands:
    return
  let zoom = uiZoom(ClockScale)
  emitSceneQuad(commands, int(index), SceneQuad(
    kind: quadSprite, slot: slot,
    dstX: dstX, dstY: dstY,
    dstW: src.w * zoom, dstH: src.h * zoom,
    srcX: src.x, srcY: src.y, srcW: src.w, srcH: src.h,
    texW: texW, texH: texH, color: color, alpha: alpha))
  inc index

proc emitClockHud(commands: ptr RhiCmd, maxCommands: cint,
                  state: HudViewState): cint =
  ## Build the static clock/money command list starting at index 0. Both the
  ## per-frame cache and its rebuild feed this. Mirrors DayTimeMoneyBox.cs
  ## (337-518): face, date, season/weather icons, time and the money dial. The
  ## rotating clock hand needs quad rotation the renderer does not support yet,
  ## so it is omitted for now.
  result = 0
  let texW = state.cursorsTexW
  let texH = state.cursorsTexH
  if texW <= 0 or texH <= 0:
    return
  # Atlas sprites are placed at device coordinates; text is laid out in 720p
  # UI space because textCmds maps it through ui_scale itself.
  let (clockX, clockY) = clockOrigin(state.screenWidth)
  let (clockUiX, clockUiY) = clockOriginUi(state.screenWidth)
  # Clock face (DayTimeMoneyBox.cs:360, 4x).
  emitCursorSprite(commands, result, maxCommands, state.cursorsSlot, texW, texH,
                   clockX, clockY, ClockFaceSrc, 0xFFFFFF'u32, 255)

  # Date text, centred on the face anchors (DayTimeMoneyBox.cs:337-390).
  # Vanilla measures and draws it with Game1.dialogueFont at scale 1 (only
  # Korean uses smallFont), which is fontSprite here.
  let clockSize = vanillaScale(fontSprite, 2)
  let dateText = formatDate(state.day)
  let dateW = textWidthUi(fontSprite, dateText, clockSize)
  let dateH = textHeightUi(fontSprite, dateText, clockSize)
  let dateX = clockUiX + int(DateAnchorX) - dateW div 2
  let dateY = clockUiY + int(DateAnchorY) - dateH div 2
  result = textCmds(commands, result, maxCommands, fontSprite,
                    cint(dateX + ClockShadowDx), cint(dateY + ClockShadowDy),
                    dateText, cint(clockSize), TextShadowDarkerColor)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    cint(dateX), cint(dateY), dateText, cint(clockSize),
                    TextColor)

  # Season icon (DayTimeMoneyBox.cs:389) and weather icon (:397).
  emitCursorSprite(commands, result, maxCommands, state.cursorsSlot, texW, texH,
                   clockX + uiPx(212), clockY + uiPx(68),
                   seasonIconSrc(state.season),
                   0xFFFFFF'u32, 255)
  let icon = weatherIcon(WeatherIconState(
    snowing: state.snowing, raining: state.raining, lightning: state.lightning,
    debris: state.debris, greenRain: state.greenRain, wedding: state.wedding,
    festival: state.festival, season: state.season))
  if icon == GreenRainIcon:
    # Vanilla draws green rain from Cursors_1_6 (DayTimeMoneyBox.cs:392-395),
    # which this port does not bind. Reuse the rain cell in LimeGreen so the
    # HUD still distinguishes it; documented approximation, no extra slot.
    emitCursorSprite(commands, result, maxCommands, state.cursorsSlot, texW,
                     texH, clockX + uiPx(116), clockY + uiPx(68),
                     weatherIconSrc(4), 0x32CD32'u32, 255)
  else:
    emitCursorSprite(commands, result, maxCommands, state.cursorsSlot, texW,
                     texH, clockX + uiPx(116), clockY + uiPx(68),
                     weatherIconSrc(icon), 0xFFFFFF'u32, 255)

  # Time text (DayTimeMoneyBox.cs:494-497); dimmed when time is paused.
  # dialogueFont again, same scale as the date.
  let timeText = formatClock(state.timeOfDay)
  let timeW = textWidthUi(fontSprite, timeText, clockSize)
  let timeH = textHeightUi(fontSprite, timeText, clockSize)
  let timeX = clockUiX + int(TimeAnchorX) - timeW div 2
  let timeY = clockUiY + int(TimeAnchorY) - timeH div 2
  let timeColor =
    if state.timeOfDay >= 2400: TimeLateColor
    elif state.timePassing: TextColor
    else: dimmedTextColor(TextColor)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    cint(timeX + ClockShadowDx), cint(timeY + ClockShadowDy),
                    timeText, cint(clockSize), TextShadowDarkerColor)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    cint(timeX), cint(timeY), timeText, cint(clockSize),
                    timeColor)

  # Money box and dial (DayTimeMoneyBox.cs:276-277; MoneyDial.cs:118-140).
  emitCursorSprite(commands, result, maxCommands, state.cursorsSlot, texW, texH,
                   clockX + uiPx(28), clockY + uiPx(172), MoneyBoxSrc,
                   0xFFFFFF'u32, 255)
  # MoneyDial.draw advances the 24 px pitch for EVERY one of the numDigits
  # positions, including the leading zeros it does not paint (MoneyDial.cs:
  # 118-140: `num2 += 24` sits outside the `if (flag)`). moneyDigits returns the
  # painted digits left-packed, so shift them into their real field column or
  # the ones digit drifts left as the amount shrinks.
  let digits = moneyDigits(state.money)
  let fieldOffset = moneyFieldOffset(digits.len)
  for digit in digits:
    emitCursorSprite(commands, result, maxCommands, state.cursorsSlot, texW,
                     texH,
                     clockX + uiPx(68 + fieldOffset + digit.xOffset),
                     clockY + uiPx(196),
                     moneyDigitSrc(digit.digit), 0x800000'u32, 255)

proc emitStaminaBar(commands: ptr RhiCmd, count, maxCommands: cint,
                    state: HudViewState): cint =
  ## Vanilla's vertical stamina gauge pinned to the right edge
  ## (Game1.cs:14501-14528). TitleSafeArea is the whole viewport in this port,
  ## so the origin is (width - 56, height - 240 - (MaxStamina - 270) * 0.625):
  ## 1224,480 at 720p with MaxStamina 270.
  ##
  ## The frame is three Cursors cells drawn at 4x: a 48x64 cap at the top, a
  ## vertically stretched middle, and a cap at the bottom of the gauge. The
  ## fill is 24 px wide starting 12 px in, grows from the bottom with
  ## 0.625 px per stamina point and takes Utility.getRedToGreenLerpColor's
  ## colour; its top 4 px are redrawn 50 units darker. The exhausted marker
  ## sits 44 px above the origin.
  result = count
  let stamina = state.stamina
  let maxStamina = state.maxStamina
  if not staminaVisible(stamina, maxStamina):
    return
  let texW = state.cursorsTexW
  let texH = state.cursorsTexH
  if texW <= 0 or texH <= 0:
    return
  const PixelsPerPoint = 0.625
  let originX = state.screenWidth - uiPx(56)
  let originY = state.screenHeight - uiPx(240) -
                uiPx(int(float(maxStamina - 270) * PixelsPerPoint))
  # Top cap (256,408,12,16) at 4x.
  emitCursorSprite(commands, result, maxCommands, state.cursorsSlot, texW, texH,
                   originX, originY, (x: 256, y: 408, w: 12, h: 16),
                   0xFFFFFF'u32, 255)
  # Middle: same 12 px column stretched 4x wide down to the bottom cap.
  let middleY = originY + uiPx(64)
  let middleBottom = state.screenHeight - uiPx(64) - uiPx(16)
  let middleH = middleBottom - (middleY - uiPx(8))
  if middleH > 0 and result < maxCommands:
    emitSceneQuad(commands, int(result), SceneQuad(
      kind: quadSprite, slot: state.cursorsSlot,
      dstX: originX, dstY: middleY, dstW: uiPx(48), dstH: middleH,
      srcX: 256, srcY: 424, srcW: 12, srcH: 16,
      texW: texW, texH: texH, color: 0xFFFFFF'u32, alpha: 255))
    inc result
  # Bottom cap (256,448,12,16) at 4x.
  emitCursorSprite(commands, result, maxCommands, state.cursorsSlot, texW, texH,
                   originX,
                   originY + uiPx(224) +
                     uiPx(int(float(maxStamina - 270) * PixelsPerPoint)) -
                     uiPx(64),
                   (x: 256, y: 448, w: 12, h: 16), 0xFFFFFF'u32, 255)
  # Fill from the bottom, then the darker 4 px top edge.
  let shown = max(0, stamina)
  let fillY = originY + uiPx(48) + uiPx(int(float(maxStamina) * PixelsPerPoint)) -
              uiPx(int(float(shown) * PixelsPerPoint))
  let fillH = uiPx(int(float(stamina) * PixelsPerPoint) - 1)
  if fillH > 0:
    let rgb = staminaColor(staminaFraction(stamina, maxStamina))
    let fill = 0xFF000000'u32 or (uint32(rgb.r) shl 16) or
               (uint32(rgb.g) shl 8) or uint32(rgb.b)
    result = cint(uiBlend(commands, int(result), int(maxCommands),
                          cint(originX + uiPx(12)), cint(fillY), cint(uiPx(24)),
                          cint(fillH), fill))
    let darker = 0xFF000000'u32 or (uint32(max(0, rgb.r - 50)) shl 16) or
                 (uint32(max(0, rgb.g - 50)) shl 8) or uint32(rgb.b)
    result = cint(uiBlend(commands, int(result), int(maxCommands),
                          cint(originX + uiPx(12)), cint(fillY), cint(uiPx(24)),
                          cint(uiPx(4)), darker))
  # Exhausted marker (191,406,12,11) 4x, 44 px above the gauge.
  if staminaExhausted(stamina):
    emitCursorSprite(commands, result, maxCommands, state.cursorsSlot, texW,
                     texH, originX, originY - uiPx(44),
                     (x: 191, y: 406, w: 12, h: 11), 0xFFFFFF'u32, 255)

proc emitMachinePrompt(commands: ptr RhiCmd, count,
                       maxCommands: cint, state: HudViewState): cint =
  ## Contextual machine line from the pure ux_machine flow. Drawn above the
  ## transient notice and the stamina bar; a confirmation/refusal uses the same
  ## line the flow returned, so the prompt can never disagree with the machine
  ## state the action will probe.
  result = count
  if state.machinePrompt.len == 0:
    return
  # Layout entirely in the 720p UI space: textCmds maps it once with uiPx.
  # Mixing the real screen size into x/y put the box at screen coordinates and
  # the text at uiPx(screen coordinates) - at 1080p the text left the box and
  # the bottom of the screen.
  let uiW = uiScreenWidth(state.screenWidth)
  let uiH = uiScreenHeight(state.screenHeight)
  var scale = vanillaScale(fontSprite, 2)
  var width = textWidth(fontSprite, state.machinePrompt, scale)
  if width > uiW - 48:
    scale = vanillaScale(fontSprite, 1)
    width = textWidth(fontSprite, state.machinePrompt, scale)
  let x = (uiW - width) div 2
  let y = max(MachinePromptMinY, uiH - MachinePromptBottomOffset)
  let color =
    if state.machineNoticeTicks > 0: 0xFFFF8080'u32
    else: 0xFFFFFFC0'u32
  result = cint(uiBlend(commands,int(result),int(maxCommands),
                   cint(uiPx(x - MachinePromptPadX)),
                   cint(uiPx(y - MachinePromptPadY)),
                   cint(uiPx(width + 2 * MachinePromptPadX)),
                   cint(uiPx(lineHeight(fontSprite, scale) +
                              MachinePromptPadY)),
                   0xB0202010'u32))
  result = textCmds(commands, result, maxCommands, fontSprite,
                    cint(x + 1), cint(y + 1), state.machinePrompt,
                    cint(scale), 0xC0000000'u32)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    cint(x), cint(y), state.machinePrompt, cint(scale), color)

proc drawHud*(commands: ptr RhiCmd, count, maxCommands: cint,
              state: HudViewState, cache: var HudClockCache): cint =
  result = count
  # One atlas slot is shared by every font, so bind SmallFont for this pass
  # even when the clock cache below is replayed instead of rebuilt.
  discard beginText(fontSmall)
  # Rebuild the cached clock only when one of its inputs changes, then replay
  # the cached commands. This removes the per-frame string building and
  # per-glyph blend emission from the hot path (the clock only visibly changes
  # on ten-minute ticks, day rollovers, purchases and season changes).
  let passing = state.timePassing
  let raining = state.raining
  let season = state.season
  if not cache.valid or
     cache.keyTime != state.timeOfDay or
     cache.keyDay != state.day or
     cache.keyMoney != state.money or
     cache.keySeason != season or
     cache.keyRaining != raining or
     cache.keyPassing != passing or
     cache.keySnowing != state.snowing or
     cache.keyLightning != state.lightning or
     cache.keyDebris != state.debris or
     cache.keyGreenRain != state.greenRain or
     cache.keyWedding != state.wedding or
     cache.keyFestival != state.festival:
    if cache.commands.len < int(maxCommands):
      cache.commands.setLen(int(maxCommands))
    if cache.commands.len > 0:
      cache.length = int(emitClockHud(
        cast[ptr RhiCmd](addr cache.commands[0]), cint(cache.commands.len),
        state))
    cache.keyTime = state.timeOfDay
    cache.keyDay = state.day
    cache.keyMoney = state.money
    cache.keySeason = season
    cache.keyRaining = raining
    cache.keyPassing = passing
    cache.keySnowing = state.snowing
    cache.keyLightning = state.lightning
    cache.keyDebris = state.debris
    cache.keyGreenRain = state.greenRain
    cache.keyWedding = state.wedding
    cache.keyFestival = state.festival
    cache.valid = true
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  for i in 0 ..< cache.length:
    if result >= maxCommands:
      break
    table[int(result)] = cache.commands[i]
    inc result

  if (state.inMine or state.health < state.maxHealth) and state.maxHealth > 0:
    # Vanilla's health bar sits at the right edge above the hotbar and is shown
    # in MineShaft, Woods, SlimeHutch, VolcanoDungeon or whenever the player is
    # hurt (Game1.cs:14534-14556). Only MineShaft and the hurt case can be
    # expressed from this snapshot. The frame is the same three Cursors cells
    # the stamina gauge uses (top cap 268,408, stretched middle 268,424 and
    # bottom cap 268,448, all at 4x).
    # Lay the gauge out in 720p UI space and map each edge once: mixing the
    # real screen size into the fill was fine, but the numeric readout goes
    # through textCmds, which maps its origin again (invisible at 1080p).
    let uiW = uiScreenWidth(state.screenWidth)
    let uiH = uiScreenHeight(state.screenHeight)
    let barH = 168 + (state.maxHealth - 100)
    # Game1.cs:14534-14556 draws the health gauge from the stamina origin
    # pushed 56 px left: stamina is at (right - 56), health at (right - 112).
    # Its fill is 24 px wide, 12 px in from the frame, starting 48 px below the
    # frame top. The old W-72 origin overlapped the stamina gauge and the fill
    # sat at +4 with no 48 px header, so it slid up over the top cap.
    let barW = 24
    let frameW = 48
    let barX = uiW - 112
    let barY = uiH - (224 + 16 + max(0, state.maxHealth - 100))
    let healthTexW = state.cursorsTexW
    let healthTexH = state.cursorsTexH
    if healthTexW > 0 and healthTexH > 0:
      # Top cap.
      emitCursorSprite(commands, result, maxCommands, state.cursorsSlot,
                       healthTexW, healthTexH, uiPx(barX), uiPx(barY),
                       (x: 268, y: 408, w: 12, h: 16), 0xFFFFFF'u32, 255)
      # Stretched middle column between the caps.
      let midY = uiPx(barY) + uiPx(64)
      let midH = uiPx(barH) - uiPx(128)
      if midH > 0 and result < maxCommands:
        emitSceneQuad(commands, int(result), SceneQuad(
          kind: quadSprite, slot: state.cursorsSlot,
          dstX: uiPx(barX), dstY: midY, dstW: uiPx(frameW), dstH: midH,
          srcX: 268, srcY: 424, srcW: 12, srcH: 16,
          texW: healthTexW, texH: healthTexH, color: 0xFFFFFF'u32, alpha: 255))
        inc result
      # Bottom cap.
      emitCursorSprite(commands, result, maxCommands, state.cursorsSlot,
                       healthTexW, healthTexH, uiPx(barX),
                       uiPx(barY) + uiPx(barH) - uiPx(64),
                       (x: 268, y: 448, w: 12, h: 16), 0xFFFFFF'u32, 255)
    else:
      result = cint(uiBlend(commands, int(result), int(maxCommands),
                           cint(uiPx(barX)), cint(uiPx(barY)),
                           cint(uiPx(frameW)), cint(uiPx(barH)),
                           0x80202020'u32))
    let fraction = min(1.0, max(0.0,
      float(state.health) / float(state.maxHealth)))
    let fillH = int(float(barH) * fraction)
    let color = if fraction < 0.25: 0xFF6060D0'u32 else: 0xFF30C030'u32
    if fillH > 0:
      result = cint(uiBlend(commands, int(result), int(maxCommands),
                           cint(uiPx(barX + 12)),
                           cint(uiPx(barY + 48 + barH - fillH)),
                           cint(uiPx(barW)), cint(uiPx(fillH)), color))
    # Numeric readout left of the gauge so combat damage is legible without a
    # monster HP bar (vanilla has none). The colour follows the same low-health
    # threshold as the fill.
    let hpText = $state.health & "/" & $state.maxHealth
    let hpSize = vanillaScale(fontSmall, 1)
    let hpWidth = textWidthUi(fontSmall, hpText, hpSize)
    let hpLineH = fontLineHeight(fontSmall) * hpSize
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(barX - hpWidth - 8),
                      cint(barY + barH div 2 - hpLineH div 2),
                      hpText, cint(hpSize),
                      (if fraction < 0.25: 0xFFFF6060'u32 else: 0xFFFFFFFF'u32))

  if state.volumeHudTicks > 0:
    let master = state.volumeMasterPercent
    let music = state.volumeMusicPercent
    let sfx = state.volumeSfxPercent
    # The panel height follows the line boxes now that the vanilla fonts are
    # taller than the baked 15x14 cell: three value lines plus one hint line.
    let valueSize = vanillaScale(fontSprite, 2)
    let hintSize = vanillaScale(fontSmall, 1)
    let valueH = lineHeight(fontSprite, valueSize)
    let hintH = lineHeight(fontSmall, hintSize)
    # One space: the panel and the lines are laid out in 720p and mapped by
    # uiPx once. Starting lineY at uiPx(VolumeTextY) and then adding unscaled
    # line heights made textCmds scale an already-scaled origin at 1080p.
    let panelH = valueH * 3 + hintH + VolumePanelPad
    result = cint(uiBlend(commands,int(result),int(maxCommands),
                   cint(uiPx(VolumePanelX)), cint(uiPx(VolumePanelY)),
                   cint(uiPx(VolumePanelW)),
                   cint(uiPx(panelH)), 0xC0202010'u32))
    var lineY = VolumeTextY
    result = textCmds(commands, result, maxCommands, fontSprite,
                      cint(VolumeTextX),
                      cint(lineY), "Master  " & $master & "%",
                      cint(valueSize), 0xFFFFFFFF'u32)
    lineY += valueH
    result = textCmds(commands, result, maxCommands, fontSprite,
                      cint(VolumeTextX),
                      cint(lineY), "Music   " & $music & "%",
                      cint(valueSize), 0xFFFFE0A0'u32)
    lineY += valueH
    result = textCmds(commands, result, maxCommands, fontSprite,
                      cint(VolumeTextX),
                      cint(lineY), "SFX     " & $sfx & "%",
                      cint(valueSize), 0xFFA0E0FF'u32)
    lineY += valueH + VolumeHintGap
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(VolumeTextX),
                      cint(lineY), "Select/L2 + arrows, X/V",
                      cint(hintSize), 0xFFC0C0C0'u32)

  result = emitStaminaBar(commands, result, maxCommands, state)
  result = emitMachinePrompt(commands, result, maxCommands, state)
  # Tracker edge arrows (Game1.cs:14569-14645), drawn over the world HUD.
  if state.trackerTargets.len > 0:
    let uiW = uiScreenWidth(state.screenWidth)
    let uiH = uiScreenHeight(state.screenHeight)
    let camX = state.cameraX
    let camY = state.cameraY
    for arrow in trackerArrows(state.trackerTargets, camX, camY, uiW, uiH):
      for step in trackerTriangle(arrow):
        result = cint(uiFill(commands, int(result), int(maxCommands),
                             cint(uiPx(step.x)), cint(uiPx(step.y)),
                             cint(uiSpan(step.x, step.x + step.w)),
                             cint(uiSpan(step.y, step.y + step.h)),
                             0xFFFFFFFF'u32))

proc drawNotice*(commands: ptr RhiCmd, count, maxCommands: cint,
                 status, worldNotice: string,
                 screenWidth, screenHeight: int): cint =
  ## Transient status/world notice. Drawn by sdvFrame *after* the shop/craft/
  ## dialogue/sleep/shipping panels so an error ("Not enough gold", "Inventory
  ## full", craft failures) is not buried behind their opaque chrome; the fade
  ## still draws last. Text and lifetime are unchanged from the old drawHud
  ## block.
  result = count
  let notice =
    if status.len > 0: status
    elif worldNotice.len > 0: worldNotice
    else: ""
  if notice.len == 0:
    return
  # Same single-space rule as the machine prompt: lay the notice out in the
  # 720p UI space and map it once. Deriving the origin from the real screen
  # while the glyphs were mapped again by textCmds left the box empty at 1080p.
  let uiW = uiScreenWidth(screenWidth)
  let uiH = uiScreenHeight(screenHeight)
  let size = vanillaScale(fontSprite, 2)
  let width = textWidth(fontSprite, notice, size)
  let lineH = lineHeight(fontSprite, size)
  let boxY = uiH - NoticeBottomOffset
  result = cint(uiBlend(commands,int(result),int(maxCommands),
                   cint(uiPx((uiW - width) div 2 - NoticePadX)),
                   cint(uiPx(boxY)),
                   cint(uiPx(width + 2 * NoticePadX)),
                   cint(uiPx(lineH + 2 * NoticePadY)), 0xB0202010'u32))
  result = textCmds(commands, result, maxCommands, fontSprite,
                    cint((uiW - width) div 2), cint(boxY + NoticePadY),
                    notice, cint(size), 0xFFFFFFC0'u32)
