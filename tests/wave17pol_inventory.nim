## Wave 17 polish lane INVENTORY (second pass): portrait geometry, equipment
## icon fallbacks and the geometric separation of the portrait from the info
## column, trash can and close button.
##
## Every number is anchored in the decompilation:
## - InventoryPage.cs:73-153  equipment, portrait, trash and close components
## - InventoryPage.cs:864-881 portrait backdrop, farmer and info column
## - InventoryPage.cs:872    FarmerRenderer.draw(..., facing 2, scale 1)
## - FarmerRenderer.cs:824   `4f * scale` -> the farmer is drawn at 4x
## - InventoryMenu.cs:543-548 hotbar labels

import std/[options, unittest]

import bones_rhi
import text

import stardew_ps3/render/[font, inventory_view, texture]
import stardew_ps3/sim/[equipment, items]
import stardew_ps3/ui/[inventory_page, layout, ui_scale]

const
  ScreenW = 1280
  ScreenH = 720
  FarmerSlot = 0
  ObjectsSlot = 2
  MenuTilesSlot = 3
  CursorsSlot = 9

proc fixtureFont(atlasY: int): RhiFont =
  ## Deterministic stand-in for SmallFont/SpriteFont1: every printable ASCII
  ## glyph is an 8x10 cell with an 8 px advance.
  result = RhiFont(atlasSlot: FontSlot, atlasWidth: 128, atlasHeight: 400,
                   atlasY: atlasY, lineHeight: 12, ascent: 10)
  for cp in 32 .. 126:
    result.glyphs.add RhiGlyph(
      codepoint: int32(cp),
      x: int32(((cp - 32) mod 16) * 8), y: int32(((cp - 32) div 16) * 10),
      w: 8, h: 10, xOffset: 0, yOffset: 2, xAdvance: 8)

proc installFixtureFonts() =
  let atlas = Texture(width: 128, height: 400,
                      rgba: newSeq[uint8](128 * 400 * 4))
  installFont(fontSmall, fixtureFont(atlasY = 272), atlas)
  installFont(fontSprite, fixtureFont(atlasY = 0), atlas)

installFixtureFonts()

proc fixedMeasure(text: string): int =
  ## Stand-in for the SmallFont advance: 10 px per character is wider than
  ## the real average, so a fitted label is safe with the real font too.
  text.len * 10

proc intersects(a, b: RhiCmd): bool =
  a.x < b.x + b.w and b.x < a.x + a.w and
    a.y < b.y + b.h and b.y < a.y + a.h

proc intersects(a: RhiCmd, r: layout.Rect): bool =
  a.x < r.x + r.w and r.x < a.x + a.w and
    a.y < r.y + r.h and r.y < a.y + a.h

proc invView(menu: layout.Rect): InventoryView =
  var inv = initInventory(36)
  inv.slots[0] = some(initItemStack("Object", "24", stack = 3))
  var equip = initEquipmentState()
  # Non-Object item: no icon sheet is bound, so the two-character fallback is
  # what the focused ring cell draws.
  equip.setEquipped(slotLeftRing, some(initItemStack("Ring", "1", 1)))
  equip.setEquipped(slotHat, some(initItemStack("Hat", "4", 1)))
  InventoryView(
    screenWidth: menu.w, screenHeight: menu.h, menu: menu,
    selected: 0, equipFocus: 0,
    inventory: inv, equipment: equip, held: none(ItemStack),
    objects: InvTex(slot: ObjectsSlot, width: 384, height: 624),
    cursors: InvTex(slot: CursorsSlot, width: 704, height: 2320),
    menuTiles: InvTex(slot: MenuTilesSlot, width: 256, height: 512),
    farmer: InvTex(slot: FarmerSlot, width: 64, height: 256),
    hasPants: true, hasShirt: true, hasHair: true,
    playerName: "Alex", farmName: "Scott's",
    dateText: "Summer 8, Year 1", money: 500, totalEarnings: 1234567)

proc drawInventory(menu: layout.Rect): seq[RhiCmd] =
  discard rhiInit(menu.w + menu.x * 2, menu.h + menu.y * 2, nil, 0)
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  let count = int(drawInventoryPage(addr buffer[0], 0, cint(buffer.len),
                                   invView(menu)))
  check count > 0
  check rhiDraw(addr buffer[0], count) == count
  check rhiStats().dropped == 0
  result = rhiRecordedCommands()
  check result.len == count

proc equipRect(menu: layout.Rect, index: int): layout.Rect =
  let pos = equipmentPosition(index)
  layout.Rect(x: menu.x + uiPx(pos.x), y: menu.y + uiPx(pos.y),
              w: uiSpan(0, EquipCell), h: uiSpan(0, EquipCell))

