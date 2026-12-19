## Wave 10 PROFISSOES: the 30 skill perks (Farmer.cs:8196-8382).
##
## Pure checks for the effect helpers plus the consumers that read them:
## sale price in the shipping bin, animal petting, combat damage and stone
## drops. Host-facing state (world/map) is exercised by the suites in
## tests/all.nim; this file pins the formulas with citations.

import std/[options, sets, unittest]
import stardew_ps3/content/professions_data
import stardew_ps3/sim/[animals, combat, items, model, profession_effects,
                       professions, resources, rng, shipping, weapon_data]

proc withIds(ids: openArray[int]): Professions =
  for id in ids:
    result.incl id

suite "profession ids and levels":
  test "every id has a name and the 5/10 split is skill * 6":
    var seen = initHashSet[string]()
    for id in 0 .. 29:
      let info = professionInfo(id)
      check info.isSome
      check info.get.id == id
      check info.get.skill == id div 6
      check info.get.level == (if id mod 6 < 2: 5 else: 10)
      seen.incl info.get.name
    check seen.len == 30

  test "the effect constants match the profession table":
    check PrRancher == 0 and PrTiller == 1 and PrArtisan == 4
    check PrFisher == 6 and PrAngler == 8 and PrPirate == 9
    check PrForester == 12 and PrBotanist == 16
    check PrMiner == 18 and PrExcavator == 22 and PrGemologist == 23
    check PrFighter == 24 and PrScout == 25 and PrDesperado == 29

suite "sale price multipliers (Object.cs:7261-7318)":
  test "no professions leaves the base price alone":
    var item = initItemStack("Object", "24", 1)
    item.category = -75
    item.price = 100
    check withIds([]).saleMultiplier(item) == 1.0
    check withIds([]).professionAwareSellPrice(item) == 100

  test "Rancher covers animal categories and named animal goods":
    check withIds([PrRancher]).saleMultiplier(-6) == 1.2
    check withIds([PrRancher]).saleMultiplier(-18) == 1.2
    check withIds([PrRancher]).saleMultiplier(-75) == 1.0
    check withIds([PrRancher]).saleMultiplier(
      -26, isAnimalGoodName = true) == 1.2

  test "Tiller skips spawned objects on category -79":
    check withIds([PrTiller]).saleMultiplier(-75) == 1.1
    check withIds([PrTiller]).saleMultiplier(-80) == 1.1
    check withIds([PrTiller]).saleMultiplier(-79) == 1.1
    check withIds([PrTiller]).saleMultiplier(
      -79, isSpawnedObject = true) == 1.0

  test "Artisan, Fisher/Angler, Tapper, Blacksmith and Gemologist":
    check withIds([PrArtisan]).saleMultiplier(-26) == 1.4
    check withIds([PrFisher]).saleMultiplier(-4) == 1.25
    check withIds([PrFisher, PrAngler]).saleMultiplier(-4) == 1.5
    check withIds([PrFisher]).saleMultiplier(-26, isSmokedFish = true) == 1.25
    check withIds([PrTapper]).saleMultiplier(-27) == 1.25
    check withIds([PrBlacksmith]).saleMultiplier(0, isBar = true) == 1.5
    check withIds([PrGemologist]).saleMultiplier(-2) == 1.3
    check withIds([PrGemologist]).saleMultiplier(-12) == 1.3
    check withIds([PrGemologist]).saleMultiplier(-26) == 1.0

  test "multipliers of different skills stack like the vanilla product":
    let m = withIds([PrRancher, PrArtisan]).saleMultiplier(
      -26, isAnimalGoodName = true)
    check abs(m - 1.2 * 1.4) < 0.000001

suite "shipping uses the profession price":
  test "summary line and total carry Tiller":
    var crop = initItemStack("Object", "24", 2)
    crop.category = -75
    crop.price = 100
    let plain = buildShippingSummary([crop])
    let tilled = buildShippingSummary([crop], withIds([PrTiller]))
    check plain.lines[0].unitPrice == 100
    check tilled.lines[0].unitPrice == 110
    check tilled.lines[0].total == 220
    check tilled.total == 220

  test "sellShippingBin credits the multiplied price":
    var save = initGameSave()
    var bar = initItemStack("Object", "335", 1)
    bar.category = -15
    bar.price = 100
    bar.objType = "Crafting"
    bar.name = "Iron Bar"
    save.shippingBin.add bar
    discard save.sellShippingBin()
    check save.farmer.money == 100
    save.farmer.professions = withIds([PrBlacksmith])
    save.shippingBin.add bar
    discard save.sellShippingBin()
    check save.farmer.money == 250

