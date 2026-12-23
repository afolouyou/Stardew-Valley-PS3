## Inventory page geometry and focus rules (InventoryPage.cs, InventoryMenu.cs).
##
## Pure: rectangles in the vanilla 720p UI space, the equipment icon
## positions and the pad focus graph. The renderer (render/inventory_view)
## maps these numbers to the screen and emits commands; the host input
## handler (ui/game_menu) walks the focus graph.
##
## Anchors, all relative to the InventoryPage's top-left (xPositionOnScreen /
## yPositionOnScreen, which is the GameMenu shell origin):
## - grid:       x + 16 + 40, y + 96 + 40                  (InventoryPage.cs:70)
## - rings:      x + 48, y + 40 + 96 + 4 + 256 - 12 + 64 * row
##                                                          (InventoryPage.cs:73-93)
## - hat/shirt/pants: x + 48 + 208, same rows                (InventoryPage.cs:111-132)
## - trinket:    x + 48 + 280, first row                     (InventoryPage.cs:135-151)
## - portrait:   x + 192 - 8 - 64 + 32, y + ... + 256 - 8 + 64
##                                                          (InventoryPage.cs:95)
## - trash can:  x + width / 3 + 576 + 32, y + ... + 192 + 64
##                                                          (InventoryPage.cs:96)
## - close (X):  x + width - 36, y - 8, 48x48                (IClickableMenu.cs:127)
## - info text:  x + 32 + 512 + 32, y + 40 + 96              (InventoryPage.cs:864-872)

import std/options
import ./layout
import ../sim/equipment

const
  ## InventoryPage equipment/menu components (InventoryPage.cs:71-153).
  EquipCell* = 64
  EquipLeftColumnX* = 48
  EquipRightColumnX* = 48 + 208
  EquipTrinketX* = 48 + 280
  EquipFirstRowY* = 40 + 96 + 4 + 256 - 12
  EquipRowPitch* = 64
  PortraitOffsetX* = 192 - 8 - 64 + 32
  PortraitOffsetY* = 40 + 96 + 256 - 8 + 64
  PortraitWidth* = 64
  PortraitHeight* = 96
  ## The portrait is more than its 64x96 click box. Vanilla draws the
  ## LooseSprites/daybg backdrop 128x192 at (x+120, y+384) and the farmer on
  ## top of it (InventoryPage.cs:867-881):
  ##   backdrop: (x + 192 - 64 - 8, y + borderWidth + spaceToClearTopBorder
  ##              + 256 - 8), drawn 1:1.
  ##   farmer:   (x + 192 - 8 - 32, y + borderWidth + spaceToClearTopBorder
  ##              + 320 - 32 - 8), FarmerRenderer.draw(..., facing 2, scale 1)
  ##              and FarmerRenderer.cs:824 does `4f * scale`, i.e. 4x.
  PortraitBackdropOffsetX* = 192 - 64 - 8
  PortraitBackdropOffsetY* = 40 + 96 + 256 - 8
  PortraitBackdropWidth* = 128
  PortraitBackdropHeight* = 192
  ## InventoryPage.cs:872 passes facingDirection 2 and scale 1f to the
  ## FarmerRenderer overload; FarmerRenderer.cs:824 then draws at `4f * scale`
  ## = 4x. A 16x32 source is therefore 64x128, which fits inside the
  ## 128x192 backdrop (unlike the 8x reading of the facing-direction argument).
  FarmerPortraitScale* = 4
  FarmerPortraitOffsetX* = 192 - 8 - 32
  FarmerPortraitOffsetY* = 40 + 96 + 320 - 32 - 8
  ## Shirt layer: position + (16 * scale, 56) with an 8x8 source at 4x
  ## (FarmerRenderer.cs:684-690; scale is 1 here).
  FarmerShirtOffsetX* = 16
  FarmerShirtOffsetY* = 56
  ## Fallback text when an equipped item's own texture sheet is not bound.
  ## Vanilla always draws the item sprite (InventoryPage.cs:771-865); the port
  ## keeps at most two characters, and only on the focused cell.
  EquipmentFallbackChars* = 2
  ## InventoryPage.cs:96: the can sits right of the 880 px shell.
  TrashOffsetXBase* = 576 + 32
  TrashOffsetY* = 40 + 96 + 192 + 64
  TrashWidth* = 72
  TrashHeight* = 104
  ## IClickableMenu.cs:127 upperRightCloseButton.
  CloseWidth* = 48
  CloseOffsetXFromRight* = 36
  CloseOffsetY* = -8
  ## InventoryPage.cs:768 horizontal partition between grid and info area.
  PartitionOffsetY* = 40 + 96 + 192
  ## Info column origin (InventoryPage.cs:864-872).
  InfoOffsetX* = 32 + 512 + 32
  InfoOffsetY* = 40 + 96
  NameCenterOffsetX* = 192 - 8
  NameOffsetY* = 40 + 96 + 448 + 8
  FarmOffsetY* = 256 + 4
  FundsOffsetY* = 320 + 4
  EarningsOffsetY* = 384
  DateOffsetY* = 448

  ## Pad focus indices. -1 is the item grid, 0 .. high(EquipmentMenuSlots)
  ## are the equipment icons, then the trash can and the close button.
  InventoryGridFocus* = -1
  InventoryTrashFocus* = EquipmentMenuSlots.len
  InventoryCloseFocus* = EquipmentMenuSlots.len + 1
  ## InventoryPage.cs:103 organize button, to the right of the shell.
  InventoryOrganizeFocus* = EquipmentMenuSlots.len + 2

