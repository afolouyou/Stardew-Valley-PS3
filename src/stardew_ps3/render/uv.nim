## Pure fixed-point UV mapping for atlas sprites. Kept separate from ps3_main so
## the host tests can pin the exact texel each destination pixel samples without
## touching the RSX ABI. The scale is the renderer's PS3_RSX2D_UV_SCALE (65536):
## UV coordinates are integers over [0, scale].

type
  SpriteUv* = object
    u0*, v0*, u1*, v1*: int32

const
  RhiUvScale* = 65536
    ## Fixed-point UV denominator, RHI_UV_SCALE in bones_rhi/bindings/rhi.h
    ## (:35-36). bones_rhi's Nim API exposes the geometry but not this
    ## constant, so the UV module that already owns the mapping is its home.

proc spriteUv*(srcX, srcY, srcW, srcH, texW, texH, scale: int,
               flipX = false): SpriteUv =
  ## Map a source rectangle to the fixed-point UV corners of one quad.
  ##
  ## Both ends sample texel centers: (2*i + 1) * scale / (2*size) for the
  ## first texel and (2*(i + extent) - 1) * scale / (2*size) for the last.
  ## That leaves half a texel of headroom on both sides, so the first and last
  ## destination pixels stay inside the source rect under NEAREST even when the
  ## texture size does not divide the UV scale. The old lower bound
  ## (src * scale / size) truncated below the exact edge and sampled the
  ## previous atlas cell's last row/column, which is the 1px seam between map
  ## tiles.
  ##
  ## The shared 65536 scale gives at least 1 UV unit per texel for every shipped
  ## atlas (the NPC atlas is 128x4864 after the two-column repack, and map
  ## sheets stay below 8192), so the center mapping stays exact. The command
  ## struct still carries the four int32 fields; the C renderer normalizes with
  ## the same macro.
  result = SpriteUv()
  if texW <= 0 or texH <= 0 or scale <= 0 or srcW <= 0 or srcH <= 0:
    return
  result.u0 = int32(((2 * srcX + 1) * scale) div (2 * texW))
  result.u1 = int32(((2 * (srcX + srcW) - 1) * scale) div (2 * texW))
  result.v0 = int32(((2 * srcY + 1) * scale) div (2 * texH))
  result.v1 = int32(((2 * (srcY + srcH) - 1) * scale) div (2 * texH))
  if flipX:
    swap(result.u0, result.u1)
