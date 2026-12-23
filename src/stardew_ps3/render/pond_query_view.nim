## Drawing for PondQueryMenu (StardewValley.Menus/PondQueryMenu.cs).
##
## The vanilla menu is a 384-wide peach dialogue box with the pond's fish drawn
## as a grid of item icons (min(value, 5) per row, unspawned fish faded to 35%
## black, PondQueryMenu.cs:433-437), the population text, the status line, the
## needed item with its count (:462-470), the golden animal cracker marker
## (:423), and the OK / Empty Pond / Change Netting buttons on the right edge
## (:64-74, :477-479). Emptying asks first in a centred 400 px box with Yes/No
## (:163-176, :487-498).
##
## Emission only: the host fills the view from the pond state and the bound
## atlases. Coordinates are 720p UI space, mapped with uiPx/uiSpan for quads.

import std/options

import bones_rhi

import ./[font, uv]
import ../ui/ui_scale
import ../sim/[items, types]
import ../ui/pond_query

type
  PondTex* = object
    ## One bound atlas (width 0 = not bound, caller keeps the text fallback).
    slot*, width*, height*: int

  PondIcon* = object
    srcX*, srcY*, srcW*, srcH*: int

  PondQueryView* = object
    screenWidth*, screenHeight*: int
    model*: PondQueryModel
    fishName*: string
    fishCount*, maxOccupants*: int
    goldenCracker*: bool
    neededItemId*, outputItemId*: string
    neededItemCount*, outputItemCount*: int
    daysSinceSpawn*, spawnTime*: int
    statusLines*: seq[string]
    confirmText*: string
    ## Atlases and pre-resolved icon cells.
    cursors*: PondTex        ## LooseSprites/Cursors (buttons, check marks)
    objects*: PondTex        ## Maps/springobjects (fish / items)
    fishIcon*, neededIcon*, outputIcon*: Option[PondIcon]

const
  BoxFill* = 0xFFF3E6C8'u32
  BoxBorder* = 0xFF7A4E2D'u32
  BoxRule* = 0xFFC8A060'u32
  TitleInk* = 0xFF3A2410'u32
  BodyInk* = 0xFF4A3018'u32
  DimInk* = 0xFF6A4A28'u32
  FocusBlend* = 0x50D8B060'u32
  Backdrop* = 0x60101018'u32
  ## Cursors cells (PondQueryMenu.cs:64-74, :171-176).
  OkSrcX* = 368        ## getSourceRectForStandardTileSheet(mouseCursors, 46)
  OkSrcY* = 368
  EmptySrcX* = 32
  EmptySrcY* = 384
  NettingSrcX* = 48
  NettingSrcY* = 384
  YesSrcX* = 368       ## tile 46 again for Yes
  YesSrcY* = 368
  NoSrcX* = 384        ## tile 47
  NoSrcY* = 368
  IconCell* = 16
  IconScale* = 4       ## 16 px cells drawn 4x into the 64 px button

proc quad(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
          x, y, w, h: int, argb: uint32) =
  index = cint(uiFill(commands, int(index), int(maxCommands), cint(uiPx(x)),
                      cint(uiPx(y)), cint(uiSpan(x, x + w)),
                      cint(uiSpan(y, y + h)), argb))

proc blend(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
           x, y, w, h: int, argb: uint32) =
  index = cint(uiBlend(commands, int(index), int(maxCommands), cint(uiPx(x)),
                       cint(uiPx(y)), cint(uiSpan(x, x + w)),
                       cint(uiSpan(y, y + h)), argb))