suite "wave17pol inventory: portrait matches vanilla":
  test "farmer is drawn at 4x from the vanilla origin":
    # InventoryPage.cs:872 passes facing direction 2 and scale 1, so
    # FarmerRenderer.cs:824 draws at 4f * 1 = 4x: a 16x32 source is 64x128.
    check FarmerPortraitScale == 4
    check 16 * FarmerPortraitScale == 64
    check 32 * FarmerPortraitScale == 128
    check FarmerPortraitOffsetX == 152
    check FarmerPortraitOffsetY == 416

  test "the daybg backdrop is 128x192 at the vanilla offset":
    check PortraitBackdropOffsetX == 120
    check PortraitBackdropOffsetY == 384
    check PortraitBackdropWidth == 128
    check PortraitBackdropHeight == 192
    check FarmerPortraitOffsetX - PortraitBackdropOffsetX == 32
    check FarmerPortraitOffsetY - PortraitBackdropOffsetY == 32

  test "the farmer fits inside the 128x192 backdrop":
    # 64x128 at +32/+32 inside 128x192: right edge 96, bottom edge 160.
    check FarmerPortraitOffsetX - PortraitBackdropOffsetX +
      16 * FarmerPortraitScale <= PortraitBackdropWidth
    check FarmerPortraitOffsetY - PortraitBackdropOffsetY +
      32 * FarmerPortraitScale <= PortraitBackdropHeight

  test "the 64x96 click box stays the focus component":
    check (PortraitOffsetX, PortraitOffsetY) == (152, 448)
    check (PortraitWidth, PortraitHeight) == (64, 96)

suite "wave17pol inventory: labels stay inside their slot":
  test "a long name is cut to the cell width":
    check fitText("Brown Jacket", 60, fixedMeasure) == "Brown."
    check fitText("Strawberry", 60, fixedMeasure) == "Straw."
    check fitText("Hat", 60, fixedMeasure) == "Hat"
    check fitText("", 60, fixedMeasure) == ""
    check fitText("Hat", 0, fixedMeasure) == ""

  test "the in-cell fallback is at most two characters":
    for slot in EquipmentMenuSlots:
      let label = equipmentSlotShortLabel(slot)
      check label.len >= 1
      check label.len <= EquipmentFallbackChars
      check fixedMeasure(label) <= 60

suite "wave17pol inventory: equipment/trash/close alignment":
  test "equipment columns use the vanilla pitches":
    check EquipCell == 64
    check EquipLeftColumnX == 48
    check EquipRightColumnX - EquipLeftColumnX == 208
    check EquipTrinketX - EquipRightColumnX == 72
    check EquipRowPitch == EquipCell
    check equipmentPosition(0) == (48, 384)
    check equipmentPosition(3) == (256, 384)
    check equipmentPosition(6) == (328, 384)

  test "trash and close sit on the shell edges":
    check trashPosition(layout.GameMenuWidth) == (901, 392)
    check closePosition(layout.GameMenuWidth) == (844, -8)
    check CloseWidth == 48
    check TrashWidth == 72
    check TrashHeight == 104

suite "wave17pol inventory: rendered page geometry":
  for (sw, sh) in [(ScreenW, ScreenH), (1920, 1080)]:
    test "portrait stays in its frame and clear of text/trash/close at " &
         $sw & "x" & $sh:
      setUiScale(1, 1)
      let menu = layout.gameMenuRect(sw, sh)
      let cmds = drawInventory(menu)
      let backdrop = layout.Rect(
        x: menu.x + uiPx(PortraitBackdropOffsetX),
        y: menu.y + uiPx(PortraitBackdropOffsetY),
        w: uiSpan(0, PortraitBackdropWidth),
        h: uiSpan(0, PortraitBackdropHeight))
      let tp = trashPosition(layout.GameMenuWidth)
      let trash = layout.Rect(x: menu.x + uiPx(tp.x), y: menu.y + uiPx(tp.y),
                              w: uiSpan(0, TrashWidth),
                              h: uiSpan(0, TrashHeight))
      let cp = closePosition(layout.GameMenuWidth)
      let close = layout.Rect(x: menu.x + uiPx(cp.x), y: menu.y + uiPx(cp.y),
                              w: uiSpan(0, CloseWidth),
                              h: uiSpan(0, CloseWidth))
      # The cursor tooltip is an overlay on top of the page (vanilla's
      # drawHoverText can cover any chrome), so it is excluded from the
      # static-layout invariants below.
      let tip = tooltipBoxFor(invView(menu))
      let tipRect = if tip.isSome:
        layout.Rect(x: uiPx(tip.get.x), y: uiPx(tip.get.y),
                    w: uiSpan(tip.get.x, tip.get.x + tip.get.w),
                    h: uiSpan(tip.get.y, tip.get.y + tip.get.h))
        else: layout.Rect()
      var portrait, texts = 0
      for c in cmds:
        if tip.isSome and intersects(c, tipRect):
          continue
        let slot = rhiCmdSlot(c.kind)
        if rhiKind(c.kind) == RhiKindTexturedQuadAlpha and slot == FarmerSlot:
          inc portrait
          # The portrait's own sprite commands never leave the 128x192 frame.
          check c.x >= backdrop.x and c.y >= backdrop.y
          check c.x + c.w <= backdrop.x + backdrop.w
          check c.y + c.h <= backdrop.y + backdrop.h
          # And never cover the trash can or close button.
          check not intersects(c, trash)
          check not intersects(c, close)
        elif rhiKind(c.kind) == RhiKindTexturedQuadAlpha and slot == FontSlot:
          inc texts
          # No text at all sits under the portrait...
          check not intersects(c, backdrop)
          # ...nor under the trash can / close button (this covers the info
          # column lines, which are the only text out there).
          check not intersects(c, trash)
          check not intersects(c, close)
          # Equipment fallback text exists only in the focused cell.
          for i in 0 ..< EquipmentMenuSlots.len:
            if intersects(c, equipRect(menu, i)):
              check i == 0
              check c.w <= uiSpan(0, EquipCell)
      check portrait >= 1
      check texts >= 5
