## Wave 17 lane INVENTORY: InventoryPage geometry, equipment focus graph,
## trash/close components and the info lines that mirror InventoryPage.cs.
## Pure host tests, no RSX.

import std/[options, unittest]
import stardew_ps3/ui/[game_menu, inventory_page, layout]
import stardew_ps3/sim/[equipment, items, model]

suite "wave17 inventory: vanilla geometry":
  test "equipment icons sit in the two vanilla columns":
    # InventoryPage.cs:73-151: rings/boots at x+48, hat/shirt/pants at
    # x+48+208, trinket at x+48+280, rows 64 px apart starting at +384.
    check equipmentPosition(0) == (48, 384)   # left ring
    check equipmentPosition(1) == (48, 448)   # right ring
    check equipmentPosition(2) == (48, 512)   # boots
    check equipmentPosition(3) == (256, 384)  # hat
    check equipmentPosition(4) == (256, 448)  # shirt
    check equipmentPosition(5) == (256, 512)  # pants
    check equipmentPosition(6) == (328, 384)  # trinket

  test "trash and close buttons use the InventoryPage offsets":
    # InventoryPage.cs:96 and IClickableMenu.cs:127, page width 880.
    check trashPosition(layout.GameMenuWidth) == (901, 392)
    check closePosition(layout.GameMenuWidth) == (844, -8)
    check (PortraitOffsetX, PortraitOffsetY) == (152, 448)

  test "hotbar labels are 1..9, 0, - and =":
    let labels = [columnLabel(0), columnLabel(1), columnLabel(8), columnLabel(9),
                  columnLabel(10), columnLabel(11)]
    check labels == ["1", "2", "9", "0", "-", "="]

  test "standard tile source walks 16 px cells in reading order":
    let cell = standardTileSource(10, 256, 512)
    check (cell.x, cell.y, cell.w, cell.h) == (160, 0, 16, 16)
    let secondRow = standardTileSource(16, 256, 512)
    check (secondRow.x, secondRow.y) == (0, 16)
    # Past the atlas: an empty rect, never an out-of-bounds UV.
    check standardTileSource(999, 256, 512).w == 0

  test "empty equipment icons map to the vanilla MenuTiles cells":
    check equipmentPlaceholderCell(slotLeftRing) == 41
    check equipmentPlaceholderCell(slotRightRing) == 41
    check equipmentPlaceholderCell(slotBoots) == 40
    check equipmentPlaceholderCell(slotHat) == 42
    check equipmentPlaceholderCell(slotShirt) == 69
    check equipmentPlaceholderCell(slotPants) == 68
    check equipmentPlaceholderCell(slotTrinket) == 70
    check equipmentFilledCell() == 10

  test "numbers are grouped like Utility.getNumberWithCommas":
    check formatWithCommas(0) == "0"
    check formatWithCommas(999) == "999"
    check formatWithCommas(1000) == "1,000"
    check formatWithCommas(1234567) == "1,234,567"
    check formatWithCommas(-2500) == "-2,500"

  test "info column includes total earnings":
    let lines = inventoryInfoLines("Alex", "Test Farm", "Summer 8, Year 1",
                                   500, 1234567)
    check lines.len == 5
    check lines[0] == "Farm: Test Farm"
    check lines[1] == "Current Funds: 500g"
    check lines[2] == "Total Earnings: 1,234,567g"
    check lines[3] == "Summer 8, Year 1"
    check lines[4] == "Alex"

