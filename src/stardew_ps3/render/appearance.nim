## Farmer appearance atlas. Stardew composes a farmer from a base body plus
## pants, shirt and hair layers, each with its own texture, palette and draw
## offset. The MVP renderer has one player texture slot, so this module packs
## the idle frame of every layer into a small atlas at startup.

import ./texture
import ../sim/model

const
  AtlasWidth* = 64
  AtlasHeight* = 128
  BaseUpX* = 0
  BaseSideX* = 16
  BaseDownX* = 32
  PantsY* = 32
  ShirtY* = 64
  HairY* = 96

type
  FarmerAppearance* = object
    texture*: Texture
    hasBase*: bool
    hasPants*: bool
    hasShirt*: bool
    hasHair*: bool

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

proc composeFarmerAppearance*(textureDirectory: string,
                              farmer: FarmerState): FarmerAppearance =
  ## Builds an atlas holding the three idle facings for the base, pants, shirt
  ## and hair layers. Textures whose index is absent are left transparent.
  let base = loadTexture(textureDirectory & "Characters_Farmer_farmer_base.rgba")
  if base.width <= 0:
    return
  result.texture = blankTexture(AtlasWidth, AtlasHeight)
  result.texture.blit(BaseUpX, 0, 16, 32, base, 0, 0, 0xFFFFFF'u32)
  result.texture.blit(BaseSideX, 0, 16, 32, base, 0, 32, 0xFFFFFF'u32)
  result.texture.blit(BaseDownX, 0, 16, 32, base, 0, 64, 0xFFFFFF'u32)
  result.hasBase = true

  let pants = loadTexture(textureDirectory & "Characters_Farmer_pants.rgba")
  if farmer.pantsIndex >= 0 and pants.width > 0:
    let blockX = (farmer.pantsIndex mod 10) * 192 +
      (if farmer.female: 96 else: 0)
    let blockY = (farmer.pantsIndex div 10) * 688
    var copied = false
    for i, frameY in [0, 32, 64]:
      if blockX + 16 <= pants.width and blockY + frameY + 32 <= pants.height:
        result.texture.blit([BaseUpX, BaseSideX, BaseDownX][i], PantsY,
                            16, 32, pants, blockX, blockY + frameY,
                            farmer.pantsColor)
        copied = true
    result.hasPants = copied

  if farmer.shirtIndex >= 0:
    let shirts = loadTexture(textureDirectory & "Characters_Farmer_shirts.rgba")
    if shirts.width > 0:
      let spriteX = (farmer.shirtIndex * 8) mod 128
      let spriteY = ((farmer.shirtIndex * 8) div 128) * 32
      var copied = false
      for i, offsetY in [0, 8, 16, 24]:
        if spriteX + 8 <= shirts.width and spriteY + offsetY + 8 <= shirts.height:
          result.texture.blit(i * 8, ShirtY, 8, 8, shirts,
                              spriteX, spriteY + offsetY,
                              farmer.shirtColor)
          copied = true
      result.hasShirt = copied

  let hair = loadTexture(textureDirectory & "Characters_Farmer_hairstyles.rgba")
  if farmer.hairIndex >= 0 and hair.width > 0:
    let spriteX = (farmer.hairIndex * 16) mod hair.width
    let blockY = ((farmer.hairIndex * 16) div hair.width) * 96
    var copied = false
    for i, offsetY in [64, 32, 0]:
      if spriteX + 16 <= hair.width and blockY + offsetY + 32 <= hair.height:
        result.texture.blit([BaseUpX, BaseSideX, BaseDownX][i], HairY,
                            16, 32, hair, spriteX, blockY + offsetY,
                            farmer.hairColor)
        copied = true
    result.hasHair = copied
