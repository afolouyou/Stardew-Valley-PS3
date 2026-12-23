## Wave 18: the event `speed` command and the farmer's event speed branch.
##
## Event.Speed (Event.cs:705-724) sets farmerAddedSpeed for the current farmer
## actor, and Farmer.getMovementSpeed reads it while an event runs
## (Farmer.cs:8084: max(0, farmerAddedSpeed - 2) added to the base speed).

import std/[unittest]

import stardew_ps3/sim/[event_commands, movement, world]

proc newVm(script: string): EventVm =
  initEventVm("none/-1000 -1000/farmer 1 1 2/" & script,
              farmerTileX = 1, farmerTileY = 1)

proc runUntilEnd(vm: var EventVm) =
  var guard = 0
  while vm.phase notin {epAwaitingEnd, epDone} and guard < 500:
    inc guard
    discard vm.stepEvent(1000)

suite "wave18 event speed":
  test "speed farmer sets farmerAddedSpeed and the actor speed":
    var vm = newVm("speed farmer 7/end")
    runUntilEnd(vm)
    check vm.farmerAddedSpeed == 7
    let index = vm.findActor("farmer")
    check index >= 0
    check vm.actors[index].speed == 7

  test "speed on another actor leaves farmerAddedSpeed alone":
    var vm = initEventVm("none/-1000 -1000/farmer 1 1 2 Abigail 3 3 2/" &
                         "speed Abigail 5/end", farmerTileX = 1,
                         farmerTileY = 1)
    runUntilEnd(vm)
    check vm.farmerAddedSpeed == 0
    let abigail = vm.findActor("Abigail")
    check abigail >= 0
    check vm.actors[abigail].speed == 5

  test "a malformed speed line is skipped without changing state":
    var vm = newVm("speed farmer/end")
    runUntilEnd(vm)
    check vm.farmerAddedSpeed == 0

  test "scripted event movement adds max(0, farmerAddedSpeed - 2)":
    # Farmer.cs:8084-8089: the event branch is the integer formula
    # max(1, baseSpeed + max(0, farmerAddedSpeed - 2)), not the dt one.
    let input = PlayerInput()
    var ctx = defaultMovementContext()
    ctx.eventActive = true
    ctx.eventUp = true
    ctx.eventFarmerAddedSpeed = 7
    check movementDistance(input, 16.0, ctx) == 7.0   # (2 + 5)
    ctx.eventFarmerAddedSpeed = 1
    check movementDistance(input, 16.0, ctx) == 2.0   # max(0, 1 - 2) = 0
