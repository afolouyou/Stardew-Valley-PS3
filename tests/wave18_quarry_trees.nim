## Wave 18: the Quarry's trees are drawn.
##
## Mountain places ordinary Trees in the north-east region
## (Mountain.cs:238-321); the port simulates them (blocking + choppable) and,
## since the terrain atlas exists, now hands them to the scene as extra trees
## alongside the Farm's own list.

import std/[unittest]

import stardew_ps3/sim/quarry

suite "wave18 quarry trees":
  test "only tree spawns become draw trees":
    var state: QuarryState
    state.spawns = @[
      QuarrySpawn(kind: qsTree, x: 3, y: 4, treeType: 2, growthStage: 1),
      QuarrySpawn(kind: qsObject, x: 5, y: 6, itemId: "290")]
    let trees = state.quarryTrees()
    check trees.len == 1
    check trees[0].tileX == 3
    check trees[0].tileY == 4
    check trees[0].treeType == "2"
    check trees[0].growthStage == 1

  test "object spawns stay in the objects list":
    var state: QuarryState
    state.spawns = @[
      QuarrySpawn(kind: qsTree, x: 3, y: 4, treeType: 1, growthStage: 1),
      QuarrySpawn(kind: qsObject, x: 5, y: 6, itemId: "290")]
    check state.quarryObjectStates().len == 1
    check state.quarryObjectStates()[0].tileX == 5