type
  InventoryFocusKind* = enum
    ifkGrid, ifkEquipment, ifkTrash, ifkClose, ifkOrganize

proc focusKind*(focus: int): InventoryFocusKind =
  if focus < 0: ifkGrid
  elif focus < EquipmentMenuSlots.len: ifkEquipment
  elif focus == InventoryTrashFocus: ifkTrash
  elif focus == InventoryOrganizeFocus: ifkOrganize
  else: ifkClose

proc focusSlot*(focus: int): Option[EquipmentSlot] =
  ## Equipment slot under a focus index, none for grid/trash/close.
  if focus >= 0 and focus < EquipmentMenuSlots.len:
    some(EquipmentMenuSlots[focus])
  else:
    none(EquipmentSlot)

proc equipmentPosition*(index: int): tuple[x, y: int] =
  ## Top-left of one equipment icon in UI units, in EquipmentMenuSlots order
  ## (rings/boots left column, hat/shirt/pants right column, trinket).
  case index
  of 0: (EquipLeftColumnX, EquipFirstRowY)
  of 1: (EquipLeftColumnX, EquipFirstRowY + EquipRowPitch)
  of 2: (EquipLeftColumnX, EquipFirstRowY + 2 * EquipRowPitch)
  of 3: (EquipRightColumnX, EquipFirstRowY)
  of 4: (EquipRightColumnX, EquipFirstRowY + EquipRowPitch)
  of 5: (EquipRightColumnX, EquipFirstRowY + 2 * EquipRowPitch)
  of 6: (EquipTrinketX, EquipFirstRowY)
  else: (EquipLeftColumnX, EquipFirstRowY)

proc trashPosition*(pageWidth: int): tuple[x, y: int] =
  (pageWidth div 3 + TrashOffsetXBase, TrashOffsetY)

proc closePosition*(pageWidth: int): tuple[x, y: int] =
  (pageWidth - CloseOffsetXFromRight, CloseOffsetY)

proc organizePosition*(pageWidth, pageHeight: int): tuple[x, y: int] =
  ## InventoryPage.cs:103: the organize button sits right of the shell at
  ## (x + width, y + height / 3 - 64 + 8), a 64x64 Cursors cell.
  (pageWidth, pageHeight div 3 - 64 + 8)

const
  ## Vanilla neighbour table for the seven equipment icons plus trash and
  ## close, transcribed from the leftNeighborID/rightNeighborID/up/down fields
  ## in InventoryPage.cs:71-153. -1 means "back to the item grid" (the port
  ## treats the grid as the parent of every equipment component).
  FocusUp*: array[EquipmentMenuSlots.len + 3, int] = [
    0, 0, 1, 3, 3, 4, 7, InventoryCloseFocus, InventoryTrashFocus,
    InventoryCloseFocus]
  FocusDown*: array[EquipmentMenuSlots.len + 3, int] = [
    1, 2, 2, 4, 5, 5, 6, 7, 7, InventoryTrashFocus]
  FocusLeft*: array[EquipmentMenuSlots.len + 3, int] = [
    -1, -1, -1, 0, 1, 2, 3, 6, 7, -1]
  FocusRight*: array[EquipmentMenuSlots.len + 3, int] = [
    3, 4, 5, 6, 6, 6, 7, InventoryOrganizeFocus, 8, InventoryOrganizeFocus]

proc moveFocus*(focus, dCol, dRow: int): int =
  ## One pad step from an equipment/trash/close focus. Returns -1 when the
  ## move goes back to the item grid; otherwise the new focus index. A move
  ## with no neighbour keeps the current focus (vanilla clamps, it never
  ## wraps).
  result = focus
  if focus < 0 or focus > InventoryOrganizeFocus:
    return
  if dRow > 0:
    result = FocusDown[focus]
  elif dRow < 0:
    result = FocusUp[focus]
  elif dCol > 0:
    result = FocusRight[focus]
  elif dCol < 0:
    result = FocusLeft[focus]

