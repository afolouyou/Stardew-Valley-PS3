## Pure state for the vanilla GameMenu (StardewValley.Menus/GameMenu.cs).
##
## The console host translates pad edges into `GameMenuInput` and applies the
## returned action; this module never touches RSX, input devices or the world.
## Tab order and the 12x3 inventory grid come from `ui/layout.nim`.
##
## Vanilla tab indices (GameMenu.cs:12-52): inventory 0, skills 1, social 2,
## map 3, crafting 4, animals 5, powers 6, collections 7, options 8, exit 9.
## L1/R1 clamp at the ends (GameMenu.cs:250-264); they do not wrap.

import std/options
import ./[inventory, layout, nav]
import ../sim/items

type
  GameMenuTab* = enum
    gmInventory = 0
    gmSkills
    gmSocial
    gmMap
    gmCrafting
    gmAnimals
    gmPowers
    gmCollections
    gmOptions
    gmExit

  GameMenuInput* = object
    ## Edge-triggered actions for one host tick. The host derives these from
    ## the pad press edges, never from held state.
    up*, down*, left*, right*: bool
    confirm*, secondary*, back*: bool
    prevTab*, nextTab*: bool

  GameMenuAction* = enum
    gmaNone
    gmaChanged       ## cursor, tab or held stack changed (host may play a cue)
    gmaClose         ## menu closed normally
    gmaCloseBlocked  ## close pressed with a held stack that has no room
    gmaRequestExit   ## the Exit tab's Quit row was confirmed

  GameMenuState* = object
    open*: bool
    tab*: GameMenuTab
    cursor*: int
    held*: Option[ItemStack]
    ## Transient line shown inside the menu (e.g. the blocked-close refusal).
    ## Runtime only: never saved. The host sets the text and tick count.
    notice*: string
    noticeTicks*: int

const
  GridColumns* = layout.InventoryColumns
  GridRows* = layout.InventoryRows
  GridCapacity* = GridColumns * GridRows

proc tabCount*(): int =
  ord(high(GameMenuTab)) + 1

proc shiftTab*(tab: GameMenuTab, delta: int): GameMenuTab =
  ## L1/R1 clamp at the ends like GameMenu.gamePadButtonHeld
  ## (GameMenu.cs:250-264). R1 stops at the exit tab, L1 at inventory.
  let next = ord(tab) + delta
  GameMenuTab(max(0, min(next, tabCount() - 1)))

proc openMenu*(state: var GameMenuState, tab = gmInventory) =
  state.open = true
  state.tab = tab
  state.cursor = 0
  state.notice = ""
  state.noticeTicks = 0

proc slotLimit*(inv: Inventory): int =
  min(inv.slots.len, GridCapacity)

proc cursorClamp*(state: GameMenuState, inv: Inventory): int =
  let limit = inv.slotLimit
  if limit <= 0: 0
  else: max(0, min(state.cursor, limit - 1))

proc returnHeld*(state: var GameMenuState, inv: var Inventory): bool =
  ## Vanilla keeps the menu open until the cursor stack can go back into the
  ## bag (GameMenu.readyToClose -> InventoryPage.readyToClose). Returns true
  ## when the hand is empty afterwards.
  if state.held.isNone:
    return true
  if inv.add(state.held.get) == 0:
    state.held = none(ItemStack)
    return true
  false

proc closeMenu*(state: var GameMenuState, inv: var Inventory): bool =
  ## Returns false when the held stack cannot be returned; the host must keep
  ## the menu open in that case.
  if not state.returnHeld(inv):
    return false
  state.open = false
  true

proc handle*(state: var GameMenuState, inv: var Inventory,
             input: GameMenuInput): GameMenuAction =
  ## One tick of menu input. Caller passes press edges only; the same helper
  ## covers every tab so the tab strip and the Exit page stay consistent.
  if not state.open:
    return gmaNone

  if state.noticeTicks > 0:
    dec state.noticeTicks
    if state.noticeTicks <= 0:
      state.notice = ""

  if input.back:
    if state.closeMenu(inv):
      return gmaClose
    ## The held stack has no room in the bag. Vanilla keeps the menu open
    ## (GameMenu.readyToClose -> InventoryPage.readyToClose) and the port must
    ## say why instead of swallowing the press.
    return gmaCloseBlocked

  if input.prevTab:
    let target = state.tab.shiftTab(-1)
    if target != state.tab:
      state.tab = target
      state.cursor = 0
      return gmaChanged
    return gmaNone

  if input.nextTab:
    let target = state.tab.shiftTab(1)
    if target != state.tab:
      state.tab = target
      state.cursor = 0
      return gmaChanged
    return gmaNone

  case state.tab
  of gmExit:
    ## Catadora B's 1.6.15 reference: ExitPage has no confirmation. The port
    ## keeps only "Quit game" (Desktop) while it has no title screen; Cross on
    ## the Exit tab therefore quits immediately.
    if input.confirm:
      return gmaRequestExit
    return gmaNone
  of gmInventory:
    if input.up or input.down or input.left or input.right:
      let dCol = (if input.right: 1 else: 0) - (if input.left: 1 else: 0)
      let dRow = (if input.down: 1 else: 0) - (if input.up: 1 else: 0)
      state.cursor = nav.moveGrid(state.cursor, GridColumns, GridRows,
                                  dCol, dRow, wrap = true)
      state.cursor = state.cursorClamp(inv)
      return gmaChanged
    if input.confirm:
      discard inventory.primaryClick(inv, state.held, state.cursor)
      return gmaChanged
    if input.secondary:
      discard inventory.secondaryClick(inv, state.held, state.cursor)
      return gmaChanged
    return gmaNone
  else:
    ## Tabs without a page yet still accept the tab strip; face buttons do
    ## nothing so the host never acts on an unfinished page.
    return gmaNone
