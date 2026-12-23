## Wave 17 polish lane INVENTORY: portrait geometry, equipment label fitting
## and the equipment/trash/close alignment on the Inventory page.
##
## Every number is anchored in the decompilation:
## - InventoryPage.cs:73-153  equipment, portrait, trash and close components
## - InventoryPage.cs:867-881 portrait backdrop and farmer draw
## - FarmerRenderer.cs:824   `4f * scale` (scale 2 in the InventoryPage call)
## - InventoryMenu.cs:543-548 hotbar labels
## Pure host tests, no RSX.

import std/[options, unittest]
import stardew_ps3/ui/[inventory_page, layout]

proc fixedMeasure(text: string): int =
  ## Stand-in for the SmallFont advance: 10 px per character is wider than
  ## the real average, so a fitted label is safe with the real font too.
  text.len * 10

suite "wave17pol inventory: portrait matches vanilla":
  test "farmer is drawn at 8x from the vanilla origin":
    # InventoryPage.cs:872 passes scale 2 and FarmerRenderer.cs:824 makes it
    # 4f * scale = 8x. The 16x32 source therefore covers 128x256.
    check FarmerPortraitScale == 8
    check 16 * FarmerPortraitScale == 128
    check 32 * FarmerPortraitScale == 256
    # position = x + 192 - 8 - 32, y + 40 + 96 + 320 - 32 - 8.
    check FarmerPortraitOffsetX == 152
    check FarmerPortraitOffsetY == 416

  test "the daybg backdrop is 128x192 at the vanilla offset":
    # InventoryPage.cs:867-868: LooseSprites/daybg is drawn 1:1 at
    # (x + 192 - 64 - 8, y + 40 + 96 + 256 - 8); the staged asset really is
    # 128x192 (build/ps3/run/assets/textures/LooseSprites_daybg.png).
    check PortraitBackdropOffsetX == 120
    check PortraitBackdropOffsetY == 384
    check PortraitBackdropWidth == 128
    check PortraitBackdropHeight == 192
    # The farmer starts 32 px below the backdrop top and is 64 px taller than
    # it; the sprite's transparent margin keeps the visible body inside.
    check FarmerPortraitOffsetY - PortraitBackdropOffsetY == 32
    check FarmerPortraitOffsetX - PortraitBackdropOffsetX == 32

  test "the 64x96 click box stays the focus component":
    # InventoryPage.cs:95: the ClickableComponent is the smaller interaction
    # rect; it is not the visual size.
    check (PortraitOffsetX, PortraitOffsetY) == (152, 448)
    check (PortraitWidth, PortraitHeight) == (64, 96)

suite "wave17pol inventory: labels stay inside their slot":
  test "a long equipment name is cut to the cell width":
    check fitText("Brown Jacket", 60, fixedMeasure) == "Brown."
    check fitText("Strawberry", 60, fixedMeasure) == "Straw."
    check fitText("Hat", 60, fixedMeasure) == "Hat"
    check fitText("", 60, fixedMeasure) == ""
    check fitText("Hat", 0, fixedMeasure) == ""

  test "the fitted label never exceeds the slot":
    for name in ["Brown Jacket", "Strawberry", "Trinket", "Ring L", "Boots"]:
      let fitted = fitText(name, 60, fixedMeasure)
      check fitted.len > 0
      check fixedMeasure(fitted) <= 60

suite "wave17pol inventory: equipment/trash/close alignment":
  test "equipment columns use the vanilla pitches":
    # InventoryPage.cs:73-151: left column at +48, right at +48+208,
    # trinket at +48+280, 64 px cells.
    check EquipCell == 64
    check EquipLeftColumnX == 48
    check EquipRightColumnX - EquipLeftColumnX == 208
    check EquipTrinketX - EquipRightColumnX == 72
    check EquipRowPitch == EquipCell
    check equipmentPosition(0) == (48, 384)
    check equipmentPosition(3) == (256, 384)
    check equipmentPosition(6) == (328, 384)

  test "trash and close sit on the shell edges":
    # InventoryPage.cs:96 (x + width/3 + 576 + 32) and
    # IClickableMenu.cs:127 (right-aligned 48x48 close at y - 8).
    check trashPosition(layout.GameMenuWidth) == (901, 392)
    check closePosition(layout.GameMenuWidth) == (844, -8)
    check CloseWidth == 48
    check TrashWidth == 72
    check TrashHeight == 104
