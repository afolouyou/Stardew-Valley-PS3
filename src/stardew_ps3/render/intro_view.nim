## Screen-space quads for the ConcernedApe splash. The output is
## submission-ordered, in pixels, and free of PS3 ABI: the console host turns
## each quad into one rsx2d command, the same way it consumes render/scene's
## quad list.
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
## row with glasses (:1981, set randomly at :269, and it is part of the save
## seed in vanilla only because TitleMenu construction draws from Game1.random).
##
## The bound texture is the cropped intro atlas (origin row 306 of the sheet,
## 394 px wide) that assetdump writes as Minigames_TitleButtons_intro.rgba.
## A caller that binds the full TitleButtons sheet instead can pass
## `sourceYOffset = IntroSheetCropY`.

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
    color*: uint32       ## RGB sprite tint, 0xFFFFFFFF for the white fill.
    alpha*: uint8        ## 0..255, applied by the blend pass.

const
  ## Logical name before textureName(): assetdump writes the crop as
  ## Minigames_TitleButtons_intro.rgba.
  IntroTextureName* = "Minigames_TitleButtons_intro"
  IntroPixelZoom* = 3
  IntroSheetCropY* = 306     ## atlas row 306 of Minigames/TitleButtons

  MonkeyWidth* = 85
  MonkeyHeight* = 69
  ## Even cell first: `logoFadeTimer / 100 % 2 == 0` picks x 85 (:1981).
  MonkeyFrameX* = [85, 0]
  MonkeyShadesOffsetY* = 69  ## glasses row is one monkey cell lower (:1981)

  PlaqueWidth* = 111
  PlaqueHeight* = 60
  ## Even cell first: `171 + 111` = 282 (:1977).
  PlaqueFrameX* = [282, 171]

  IntroWhite* = 0xFFFFFFFF'u32   ## opaque white ARGB for the background fill

proc bindIntroTexture*(bank: var TextureBank, slot: int,
                       textureDirectory: string): bool =
  ## Load the cropped splash atlas into `slot` and report whether art is
  ## available. `textureDirectory` follows the scene convention and ends with a
  ## slash (`/app_home/assets/textures/`). This only fills the CPU-side bank,
  ## exactly like scene.bindTexture: the console host still has to upload the
  ## slot to RSX (ps3_main.uploadTextureBank) before drawing, and clear or
  ## rebind it when the splash ends. An invalid slot or missing file returns
  ## false and leaves the slot untouched, so buildIntroScene keeps painting the
  ## white background.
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

proc introSpriteQuads*(slot: int, texWidth, texHeight: int,
                       viewportWidth, viewportHeight: int,
                       variant: int, alpha: float,
                       shades = false, sourceYOffset = 0):
    tuple[plaque, monkey: IntroQuad] =
  ## The two logo sprites for one frame, positioned like vanilla. `variant`
  ## comes from ui/intro.introFrameVariant (0 = even cells). Rectangles are
  ## empty (dstW 0) when the atlas, the viewport or the alpha cannot produce a
  ## visible quad, so the caller can filter them out.
  let frame = if variant mod 2 == 0: 0 else: 1
  let alphaByte = introAlphaByte(alpha)
  if texWidth <= 0 or texHeight <= 0 or viewportWidth <= 0 or
     viewportHeight <= 0 or alphaByte == 0:
    return
  let plaqueX = viewportWidth div 2
  let plaqueY = viewportHeight div 2 - 30 * IntroPixelZoom
  result.plaque = IntroQuad(
    kind: introSprite, slot: slot,
    dstX: plaqueX, dstY: plaqueY,
    dstW: PlaqueWidth * IntroPixelZoom, dstH: PlaqueHeight * IntroPixelZoom,
    srcX: PlaqueFrameX[frame], srcY: 311 - IntroSheetCropY + sourceYOffset,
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
    srcY: (if shades: MonkeyShadesOffsetY else: 0) + sourceYOffset,
    srcW: MonkeyWidth, srcH: MonkeyHeight,
    texW: texWidth, texH: texHeight,
    color: 0xFFFFFFFF'u32, alpha: alphaByte)

proc buildIntroScene*(bank: TextureBank, slot: int, state: IntroState,
                      viewportWidth, viewportHeight: int,
                      shades = false, sourceYOffset = 0): seq[IntroQuad] =
  ## Everything the splash draws this frame, in vanilla order: the white
  ## background first, then the plaque, then the monkey (TitleMenu.cs:1974,
  ## :1977, :1981). Nothing is emitted once the timeline is done, so the caller
  ## can hand the screen to the title menu on the next tick. An unbound or
  ## out-of-range slot still yields the white background; missing art must not
  ## leave stale pixels on screen.
  if state.introDone or viewportWidth <= 0 or viewportHeight <= 0:
    return @[]
  result.add IntroQuad(kind: introFill, slot: -1,
                       dstX: 0, dstY: 0,
                       dstW: viewportWidth, dstH: viewportHeight,
                       color: IntroWhite, alpha: 255)
  if slot < 0 or slot >= bank.len:
    return
  let texture = bank[slot]
  let logo = introSpriteQuads(slot, texture.width, texture.height,
                              viewportWidth, viewportHeight,
                              state.introFrameVariant,
                              state.introLogoAlpha, shades, sourceYOffset)
  if logo.plaque.dstW > 0:
    result.add logo.plaque
  if logo.monkey.dstW > 0:
    result.add logo.monkey
