## Active-buff HUD. Pure presentation: it reads a BuffManager snapshot and
## appends rsx2d commands, exactly like hud_view does for the clock.
##
## Vanilla draws Data/Buffs icons from TileSheets/BuffsIcons through
## BuffsDisplay (BuffsDisplay.cs). The sheet IS staged now
## (build/ps3/run/assets/textures/TileSheets_BuffsIcons.rgba, 49 KiB), but the
## HUD still draws the compact text list: one row per applied buff with a
## coloured marker, the display name and the remaining time.
##
## Why no icons yet (slot policy, RHI_CONTRACT §8): a world scene already owns
## slots 0..11 (Town even uses 5), and 12/13/14 are the overlay pool with one
## owner at a time - MenuChromeSlot 12 while a menu is open, ShopPortraitSlot
## 13 for a shop, FestivalNpcSlot 13 in festivals. The buff HUD draws in every
## one of those states, so binding BuffsIcons there would either fight the
## overlay owner or need a dedicated per-frame slot manager (and a rebind on
## every menu open/close). Until that exists, text keeps the HUD legible and
## costs no texture binding. Buff.iconSheetIndex is already carried for the
## future icon pass.
##
## The layout helpers are pure and unit-tested; the draw pass reuses the
## shared UI font slot.

import bones_rhi
import ../sim/[buffs, mastery]
import ../ui/ui_scale
import ./[font, uv]

type
  BuffHudEntry* = object
    ## One row of the HUD, precomputed from a Buff.
    label*: string
    secondsLeft*: int   ## -1 for an ENDLESS buff
    isDebuff*: bool
    iconIndex*: int     ## Buff.iconSheetIndex into TileSheets/BuffsIcons

const
  BuffRowHeight* = 20     ## 720p UI units per row
  BuffHudMargin* = 16
  BuffMarkerSize* = 10
  BuffIconSize* = 16     ## 720p UI units: one 16x16 sheet cell
  BuffIconRowHeight* = 20
  BuffIconSheetCell* = 16

type
  BuffIconSlotPlan* = object
    ## Whether this frame can draw BuffsIcons or must fall back to text.
    ## Slot 12 is the overlay pool (RHI_CONTRACT §8.3 R2): the menu chrome,
    ## rain pass, title clouds and shop portrait all take it at different
    ## times, so the HUD only borrows it when every one of those is idle.
    useIcons*: bool
    slot*: int
    reason*: string

proc planBuffIconSlot*(menuOpen, shopOpen, festival, titleScreen,
                       rainPass, cinemaOpen: bool,
                       slot = 12, eventOpen = false,
                       dialogueOpen = false,
                       seatOverlay = false): BuffIconSlotPlan =
  ## One owner per slot. `reason` is for logs/tests, never drawn. `eventOpen`
  ## covers the event overlay's TemporaryAnimatedSprite sheet (it may take 12
  ## when nothing else does, render/slots.eventSpriteSlot) and `dialogueOpen`
  ## the speaker portrait pool; both must win over a HUD decoration.
  ## `seatOverlay` is the occupied-chair overlay already bound on the slot
  ## this frame (render/seat_view): its quads are in the world command list,
  ## so rebinding the slot for HUD icons would make them sample the chair art.
  result.slot = slot
  if menuOpen:
    result.reason = "menu"
  elif shopOpen:
    result.reason = "shop"
  elif festival:
    result.reason = "festival"
  elif titleScreen:
    result.reason = "title"
  elif rainPass:
    result.reason = "rain"
  elif cinemaOpen:
    result.reason = "cinema"
  elif eventOpen:
    result.reason = "event"
  elif dialogueOpen:
    result.reason = "dialogue"
  elif seatOverlay:
    result.reason = "seat"
  else:
    result.useIcons = true
    result.reason = "free"

