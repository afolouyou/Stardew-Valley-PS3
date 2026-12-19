## Wave 12 lane MACHINES: the machine data fields and book reading that were
## still inert. Anchors: StardewValley/Object.cs (PlaceInMachine, OutputMachine,
## minutesElapsed, updateWhenCurrentLocation, readBook),
## MachineDataUtility.cs (tokens, CopyColor, effects, stats),
## ItemContextTagManager.cs and Farmer.cs.

import std/[json, options, sets, tables, unittest]
import stardew_ps3/sim/[books, items, machines, model, rng, skills]

proc objectItem(id: string, stack = 1): ItemStack =
  initItemStack("Object", id, stack)

proc bookItem(id: string): ItemStack =
  initItemStack("Object", id, 1)

proc rulesOf(json: string): MachineRuleSet =
  parseMachineRuleSet(parseJson(json))

proc newFarmer(): FarmerState =
  ## A farmer with the containers readBook touches initialised.
  result.playerStats = initTable[string, int]()
  result.knownCookingRecipes = initHashSet[string]()
  result.knownRecipes = initHashSet[string]()

suite "wave 12 machines: messages, color and effects":

  test "invalid count/item messages parse and surface on refusals":
    let rules = rulesOf("""{"(BC)13": {
      "invalidCountMessage": "Need {{count}} ore",
      "invalidItemMessage": "Not an ore",
      "additionalConsumedItems": [{"itemId": "(O)388", "requiredCount": 5,
                                   "invalidCountMessage": "Need wood"}],
      "outputRules": [{"id": "R", "minutesUntilReady": 30,
        "invalidCountMessage": "Need 5 ore",
        "triggers": [{"trigger": "ItemPlacedInMachine",
                      "requiredItemId": "(O)378", "requiredCount": 5}],
        "outputs": [{"id": "O", "itemId": "(O)334"}]}]}}""")
    let flags = rules.machineFlags(machineFurnace)
    check flags.invalidCountMessage == "Need {{count}} ore"
    check flags.invalidItemMessage == "Not an ore"
    check flags.additionalConsumedItems[0].invalidCountMessage == "Need wood"
    check machineRules(rules, machineFurnace)[0].invalidCountMessage == "Need 5 ore"
    var machine = initMachine(machineFurnace, 0, 0)
    var context = defaultMachineContext()
    context.inventory = initInventory(1)
    # Missing additional item wins before any rule is considered
    # (Object.cs:2431-2448).
    let noWood = machine.loadIntoMachine(objectItem("378", 5), rules, context)
    check noWood.status == machineUseNotEnoughItems
    check noWood.invalidMessage == "Need wood"
    # With the wood present but too little ore, the rule message applies
    # (Object.cs:2452-2469).
    discard context.inventory.add(objectItem("388", 5))
    let fewOre = machine.loadIntoMachine(objectItem("378", 2), rules, context)
    check fewOre.status == machineUseNotEnoughItems
    check fewOre.invalidMessage == "Need 5 ore"
    # No rule at all falls back to MachineData.InvalidItemMessage.
    let wrong = machine.loadIntoMachine(objectItem("9", 1), rules, context)
    check wrong.status == machineUseWrongItem
    check wrong.invalidMessage == "Not an ore"

  test "rule without its own message falls back to the machine message":
    let rules = rulesOf("""{"(BC)13": {"invalidCountMessage": "Machine count",
      "outputRules": [{"id": "R", "minutesUntilReady": 30,
        "triggers": [{"trigger": "ItemPlacedInMachine",
                      "requiredItemId": "(O)378", "requiredCount": 5}],
        "outputs": [{"id": "O", "itemId": "(O)334"}]}]}}""")
    var machine = initMachine(machineFurnace, 0, 0)
    var context = defaultMachineContext()
    context.inventory = initInventory(1)
    let result = machine.loadIntoMachine(objectItem("378", 1), rules, context)
    check result.status == machineUseNotEnoughItems
    check result.invalidMessage == "Machine count"

  test "CopyColor carries the input color tag onto the output":
    let rules = rulesOf("""{"(BC)13": {"outputRules": [{"id": "R",
      "minutesUntilReady": 10,
      "triggers": [{"trigger": "ItemPlacedInMachine",
                    "requiredItemId": "(O)378", "requiredCount": 1}],
      "outputs": [{"id": "O", "itemId": "(O)334", "copyColor": true}]}]}}""")
    var input = objectItem("378", 1)
    input.contextTags = @["color_copper", "ore"]
    var machine = initMachine(machineFurnace, 0, 0)
    var context = defaultMachineContext()
    check machine.loadIntoMachine(input, rules, context).status == machineUseSuccess
    check machine.heldObject.get.color == "color_copper"
    # Without a color tag nothing is copied.
    var plain = objectItem("378", 1)
    plain.contextTags = @["ore"]
    var other = initMachine(machineFurnace, 0, 0)
    discard other.loadIntoMachine(plain, rules, context)
    check other.heldObject.get.color == ""

  test "colorFromTags only accepts the vanilla switch names":
    check colorFromTags(@["color_red"]) == "color_red"
    check colorFromTags(@["COLOR_GOLD"]) == "color_gold"
    check colorFromTags(@["color_not_a_color"]) == ""
    check colorFromTags(@["ore", "color_iridium"]) == "color_iridium"

  test "effect condition gates the animation and sounds keep their delay":
    let effect = MachineEffect(id: "Load", condition: "TRUE", shakeDuration: 120,
                               interval: 40, frames: @[0, 1],
                               sounds: @[MachineSound(id: "hammer", delay: 0),
                                         MachineSound(id: "clank", delay: 250)])
    var machine = initMachine(machineFurnace, 0, 0)
    machine.lastInputItem = some(objectItem("378", 1))
    machine.applyLoadEffects(MachineFlags(loadEffects: @[effect]))
    check machine.shakeTimer == 120
    check machine.animationFrames == 2
    check effect.effectSounds.len == 2
    check effect.effectSounds[1].id == "clank"
    check effect.effectSounds[1].delay == 250
    # A failing condition leaves the machine untouched (MachineDataUtility.cs:318-330).
    var gated = initMachine(machineFurnace, 0, 0)
    gated.applyLoadEffects(MachineFlags(loadEffects: @[
      MachineEffect(id: "No", condition: "FALSE", shakeDuration: 99,
                    frames: @[0])]))
    check gated.shakeTimer == 0
    check gated.animationFrames == 0

  test "loading returns the delayed sounds of the applied load effect":
    let rules = rulesOf("""{"(BC)13": {
      "loadEffects": [{"id": "Load", "shakeDuration": 10, "frames": [0],
                       "sounds": [{"id": "hammer", "delay": 100}]}],
      "outputRules": [{"id": "R", "minutesUntilReady": 10,
        "triggers": [{"trigger": "ItemPlacedInMachine",
                      "requiredItemId": "(O)378", "requiredCount": 1}],
        "outputs": [{"id": "O", "itemId": "(O)334"}]}]}}""")
    var machine = initMachine(machineFurnace, 0, 0)
    var context = defaultMachineContext()
    let loaded = machine.loadIntoMachine(objectItem("378", 1), rules, context)
    check loaded.status == machineUseSuccess
    check loaded.effectId == "Load"
    check loaded.sounds.len == 1
    check loaded.sounds[0].delay == 100

  test "showNextIndex follows the working/ready flags":
    let rules = rulesOf("""{"(BC)13": {
      "showNextIndexWhileWorking": true, "showNextIndexWhenReady": false,
      "outputRules": [{"id": "R", "minutesUntilReady": 10,
        "triggers": [{"trigger": "ItemPlacedInMachine",
                      "requiredItemId": "(O)378", "requiredCount": 1}],
        "outputs": [{"id": "O", "itemId": "(O)334"}]}]}}""")
    var machine = initMachine(machineFurnace, 0, 0)
    var context = defaultMachineContext()
    discard machine.loadIntoMachine(objectItem("378", 1), rules, context)
    check machine.showNextIndex          # working (Object.cs:2607-2610)
    machine.minutesElapsed(10)
    check machine.readyForHarvest
    check not machine.showNextIndex       # ready, ShowNextIndexWhenReady false

  test "ready flips the next sprite when the data asks for it":
    var machine = initMachine(machineFurnace, 0, 0)
    machine.heldObject = some(objectItem("334", 1))
    machine.minutesUntilReady = 10
    machine.showNextIndexWhenReady = true
    machine.minutesElapsed(10)
    check machine.readyForHarvest
    check machine.showNextIndex

  test "shake timer decays even without an animation":
    var machine = initMachine(machineFurnace, 0, 0)
    machine.shakeTimer = 100
    machine.tickMachineAnimation(30)
    check machine.shakeTimer == 70

  test "working effect chance is rolled by the time tick":
    let flags = MachineFlags(workingEffectChance: 1.0,
                             workingEffects: @[MachineEffect(id: "Work",
                               interval: 100, frames: @[0, 1])])
    var machine = initMachine(machineFurnace, 0, 0)
    machine.heldObject = some(objectItem("334", 1))
    var rng = initCompatRandom(1)
    check machine.rollWorkingEffect(flags, rng)
    check machine.animationFrames == 2
    # No held object -> no roll.
    var empty = initMachine(machineFurnace, 0, 0)
    check not empty.rollWorkingEffect(flags, rng)

