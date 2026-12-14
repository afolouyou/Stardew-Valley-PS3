## Drawing for the vanilla title screen: painted valley backdrop, the wooden
## sign and the four TitleButtons cells.
##
## Emission only. The host owns the selection and binds the three atlases; this
## module turns one flat `TitleView` into rsx2d commands and never touches
## globals, the simulation or the platform shim.
##
## Per-layer anchors (TitleMenu.cs, 720p, pixelZoom = 3):
##   * sky fill (64,136,248) at :1833.
##   * gradient strip (703,1912,1,264) stretched to (0, -900 - 0.66*vy, W, 1260)
##     (:1834).
##   * hill band (0,1453,638,195) at scale 4, 2552x780, y = -1080 - 0.66*vy,
##     tiled at x = i*3 for i in [-10, 628, 1266] (:1837-1840).
##   * big cloud (0,0,512,337) at scale 3, x 960, y = -30 - 0.5*vy (:1842-1845).
##   * upper ground (0,886,639/640,148) at (-90,y,1917,444) and
##     (1827,y,1920,444), y = 246 - 0.66*vy (:1846-1847).
##   * leaf gusts (296,187,27,21)/(296,208,22,18) and birds (296,227,26,21)
##     animate horizontally: TemporaryAnimatedSprite advances sourceRect.X by
##     the cell width (TemporaryAnimatedSprite.cs:1868-1869), not Y.
##   * 16 small clouds, cell j%3 of (152,447,123,55)/(0,471,149,66)/
##     (410,467,63,37), scale 3, y = -180 - 36*j - 0.5*vy, x from smallClouds
##     (:1848-1851).
##   * lower ground (0,737,639/640,148), y = 276 - 1.0*vy (:1852-1853).
##   * tree (0,554,165,142) at x 0, y = 294 - 2.0*vy; bush (390,543,122,153) at
##     x 914, y = 261 - 2.0*vy (:1858-1859).
##   * sign (0,0,400,187), num = 2 below 850 px else 3, x = W/2 - 200*num,
##     y = -300*num - (vy/3)*num, plus the swipe copy centred at
##     (W/2, y + 93*num) with origin (200,93) and scale
##     num + (0.5 - |t/1000 - 0.5|)*0.1 (:1911-1914). ui/title exposes the
##     swipe as 0..1 progress; bump = 0.5 - |0.5 - swipe| in timer units.
##   * buttons (0/74/148/222,187,74,58) at x = W/2 - 480 + i*246, y = H - 198,
##     scale 3; hover row y = 245 with scale 3.25 (:471-500, :1788-1794), and
##     they appear one by one as buttonsDX*4 reaches i+1 (no sliding).
##
## The footer hint comes from the shared pad catalog (ui/ux_hints) and only
## shows once the title releases input. The white fade (whiteAlpha) is painted
## afterwards, over everything, matching the splash hand-off; clouds, leaf
## gusts and birds are all driven by cloudPhaseMs (entrance clock) instead of
## per-frame randomness, so the scene is deterministic.

import std/math
import bones_rhi
import ../ui/[ux_hints, ui_scale]
import ./[font, uv]

type
  TitleAtlas* = object
    ## One bound SDVTEX1 atlas. width == 0 means the slot is not bound and the
    ## layers that sample it are skipped.
    slot*, width*, height*: int

  TitleView* = object
    screenWidth*, screenHeight*: int
    selected*: int              ## 0..3, host-clamped; outside the row = none
    titleButtons*: TitleAtlas   ## Minigames/TitleButtons (sign + 4 buttons)
    clouds*: TitleAtlas         ## Minigames/Clouds (clouds, tree, bush)
    cursors*: TitleAtlas        ## LooseSprites/Cursors (hills, band, ground)
    ## Entrance animation, mirroring ui/title's accessors:
    ## entranceViewportY, entranceLogoSwipe, entranceButtonsDX, titleReady.
    viewportY*: int             ## 0 at the start, -1000 when the rise is done
    logoSwipe*: float           ## 0..1 progress; pop peaks at 0.5
    buttonsDX*: float           ## 0..1; button i shows when dx*4 >= i+1
    ready*: bool                ## titleInPosition: input/hint enabled
    whiteAlpha*: int            ## 0..255 fade from white over the whole title
    cloudPhaseMs*: int          ## entranceCloudPhaseMs: cloud drift clock

