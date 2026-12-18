## Wave 6 lane OBJETOS: chests, furniture and wallpaper/flooring.
## Host-only; no assets, renderer or device lane needed.

import std/[options, strutils, tables, unittest]
import stardew_ps3/[save_dom, save_xml]
import stardew_ps3/sim/[containers, items, model]
import stardew_ps3/ui/item_grab

const chestFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>12</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:type="Object"><name>Parsnip</name><itemId>24</itemId><stack>5</stack><category>-75</category><price>35</price></Item><Item xsi:nil="true" /><Item xsi:nil="true" /><Item xsi:nil="true" /><Item xsi:nil="true" /><Item xsi:nil="true" /><Item xsi:nil="true" /><Item xsi:nil="true" /><Item xsi:nil="true" /><Item xsi:nil="true" /><Item xsi:nil="true" /><Item xsi:nil="true" /></items></player><locations><GameLocation xsi:type="FarmHouse"><name>FarmHouse</name><appliedWallpaper><SerializableDictionaryOfStringString><item><key><string>Bedroom</string></key><value><string>85</string></value></item></SerializableDictionaryOfStringString></appliedWallpaper><appliedFloor><SerializableDictionaryOfStringString><item><key><string>Bedroom</string></key><value><string>14</string></value></item></SerializableDictionaryOfStringString></appliedFloor><furniture><Furniture xsi:type="Furniture"><name>Oak Chair</name><itemId>0</itemId><tileLocation><X>3</X><Y>4</Y></tileLocation><boundingBox><X>192</X><Y>256</Y><Width>64</Width><Height>64</Height><Location><X>192</X><Y>256</Y></Location><Size><X>64</X><Y>64</Y></Size></boundingBox><sourceRect><X>0</X><Y>0</Y><Width>16</Width><Height>32</Height></sourceRect><flipped>false</flipped><furniture_type>0</furniture_type><rotations>4</rotations><currentRotation>0</currentRotation></Furniture></furniture><objects><item><key><Vector2><X>5</X><Y>6</Y></Vector2></key><value><Object xsi:type="Chest"><isLostItem>false</isLostItem><category>-9</category><hasBeenInInventory>false</hasBeenInInventory><name>Chest</name><parentSheetIndex>130</parentSheetIndex><itemId>130</itemId><quality>0</quality><stack>1</stack><tileLocation><X>5</X><Y>6</Y></tileLocation><type>Crafting</type><bigCraftable>true</bigCraftable><items><Item xsi:type="Object"><name>Parsnip</name><itemId>24</itemId><stack>3</stack><category>-75</category><price>35</price></Item></items><customChestField note="keep">preserved</customChestField></Object></value></item></objects></GameLocation></locations><dayOfMonth>5</dayOfMonth><currentSeason>summer</currentSeason><year>1</year></SaveGame>"""

suite "wave6 objetos: chest containers":
  test "capacity follows Chest.GetActualCapacity":
    check chestCapacity(csNone) == 36
    check chestCapacity(csBigChest) == 70
    check chestCapacity(csMiniShippingBin) == 9
    check chestCapacity(csJunimoChest) == 9
    check chestCapacity(csEnricher) == 1

  test "addItem merges stacks and respects capacity":
    var chest = initChestItems(csEnricher)
    let a = initItemStack("Object", "24", 1)
    check chest.addItem(a).isNone
    var b = initItemStack("Object", "24", 5)
    b.stack = 5
    check chest.addItem(b).isNone       # merged into the single slot
    check chest.slots[0].get.stack == 6
    var c = initItemStack("Object", "25", 2)
    c.stack = 2
    let leftover = chest.addItem(c)
    check leftover.isSome              # capacity 1, slot already full
    check leftover.get.stack == 2

  test "organize merges and sorts while keeping tools first":
    var inv = initInventory(8)
    inv.slots[0] = some(initItemStack("Object", "24", 2))
    inv.slots[1] = some(initItemStack("Hoe", "0", 1))
    inv.slots[2] = some(initItemStack("Object", "24", 3))
    inv.slots[3] = some(initItemStack("Object", "25", 1))
    organize(inv)
    check inv.slots[0].get.itemType == "Hoe"
    var parsnips = 0
    for slot in inv.slots:
      if slot.isSome and slot.get.itemId == "24":
        parsnips += slot.get.stack
    check parsnips == 5
    check inv.slots[3].isNone

  test "transferAll fills the destination and leaves the remainder":
    var source = initInventory(4)
    var dest = initInventory(2)
    source.slots[0] = some(initItemStack("Object", "24", 4))
    source.slots[1] = some(initItemStack("Object", "25", 1))
    dest.slots[0] = some(initItemStack("Object", "24", MaxItemStack - 1))
    discard transferAll(source, dest)
    check dest.slots[0].get.stack == MaxItemStack
    # The remainder fills the empty destination slot.
    check dest.slots[1].get.itemId == "24"
    check dest.slots[1].get.stack == 3
    check source.slots[0].isNone
    # 25 has nowhere to go and stays in the source.
    check source.slots[1].get.itemId == "25"

  test "clickSlot picks up, merges and swaps":
    var inv = initInventory(2)
    var held = none(ItemStack)
    inv.slots[0] = some(initItemStack("Object", "24", 3))
    check clickSlot(inv, held, 0)
    check held.get.stack == 3
    check inv.slots[0].isNone
    inv.slots[1] = some(initItemStack("Object", "24", 1))
    check clickSlot(inv, held, 1)
    check inv.slots[1].get.stack == 4
    check held.isNone
    inv.slots[0] = some(initItemStack("Object", "25", 2))
    check clickSlot(inv, held, 0)
    check held.get.itemId == "25"

suite "wave6 objetos: save round-trip and typed persistence":
  test "an untouched chest save round-trips byte-for-byte":
    let save = loadSaveXml(chestFixture)
    check save.toXml() == chestFixture

  test "load types the chest, furniture and applied patterns":
    let save = loadSaveXml(chestFixture)
    check save.state.chests.len == 1
    check save.state.chests[0].location == "FarmHouse"
    check (save.state.chests[0].tileX, save.state.chests[0].tileY) == (5, 6)
    check save.state.chests[0].items.slots.len == 36
    check save.state.chests[0].items.slots[0].get.stack == 3
    check save.state.furniture.len == 1
    check save.state.furniture[0].name == "Oak Chair"
    check save.state.furniture[0].rotations == 4
    check save.state.appliedWallpaper["Bedroom"] == "85"
    check save.state.appliedFloor["Bedroom"] == "14"

  test "chest item changes rewrite only the items list":
    var save = loadSaveXml(chestFixture)
    var newItem = initItemStack("Object", "25", 7)
    newItem.name = "Cauliflower"
    check save.state.chests[0].items.addItem(newItem).isNone
    let xml = save.toXml()
    check xml.contains("customChestField")
    let reloaded = loadSaveXml(xml)
    check reloaded.state.chests.len == 1
    check reloaded.state.chests[0].items.slots[1].get.itemId == "25"
    check reloaded.state.chests[0].items.slots[0].get.stack == 3

  test "furniture moves and rotates in place":
    var save = loadSaveXml(chestFixture)
    save.state.furniture[0].tileX = 7
    save.state.furniture[0].tileY = 8
    save.state.furniture[0].boxX = 7 * 64
    save.state.furniture[0].boxY = 8 * 64
    save.state.furniture[0].currentRotation = 1
    let xml = save.toXml()
    let reloaded = loadSaveXml(xml)
    check reloaded.state.furniture[0].tileX == 7
    check reloaded.state.furniture[0].tileY == 8
    check reloaded.state.furniture[0].currentRotation == 1

  test "wallpaper changes keep unknown dictionary entries":
    var save = loadSaveXml(chestFixture)
    save.state.appliedWallpaper["Bedroom"] = "12"
    save.state.appliedWallpaper["Kitchen"] = "40"
    let xml = save.toXml()
    let reloaded = loadSaveXml(xml)
    check reloaded.state.appliedWallpaper["Bedroom"] == "12"
    check reloaded.state.appliedWallpaper["Kitchen"] == "40"
    check reloaded.state.appliedFloor["Bedroom"] == "14"

  test "a new chest is appended and a removed one drops its node":
    var save = loadSaveXml(chestFixture)
    var chest = initChestState("FarmHouse", 8, 9)
    chest.items.slots[0] = some(initItemStack("Object", "388", 12))
    save.state.chests.add chest
    var xml = save.toXml()
    var reloaded = loadSaveXml(xml)
    check reloaded.state.chests.len == 2
    check reloaded.state.chests[1].items.slots[0].get.itemId == "388"
    # Remove the first chest again.
    reloaded.state.chests.delete(0)
    xml = reloaded.toXml()
    let finalSave = loadSaveXml(xml)
    check finalSave.state.chests.len == 1
    check finalSave.state.chests[0].tileX == 8

  test "a moved chest updates its tile key and keeps unknown fields":
    var save = loadSaveXml(chestFixture)
    save.state.chests[0].tileX = 9
    save.state.chests[0].tileY = 10
    let xml = save.toXml()
    check xml.contains("customChestField")
    let reloaded = loadSaveXml(xml)
    check (reloaded.state.chests[0].tileX, reloaded.state.chests[0].tileY) ==
      (9, 10)
    check reloaded.state.chests[0].items.slots[0].get.stack == 3

suite "wave6 objetos: ItemGrab menu":
  test "cursor moves between the chest and bag grids":
    var chest = initChestItems()
    var player = initInventory(36)
    var grab: ItemGrabState
    grab.openGrab(0)
    check grab.open
    check grab.focus == gfChest
    discard handleGrab(grab, chest, player, ItemGrabInput(right: true))
    check grab.cursor == 1
    discard handleGrab(grab, chest, player, ItemGrabInput(nextPage: true))
    check grab.focus == gfInventory
    check grab.cursor == 0

  test "moving a stack from the chest into the bag":
    var chest = initChestItems()
    var player = initInventory(36)
    chest.slots[0] = some(initItemStack("Object", "24", 5))
    var grab: ItemGrabState
    grab.openGrab(0)
    discard handleGrab(grab, chest, player, ItemGrabInput(confirm: true))
    check grab.held.get.stack == 5
    discard handleGrab(grab, chest, player, ItemGrabInput(nextPage: true))
    discard handleGrab(grab, chest, player, ItemGrabInput(confirm: true))
    check grab.held.isNone
    check player.slots[0].get.stack == 5
    check chest.slots[0].isNone

  test "take all and organize":
    var chest = initChestItems()
    var player = initInventory(36)
    chest.slots[0] = some(initItemStack("Object", "25", 1))
    chest.slots[1] = some(initItemStack("Object", "24", 2))
    var grab: ItemGrabState
    grab.openGrab(0)
    check handleGrab(grab, chest, player, ItemGrabInput(organize: true)) ==
      gaOrganized
    check chest.slots[0].get.itemId == "24"
    check handleGrab(grab, chest, player, ItemGrabInput(takeAll: true)) ==
      gaTookAll
    check isEmpty(chest)
    check player.slots[0].get.itemId == "24"
    check player.slots[1].get.itemId == "25"

  test "closing returns the held stack":
    var chest = initChestItems()
    var player = initInventory(2)
    chest.slots[0] = some(initItemStack("Object", "24", 3))
    var grab: ItemGrabState
    grab.openGrab(0)
    discard handleGrab(grab, chest, player, ItemGrabInput(confirm: true))
    check grab.held.isSome
    check handleGrab(grab, chest, player, ItemGrabInput(back: true)) == gaClose
    check grab.held.isNone
    check player.slots[0].get.stack == 3

