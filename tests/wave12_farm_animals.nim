## Wave 12 lane FARM-ANIMALS: animal day rules, Slime Hutch day pass and the
## remaining Farm.DayUpdate consumers (crows, fall mushroom trees, mountain
## ores, beach forage, grass growth).
##
## Every rule cites the decompilation; fixtures are built in code because the
## sim types are pure data.

import std/[options, tables, unittest]
import stardew_ps3/sim/[animals, calendar, crops, farm_day, forage, husbandry,
                       model, rng, slime_hutch, terrain_features]

proc chickenData(): AnimalData =
  AnimalData(daysToMature: 3, daysToProduce: 1, happinessDrain: 4,
             friendshipForFasterProduce: 200, harvestType: htDropOvernight,
             produceItemIds: @["176"], deluxeProduceItemIds: @["180"],
             deluxeProduceMinimumFriendship: 0, eggItemIds: @["176"],
             incubationTime: 2)

proc crop(): Option[CropState] =
  some(CropState(currentPhase: 3, phaseDays: @[1, 1, 1], harvestItemId: "24"))

suite "wave12 farm animals: FarmAnimal.dayUpdate door and deluxe rules":
  test "inside with the door closed rests, inside with it open does not":
    # FarmAnimal.cs:964-966.
    var data = chickenData()
    data.daysToProduce = 100
    var closed = AnimalState(kind: akWhiteChicken, id: 1, age: 9,
                             happiness: 100, wasPet: true)
    var coop = CoopState()
    var rng = initCompatRandom(1)
    discard closed.dayUpdate(data, coop, rng, animalDoorOpen = false,
                             isHome = true)
    # +drain*2 then -100 for hunger (fullness 0): 100 + 8 - 100 = 8.
    check closed.happiness == 8
    var opened = AnimalState(kind: akWhiteChicken, id: 1, age: 9,
                             happiness: 100, wasPet: true)
    var rng2 = initCompatRandom(1)
    discard opened.dayUpdate(data, coop, rng2, animalDoorOpen = true,
                             isHome = true)
    check opened.happiness == 0

  test "outside with the door closed is stuck (mood 6) and loses half":
    # FarmAnimal.cs:955-962.
    var data = chickenData()
    var animal = AnimalState(kind: akWhiteChicken, id: 2, age: 9,
                             happiness: 200, wasPet: true)
    var coop = CoopState()
    var rng = initCompatRandom(3)
    let r = animal.dayUpdate(data, coop, rng, animalDoorOpen = false,
                             isHome = false)
    check not r.movedInside
    check animal.moodMessage == 6
    check animal.daysOwned == 1

  test "outside with the door open walks back in and skips the pass":
    # FarmAnimal.cs:949-953.
    var data = chickenData()
    var animal = AnimalState(kind: akWhiteChicken, id: 2, age: 9,
                             happiness: 200, daysSinceLastLay: 4,
                             wasPet: false)
    var coop = CoopState()
    var rng = initCompatRandom(3)
    let r = animal.dayUpdate(data, coop, rng, animalDoorOpen = true,
                             isHome = false, timeOfDay = 1900)
    check r.movedInside
    check animal.happiness == 100        # halved after 18:00
    check animal.daysSinceLastLay == 4    # returned before the counter
    check animal.daysOwned == 0

  test "the deluxe care divisor gates the deluxe item":
    # FarmAnimal.cs:1033-1037.
    proc produced(divisor: float64): string =
      var data = chickenData()
      data.deluxeProduceCareDivisor = divisor
      var animal = AnimalState(kind: akWhiteChicken, id: 7, age: 9,
                               happiness: 255, fullness: 255,
                               daysSinceLastLay: 10, friendship: 500,
                               wasPet: true)
      var coop = CoopState()
      var rng = initCompatRandom(11)
      discard animal.dayUpdate(data, coop, rng, dailyLuck = 0.0)
      if coop.floor.len > 0: coop.floor[^1].itemId else: ""
    check produced(1e12) == "176"   # roll is effectively zero
    check produced(0.0) == "180"    # legacy unconditional choice

