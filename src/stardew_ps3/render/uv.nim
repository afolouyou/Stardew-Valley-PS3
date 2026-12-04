## Pure fixed-point UV mapping for atlas sprites. Kept separate from ps3_main so
## the host tests can pin the exact texel each destination pixel samples without
## touching the RSX ABI. The scale is the renderer's PS3_RSX2D_UV_SCALE (4096):
## UV coordinates are integers over [0, scale].

type
  SpriteUv* = object
    u0*, v0*, u1*, v1*: int32

proc spriteUv*(srcX, srcY, srcW, srcH, texW, texH, scale: int,
               flipX = false): SpriteUv =
  ## Map a source rectangle to the fixed-point UV corners of one quad.
  ##
  ## Textures that fit inside the fixed-point range sample texel centers:
  ## (2*i + 1) * scale / (2*size) for the first texel and
  ## (2*(i + extent) - 1) * scale / (2*size) for the last. That leaves half a
  ## texel of headroom on both sides, so the first and last destination pixels
  ## stay inside the source rect under NEAREST even when the texture size does
  ## not divide the UV scale. The old lower bound (src * scale / size)
  ## truncated below the exact edge and sampled the previous atlas cell's last
  ## row/column, which is the 1px seam between map tiles.
  ##
  ## TODO(uv-scale): a texture larger than the 4096 UV range cannot address
  ## individual texels. The NPC atlas is 64x9536; for it (and any other
  ## oversized texture) keep the legacy truncated bounds with an upper inset
  ## until the renderer supports a larger UV scale or float UVs. Near the 4096
  ## limit the fixed-point grid is also too coarse to represent half texels
  ## exactly; the shipped atlases top out at 2256 (Cursors), well inside the
  ## safe range.
  result = SpriteUv()
  if texW <= 0 or texH <= 0 or scale <= 0 or srcW <= 0 or srcH <= 0:
    return
  if texW <= scale and texH <= scale:
    result.u0 = int32(((2 * srcX + 1) * scale) div (2 * texW))
    result.u1 = int32(((2 * (srcX + srcW) - 1) * scale) div (2 * texW))
    result.v0 = int32(((2 * srcY + 1) * scale) div (2 * texH))
    result.v1 = int32(((2 * (srcY + srcH) - 1) * scale) div (2 * texH))
  else:
    ## Legacy path for textures beyond the fixed-point range: truncate the
    ## lower bound and inset only the upper one, exactly as before this helper
    ## existed. See the TODO above before changing it.
    let insetU = (scale + 2 * texW - 1) div (2 * texW)
    let insetV = (scale + 2 * texH - 1) div (2 * texH)
    result.u0 = int32(srcX * scale div texW)
    result.u1 = int32((srcX + srcW) * scale div texW - insetU)
    result.v0 = int32(srcY * scale div texH)
    result.v1 = int32((srcY + srcH) * scale div texH - insetV)
  if flipX:
    swap(result.u0, result.u1)
