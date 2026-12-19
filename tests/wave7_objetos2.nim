## Wave 7 placement lane: sprinklers, torches, fences/gates and machine
## placement on the Farm, plus their save round-trip.

import std/[options, strutils, tables, unittest]
import stardew_ps3/[save_xml]
import stardew_ps3/content/[data, map]
import stardew_ps3/sim/[crops, items, machines, model, placement, resources,
                        tools, types, world]
import stardew_ps3/ui/shipping_bin

const placementMapJson = """{
  "format": "sdv-map-1",
  "width": 8,
  "height": 8,
  "tileWidth": 64,
  "tileHeight": 64,
  "properties": {"Outdoors": "T"},
  "tileSheets": [
    {
      "id": "sheet",
      "image": "test",
      "sheetWidth": 1,
      "sheetHeight": 1,
      "tileWidth": 16,
      "tileHeight": 16,
      "tileCount": 3,
      "tileProperties": {
        "1": {"Water": "T"}
      }
    }
  ],
  "layers": [
    {"id": "Back", "width": 8, "height": 8, "properties": {},
     "tiles": [1,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,
               1,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,
               1,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,2]}
  ]
}"""

const noSprinklerMapJson = """{
  "format": "sdv-map-1",
  "width": 4,
  "height": 4,
  "tileWidth": 64,
  "tileHeight": 64,
  "properties": {},
  "tileSheets": [
    {"id": "sheet", "image": "test", "sheetWidth": 1, "sheetHeight": 1,
     "tileWidth": 16, "tileHeight": 16, "tileCount": 3,
     "tileProperties": {"1": {"NoSprinklers": "T"}}}
  ],
  "layers": [
    {"id": "Back", "width": 4, "height": 4, "properties": {},
     "tiles": [1,1,1,1, 1,1,2,1, 1,1,1,1, 1,1,1,1]}
  ]
}"""

proc placementContent(): ContentData =
  result.objects = initTable[string, ObjectData]()
  result.bigCraftables = initTable[string, BigCraftableData]()
  result.objects["599"] = ObjectData(itemId: "599", name: "Sprinkler",
                                     kind: "Crafting", category: -8, price: 100)
  result.objects["621"] = ObjectData(itemId: "621", name: "Quality Sprinkler",
                                     kind: "Crafting", category: -8, price: 450)
  result.objects["645"] = ObjectData(itemId: "645", name: "Iridium Sprinkler",
                                     kind: "Crafting", category: -8, price: 1000)
  result.objects["322"] = ObjectData(itemId: "322", name: "Wood Fence",
                                     kind: "Crafting", category: -8, price: 1)
  result.objects["325"] = ObjectData(itemId: "325", name: "Gate",
                                     kind: "Crafting", category: -8, price: 4)
  result.objects["93"] = ObjectData(itemId: "93", name: "Torch",
                                    kind: "Crafting", category: -9, price: 50,
                                    spriteIndex: 93)
  result.bigCraftables["278"] = BigCraftableData(itemId: "278",
                                                 name: "Torch", price: 50,
                                                 spriteIndex: 278)
  result.bigCraftables["13"] = BigCraftableData(itemId: "13",
                                                name: "Furnace", price: 50,
                                                spriteIndex: 13)

proc makeWorld(mapJson = placementMapJson): FarmWorld =
  var state = initGameSave()
  state.farmer.inventory = initInventory(12)
  state.farmer.positionX = 1 * 64
  state.farmer.positionY = 1 * 64
  result = newFarmWorld(loadMapFromString(mapJson), state,
                        placementContent(), 1)
  result.map.name = "Farm"

proc selectItem(world: FarmWorld, item: ItemStack) =
  world.state.farmer.inventory.slots[0] = some(item)
  world.state.farmer.currentToolIndex = 0