suite "wave12 farm animals: Slime Hutch":
  proc slime(id, x, y: int, cute: bool, age = 0): SlimeState =
    SlimeState(id: id, color: "Green", cute: cute, ageUntilFullGrown: age,
               tileX: x, tileY: y)

  test "capacity defaults to 20 and mating consumes even when full":
    # SlimeHutch.cs:44-58.
    var hutch = SlimeHutchState(slimeMatingsLeft: 2)
    for i in 0 ..< 20:
      hutch.slimes.add slime(i, i, 0, i mod 2 == 0)
    check hutch.isFull()
    check not hutch.canSlimeMateHere()
    check hutch.slimeMatingsLeft == 1

  test "water drains one spot per five slimes, in a random rotation":
    # SlimeHutch.cs:67-76.
    var hutch = SlimeHutchState(waterSpots: [true, true, true, true])
    for i in 0 ..< 10:
      hutch.slimes.add slime(i, i, 0, i mod 2 == 0)
    var rng = initCompatRandom(5)
    let r = hutch.dayUpdate(rng, 20, 20, proc(x, y: int): bool = false)
    check r.waterDrained == 2
    var left = 0
    for spot in hutch.waterSpots:
      if spot: inc left
    check left == 2

  test "sprinklers refill the trough column and slime balls spawn":
    # SlimeHutch.cs:77-105.
    var hutch = SlimeHutchState(waterSpots: [true, true, true, true])
    for i in 0 ..< 10:
      hutch.slimes.add slime(i, i, 0, i mod 2 == 0)
    var rng = initCompatRandom(5)
    let r = hutch.dayUpdate(rng, 20, 20,
      proc(x, y: int): bool = true,
      sprinklerTiles = [(16, 6), (16, 9)])
    check r.waterDrained == 2
    check hutch.waterSpots[0]
    check hutch.waterSpots[3]
    check hutch.slimeBalls.len == 2

  test "a mating produces one baby and resets the allowance":
    # SlimeHutch.cs:106-125.
    var hutch = SlimeHutchState(
      slimeMatingsLeft: 1,
      slimes: @[slime(1, 5, 5, true), slime(2, 6, 5, false)])
    var rng = initCompatRandom(9)
    let r = hutch.dayUpdate(rng, 20, 20, proc(x, y: int): bool = false)
    check r.matingsPerformed == 1
    check hutch.slimes.len == 3
    check hutch.slimeMatingsLeft == 1   # 3 / 5 + 1

  test "a watering can fills the trough spots":
    # SlimeHutch.cs:151-158.
    var hutch = SlimeHutchState()
    check not hutch.waterWithCan(15, 6)
    check hutch.waterWithCan(16, 6)
    check hutch.waterSpots[0]
    check hutch.waterWithCan(16, 9)
    check hutch.waterSpots[3]
    check not hutch.waterSpots[1]

suite "wave12 farm animals: AnimalHouse adoption and position reset":
  test "adoptAnimal respects the limit and places the animal on a free tile":
    # AnimalHouse.cs:53-56, :162-179.
    var building = BuildingState(maxOccupants: 1)
    var rng = initCompatRandom(4)
    proc canPlace(x, y: int): bool = x >= 4 and y >= 4
    check building.adoptAnimal(
      AnimalState(kind: akWhiteChicken, id: 1), rng, canPlace, 8, 8)
    check building.animals.len == 1
    check building.animals[0].tileX >= 4
    check building.animals[0].tileY >= 4
    check not building.adoptAnimal(
      AnimalState(kind: akWhiteChicken, id: 2), rng, canPlace, 8, 8)

  test "resetPositionsOfAllAnimals moves every animal to a passable tile":
    # AnimalHouse.cs:181-187.
    var building = BuildingState(animals: @[
      AnimalState(kind: akWhiteChicken, id: 1, tileX: 0, tileY: 0),
      AnimalState(kind: akWhiteChicken, id: 2, tileX: 0, tileY: 0)])
    var rng = initCompatRandom(6)
    proc canPlace(x, y: int): bool = x >= 4 and y >= 4
    building.resetPositionsOfAllAnimals(rng, canPlace, 8, 8)
    for animal in building.animals:
      check animal.tileX >= 4
      check animal.tileY >= 4

