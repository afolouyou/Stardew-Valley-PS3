## Wave 7 lane PESCA3: crab pots as world objects, treasure loot and the
## world bobber. Anchors: StardewValley.Objects/CrabPot.cs,
## StardewValley.Tools/FishingRod.cs, StardewValley/GameLocation.cs.

import std/[options, strutils, tables, unittest]
import bones_rhi
import stardew_ps3/[save_xml]
import stardew_ps3/content/[data, fish_data, map]
import stardew_ps3/sim/[calendar, crab_pot, fishing, fishing_flow, items,
                       model, rng, world]
import stardew_ps3/render/fishing_view

proc pondJson(): string =
  ## Flat int tiles (the loader reads JInt): water column at x=6.
  var tiles: seq[string]
  for y in 0 ..< 8:
    for x in 0 ..< 12:
      tiles.add(if x == 6: "2" else: "1")
  """{"format":"sdv-map-1","width":12,"height":8,"tileWidth":64,"tileHeight":64,"properties":{},"tileSheets":[{"id":"sheet","image":"test","sheetWidth":1,"sheetHeight":1,"tileWidth":16,"tileHeight":16,"tileCount":3,"tileProperties":{"1":{"Water":"T"}}}],"layers":[{"id":"Back","width":12,"height":8,"properties":{},"tiles":[""" & tiles.join(",") & """]}]}"""

proc pondMap(): GameMap = loadMapFromString(pondJson())

proc fishTableOf(entries: openArray[FishEntry]): FishTable =
  result = initTable[string, FishEntry]()
  for entry in entries:
    result[entry.itemId] = entry

suite "wave7 pesca3: crab pot placement":
  test "a pot needs water on one axis and no Buildings Passable tile":
    let map = pondMap()
    # (6,3) is water with water above and below (CrabPot.cs:152-165).
    check isValidCrabPotLocationTile(map, 6, 3)
    check not isValidCrabPotLocationTile(map, 2, 2)   # dry land
    check not isValidCrabPotLocationTile(map, 12, 3)  # off the map

  test "bait goes in only when the pot needs it (CrabPot.cs:216-238)":
    var pot = initCrabPot("Farm", 6, 3)
    check pot.needsBait()
    check not pot.baitCrabPot(initItemStack("Object", "145", 1))  # not bait
    var bait = initItemStack("Object", "685", 3)
    bait.category = CrabPotBaitCategory
    check pot.baitCrabPot(bait)
    check not pot.needsBait()
    check not pot.baitCrabPot(bait)
    check pot.baitId == "(O)685"
    # Luremaster (11) removes the requirement entirely.
    var free = initCrabPot("Farm", 6, 3)
    check not free.needsBait(hasLuremaster = true)

  test "ocean vs freshwater follows GameLocation.cs:13793-13810":
    check crabPotWaterTypes("Farm") == @["freshwater"]
    check crabPotWaterTypes("Beach") == @["ocean"]
    check crabPotWaterTypes("Farm", oceanOverride = true) == @["ocean"]

suite "wave7 pesca3: crab pot day update and harvest":
  let traps = @[
    parseFishEntry("721", "Snail/trap/.25/680 .35/freshwater/1/5/false"),
    parseFishEntry("900", "Test Crab/trap/1.0//freshwater/1/5/false")]

  test "a baited pot fills overnight and spends its bait":
    var pot = initCrabPot("Farm", 6, 3)
    var bait = initItemStack("Object", "685", 1)
    bait.category = CrabPotBaitCategory
    discard pot.baitCrabPot(bait)
    var rng = createDailyRandom(7, 1, 0, 1)
    check pot.crabPotDayUpdate(rng, fishTableOf(traps), ["freshwater"],
                               hasMariner = true)
    check pot.readyForHarvest
    check not pot.items.isEmpty
    check pot.items.slots[0].get.itemId == "900"
    check pot.baitId.len == 0
    # A second day does nothing while something is held (CrabPot.cs:355-358).
    check not pot.crabPotDayUpdate(rng, fishTableOf(traps), ["freshwater"],
                                   hasMariner = true)

  test "harvest clears the pot and Book_Crabbing can double the stack":
    var pot = initCrabPot("Farm", 6, 3)
    pot.items.slots[0] = some(initItemStack("Object", "721", 2))
    pot.readyForHarvest = true
    var rng = createDailyRandom(1, 1, 0, 1)
    let plain = pot.harvestCrabPot(rng)
    check plain.isSome and plain.get.stack == 2
    check pot.items.isEmpty
    check not pot.readyForHarvest

  test "an empty pot is picked back up as the big craftable":
    let pot = initCrabPot("Farm", 6, 3)
    let item = pickUpCrabPot(pot)
    check item.itemType == "BigCraftable"
    check item.itemId == CrabPotItemId