suite "wave7 object placement":
  test "sprinkler placement occupies the tile and consumes one item":
    var world = makeWorld()
    var sprinkler = initItemStack("Object", "599", 2)
    world.selectItem(sprinkler)
    let outcome = world.placeAt(sprinkler, 3, 3)
    check outcome.handled
    check outcome.placed
    check sprinkler.stack == 1
    check world.state.farm.objectAt(3, 3).get.kind == pkSprinkler
    check not world.isTilePassable(3, 3)

  test "nothing can be placed on an occupied or water tile":
    var world = makeWorld()
    var first = initItemStack("Object", "599", 1)
    check world.placeAt(first, 3, 3).placed
    var second = initItemStack("Object", "621", 1)
    let blocked = world.placeAt(second, 3, 3)
    check blocked.handled
    check not blocked.placed
    var onWater = initItemStack("Object", "599", 1)
    check not world.placeAt(onWater, 7, 7).placed

  test "sprinkler radius follows Object.GetModifiedRadiusForSprinkler":
    check baseSprinklerRadius("599") == 0
    check baseSprinklerRadius("621") == 1
    check baseSprinklerRadius("645") == 2
    check baseSprinklerRadius("93") == -1
    check modifiedSprinklerRadius("645", hasNozzle = true) == 3
    check sprinklerTiles(4, 4, 0).len == 4
    check sprinklerTiles(4, 4, 1).len == 9
    check sprinklerTiles(4, 4, 2).len == 25

  test "sprinkler day update waters every HoeDirt in range":
    var world = makeWorld()
    var sprinkler = initItemStack("Object", "621", 1)
    check world.placeAt(sprinkler, 4, 4).placed
    for x in 2 .. 6:
      for y in 2 .. 6:
        discard world.state.farm.ensureDirt(x, y)
    let hidden = world.state.farm.dirtIndexAt(3, 3)
    check hidden >= 0
    world.state.farm.terrain[hidden].state = DirtInvisible
    world.state.farm.sprinklerDayUpdate(world.map, isRaining = false)
    var watered = 0
    for dirt in world.state.farm.terrain:
      if dirt.state == DirtWatered:
        inc watered
    # A quality sprinkler covers 3x3; the invisible HoeDirt is skipped.
    check watered == 8

  test "sprinklers skip a NoSprinklers tile and stay idle in rain":
    var world = makeWorld(noSprinklerMapJson)
    var sprinkler = initItemStack("Object", "621", 1)
    check world.placeAt(sprinkler, 1, 1).placed
    discard world.state.farm.ensureDirt(2, 1)
    world.state.farm.sprinklerDayUpdate(world.map, isRaining = false)
    check world.state.farm.dirtAt(2, 1).get.state == DirtDry
    world.state.farm.sprinklerDayUpdate(world.map, isRaining = true)
    check world.state.farm.dirtAt(2, 1).get.state == DirtDry

  test "fence and gate placement, gate toggle and passability":
    var world = makeWorld()
    var gate = initItemStack("Object", "325", 1)
    check world.placeAt(gate, 5, 5).placed
    check world.state.farm.objectAt(5, 5).get.kind == pkGate
    check not world.isTilePassable(5, 5)
    let opened = world.toggleGateAt(5, 5)
    check opened.toggled
    check world.state.farm.objects[0].gateOpen
    # objectIndexAt skips an open gate, so movement walks through it.
    check world.isTilePassable(5, 5)
    check world.state.farm.gateIndexAt(5, 5) == 0
    let closed = world.toggleGateAt(5, 5)
    check closed.toggled
    check not world.isTilePassable(5, 5)

  test "fence decay removes a fence only at the vanilla hours":
    var world = makeWorld()
    var fence = initItemStack("Object", "322", 1)
    check world.placeAt(fence, 2, 2).placed
    world.state.farm.objects[0].fenceHealth = 0.5
    # 1440 minutes at noon costs a full point of health: -0.5, not yet gone.
    check world.state.farm.fenceMinutesElapsed(1440, false, 1200) == 0
    check world.state.farm.objects.len == 1
    # Removal waits for the early-morning / evening window (Fence.cs:525-529).
    check world.state.farm.fenceMinutesElapsed(1440, false, 600) == 1
    check world.state.farm.objects.len == 0

  test "golden clock stops fence decay":
    var world = makeWorld()
    var fence = initItemStack("Object", "322", 1)
    check world.placeAt(fence, 2, 2).placed
    world.state.farm.objects[0].fenceHealth = -5.0
    check world.state.farm.fenceMinutesElapsed(1440, true, 1200) == 0
    check world.state.farm.objects.len == 1

  test "machine big craftables land in the machine list":
    var world = makeWorld()
    var furnace = initItemStack("BigCraftable", "13", 1)
    let outcome = world.placeAt(furnace, 6, 2)
    check outcome.handled
    check outcome.placed
    check world.state.machines.len == 1
    check world.state.machineIndexAt(6, 2) == 0
    check not world.isTilePassable(6, 2)

  test "pickaxe removes a sprinkler and returns it to the bag":
    var world = makeWorld()
    var sprinkler = initItemStack("Object", "599", 1)
    check world.placeAt(sprinkler, 3, 3).placed
    var pickaxe = initItemStack("Pickaxe", "Pickaxe", 1)
    let action = world.usePickaxe(pickaxe, 3, 3)
    check action.kind == actionMined
    check action.items.len == 1
    check action.items[0].itemId == "599"
    check world.state.farm.objectAt(3, 3).isNone

  test "axe removes a gate even while it is open":
    var world = makeWorld()
    var gate = initItemStack("Object", "325", 1)
    check world.placeAt(gate, 4, 4).placed
    discard world.toggleGateAt(4, 4)
    check world.state.farm.objectAt(4, 4).isNone   # open gate is walkable
    let action = world.useAxe(4, 4)
    check action.kind == actionChopped
    check action.items.len == 1
    check action.items[0].itemId == "325"

  test "small torch placement is lit, big torch starts unlit and toggles":
    var world = makeWorld()
    var small = initItemStack("Object", "93", 1)
    check world.placeAt(small, 2, 3).placed
    check world.state.farm.objectAt(2, 3).get.isOn
    var big = initItemStack("BigCraftable", "278", 1)
    check world.placeAt(big, 3, 3).placed
    check not world.state.farm.objectAt(3, 3).get.isOn
    let lit = world.toggleTorchAt(3, 3)
    check lit.toggled
    check world.state.farm.objectAt(3, 3).get.isOn