suite "wave12 farm animals: Farm.DayUpdate extras":
  test "a fall roll can turn a grown tree into a mushroom tree":
    # Farm.cs:526-539.
    var found = false
    for seed in 1 .. 5000:
      var farm = FarmState(trees: @[
        TreeState(tileX: 1, tileY: 1, growthStage: 5, treeType: "1")])
      var rng = initCompatRandom(int32(seed))
      if spawnFallMushroomTree(farm, rng, Fall, 2):
        check farm.trees[0].treeType == "7"
        found = true
        break
    check found
    var farm = FarmState(trees: @[
      TreeState(tileX: 1, tileY: 1, growthStage: 5, treeType: "1")])
    var rng = initCompatRandom(1)
    check not spawnFallMushroomTree(farm, rng, Spring, 2)
    check farm.trees[0].treeType == "1"

  test "crows only threaten crop tiles and scarecrows protect them":
    # Farm.cs:617-680.
    proc farmWithCrops(): FarmState =
      for i in 0 ..< 16:
        result.terrain.add HoeDirtState(tileX: i, tileY: 1, crop: crop())
    var destroyed = false
    for seed in 1 .. 5000:
      var farm = farmWithCrops()
      var rng = initCompatRandom(int32(seed))
      if addCrows(farm, rng) > 0:
        var cropsLeft = 0
        for dirt in farm.terrain:
          if dirt.crop.isSome: inc cropsLeft
        check cropsLeft == 15
        destroyed = true
        break
    check destroyed
    for seed in 1 .. 30:
      var farm = farmWithCrops()
      var rng = initCompatRandom(int32(seed))
      check addCrows(farm, rng,
        [ScarecrowSpot(tileX: 8, tileY: 1, radius: 100)]) == 0
      for dirt in farm.terrain:
        check dirt.crop.isSome

  test "mountain farm ores spawn on dirt and consume the shrinking loop":
    # Farm.cs:545-615.
    var spawned = false
    for seed in 1 .. 5000:
      var farm = FarmState()
      var rng = initCompatRandom(int32(seed))
      let n = doDailyMountainFarmUpdate(farm, rng, 5, 5, 1, 1, 10,
        proc(x, y: int): bool = true, proc(x, y: int): bool = true)
      if n > 0:
        check farm.objects.len == n
        for obj in farm.objects:
          check obj.itemId.len > 0
        spawned = true
        break
    check spawned

  test "beach forage draws the BeachSpawn branch and counts spawns":
    # Farm.cs:380-465.
    var found = false
    for seed in 1 .. 2000:
      var farm = FarmState()
      var rng = initCompatRandom(int32(seed))
      var spawns = 0
      let n = spawnBeachFarmForage(farm, rng, Spring, 1, 42'u64, 30, 30,
        proc(x, y: int): bool = true,
        proc(x, y: int): bool = false,
        proc(x, y: int): bool = true,
        proc(x, y: int): bool = false,
        spawns)
      if n > 0:
        check spawns > 0
        for item in farm.forage:
          check item.itemId in ["372", "393", "719", "718", "723", "152"]
        found = true
        break
    check found

  test "growWeedGrass tops up grass and spreads it from a full tuft":
    # GameLocation.cs:4916-4962.
    var topped = false
    for seed in 1 .. 500:
      var farm = FarmState(grasses: @[
        GrassState(tileX: 2, tileY: 2, grassType: 1, numberOfWeeds: 0)])
      var rng = initCompatRandom(int32(seed))
      discard growWeedGrass(farm, rng, 1, 5, 5,
        proc(x, y: int): bool = false,
        proc(x, y: int): bool = true,
        proc(x, y: int): bool = false)
      if farm.grasses[0].numberOfWeeds > 0:
        topped = true
        break
    check topped
    var spread = false
    for seed in 1 .. 2000:
      var farm = FarmState(grasses: @[
        GrassState(tileX: 2, tileY: 2, grassType: 1, numberOfWeeds: 4)])
      var rng = initCompatRandom(int32(seed))
      if growWeedGrass(farm, rng, 1, 5, 5,
        proc(x, y: int): bool = false,
        proc(x, y: int): bool = true,
        proc(x, y: int): bool = false) > 0:
        check farm.grasses.len > 1
        spread = true
        break
    check spread

  test "HandleGrassGrowth clears empty dirt on the first of the month":
    # GameLocation.cs:2040-2046.
    var cleared = false
    for seed in 1 .. 500:
      var farm = FarmState(terrain: @[HoeDirtState(tileX: 3, tileY: 3)])
      var rng = initCompatRandom(int32(seed))
      discard handleGrassGrowth(farm, rng, dayOfMonth = 1, isSpring = false,
        isWinter = true, daysPlayed = 10, mapWidth = 10, mapHeight = 10,
        meadowlandsFarm = false,
        canPlaceGrass = proc(x, y: int): bool = false,
        isBlocked = proc(x, y: int): bool = false,
        isDiggable = proc(x, y: int): bool = true,
        isNoSpawn = proc(x, y: int): bool = false)
      if farm.terrain.len == 0:
        cleared = true
        break
    check cleared
