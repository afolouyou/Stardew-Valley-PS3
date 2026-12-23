## Wave 15 lane WORLD: Minecart networks and the Forest raccoon stump.
##
## Pure host-only checks: no map staging, no device.

import std/[json, tables, unittest]
import stardew_ps3/content/actions
import stardew_ps3/sim/[minecart, quarry, raccoon]

const MinecartFixture = """
{
  "Default": {
    "UnlockCondition": "PLAYER_HAS_MAIL Host ccBoilerRoom Received",
    "LockedMessage": null,
    "ChooseDestinationMessage": null,
    "BuyTicketMessage": null,
    "Destinations": [
      {
        "Id": "Mines",
        "DisplayName": "[LocalizedText Strings\\Locations:MineCart_Destination_Mines]",
        "Condition": "PLAYER_HAS_MAIL Any landslideDone",
        "Price": 0,
        "TargetLocation": "Mine",
        "TargetTile": { "X": 13, "Y": 9 },
        "TargetDirection": "right"
      },
      {
        "Id": "Quarry",
        "DisplayName": "[LocalizedText Strings\\Locations:MineCart_Destination_Quarry]",
        "Condition": "PLAYER_HAS_MAIL Host ccCraftsRoom Received",
        "Price": 0,
        "TargetLocation": "Mountain",
        "TargetTile": { "X": 124, "Y": 12 },
        "TargetDirection": null
      },
      {
        "Id": "Town",
        "DisplayName": "[LocalizedText Strings\\Locations:MineCart_Destination_Town]",
        "Condition": null,
        "Price": 0,
        "TargetLocation": "Town",
        "TargetTile": { "X": 105, "Y": 80 },
        "TargetDirection": "right"
      }
    ]
  }
}
"""

proc fixtureNetworks(): Table[string, MinecartNetwork] =
  parseMinecartNetworks(parseJson(MinecartFixture))

suite "wave 15 minecart network":
  test "Data/Minecarts rows keep their destinations and warp targets":
    let networks = fixtureNetworks()
    check networks.hasKey("Default")
    let network = networks["Default"]
    check network.destinations.len == 3
    check network.destinations[1].id == "Quarry"
    check network.destinations[1].targetLocation == "Mountain"
    check network.destinations[1].targetX == 124
    check network.destinations[1].targetY == 12

  test "PLAYER_HAS_MAIL honours the Host/Any selector and trailing Received":
    check gameStateQueryMet("", ["ccBoilerRoom"])
    check gameStateQueryMet("PLAYER_HAS_MAIL Host ccBoilerRoom Received",
                            ["ccBoilerRoom"])
    check not gameStateQueryMet("PLAYER_HAS_MAIL Host ccBoilerRoom Received",
                                ["ccCraftsRoom"])
    check gameStateQueryMet("PLAYER_HAS_MAIL Any landslideDone",
                            ["landslideDone"])
    # Unknown queries fail closed instead of unlocking silently.
    check not gameStateQueryMet("ANY \"farming 5\"", ["x"])

  test "the network unlock gate is the boiler room mail":
    let network = fixtureNetworks()["Default"]
    check not networkUnlocked(network, ["ccCraftsRoom"])
    check networkUnlocked(network, ["ccBoilerRoom"])

  test "the cart you stand at never lists itself":
    let network = fixtureNetworks()["Default"]
    let fromQuarry = availableDestinations(network, "Quarry",
                                           ["ccBoilerRoom", "ccCraftsRoom",
                                            "landslideDone"])
    check fromQuarry.len == 2
    check fromQuarry[0].id == "Mines"
    check fromQuarry[1].id == "Town"

  test "destination conditions filter the list":
    let network = fixtureNetworks()["Default"]
    let mail = ["ccBoilerRoom"]
    let options = availableDestinations(network, "", mail)
    check options.len == 1
    check options[0].id == "Town"
    check availableDestinations(network, "", ["ccBoilerRoom",
                                              "ccCraftsRoom"])[0].id == "Quarry"

  test "a locked network opens no menu":
    let attempt = openMinecartMenu("Default", "Quarry", fixtureNetworks(),
                                   [])
    check attempt.locked
    check not attempt.opened
    check not attempt.menu.open

  test "an unlocked network opens with a wrapping cursor":
    var attempt = openMinecartMenu("Default", "Quarry", fixtureNetworks(),
                                   ["ccBoilerRoom", "ccCraftsRoom",
                                    "landslideDone"])
    check attempt.opened
    check not attempt.locked
    check attempt.menu.open
    check attempt.menu.options.len == 2
    check attempt.menu.selectedDestination() == 0
    attempt.menu.moveMinecartCursor(-1)
    check attempt.menu.cursor == 1
    attempt.menu.moveMinecartCursor(1)
    check attempt.menu.cursor == 0
    attempt.menu.closeMinecartMenu()
    check not attempt.menu.open
    check attempt.menu.selectedDestination() == -1

  test "the display token falls back to the destination id":
    let network = fixtureNetworks()["Default"]
    check minecartDisplayName(network.destinations[1]) == "Quarry"