const
  TitleButtonCount* = 4
  TitleButtonLabels* = ["New", "Load", "Co-op", "Exit"]
  TitleButtonCellW* = 74
  TitleButtonCellH* = 58
  TitleButtonZoom* = 3          ## pixelZoom (TitleMenu.cs:58)
  TitleButtonRowY* = 187        ## normal source row (:478-500)
  TitleButtonHoverY* = 245      ## hover source row (:1788)
  TitleButtonPitch* = 246       ## (74 + 8) * 3 (:484)
  TitleButtonRowHeight* = 198   ## 58 * 3 + 8 * 3 (:478)

  LogoCellW* = 400
  LogoCellH* = 187

  SkyRgb* = 0x4088F8'u32        ## new Color(64, 136, 248) (:1833)
  HintColor* = 0xFFC0C0C0'u32
  TextShadow* = 0xC0000000'u32

proc px(value: float): int =
  ## Nearest pixel for a vanilla float coordinate. The title positions come
  ## from float Vector2 draws; rounding keeps the rest frame on the documented
  ## pixel values (the int viewportY can differ from vanilla by a fraction).
  int(floor(value + 0.5))

proc titleLogoScale*(screenHeight: int): int =
  ## Sign scale: vanilla shrinks to 2 at 850 px or less and uses pixelZoom 3
  ## above (:1266-1269); the 480p lane steps down to 1 so the sign still fits
  ## above the button row. The thresholds are 720p reference heights, so they
  ## are mapped through the UI scale before being compared with the screen.
  if screenHeight <= uiPx(480): 1
  elif screenHeight <= uiPx(850): 2
  else: 3

proc titleHint*(): string =
  ## Footer wording from the catalog, resolved once.
  hintText([hintChoose, hintConfirm])

let TitleHint = titleHint()

proc emitSprite(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                atlas: TitleAtlas,
                srcX, srcY, srcW, srcH: int,
                dstX, dstY, dstW, dstH: int) =
  ## One alpha-cutout atlas sprite with texel-centre UVs. The destination rect
  ## is already in SCREEN pixels: call sites anchor to screenWidth/Height and
  ## map only their 720p reference offsets through ui_scale (uiPx/uiSpan), so
  ## no coordinate is ever scaled twice. Source rect and UVs never scale.
  if index >= maxCommands or atlas.slot < 0 or atlas.width <= 0 or
     atlas.height <= 0 or srcW <= 0 or srcH <= 0 or dstW <= 0 or dstH <= 0:
    return
  let mapped = spriteUv(srcX, srcY, srcW, srcH,
                        atlas.width, atlas.height, RhiUvScale)
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var command = table[int(index)]
  command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, atlas.slot)
  command.x = int32(dstX)
  command.y = int32(dstY)
  command.w = int32(dstW)
  command.h = int32(dstH)
  command.u0 = mapped.u0
  command.v0 = mapped.v0
  command.u1 = mapped.u1
  command.v1 = mapped.v1
  command.color = 0xFFFFFFFF'u32
  table[int(index)] = command
  inc index

proc leafGustFrame(elapsedMs: int): int =
  ## 3-frame ping-pong at 100 ms (TemporaryAnimatedSprite pingPong, 3 loops):
  ## 0, 1, 2, 1 repeating (:1234-1271).
  const Pattern = [0, 1, 2, 1]
  Pattern[(max(0, elapsedMs) div 100) mod Pattern.len]

proc birdFrame(elapsedMs: int): int =
  ## 4-frame ping-pong at 100 ms (:290-312): 0, 1, 2, 3, 2, 1 repeating.
  const Pattern = [0, 1, 2, 3, 2, 1]
  Pattern[(max(0, elapsedMs) div 100) mod Pattern.len]