suite "wave 12 books: Object.readBook":

  test "skill books grant 250 xp to the skill named by the last digit":
    var farmer = newFarmer()
    let result = readBook(farmer, bookItem("SkillBook_2"))
    check result.kind == bookReadSkillBook
    check farmer.foragingXp == 250
    check result.xpGained.len == 1
    check result.xpGained[0].skill == skForaging
    # A level was reached, so vanilla shows no improvement message
    # (Object.cs:3387-3395).
    check farmer.foragingLevel == 1
    check result.levelUps.len >= 1
    check result.message.len == 0
    # At max level 250 XP cannot level up, so the message does show.
    var maxed = newFarmer()
    maxed.foragingLevel = 10
    maxed.foragingXp = xpForLevel(10)
    let maxedResult = readBook(maxed, bookItem("SkillBook_2"))
    check maxedResult.levelUps.len == 0
    check maxedResult.message.len > 0

  test "a skill book that levels up reports the level":
    var farmer = newFarmer()
    farmer.farmingXp = 90
    let result = readBook(farmer, bookItem("SkillBook_0"))
    check farmer.farmingLevel == 1
    check result.levelUps.len >= 1

  test "a malformed skill book id is ignored":
    var farmer = newFarmer()
    check readBook(farmer, bookItem("SkillBook_x")).kind == bookReadIgnored

  test "rereading a book grants tag xp or 20 to every skill":
    var farmer = newFarmer()
    farmer.playerStats["Book_Roe"] = 1
    var roe = bookItem("Book_Roe")
    roe.contextTags = @["book_xp_fishing"]
    let tagResult = readBook(farmer, roe)
    check tagResult.kind == bookReadAlreadyRead
    check farmer.fishingExperience == 100
    check ReadABookMail in farmer.mail.received
    var plain = newFarmer()
    plain.playerStats["Book_Trash"] = 1
    let plainResult = readBook(plain, bookItem("Book_Trash"))
    check plainResult.xpGained.len == 5
    check plain.farmingXp == 20
    check plain.fishingExperience == 20
    check plain.foragingXp == 20
    check plain.miningXp == 20
    check plain.combatXp == 20

  test "PurpleBook grants 250 xp to every skill":
    var farmer = newFarmer()
    let result = readBook(farmer, bookItem("PurpleBook"))
    check result.kind == bookReadPurple
    check farmer.farmingXp == 250
    check farmer.fishingExperience == 250
    check farmer.foragingXp == 250
    check farmer.miningXp == 250
    check farmer.combatXp == 250

  test "Queen of Sauce cookbook learns every cooking-channel recipe once":
    var farmer = newFarmer()
    var tv = initTable[string, string]()
    tv["0"] = "Fried Egg/A classic breakfast."
    tv["1"] = "Omelet/Eggs and milk."
    let first = readBook(farmer, bookItem("Book_QueenOfSauce"), tv)
    check first.kind == bookReadQueenOfSauce
    check first.learnedRecipes.len == 2
    check "Fried Egg" in farmer.knownCookingRecipes
    check "Omelet" in farmer.knownCookingRecipes
    check farmer.playerStats["Book_QueenOfSauce"] == 1
    # The second read is the already-read branch: no new recipes.
    let second = readBook(farmer, bookItem("Book_QueenOfSauce"), tv)
    check second.kind == bookReadAlreadyRead
    check second.learnedRecipes.len == 0

  test "power books increment their stat, record mail and request the achievement":
    var farmer = newFarmer()
    let result = readBook(farmer, bookItem("Book_Defense"))
    check result.kind == bookReadPower
    check farmer.playerStats["Book_Defense"] == 1
    check ReadABookMail in farmer.mail.received
    check result.achievementCheck
    check result.message.len > 0

  test "the two catalogues are rereadable and keep incrementing":
    var farmer = newFarmer()
    farmer.playerStats["Book_PriceCatalogue"] = 1
    let result = readBook(farmer, bookItem("Book_PriceCatalogue"))
    check result.kind == bookReadPower
    check farmer.playerStats["Book_PriceCatalogue"] == 2
