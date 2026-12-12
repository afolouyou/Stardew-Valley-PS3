## Drawing for the vanilla title screen: painted valley backdrop, the wooden
## sign and the four TitleButtons cells.
##
## Emission only. The host owns the selection and binds the three atlases; this
## module turns one flat `TitleView` into rsx2d commands and never touches
## globals, the simulation or the platform shim.
##
## Anchors (TitleMenu.cs, 720p):
##   * background draw order at :1833-1859: sky fill (64,136,248), the Cursors
##     gradient strip (703,1912,1,264) stretched over the viewport, the hill
##     band (0,1453,638,195), Clouds big (0,0,512,337) and small
##     (152,447,123,55)/(0,471,149,66)/(410,467,63,37) cells, two ground
##     layers (0,886,639,148)/(0,737,639,148), the left tree (0,554,165,142)
##     and the right bush (390,543,122,153).
##   * sign: titleButtonsTexture (0,0,400,187), scale 2 below 850 px
##     (ShouldShrinkLogo, :1266-1269) drawn at :1911; 480p shrinks to 1.
##   * buttons: TitleButtons cells (0/74/148/222,187,74,58), scale 3, row at
##     height-198, centred with a 246 px pitch (:471-500); the hovered cell is
##     the y=245 row plus the 0.25 scale bump (:1784-1794).
##   * the footer hint comes from the shared pad catalog (ui/ux_hints).
##
## Background layers use the fixed title-screen camera (no viewport motion):
## the cloud speeds (-0.1/-0.3 px per update with wrap) and the parallax are
## left for the host loop, which can add a phase field later. Positions here
## are deterministic first-frame values.

import ../platform/ps3_api
import ../ui/ux_hints
import ./uv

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
    logoSwipe*: float           ## 0..1; scale pops +5% at the middle
    buttonsDX*: float           ## 0..1; button i shows when dx*4 >= i+1
    ready*: bool                ## titleInPosition: input/hint enabled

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
  LogoTopY* = 66                ## 720p sign top after the swipe (:1911)

  SkyRgb* = 0x4088F8'u32        ## new Color(64, 136, 248) (:1833)
  HintColor* = 0xFFC0C0C0'u32
  TextShadow* = 0xC0000000'u32

proc titleLogoScale*(screenHeight: int): int =
  ## Sign scale: vanilla shrinks to 2 at 850 px or less and uses pixelZoom 3
  ## above (:1266-1269); the 480p lane steps down to 1 so the sign still fits
  ## above the button row.
  if screenHeight <= 480: 1
  elif screenHeight <= 850: 2
  else: 3

proc titleHint*(): string =
  ## Footer wording from the catalog, resolved once.
  hintText([hintChoose, hintConfirm])

let TitleHint = titleHint()

proc emitSprite(commands: ptr Rsx2dCmd, index: var cint, maxCommands: cint,
                atlas: TitleAtlas,
                srcX, srcY, srcW, srcH: int,
                dstX, dstY, dstW, dstH: int) =
  ## One alpha-cutout atlas sprite with texel-centre UVs. Out-of-range slots,
  ## empty rects and a full buffer are silent no-ops, so missing art degrades to
  ## the fill layers.
  if index >= maxCommands or atlas.slot < 0 or atlas.width <= 0 or
     atlas.height <= 0 or srcW <= 0 or srcH <= 0 or dstW <= 0 or dstH <= 0:
    return
  let mapped = spriteUv(srcX, srcY, srcW, srcH,
                        atlas.width, atlas.height, Rsx2dUvScale)
  let table = cast[ptr UncheckedArray[Rsx2dCmd]](commands)
  var command = table[int(index)]
  command.kind = Rsx2dTexturedQuadAlpha or
    (uint32(atlas.slot + 1) shl Rsx2dTextureSlotShift)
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

