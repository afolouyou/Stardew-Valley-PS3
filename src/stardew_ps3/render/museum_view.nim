## Drawing for the museum panel.
##
## The rows are already resolved by the host from the pure models
## (sim/museum) and by ui/museum_ui; this module only paints the page in the
## same chrome as the quest journal. Text-only, so it needs no texture slot
## beyond the font atlas the HUD already uses.

import std/options

import bones_rhi

import ../sim/museum
import ../ui/[museum_ui, ui_scale]
import ./[font, scene, uv]

type
  MuseumTex* = object
    ## One bound atlas; width 0 = not bound (flat fallback).
    slot*, width*, height*: int

  MuseumView* = object
    screenWidth*, screenHeight*: int
    page*: MuseumPage
    title*: string
    subtitle*: string
    rows*: seq[string]
    selected*: int
    notice*: string
    footer*: string
    ## Graphical donation grid (LibraryMuseum.getMuseumDonationBounds,
    ## LibraryMuseum.cs:552-555: x 26, y 5, 22x13) for the donate page.
    ## Drawn with the museum pieces already donated and a highlight on the
    ## next free spot.
    gridPieces*: seq[tuple[x, y: int, itemId: string]]
    ## Per-row reward icon on the rewards page (Data/MuseumRewards items).
    rewardIcons*: seq[Option[tuple[x, y, w, h: int]]]
    freeSpot*: Option[tuple[x, y: int]]
    heldItemId*: string
    objects*: MuseumTex

