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

import ../platform/ps3_api
import ../ui/[hud, stamina_hud]
import ./[scene, uv]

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
    raining*: bool
    timePassing*: bool
    machinePrompt*: string
    machineNoticeTicks*: int
    volumeHudTicks*: int
    volumeMasterPercent*, volumeMusicPercent*, volumeSfxPercent*: int

  HudClockCache* = object
    ## DayTimeMoneyBox command cache. Rebuilt only when a key changes and
    ## replayed verbatim otherwise, exactly like the old ps3_main globals.
    commands*: seq[Rsx2dCmd]
    length*: int
    valid*: bool
    keyTime*, keyDay*, keyMoney*, keySeason*: int
    keyRaining*, keyPassing*: bool

proc emitSceneQuad*(commands: ptr Rsx2dCmd, index: int, quad: SceneQuad) =
  ## Encode one scene quad as an rsx2d command. Shared by the world pass, the
  ## GameMenu sprites and the HUD; the encoding is unchanged from ps3_main.
  let table = cast[ptr UncheckedArray[Rsx2dCmd]](commands)
  var command = table[index]
  command.x = int32(quad.dstX)
  command.y = int32(quad.dstY)
  command.w = int32(quad.dstW)
  command.h = int32(quad.dstH)
  command.u0 = 0
  command.v0 = 0
  command.u1 = int32(Rsx2dUvScale)
  command.v1 = int32(Rsx2dUvScale)
  case quad.kind
  of quadFill:
    command.kind = Rsx2dFillRect
    command.color = quad.color and 0x00FFFFFF'u32
  of quadBlend:
    command.kind = Rsx2dBlendRect
    command.color = quad.color
  of quadSprite:
    command.kind = Rsx2dTexturedQuadAlpha or
      (uint32(quad.slot + 1) shl Rsx2dTextureSlotShift)
    command.color = (uint32(quad.alpha) shl 24) or
      (quad.color and 0x00FFFFFF'u32)
    # Point sampling must not touch the neighbouring atlas cell. render/uv maps
    # both ends to texel centers, instead of the old lower bound that truncated
    # below the cell and picked the previous row/column at the first pixel.
    let mapped = spriteUv(quad.srcX, quad.srcY, quad.srcW, quad.srcH,
                          quad.texW, quad.texH, Rsx2dUvScale, quad.flipX)
    command.u0 = mapped.u0
    command.v0 = mapped.v0
    command.u1 = mapped.u1
    command.v1 = mapped.v1
  table[index] = command

proc emitCursorSprite(commands: ptr Rsx2dCmd, index: var cint,
                       maxCommands: cint, slot, texW, texH: int,
                       dstX, dstY: int, src: SrcRect,
                       color: uint32, alpha: uint8) =
  ## Emit one Cursors-atlas sprite at 4x (the DayTimeMoneyBox scale) into the
  ## command buffer. Reuses emitSceneQuad's texel-center UV mapping so the point
  ## sampler cannot bleed into the neighbouring cell.
  if index >= maxCommands:
    return
  emitSceneQuad(commands, int(index), SceneQuad(
    kind: quadSprite, slot: slot,
    dstX: dstX, dstY: dstY,
    dstW: src.w * ClockScale, dstH: src.h * ClockScale,
    srcX: src.x, srcY: src.y, srcW: src.w, srcH: src.h,
    texW: texW, texH: texH, color: color, alpha: alpha))
  inc index

proc emitClockHud(commands: ptr Rsx2dCmd, maxCommands: cint,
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
  let (clockX, clockY) = clockOrigin(state.screenWidth)
  # Clock face (DayTimeMoneyBox.cs:360, 4x).
  emitCursorSprite(commands, result, maxCommands, state.cursorsSlot, texW, texH,
                   clockX, clockY, ClockFaceSrc, 0xFFFFFF'u32, 255)

  # Date text, centred on the face anchors (DayTimeMoneyBox.cs:389-390).
  let dateText = formatDate(state.day)
  let dateW = uiTextWidth(dateText.cstring, cint(2))
  let dateH = uiTextHeight(cint(2))
  let dateX = clockX + int(DateAnchorX) - int(dateW) div 2
  let dateY = clockY + int(DateAnchorY) - int(dateH) div 2
  result = uiText(commands, result, maxCommands,
                  cint(dateX + 3), cint(dateY + 3), dateText.cstring,
                  cint(2), TextShadowColor)
  result = uiText(commands, result, maxCommands, cint(dateX), cint(dateY),
                  dateText.cstring, cint(2), TextColor)

  # Season icon (DayTimeMoneyBox.cs:389) and weather icon (:397). The save
  # retains today's sky only as isRaining (applyWeatherForNewDay,
  # model.nim:168-181), so storm/snow/wedding variants collapse to rain/sun.
  emitCursorSprite(commands, result, maxCommands, state.cursorsSlot, texW, texH,
                   clockX + 212, clockY + 68,
                   seasonIconSrc(state.season),
                   0xFFFFFF'u32, 255)
  emitCursorSprite(commands, result, maxCommands, state.cursorsSlot, texW, texH,
                   clockX + 116, clockY + 68,
                   weatherIconSrc(weatherIcon(state.raining, false)),
                   0xFFFFFF'u32, 255)

  # Time text (DayTimeMoneyBox.cs:494-497); dimmed when time is paused.
  let timeText = formatClock(state.timeOfDay)
  let timeW = uiTextWidth(timeText.cstring, cint(2))
  let timeH = uiTextHeight(cint(2))
  let timeX = clockX + int(TimeAnchorX) - int(timeW) div 2
  let timeY = clockY + int(TimeAnchorY) - int(timeH) div 2
  let timeColor =
    if state.timePassing: TextColor
    else: dimmedTextColor(TextColor)
  result = uiText(commands, result, maxCommands,
                  cint(timeX + 3), cint(timeY + 3), timeText.cstring,
                  cint(2), TextShadowColor)
  result = uiText(commands, result, maxCommands, cint(timeX), cint(timeY),
                  timeText.cstring, cint(2), timeColor)

  # Money box and dial (DayTimeMoneyBox.cs:276-277; MoneyDial.cs:118-140).
  emitCursorSprite(commands, result, maxCommands, state.cursorsSlot, texW, texH,
                   clockX + 28, clockY + 172, MoneyBoxSrc,
                   0xFFFFFF'u32, 255)
  for digit in moneyDigits(state.money):
    emitCursorSprite(commands, result, maxCommands, state.cursorsSlot, texW,
                     texH, clockX + 68 + digit.xOffset, clockY + 196,
                     moneyDigitSrc(digit.digit), 0x800000'u32, 255)

proc emitStaminaBar(commands: ptr Rsx2dCmd, count, maxCommands: cint,
                    state: HudViewState): cint =
  ## Horizontal adaptation of Game1.drawHUD's stamina bar (Game1.cs:14497-14531)
  ## with the single-player red-to-green colour (Utility.cs:5113-5116) and the
  ## exhausted marker gated at stamina <= 0 (Farmer.cs:6861-6875). The 16px bar
  ## and 12px marker stay legible at 640x480.
  result = count
  let stamina = state.stamina
  let maxStamina = state.maxStamina
  if not staminaVisible(stamina, maxStamina):
    return
  let barW = min(360, max(160, state.screenWidth - 120))
  let barH = 16
  let barX = (state.screenWidth - barW) div 2
  # render/scene.drawHotbar puts 56px slots at screenH - 70 with a 10px outset;
  # leave 8px between that chrome and this bar.
  let barY = state.screenHeight - 70 - 10 - barH - 8
  let fraction = staminaFraction(stamina, maxStamina)
  let exhausted = staminaExhausted(stamina)
  let border = if exhausted: 0xFFFF4040'u32 else: 0xFFC8A060'u32
  result = uiBlend(commands, result, maxCommands, cint(barX), cint(barY),
                   cint(barW), cint(barH), 0xC0201810'u32)
  # 2px border so the bar survives a 640x480 output.
  result = uiFill(commands, result, maxCommands, cint(barX), cint(barY),
                  cint(barW), cint(2), border)
  result = uiFill(commands, result, maxCommands, cint(barX),
                  cint(barY + barH - 2), cint(barW), cint(2), border)
  result = uiFill(commands, result, maxCommands, cint(barX), cint(barY),
                  cint(2), cint(barH), border)
  result = uiFill(commands, result, maxCommands, cint(barX + barW - 2),
                  cint(barY), cint(2), cint(barH), border)
  let color = staminaColor(fraction)
  let fillW = max(if exhausted: 3 else: 0,
                  int(float(barW - 4) * fraction))
  if fillW > 0:
    result = uiBlend(commands, result, maxCommands, cint(barX + 2),
                     cint(barY + 2), cint(fillW), cint(barH - 4),
                     0xFF000000'u32 or (uint32(color.r) shl 16) or
                       (uint32(color.g) shl 8) or uint32(color.b))
  if exhausted:
    let label = "EXHAUSTED"
    let labelW = int(uiTextWidth(label.cstring, cint(1)))
    let labelX = barX + (barW - labelW) div 2
    let labelY = barY - 14
    result = uiText(commands, result, maxCommands, cint(labelX + 1),
                    cint(labelY + 1), label.cstring, cint(1),
                    0xC0000000'u32)
    result = uiText(commands, result, maxCommands, cint(labelX),
                    cint(labelY), label.cstring, cint(1), 0xFFFF6060'u32)

proc emitMachinePrompt(commands: ptr Rsx2dCmd, count,
                       maxCommands: cint, state: HudViewState): cint =
  ## Contextual machine line from the pure ux_machine flow. Drawn above the
  ## transient notice and the stamina bar; a confirmation/refusal uses the same
  ## line the flow returned, so the prompt can never disagree with the machine
  ## state the action will probe.
  result = count
  if state.machinePrompt.len == 0:
    return
  var scale = 2
  var width = int(uiTextWidth(state.machinePrompt.cstring, cint(scale)))
  if width > state.screenWidth - 48:
    scale = 1
    width = int(uiTextWidth(state.machinePrompt.cstring, cint(scale)))
  let x = (state.screenWidth - width) div 2
  let y = max(8, state.screenHeight - 210)
  let color =
    if state.machineNoticeTicks > 0: 0xFFFF8080'u32
    else: 0xFFFFFFC0'u32
  result = uiBlend(commands, result, maxCommands, cint(x - 12), cint(y - 6),
                   cint(width + 24), cint(30), 0xB0202010'u32)
  result = uiText(commands, result, maxCommands, cint(x + 1), cint(y + 1),
                  state.machinePrompt.cstring, cint(scale), 0xC0000000'u32)
  result = uiText(commands, result, maxCommands, cint(x), cint(y),
                  state.machinePrompt.cstring, cint(scale), color)

proc drawHud*(commands: ptr Rsx2dCmd, count, maxCommands: cint,
              state: HudViewState, cache: var HudClockCache): cint =
  result = count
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
     cache.keyPassing != passing:
    if cache.commands.len < int(maxCommands):
      cache.commands.setLen(int(maxCommands))
    if cache.commands.len > 0:
      cache.length = int(emitClockHud(
        cast[ptr Rsx2dCmd](addr cache.commands[0]), cint(cache.commands.len),
        state))
    cache.keyTime = state.timeOfDay
    cache.keyDay = state.day
    cache.keyMoney = state.money
    cache.keySeason = season
    cache.keyRaining = raining
    cache.keyPassing = passing
    cache.valid = true
  let table = cast[ptr UncheckedArray[Rsx2dCmd]](commands)
  for i in 0 ..< cache.length:
    if result >= maxCommands:
      break
    table[int(result)] = cache.commands[i]
    inc result

  if state.volumeHudTicks > 0:
    let master = state.volumeMasterPercent
    let music = state.volumeMusicPercent
    let sfx = state.volumeSfxPercent
    result = uiBlend(commands, result, maxCommands, 12, 92, 430, 142,
                     0xC0202010'u32)
    result = uiText(commands, result, maxCommands, 24, 102,
                    ("Master  " & $master & "%").cstring, 2,
                    0xFFFFFFFF'u32)
    result = uiText(commands, result, maxCommands, 24, 130,
                    ("Music   " & $music & "%").cstring, 2,
                    0xFFFFE0A0'u32)
    result = uiText(commands, result, maxCommands, 24, 158,
                    ("SFX     " & $sfx & "%").cstring, 2,
                    0xFFA0E0FF'u32)
    result = uiText(commands, result, maxCommands, 24, 194,
                    "Select/L2 + arrows, X/V".cstring, 1,
                    0xFFC0C0C0'u32)

  result = emitStaminaBar(commands, result, maxCommands, state)
  result = emitMachinePrompt(commands, result, maxCommands, state)

proc drawNotice*(commands: ptr Rsx2dCmd, count, maxCommands: cint,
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
  # cint casts are load-bearing here too: the selective std/tables import no
  # longer guarantees implicit int->cint coercion at these call sites.
  let width = cint(uiTextWidth(notice.cstring, cint(2)))
  result = uiBlend(commands, result, maxCommands,
                   cint((screenWidth - int(width)) div 2 - 12),
                   cint(screenHeight - 170), width + cint(24), cint(30),
                   0xB0202010'u32)
  result = uiText(commands, result, maxCommands,
                  cint((screenWidth - int(width)) div 2),
                  cint(screenHeight - 164), notice.cstring, cint(2),
                  0xFFFFFFC0'u32)
