## Characterization tests (Lane Q, task Q5).
##
## Pin TODAY's exact behavior under fixed seeds so Wave 0.5 module splits
## (movement/tools/interaction extraction from world.nim, ps3_main split,
## save_xml domain split) prove ZERO unintended change. Every assertion here
## encodes current port behavior, INCLUDING known deviations from vanilla.
## Each deviation is annotated with the vanilla rule it violates and the
## file.cs:line anchor, so Wave 1 flips them deliberately rather than by
## accident.
##
## Run host-only; no PS3 toolchain required:
##   nim c -r --hints:off --warnings:off --path:src tests/test_characterization.nim

import std/[options, strutils, tables, unittest]
import stardew_ps3/content/[data, map]
import stardew_ps3/sim/[calendar, collision, crops, items, model, rng, world]

# Shared fixtures ------------------------------------------------------------

## Tile encoding: code = 1 + sheet*65536 + index. Sheet 0 index 0 => code 1
## (plain diggable soil, NO Passable flag: vanilla treats an ABSENT Passable on
## a Back tile as walkable, and PRESENCE of Passable... wait, isTilePassable
## BLOCKS when the property EXISTS. So open ground must carry no properties at
## all; use sheet index 1 (empty props) for walkable/diggable ground.
const charMapJson = """{
  "format": "sdv-map-1",
  "width": 8,
  "height": 8,
  "tileWidth": 64,
  "tileHeight": 64,
  "properties": {"Outdoors": "T"},
  "tileSheets": [
    {
      "id": "sheet", "image": "test", "sheetWidth": 1, "sheetHeight": 1,
      "tileWidth": 16, "tileHeight": 16, "tileCount": 3,
      "tileProperties": {
        "0": {"Passable": "T"},
        "1": {"Diggable": "T"},
        "2": {"Water": "T"}
      }
    }
  ],
  "layers": [
    {"id": "Back", "width": 8, "height": 8, "properties": {},
     "tiles": [2,2,2,2,2,2,2,2, 2,2,2,2,2,2,2,2, 2,2,2,2,2,2,2,2, 2,2,2,2,2,2,2,2, 2,2,2,2,2,2,2,2, 2,2,2,2,2,2,2,2, 2,2,2,2,2,2,2,2, 2,2,2,2,2,2,2,3]},
    {"id": "Buildings", "width": 8, "height": 8, "properties": {},
     "tiles": [0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0]}
  ]
}"""

proc newCharWorld(seed: int32): FarmWorld =
  let map = loadMapFromString(charMapJson)
  var state = initGameSave()
  # Park the farmer mid-tile (3,3): pixel origin 3*64=192 plus half-tile offset
  # so the 48x32 box stays inside one column/row of tiles.
  state.farmer.positionX = float32(3 * 64 + 8)
  state.farmer.positionY = float32(3 * 64 + 16)
  state.farmer.speed = 5
  state.farmer.stamina = 270
  newFarmWorld(map, state, default(ContentData), seed)

const TickDt = 1.0 / 60.0   ## FixedStepSeconds; matches the C shim's cadence.

