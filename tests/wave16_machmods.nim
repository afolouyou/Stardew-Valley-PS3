## Wave 16 lane MACHINE-STACK-MODS: ISpawnItemData.StackModifiers on machine
## outputs. Anchor: StardewValley.Internal/ItemQueryResolver.cs:918-948
## (ApplyItemFields: min/max roll, then Utility.ApplyQuantityModifiers).
## The deterministic outputCount overload (FIDELITY_GAPS L4) was removed; the
## RNG overload is now the only entry point.

import std/[json, options, tables, unittest]
import stardew_ps3/sim/[items, machines, rng]

proc objectItem(id: string, stack = 1): ItemStack =
  initItemStack("Object", id, stack)

proc rulesOf(json: string): MachineRuleSet =
  parseMachineRuleSet(parseJson(json))

proc outputOf(json: string): MachineOutput =
  ## One (BC)13 row with a single rule/output, for the resolution tests.
  let rules = rulesOf("""{"(BC)13": {"outputRules": [
    {"id": "R", "outputs": [""" & json & """]}]}}""")
  rules.rules["13"][0].outputs[0]

suite "wave 16 machine stack modifiers":

  test "stackModifiers and stackModifierMode parse from the output row":
    let rules = rulesOf("""{"(BC)13": {"outputRules": [
      {"id": "R", "outputs": [{
        "id": "O", "itemId": "(O)334", "minStack": 1, "maxStack": 1,
        "stackModifiers": [
          {"modification": "Multiply", "amount": 2},
          {"modification": "Add", "amount": 1}
        ],
        "stackModifierMode": "Stack"}]}]}}""")
    let output = rules.rules["13"][0].outputs[0]
    check output.stackModifiers.len == 2
    check output.stackModifiers[0].modification == "Multiply"
    check output.stackModifiers[0].amount == 2.0
    check output.stackModifiers[1].modification == "Add"
    check output.stackModifierMode == "Stack"

  test "Stack mode applies each modifier to the running count after the roll":
    # Pinned 2/2 rolls exactly 2; (2 + 2) * 3 = 12.
    let output = outputOf("""{
      "id": "O", "itemId": "(O)334", "minStack": 2, "maxStack": 2,
      "stackModifiers": [
        {"modification": "Add", "amount": 2},
        {"modification": "Multiply", "amount": 3}
      ]}""")
    var machine = initMachine(machineFurnace, 0, 0)
    var context = defaultMachineContext()
    let resolved = resolveOutput(output, objectItem("378", 5), machine, context)
    check resolved.isSome
    check resolved.get.stack == 12

  test "Minimum and Maximum modes keep one candidate from the original value":
    # Original roll 2: candidates are 2+2=4 and 2*3=6.
    let minimum = outputOf("""{
      "id": "O", "itemId": "(O)334", "minStack": 2, "maxStack": 2,
      "stackModifierMode": "Minimum",
      "stackModifiers": [
        {"modification": "Add", "amount": 2},
        {"modification": "Multiply", "amount": 3}
      ]}""")
    let maximum = outputOf("""{
      "id": "O", "itemId": "(O)334", "minStack": 2, "maxStack": 2,
      "stackModifierMode": "Maximum",
      "stackModifiers": [
        {"modification": "Add", "amount": 2},
        {"modification": "Multiply", "amount": 3}
      ]}""")
    var machine = initMachine(machineFurnace, 0, 0)
    var context = defaultMachineContext()
    check resolveOutput(minimum, objectItem("378", 5), machine, context).get.stack == 4
    check resolveOutput(maximum, objectItem("378", 5), machine, context).get.stack == 6

  test "modifiers apply even when no min/max range is pinned":
    # No range keeps the created stack (1), then Set rewrites it.
    let output = outputOf("""{
      "id": "O", "itemId": "(O)334",
      "stackModifiers": [{"modification": "Set", "amount": 5}]}""")
    var machine = initMachine(machineFurnace, 0, 0)
    var context = defaultMachineContext()
    let resolved = resolveOutput(output, objectItem("378", 5), machine, context)
    check resolved.isSome
    check resolved.get.stack == 5

  test "no range and no modifiers keeps the resolved item stack":
    let output = outputOf("""{"id": "O", "itemId": "(O)334"}""")
    var machine = initMachine(machineFurnace, 0, 0)
    var context = defaultMachineContext()
    let resolved = resolveOutput(output, objectItem("378", 5), machine, context)
    check resolved.isSome
    check resolved.get.stack == 1

  test "randomAmount draws from the shared RNG stream":
    let output = outputOf("""{
      "id": "O", "itemId": "(O)334",
      "stackModifiers": [{"modification": "Set", "randomAmount": [4, 6]}]}""")
    var machine = initMachine(machineFurnace, 0, 0)
    var context = defaultMachineContext()
    context.rng = initCompatRandom(1)
    let resolved = resolveOutput(output, objectItem("378", 5), machine, context)
    check resolved.isSome
    check resolved.get.stack in [4, 6]