suite "wave7 shipping bin menu":
  test "bin stacks project into the grab grid and back":
    let items = @[initItemStack("Object", "24", 5),
                  initItemStack("Object", "382", 3)]
    let inv = binToInventory(items)
    check inv.slots.len == ShippingBinSlots
    check inv.slots[0].get.stack == 5
    check inv.slots[1].get.itemId == "382"
    check inventoryToBin(inv) == items

# --- save round-trip --------------------------------------------------------

const sprinklerFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>2</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:nil="true" /><Item xsi:nil="true" /></items></player><locations><GameLocation xsi:type="Farm"><name>Farm</name><objects><item><key><Vector2><X>4</X><Y>5</Y></Vector2></key><value><Object><category>-8</category><name>Sprinkler</name><parentSheetIndex>599</parentSheetIndex><itemId>599</itemId><tileLocation><X>4</X><Y>5</Y></tileLocation><type>Crafting</type><bigCraftable>false</bigCraftable><isOn>true</isOn><minutesUntilReady>0</minutesUntilReady><flipped>false</flipped><customSprinklerField note="keep">preserved</customSprinklerField></Object></value></item></objects></GameLocation></locations><shippingBin /><dayOfMonth>5</dayOfMonth><currentSeason>summer</currentSeason><year>1</year></SaveGame>"""

const gateFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>2</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:nil="true" /><Item xsi:nil="true" /></items></player><locations><GameLocation xsi:type="Farm"><name>Farm</name><objects><item><key><Vector2><X>6</X><Y>7</Y></Vector2></key><value><Object><category>-8</category><name>Gate</name><parentSheetIndex>325</parentSheetIndex><itemId>325</itemId><tileLocation><X>6</X><Y>7</Y></tileLocation><type>Crafting</type><bigCraftable>false</bigCraftable><isOn>true</isOn><minutesUntilReady>0</minutesUntilReady><flipped>false</flipped><health>200</health><maxHealth>200</maxHealth><gatePosition>0</gatePosition><isGate>true</isGate></Object></value></item></objects></GameLocation></locations><shippingBin /><dayOfMonth>5</dayOfMonth><currentSeason>summer</currentSeason><year>1</year></SaveGame>"""

suite "wave7 placeable save round-trip":
  test "a persisted sprinkler is typed and round-trips byte-for-byte":
    let save = loadSaveXml(sprinklerFixture)
    check save.state.farm.objects.len == 1
    check save.state.farm.objects[0].kind == pkSprinkler
    check save.state.farm.objects[0].itemId == "599"
    check save.toXml() == sprinklerFixture

  test "a newly placed gate is written and read back":
    let save = loadSaveXml(sprinklerFixture)
    var world = newFarmWorld(loadMapFromString(placementMapJson), save.state,
                             placementContent(), 1)
    world.map.name = "Farm"
    var gate = initItemStack("Object", "325", 1)
    check world.placeAt(gate, 2, 2).placed
    var state = world.state
    save.setGameState(state)
    let written = save.toXml()
    check "<itemId>325</itemId>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farm.objects.len == 2
    var foundGate = false
    for obj in reloaded.state.farm.objects:
      if obj.kind == pkGate:
        foundGate = true
        check obj.tileX == 2 and obj.tileY == 2
    check foundGate

  test "gate position syncs into the retained node":
    let save = loadSaveXml(gateFixture)
    check save.state.farm.objects[0].kind == pkGate
    check not save.state.farm.objects[0].gateOpen
    save.state.farm.objects[0].gateOpen = true
    let written = save.toXml()
    check "<gatePosition>88</gatePosition>" in written
    check "<isGate>true</isGate>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farm.objects[0].gateOpen