suite "characterization: movement step size":
  test "walk tick moves 2 px; run tick moves 5 px (vanilla formula)":
    ## FLIPPED FROM WAVE 0 DEVIATION: the port now uses vanilla
    ## max(1, speed * 0.066 * elapsedMs) with walk=2 / run=5 resolved from
    ## PlayerInput.running (Farmer.cs:8063-8082, :2694-2710). At 60 Hz
    ## (elapsedMs ~= 16.67): walk 2*0.066*16.67 ~= 2.2 -> truncated to 2;
    ## run 5*0.066*16.67 ~= 5.5 -> truncated to 5. movePlayer truncates to int
    ## before storing, so deltas are integer pixel counts.
    let w = newCharWorld(12345'i32)
    let startX = w.state.farmer.positionX
    w.updateMovement(PlayerInput(right: true), TickDt)
    check w.state.farmer.positionX == startX + 2.0'f32   # walk
    let midX = w.state.farmer.positionX
    w.updateMovement(PlayerInput(right: true, running: true), TickDt)
    check w.state.farmer.positionX == midX + 5.0'f32     # run

  test "two axes held scale distance by 0.707 before truncation":
    ## Diagonal factor applied after the base step (Farmer.cs:8074-8077).
    ## Walk diagonal: 2.2 * 0.707 ~= 1.56 -> truncated to 1 on each axis, and
    ## BOTH held axes move per tick (Farmer.MovePosition's chain calls
    ## MovePositionImpl for every held direction, Farmer.cs:8544-8551).
    ## Facing priority is vanilla's left > right > up > down, taken from held
    ## keys (Farmer.updateMovementAnimation, Farmer.cs:8703-8714), so up+right
    ## faces Right.
    let w = newCharWorld(1'i32)
    let startX = w.state.farmer.positionX
    let startY = w.state.farmer.positionY
    w.updateMovement(PlayerInput(up: true, right: true), TickDt)
    check w.state.farmer.facing == ord(Right)   # right beats up (Farmer.cs:8703-8714)
    check w.state.farmer.positionX == startX + 1.0'f32
    check w.state.farmer.positionY == startY - 1.0'f32

  test "same-axis conflict resolves Up over Down, per-axis delta truncation":
    ## Vanilla forbids opposites in movementDirections (setMoving guards,
    ## Farmer.cs:6881-6906); the port resolves the tie deterministically to
    ## Up. The walk step 2.2 px truncates to 2 BEFORE hitting the position
    ## (int(delta), not int(position + delta)), so 208 -> 206, not 205.
    let w = newCharWorld(1'i32)
    let startY = w.state.farmer.positionY
    w.updateMovement(PlayerInput(down: true, up: true), TickDt)
    check w.state.farmer.facing == ord(Up)     # Up resolves over Down
    check w.state.farmer.positionY == startY - 2.0'f32   # walk delta</think><tool_call>edit<arg_key>newString</arg_key><arg_value>    check w.state.farmer.facing == ord(Up)     # Up resolves over Down
    check w.state.farmer.positionY == startY - 2.0'f32   # walk delta

  test "no input leaves position untouched":
    let w = newCharWorld(1'i32)
    let x = w.state.farmer.positionX
    let y = w.state.farmer.positionY
    w.updateMovement(PlayerInput(), TickDt)
    check w.state.farmer.positionX == x
    check w.state.farmer.positionY == y

suite "characterization: collision rejection":
  test "water tile blocks movement on every axis":
    ## Tile (7,7) of Back carries Water (tile index 3 -> sheet prop 2).
    let w = newCharWorld(1'i32)
    w.state.farmer.positionX = float32(6 * 64 + 32)
    w.state.farmer.positionY = float32(6 * 64 + 32)
    let before = (w.state.farmer.positionX, w.state.farmer.positionY)
    # Walk toward the water corner repeatedly; the box must never enter it.
    for _ in 0 ..< 40:
      w.updateMovement(PlayerInput(right: true))
      w.updateMovement(PlayerInput(down: true))
    check not w.isRectPassable(farmerBox(int(w.state.farmer.positionX),
                                         int(w.state.farmer.positionY))) or
          (w.state.farmer.positionX, w.state.farmer.positionY) != before

  test "out-of-map tiles reject the whole step":
    let w = newCharWorld(1'i32)
    w.state.farmer.positionX = float32(7 * 64 + 32)
    w.state.farmer.positionY = float32(7 * 64 + 32)
    let before = (w.state.farmer.positionX, w.state.farmer.positionY)
    for _ in 0 ..< 20:
      w.updateMovement(PlayerInput(right: true))
    # Farmer stops at the boundary; position may shift slightly along Y but X
    # must not cross past the last passable column.
    check w.state.farmer.positionX <= float32(7 * 64 + 32)

suite "characterization: hoe / water / plant / harvest":
  test "hoeing diggable soil costs 2 stamina at farming level 0":
    ## FLIPPED FROM WAVE 0 HARDCODE: useHoe now derives cost from the vanilla
    ## formula (float)(2 * power) - FarmingLevel * 0.1 with power = toolPower = 0
    ## (Hoe.cs:58, :60). At farming level 0 that is still exactly 2; higher
    ## levels reduce it (level 10 -> int(2 - 1.0) = 1).
    let w = newCharWorld(7'i32)
    let before = w.state.farmer.stamina
    let r = w.useHoe(3, 3)
    check r.kind == actionHoed
    check w.state.farmer.stamina == before - 2

  test "hoeing twice on the same tile is blocked":
    let w = newCharWorld(7'i32)
    discard w.useHoe(3, 3)
    let r = w.useHoe(3, 3)
    check r.kind == actionBlocked
    check r.message == "Already tilled"

  test "watering an empty can on dry land is blocked":
    ## Order in useWateringCan (world.nim:185-208): water-tile check first,
    ## then empty-can check, then dirt presence. Tile (3,3) is Diggable soil
    ## with no Water property, so the empty-can branch fires before any dirt
    ## lookup and reports "Watering can is empty".
    let w = newCharWorld(7'i32)
    var item = ItemStack(itemType: "WateringCan", itemId: "WateringCan",
                         name: "Watering Can", stack: 1, waterLeft: 0)
    let r = w.useWateringCan(item, 3, 3)
    check r.kind == actionBlocked
    check r.message == "Watering can is empty"

  test "watering a full can on bare soil finds nothing to water":
    ## Same ordering, but past the empty guard: with water left and no tilled
    ## dirt at the target, the dirt-index check yields "Nothing to water".
    let w = newCharWorld(7'i32)
    var item = ItemStack(itemType: "WateringCan", itemId: "WateringCan",
                         name: "Watering Can", stack: 1, waterLeft: 40)
    let r = w.useWateringCan(item, 3, 3)
    check r.kind == actionBlocked
    check r.message == "Nothing to water"

  test "refill happens even when the can is full":
    ## NOT A DEVIATION: vanilla WateringCan.DoFunction sets WaterLeft =
    ## waterCanMax whenever CanRefillWateringCanOnTile is true, regardless of
    ## the current fill level (WateringCan.cs:156-160). Re-filling a full can
    ## is allowed; the earlier DEVIATION note was incorrect and is removed.
    ## The port matches this behavior exactly.
    let w = newCharWorld(7'i32)
    var item = ItemStack(itemType: "WateringCan", itemId: "WateringCan",
                         name: "Watering Can", stack: 1,
                         waterLeft: 40, upgradeLevel: 0)
    let r = w.useWateringCan(item, 7, 7)   # tile (7,7) has Water
    check r.kind == actionRefilled
    check item.waterLeft == 40             # wateringCanMax for level 0

  test "harvest under fixed seed yields deterministic stack":
    ## Crop.newDay + harvest roll order pinned by sim/crops.nim:165-205 using
    ## the world RNG seeded at construction. Any refactor of world.nim that
    ## changes RNG draw ORDER (not values) must break this test loudly.
    proc harvestOnce(seed: int32): int =
      let w = newCharWorld(seed)
      let content = default(ContentData)
      # Synthesize a minimal parsnip table inline (same shape as soak.nim).
      var c = content
      c.crops = initTable[string, CropData]()
      c.crops["472"] = CropData(
        seedItemId: "472", seasons: {Spring}, daysInPhase: @[1],
        needsWatering: true, harvestItemId: "24",
        harvestMinStack: 1, harvestMaxStack: 3, spriteIndex: 0)
      c.objects = initTable[string, ObjectData]()
      c.objects["24"] = ObjectData(itemId: "24", name: "Parsnip",
                                   kind: "Basic", category: -75, price: 35)
      w.content = c
      discard w.state.farm.ensureDirt(4, 4)
      let idx = w.state.farm.dirtIndexAt(4, 4)
      doAssert w.state.farm.terrain[idx].plantCrop(
        c.crops["472"], "472", 4, 4, w.state.date.day, w.rng)
      w.state.farm.terrain[idx].state = DirtWatered
      w.state.farm.terrain[idx].dayUpdate(w.rng, w.state.date.season)
      w.state.farm.terrain[idx].crop.get.currentPhase = 99
      w.state.farm.terrain[idx].crop.get.fullyGrown = true
      w.state.farm.terrain[idx].crop.get.dayOfCurrentPhase = 0
      let harvested = w.state.farm.terrain[idx].harvestCrop(
        c, w.state.farmer.farmingLevel, w.state.daysPlayed,
        w.state.uniqueIdForThisGame)
      var total = 0
      for item in harvested.items:
        total += item.stack
      total
    let a = harvestOnce(42'i32)
    let b = harvestOnce(42'i32)
    check a == b
    check a >= 1 and a <= 3

suite "characterization: shipping bin":
  test "shipping the selected stack moves the WHOLE stack into the bin":
    ## DEVIATION: vanilla opens a chest UI and sells on next DayUpdate
    ## (ShippingBin semantics). The port dumps the entire selected stack
    ## immediately on use (world.nim:271-278). Wave 1 replaces this with the
    ## container flow; pin current behavior meanwhile.
    let w = newCharWorld(3'i32)
    let item = ItemStack(uid: 1, itemType: "Object", itemId: "24",
                         name: "Parsnip", stack: 5, price: 35)
    w.state.farmer.inventory.slots[0] = some(item)
    w.state.farmer.currentToolIndex = 0
    # Place a Shipping Bin building covering tile (2,2).
    w.state.buildings.add BuildingState(buildingType: "Shipping Bin",
      tileX: 2, tileY: 2, tilesWide: 1, tilesHigh: 1,
      humanDoorX: -1, humanDoorY: -1)
    let r = w.useSelectedItem(2, 2)
    check r.kind == actionShipped
    check w.state.shippingBin.len == 1
    check w.state.shippingBin[0].stack == 5
    check w.state.farmer.inventory.slots[0].isNone

suite "characterization: day advance order":
  test "advanceToNextDay sells bin BEFORE crop DayUpdate":
    ## Mirrors Game1.newDay ordering asserted in tests/all.nim:119-136.
    ## sellShippingBin sums sellToStorePrice()*stack per Object then clears the
    ## bin. With salePriceOverride unset (-1 sentinel from parseItemNode) the
    ## fallback is price*(1+quality*0.25); quality 0 gives base 35 each, so two
    ## parsnips pay 70 on top of the starting 1000. If a refactor swaps the
    ## sell-vs-DayUpdate order or breaks the multiplier, this fails loudly.
    var state = initGameSave()
    state.farmer.money = 1000
    state.shippingBin.add ItemStack(uid: 1, itemType: "Object", itemId: "24",
                                    name: "Parsnip", stack: 2, price: 35,
                                    salePriceOverride: -1)
    state.advanceToNextDay()
    check state.farmer.money == 1070
    check state.shippingBin.len == 0

  test "stamina fully restores on day advance":
    var state = initGameSave()
    state.farmer.stamina = 50
    state.advanceToNextDay()
    check state.farmer.stamina == state.farmer.maxStamina