proc emitIcon(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
              tex: PondTex, icon: PondIcon, x, y, w, h: int,
              alpha: uint8 = 255) =
  ## One atlas cell scaled to a destination rect.
  if index >= maxCommands or tex.width <= 0 or tex.height <= 0 or w <= 0 or
     h <= 0 or icon.srcW <= 0 or icon.srcH <= 0:
    return
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var command = table[int(index)]
  command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, tex.slot)
  command.x = int32(uiPx(x))
  command.y = int32(uiPx(y))
  command.w = int32(uiSpan(x, x + w))
  command.h = int32(uiSpan(y, y + h))
  let mapped = spriteUv(icon.srcX, icon.srcY, icon.srcW, icon.srcH,
                       tex.width, tex.height, RhiUvScale)
  command.u0 = mapped.u0
  command.v0 = mapped.v0
  command.u1 = mapped.u1
  command.v1 = mapped.v1
  command.color = (uint32(alpha) shl 24) or 0xFFFFFF'u32
  table[int(index)] = command
  inc index

proc label(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
           x, y: int, text: string, scale = 1, argb = BodyInk) =
  ## Text at 720p UI coordinates (textCmds owns the UI-scale snap).
  if index >= maxCommands or text.len == 0:
    return
  let kind = if scale <= 1: fontSmall else: fontSprite
  index = textCmds(commands, index, maxCommands, kind, cint(x), cint(y), text,
                   cint(vanillaScale(kind, scale)), argb)

proc textUi(text: string, scale = 1): int =
  let kind = if scale <= 1: fontSmall else: fontSprite
  uiScreenWidth(textWidth(kind, text, vanillaScale(kind, scale)))

