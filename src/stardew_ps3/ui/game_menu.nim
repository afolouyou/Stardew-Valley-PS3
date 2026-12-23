## Pure state for the vanilla GameMenu (StardewValley.Menus/GameMenu.cs).
##
## The console host translates pad edges into `GameMenuInput` and applies the
## returned action; this module never touches RSX, input devices or the world.
## Tab order and the 12x3 inventory grid come from `ui/layout.nim`.
##
## Vanilla tab indices (GameMenu.cs:12-52): inventory 0, skills 1, social 2,
## map 3, crafting 4, animals 5, powers 6, collections 7, options 8, exit 9.
## L1/R1 clamp at the ends (GameMenu.cs:250-264); they do not wrap.
##
## Every page keeps its own cursor/scroll state in `MenuPages`. Pages read
## `MenuData`, a pure snapshot the host builds from real save state
## (ui/menu_data.nim), so this module stays free of the world and the renderer.

import std/options
import ./[inventory, inventory_page, layout, nav, pages_animals,
         pages_collections, pages_common, pages_map, pages_options,
         pages_powers, pages_skills, pages_social]
import ../sim/[containers, equipment, items, model]

export pages_common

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

  GameMenuAction* = enum
    gmaNone
    gmaChanged       ## cursor, tab or held stack changed (host may play a cue)
    gmaOptionChanged ## an Options widget changed; host applies MenuOptions
    gmaClose         ## menu closed normally
    gmaCloseBlocked  ## close pressed with a held stack that has no room
    gmaRequestExit   ## the Exit tab's Quit row was confirmed
    gmaRequestTitle  ## the Exit tab's Title row was confirmed

  MenuPages* = object
    ## Per-tab cursor and scroll state. Recreated when the menu opens, like
    ## vanilla's GameMenu pages.
    skills*: SkillsPageState
    social*: SocialPageState
    map*: MapPageState
    animals*: AnimalsPageState
    powers*: PowersPageState
    collections*: CollectionsPageState

  GameMenuState* = object
    open*: bool
    tab*: GameMenuTab
    cursor*: int
    ## Inventory focus: -1 is the item grid, 0..EquipmentMenuSlots.high the
    ## seven equipment icons, then the trash can and the close button
    ## (ui/inventory_page focus indices). Vanilla handles all of them as
    ## ClickableComponents next to the grid (InventoryPage.cs:71-153).
    equipCursor*: int
    held*: Option[ItemStack]
    ## Transient line shown inside the menu (e.g. the blocked-close refusal).
    ## Runtime only: never saved. The host sets the text and tick count.
    notice*: string
    noticeTicks*: int
    pages*: MenuPages
    options*: MenuOptions

const
  GridColumns* = layout.InventoryColumns
  GridRows* = layout.InventoryRows
  GridCapacity* = GridColumns * GridRows
  ExitRowCount* = 2
  ## ExitPage's two buttons in draw order (ExitPage.cs:20-32): title first,
  ## desktop below. Strings\UI:ExitToTitle / ExitToDesktop.
  ExitRowLabels* = ["Exit to Title", "Exit to Desktop"]
  CraftingVisibleRows* = 8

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
  state.equipCursor = -1
  state.notice = ""
  state.noticeTicks = 0
  state.pages = MenuPages()
  state.options = initMenuOptions()
  if tab == gmExit:
    # Before this lane the Exit tab quit on the first Cross, and desktop is
    # still the last row; keep that default so an accidental Cross never
    # leaves the world. Up selects "Exit to Title".
    state.cursor = ExitRowCount - 1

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

proc handleExitPage(state: var GameMenuState, input: GameMenuInput): GameMenuAction =
  ## ExitPage: two rows (title, desktop). Vanilla asks nothing; the port keeps
  ## both rows because it now has a title screen to return to.
  if input.up or input.down:
    let before = state.cursor
    state.cursor = max(0, min(state.cursor + (if input.down: 1 else: -1),
                             ExitRowCount - 1))
    return if state.cursor != before: gmaChanged else: gmaNone
  if input.confirm:
    return if state.cursor == 0: gmaRequestTitle else: gmaRequestExit
  gmaNone

