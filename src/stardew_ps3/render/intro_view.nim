## Screen-space quads for the ConcernedApe splash, including the poke reaction.
## The output is submission-ordered, in pixels, and free of PS3 ABI: the console
## host turns each quad into one rsx2d command, the same way it consumes
## render/scene's quad list.
##
## Vanilla draws two sprites from `Minigames\TitleButtons` at
## `TitleMenu.pixelZoom = 3` (TitleMenu.cs:58):
##   * the "Developed by ConcernedApe" plaque, 111x60, at
##     `(width / 2, height / 2 - 30 * pixelZoom)` with origin (0,0)
##     (TitleMenu.cs:1977);
##   * the monkey, 85x69, at
##     `(width / 2 - 87 * pixelZoom, height / 2 - 34 * pixelZoom)`
##     (TitleMenu.cs:1981);
## both over the opaque white staminaRect (:1974).
## The x cell alternates between the two columns every 100 ms
## (`logoFadeTimer / 100 % 2`, :1977-1981); `shades` selects the lower monkey
## row with glasses (:1981, drawn at y 375).
##
## The poke reaction (:912-945, :1983-2004) replaces the monkey with one of the
## two face cells (176/260, 375) for 1.5 s, and the rare special reaction
## (:1985-1999) swaps the background for (221,255,198), the plaque for
## (171/282, 563), the monkey for (0/85, 559) and scatters 30 leaf cells from
## Cursors (355 + k*16, 1200).
##
## The bound texture is the FULL Minigames_TitleButtons sheet (400x655): the
## surprise rows live below the 394x139 intro crop. bindIntroTexture loads that
## file; a caller still holding the old crop gets the relative-row fallback so
## the pre-poke art keeps working.

import ./texture
import ../ui/intro

type
  IntroQuadKind* = enum
    introFill
    introSprite

  IntroQuad* = object
    kind*: IntroQuadKind
    slot*: int
    dstX*, dstY*, dstW*, dstH*: int
    srcX*, srcY*, srcW*, srcH*: int
    texW*, texH*: int
    color*: uint32       ## RGB sprite tint, 0xFFFFFFFF for the fill.
    alpha*: uint8        ## 0..255, applied by the blend pass.

const
  ## Full TitleButtons sheet; the intro crop is kept only for old bindings.
  IntroTextureName* = "Minigames_TitleButtons"
  IntroPixelZoom* = 3
  IntroSheetCropY* = 306     ## top row of the old 394x139 crop
  IntroCropHeight* = 139
  IntroCropMaxY* = IntroSheetCropY + IntroCropHeight   ## 445

  MonkeyWidth* = 85
  MonkeyHeight* = 69
  ## Even cell first: `logoFadeTimer / 100 % 2 == 0` picks x 85 (:1981).
  MonkeyFrameX* = [85, 0]
  MonkeyFrameY* = 306
  MonkeyShadesY* = 375       ## glasses row (:1981)

  PlaqueWidth* = 111
  PlaqueHeight* = 60
  ## Even cell first: `171 + 111` = 282 (:1977).
  PlaqueFrameX* = [282, 171]
  PlaqueFrameY* = 311

  ## Surprise cells (:2004 special, :1977-1981 normal faces).
  FaceFrameX* = [176, 260]
  FaceFrameY* = 375
  SurprisePlaqueY* = 563
  SurpriseMonkeyY* = 559
  SurpriseLeafAlpha* = 170
  SurpriseLeafCount* = 30

  IntroWhite* = 0xFFFFFFFF'u32   ## opaque white (:1974)
  SurpriseGreen* = 0xFFDDFFC6'u32 ## new Color(221, 255, 198) (:1987)

proc bindIntroTexture*(bank: var TextureBank, slot: int,
                       textureDirectory: string): bool =
  ## Load the full splash sheet into `slot` and report whether art is
  ## available. The surprise rows (559/563) live below the old intro crop, so
  ## the whole 400x655 sheet is bound even though the normal splash only
  ## samples rows 306..444. `textureDirectory` follows the scene convention and
  ## ends with a slash (`/app_home/assets/textures/`). This only fills the
  ## CPU-side bank; the console host still has to upload the slot to RSX
  ## (ps3_main.uploadTextureBank) before drawing, and clear or rebind it when
  ## the splash ends. An invalid slot or missing file returns false and leaves
  ## the slot untouched, so buildIntroScene keeps painting the white
  ## background.
  if slot < 0 or slot >= bank.len:
    return false
  bank[slot] = loadTexture(textureDirectory & IntroTextureName & ".rgba")
  bank[slot].width > 0 and bank[slot].height > 0