proc drawPondQuery*(commands: ptr RhiCmd, count, maxCommands: cint,
                    view: PondQueryView): cint =
  ## Emits the whole pond menu. Returns the new command count.
  result = count
  let vw = uiScreenWidth(view.screenWidth)
  let vh = uiScreenHeight(view.screenHeight)
  let hasNeeds = view.neededItemId.len > 0
  let menu = pondMenuRect(vw, vh, hasNeeds)
  # Dim the world behind the box, like every other modal.
  blend(commands, result, maxCommands, 0, 0, vw, vh, Backdrop)
  # Peach dialogue box with a brown frame.
  quad(commands, result, maxCommands, menu.x, menu.y, menu.w, menu.h, BoxFill)
  quad(commands, result, maxCommands, menu.x, menu.y, menu.w, 3, BoxBorder)
  quad(commands, result, maxCommands, menu.x, menu.y + menu.h - 3, menu.w, 3,
       BoxBorder)
  quad(commands, result, maxCommands, menu.x, menu.y, 3, menu.h, BoxBorder)
  quad(commands, result, maxCommands, menu.x + menu.w - 3, menu.y, 3, menu.h,
       BoxBorder)
  quad(commands, result, maxCommands, menu.x + 12, menu.y + 12, menu.w - 24, 1,
       BoxRule)
  # Title above the box, centred (PondQueryMenu.cs:410-412).
  let title = if view.fishName.len > 0: view.fishName else: "Fish Pond"
  label(commands, result, maxCommands,
        menu.x + (menu.w - textUi(title, 2)) div 2, menu.y - 34, title, 2,
        TitleInk)
  # Population line.
  let pop = $view.fishCount & "/" & $view.maxOccupants
  label(commands, result, maxCommands,
        menu.x + (menu.w - textUi(pop)) div 2, menu.y + 24, pop, 1, TitleInk)
  # Fish grid: min(value, 5) per row, unspawned fish faded
  # (PondQueryMenu.cs:433-437). Icons are 48 px at 4x with the vanilla
  # 0.75 menu scale.
  if view.objects.width > 0 and view.fishIcon.isSome:
    let icon = view.fishIcon.get
    let perRow = 5
    let cell = 40
    let shown = min(view.maxOccupants, 25)
    let startX = menu.x + menu.w div 2 - cell * min(shown, perRow) div 2
    for i in 0 ..< shown:
      let col = i mod perRow
      let row = i div perRow
      let x = startX + col * cell
      let y = menu.y + 60 + row * cell
      if i < view.fishCount:
        emitIcon(commands, result, maxCommands, view.objects, icon, x, y,
                 cell - 4, cell - 4)
      else:
        emitIcon(commands, result, maxCommands, view.objects, icon, x, y,
                 cell - 4, cell - 4, alpha = 80)
  # Status lines (species/output/needs/growth).
  var y = menu.y + 60 + 5 * 40 + 8
  for line in view.statusLines:
    label(commands, result, maxCommands, menu.x + 20, y, line, 1, BodyInk)
    y += 24
  # Needed item row with its count (PondQueryMenu.cs:462-470).
  if hasNeeds and view.neededIcon.isSome:
    let icon = view.neededIcon.get
    let ny = menu.y + menu.h - PondNeedsExtraHeight - 28
    emitIcon(commands, result, maxCommands, view.objects, icon,
             menu.x + 20, ny, 32, 32)
    label(commands, result, maxCommands, menu.x + 58, ny + 10,
          view.neededItemId & " x" & $max(1, view.neededItemCount), 1,
          TitleInk)
  # Output item ready.
  if view.outputItemId.len > 0 and view.outputIcon.isSome:
    let icon = view.outputIcon.get
    emitIcon(commands, result, maxCommands, view.objects, icon,
             menu.x + menu.w - 52, menu.y + 24, 32, 32)
    label(commands, result, maxCommands, menu.x + menu.w - 96, menu.y + 24,
          "x" & $max(1, view.outputItemCount), 1, TitleInk)
  # Golden animal cracker marker (:423): the name text stands in for the
  # sprite until its sheet has a slot.
  if view.goldenCracker:
    label(commands, result, maxCommands, menu.x + 20, menu.y + 40,
          "Golden Cracker", 1, 0xFFB8860B'u32)
  # Buttons on the right edge, with the vanilla Cursors cells at 4x.
  let focus = if view.model.confirmingEmpty: 0 else: view.model.selected
  for which in [PondOk, PondEmpty, PondNetting]:
    let r = pondButtonRect(menu, which)
    if focus == which and not view.model.confirmingEmpty:
      blend(commands, result, maxCommands, r.x - 4, r.y - 4, r.w + 8,
            r.h + 8, FocusBlend)
    if view.cursors.width > 0:
      let src = case which
        of PondOk: (OkSrcX, OkSrcY)
        of PondEmpty: (EmptySrcX, EmptySrcY)
        else: (NettingSrcX, NettingSrcY)
      emitIcon(commands, result, maxCommands, view.cursors,
               PondIcon(srcX: src[0], srcY: src[1], srcW: IconCell,
                        srcH: IconCell),
               r.x, r.y, IconCell * IconScale, IconCell * IconScale)
  # Confirmation box (PondQueryMenu.cs:487-498).
  if view.model.confirmingEmpty:
    let textH = 42
    let confirm = pondConfirmRect(vw, vh, textH)
    blend(commands, result, maxCommands, 0, 0, vw, vh, Backdrop)
    quad(commands, result, maxCommands, confirm.x, confirm.y, confirm.w,
         confirm.h, BoxFill)
    quad(commands, result, maxCommands, confirm.x, confirm.y, confirm.w, 3,
         BoxBorder)
    quad(commands, result, maxCommands, confirm.x,
         confirm.y + confirm.h - 3, confirm.w, 3, BoxBorder)
    label(commands, result, maxCommands, confirm.x + 12, confirm.y + 12,
          view.confirmText, 1, TitleInk)
    for yes in [true, false]:
      let b = pondConfirmButtonRect(confirm, yes)
      let selected = (yes and view.model.selected == PondYes) or
                     (not yes and view.model.selected == PondNo)
      if selected:
        blend(commands, result, maxCommands, b.x - 4, b.y - 4, b.w + 8,
              b.h + 8, FocusBlend)
      if view.cursors.width > 0:
        emitIcon(commands, result, maxCommands, view.cursors,
                 PondIcon(srcX: (if yes: YesSrcX else: NoSrcX),
                          srcY: (if yes: YesSrcY else: NoSrcY),
                          srcW: IconCell, srcH: IconCell),
                 b.x, b.y, IconCell * IconScale, IconCell * IconScale)