proc handle*(state: var GameMenuState, farmer: var FarmerState,
             input: GameMenuInput,
             data: MenuData = MenuData()): GameMenuAction =
  ## One tick of menu input with the live farmer. Caller passes press edges
  ## only; the same helper covers every tab so the tab strip and the pages
  ## stay consistent. On the inventory tab the equipment icons are focusable
  ## after the 12x3 grid: Cross equips/unequips with the held stack, Circle
  ## brings an equipped item back to the bag.
  if not state.open:
    return gmaNone

  if state.noticeTicks > 0:
    dec state.noticeTicks
    if state.noticeTicks <= 0:
      state.notice = ""

  if input.back:
    # The Social profile overlay is modal inside the page: Circle closes it
    # before the GameMenu itself (ProfileMenu is its own menu in vanilla).
    if state.tab == gmSocial and state.pages.social.profileOpen:
      if state.pages.social.handleSocial(input, data): return gmaChanged
      return gmaNone
    if state.tab == gmInventory and state.equipCursor >= 0:
      # Back out of the equipment icons to the grid before closing the menu.
      state.equipCursor = -1
      return gmaChanged
    if state.closeMenu(farmer.inventory):
      return gmaClose
    ## The held stack has no room in the bag. Vanilla keeps the menu open
    ## (GameMenu.readyToClose -> InventoryPage.readyToClose) and the port must
    ## say why instead of swallowing the press.
    return gmaCloseBlocked

  if input.prevTab or input.nextTab:
    let target = state.tab.shiftTab(if input.nextTab: 1 else: -1)
    if target != state.tab:
      state.tab = target
      state.cursor = if target == gmExit: ExitRowCount - 1 else: 0
      state.equipCursor = -1
      return gmaChanged
    return gmaNone

  case state.tab
  of gmExit:
    return state.handleExitPage(input)
  of gmInventory:
    if state.equipCursor >= 0:
      # Equipment / trash / close components (InventoryPage.cs:71-153,
      # :573-601). The focus graph lives in ui/inventory_page; Up from an
      # equipment icon returns to the grid, like its vanilla upNeighborID,
      # while the trash and close buttons keep their own vertical link.
      if input.up and focusKind(state.equipCursor) == ifkEquipment:
        state.equipCursor = -1
        return gmaChanged
      let dCol = (if input.right: 1 else: 0) - (if input.left: 1 else: 0)
      let dRow = (if input.down: 1 else: 0) - (if input.up: 1 else: 0)
      if dCol != 0 or dRow != 0:
        let next = moveFocus(state.equipCursor, dCol, dRow)
        if next == InventoryGridFocus:
          state.equipCursor = -1
        elif next != state.equipCursor:
          state.equipCursor = next
        else:
          return gmaNone
        return gmaChanged
      case focusKind(state.equipCursor)
      of ifkEquipment:
        let slot = focusSlot(state.equipCursor).get
        if input.confirm:
          if state.held.isSome:
            let item = state.held.get
            if not slotAccepts(item, slot):
              return gmaNone
            let displaced = farmer.equipment.equipped(slot)
            farmer.equipment.setEquipped(slot, some(item))
            state.held = displaced
            return gmaChanged
          let taken = farmer.equipment.unequipItem(slot)
          if taken.isSome:
            state.held = taken
            return gmaChanged
          return gmaNone
        if input.secondary:
          if state.held.isNone and
             farmer.equipment.equipped(slot).isSome:
            discard inventory.unequipToInventory(farmer, farmer.inventory, slot)
            return gmaChanged
          return gmaNone
      of ifkTrash:
        # InventoryPage.cs:583-586 / Utility.trashItem (Utility.cs:7706-7717):
        # the held stack is deleted, tools and other untrashable items are
        # refused, and an upgraded trash can reclaims 15% of the store price
        # per level into the player's money.
        if input.confirm:
          if state.held.isSome:
            let price = trashReclamationPrice(state.held.get,
                                              farmer.trashCanLevel)
            if trashHeld(state.held):
              if price > 0:
                farmer.money += int64(price)
                state.notice = "Item discarded (+" & $price & "g)"
              else:
                state.notice = "Item discarded"
              state.noticeTicks = 60
              return gmaChanged
          state.notice = "That item cannot be discarded"
          state.noticeTicks = 60
          return gmaNone
      of ifkOrganize:
        # InventoryPage.cs:590-594: the organize button sorts the backpack
        # through ItemGrabMenu.organizeItemsInList.
        if input.confirm:
          organize(farmer.inventory)
          state.notice = "Inventory organized"
          state.noticeTicks = 60
          return gmaChanged
      of ifkClose:
        if input.confirm:
          if state.closeMenu(farmer.inventory):
            return gmaClose
          return gmaCloseBlocked
      of ifkGrid:
        discard
      return gmaNone
    if input.up or input.down or input.left or input.right:
      let limit = farmer.inventory.slotLimit
      if input.down and limit > 0 and
         state.cursor div GridColumns == (limit - 1) div GridColumns:
        # Down off the grid's last row focuses the equipment icons.
        state.equipCursor = 0
        return gmaChanged
      let dCol = (if input.right: 1 else: 0) - (if input.left: 1 else: 0)
      let dRow = (if input.down: 1 else: 0) - (if input.up: 1 else: 0)
      state.cursor = nav.moveGrid(state.cursor, GridColumns, GridRows,
                                  dCol, dRow, wrap = true)
      state.cursor = state.cursorClamp(farmer.inventory)
      return gmaChanged
    if input.confirm:
      discard inventory.primaryClick(farmer.inventory, state.held, state.cursor)
      return gmaChanged
    if input.secondary:
      discard inventory.secondaryClick(farmer.inventory, state.held, state.cursor)
      return gmaChanged
    return gmaNone
  of gmSkills:
    if state.pages.skills.handleSkills(input, data): gmaChanged else: gmaNone
  of gmSocial:
    if state.pages.social.handleSocial(input, data): gmaChanged else: gmaNone
  of gmMap:
    if state.pages.map.handleMap(input, data): gmaChanged else: gmaNone
  of gmAnimals:
    if state.pages.animals.handleAnimals(input, data): gmaChanged else: gmaNone
  of gmPowers:
    if state.pages.powers.handlePowers(input, data): gmaChanged else: gmaNone
  of gmCollections:
    if state.pages.collections.handleCollections(input, data):
      gmaChanged
    else:
      gmaNone
  of gmOptions:
    if state.options.handleOptions(input): gmaOptionChanged else: gmaNone
  of gmCrafting:
    ## Read-only list of learned recipes; the world overlay does the crafting.
    if input.up or input.down:
      let count = max(1, data.learnedCrafting.len)
      state.cursor = max(0, min(state.cursor + (if input.down: 1 else: -1),
                               count - 1))
      return gmaChanged
    gmaNone

proc handle*(state: var GameMenuState, inv: var Inventory,
             input: GameMenuInput,
             data: MenuData = MenuData()): GameMenuAction =
  ## Inventory-only overload kept for callers without a farmer (page tests).
  ## Equipment edits are applied to a temporary farmer and discarded, which
  ## is exactly the old behaviour for this shape.
  var farmer = FarmerState(inventory: inv)
  result = state.handle(farmer, input, data)
  inv = farmer.inventory