proc drawMuseumMenu*(commands: ptr RhiCmd, count, maxCommands: cint,
                     view: MuseumView): cint =
  result = count
  let panelW = cint(uiPx(820))
  let panelH = cint(uiPx(560))
  let px = cint((view.screenWidth - int(panelW)) div 2)
  let py = cint((view.screenHeight - int(panelH)) div 2)
  result = cint(uiBlend(commands, int(result), int(maxCommands), px, py,
                        panelW, panelH, 0xE0201810'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px, py,
                       panelW, cint(uiPx(4)), 0xFFC8A060'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px,
                       py + panelH - cint(uiPx(4)), panelW, cint(uiPx(4)),
                       0xFFC8A060'u32))
  discard beginText(fontSprite)
  let titleSize = vanillaScale(fontSprite, 2)
  let rowSize = vanillaScale(fontSmall, 2)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(uiPx(24)), py + cint(uiPx(14)), view.title,
                    cint(titleSize), 0xFFFFE0A0'u32)
  if view.subtitle.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), py + cint(uiPx(48)), view.subtitle,
                      cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)
  var y = py + cint(uiPx(78))
  if view.page == mpDonate:
    # The 22x13 donation grid at 28 px cells (616x364) fits the 820 panel.
    const Cell = 28
    const GridW = MuseumGridWidth * Cell
    const GridH = MuseumGridHeight * Cell
    let gx = int(px) + (int(panelW) - int(uiPx(GridW))) div 2
    let gy = int(y)
    result = cint(uiBlend(commands, int(result), int(maxCommands),
                          cint(gx), cint(gy),
                          cint(uiSpan(0, GridW)), cint(uiSpan(0, GridH)),
                          0x40101010'u32))
    for piece in view.gridPieces:
      if not inDonationBounds(piece.x, piece.y):
        continue
      let cx = gx + uiPx((piece.x - MuseumGridX) * Cell)
      let cy = gy + uiPx((piece.y - MuseumGridY) * Cell)
      var drew = false
      if view.objects.width > 0:
        let src = objectSourceRect(piece.itemId)
        if src.isSome:
          let cell = src.get
          let mapped = spriteUv(cell.x, cell.y, cell.w, cell.h,
                               view.objects.width, view.objects.height,
                               RhiUvScale)
          if mapped.u1 > mapped.u0 and mapped.v1 > mapped.v0:
            let table = cast[ptr UncheckedArray[RhiCmd]](commands)
            var command = table[int(result)]
            command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha,
                                       view.objects.slot)
            command.x = int32(cx)
            command.y = int32(cy)
            command.w = int32(uiSpan(0, Cell))
            command.h = int32(uiSpan(0, Cell))
            command.u0 = mapped.u0
            command.v0 = mapped.v0
            command.u1 = mapped.u1
            command.v1 = mapped.v1
            command.color = 0xFFFFFFFF'u32
            table[int(result)] = command
            inc result
            drew = true
      if not drew:
        result = cint(uiFill(commands, int(result), int(maxCommands),
                             cint(cx), cint(cy), cint(uiSpan(0, Cell)),
                             cint(uiSpan(0, Cell)), 0x60C8A060'u32))
    if view.freeSpot.isSome:
      let spot = view.freeSpot.get
      if inDonationBounds(spot.x, spot.y):
        let cx = gx + uiPx((spot.x - MuseumGridX) * Cell)
        let cy = gy + uiPx((spot.y - MuseumGridY) * Cell)
        result = cint(uiBlend(commands, int(result), int(maxCommands),
                             cint(cx), cint(cy), cint(uiSpan(0, Cell)),
                             cint(uiSpan(0, Cell)), 0x80E0FFC0'u32))
        if view.heldItemId.len > 0 and view.objects.width > 0:
          let src = objectSourceRect(view.heldItemId)
          if src.isSome:
            let cell = src.get
            let mapped = spriteUv(cell.x, cell.y, cell.w, cell.h,
                                 view.objects.width, view.objects.height,
                                 RhiUvScale)
            if mapped.u1 > mapped.u0 and mapped.v1 > mapped.v0:
              let table = cast[ptr UncheckedArray[RhiCmd]](commands)
              var command = table[int(result)]
              command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha,
                                         view.objects.slot)
              command.x = int32(cx)
              command.y = int32(cy)
              command.w = int32(uiSpan(0, Cell))
              command.h = int32(uiSpan(0, Cell))
              command.u0 = mapped.u0
              command.v0 = mapped.v0
              command.u1 = mapped.u1
              command.v1 = mapped.v1
              command.color = 0xC0FFFFFF'u32
              table[int(result)] = command
              inc result
    y = cint(gy + uiPx(GridH) + uiPx(10))
  for index, row in view.rows:
    let color =
      if index == view.selected: 0xFFFFE0A0'u32
      else: 0xFFFFFFFF'u32
    let prefix = if index == view.selected: "> " else: "  "
    var textX = 26
    if view.page == mpRewards and index < view.rewardIcons.len and
       view.rewardIcons[index].isSome and view.objects.width > 0:
      # 16x16 reward item cell at 2x in front of the row.
      let icon = view.rewardIcons[index].get
      let mapped = spriteUv(icon.x, icon.y, icon.w, icon.h, view.objects.width,
                            view.objects.height, RhiUvScale)
      if mapped.u1 > mapped.u0 and mapped.v1 > mapped.v0:
        let table = cast[ptr UncheckedArray[RhiCmd]](commands)
        var command = table[int(result)]
        command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha,
                                   view.objects.slot)
        command.x = int32(px + uiPx(26))
        command.y = int32(y)
        command.w = int32(uiPx(32))
        command.h = int32(uiPx(32))
        command.u0 = mapped.u0
        command.v0 = mapped.v0
        command.u1 = mapped.u1
        command.v1 = mapped.v1
        command.color = 0xFFFFFFFF'u32
        table[int(result)] = command
        inc result
        textX = 66
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(textX)), y, prefix & row,
                      cint(rowSize), color)
    y += cint(uiPx(44))
  if view.notice.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), py + panelH - cint(uiPx(64)),
                      view.notice, cint(vanillaScale(fontSmall, 1)),
                      0xFF80E080'u32)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(uiPx(24)), py + panelH - cint(uiPx(32)),
                    view.footer, cint(vanillaScale(fontSmall, 1)),
                    0xFFB0A898'u32)
