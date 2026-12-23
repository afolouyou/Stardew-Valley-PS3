## Wave 18: the mine coal cart.
##
## MineShaft tile 194 (MineShaft.cs:3097-3105) plays the open/ship sounds,
## bumps the cart tile, drops six coal debris and consumes one cart from the
## level's permanent data (MineShaft.updateMineLevelData(2, -1)). Object 382
## is Coal.

import std/[tables, unittest]

import stardew_ps3/sim/mines

suite "wave18 mine coal cart":
  test "opening a cart drops six coal and consumes one cart":
    var state = initMineState()
    state.permanentMineChanges[7] = initMineInfo()
    let cart = state.openCoalCart(7)
    check cart.opened
    check cart.loot.len == 6
    for itemId in cart.loot:
      check itemId == CoalCartItemId
    check state.permanentMineChanges[7].coalCartsLeft == 0

  test "an exhausted level leaves the cart alone":
    var state = initMineState()
    state.permanentMineChanges[7] = initMineInfo()
    state.permanentMineChanges[7].coalCartsLeft = 0
    let cart = state.openCoalCart(7)
    check not cart.opened
    check cart.loot.len == 0
    check state.permanentMineChanges[7].coalCartsLeft == 0

  test "a second open on the same level is refused":
    var state = initMineState()
    check state.openCoalCart(3).opened
    check not state.openCoalCart(3).opened

suite "wave18 mine treasure-room specials":
  test "the level-100 chest holds a Stardrop once":
    var consumed = initTable[int, bool]()
    let first = specialChestLoot(100, consumed)
    check first.consume
    check first.itemId == "434"
    consumed[100] = true
    let again = specialChestLoot(100, consumed)
    check not again.consume
    check again.itemId.len == 0

  test "ordinary floors have no special chest loot":
    let none = specialChestLoot(90, initTable[int, bool]())
    check not none.consume
