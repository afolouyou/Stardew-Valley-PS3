## Farmer appearance atlas. Stardew composes a farmer from a base body plus
## pants, shirt and hair layers, each with its own texture, palette and draw
## offset. The MVP renderer has one player texture slot, so this module packs
## the three idle/walk frames of every layer into a small atlas at startup.
##
## Frame mapping comes straight from FarmerSprite: walking animations use
## sprite frames [1,0,2] (down), [7,6,8] (right) and [13,12,14] (up), all at
## 16x32 (FarmerSprite.cs:1183-1211). The source sheet packs six frames per
## row, so those frames land in columns 1/0/2 of rows 0/32/64
## (FarmerSprite.cs:832-834). Idle is always the middle frame (0, 6 or 12).

import std/[options, strutils]
import ./texture
import ../sim/model

const
  ## 128 wide since wave 18: the first 64 columns keep the original
  ## base/pants/hair/shirt stack, and the hat cells (20x20) live at x 64/84/104
  ## in the new bottom band.
  AtlasWidth* = 128
  AtlasHeight* = 320

  ## Atlas columns: one 16px cell per facing.
  BaseUpX* = 0
  BaseSideX* = 16
  BaseDownX* = 32

  ## Walk frames are stacked vertically inside each layer band. Frame 0 is
  ## the first step, frame 1 is the neutral/idle frame, frame 2 the second
  ## step. The renderer maps its 4-phase cycle onto these three cells.
  WalkFrameCount* = 3

  PantsY* = 96
  HairY* = 192
  ShirtY* = 224
  ## Hat band. FarmerRenderer draws a 20x20 hat cell per facing from
  ## Characters/Farmer/hats, offset by facing: up +60, right +20, down 0,
  ## left +40 (FarmerRenderer.cs:639-661, :680, :755).
  HatY* = 256
  HatCell* = 20
  HatUpX* = 64
  HatSideX* = 84
  HatDownX* = 104
  ## Accessory band (glasses, beards...). 16x16 cells from
  ## Characters/Farmer/accessories; the sheet has one row for the up view and
  ## one for the front/side views, so only the up cell skips the +16 row
  ## offset (FarmerRenderer.cs:630, :703, :733, :779).
  AccessoryY* = 288
  AccessoryCell* = 16
  AccessoryUpX* = 64
  AccessorySideX* = 80
  AccessoryDownX* = 96

  ## Source sheet row per facing (FarmerSprite.SourceRect).
  DownRow = 0
  SideRow = 32
  UpRow = 64

  ## Source columns for [step A, idle, step B].
  FrameColumns = [16, 0, 32]

type
  FarmerAppearance* = object
    texture*: Texture
    hasBase*: bool
    hasPants*: bool
    hasShirt*: bool
    hasHair*: bool
    hasHat*: bool
    hasAccessory*: bool

proc darkenBrightness*(c: uint32, brightness: int): uint32 =
  ## FarmerRenderer.changeBrightness (FarmerRenderer.cs:563-569).
  let r = int((c shr 16) and 0xFF)
  let g = int((c shr 8) and 0xFF)
  let b = int(c and 0xFF)
  let blueDelta = if brightness > 0: brightness * 5 div 6
                 else: brightness * 8 div 7
  (uint32(min(255, max(0, r + brightness))) shl 16) or
    (uint32(min(255, max(0, g + brightness))) shl 8) or
    uint32(min(255, max(0, b + blueDelta)))

proc swapColor*(dst: var Texture, src, dest: uint32) =
  ## Replace every pixel of one RGB colour (FarmerRenderer._SwapColor with the
  ## offset list from _GeneratePixelIndices, FarmerRenderer.cs:318-330, :373-379).
  let fromR = int((src shr 16) and 0xFF)
  let fromG = int((src shr 8) and 0xFF)
  let fromB = int(src and 0xFF)
  let toR = uint8((dest shr 16) and 0xFF)
  let toG = uint8((dest shr 8) and 0xFF)
  let toB = uint8(dest and 0xFF)
  for i in 0 ..< dst.width * dst.height:
    let o = i * 4
    if dst.rgba[o + 3] == 0:
      continue
    if int(dst.rgba[o]) == fromR and int(dst.rgba[o + 1]) == fromG and
       int(dst.rgba[o + 2]) == fromB:
      dst.rgba[o] = toR
      dst.rgba[o + 1] = toG
      dst.rgba[o + 2] = toB