proc introAlphaByte*(alpha: float): uint8 =
  ## 0..1 float to the 8-bit alpha the command struct carries, rounded so a
  ## full-opacity logo stays 255 instead of drifting to 254.
  let clamped =
    if alpha <= 0.0: 0.0
    elif alpha >= 1.0: 1.0
    else: alpha
  uint8(int(clamped * 255.0 + 0.5))

proc introSpriteYOffset(texHeight: int): int =
  ## Full sheet: rows are absolute. Old 394x139 crop: shift the sampled row back
  ## into the crop so the pre-poke art keeps working.
  if texHeight > 0 and texHeight <= IntroCropMaxY: IntroSheetCropY else: 0

proc addSprite(quads: var seq[IntroQuad], slot, texW, texH: int,
               srcX, srcY, srcW, srcH: int,
               dstX, dstY, dstW, dstH: int,
               alpha = 255'u8, color = 0xFFFFFFFF'u32) =
  if slot < 0 or texW <= 0 or texH <= 0 or srcW <= 0 or srcH <= 0 or
     dstW <= 0 or dstH <= 0 or alpha == 0:
    return
  quads.add IntroQuad(kind: introSprite, slot: slot,
                      dstX: dstX, dstY: dstY, dstW: dstW, dstH: dstH,
                      srcX: srcX, srcY: srcY, srcW: srcW, srcH: srcH,
                      texW: texW, texH: texH, color: color, alpha: alpha)