proc smallCloudX(screenWidth, index: int): int =
  ## TitleMenu constructor's smallClouds list (:270-285), mapped to screen
  ## pixels: screen-derived values stay exact, the 720p reference offsets go
  ## through uiPx (ui_scale).
  const Zoom = 3
  case index
  of 0: screenWidth - uiPx(1)
  of 1: screenWidth - uiPx(1) + uiPx(230 * Zoom)
  of 2: screenWidth * 2 div 3
  of 3: screenWidth div 8
  of 4: screenWidth - uiPx(1) + uiPx(430 * Zoom)
  of 5: screenWidth * 3 div 4
  of 6: uiPx(1)
  of 7: screenWidth div 2 + uiPx(150 * Zoom)
  of 8: screenWidth - uiPx(1) + uiPx(630 * Zoom)
  of 9: screenWidth - uiPx(1) + uiPx(130 * Zoom)
  of 10: screenWidth div 3 + uiPx(190 * Zoom)
  of 11: uiPx(1 + 100 * Zoom)
  of 12: screenWidth div 2 + uiPx(830 * Zoom)
  of 13: screenWidth * 2 div 3 + uiPx(120 * Zoom)
  of 14: screenWidth * 3 div 4 + uiPx(170 * Zoom)
  else: screenWidth div 4 + uiPx(220 * Zoom)

proc drawBackdrop(commands: ptr RhiCmd, count, maxCommands: cint,
                  view: TitleView): cint =
  ## Sky and the parallax layers, in vanilla submission order.
  const Zoom = 3
  let vy = float(view.viewportY)
  result = count
  result = cint(uiFill(commands,int(result),int(maxCommands), 0, 0,
                  cint(view.screenWidth), cint(view.screenHeight), SkyRgb))

  # Cloud drift: vanilla advances the big cloud -0.1 px and the small ones
  # -0.3 px per 60 Hz update (TitleMenu.cs:1844-1851, cloud motion at
  # :1690/:1699), i.e. 6 and 18 px per second. cloudPhaseMs is the entrance
  # clock, so the drift stays deterministic and testable without a tick count.
  let phaseS = float(view.cloudPhaseMs) / 1000.0

  # Gradient strip, stretched over the viewport.
  emitSprite(commands, result, maxCommands, view.cursors,
             703, 1912, 1, 264,
             0, uiPx(px(-900.0 - 0.66 * vy)), view.screenWidth,
             uiSpan(0, 1260))

  # Hill band at 4x, three tiles: x = i*3 for i in [-10, 628, 1266].
  let bandY = uiPx(px(-1080.0 - 0.66 * vy))
  for tile in [-10, 628, 1266]:
    emitSprite(commands, result, maxCommands, view.cursors,
               0, 1453, 638, 195, uiPx(tile * 3), bandY,
               uiSpan(0, 2552), uiSpan(0, 780))

  # Big cloud, wrapping once it clears its own width on the left. The wrap is
  # in screen space with the scaled width, so it holds at any UI scale.
  const BigCloudW = 512 * Zoom
  let bigW = uiSpan(0, BigCloudW)
  var bigX = float(uiPx(960)) - float(uiPx(6)) * phaseS
  if view.screenWidth + bigW > 0:
    while bigX < -float(bigW):
      bigX += float(view.screenWidth + bigW)
  emitSprite(commands, result, maxCommands, view.clouds,
             0, 0, 512, 337,
             px(bigX), uiPx(px(-30.0 - 0.5 * vy)), bigW,
             uiSpan(0, 337 * Zoom))

  # Upper ground: two tiles, second one from the 640-wide cell.
  let upperY = uiPx(px(246.0 - 0.66 * vy))
  emitSprite(commands, result, maxCommands, view.cursors,
             0, 886, 639, 148, uiPx(-90), upperY, uiSpan(0, 1917),
             uiSpan(0, 444))
  emitSprite(commands, result, maxCommands, view.cursors,
             0, 886, 640, 148, uiPx(1827), upperY, uiSpan(0, 1920),
             uiSpan(0, 444))

  # 16 small clouds, cell cycles with j%3.
  for j in 0 ..< 16:
    let src =
      case j mod 3
      of 0: (152, 447, 123, 55)
      of 1: (0, 471, 149, 66)
      else: (410, 467, 63, 37)
    const SmallCloudMaxW = 447     # 149 * 3, the widest small cell
    let cloudW = uiSpan(0, src[2] * Zoom)
    let maxW = uiSpan(0, SmallCloudMaxW)
    var cloudX = float(smallCloudX(view.screenWidth, j)) -
                 float(uiPx(18)) * phaseS
    if view.screenWidth + maxW > 0:
      while cloudX < -float(maxW):
        cloudX += float(view.screenWidth + maxW)
    emitSprite(commands, result, maxCommands, view.clouds,
               src[0], src[1], src[2], src[3],
               px(cloudX),
               uiPx(px(-180.0 - 36.0 * float(j) - 0.5 * vy)),
               cloudW, uiSpan(0, src[3] * Zoom))

  # Lower ground.
  let lowerY = uiPx(px(276.0 - 1.0 * vy))
  emitSprite(commands, result, maxCommands, view.cursors,
             0, 737, 639, 148, uiPx(-90), lowerY, uiSpan(0, 1917),
             uiSpan(0, 444))
  emitSprite(commands, result, maxCommands, view.cursors,
             0, 737, 640, 148, uiPx(1827), lowerY, uiSpan(0, 1920),
             uiSpan(0, 444))

  # Foreground tree and bush.
  emitSprite(commands, result, maxCommands, view.clouds,
             0, 554, 165, 142, 0, uiPx(px(294.0 - 2.0 * vy)),
             uiSpan(0, 165 * Zoom), uiSpan(0, 142 * Zoom))
  emitSprite(commands, result, maxCommands, view.clouds,
             390, 543, 122, 153, uiPx(914), uiPx(px(261.0 - 2.0 * vy)),
             uiSpan(0, 122 * Zoom), uiSpan(0, 153 * Zoom))

