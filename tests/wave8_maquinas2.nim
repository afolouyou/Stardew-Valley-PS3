## Wave 8 lane MAQUINAS2: the machine output methods and data fields that were
## still inert. Anchors: StardewValley/Object.cs (OutputMachine and the
## Output* methods), MachineDataUtility.cs (tokens, modifiers, stats, effects),
## Cask.cs and StardewValley.GameData/Machines.

import std/[json, options, strutils, tables, unittest]
import stardew_ps3/sim/[calendar, items, machines, rng]

proc objectItem(id: string, stack = 1): ItemStack =
  initItemStack("Object", id, stack)

proc rulesOf(json: string): MachineRuleSet =
  parseMachineRuleSet(parseJson(json))

proc singleRule(json: string, kind: MachineKind): MachineRule =
  let rules = rulesOf(json)
  machineRules(rules, kind)[0]

suite "wave 8 machines: output methods and data fields":

  test "parser keeps the MachineItemOutput fields beyond the MVP set":
    let rules = rulesOf("""{"(BC)13": {
      "workingEffectChance": 0.33, "wobbleWhileWorking": true,
      "additionalConsumedItems": [{"itemId": "(O)388", "requiredCount": 5}],
      "statsToIncrementWhenLoaded": [{"statName": "TimesLoadedFurnace"}],
      "statsToIncrementWhenHarvested": [
        {"statName": "BarsSmelted", "requiredTags": ["category_metal_resources"]}],
      "loadEffects": [{"id": "Load", "shakeDuration": 200, "interval": 50,
                       "frames": [0, 1, 2],
                       "sounds": [{"id": "hammer", "delay": 100}]}],
      "outputRules": [{"id": "R", "minutesUntilReady": 30,
        "triggers": [{"trigger": "ItemPlacedInMachine", "requiredItemId": "(O)378",
                      "requiredCount": 5}],
        "outputs": [{"id": "O", "itemId": "(O)334",
          "objectInternalName": "{0} Bar", "copyColor": true,
          "copyQuality": true, "qualityModifierMode": "Stack",
          "qualityModifiers": [{"modification": "Add", "amount": 1}],
          "priceModifierMode": "Maximum",
          "priceModifiers": [{"modification": "Multiply", "amount": 2}],
          "condition": "TRUE"}]}]}}""")
    let flags = rules.machineFlags(machineFurnace)
    check flags.wobbleWhileWorking
    check flags.workingEffectChance == 0.33
    check flags.additionalConsumedItems.len == 1
    check flags.additionalConsumedItems[0].itemId == "(O)388"
    check flags.additionalConsumedItems[0].requiredCount == 5
    check flags.statsToIncrementWhenLoaded.len == 1
    check flags.statsToIncrementWhenHarvested[0].requiredTags ==
      @["category_metal_resources"]
    check flags.loadEffects.len == 1
    check flags.loadEffects[0].shakeDuration == 200
    check flags.loadEffects[0].frames == @[0, 1, 2]
    check flags.loadEffects[0].sounds[0].delay == 100
    let output = machineRules(rules, machineFurnace)[0].outputs[0]
    check output.objectInternalName == "{0} Bar"
    check output.copyColor
    check output.qualityModifierMode == "Stack"
    check output.qualityModifiers[0].amount == 1.0
    check output.priceModifierMode == "Maximum"
    check output.condition == "TRUE"

  test "literal TRUE/FALSE conditions resolve without a world query":
    let item = objectItem("24", 1)
    check conditionMatches("TRUE", item)
    check not conditionMatches("FALSE", item)
    check not conditionMatches("LOCATION_SEASON Target Winter", item)

  test "output id tokens expand from the drop-in and the nearby flower":
    var parsnip = objectItem("24", 3)
    parsnip.name = "Parsnip"
    parsnip.quality = 2
    parsnip.preservedParentSheetIndex = "698"
    var context = defaultMachineContext()
    check formatOutputId("DROP_IN_ID", parsnip, context) == "(O)24"
    check formatOutputId("DROP_IN_PRESERVE", parsnip, context) == "698"
    check formatOutputId("DROP_IN_QUALITY", parsnip, context) == "2"
    check formatOutputId("NEARBY_FLOWER_ID", parsnip, context) == "-1"
    context.nearbyFlowerItemId = "(O)258"
    check formatOutputId("NEARBY_FLOWER_ID", parsnip, context) == "(O)258"
    # An unchanged query is returned verbatim.
    check formatOutputId("(O)334", parsnip, context) == "(O)334"

  test "bee house honey uses the nearby flower and its name":
    var context = defaultMachineContext()
    context.nearbyFlowerItemId = "258"
    context.objectNames["258"] = "Tulip"
    context.objectPrices["258"] = 30
    let honey = flavoredOutput("FLAVORED_ITEM Honey 258", ItemStack(), context)
    check honey.isSome
    check honey.get.itemId == "340"
    check honey.get.preserve == "Honey"
    check honey.get.preservedParentSheetIndex == "258"
    check honey.get.name == "Tulip Honey"
    check honey.get.price == 160
    # No flower -> wild honey keeps the vanilla -1 preserved id.
    let wild = flavoredOutput("FLAVORED_ITEM Honey -1", ItemStack(), context)
    check wild.get.name == "Wild Honey"
    check wild.get.preservedParentSheetIndex == "-1"

  test "solar panel produces an accumulator and sunny days shave a day":
    let rule = singleRule("""{"(BC)231": {"allowLoadWhenFull": true,
      "outputRules": [{"id": "Default", "minutesUntilReady": -1,
        "triggers": [{"trigger": "DayUpdate", "requiredCount": 1}],
        "outputs": [{"id": "Default",
          "outputMethod": "StardewValley.Object, Stardew Valley: OutputSolarPanel"}]}]}}""",
      machineSolarPanel)
    var context = defaultMachineContext()
    context.timeOfDay = 600
    context.isOutdoors = true
    context.isRaining = false
    var machines = @[initMachine(machineSolarPanel, 1, 1)]
    dayUpdateMachines(machines, MachineRuleSet(rules: {machineSolarPanel: @[rule]}.toTable), context)
    check machines[0].heldObject.get.itemId == "787"
    check machines[0].minutesUntilReady ==
      calculateMinutesUntilMorning(600, 7) - 2400
    # Indoors (or rain) keeps the full seven-day morning count.
    var indoors = @[initMachine(machineSolarPanel, 2, 2)]
    var indoorContext = defaultMachineContext()
    indoorContext.timeOfDay = 600
    dayUpdateMachines(indoors, MachineRuleSet(rules: {machineSolarPanel: @[rule]}.toTable), indoorContext)
    check indoors[0].minutesUntilReady == calculateMinutesUntilMorning(600, 7)

  test "statue of endless fortune prefers the birthday NPC's favorite":
    var context = defaultMachineContext()
    context.birthdayFavoriteItem = "(O)221"
    let birthday = outputStatueOfEndlessFortune(context)
    check birthday.item.get.qualifiedId == "(O)221"
    var plain = defaultMachineContext()
    plain.rng = initCompatRandom(1)
    let first = outputStatueOfEndlessFortune(plain)
    check first.item.get.qualifiedId in ["(O)72", "(O)337", "(O)749", "(O)336"]
    var repeat = defaultMachineContext()
    repeat.rng = initCompatRandom(1)
    check outputStatueOfEndlessFortune(repeat).item.get.qualifiedId ==
      first.item.get.qualifiedId

  test "deconstructor returns the most valuable recipe ingredient":
    var context = defaultMachineContext()
    context.craftingRecipes["Wood Fence"] = "388 2/Field/322/false/default/"
    context.objectPrices["388"] = 2
    var fence = objectItem("322", 1)
    fence.name = "Wood Fence"
    let output = outputDeconstructor(fence, context)
    check output.item.get.itemId == "388"
    check output.item.get.stack == 2
    # No recipe -> no output.
    var unknown = objectItem("999", 1)
    unknown.name = "Unknown"
    check outputDeconstructor(unknown, context).item.isNone
    # (O)710 special case: two copper bars.
    context.craftingRecipes["Crystalarium"] = "99 1/Crystalarium/710/false/"
    var special = objectItem("710", 1)
    special.name = "Crystalarium"
    let bars = outputDeconstructor(special, context)
    check bars.item.get.itemId == "334"
    check bars.item.get.stack == 2

  test "geode crusher uses the world geode loot table":
    var context = defaultMachineContext()
    context.geodeLoot["(O)535"] = "(O)390"
    let geode = objectItem("535", 1)
    check outputGeodeCrusher(geode, context).item.get.itemId == "390"
    var ignored = geode
    ignored.contextTags = @["geode_crusher_ignored"]
    check outputGeodeCrusher(ignored, context).item.isNone
    check outputGeodeCrusher(objectItem("536", 1), context).item.isNone

  test "incubator needs an accepted house and applies incubation time":
    var context = defaultMachineContext()
    context.eggAnimalHouse["180"] = "Coop"
    context.validOccupantTypes = @["Coop", "Barn"]
    context.eggIncubationTime["180"] = 6000
    let egg = objectItem("180", 1)
    let hatched = outputIncubator(egg, context)
    check hatched.item.get.itemId == "180"
    check hatched.overrideMinutes == 6000
    var wrongHouse = defaultMachineContext()
    wrongHouse.eggAnimalHouse["180"] = "Barn"
    wrongHouse.validOccupantTypes = @["Coop"]
    check outputIncubator(egg, wrongHouse).item.isNone
    # Unknown animal data still incubates at the vanilla default 9000.
    var defaultTime = defaultMachineContext()
    defaultTime.eggAnimalHouse["180"] = "Coop"
    defaultTime.validOccupantTypes = @["Coop"]
    check outputIncubator(egg, defaultTime).overrideMinutes == 9000

  test "anvil reforges a rainbow-capable trinket in ten minutes":
    var context = defaultMachineContext()
    context.trinketCanBeReforged["1"] = true
    var trinket = initItemStack("Trinket", "1", 1)
    let reforged = outputAnvil(trinket, context)
    check reforged.item.get.itemId == "1"
    check reforged.overrideMinutes == 10
    var cannot = defaultMachineContext()
    check outputAnvil(trinket, cannot).item.isNone
    check outputAnvil(objectItem("334", 1), context).item.isNone

  test "mushroom log reads nearby trees and keeps a deterministic roll":
    var context = defaultMachineContext()
    context.rng = initCompatRandom(42)
    context.nearbyTrees = @[MachineTree(treeType: "1", growthStage: 5,
                                        hasMoss: true)]
    let logged = outputMushroomLog(initMachine(machineMushroomLog, 0, 0), context)
    # One tree means a two-entry pool: the tree's red mushroom (type 1) and
    # the generic fallback. Across seeds the tree entry must appear.
    var sawTreeEntry = logged.item.get.itemId == "257"
    for seed in 1 .. 40:
      var probe = defaultMachineContext()
      probe.rng = initCompatRandom(int32(seed))
      probe.nearbyTrees = context.nearbyTrees
      let item = outputMushroomLog(initMachine(machineMushroomLog, 0, 0), probe)
      if item.item.get.itemId == "257":
        sawTreeEntry = true
    check sawTreeEntry
    check logged.item.get.stack == 1
    var repeat = defaultMachineContext()
    repeat.rng = initCompatRandom(42)
    repeat.nearbyTrees = context.nearbyTrees
    let again = outputMushroomLog(initMachine(machineMushroomLog, 0, 0), repeat)
    check again.item.get.itemId == logged.item.get.itemId
    check again.item.get.quality == logged.item.get.quality

  test "cask only ages in a cellar location and hands out the next quality":
    let wine = objectItem("348", 1)
    var outside = defaultMachineContext()
    check outputCask(wine, outside).item.isNone
    var cellar = defaultMachineContext()
    cellar.isCaskLocation = true
    let aged = outputCask(wine, cellar)
    check aged.item.get.quality == 1
    check aged.overrideDays == 56
    var iridium = wine
    iridium.quality = 4
    check outputCask(iridium, cellar).item.isNone

  test "additional consumed items gate loading and are consumed":
    let rules = rulesOf("""{"(BC)13": {
      "additionalConsumedItems": [{"itemId": "(O)388", "requiredCount": 5}],
      "outputRules": [{"id": "R", "minutesUntilReady": 30,
        "triggers": [{"trigger": "ItemPlacedInMachine",
                      "requiredItemId": "(O)378", "requiredCount": 5}],
        "outputs": [{"id": "O", "itemId": "(O)334"}]}]}}""")
    var machine = initMachine(machineFurnace, 0, 0)
    var context = defaultMachineContext()
    context.inventory = initInventory(2)
    discard context.inventory.add(objectItem("388", 4))
    let refused = machine.loadIntoMachine(objectItem("378", 5), rules, context)
    check refused.status == machineUseNotEnoughItems
    check refused.requiredCount == 5
    discard context.inventory.add(objectItem("388", 3))
    let loaded = machine.loadIntoMachine(objectItem("378", 5), rules, context)
    check loaded.status == machineUseSuccess
    consumeAdditionalItems(context.inventory, rules.machineFlags(machineFurnace))
    check countId(context.inventory, "(O)388") == 2

  test "quality, price modifiers and internal name apply to the output":
    let rules = rulesOf("""{"(BC)13": {"outputRules": [{"id": "R",
      "minutesUntilReady": 10,
      "triggers": [{"trigger": "ItemPlacedInMachine",
                    "requiredItemId": "(O)378", "requiredCount": 1}],
      "outputs": [{"id": "O", "itemId": "(O)334",
        "objectInternalName": "{0} Bar", "copyQuality": true,
        "qualityModifiers": [{"modification": "Add", "amount": 1}],
        "qualityModifierMode": "Stack",
        "copyPrice": true,
        "priceModifiers": [{"modification": "Multiply", "amount": 2}],
        "priceModifierMode": "Stack"}]}]}}""")
    var input = objectItem("378", 5)
    input.quality = 1
    input.price = 100
    input.name = "Copper Ore"
    var machine = initMachine(machineFurnace, 0, 0)
    var context = defaultMachineContext()
    let result = machine.loadIntoMachine(input, rules, context)
    check result.status == machineUseSuccess
    check machine.heldObject.get.quality == 2
    check machine.heldObject.get.price == 200
    check machine.heldObject.get.name == "Copper Ore Bar"

  test "load and harvest stats are reported by name":
    let rules = rulesOf("""{"(BC)13": {
      "statsToIncrementWhenLoaded": [{"statName": "TimesLoaded"}],
      "statsToIncrementWhenHarvested": [
        {"statName": "BarsCollected", "requiredTags": ["category_metal_resources"]}],
      "outputRules": [{"id": "R", "minutesUntilReady": 0,
        "triggers": [{"trigger": "ItemPlacedInMachine",
                      "requiredItemId": "(O)378", "requiredCount": 1}],
        "outputs": [{"id": "O", "itemId": "(O)334"}]}]}}""")
    var machine = initMachine(machineFurnace, 0, 0)
    var context = defaultMachineContext()
    let loaded = machine.loadIntoMachine(objectItem("378", 1), rules, context)
    check loaded.stats == @["TimesLoaded"]
    var inventory = initInventory(1)
    let collected = collectMachineOutput(machine, inventory,
                                         rules.machineFlags(machineFurnace))
    check collected.status == machineUseSuccess
    # (O)334 has no category tag in a bare ItemStack, so the tag-gated stat
    # does not fire; the matching path is covered by the tag helper below.
    check collected.stats.len == 0
    var bar = objectItem("334", 1)
    bar.category = -15
    check statsToIncrement(
      rules.machineFlags(machineFurnace).statsToIncrementWhenHarvested,
      bar) == @["BarsCollected"]

  test "load effects and working animation follow the machine flags":
    let rules = rulesOf("""{"(BC)13": {
      "wobbleWhileWorking": true,
      "loadEffects": [{"id": "Load", "shakeDuration": 250, "interval": 50,
                       "frames": [0, 1, 2, 3]}],
      "workingEffects": [{"id": "Work", "interval": 100,
                          "frames": [0, 1]}],
      "outputRules": [{"id": "R", "minutesUntilReady": 30,
        "triggers": [{"trigger": "ItemPlacedInMachine",
                      "requiredItemId": "(O)378", "requiredCount": 5}],
        "outputs": [{"id": "O", "itemId": "(O)334"}]}]}}""")
    let flags = rules.machineFlags(machineFurnace)
    var machine = initMachine(machineFurnace, 0, 0)
    applyLoadEffects(machine, flags)
    check machine.shakeTimer == 250
    check machine.animationFrames == 4
    tickMachineAnimation(machine, 120)
    check machine.animationFrame == 2
    check machine.shakeTimer == 130
    var context = defaultMachineContext()
    discard machine.loadIntoMachine(objectItem("378", 5), rules, context)
    check wobbles(machine, flags)
    applyWorkingEffect(machine, flags)
    check machine.animationFrames == 2

  test "DayUpdate clears contents marked TRUE and produces again":
    let rules = rulesOf("""{"(BC)127": {
      "clearContentsOvernightCondition": "TRUE",
      "outputRules": [{"id": "Default", "minutesUntilReady": 0,
        "triggers": [{"trigger": "DayUpdate", "requiredCount": 1}],
        "outputs": [{"id": "Default",
          "outputMethod": "StardewValley.Object, Stardew Valley: OutputStatueOfEndlessFortune"}]}]}}""")
    var machine = initMachine(machineStatueOfEndlessFortune, 0, 0)
    machine.heldObject = some(objectItem("72", 1))
    machine.readyForHarvest = true
    var machines = @[machine]
    var context = defaultMachineContext()
    context.rng = initCompatRandom(1)
    dayUpdateMachines(machines, rules, context)
    check machines[0].heldObject.isSome
    check machines[0].heldObject.get.qualifiedId in
      ["(O)72", "(O)337", "(O)749", "(O)336"]

  test "new special machines join the registry with their dumped metadata":
    for kind in [machineSolarPanel, machineStatueOfEndlessFortune,
                 machineDeconstructor, machineAnvil, machineGeodeCrusher,
                 machineIncubator, machineMushroomLog, machineCask,
                 machineWoodChipper, machineBeeHouse]:
      check kind in KnownMachineIds
      check machineKindForBigCraftable(qualifiedMachineId(kind)).isSome
    check machineName(machineSolarPanel) == "Solar Panel"
    check machineName(machineAnvil) == "Anvil"
    check machineName(machineMushroomLog) == "Mushroom Log"
    check machineSpriteIndex(machineAnvil) == 293
    check machineSpriteIndex(machineMushroomLog) == 283
    check machinePrice(machineWoodChipper) == 500
    check machinePrice(machineSolarPanel) == 0
