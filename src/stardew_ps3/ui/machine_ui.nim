## Pure per-machine presentation state: phase, progress, label/status text and
## the sprite frame choice. No PS3 ABI, no RSX and no save mutation, so the host
## suite can pin every rule before the console host draws anything.
##
## The whole state comes from three Object fields the save already carries:
## `heldObject` (Object.cs:403-404), `readyForHarvest` (Object.cs:391-392) and
## `minutesUntilReady` (Object.cs:414-415, property :770-780). Vanilla only
## flips them from `minutesElapsed` (Object.cs:4943-4981), fed by the location's
## ten-minute tick (GameLocation.cs:13647-13658).
##
## Vanilla has no machine status text: a ready machine draws the "!" bubble and
## wobbles (Object.cs:5605-5615, :5271-5299). The label/status strings here are
## port-side presentation for the same state, while the sprite frame choice is
## the vanilla one (Object.cs:5505-5522).
##
## This module draws no button hint. The prompt footer belongs to the shared pad
## catalog (ui/ux_hints), so if a label ever needs one it must be taken from
## `hintText`/`flowHintText` there instead of a literal here.

import std/options

type
  MachinePhase* = enum
    machineEmpty        ## no held object; nothing is being produced
    machineProcessing   ## held object, output not ready yet
    machineReady        ## readyForHarvest: the output can be collected

  MachineSnapshot* = object
    ## The machine fields of one `Object` as read from the save (or from a
    ## future sim machine state). The defaults describe a big craftable that has
    ## never produced anything; vanilla writes -1 instead when it clears a
    ## machine (Object.cs:1425-1426, :1854) or loads a hopper (:2036).
    hasHeldObject*: bool
    readyForHarvest*: bool
    minutesUntilReady*: int

  MachineSpriteData* = object
    ## Optional data columns. The two flags come from Data/Machines
    ## (MachineData.cs:89 and :93); `spriteIndex` is Data/BigCraftables'
    ## SpriteIndex, which becomes the object's parentSheetIndex
    ## (Object.cs:870-874, :872-874). Absent fields mean "the data does not
    ## say", so the caller's object values stay in charge.
    showNextIndexWhileWorking*: bool
    showNextIndexWhenReady*: bool
    spriteIndex*: Option[int]

  MachineFrame* = object
    ## Everything the draw call needs for one machine sprite:
    ## `GetSourceRect(offset, spriteIndex)` (Object.cs:5538, :5656).
    spriteIndex*: int
    offset*: int        ## 0 base cell, 1 next cell
    animated*: bool     ## an animation frame overrode the flag-driven offset

const
  ## "No override" sentinel for the animation frame and incubator offset.
  NoSpriteIndex* = -1
  ## Big-craftable atlas cell and pitch (Object.cs:1087-1090 draws 16x32 cells).
  BigCraftableCellWidth* = 16
  BigCraftableCellHeight* = 32
  ## Port-side status strings (vanilla only draws the ready bubble).
  MachineLabelEmpty* = "Empty"
  MachineLabelProcessing* = "Processing"
  MachineLabelReady* = "Ready"

proc machinePhase*(machine: MachineSnapshot): MachinePhase =
  ## readyForHarvest wins over the timer, and a missing held object always means
  ## empty: vanilla clears `readyForHarvest` when the held object is gone
  ## (Object.cs:2634-2637) and harvesting clears both plus the timer
  ## (Object.cs:4639-4642). A held object whose timer already reached zero is
  ## still processing while `OnlyCompleteOvernight` waits for the new day
  ## (Object.cs:4954-4961), so the timer alone never produces `ready`.
  if not machine.hasHeldObject:
    machineEmpty
  elif machine.readyForHarvest:
    machineReady
  else:
    machineProcessing

proc machineProgress*(machine: MachineSnapshot, totalMinutes: int): float =
  ## Fraction elapsed for a progress bar. Vanilla only stores the remaining
  ## minutes, not the original duration, so the caller supplies the total it
  ## knows from the output rule (Object.cs:2576-2581). Without a positive total
  ## the bar has no meaningful fill and reports 0; an empty machine does too.
  if totalMinutes <= 0:
    return 0.0
  let phase = machine.machinePhase
  if phase == machineEmpty:
    return 0.0
  if phase == machineReady or machine.minutesUntilReady <= 0:
    return 1.0
  if machine.minutesUntilReady >= totalMinutes:
    return 0.0
  float(totalMinutes - machine.minutesUntilReady) / float(totalMinutes)

proc machineLabel*(phase: MachinePhase): string =
  case phase
  of machineEmpty: MachineLabelEmpty
  of machineProcessing: MachineLabelProcessing
  of machineReady: MachineLabelReady

