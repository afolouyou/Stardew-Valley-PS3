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
import ./font

type
  BuffHudEntry* = object
    ## One row of the HUD, precomputed from a Buff.
    label*: string
    secondsLeft*: int   ## -1 for an ENDLESS buff
    isDebuff*: bool

const
  BuffRowHeight* = 20     ## 720p UI units per row
  BuffHudMargin* = 16
  BuffMarkerSize* = 10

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
                            isDebuff: buff.isDebuff)

proc buffHudHeight*(entries: openArray[BuffHudEntry]): int =
  ## 720p UI height of the whole list, zero when empty.
  entries.len * BuffRowHeight

proc drawBuffHud*(commands: ptr RhiCmd, count, maxCommands: cint,
                  entries: openArray[BuffHudEntry],
                  screenWidth, screenHeight: int): cint =
  ## Draws the list at the top-left, under nothing else the HUD owns (the
  ## clock is top-right, the hotbar bottom-centre). Returns the new command
  ## count. Every emission is capped by maxCommands, so a full FIFO truncates
  ## instead of overflowing.
  result = count
  if entries.len == 0:
    return
  discard beginText(fontSmall)
  let baseY = BuffHudMargin
  for row, entry in entries:
    let y = baseY + row * BuffRowHeight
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
