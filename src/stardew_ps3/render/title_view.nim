## Drawing for the title screen slice: the loaded world dimmed behind the
## Stardew Valley sign and a three-row menu.
##
## Emission only. The host keeps the world, the selection and the resolved
## labels; this module turns one flat `TitleView` into rsx2d commands and never
## touches globals, the simulation or the platform shim.
##
## Anchors:
##   * the sign is LooseSprites/logo, drawn centred in the upper third at the
##     vanilla logo scale. TitleMenu uses `pixelZoom` 3 (:58) but shrinks it to
##     2 whenever the viewport is 850 px or shorter (ShouldShrinkLogo,
##     TitleMenu.cs:1266-1269), which is the 720p case this port targets; the
##     draw itself is at :1912.
##   * vanilla's title buttons are sprite buttons from Minigames/TitleButtons.
##     This slice keeps the same vertical menu idea with text rows until that
##     sheet is staged; labels arrive already localised from the host.
##   * the footer is the shared pad catalog (ui/ux_hints), never a literal.

import ../platform/ps3_api
import ../ui/ux_hints
import ./uv

type
  TitleIconTex* = object
    ## Bound logo atlas. width == 0 means the slot is not bound; the sign is
    ## skipped and only the dimmed world and menu remain.
    slot*, width*, height*: int

  TitleView* = object
    screenWidth*, screenHeight*: int
    selected*: int              ## index into items (host clamps)
    items*: seq[string]         ## resolved labels, e.g. "Continue", "Options", "Quit"
    logo*: TitleIconTex

const
  TitleLogoWidth* = 400       ## LooseSprites/logo source width
  TitleLogoHeight* = 220      ## LooseSprites/logo source height
  TitleZoom* = 3              ## TitleMenu.pixelZoom (:58)
  TitleShrinkHeight* = 850    ## ShouldShrinkLogo threshold (TitleMenu.cs:1266)
  DimAlpha* = 0xA0'u32        ## full-screen darkening over the loaded world
  SelectedPanel* = 0x60C8A060'u32
  SelectedColor* = 0xFFFFF0A0'u32
  ItemColor* = 0xFFFFFFFF'u32
  TextShadow* = 0xC0000000'u32
  HintColor* = 0xFFC0C0C0'u32

## Footer hint resolved once from the catalog so drawing allocates nothing.
let TitleHint = hintText([hintChoose, hintConfirm])

proc titleLogoScale*(screenHeight: int): int =
  ## TitleMenu.ShouldShrinkLogo (TitleMenu.cs:1266-1269): 2 at 850 px or less,
  ## otherwise the full pixelZoom 3. At 1280x720 this yields an 800x440 sign
  ## that fits above the menu; 3 would be 660 px tall and run off the top.
  if screenHeight <= TitleShrinkHeight: 2 else: TitleZoom

proc emitLogoSprite(commands: ptr Rsx2dCmd, index: var cint,
                    maxCommands: cint, logo: TitleIconTex,
                    dstX, dstY, dstW, dstH: int) =
  ## One textured quad for the full 400x220 logo source, using the same
  ## texel-centre UV mapping as the scene so point sampling cannot bleed the
  ## atlas edge.
  if index >= maxCommands or logo.slot < 0 or logo.width <= 0 or logo.height <= 0:
    return
  let mapped = spriteUv(0, 0, TitleLogoWidth, TitleLogoHeight,
                        logo.width, logo.height, Rsx2dUvScale)
  let table = cast[ptr UncheckedArray[Rsx2dCmd]](commands)
  var command = table[int(index)]
  command.kind = Rsx2dTexturedQuadAlpha or
    (uint32(logo.slot + 1) shl Rsx2dTextureSlotShift)
  command.x = int32(dstX)
  command.y = int32(dstY)
  command.w = int32(dstW)
  command.h = int32(dstH)
  command.u0 = mapped.u0
  command.v0 = mapped.v0
  command.u1 = mapped.u1
  command.v1 = mapped.v1
  command.color = 0xFFFFFFFF'u32
  table[int(index)] = command
  inc index

proc drawTitle*(commands: ptr Rsx2dCmd, count, maxCommands: cint,
                view: TitleView): cint =
  ## Darken the loaded world, draw the sign and the text menu, then the footer
  ## hint. Commands are appended in that order; the caller draws the world
  ## first, so the world remains the backdrop.
  result = count
  if view.screenWidth <= 0 or view.screenHeight <= 0 or commands.isNil:
    return

  # Dim the world so text stays legible over any farm/season.
  result = uiBlend(commands, result, maxCommands, 0, 0,
                   cint(view.screenWidth), cint(view.screenHeight),
                   DimAlpha shl 24)

  # Sign: centred horizontally, centred in the upper third vertically.
  let scale = titleLogoScale(view.screenHeight)
  let logoW = TitleLogoWidth * scale
  let logoH = TitleLogoHeight * scale
  let logoX = (view.screenWidth - logoW) div 2
  let logoY = view.screenHeight div 3 - logoH div 2
  emitLogoSprite(commands, result, maxCommands, view.logo,
                 logoX, logoY, logoW, logoH)

  # Menu rows below the sign. Row height and text scale are fixed so the
  # 720p and 1080p layouts share one geometry; only the vertical origin moves.
  let itemScale = 2
  let rowHeight = 44
  let itemsTop = max(logoY + logoH + 24, view.screenHeight div 2 + 16)
  let selected = view.selected
  var rowY = itemsTop
  for i in 0 ..< view.items.len:
    let label = view.items[i]
    let textW = int(uiTextWidth(label.cstring, cint(itemScale)))
    let textX = (view.screenWidth - textW) div 2
    if i == selected:
      result = uiBlend(commands, result, maxCommands,
                       cint(textX - 16), cint(rowY - 4),
                       cint(textW + 32), cint(rowHeight - 4), SelectedPanel)
    result = uiText(commands, result, maxCommands,
                    cint(textX + 2), cint(rowY + 2), label.cstring,
                    cint(itemScale), TextShadow)
    result = uiText(commands, result, maxCommands,
                    cint(textX), cint(rowY), label.cstring,
                    cint(itemScale),
                    (if i == selected: SelectedColor else: ItemColor))
    rowY += rowHeight

  # Footer: the shared catalog renders "D-pad select   Cross confirm".
  let hint = TitleHint
  let hintW = int(uiTextWidth(hint.cstring, cint(2)))
  let hintX = (view.screenWidth - hintW) div 2
  let hintY = view.screenHeight - 40
  result = uiText(commands, result, maxCommands, cint(hintX + 1),
                  cint(hintY + 1), hint.cstring, cint(2), TextShadow)
  result = uiText(commands, result, maxCommands, cint(hintX), cint(hintY),
                  hint.cstring, cint(2), HintColor)