proc scenePan(view: TitleView): int =
  ## Distance travelled by the viewport rise: 0 at the start, 1000 when
  ## viewportY reaches -1000 (TitleMenu.cs:1400-1413). The final painted
  ## composition is the one at pan == 1000.
  -(view.viewportY)

proc sceneShift(view: TitleView): int =
  ## One parallax offset for the whole painted group (sky stays fixed). Vanilla
  ## gives each layer its own factor (0.66 ground band, 1/2 clouds, 1 and 2 for
  ## the foreground), but the port collapses them into this single shift: the
  ## extra motion is not worth the extra fields/state. Restore the per-layer
  ## gains here if that changes.
  (scenePan(view) - 1000) div 3

proc drawBackdrop(commands: ptr Rsx2dCmd, count, maxCommands: cint,
                  view: TitleView): cint =
  ## Sky, parallax bands, ground and the two foreground plants, in vanilla's
  ## submission order so the later layers cover the earlier ones.
  const Zoom = 3
  let shift = sceneShift(view)
  result = count
  result = uiFill(commands, result, maxCommands, 0, 0,
                  cint(view.screenWidth), cint(view.screenHeight), SkyRgb)

  # Stretched 1x264 gradient: vanilla covers the viewport from -300*zoom with
  # a 1260 px tall rectangle at 720p (:1834).
  let hillsY = -300 * Zoom + shift
  let hillsH = 300 * Zoom + view.screenHeight - 120 * Zoom
  emitSprite(commands, result, maxCommands, view.cursors,
             703, 1912, 1, 264, 0, hillsY, view.screenWidth, hillsH)

  # Distant hill band, tiled at its 4x width (:1837-1840 uses a 638 px step).
  let bandW = 638 * Zoom
  let bandH = 195 * Zoom
  let bandY = view.screenHeight - 780 + shift
  var bandX = 0
  while bandX < view.screenWidth:
    emitSprite(commands, result, maxCommands, view.cursors,
               0, 1453, 638, 195, bandX, bandY, bandW, bandH)
    bandX += bandW

  # One big cloud at the vanilla anchor (:1842-1845).
  emitSprite(commands, result, maxCommands, view.clouds,
             0, 0, 512, 337,
             view.screenWidth * 3 div 4,
             view.screenHeight - 250 * Zoom + shift,
             512 * Zoom, 337 * Zoom)

  # Upper ground layer (:1846-1847), two tiles because the art is 639 px wide.
  let groundY = view.screenHeight - 158 * Zoom
  emitSprite(commands, result, maxCommands, view.cursors,
             0, 886, 639, 148, -30 * Zoom, groundY, 639 * Zoom, 148 * Zoom)
  emitSprite(commands, result, maxCommands, view.cursors,
             0, 886, 640, 148, -30 * Zoom + 639 * Zoom, groundY,
             640 * Zoom, 148 * Zoom)

  # Deterministic first-frame small clouds (three cells cycling by index);
  # vanilla moves these at -0.1/-0.3 px per update (:1848-1851).
  for i in 0 ..< 3:
    let src =
      case i mod 3
      of 0: (152, 447, 123, 55)
      of 1: (0, 471, 149, 66)
      else: (410, 467, 63, 37)
    emitSprite(commands, result, maxCommands, view.clouds,
               src[0], src[1], src[2], src[3],
               140 + i * 360, 30 + i * 46 + shift,
               src[2] * Zoom, src[3] * Zoom)

  # Lower ground layer (:1852-1853).
  let lowerY = view.screenHeight - 148 * Zoom
  emitSprite(commands, result, maxCommands, view.cursors,
             0, 737, 639, 148, -30 * Zoom, lowerY, 639 * Zoom, 148 * Zoom)
  emitSprite(commands, result, maxCommands, view.cursors,
             0, 737, 640, 148, -30 * Zoom + 639 * Zoom, lowerY,
             640 * Zoom, 148 * Zoom)

  # Foreground tree and bush (:1858-1859).
  emitSprite(commands, result, maxCommands, view.clouds,
             0, 554, 165, 142, 0, view.screenHeight - 142 * Zoom,
             165 * Zoom, 142 * Zoom)
  emitSprite(commands, result, maxCommands, view.clouds,
             390, 543, 122, 153,
             view.screenWidth - 122 * Zoom, view.screenHeight - 153 * Zoom,
             122 * Zoom, 153 * Zoom)