proc buffIconSrcRect*(iconIndex, sheetWidth, sheetHeight: int):
    tuple[x, y, w, h: int] =
  ## Game1.getSourceRectForStandardTileSheet(texture, index, 16, 16): the
  ## sheet is read row-major with as many columns as fit at 16 px.
  if iconIndex < 0 or sheetWidth < BuffIconSheetCell or
     sheetHeight < BuffIconSheetCell:
    return (0, 0, 0, 0)
  let columns = max(1, sheetWidth div BuffIconSheetCell)
  if iconIndex >= columns * max(1, sheetHeight div BuffIconSheetCell):
    return (0, 0, 0, 0)
  (x: (iconIndex mod columns) * BuffIconSheetCell,
   y: (iconIndex div columns) * BuffIconSheetCell,
   w: BuffIconSheetCell, h: BuffIconSheetCell)

proc formatBuffTime*(secondsLeft: int): string =
  ## Buff.getTimeLeft's mm:ss shape (Buff.cs:238-242); ENDLESS has no timer.
  if secondsLeft < 0:
    return "all day"
  let minutes = secondsLeft div 60
  let seconds = secondsLeft mod 60
  $minutes & ":" & (if seconds < 10: "0" else: "") & $seconds

proc buffHudEntries*(manager: BuffManager): seq[BuffHudEntry] =
  ## One entry per applied buff, in application order (BuffManager's
  ## AppliedBuffIds order). Invisible buffs stay hidden like the vanilla HUD,
  ## which only lists visible buffs.
  result = @[]
  for buff in manager.applied:
    if not buff.visible:
      continue
    let label =
      if buff.displayName.len > 0: buff.displayName
      elif buff.id.len > 0: buff.id
      else: "buff"
    result.add BuffHudEntry(label: label, secondsLeft: buff.timeLeftSeconds(),
                            isDebuff: buff.isDebuff,
                            iconIndex: buff.iconSheetIndex)

proc buffHudHeight*(entries: openArray[BuffHudEntry]): int =
  ## 720p UI height of the whole list, zero when empty.
  entries.len * BuffRowHeight

proc emitBuffIcon(commands: ptr RhiCmd, index: cint, maxCommands: cint,
                  slot, sheetWidth, sheetHeight: int,
                  iconIndex, dx, dy, size: int): cint =
  ## One textured 16x16 cell from BuffsIcons. Same encoding as
  ## menu_view.emitMenuSprite; the index only advances on a written command.
  result = index
  if index >= maxCommands:
    return
  let src = buffIconSrcRect(iconIndex, sheetWidth, sheetHeight)
  if src.w <= 0 or src.h <= 0:
    return
  let mapped = spriteUv(src.x, src.y, src.w, src.h, sheetWidth, sheetHeight,
                        RhiUvScale)
  if mapped.u1 <= mapped.u0 or mapped.v1 <= mapped.v0:
    return
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var command = table[int(index)]
  command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, slot)
  command.x = int32(dx)
  command.y = int32(dy)
  command.w = int32(size)
  command.h = int32(size)
  command.u0 = mapped.u0
  command.v0 = mapped.v0
  command.u1 = mapped.u1
  command.v1 = mapped.v1
  command.color = 0xFFFFFFFF'u32
  table[int(index)] = command
  inc result

