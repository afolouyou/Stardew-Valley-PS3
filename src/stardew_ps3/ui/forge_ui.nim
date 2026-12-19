## Pure state for the four Clint/Robin station menus: the Forge, the Geode
## anvil, the Dye pots and the sewing machine (Tailoring).
##
## The host translates pad edges into ForgeInput, moves items between the
## player inventory and the station's slots on the returned events, and hands
## the state to render/forge_view. Nothing here touches RSX, textures, the map
## or XML.
##
## Vanilla anchors:
##   ForgeMenu.cs        forge/enchant/unforge slots and the 1600 ms craft
##   GeodeMenu.cs        one geode slot, 25g, the 2700 ms crack
##   DyeMenu.cs          six colour pots
##   TailoringMenu.cs    two ingredient slots and the equipment icons

import std/options
import ../sim/items

type
  ForgeStationKind* = enum
    fskForge, fskGeode, fskDye, fskTailor

  ForgeInput* = object
    ## Press edges only.
    up*, down*, left*, right*, confirm*, cancel*, action*, prev*, next*: bool

  ForgeEventKind* = enum
    fekNone
    fekChanged
    fekPlace          ## inventoryIndex moved into slotIndex
    fekReturnAll      ## move every slot back to the inventory, then clear
    fekClose
    fekAction         ## craft / crack / dye / tailor
    fekUnforge

  ForgeEvent* = object
    kind*: ForgeEventKind
    inventoryIndex*: int
    slotIndex*: int

  ForgeUiState* = object
    open*: bool
    kind*: ForgeStationKind
    ## Ingredient slots: 2 for the Forge/Tailoring, 1 for geodes, 6 for dye.
    slots*: array[8, Option[ItemStack]]
    slotCount*: int
    ## Inventory grid cursor (12 columns, like the bag).
    invCursor*: int
    ## The crafting / cracking animation in fixed-step ticks. The action is
    ## accepted while it runs, but the result is only applied at zero.
    busyTicks*: int
    result*: Option[ItemStack]
    message*: string
    messageTicks*: int
    ## Dye palette index the player cycles with L1/R1.
    colorIndex*: int

const
  InventoryColumns* = 12
  ForgeCraftTicks* = 100   ## 1600 ms at 60 Hz (ForgeMenu.cs:55)
  GeodeCrackTicks* = 162   ## 2700 ms at 60 Hz (GeodeMenu.cs:106)

proc slotCountFor*(kind: ForgeStationKind): int =
  case kind
  of fskForge, fskTailor: 2
  of fskGeode: 1
  of fskDye: 6

proc openForgeUi*(state: var ForgeUiState, kind: ForgeStationKind) =
  state = ForgeUiState(open: true, kind: kind, slotCount: slotCountFor(kind))

proc setForgeMessage*(state: var ForgeUiState, message: string) =
  state.message = message
  state.messageTicks = 180

proc firstFilled*(state: ForgeUiState): int =
  for i in 0 ..< state.slotCount:
    if state.slots[i].isSome:
      return i
  -1

proc firstEmpty*(state: ForgeUiState): int =
  for i in 0 ..< state.slotCount:
    if state.slots[i].isNone:
      return i
  -1

proc clearSlots*(state: var ForgeUiState) =
  for i in 0 ..< state.slots.len:
    state.slots[i] = none(ItemStack)

proc slotsFilled*(state: ForgeUiState): bool =
  state.firstFilled() >= 0

proc tickForgeUi*(state: var ForgeUiState) =
  ## Fixed-step timers. The host calls it once per simulation step.
  if state.messageTicks > 0:
    dec state.messageTicks
    if state.messageTicks == 0:
      state.message = ""
  if state.busyTicks > 0:
    dec state.busyTicks

proc handleForgeInput*(state: var ForgeUiState, input: ForgeInput,
                       inventory: Inventory): ForgeEvent =
  ## One tick of station input. D-pad walks the 12-wide bag grid; Cross drops
  ## the selected stack into the next free slot; Square runs the action; L1/R1
  ## unforges (Forge) or cycles the dye colour; Circle returns the slots and
  ## then closes.
  if not state.open:
    return ForgeEvent(kind: fekNone)
  if state.busyTicks > 0:
    return ForgeEvent(kind: fekNone)
  if input.up:
    state.invCursor = max(0, state.invCursor - InventoryColumns)
    return ForgeEvent(kind: fekChanged)
  if input.down:
    state.invCursor = min(max(0, inventory.slots.len - 1),
                          state.invCursor + InventoryColumns)
    return ForgeEvent(kind: fekChanged)
  if input.left:
    state.invCursor = max(0, state.invCursor - 1)
    return ForgeEvent(kind: fekChanged)
  if input.right:
    state.invCursor = min(max(0, inventory.slots.len - 1), state.invCursor + 1)
    return ForgeEvent(kind: fekChanged)
  if input.confirm:
    if state.invCursor < 0 or state.invCursor >= inventory.slots.len or
       inventory.slots[state.invCursor].isNone:
      return ForgeEvent(kind: fekNone)
    var target = state.firstEmpty()
    if target < 0:
      target = state.slotCount - 1
    state.slots[target] = inventory.slots[state.invCursor]
    return ForgeEvent(kind: fekPlace, inventoryIndex: state.invCursor,
                      slotIndex: target)
  if input.action:
    return ForgeEvent(kind: fekAction)
  if input.prev or input.next:
    case state.kind
    of fskForge:
      return ForgeEvent(kind: fekUnforge)
    of fskDye:
      let step = if input.next: 1 else: -1
      state.colorIndex = ((state.colorIndex + step) mod 6 + 6) mod 6
      return ForgeEvent(kind: fekChanged)
    else:
      discard
  if input.cancel:
    if state.slotsFilled():
      return ForgeEvent(kind: fekReturnAll)
    state.open = false
    return ForgeEvent(kind: fekClose)
  ForgeEvent(kind: fekNone)