proc drawTitle*(commands: ptr Rsx2dCmd, count, maxCommands: cint,
                view: TitleView): cint =
  ## Backdrop, sign and buttons. The caller draws the title after the splash
  ## and before the world, so the world is not visible here.
  result = count
  if view.screenWidth <= 0 or view.screenHeight <= 0 or commands.isNil:
    return

  result = drawBackdrop(commands, result, maxCommands, view)

  # Wooden sign, centred: x = width/2 - 200*scale, top 66 at 720p (:1911).
  let scale = titleLogoScale(view.screenHeight)
  let baseW = LogoCellW * scale
  let baseH = LogoCellH * scale
  # Final top at LogoTopY; the same single shift slides the sign in.
  let baseTop = LogoTopY * view.screenHeight div 720 + sceneShift(view)
  # Swipe pop: vanilla scales around the sign centre by up to +5% (:1914).
  # ui/title exposes swipe 0..1 and the peak lands at the middle.
  let swipe = max(0.0, min(1.0, view.logoSwipe))
  let pct = 100 + int(5.0 * (1.0 - abs(2.0 * swipe - 1.0)) + 0.5)
  let logoW = baseW * pct div 100
  let logoH = baseH * pct div 100
  let logoX = (view.screenWidth - logoW) div 2
  let logoY = baseTop + (baseH - logoH) div 2
  emitSprite(commands, result, maxCommands, view.titleButtons,
             0, 0, LogoCellW, LogoCellH, logoX, logoY, logoW, logoH)

  # Button row: 4 cells at 246 px pitch, y = height - 198 (:471-500).
  let buttonY = view.screenHeight - TitleButtonRowHeight
  let rowX = view.screenWidth div 2 - (TitleButtonCount * TitleButtonCellW *
                                        TitleButtonZoom + 24 * TitleButtonZoom) div 2
  # buttonsDX is a pop schedule, not a slide: button i appears once
  # buttonsDX * 4 reaches i + 1 (the vanilla buttonsToShow counter).
  let visible = max(0, min(TitleButtonCount,
                           int(max(0.0, min(1.0, view.buttonsDX)) * 4.0)))
  for i in 0 ..< visible:
    let selected = view.ready and i == view.selected
    let srcY = if selected: TitleButtonHoverY else: TitleButtonRowY
    let srcX = i * TitleButtonCellW
    let dstX = rowX + i * TitleButtonPitch
    # Hovered cell: tryHover adds 0.25 to the 3x scale (:1794).
    let dstW = if selected: TitleButtonCellW * 13 div 4
               else: TitleButtonCellW * TitleButtonZoom
    let dstH = if selected: TitleButtonCellH * 13 div 4
               else: TitleButtonCellH * TitleButtonZoom
    emitSprite(commands, result, maxCommands, view.titleButtons,
               srcX, srcY, TitleButtonCellW, TitleButtonCellH,
               dstX, buttonY, dstW, dstH)

  # Footer hint above the button row (vanilla has no footer; the port does).
  # It appears once titleInPosition releases input, so it never advertises a
  # control the flow is still ignoring.
  if view.ready:
    let hint = TitleHint
    let hintW = int(uiTextWidth(hint.cstring, cint(2)))
    let hintX = (view.screenWidth - hintW) div 2
    let hintY = buttonY - 34
    result = uiText(commands, result, maxCommands, cint(hintX + 1),
                    cint(hintY + 1), hint.cstring, cint(2), TextShadow)
    result = uiText(commands, result, maxCommands, cint(hintX), cint(hintY),
                    hint.cstring, cint(2), HintColor)