proc drawBuffHud*(commands: ptr RhiCmd, count, maxCommands: cint,
                  entries: openArray[BuffHudEntry],
                  screenWidth, screenHeight: int,
                  iconSlot = -1, iconSheetWidth = 0,
                  iconSheetHeight = 0): cint =
  ## Draws the list at the top-left, under nothing else the HUD owns (the
  ## clock is top-right, the hotbar bottom-centre). When `iconSlot` is bound
  ## (the host only passes it while planBuffIconSlot says the overlay slot is
  ## free) each row shows its BuffsIcons cell; otherwise it keeps the compact
  ## text row. Returns the new command count, capped by maxCommands.
  result = count
  if entries.len == 0:
    return
  discard beginText(fontSmall)
  let baseY = BuffHudMargin
  let useIcons = iconSlot >= 0 and iconSheetWidth > 0 and iconSheetHeight > 0
  for row, entry in entries:
    let y = baseY + row * BuffRowHeight
    if useIcons:
      let before = result
      result = emitBuffIcon(commands, result, maxCommands, iconSlot,
                            iconSheetWidth, iconSheetHeight, entry.iconIndex,
                            uiPx(BuffHudMargin), uiPx(y + 2), uiPx(BuffIconSize))
      if result == before:
        # The buff has no icon of its own: a coloured marker keeps the row.
        if result < maxCommands:
          let color = if entry.isDebuff: 0xC0D03030'u32 else: 0xC030A030'u32
          result = cint(uiBlend(commands, int(result), int(maxCommands),
                               int32(uiPx(BuffHudMargin)),
                               int32(uiPx(y + 4)),
                               int32(uiPx(BuffMarkerSize)),
                               int32(uiPx(BuffMarkerSize)), color))
      if result >= maxCommands:
        break
      let tint = if entry.isDebuff: 0xFFFFB0B0'u32 else: 0xFFFFFFFF'u32
      result = textCmds(commands, result, maxCommands, fontSmall,
                        cint(BuffHudMargin + BuffIconSize + 4), cint(y),
                        entry.label & "  " & formatBuffTime(entry.secondsLeft),
                        cint(1), tint)
      continue
    if result < maxCommands:
      let color = if entry.isDebuff: 0xC0D03030'u32 else: 0xC030A030'u32
      result = cint(uiBlend(commands, int(result), int(maxCommands),
                           int32(uiPx(BuffHudMargin)),
                           int32(uiPx(y + 4)),
                           int32(uiPx(BuffMarkerSize)),
                           int32(uiPx(BuffMarkerSize)), color))
    if result >= maxCommands:
      break
    let tint = if entry.isDebuff: 0xFFFFB0B0'u32 else: 0xFFFFFFFF'u32
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(BuffHudMargin + BuffMarkerSize + 6), cint(y),
                      entry.label & "  " & formatBuffTime(entry.secondsLeft),
                      cint(1), tint)

const
  MasteryBarWidth* = 120   ## 720p UI units, matching the text row
  MasteryBarHeight* = 8

proc masteryHudLabel*(state: MasteryState): string =
  ## "Mastery 2  4000/20000" while levelling, "Mastery MAX" at level five.
  let progress = masteryProgress(state.exp)
  result = "Mastery "
  if progress.current >= MasteryMaxLevel:
    result.add "MAX"
  else:
    result.add $progress.current & "  " & $progress.intoLevel & "/" & $progress.span

proc drawMasteryHud*(commands: ptr RhiCmd, count, maxCommands: cint,
                     state: MasteryState,
                     buffRows: int,
                     screenWidth, screenHeight: int): cint =
  ## Draws the mastery bar under the buff list (MasteryTrackerMenu.drawBar,
  ## MasteryTrackerMenu.cs:469-513). Hidden until the farmer has any mastery
  ## XP, so an early game HUD is unchanged. Costs one background fill, one
  ## progress fill and one text command.
  result = count
  if state.exp <= 0 and state.claimed == {}:
    return
  let progress = masteryProgress(state.exp)
  let y = BuffHudMargin + buffRows * BuffRowHeight + 6
  let x = BuffHudMargin
  if result < maxCommands:
    result = cint(uiBlend(commands, int(result), int(maxCommands),
                          int32(uiPx(x)), int32(uiPx(y + 14)),
                          int32(uiPx(MasteryBarWidth)),
                          int32(uiPx(MasteryBarHeight)), 0xC0202020'u32))
  if result < maxCommands:
    let filled = int(float64(MasteryBarWidth) * progress.ratio)
    if filled > 0:
      result = cint(uiBlend(commands, int(result), int(maxCommands),
                            int32(uiPx(x)), int32(uiPx(y + 14)),
                            int32(uiPx(filled)),
                            int32(uiPx(MasteryBarHeight)), 0xC03CB450'u32))
  if result < maxCommands:
    discard beginText(fontSmall)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(x), cint(y), masteryHudLabel(state), cint(1),
                      0xFFFFFFFF'u32)
