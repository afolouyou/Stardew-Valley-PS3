## Event presentation overlays outside the dialogue box.
##
## Vanilla draws these from Character/GameLocation state, not from the event
## script: NPC.showTextAboveHead (NPC.cs:5206-5223), Character emote bubbles
## (Character.cs updateEmote) and GameLocation.TemporarySprites
## (Event.cs:1264-1296). The VM in sim/event_commands keeps that state; this
## view only turns it into draw commands.
##
## 720p UI space like every other text path (render/font.textCmds).

import bones_rhi

import ./font

type
  EventOverlayView* = object
    ## Screen-space anchor of the actor that owns the bubble.
    actorX*, actorY*: int
    textAboveHead*: string
    emoteId*: int
    shakeX*, shakeY*: int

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