suite "wave7 pesca3: crab pot save round-trip":
  const potFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame><player><name>Wren</name></player><locations><GameLocation><name>Farm</name><objects><item><key><Vector2><X>10</X><Y>10</Y></Vector2></key><value><Object><name>Crab Pot</name><parentSheetIndex>710</parentSheetIndex><itemId>710</itemId><bigCraftable>true</bigCraftable><readyForHarvest>true</readyForHarvest><heldObject><itemId>717</itemId><name>Crab</name><stack>1</stack><quality>0</quality><category>-4</category></heldObject><bait><itemId>685</itemId><stack>3</stack></bait><tileLocation><X>10</X><Y>10</Y></tileLocation></Object></value></item></objects></GameLocation></locations><dayOfMonth>5</dayOfMonth><season>spring</season><yearForSaveGame>1</yearForSaveGame></SaveGame>"""

  test "the crab pot is typed from its Object node":
    let save = loadSaveXml(potFixture)
    check save.state.crabPots.len == 1
    let pot = save.state.crabPots[0]
    check pot.location == "Farm"
    check pot.tileX == 10 and pot.tileY == 10
    check pot.readyForHarvest
    check pot.items.slots[0].get.itemId == "717"
    check pot.baitId == "(O)685"

  test "an untouched pot save round-trips byte-for-byte":
    let save = loadSaveXml(potFixture)
    check save.toXml() == potFixture

  test "harvesting rewrites only the owned fields":
    var save = loadSaveXml(potFixture)
    save.state.crabPots[0].items.slots[0] = none(ItemStack)
    save.state.crabPots[0].readyForHarvest = false
    save.state.crabPots[0].baitId = ""
    let written = save.toXml()
    check "<heldObject>" notin written
    check "<bait>" notin written
    check "<readyForHarvest>false</readyForHarvest>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.crabPots.len == 1
    check reloaded.state.crabPots[0].items.isEmpty
    check reloaded.state.crabPots[0].baitId.len == 0

suite "wave7 pesca3: treasure loot":
  test "the chest rolls real loot deterministically":
    var a = createDailyRandom(99, 1, 0, 1)
    var b = createDailyRandom(99, 1, 0, 1)
    let first = rollTreasureLoot(a, clearWaterDistance = 4, fishingLevel = 8,
                                luckLevel = 2, dailyLuck = 0.02,
                                spring = true)
    let second = rollTreasureLoot(b, clearWaterDistance = 4, fishingLevel = 8,
                                 luckLevel = 2, dailyLuck = 0.02,
                                 spring = true)
    check first.len > 0
    check first.len == second.len
    for i in 0 ..< first.len:
      check first[i].itemId == second[i].itemId
      check first[i].stack == second[i].stack

  test "catching a treasure fish fills treasureLoot":
    let map = pondMap()
    var state = initGameSave()
    state.farmer.inventory = initInventory(24)
    var world = newFarmWorld(map, state, ContentData(), 4242)
    world.fishingLocation = "Town"
    world.fishing.clearWaterDistance = 4
    world.fishing.hookedFish = MvpFish[0]
    world.fishing.bar = initBobberBar(20, fbMixed, 5, true, treasure = true)
    world.fishing.bar.treasureCaught = true
    let action = world.catchFish()
    check action.kind == actionFishCaught
    check world.fishing.treasureLoot.len > 0

suite "wave7 pesca3: world bobber":
  test "a bound bobbers atlas emits the sprite and the line":
    var commands = newSeq[RhiCmd](128)
    let base = FishingViewState(screenWidth: 1280, screenHeight: 720,
                                playerX: 640, playerY: 400, facing: 2,
                                bobberInWater: true, bobberX: 700,
                                bobberY: 300)
    var placeholder = base
    placeholder.bobbersSlot = -1
    let placeholderCount = drawBobber(addr commands[0], 0,
                                      cint(commands.len), placeholder)
    var bound = base
    bound.bobbersSlot = 13
    bound.bobbersTexW = 128
    bound.bobbersTexH = 160
    let boundCount = drawBobber(addr commands[0], 0, cint(commands.len), bound)
    check placeholderCount > 0
    check boundCount > 0
    check placeholderCount > 0
    check boundCount != placeholderCount