proc rgbAt*(texture: Texture, flatIndex: int): uint32 =
  ## The packed RGB of one flat pixel index.
  if flatIndex < 0 or flatIndex >= texture.width * texture.height:
    return 0
  let o = flatIndex * 4
  (uint32(texture.rgba[o]) shl 16) or (uint32(texture.rgba[o + 1]) shl 8) or
    uint32(texture.rgba[o + 2])

proc blankTexture(width, height: int): Texture =
  result.width = width
  result.height = height
  result.rgba = newSeq[uint8](width * height * 4)

proc blit(dst: var Texture, dstX, dstY, width, height: int,
          src: Texture, srcX, srcY: int, tint: uint32) =
  if src.width <= 0 or src.height <= 0:
    return
  if srcX < 0 or srcY < 0 or srcX + width > src.width or
     srcY + height > src.height:
    return
  let tintR = int((tint shr 16) and 0xFF)
  let tintG = int((tint shr 8) and 0xFF)
  let tintB = int(tint and 0xFF)
  for y in 0 ..< height:
    for x in 0 ..< width:
      let srcOffset = ((srcY + y) * src.width + srcX + x) * 4
      let dstOffset = ((dstY + y) * dst.width + dstX + x) * 4
      let alpha = int(src.rgba[srcOffset + 3])
      if alpha == 0:
        continue
      dst.rgba[dstOffset] =
        uint8((int(src.rgba[srcOffset]) * tintR) div 255)
      dst.rgba[dstOffset + 1] =
        uint8((int(src.rgba[srcOffset + 1]) * tintG) div 255)
      dst.rgba[dstOffset + 2] =
        uint8((int(src.rgba[srcOffset + 2]) * tintB) div 255)
      dst.rgba[dstOffset + 3] = uint8(alpha)

proc facingColumns(): array[3, tuple[col, row: int]] =
  ## [up, side, down] atlas columns with their source row.
  [(BaseUpX, UpRow), (BaseSideX, SideRow), (BaseDownX, DownRow)]

