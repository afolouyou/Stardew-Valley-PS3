## Wave 17 item-icon lane: one resolver for hotbar, inventory, shop and
## shipping icons. Pure numeric checks against the packed item atlas layout
## (render/scene), plus a save-XML load proving a tool keeps its
## MenuSpriteIndex and metadata.

import std/[options, strutils, tables, unittest]
import stardew_ps3/save_xml
import stardew_ps3/content/data
import stardew_ps3/sim/items
import stardew_ps3/render/scene

const toolFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>10</money><maxItems>4</maxItems><items><Item xsi:type="Axe"><category>-99</category><name>Axe</name><itemId>Axe</itemId><stack>1</stack><indexOfMenuItemView>215</indexOfMenuItemView><initialParentTileIndex>189</initialParentTileIndex><upgradeLevel>0</upgradeLevel></Item><Item xsi:type="Object"><category>-75</category><name>Parsnip</name><parentSheetIndex>24</parentSheetIndex><itemId>24</itemId><stack>5</stack><price>35</price></Item><Item xsi:type="MeleeWeapon"><category>-99</category><name>Scythe</name><itemId>47</itemId><stack>1</stack><indexOfMenuItemView>47</indexOfMenuItemView></Item><Item xsi:nil="true" /></items></player><dayOfMonth>1</dayOfMonth></SaveGame>"""

suite "wave17 item icons":
  test "save-loaded tools/weapons/objects carry their sheet index":
    let save = loadSaveXml(toolFixture)
    let slots = save.state.farmer.inventory.slots
    check slots.len == 4
    check slots[0].isSome and slots[1].isSome and slots[2].isSome
    check slots[3].isNone
    let axe = slots[0].get
    check axe.itemType == "Axe"
    check axe.name == "Axe"
    check axe.spriteIndex == 215        # MenuSpriteIndex, not 189
    check axe.category == -99
    let parsnip = slots[1].get
    check parsnip.spriteIndex == 24
    let scythe = slots[2].get
    check scythe.itemType == "MeleeWeapon"
    check scythe.spriteIndex == 47

  test "the resolver maps each item family to one sheet cell":
    let axe = ItemStack(itemType: "Axe", itemId: "Axe", spriteIndex: 215)
    let axeIcon = resolveItemIcon(axe)
    check axeIcon.sheet == itemIconTools
    check axeIcon.index == 215
    check itemIconCell(axeIcon) == (5, 10)   # 21 columns: 215 = 10*21 + 5

    let scythe = ItemStack(itemType: "MeleeWeapon", itemId: "47",
                           spriteIndex: 47)
    let scytheIcon = resolveItemIcon(scythe)
    check scytheIcon.sheet == itemIconWeapons
    check itemIconCell(scytheIcon) == (7, 5) # 8 columns: 47 = 5*8 + 7

    let obj = ItemStack(itemType: "Object", itemId: "24", spriteIndex: -1)
    let objIcon = resolveItemIcon(obj)
    check objIcon.sheet == itemIconObjects
    check objIcon.index == 24
    check itemIconCell(objIcon) == (0, 1)

    let dataIndexed = ItemStack(itemType: "Object", itemId: "130",
                                spriteIndex: 130)
    check resolveItemIcon(dataIndexed).index == 130

    let hat = ItemStack(itemType: "Hat", itemId: "1", spriteIndex: 0)
    check resolveItemIcon(hat).sheet == itemIconNone
    let bareTool = ItemStack(itemType: "Hoe", itemId: "Hoe", spriteIndex: -1)
    check resolveItemIcon(bareTool).sheet == itemIconNone

  test "packed-atlas geometry is bounded and never wraps":
    let axeIcon = ItemIcon(sheet: itemIconTools, index: 215)
    check itemIconSourceRect(axeIcon, 384, ItemAtlasHeight) ==
      some((80, 624 + 160, 16, 16))
    # Legacy springobjects atlas has only the object region: no tool UVs.
    check itemIconSourceRect(axeIcon, 384, 624).isNone
    let weaponIcon = ItemIcon(sheet: itemIconWeapons, index: 47)
    check itemIconSourceRect(weaponIcon, 384, ItemAtlasHeight) ==
      some((112, 1008 + 80, 16, 16))
    check itemIconSourceRect(weaponIcon, 384, 1008).isNone
    let objIcon = ItemIcon(sheet: itemIconObjects, index: 24)
    check itemIconSourceRect(objIcon, 384, 624) == some((0, 16, 16, 16))
    # Out-of-range ids fall outside the object region instead of wrapping.
    check itemIconSourceRect(ItemIcon(sheet: itemIconObjects, index: 9999),
                             384, ItemAtlasHeight).isNone

  test "names and categories prefer the data table, then the save":
    var content = ContentData()
    content.objects = {"24": ObjectData(itemId: "24", name: "Parsnip",
                                        displayName: "Parsnip",
                                        category: -75)}.toTable
    let parsnip = ItemStack(itemType: "Object", itemId: "24", name: "Parsnip",
                            category: -75)
    check itemDisplayName(parsnip, content) == "Parsnip"
    check itemCategory(parsnip, content) == -75
    let unknown = ItemStack(itemType: "Object", itemId: "999999",
                            name: "Mystery", category: -79)
    check itemDisplayName(unknown, content) == "Mystery"
    check itemCategory(unknown, content) == -79
    let axe = ItemStack(itemType: "Axe", itemId: "Axe", name: "Axe",
                        category: 0)
    check itemDisplayName(axe, content) == "Axe"
    check itemCategory(axe, content) == -99
