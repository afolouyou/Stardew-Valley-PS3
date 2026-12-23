## Event presentation overlays outside the dialogue box.
##
## Vanilla draws these from Character/GameLocation state, not from the event
## script: NPC.showTextAboveHead (NPC.cs:5206-5223), Character emote bubbles
## (Character.cs updateEmote) and GameLocation.TemporarySprites
## (Event.cs:1264-1296). The VM in sim/event_commands keeps that state; this
## view only turns it into draw commands.
##
## 720p UI space like every other text path (render/font.textCmds).

import std/algorithm
import bones_rhi

import ../sim/event_commands
import ./[font, scene]

type
  TempSpriteTexture* = object
    ## One drawable sheet the event sprites can reference. The host fills this
    ## from the bound texture bank: a row sprite uses TileSheets/animations, a
    ## specific sprite its own sheet (LooseSprites/Cursors, Effects/...).
    name*: string
    slot*: int
    width*, height*: int

  EventOverlayView* = object
    ## Screen-space anchor of the actor that owns the bubble.
    actorX*, actorY*: int
    textAboveHead*: string
    emoteId*: int
    shakeX*, shakeY*: int
    ## Live TemporaryAnimatedSprite records from the VM.
    tempSprites*: seq[EventTempSprite]
    tempTextures*: seq[TempSpriteTexture]
    ## Cell size of the default row sheet (TileSheets/animations is 64x64).
    tempCellWidth*, tempCellHeight*: int

const
  DefaultTempSheet* = "TileSheets/animations"

const
  BubbleInk = 0xFFFFFFFF'u32
  BubbleBack = 0xB0101018'u32
  EmoteBack = 0xF0FFFFFF'u32
  EmoteInk = 0xFF202030'u32

proc fill(cmds: ptr RhiCmd; index, maxCommands: cint; x, y, w, h: int;
          argb: uint32): cint =
  if index >= maxCommands or w <= 0 or h <= 0:
    return index
  cint(uiFill(cmds, int(index), int(maxCommands),
              int32(x), int32(y), int32(w), int32(h), argb))

proc emoteSymbol(id: int): string =
  ## Conventional emote meanings (Character.cs emote ids). The real bubble is
  ## an atlas frame the port does not stage, so the id maps to a glyph.
  case id
  of 8: "..."
  of 12, 20: "?"
  of 16, 24, 56: "!"
  of 28: "X"
  of 32: "<3"
  of 40: "Z"
  else: "!"

proc eventOverlayCmds*(cmds: ptr RhiCmd, index, maxCommands: cint,
                       view: EventOverlayView): cint =
  ## Draw text-above-head then the emote bubble. Returns the new command count.
  result = index
  if view.textAboveHead.len > 0:
    let x = view.actorX + view.shakeX
    let y = view.actorY + view.shakeY - 48
    let w = max(24, view.textAboveHead.len * 8 + 12)
    result = fill(cmds, result, maxCommands, x - 6, y - 2, w, 18, BubbleBack)
    result = textCmds(cmds, result, maxCommands, fontSmall, cint(x), cint(y),
                      view.textAboveHead, cint(1), BubbleInk)
  if view.emoteId > 0:
    let x = view.actorX + view.shakeX + 24
    let y = view.actorY + view.shakeY - 72
    result = fill(cmds, result, maxCommands, x, y, 28, 24, EmoteBack)
    result = textCmds(cmds, result, maxCommands, fontSmall,
                      cint(x + 6), cint(y + 4), emoteSymbol(view.emoteId),
                      cint(1), EmoteInk)

proc tempSpriteDepth(sprite: EventTempSprite): float32 =
  ## A row sprite's default layerDepth is computed from its Y
  ## (TemporaryAnimatedSprite.cs:616-619); explicit depths win.
  if sprite.layerDepth >= 0:
    sprite.layerDepth
  else:
    float32(sprite.y * 64 + sprite.pixelY + 32) / 10000.0'f32

proc tempSpriteQuads*(view: EventOverlayView, cameraX, cameraY: int):
    seq[SceneQuad] =
  ## TemporaryAnimatedSprite draws in layer order (GameLocation draws
  ## TemporarySprites sorted by layerDepth). Each live record becomes one
  ## textured quad; records whose sheet is not bound are skipped, never drawn
  ## with the wrong texture.
  var order = newSeq[int](view.tempSprites.len)
  for i in 0 ..< order.len:
    order[i] = i
  order.sort(proc(a, b: int): int =
    cmp(tempSpriteDepth(view.tempSprites[a]),
        tempSpriteDepth(view.tempSprites[b])))
  for index in order:
    let sprite = view.tempSprites[index]
    let name = if sprite.textureName.len > 0: sprite.textureName
               else: DefaultTempSheet
    var texture: TempSpriteTexture
    var bound = false
    for candidate in view.tempTextures:
      if candidate.name == name:
        texture = candidate
        bound = true
        break
    if not bound or texture.width <= 0 or texture.height <= 0:
      continue
    let src = tempSpriteSourceRect(sprite, view.tempCellWidth,
                                   view.tempCellHeight)
    if src.w <= 0 or src.h <= 0:
      continue
    let scale = if sprite.scale > 0: sprite.scale else: 1.0'f32
    let alpha = max(0.0'f32, min(1.0'f32, sprite.alpha))
    result.add SceneQuad(
      kind: quadSprite, slot: texture.slot,
      dstX: sprite.x * 64 + sprite.pixelX - cameraX,
      dstY: sprite.y * 64 + sprite.pixelY - cameraY,
      dstW: int(float32(src.w) * scale),
      dstH: int(float32(src.h) * scale),
      srcX: src.x, srcY: src.y, srcW: src.w, srcH: src.h,
      texW: texture.width, texH: texture.height,
      color: (if sprite.tint != 0: sprite.tint else: 0xFFFFFF'u32),
      alpha: uint8(alpha * 255.0'f32 + 0.5'f32),
      flipX: sprite.flipped)