proc composeFarmerAppearance*(textureDirectory: string,
                              farmer: FarmerState): FarmerAppearance =
  ## Builds an atlas holding three walk frames for the base, pants, shirt and
  ## hair layers. Textures whose index is absent are left transparent.
  var base = loadTexture(textureDirectory & "Characters_Farmer_farmer_base.rgba")
  if base.width <= 0:
    return
  result.texture = blankTexture(AtlasWidth, AtlasHeight)
  for facing in facingColumns():
    for frame in 0 ..< WalkFrameCount:
      result.texture.blit(facing.col, frame * 32, 16, 32, base,
                          FrameColumns[frame], facing.row, 0xFFFFFF'u32)
  # ApplyEyeColor (FarmerRenderer.cs:361-371): the eye colours are the pixels
  # at flat indices 276/277 of the base sheet; every matching pixel becomes the
  # player's eye colour and a darkened variant (B += 10 when they coincide).
  var eyeColor = farmer.eyeColor
  var eyeShadow = darkenBrightness(eyeColor, -75)
  if eyeColor == eyeShadow:
    eyeColor = eyeColor + (10'u32 shl 0)
  result.texture.swapColor(rgbAt(base, 276), eyeColor)
  result.texture.swapColor(rgbAt(base, 277), eyeShadow)
  base.rgba = @[]
  result.hasBase = true

  # Farmer.GetDisplayPants falls back to sprite 14 when no pants item exists
  # (Farmer.cs:6086-6092); the item's indexInTileSheet is used otherwise.
  let pantsIndex = if farmer.pantsIndex >= 0: farmer.pantsIndex else: 14
  var pants = loadTexture(textureDirectory & "Characters_Farmer_pants.rgba")
  if pants.width > 0:
    let blockX = (pantsIndex mod 10) * 192 +
      (if farmer.female: 96 else: 0)
    let blockY = (pantsIndex div 10) * 688
    var copied = false
    for facing in facingColumns():
      for frame in 0 ..< WalkFrameCount:
        # Pants reuse the base body's source rect plus the style block offset
        # (FarmerRenderer.cs:862-876).
        result.texture.blit(facing.col, PantsY + frame * 32, 16, 32, pants,
                            blockX + FrameColumns[frame],
                            blockY + facing.row,
                            farmer.pantsColor)
        copied = true
    result.hasPants = copied
  pants.rgba = @[]

  # Farmer.GetDisplayShirt falls back to sprite 209 (male) / 41 (female)
  # (Farmer.cs:6130-6137).
  let shirtIndex =
    if farmer.shirtIndex >= 0: farmer.shirtIndex
    elif farmer.female: 41
    else: 209
  var shirts = loadTexture(textureDirectory & "Characters_Farmer_shirts.rgba")
  if shirts.width > 0:
    let spriteX = (shirtIndex * 8) mod 128
    let spriteY = ((shirtIndex * 8) div 128) * 32
    var copied = false
    # Source rows: down +0, right +8, left +16, up +24
    # (FarmerRenderer.cs:650-762). The atlas stores them in that order.
    for i, offsetY in [0, 8, 16, 24]:
      if spriteX + 8 <= shirts.width and spriteY + offsetY + 8 <= shirts.height:
        result.texture.blit(i * 8, ShirtY, 8, 8, shirts,
                            spriteX, spriteY + offsetY,
                            farmer.shirtColor)
        copied = true
    result.hasShirt = copied
  shirts.rgba = @[]

  # Equipped hat (FarmerRenderer.cs:636-642): the hat item's sprite index
  # selects a 20x20 cell; rows are 4 cells per hat (80 px per facing block).
  let hatIndex =
    if farmer.equipment.hat.isSome:
      let hat = farmer.equipment.hat.get
      if hat.spriteIndex >= 0: hat.spriteIndex
      else:
        try: parseInt(hat.itemId)
        except ValueError: -1
    else: -1
  var hats = loadTexture(textureDirectory & "Characters_Farmer_hats.rgba")
  if hatIndex >= 0 and hats.width >= HatCell and hats.height >= HatCell:
    let cellX = (HatCell * hatIndex) mod hats.width
    let blockY = ((HatCell * hatIndex) div hats.width) * HatCell * 4
    var copied = false
    for entry in [(HatUpX, 60), (HatSideX, 20), (HatDownX, 0)]:
      let destX = entry[0]
      let offsetY = entry[1]
      if cellX + HatCell <= hats.width and
         blockY + offsetY + HatCell <= hats.height:
        result.texture.blit(destX, HatY, HatCell, HatCell, hats,
                            cellX, blockY + offsetY, 0xFFFFFF'u32)
        copied = true
    result.hasHat = copied
  hats.rgba = @[]

  # Accessory (FarmerRenderer.cs:630): 16x16 cell, +16 row for anything but
  # the up view.
  let accessoryIndex = farmer.accessoryIndex
  var accessories =
    loadTexture(textureDirectory & "Characters_Farmer_accessories.rgba")
  if accessoryIndex >= 0 and accessories.width >= AccessoryCell and
     accessories.height >= AccessoryCell:
    let cellX = (AccessoryCell * accessoryIndex) mod accessories.width
    let blockY = ((AccessoryCell * accessoryIndex) div accessories.width) *
                 AccessoryCell * 2
    var copied = false
    for entry in [(AccessoryUpX, 0), (AccessorySideX, 16), (AccessoryDownX, 16)]:
      let destX = entry[0]
      let offsetY = entry[1]
      if cellX + AccessoryCell <= accessories.width and
         blockY + offsetY + AccessoryCell <= accessories.height:
        result.texture.blit(destX, AccessoryY, AccessoryCell, AccessoryCell,
                            accessories, cellX, blockY + offsetY,
                            0xFFFFFF'u32)
        copied = true
    result.hasAccessory = copied
  accessories.rgba = @[]

  let hair = loadTexture(textureDirectory & "Characters_Farmer_hairstyles.rgba")
  if farmer.hairIndex >= 0 and hair.width > 0:
    let spriteX = (farmer.hairIndex * 16) mod hair.width
    let blockY = ((farmer.hairIndex * 16) div hair.width) * 96
    var copied = false
    # Hair rows mirror the body rows: down +0, right +32, up +64
    # (FarmerRenderer.cs:653-675). The world renderer flips the side cell for
    # the left facing.
    for facing in facingColumns():
      if spriteX + 16 <= hair.width and blockY + facing.row + 32 <= hair.height:
        result.texture.blit(facing.col, HairY, 16, 32, hair,
                            spriteX, blockY + facing.row,
                            farmer.hairColor)
        copied = true
    result.hasHair = copied