suite "wave17 inventory: equipment focus":
  test "focus indices classify as grid, equipment, trash and close":
    check focusKind(InventoryGridFocus) == ifkGrid
    check focusKind(0) == ifkEquipment
    check focusKind(EquipmentMenuSlots.high) == ifkEquipment
    check focusKind(InventoryTrashFocus) == ifkTrash
    check focusKind(InventoryCloseFocus) == ifkClose
    check focusSlot(3) == some(slotHat)
    check focusSlot(InventoryTrashFocus).isNone

  test "the neighbour graph follows the drawn columns":
    # Left column down, then across to the right column.
    check moveFocus(0, 0, 1) == 1
    check moveFocus(1, 0, 1) == 2
    check moveFocus(2, 0, 1) == 2          # clamps at the bottom
    check moveFocus(0, 1, 0) == 3          # left ring -> hat
    check moveFocus(3, 1, 0) == 6          # hat -> trinket
    check moveFocus(6, 1, 0) == InventoryTrashFocus
    check moveFocus(InventoryTrashFocus, 0, -1) == InventoryCloseFocus
    check moveFocus(InventoryCloseFocus, 0, 1) == InventoryTrashFocus
    # The organize button sits right of the trash can (InventoryPage.cs:103),
    # so right from the trash reaches it; moves with no neighbour still clamp.
    check moveFocus(InventoryTrashFocus, 1, 0) == InventoryOrganizeFocus
    check moveFocus(6, 0, 1) == 6
    # Left from a ring leaves the icon column back to the grid (-1).
    check moveFocus(0, -1, 0) == InventoryGridFocus

suite "wave17 inventory: menu interactions":
  test "down off the grid enters the equipment column":
    var inv = initInventory(36)
    var state: GameMenuState
    state.openMenu()
    state.cursor = 24                      # first cell of the last row
    check state.handle(inv, GameMenuInput(down: true)) == gmaChanged
    check state.equipCursor == 0
    # Up returns to the grid without moving its cursor.
    check state.handle(inv, GameMenuInput(up: true)) == gmaChanged
    check state.equipCursor == -1
    check state.cursor == 24

  test "right/left/up walk the equipment, trinket, trash and close":
    var inv = initInventory(36)
    var state: GameMenuState
    state.openMenu()
    state.equipCursor = 0
    discard state.handle(inv, GameMenuInput(right: true))
    check state.equipCursor == 3          # hat
    discard state.handle(inv, GameMenuInput(right: true))
    check state.equipCursor == 6          # trinket
    discard state.handle(inv, GameMenuInput(right: true))
    check state.equipCursor == InventoryTrashFocus
    discard state.handle(inv, GameMenuInput(up: true))
    check state.equipCursor == InventoryCloseFocus
    discard state.handle(inv, GameMenuInput(down: true))
    check state.equipCursor == InventoryTrashFocus
    discard state.handle(inv, GameMenuInput(left: true))
    check state.equipCursor == 6

  test "cross swaps the held stack with the focused equipment slot":
    var inv = initInventory(4)
    var farmer: FarmerState
    farmer.equipment = initEquipmentState()
    farmer.equipment.setEquipped(slotHat, some(initItemStack("Hat", "4", 1)))
    var state: GameMenuState
    state.openMenu()
    state.held = some(initItemStack("Hat", "5", 1))
    state.equipCursor = 3                 # slotHat in EquipmentMenuSlots
    check state.handle(farmer, GameMenuInput(confirm: true)) == gmaChanged
    check farmer.equipment.hat.get.itemId == "5"
    check state.held.get.itemId == "4"

  test "trash can deletes the held stack but refuses tools":
    var inv = initInventory(4)
    var farmer: FarmerState
    var state: GameMenuState
    state.openMenu()
    state.equipCursor = InventoryTrashFocus
    state.held = some(initItemStack("Object", "24", 3))
    check state.handle(farmer, GameMenuInput(confirm: true)) == gmaChanged
    check state.held.isNone
    check state.notice.len > 0
    state.held = some(initItemStack("Axe", "1", 1))
    check state.handle(farmer, GameMenuInput(confirm: true)) == gmaNone
    check state.held.isSome

  test "the close button returns the held stack and closes":
    var inv = initInventory(4)
    var farmer: FarmerState
    farmer.inventory = inv
    var state: GameMenuState
    state.openMenu()
    state.equipCursor = InventoryCloseFocus
    state.held = some(initItemStack("Object", "24", 1))
    check state.handle(farmer, GameMenuInput(confirm: true)) == gmaClose
    check not state.open
    check state.held.isNone
    check farmer.inventory.slots[0].isSome