suite "wave 15 mountain quarry runtime":
  test "the constructor passes are deterministic and stay in the rectangle":
    var a = initQuarryState(7)
    var b = initQuarryState(7)
    a.quarryPasses(1, proc(x, y: int): bool = true, 10)
    b.quarryPasses(1, proc(x, y: int): bool = true, 10)
    check a.spawns == b.spawns
    check a.spawns.len > 0
    for spawn in a.spawns:
      check spawn.x >= QuarryRectX
      check spawn.x < QuarryRectX + QuarryRectW
      check spawn.y >= QuarryRectY
      check spawn.y < QuarryRectY + QuarryRectH

  test "a blocked tile consumes the draw but spawns nothing":
    var state = initQuarryState(3)
    state.quarryPasses(5, proc(x, y: int): bool = false, 10)
    check state.spawns.len == 0

  test "spawns block and can be taken once":
    var state = initQuarryState(11)
    state.quarryPasses(2, proc(x, y: int): bool = true, 10)
    let spawn = state.spawns[0]
    check state.quarryBlocks(spawn.x, spawn.y)
    let taken = state.takeQuarrySpawn(spawn.x, spawn.y)
    check taken.x == spawn.x
    check taken.y == spawn.y
    check not state.quarryBlocks(spawn.x, spawn.y)
    # Taking the same tile twice yields nothing.
    check state.takeQuarrySpawn(spawn.x, spawn.y).itemId.len == 0

  test "object states and loot resolve the special nodes":
    var state = initQuarryState(5)
    state.quarryPasses(3, proc(x, y: int): bool = true, 10)
    for obj in state.quarryObjectStates():
      check obj.spriteIndex.len > 0
    check quarryLoot(QuarrySpawn(kind: qsObject,
                                 itemId: "BasicCoalNode0")).itemId == "382"
    check quarryLoot(QuarrySpawn(kind: qsObject,
                                 itemId: "SeedSpot")).itemId == "770"
    check quarryLoot(QuarrySpawn(kind: qsObject, itemId: "764")).itemId == "764"
    check quarryLoot(QuarrySpawn(kind: qsTree)).itemId == "388"

suite "wave 15 raccoon stump":
  test "without raccoonTreeFallen the stump does nothing":
    check raccoonStumpAction([], 100) == rsaUnavailable

  test "the seed count picks hint versus repair":
    check raccoonStumpAction([RaccoonTreeFallenMail], 99) == rsaHint
    check raccoonStumpAction([RaccoonTreeFallenMail], 100) == rsaCanFix
    check raccoonStumpAction([RaccoonTreeFallenMail,
                              RaccoonMovedInMail], 100) == rsaAlreadyFixed
    check raccoonStumpAction([RaccoonTreeFallenMail], 100,
                             [RaccoonStumpWorldState]) == rsaAlreadyFixed

  test "the hint adds quest 134 only once":
    check shouldAddStumpQuest([RaccoonTreeFallenMail])
    check not shouldAddStumpQuest([RaccoonTreeFallenMail,
                                   RaccoonCheckedStumpMail])

suite "wave 15 map action parsing":
  test "MinecartTransport carries the network and the excluded destination":
    let action = parseMapAction("MinecartTransport Default Mines")
    check action.kind == mapActionMinecart
    check action.targetName == "Default"
    check action.excludeDestination == "Mines"

  test "a bare MinecartTransport falls back to the Default network":
    let action = parseMapAction("MinecartTransport")
    check action.kind == mapActionMinecart
    check action.targetName == ""
    check action.excludeDestination == ""

  test "FixRaccoonStump is recognised":
    check parseMapAction("FixRaccoonStump").kind == mapActionFixRaccoonStump