proc firstEquipFocus*(): int =
  ## Down off the grid's last row lands on the left ring, vanilla's topmost
  ## left-column component (InventoryPage.cs:73).
  0

proc columnLabel*(index: int): string =
  ## InventoryMenu.cs:543-548: the hotbar keys 1..9, 0, - and = drawn over the
  ## first row of a player inventory.
  case index
  of 9: "0"
  of 10: "-"
  of 11: "="
  else: $(index + 1)

type
  TextMeasure* = proc(text: string): int {.closure.}
    ## Width of a string in the target unit (screen pixels for the renderer).

proc fitText*(text: string, maxWidth: int, measure: TextMeasure): string =
  ## Longest prefix of `text` that fits `maxWidth`, marking a cut with a
  ## trailing '.'. Vanilla never draws a name over an equipment icon
  ## (InventoryPage.cs:771-865 draws the item's own sprite); this is only the
  ## port's fallback when that sprite sheet is not bound, so it must stay
  ## inside the 64 px cell instead of overflowing into its neighbour.
  if text.len == 0 or maxWidth <= 0:
    return ""
  if measure(text) <= maxWidth:
    return text
  result = text
  while result.len > 0 and measure(result) > maxWidth:
    result.setLen(result.len - 1)
  if result.len == 0:
    return ""
  if result.len < text.len:
    var dotted = result
    dotted[^1] = '.'
    if measure(dotted) <= maxWidth:
      result = dotted

proc formatWithCommas*(value: int64): string =
  ## Utility.getNumberWithCommas: group the decimal digits in threes.
  let negative = value < 0
  let digits = $abs(value)
  var grouped = ""
  var count = 0
  for i in countdown(digits.high, 0):
    if count > 0 and count mod 3 == 0:
      grouped.add ','
    grouped.add digits[i]
    inc count
  for i in countdown(grouped.high, 0):
    result.add grouped[i]
  if negative:
    result.insert("-", 0)

proc inventoryInfoLines*(name, farmName, dateText: string, money,
                         totalEarnings: int64): seq[string] =
  ## The five lines InventoryPage.draw puts under the portrait
  ## (InventoryPage.cs:864-872). Kept pure so the strings are pinned by tests.
  @["Farm: " & farmName,
    "Current Funds: " & formatWithCommas(money) & "g",
    "Total Earnings: " & formatWithCommas(totalEarnings) & "g",
    dateText,
    name]

proc equipmentPlaceholderCell*(slot: EquipmentSlot): int =
  ## MenuTiles source cells for an empty equipment icon
  ## (InventoryPage.cs:784-865, `getSourceRectForStandardTileSheet(...)`):
  ## rings 41, boots 40, hat 42, shirt 69, pants 68, trinket 70.
  case slot
  of slotLeftRing, slotRightRing: 41
  of slotBoots: 40
  of slotHat: 42
  of slotShirt: 69
  of slotPants: 68
  of slotTrinket: 70

proc equipmentFilledCell*(): int = 10
  ## Cell 10 is the generic item-slot background drawn under a filled icon.

proc equipmentSlotLabel*(slot: EquipmentSlot): string =
  ## Short label used when the equipped item's own icon sheet is not bound.
  case slot
  of slotHat: "Hat"
  of slotShirt: "Shirt"
  of slotPants: "Pants"
  of slotBoots: "Boots"
  of slotLeftRing: "Ring L"
  of slotRightRing: "Ring R"
  of slotTrinket: "Trinket"

proc equipmentSlotShortLabel*(slot: EquipmentSlot): string =
  ## At most EquipmentFallbackChars characters for the in-cell fallback. The
  ## full names above do not fit a 64 px cell at SmallFont size.
  case slot
  of slotHat: "Ha"
  of slotShirt: "Sh"
  of slotPants: "Pa"
  of slotBoots: "Bo"
  of slotLeftRing: "RL"
  of slotRightRing: "RR"
  of slotTrinket: "Tr"

proc standardTileSource*(cell, texWidth, texHeight: int): layout.Rect =
  ## Game1.getSourceRectForStandardTileSheet: 16x16 cells in reading order.
  ## Clamped to the atlas so a short sheet yields an empty rect instead of an
  ## out-of-bounds UV.
  let perRow = max(1, texWidth div 16)
  let x = (cell mod perRow) * 16
  let y = (cell div perRow) * 16
  if x + 16 > texWidth or y + 16 > texHeight:
    return layout.Rect()
  layout.Rect(x: x, y: y, w: 16, h: 16)
