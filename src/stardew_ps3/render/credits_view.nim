## Credits screen drawing.
##
## AboutMenu.draw (StardewValley.Menus/AboutMenu.cs:218-258) in the port's
## 720p UI space: a dark backdrop, a parchment panel, the visible credit
## blocks, page arrows and the version line. Text uses the shared font path;
## image blocks are drawn when the host bound their sheet, otherwise the asset
## name is shown so the page never goes blank.

import bones_rhi

import ../sim/credits
import ../ui/ui_scale
import ./[font, uv]

type
  CreditsTexture* = object
    ## One sheet an image entry can reference. `name` is normalized to '/'.
    name*: string
    slot*: int
    width*, height*: int

  CreditsView* = object
    screenWidth*, screenHeight*: int
    state*: CreditsState
    textures*: seq[CreditsTexture]
    version*: string

const
  CreditsPanelWidth* = 1280
  CreditsPanelHeight* = 700
  CreditsBackdrop = 0xC0000000'u32
  CreditsPanel = 0xFFF4E4C1'u32
  CreditsEdge = 0xFF8A5A2A'u32
  CreditsInk = 0xFF3A2A16'u32

proc fill(cmds: ptr RhiCmd; index, maxCommands: cint; x, y, w, h: int;
          argb: uint32): cint =
  if index >= maxCommands or w <= 0 or h <= 0:
    return index
  cint(uiFill(cmds, int(index), int(maxCommands),
              int32(x), int32(y), int32(w), int32(h), argb))

proc sprite(cmds: ptr RhiCmd; index, maxCommands: cint;
            slot, texW, texH: int; srcX, srcY, srcW, srcH: int;
            dstX, dstY, dstW, dstH: int): cint =
  if index >= maxCommands or slot < 0 or texW <= 0 or texH <= 0 or
     srcW <= 0 or srcH <= 0 or dstW <= 0 or dstH <= 0:
    return index
  let table = cast[ptr UncheckedArray[RhiCmd]](cmds)
  var command = table[int(index)]
  command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, slot)
  command.x = int32(dstX)
  command.y = int32(dstY)
  command.w = int32(dstW)
  command.h = int32(dstH)
  command.color = 0xFFFFFFFF'u32
  let mapped = spriteUv(srcX, srcY, srcW, srcH, texW, texH, RhiUvScale, false)
  command.u0 = mapped.u0
  command.v0 = mapped.v0
  command.u1 = mapped.u1
  command.v1 = mapped.v1
  table[int(index)] = command
  index + 1

proc textureFor(view: CreditsView; asset: string): CreditsTexture =
  for texture in view.textures:
    if texture.name == asset:
      return texture
  CreditsTexture(slot: -1)

proc drawCredits*(cmds: ptr RhiCmd; index, maxCommands: cint;
                  view: CreditsView): cint =
  ## Returns the next free command index.
  result = index
  let screenW = view.screenWidth
  let screenH = view.screenHeight
  result = fill(cmds, result, maxCommands, 0, 0, screenW, screenH,
                CreditsBackdrop)
  let panelW = min(CreditsPanelWidth, max(64, screenW - 40))
  let panelH = min(CreditsPanelHeight, max(64, screenH - 40))
  let panelX = (screenW - panelW) div 2
  let panelY = (screenH - panelH) div 2
  result = fill(cmds, result, maxCommands, uiPx(panelX), uiPx(panelY),
                uiSpan(panelX, panelX + panelW), uiSpan(panelY, panelY + panelH),
                CreditsPanel)
  result = fill(cmds, result, maxCommands, uiPx(panelX), uiPx(panelY),
                uiSpan(panelX, panelX + panelW), uiPx(6), CreditsEdge)
  result = fill(cmds, result, maxCommands, uiPx(panelX),
                uiPx(panelY + panelH - 6), uiSpan(panelX, panelX + panelW),
                uiPx(6), CreditsEdge)

  let contentW = panelW - 64
  let contentH = panelH - 160
  var y = panelY + 96
  let visible = visibleCredits(view.state, contentW, contentH)
  for i in visible:
    let entry = view.state.blocks[i]
    case entry.kind
    of cbText, cbLink:
      if entry.text.len > 0:
        result = textCmds(cmds, result, maxCommands, fontSmall,
                          cint(panelX + 32), cint(y), entry.text,
                          cint(1), creditsColor(entry))
      y += blockHeight(entry, contentW)
    of cbImage:
      let texture = textureFor(view, entry.asset)
      if texture.slot >= 0 and texture.width > 0 and texture.height > 0:
        result = sprite(cmds, result, maxCommands, texture.slot,
                        texture.width, texture.height,
                        entry.srcX, entry.srcY, entry.srcW, entry.srcH,
                        uiPx(panelX + (panelW - entry.srcW * entry.pixelZoom) div 2),
                        uiPx(y),
                        uiSpan(0, entry.srcW * entry.pixelZoom),
                        uiSpan(0, entry.srcH * entry.pixelZoom))
      else:
        result = textCmds(cmds, result, maxCommands, fontSmall,
                          cint(panelX + 32), cint(y),
                          "[image] " & entry.asset, cint(1), CreditsInk)
      y += blockHeight(entry, contentW)
    if i + 1 < view.state.blocks.len and
       view.state.blocks[i + 1].kind != cbImage:
      y += CreditsBlockGap

  # Page arrows (AboutMenu draws the Cursors up/down buttons, :247-254).
  if view.state.index > 0:
    result = textCmds(cmds, result, maxCommands, fontSmall,
                      cint(panelX + panelW - 64), cint(panelY + 32), "^",
                      cint(2), CreditsInk)
  if view.state.index < view.state.blocks.len - 1:
    result = textCmds(cmds, result, maxCommands, fontSmall,
                      cint(panelX + panelW - 64),
                      cint(panelY + panelH - 64), "v", cint(2), CreditsInk)
  if view.version.len > 0:
    result = textCmds(cmds, result, maxCommands, fontSmall,
                      cint(panelX + 16), cint(panelY + panelH - 28),
                      view.version, cint(1), CreditsInk)
  if visible.len > 0 and view.state.index == 0:
    result = textCmds(cmds, result, maxCommands, fontSmall,
                      cint(panelX + panelW - 160),
                      cint(panelY + panelH - 28), "D-pad: page", cint(1),
                      CreditsInk)
