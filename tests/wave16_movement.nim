## Wave 16 Lane M1: Farmer.getMovementSpeed (Farmer.cs:8063-8090).
## Each branch is checked against the decompiled formula with a real line cite.

import std/[options, tables, unittest]
import stardew_ps3/sim/[items, model, movement, world]

const Dt = 1.0 / 60.0   ## one fixed tick; elapsedMs = 16.6667

proc near(a, b: float64): bool = abs(a - b) < 0.0001

suite "wave16 movement: Farmer.getMovementSpeed":
  test "walk and run use speed * 0.066 * elapsedMs (Farmer.cs:8071-8073)":
    check near(movementDistance(PlayerInput(right: true), Dt,
                                defaultMovementContext()), 2.2)
    check near(movementDistance(PlayerInput(right: true, running: true), Dt,
                                defaultMovementContext()), 5.5)

  test "two directions scale by 0.707 after the base step (Farmer.cs:8074-8077)":
    check near(movementDistance(PlayerInput(up: true, right: true), Dt,
                                defaultMovementContext()), 2.2 * 0.707)

  test "temporarySpeedBuff adds to addedSpeed (Farmer.cs:8073, :492)":
    let ctx = MovementContext(canRun: true, temporarySpeedBuff: 1.0'f32)
    check near(movementDistance(PlayerInput(right: true), Dt, ctx), 3.3)

  test "eventUp suppresses addedSpeed and temporarySpeedBuff (Farmer.cs:8073)":
    let ctx = MovementContext(canRun: true, speedBonus: 2.0'f32,
                              temporarySpeedBuff: 1.0'f32,
                              eventActive: true, eventUp: true,
                              eventPlayerControlSequence: true)
    check near(movementDistance(PlayerInput(right: true), Dt, ctx), 2.2)

  test "buff 19 freezes only when no event runs (Farmer.cs:8078-8081)":
    check near(movementDistance(PlayerInput(right: true), Dt,
                                MovementContext(canRun: true, frozen: true)),
               0.0)
    let inEvent = MovementContext(canRun: true, frozen: true,
                                  eventActive: true, eventUp: true,
                                  eventPlayerControlSequence: true)
    check near(movementDistance(PlayerInput(right: true), Dt, inEvent), 2.2)

  test "tool strafe is a flat 2 px, no dt and no diagonal factor (Farmer.cs:8065-8068)":
    let before = MovementContext(canRun: true, usingTool: true,
                                 canReleaseTool: true, toolPower: 0,
                                 toolHoldElapsedMs: 150)
    check not canStrafeForToolUse(before)
    check near(movementDistance(PlayerInput(right: true), Dt, before), 2.2)
    var after = before
    after.toolHoldElapsedMs = 151
    check canStrafeForToolUse(after)
    # Two held axes still get 2 px each: the 0.707 branch is never reached.
    check near(movementDistance(PlayerInput(up: true, right: true), Dt, after),
               2.0)
    # Once toolPower reached 1 the 150 ms wait no longer applies.
    var powered = before
    powered.toolPower = 1
    check canStrafeForToolUse(powered)
    check near(movementDistance(PlayerInput(right: true), Dt, powered), 2.0)

  test "tool strafe needs canReleaseTool (Farmer.cs:8565)":
    let ctx = MovementContext(canRun: true, usingTool: true,
                              canReleaseTool: false, toolPower: 3,
                              toolHoldElapsedMs: 900)
    check not canStrafeForToolUse(ctx)
    check near(movementDistance(PlayerInput(right: true), Dt, ctx), 2.2)

  test "horse adds 4.6, carrot 0.4 and Book_Horse 0.5 (Farmer.cs:8073)":
    let plain = MovementContext(canRun: true, ridingHorse: true)
    check near(movementDistance(PlayerInput(right: true), Dt, plain),
               6.6 * 0.066 * 1000.0 * Dt)
    let full = MovementContext(canRun: true, ridingHorse: true,
                               mountAteCarrotToday: true, hasBookHorse: true)
    check near(movementDistance(PlayerInput(right: true), Dt, full), 8.25)

  test "event branch clamps to an integer sqrt diagonal (Farmer.cs:8084-8089)":
    let ctx = MovementContext(canRun: true, eventActive: true, eventUp: true,
                              eventFarmerAddedSpeed: 5)
    check near(movementDistance(PlayerInput(right: true), Dt, ctx), 5.0)
    # max(1, (int)sqrt(2 * 5 * 5) / 2) = max(1, 7 div 2) = 3, not 3.535.
    check near(movementDistance(PlayerInput(up: true, right: true), Dt, ctx),
               3.0)

  test "event branch without eventUp keeps addedSpeed + mount/5 (Farmer.cs:8084)":
    let onFoot = MovementContext(canRun: true, eventActive: true,
                                 eventUp: false, speedBonus: 1.0'f32,
                                 temporarySpeedBuff: 0.5'f32)
    check near(movementDistance(PlayerInput(right: true), Dt, onFoot), 3.5)
    let mounted = MovementContext(canRun: true, eventActive: true,
                                  eventUp: false, speedBonus: 1.0'f32,
                                  ridingHorse: true)
    check near(movementDistance(PlayerInput(right: true), Dt, mounted), 8.0)

  test "bathing clothes force the walk speed (Farmer.cs:9063)":
    check near(movementDistance(PlayerInput(right: true, running: true), Dt,
                                MovementContext(canRun: false)), 2.2)

  test "the step is clamped to at least 1 px (Farmer.cs:8073)":
    check near(movementDistance(PlayerInput(right: true), 0.001,
                                defaultMovementContext()), 1.0)

  test "world context forwards the live tool charge and Book_Horse":
    var w = FarmWorld()
    w.state.farmer.inventory.slots = @[
      some(ItemStack(itemType: "Hoe", itemId: "21", upgradeLevel: 2))]
    w.state.farmer.currentToolIndex = 0
    w.state.farmer.playerStats["Book_Horse"] = 1
    w.toolCharging = true
    w.toolChargeMs = 700
    let ctx = w.movementContext()
    check ctx.usingTool and ctx.canReleaseTool
    check ctx.toolPower == 1          # 700 div 600, capped by upgrade level 2
    check ctx.toolHoldElapsedMs == 700
    check ctx.hasBookHorse
    check canStrafeForToolUse(ctx)