proc formatMinutesRemaining*(minutes: int): string =
  ## In-game clock minutes as an hours/minutes duration, e.g. 130 -> "2h 10m".
  ## Ten-minute clock steps mean the caller normally passes multiples of 10, but
  ## the formatter does not round: the value is what vanilla stores
  ## (Object.cs:4952 decrements by the elapsed minutes).
  if minutes <= 0:
    return "0m"
  let hours = minutes div 60
  let mins = minutes mod 60
  if hours == 0:
    $mins & "m"
  elif mins == 0:
    $hours & "h"
  else:
    $hours & "h " & $mins & "m"

proc machineStatusText*(machine: MachineSnapshot): string =
  ## One line for the tile tooltip. Empty and ready reuse the label; processing
  ## appends the remaining time when the timer is running. An unset or parked
  ## timer shows no ETA rather than a bogus duration.
  let phase = machine.machinePhase
  if phase != machineProcessing:
    return machineLabel(phase)
  if machine.minutesUntilReady <= 0:
    # Timer unset (-1, Object.cs:2036) or parked at 0 while the machine waits
    # for the new day (Object.cs:4954-4961): no meaningful ETA to print.
    return MachineLabelProcessing
  MachineLabelProcessing & " - " &
    formatMinutesRemaining(machine.minutesUntilReady)

proc machineShowNextIndex*(phase: MachinePhase,
                           data: MachineSpriteData): bool =
  ## Which sprite cell the machine wants, from the Data/Machines flags:
  ## working sets it when `ShowNextIndexWhileWorking` (Object.cs:2606-2609),
  ## ready sets it to `ShowNextIndexWhenReady` (Object.cs:4963) and collecting
  ## clears it (Object.cs:4641). An empty machine never shows the next cell.
  case phase
  of machineEmpty: false
  of machineProcessing: data.showNextIndexWhileWorking
  of machineReady: data.showNextIndexWhenReady

proc machineFrame*(phase: MachinePhase, objectSpriteIndex: int,
                   data: MachineSpriteData,
                   showNextIndex = none(bool),
                   animationFrame = NoSpriteIndex,
                   incubatorOffset = NoSpriteIndex): MachineFrame =
  ## Build the draw inputs in vanilla's precedence order (Object.cs:5503-5522):
  ## an active machine animation replaces the offset, an incubator overrides it
  ## from the egg data, then the flag decides 0 or 1. A `showNextIndex` read from
  ## the save is authoritative because vanilla persists it and a live save may
  ## carry a value the derived rule cannot reproduce (an edited save, or a
  ## machine that stopped between ticks).
  result.spriteIndex =
    if data.spriteIndex.isSome: data.spriteIndex.get
    else: objectSpriteIndex
  if animationFrame != NoSpriteIndex:
    result.offset = animationFrame
    result.animated = true
    return
  if phase != machineEmpty and incubatorOffset != NoSpriteIndex:
    result.offset = incubatorOffset
    return
  if showNextIndex.isSome:
    result.offset = if showNextIndex.get: 1 else: 0
  else:
    result.offset = if machineShowNextIndex(phase, data): 1 else: 0

proc machineFrame*(machine: MachineSnapshot, objectSpriteIndex: int,
                   data: MachineSpriteData,
                   showNextIndex = none(bool),
                   animationFrame = NoSpriteIndex,
                   incubatorOffset = NoSpriteIndex): MachineFrame =
  ## Convenience overload for callers that hold the snapshot rather than the
  ## phase. Same rules as the phase-based overload.
  machineFrame(machine.machinePhase, objectSpriteIndex, data, showNextIndex,
               animationFrame, incubatorOffset)

proc machineSourceRect*(frame: MachineFrame,
                        sheetWidth: int): tuple[srcX, srcY: int] =
  ## Atlas cell for `frame` on the big-craftable sheet. Vanilla's
  ## Object.getSourceRectForBigCraftable (Object.cs:1087-1090) lays the cells
  ## on a 16px-pitch grid with 16x32 cells:
  ## `index % (texture.Width / 16) * 16`, `index * 16 / Width * 16 * 2`,
  ## which is `(index / columns) * 32` for every sheet width divisible by 16.
  ## Game1.getSourceRectForStandardTileSheet (Game1.cs:15897-15908) performs the
  ## same row/column split for square cells and is what vanilla uses on 16x16
  ## sheets; big craftables take the 16x32 variant above. Invalid geometry
  ## (width below one cell, negative index) reports (0, 0) instead of a
  ## negative or wrapped rectangle.
  let columns = sheetWidth div BigCraftableCellWidth
  let index = frame.spriteIndex + frame.offset
  if columns <= 0 or index < 0:
    return (0, 0)
  ((index mod columns) * BigCraftableCellWidth,
   (index div columns) * BigCraftableCellHeight)
