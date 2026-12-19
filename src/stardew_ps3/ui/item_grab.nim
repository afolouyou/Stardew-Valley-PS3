## Pure state for the vanilla ItemGrabMenu (StardewValley.Menus/ItemGrabMenu.cs)
## used when opening a Chest. The host translates pad edges into
## ItemGrabInput, applies the returned action and plays cues; this module owns
## no RSX, input device or XML.
##
## Layout mirrors InventoryMenu: 12 columns, the chest grid on top and the
## player's 12x3 bag below (InventoryMenu.cs:78-85, layout.InventoryColumns).
## Chest capacity comes from Chest.GetActualCapacity (Chest.cs:891-906).

import std/options
import ../sim/[containers, items]

type
  GrabFocus* = enum
    gfChest
    gfInventory

  GrabAction* = enum
    gaNone
    gaChanged      ## cursor/held stack/moved item: the host plays a cue
    gaOrganized    ## the chest was sorted (Square)
    gaTookAll      ## chest contents moved to the bag (R1)
    gaFilled       ## bag stacks merged into the chest (FillOutStacks)
    gaTrashed      ## the held stack was deleted through the trash can
    gaClose        ## menu closed

  ItemGrabInput* = object
    up*, down*, left*, right*: bool
    confirm*: bool      ## Cross: pick up / put down a whole stack
    secondary*: bool    ## Square on the world, right click semantics: one item
    organize*: bool     ## the organize button
    takeAll*: bool      ## fill the bag from the chest
    fillStacks*: bool   ## merge the bag into matching chest stacks
    trash*: bool        ## Delete / trash can: delete the held stack
    back*: bool         ## Circle / Start
    prevPage*, nextPage*: bool  ## L1/R1 switch between the two grids

  ItemGrabState* = object
    open*: bool
    ## Which chest (index into GameSave.chests) this menu edits.
    chestIndex*: int
    focus*: GrabFocus
    cursor*: int
    held*: Option[ItemStack]
    notice*: string
    noticeTicks*: int

const
  Columns* = 12

proc chestRows*(chest: Inventory): int =
  ## InventoryMenu rows for the chest grid: capacity / 12.
  (max(1, chest.slots.len) + Columns - 1) div Columns

proc openGrab*(state: var ItemGrabState, chestIndex: int) =
  state = ItemGrabState(open: true, chestIndex: chestIndex,
                        focus: gfChest, cursor: 0)

proc closeGrab*(state: var ItemGrabState) =
  state.open = false
  state.held = none(ItemStack)
  state.notice = ""

proc activeInventory*(state: ItemGrabState, chest: var Inventory,
                      player: var Inventory): ptr Inventory =
  ## Pointer to the grid the cursor is in. Callers keep both vars alive.
  if state.focus == gfChest: addr chest else: addr player

proc activeCapacity*(state: ItemGrabState, chest, player: Inventory): int =
  if state.focus == gfChest: chest.slots.len else: player.slots.len

proc clampCursor*(state: var ItemGrabState, chest, player: Inventory) =
  let capacity = state.activeCapacity(chest, player)
  if capacity <= 0:
    state.cursor = 0
  else:
    state.cursor = max(0, min(state.cursor, capacity - 1))

proc moveCursor*(state: var ItemGrabState, chest, player: Inventory,
                 dx, dy: int) =
  let capacity = state.activeCapacity(chest, player)
  if capacity <= 0:
    return
  let rows = (capacity + Columns - 1) div Columns
  var col = state.cursor mod Columns
  var row = state.cursor div Columns
  col = max(0, min(Columns - 1, col + dx))
  row = max(0, min(rows - 1, row + dy))
  state.cursor = min(capacity - 1, row * Columns + col)

proc returnHeld*(state: var ItemGrabState, chest, player: var Inventory): bool =
  ## On close vanilla hands the held stack back (ItemGrabMenu's exit
  ## behaviour): try the bag first, then the chest. Returns false when it fits
  ## nowhere, in which case the menu stays open with a notice.
  if state.held.isNone:
    return true
  let item = state.held.get
  let remainder = player.add(item)
  if remainder == 0:
    state.held = none(ItemStack)
    return true
  var leftover = item
  leftover.stack = remainder
  let chestRemainder = chest.add(leftover)
  if chestRemainder == 0:
    state.held = none(ItemStack)
    return true
  state.notice = "No room for the held item"
  false

proc handleGrab*(state: var ItemGrabState, chest, player: var Inventory,
                 input: ItemGrabInput): GrabAction =
  ## One pad edge. Mutates the chest and bag exactly through the shared
  ## containers rules so the save sees the same stacks the menu draws.
  if not state.open:
    return gaNone
  state.clampCursor(chest, player)
  if input.fillStacks:
    # Checked before the page switch: the host maps it to L1+R1, which would
    # otherwise be read as a grid change first.
    if fillOutStacks(chest, player) > 0:
      return gaFilled
    return gaNone
  if input.prevPage or input.nextPage:
    state.focus = if state.focus == gfChest: gfInventory else: gfChest
    state.cursor = 0
    return gaChanged
  if input.back:
    if not state.returnHeld(chest, player):
      return gaChanged
    state.closeGrab()
    return gaClose
  if input.trash:
    if trashHeld(state.held):
      return gaTrashed
    return gaNone
  if input.organize:
    organize(chest)
    return gaOrganized
  if input.takeAll:
    discard transferAll(chest, player)
    return gaTookAll
  if input.up or input.down or input.left or input.right:
    state.moveCursor(chest, player,
                     (if input.right: 1 else: 0) - (if input.left: 1 else: 0),
                     (if input.down: 1 else: 0) - (if input.up: 1 else: 0))
    return gaChanged
  if input.confirm or input.secondary:
    let inv = state.activeInventory(chest, player)
    if clickSlot(inv[], state.held, state.cursor, one = input.secondary):
      return gaChanged
  gaNone
