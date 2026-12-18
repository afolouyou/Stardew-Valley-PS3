## Texture loading for the converted SDVTEX1 files written by assetdump.
## The file is intentionally trivial so the same loader works on the host and
## on the PS3; no image codec or platform graphics API is involved here.

import std/[strutils, syncio]
import bones_rhi

type
  Texture* = object
    width*: int
    height*: int
    rgba*: seq[uint8]

  TextureBank* = array[RhiTextureSlots, Texture]
  ## Fifteen slots (0..14), matching RHI_TEXTURE_SLOTS in bindings/rhi.h. The first nine are the Farm scene (player, crops, four map
  ## sheets, dirt, buildings/furniture, springobjects); slots 9+ hold UI
  ## atlases (Cursors, MenuTiles) and later NPC portraits/fonts. Each bound
  ## texture lives in RSX memory (not the 128 MiB game heap), so the ceiling
  ## is the 4-bit slot encoding, not resident host memory.

const
  Magic = "SDVTEX1"
  MaxTextureDimension* = 8192
    ## Loader ceiling for an SDVTEX1 header (width/height). It only rejects
    ## corrupt or absurd dimensions; it is NOT a bindability guarantee: the
    ## RSX binds at most 4096 px per dimension (that is why the NPC atlas is
    ## split), so atlas producers must stay under 4096 on both axes. The
    ## value matches the old inline guard and nothing else depends on it
    ## besides loadTexture below.

var textureFailureHook*: proc(path, reason: string) {.nimcall.} = nil
  ## Diagnostics: the PS3 host installs a hook so a failed atlas load records
  ## the path and the stage (open/read/magic/size) instead of failing mute.

proc noteTextureFailure(path, reason: string) =
  if textureFailureHook != nil:
    textureFailureHook(path, reason)

proc loadTexture*(path: string): Texture =
  ## Returns an empty texture when the file is absent or truncated. Callers
  ## should treat width/height 0 as "slot not bound" and skip those quads.
  ##
  ## Streams the file row by row into the padded pixel buffer instead of
  ## reading the whole file into a string first: on the 128 MiB PS3 heap the
  ## old readAll + padded copy peaked at twice the sheet size (a 10 MiB
  ## farmer sheet needed >20 MiB transient) and Town/Mountain ran out of
  ## memory right here (RPCS3 sys_mmapper_allocate_shared_memory ENOMEM).
  var stream: File
  try:
    if not open(stream, path, fmRead):
      noteTextureFailure(path, "open")
      return
  except IOError:
    noteTextureFailure(path, "open")
    return
  defer: close(stream)
  var header: array[15, uint8]
  let gotHeader = stream.readBuffer(addr header[0], header.len)
  const magic = "SDVTEX1"
  if gotHeader < header.len:
    noteTextureFailure(path, "magic/short len=" & $gotHeader)
    return
  for i in 0 ..< magic.len:
    if header[i] != uint8(magic[i]):
      noteTextureFailure(path, "magic/short len=" & $gotHeader)
      return
  let width = int(uint32(header[7]) or (uint32(header[8]) shl 8) or
                  (uint32(header[9]) shl 16) or (uint32(header[10]) shl 24))
  let height = int(uint32(header[11]) or (uint32(header[12]) shl 8) or
                   (uint32(header[13]) shl 16) or (uint32(header[14]) shl 24))
  if width <= 0 or height <= 0 or width > MaxTextureDimension or
     height > MaxTextureDimension:
    noteTextureFailure(path, "dims " & $width & "x" & $height)
    return
  # The RSX takes the texture pitch straight from the width (bones_rhi
  # rsx core: `tex.pitch = tw * 4`) and a linear surface pitch has to be 64-byte
  # aligned, i.e. a multiple of 16 pixels. Atasheets such as the 394-wide
  # TitleButtons crop are not, and the hardware can corrupt or fault on that
  # upload while RPCS3 accepts it. Pad on the right with transparent pixels:
  # source rectangles keep their pixel coordinates, only the normalising width
  # grows.
  let paddedWidth = (width + 15) and not 15
  var tex: Texture
  tex.width = paddedWidth
  tex.height = height
  tex.rgba = newSeq[uint8](paddedWidth * height * 4)
  var row = newSeq[uint8](width * 4)
  for y in 0 ..< height:
    let got = stream.readBuffer(addr row[0], row.len)
    if got < row.len:
      noteTextureFailure(path, "truncated row=" & $y & " got=" & $got &
                         " want=" & $row.len)
      return
    copyMem(addr tex.rgba[y * paddedWidth * 4], addr row[0], row.len)
  result = tex

proc sampleRgba*(texture: Texture, x, y: int,
                 outR, outG, outB, outA: var uint8) =
  if x < 0 or y < 0 or x >= texture.width or y >= texture.height:
    outR = 0
    outG = 0
    outB = 0
    outA = 0
    return
  let offset = (y * texture.width + x) * 4
  outR = texture.rgba[offset]
  outG = texture.rgba[offset + 1]
  outB = texture.rgba[offset + 2]
  outA = texture.rgba[offset + 3]

proc argbWords*(texture: Texture): seq[uint32] =
  ## Packs the SDVTEX1 bytes into the words `rhiSetTextureSlot` expects.
  ##
  ## The contract is one 0xAARRGGBB word per texel (`bindings/rhi.h`), and the
  ## Vulkan backend stores textures as B8G8R8A8_UNORM, so handing it the raw
  ## R,G,B,A byte stream swaps red and blue: a brown shop sign comes out blue
  ## and a dawn sky comes out orange. The PS3 host and the oracle already
  ## converted; the Linux host did not, which is why only the desktop showed
  ## the swap. Convert here so every caller shares one implementation.
  result = newSeq[uint32](texture.width * texture.height)
  for i in 0 ..< result.len:
    let offset = i * 4
    let a = uint32(texture.rgba[offset + 3])
    let r = uint32(texture.rgba[offset])
    let g = uint32(texture.rgba[offset + 1])
    let b = uint32(texture.rgba[offset + 2])
    result[i] = (a shl 24) or (r shl 16) or (g shl 8) or b

proc textureName*(image: string): string =
  ## assetdump replaces both path separators with underscores and strips the
  ## extension, leaving a stable cross-platform file name.
  result = image
  for i in 0 ..< result.len:
    if result[i] == '/' or result[i] == '\\':
      result[i] = '_'
  let dot = result.rfind('.')
  let slash = result.rfind('_')
  if dot > slash and dot + 1 < result.len:
    let extension = result[dot + 1 .. ^1].toLowerAscii
    if extension in ["png", "xnb", "bmp"]:
      result.setLen(dot)
