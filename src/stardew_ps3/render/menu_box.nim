## The vanilla menu box: IClickableMenu.drawTextureBox as a 9-slice.
##
## Vanilla draws every menu chrome box from Game1.menuTexture (= Maps/MenuTiles)
## with a source cell of (0, 256, 60, 60) and a corner of 20 px, nine colour
## quads plus eight shadow quads (IClickableMenu.cs:950-953 and :955-1010). The
## centre cell is one stretched 20x20 region, so the parchment is uniform while
## the border keeps its pixel size.
##
## Coordinates are 720p UI space like the rest of the layout: the caller maps
## them with ui_scale at emission time (or passes the already-mapped rect, see
## the ui scale convention in docs). This module only emits commands.

import bones_rhi
import ./uv

type
  MenuBoxAtlas* = object
    ## One bound MenuTiles atlas. width == 0 means the slot is not bound and
    ## callers fall back to a plain fill.
    slot*, width*, height*: int

const
  MenuBoxSrcX* = 0
  MenuBoxSrcY* = 256
  MenuBoxCell* = 60            ## source cell; the corner is a third of it
  MenuBoxCorner* = 20          ## MenuBoxCell div 3
  MenuBoxShadowOffset* = 8
  MenuBoxShadowAlpha* = 0x66'u32   ## vanilla Color.Black * 0.4

proc emitCell(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
              atlas: MenuBoxAtlas, srcX, srcY, srcW, srcH: int,
              dstX, dstY, dstW, dstH: int, tint: uint32) =
  if index >= maxCommands or dstW <= 0 or dstH <= 0:
    return
  if atlas.width <= 0 or atlas.height <= 0 or atlas.slot < 0:
    return
  let mapped = spriteUv(srcX, srcY, srcW, srcH, atlas.width, atlas.height,
                        RhiUvScale)
  if mapped.u1 <= mapped.u0 or mapped.v1 <= mapped.v0:
    return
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
  command.color = tint
  table[int(index)] = command
  inc index

proc drawMenuBox*(commands: ptr RhiCmd, index, maxCommands: cint,
                  atlas: MenuBoxAtlas, x, y, w, h: int,
                  tint = 0xFFFFFFFF'u32,
                  shadow = true): cint =
  ## Emits the vanilla 9-slice at (x, y, w, h) and returns the new command
  ## count: 9 quads, plus 8 shadow quads when `shadow` (17 in total).
  ## Degenerate boxes (w or h below two corners) are left untouched.
  result = index
  let c = MenuBoxCorner
  if w < 2 * c or h < 2 * c or atlas.width <= 0:
    return
  let sx = MenuBoxSrcX
  let sy = MenuBoxSrcY
  if shadow:
    let s = MenuBoxShadowOffset
    let st = (MenuBoxShadowAlpha shl 24) or 0x000000'u32
    # Vanilla draws eight shadow cells, not the top-left corner
    # (IClickableMenu.cs:966-980).
    emitCell(commands, result, maxCommands, atlas, sx + 2 * c, sy, c, c,
             x + w - c + s, y + s, c, c, st)
    emitCell(commands, result, maxCommands, atlas, sx, sy + 2 * c, c, c,
             x + s, y + h - c + s, c, c, st)
    emitCell(commands, result, maxCommands, atlas, sx + 2 * c, sy + 2 * c, c, c,
             x + w - c + s, y + h - c + s, c, c, st)
    emitCell(commands, result, maxCommands, atlas, sx + c, sy, c, c,
             x + c + s, y + s, w - 2 * c, c, st)
    emitCell(commands, result, maxCommands, atlas, sx + c, sy + 2 * c, c, c,
             x + c + s, y + h - c + s, w - 2 * c, c, st)
    emitCell(commands, result, maxCommands, atlas, sx, sy + c, c, c,
             x + s, y + c + s, c, h - 2 * c, st)
    emitCell(commands, result, maxCommands, atlas, sx + 2 * c, sy + c, c, c,
             x + w - c + s, y + c + s, c, h - 2 * c, st)
    emitCell(commands, result, maxCommands, atlas, sx + c, sy + c, c, c,
             x + c + s, y + c + s, w - 2 * c, h - 2 * c, st)
  # The box itself: centre first, then corners and edges
  # (IClickableMenu.cs:981-1008).
  emitCell(commands, result, maxCommands, atlas, sx + c, sy + c, c, c,
           x + c, y + c, w - 2 * c, h - 2 * c, tint)
  emitCell(commands, result, maxCommands, atlas, sx, sy, c, c,
           x, y, c, c, tint)
  emitCell(commands, result, maxCommands, atlas, sx + 2 * c, sy, c, c,
           x + w - c, y, c, c, tint)
  emitCell(commands, result, maxCommands, atlas, sx, sy + 2 * c, c, c,
           x, y + h - c, c, c, tint)
  emitCell(commands, result, maxCommands, atlas, sx + 2 * c, sy + 2 * c, c, c,
           x + w - c, y + h - c, c, c, tint)
  emitCell(commands, result, maxCommands, atlas, sx + c, sy, c, c,
           x + c, y, w - 2 * c, c, tint)
  emitCell(commands, result, maxCommands, atlas, sx + c, sy + 2 * c, c, c,
           x + c, y + h - c, w - 2 * c, c, tint)
  emitCell(commands, result, maxCommands, atlas, sx, sy + c, c, c,
           x, y + c, c, h - 2 * c, tint)
  emitCell(commands, result, maxCommands, atlas, sx + 2 * c, sy + c, c, c,
           x + w - c, y + c, c, h - 2 * c, tint)
