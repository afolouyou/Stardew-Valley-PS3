## Active-buff HUD. Pure presentation: it reads a BuffManager snapshot and
## appends rsx2d commands, exactly like hud_view does for the clock.
##
## Vanilla draws Data/Buffs icons from TileSheets/BuffsIcons through
## BuffsDisplay (BuffsDisplay.cs). That sheet is not part of the staged assets,
## so the port draws a compact text list instead: one row per applied buff with
## a coloured marker, the display name and the remaining time. The layout
## helpers are pure and unit-tested; the draw pass reuses the shared UI font
## slot, so it adds no texture binding.

import bones_rhi
import ../sim/buffs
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