proc drawTitle*(commands: ptr RhiCmd, count, maxCommands: cint,
                view: TitleView): cint =
  ## Backdrop, sign and buttons. The caller draws the title after the splash.
  result = count
  if view.screenWidth <= 0 or view.screenHeight <= 0 or commands.isNil:
    return

  result = drawBackdrop(commands, result, maxCommands, view)
  let vy = float(view.viewportY)

  # Sign: static copy, then the swipe copy scaled about the sign centre. The
  # screen centre is an exact anchor; the sign's 720p size and offsets go
  # through the scale point once (uiSpan/uiPx). Sizes are edge-rounded, not
  # zoom-snapped: at 150% the 3x cell is 4.5x, and a snap to 5x would overflow.
  let num = titleLogoScale(view.screenHeight)
  let logoW = uiSpan(0, LogoCellW * num)
  let logoH = uiSpan(0, LogoCellH * num)
  let logoX = view.screenWidth div 2 - logoW div 2
  let logoY = uiPx(px(-300.0 * float(num) - (vy / 3.0) * float(num)))
  emitSprite(commands, result, maxCommands, view.titleButtons,
             0, 0, LogoCellW, LogoCellH, logoX, logoY, logoW, logoH)
  let swipe = max(0.0, min(1.0, view.logoSwipe))
  if swipe > 0.0 and swipe < 1.0:
    let bump = 0.5 - abs(0.5 - swipe)          # 0.5 at the middle, 0 at ends
    let popScale = float(num) + bump * 0.1     # vanilla :1914
    let popW = uiSpan(0, px(float(LogoCellW) * popScale))
    let popH = uiSpan(0, px(float(LogoCellH) * popScale))
    let centerX = view.screenWidth div 2
    let centerY = logoY + uiPx(93 * num)
    emitSprite(commands, result, maxCommands, view.titleButtons,
               0, 0, LogoCellW, LogoCellH,
               centerX - uiPx(px(200.0 * popScale)),
               centerY - uiPx(px(93.0 * popScale)), popW, popH)

  # Buttons: fixed row, appearing one by one. buttonsDX is a schedule, not a
  # slide; button i shows once buttonsDX*4 reaches i+1.
  let buttonY = view.screenHeight - uiPx(TitleButtonRowHeight)
  let rowX = view.screenWidth div 2 - uiPx(480)
  let visible = max(0, min(TitleButtonCount,
                           int(max(0.0, min(1.0, view.buttonsDX)) * 4.0)))
  for i in 0 ..< visible:
    let selected = view.ready and i == view.selected
    let srcY = if selected: TitleButtonHoverY else: TitleButtonRowY
    let srcX = i * TitleButtonCellW
    let dstX = rowX + uiPx(i * TitleButtonPitch)
    # Hovered cell: tryHover adds 0.25 to the 3x scale (:1794); the top-left
    # corner stays put.
    let dstW = if selected: uiSpan(0, px(float(TitleButtonCellW) * 3.25))
               else: uiSpan(0, TitleButtonCellW * TitleButtonZoom)
    let dstH = if selected: uiSpan(0, px(float(TitleButtonCellH) * 3.25))
               else: uiSpan(0, TitleButtonCellH * TitleButtonZoom)
    emitSprite(commands, result, maxCommands, view.titleButtons,
               srcX, srcY, TitleButtonCellW, TitleButtonCellH,
               dstX, buttonY, dstW, dstH)

  # Leaf gusts at the end of the swipe (18000..19200 ms = three complete
  # ping-pong loops): the same head/leaf pair vanilla adds when logoSwipeTimer
  # reaches zero (:1234-1271), born together with the button pops. Frames
  # advance horizontally and are scaled by num.
  let phase = view.cloudPhaseMs
  if phase >= 18000 and phase < 19200:
    let t = phase - 18000
    let frame = leafGustFrame(t)
    let rightX = view.screenWidth div 2 + uiPx(127 * num)
    let leftX = view.screenWidth div 2 - uiPx(184 * num)
    emitSprite(commands, result, maxCommands, view.titleButtons,
               296 + frame * 27, 187, 27, 21,
               rightX, logoY + uiPx(107 * num), uiSpan(0, 27 * num),
               uiSpan(0, 21 * num))
    emitSprite(commands, result, maxCommands, view.titleButtons,
               296 + frame * 22, 208, 22, 18,
               leftX, logoY + uiPx(16 * num), uiSpan(0, 22 * num),
               uiSpan(0, 18 * num))

  # Two birds crossing the sky (:290-312): scale 3, 4-frame ping-pong, -60 px/s
  # horizontal drift (vanilla moves -1 px per update) with a wrap to keep the
  # scene alive. They follow the pan: vanilla applies
  # `position.Y -= viewportDY * 2f` every update (:1709), which integrates to
  # y = startY - 2*viewportY. They therefore dive out of frame as the title
  # settles and only appear during the rise, exactly like vanilla.
  for bird in 0 ..< 2:
    let delay = bird * 100
    let frame = birdFrame(phase - delay)
    let startX = view.screenWidth - uiPx((if bird == 0: 70 else: 40) * 3)
    let startY = view.screenHeight - uiPx((if bird == 0: 130 else: 120) * 3)
    let period = float(view.screenWidth + uiPx(26 * 3))
    var x = float(startX) - float(uiPx(60)) * (float(phase) / 1000.0)
    if period > 0.0:
      while x < -float(uiPx(78)):
        x += period
    emitSprite(commands, result, maxCommands, view.titleButtons,
               296 + frame * 26, 227, 26, 21,
               px(x), startY - uiPx(int(2.0 * vy)), uiSpan(0, 26 * 3),
               uiSpan(0, 21 * 3))

  # Footer hint above the button row, only once input is released.
  if view.ready:
    discard beginText(fontSmall)
    let hint = TitleHint
    let hintSize = uiZoom(vanillaScale(fontSmall, 2))
    let hintW = textWidth(fontSmall, hint, hintSize)
    let hintX = (view.screenWidth - hintW) div 2
    # buttonY is 720p (emitSprite scales the sprite); the hint is text, so it
    # takes the scaled row origin directly.
    let hintY = view.screenHeight - uiPx(TitleButtonRowHeight) - uiPx(34)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(hintX + 1), cint(hintY + 1), hint,
                      cint(hintSize), TextShadow)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(hintX), cint(hintY), hint, cint(hintSize), HintColor)

  # White fade from the splash: painted last so it covers the backdrop, sign,
  # buttons and hint during the opening frames.
  let white = max(0, min(255, view.whiteAlpha))
  if white > 0:
    result = cint(uiBlend(commands,int(result),int(maxCommands), 0, 0,
                     cint(view.screenWidth), cint(view.screenHeight),
                     (uint32(white) shl 24) or 0x00FFFFFF'u32))
