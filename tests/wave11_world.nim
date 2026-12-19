## Wave 11: mine stone/ore drops and charged tools.
## Reference decompilation (read-only):
##   SV/StardewValley/GameLocation.cs (OnStoneDestroyed :14831-14883,
##     breakStone :14884-15114)
##   SV/StardewValley.Locations/MineShaft.cs (checkStoneForItems :3614-3689,
##     getOreIdForLevel :3690-3750)
##   SV/StardewValley/Farmer.cs (toolPowerIncrease :6932-6995)
##   SV/StardewValley/Game1.cs (tool hold :13030-13050)

import std/[options, strutils, tables, unittest]

import stardew_ps3/content/[data, map]
import stardew_ps3/sim/[collision, crops, items, mines, model, rng, world]

## 20x20 grass map: every Back tile is passable sheet tile 1.
let testMapJson = """{"format":"sdv-map-1","width":20,"height":20,"tileWidth":64,"tileHeight":64,"properties":{},"tileSheets":[{"id":"sheet","image":"test","sheetWidth":1,"sheetHeight":1,"tileWidth":16,"tileHeight":16,"tileCount":2,"tileProperties":{"0":{"Diggable":"T"}}}],"layers":[{"id":"Back","width":20,"height":20,"properties":{},"tiles":[""" &
  repeat("1,", 20 * 20 - 1) & "1]}]}"

proc testContent(): ContentData =
  result.crops = initTable[string, CropData]()
  result.objects = initTable[string, ObjectData]()

proc floorWith(itemId: string, kind: MineObjectKind): MineFloor =
  MineFloor(level: 5, area: 0, width: 20, height: 20, stonesLeft: 1,
            objects: @[MineObject(x: 1, y: 1, itemId: itemId, kind: kind)])

suite "wave 11 world: mine stone drops":
  test "an ore node is breakable and yields its ore":
    # GameLocation.breakStone "751" -> (O)378, 5 mining XP (:14989-14996).
    var floor = floorWith("751", moOre)
    let before = floor.stonesLeft
    let broke = floor.breakStoneAt(1, 1, 1'u32, 12345'u64)
    check broke.broke
    check broke.itemId == "751"
    check broke.xp == 5
    check broke.loot.len == 1
    check broke.loot[0].itemId == "378"
    check floor.objects.len == 0
    # stonesLeftOnThisLevel-- runs for every breakable object (MineShaft:3624).
    check floor.stonesLeft == before - 1

  test "the Miner profession adds one ore":
    # GameLocation.cs:14886-14891: num2 = professions.Contains(18) ? 1 : 0.
    var plain = floorWith("751", moOre)
    var miner = floorWith("751", moOre)
    let a = plain.breakStoneAt(1, 1, 1'u32, 12345'u64)
    let b = miner.breakStoneAt(1, 1, 1'u32, 12345'u64,
                               professions = [18])
    check a.loot[0].itemId == b.loot[0].itemId
    check b.loot[0].count == a.loot[0].count + 1

  test "regular stone drops are deterministic":
    var first = floorWith("32", moStone)
    var second = floorWith("32", moStone)
    let a = first.breakStoneAt(1, 1, 7'u32, 99'u64, 2, 0.05)
    let b = second.breakStoneAt(1, 1, 7'u32, 99'u64, 2, 0.05)
    check a.broke and b.broke
    check a.loot == b.loot
    check a.xp == b.xp

  test "Skull Cavern ore selection follows getOreIdForLevel":
    var rng = initCompatRandom(5)
    for _ in 0 ..< 20:
      check oreIdForLevel(150, rng) in ["378", "380", "384", "386"]

suite "wave 11 world: charged tools":
  proc chargeWorld(upgradeLevel: int): FarmWorld =
    var state = initGameSave()
    state.farmer.inventory = initInventory(4)
    state.farmer.inventory.slots[0] = some(ItemStack(
      itemType: "Hoe", itemId: "Hoe", name: "Hoe", stack: 1,
      upgradeLevel: upgradeLevel, salePriceOverride: -1))
    state.farmer.positionX = 0
    state.farmer.positionY = 64
    state.farmer.facing = ord(Down)
    newFarmWorld(loadMapFromString(testMapJson), state, testContent(), 7)

  test "holding a charged hoe widens the area on release":
    var game = chargeWorld(2)
    # Press starts the charge instead of acting (Game1.cs:13030-13050).
    let press = game.step(PlayerInput(use: true, useHeld: true))
    check press.kind == actionNone
    check game.toolCharging
    # 600 ms is one tier (Game1.cs:13040); fixed steps are ~16.7 ms.
    for _ in 0 ..< 40:
      check game.step(PlayerInput(useHeld: true)).kind == actionNone
    let release = game.step(PlayerInput(useHeld: false))
    check release.kind == actionHoed
    check not game.toolCharging
    # Power 1 is a 3-tile line ahead: origin plus two more tiles.
    check game.state.farm.dirtIndexAt(0, 2) >= 0
    check game.state.farm.dirtIndexAt(0, 3) >= 0
    check game.state.farm.dirtIndexAt(0, 4) >= 0

  test "a tap still acts immediately with power 0":
    var game = chargeWorld(2)
    check game.step(PlayerInput(use: true)).kind == actionHoed
    check game.state.farm.dirtIndexAt(0, 3) < 0

  test "a basic tool never charges":
    var game = chargeWorld(0)
    check game.step(PlayerInput(use: true, useHeld: true)).kind == actionHoed
    check not game.toolCharging