proc introSpriteQuads*(slot: int, texWidth, texHeight: int,
                       viewportWidth, viewportHeight: int,
                       variant: int, alpha: float,
                       shades = false, sourceYOffset = 0):
    tuple[plaque, monkey: IntroQuad] =
  ## The two logo sprites for one normal frame, positioned like vanilla.
  ## `sourceYOffset` is kept for source compatibility; absolute/cropped rows are
  ## chosen from `texHeight` instead (see introSpriteYOffset).
  let frame = if variant mod 2 == 0: 0 else: 1
  let alphaByte = introAlphaByte(alpha)
  if texWidth <= 0 or texHeight <= 0 or viewportWidth <= 0 or
     viewportHeight <= 0 or alphaByte == 0:
    return
  let originY = introSpriteYOffset(texHeight)
  let plaqueX = viewportWidth div 2
  let plaqueY = viewportHeight div 2 - 30 * IntroPixelZoom
  result.plaque = IntroQuad(
    kind: introSprite, slot: slot,
    dstX: plaqueX, dstY: plaqueY,
    dstW: PlaqueWidth * IntroPixelZoom, dstH: PlaqueHeight * IntroPixelZoom,
    srcX: PlaqueFrameX[frame], srcY: PlaqueFrameY - originY,
    srcW: PlaqueWidth, srcH: PlaqueHeight,
    texW: texWidth, texH: texHeight,
    color: 0xFFFFFFFF'u32, alpha: alphaByte)
  let monkeyX = viewportWidth div 2 - 87 * IntroPixelZoom
  let monkeyY = viewportHeight div 2 - 34 * IntroPixelZoom
  result.monkey = IntroQuad(
    kind: introSprite, slot: slot,
    dstX: monkeyX, dstY: monkeyY,
    dstW: MonkeyWidth * IntroPixelZoom, dstH: MonkeyHeight * IntroPixelZoom,
    srcX: MonkeyFrameX[frame],
    srcY: (if shades: MonkeyShadesY else: MonkeyFrameY) - originY,
    srcW: MonkeyWidth, srcH: MonkeyHeight,
    texW: texWidth, texH: texHeight,
    color: 0xFFFFFFFF'u32, alpha: alphaByte)

proc buildIntroScene*(bank: TextureBank, slot: int, state: IntroState,
                      viewportWidth, viewportHeight: int,
                      shades = false, sourceYOffset = 0,
                      surprisedMs = 0, special = false,
                      leavesSlot = -1): seq[IntroQuad] =
  ## Everything the splash draws this frame, in vanilla order. `surprisedMs`
  ## > 0 switches the monkey to a face cell (or, with `special`, to the green
  ## board and leaf checker); `leavesSlot` points at the Cursors atlas for the
  ## special leaves. Nothing is emitted once the timeline is done, so the caller
  ## can hand the screen to the title on the next tick. Missing art must not
  ## leave stale pixels on screen: an unbound slot still yields the background.
  if state.introDone or viewportWidth <= 0 or viewportHeight <= 0:
    return @[]
  let specialActive = special and surprisedMs > 0
  result.add IntroQuad(kind: introFill, slot: -1,
                       dstX: 0, dstY: 0,
                       dstW: viewportWidth, dstH: viewportHeight,
                       color: (if specialActive: SurpriseGreen else: IntroWhite),
                       alpha: 255)
  if slot < 0 or slot >= bank.len:
    return
  let texture = bank[slot]
  if texture.width <= 0 or texture.height <= 0:
    return
  let originY = introSpriteYOffset(texture.height)
  let alpha = introAlphaByte(state.introLogoAlpha)

  # Special reaction: 30 leaf cells from Cursors behind the board (:1990-1997).
  if specialActive and leavesSlot >= 0 and leavesSlot < bank.len:
    let leaves = bank[leavesSlot]
    if leaves.width > 0 and leaves.height > 0:
      for i in 0 ..< SurpriseLeafCount:
        let col = i mod 6
        let row = i div 6
        let dstX = viewportWidth * (col + 1) div 7 - 8
        let dstY = viewportHeight * row div 5 + 8
        let cell = 355 + ((i * 7) mod 10) * 16
        addSprite(result, leavesSlot, leaves.width, leaves.height,
                  cell, 1200, 16, 16,
                  dstX, dstY, 16 * IntroPixelZoom, 16 * IntroPixelZoom,
                  uint8(SurpriseLeafAlpha))

  if specialActive:
    # Green board + surprised plaque/monkey, cells alternating every 200 ms
    # (`num7 / 200 % 2`, :1998-2000).
    let frame = (surprisedMs div 200) mod 2
    addSprite(result, slot, texture.width, texture.height,
              PlaqueFrameX[frame], SurprisePlaqueY - originY,
              PlaqueWidth, PlaqueHeight,
              viewportWidth div 2, viewportHeight div 2 - 30 * IntroPixelZoom,
              PlaqueWidth * IntroPixelZoom, PlaqueHeight * IntroPixelZoom,
              alpha)
    addSprite(result, slot, texture.width, texture.height,
              MonkeyFrameX[frame], SurpriseMonkeyY - originY,
              MonkeyWidth, MonkeyHeight,
              viewportWidth div 2 - 87 * IntroPixelZoom,
              viewportHeight div 2 - 34 * IntroPixelZoom,
              MonkeyWidth * IntroPixelZoom, MonkeyHeight * IntroPixelZoom,
              alpha)
    return

  let logo = introSpriteQuads(slot, texture.width, texture.height,
                              viewportWidth, viewportHeight,
                              state.introFrameVariant,
                              state.introLogoAlpha, shades)
  if logo.plaque.dstW > 0:
    result.add logo.plaque
  if surprisedMs > 0:
    # Poke: the monkey is replaced by a face cell; the cell flips at the
    # 800/400 ms marks and fades in during the last 200 ms (:2002-2004).
    let faceX = if surprisedMs > 800 or surprisedMs < 400: FaceFrameX[0]
                else: FaceFrameX[1]
    let fade =
      if surprisedMs < 200: introAlphaByte(float(surprisedMs) / 200.0)
      else: 255
    addSprite(result, slot, texture.width, texture.height,
              faceX, FaceFrameY - originY, MonkeyWidth, MonkeyHeight,
              viewportWidth div 2 - 87 * IntroPixelZoom,
              viewportHeight div 2 - 34 * IntroPixelZoom,
              MonkeyWidth * IntroPixelZoom, MonkeyHeight * IntroPixelZoom,
              min(alpha, fade))
  elif logo.monkey.dstW > 0:
    result.add logo.monkey