suite "farming and animal perks":
  test "Agriculturist adds 0.1 to the growth multiplier":
    check withIds([]).agriculturistSpeedBonus() == 0.0
    check withIds([PrAgriculturist]).agriculturistSpeedBonus() == 0.1

  test "Coopmaster and Shepherd only boost their own species":
    check isCoopSpecies(akWhiteChicken)
    check isCoopSpecies(akDuck)
    check not isCoopSpecies(akWhiteCow)
    check not isCoopSpecies(akPig)
    let coop = withIds([PrCoopmaster])
    let barn = withIds([PrShepherd])
    check coop.animalProduceProfession(true)
    check not coop.animalProduceProfession(false)
    check barn.animalProduceProfession(false)
    check not barn.animalProduceProfession(true)

  test "petting with Coopmaster adds friendship and happiness":
    var chicken = AnimalState(kind: akWhiteChicken)
    let plain = chicken.petAnimal(1000, happinessDrain = 4)
    var chicken2 = AnimalState(kind: akWhiteChicken)
    let boosted = chicken2.petAnimal(1000, happinessDrain = 4,
                                     professions = withIds([PrCoopmaster]))
    check boosted.friendshipGain == plain.friendshipGain + 15
    check boosted.happinessGain == plain.happinessGain * 2
    check chicken2.friendship > chicken.friendship
    check chicken2.happiness > chicken.happiness

  test "Shepherd does not boost a coop animal":
    var chicken = AnimalState(kind: akWhiteChicken)
    let plain = chicken.petAnimal(1000, happinessDrain = 4)
    var chicken2 = AnimalState(kind: akWhiteChicken)
    let boosted = chicken2.petAnimal(1000, happinessDrain = 4,
                                     professions = withIds([PrShepherd]))
    check boosted.friendshipGain == plain.friendshipGain
    check boosted.happinessGain == plain.happinessGain

suite "foraging and mining perks":
  test "Forester is a 1.25 wood multiplier and Lumberjack a flag":
    check withIds([]).foresterWoodMultiplier() == 1.0
    check withIds([PrForester]).foresterWoodMultiplier() == 1.25
    check not withIds([PrForester]).hasLumberjack()
    check withIds([PrLumberjack]).hasLumberjack()

  test "Gatherer is a 20% double chance and Botanist forces iridium":
    check withIds([]).gathererDoubleChance() == 0.0
    check withIds([PrGatherer]).gathererDoubleChance() == 0.2
    check not withIds([PrGatherer]).hasBotanist()
    check withIds([PrBotanist]).hasBotanist()

  test "Miner, Geologist, Prospector and Excavator flags":
    check withIds([]).extraOrePerNode() == 0
    check withIds([PrMiner]).extraOrePerNode() == 1
    check withIds([PrGeologist]).gemDropCount() == 2
    check withIds([]).gemDropCount() == 1
    check withIds([PrProspector]).hasProspector()
    check withIds([PrExcavator]).hasExcavator()
    check withIds([PrTracker]).hasTracker()

  test "Prospector can only add coal to the same day-save stream":
    # Same seed means the doubled chance is monotonic: find a tile whose
    # base 5% roll succeeds, then Prospector must also succeed there.
    var found = false
    for x in 0 .. 200:
      let plain = breakStoneDrops(10, 12345'u64, x, 3)
      var hasCoal = false
      for drop in plain:
        if drop.itemId == "382": hasCoal = true
      if hasCoal:
        found = true
        let prospected = breakStoneDrops(10, 12345'u64, x, 3,
                                         withIds([PrProspector]))
        var hasCoal2 = false
        for drop in prospected:
          if drop.itemId == "382": hasCoal2 = true
        check hasCoal2
        check prospected.len >= plain.len
        break
    check found

suite "combat perks (GameLocation.cs:4711-4743)":
  proc sword(): WeaponData =
    WeaponData(minDamage: 10, maxDamage: 10, critChance: 1.0,
               critMultiplier: 2.0, kind: wtDefenseSword)

  test "Fighter and Brute multiply the final damage":
    check withIds([]).attackDamageMultiplier() == 1.0
    check abs(withIds([PrFighter]).attackDamageMultiplier() - 1.1) < 1e-9
    check abs(withIds([PrFighter, PrBrute]).attackDamageMultiplier() -
               1.1 * 1.15) < 1e-9

  test "Scout raises crit chance, Desperado doubles a crit":
    check withIds([]).critChanceMultiplier() == 1.0
    check withIds([PrScout]).critChanceMultiplier() == 1.5
    check withIds([]).critDamageMultiplier() == 1.0
    check withIds([PrDesperado]).critDamageMultiplier() == 2.0
    var rng = createRandom(1.0)
    var health = 100
    let plain = resolveWeaponHit(rng, sword(), health, 0, 0.0, 0, 0, 0, 0, 2)
    var rng2 = createRandom(1.0)
    var health2 = 100
    let boosted = resolveWeaponHit(rng2, sword(), health2, 0, 0.0, 0, 0, 0, 0,
                                   2, professions = withIds([PrDesperado]))
    check plain.critical and boosted.critical
    check boosted.appliedDamage == plain.appliedDamage * 2

  test "Acrobat halves special cooldowns":
    check withIds([]).specialCooldownMultiplier() == 1.0
    check withIds([PrAcrobat]).specialCooldownMultiplier() == 0.5

  test "Fighter and Defender are the only health perks":
    check withIds([]).maxHealthBonus() == 0
    check withIds([PrFighter]).maxHealthBonus() == 15
    check withIds([PrDefender]).maxHealthBonus() == 25
    check withIds([PrBrute]).maxHealthBonus() == 0
