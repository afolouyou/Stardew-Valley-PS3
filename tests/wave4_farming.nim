## Wave 4 farming lane: fertilizer/speed-gro, season gates, Greenhouse,
## trees/grass/bushes, scythe and forage. Vanilla anchors are cited per test.

import std/[options, sets, strutils, unittest]
import stardew_ps3/[save_xml]
import stardew_ps3/content/data
import stardew_ps3/sim/[calendar, crops, forage, rng, terrain_features]

proc cropFor(seasons: set[Season], phaseDays = @[4, 4, 99999],
             phase = 0): CropState =
  CropState(phaseDays: phaseDays, basePhaseDays: phaseDays,
            rowInSpriteSheet: 0, currentPhase: phase, dayOfCurrentPhase: 0,
            needsWatering: true, seasons: seasons, seedIndex: "472",
            harvestItemId: "24")

suite "wave4 fertilizer and speed-gro":
  test "speed-gro reduces phase days by ceil(total * 0.1)":
    # HoeDirt.GetFertilizerSpeedBoost 465 = 0.1 and applySpeedIncreases
    # removes ceil(8 * 0.1) = 1 day (HoeDirt.cs:618-663, :1085-1101).
    var dirt = HoeDirtState(tileX: 0, tileY: 0, state: DirtDry,
                            fertilizer: "465",
                            crop: some(cropFor({Spring})))
    dirt.applySpeedIncreases()
    check dirt.crop.get.phaseDays == @[3, 4, 99999]

  test "applying twice resets from the pristine phase days":
    var dirt = HoeDirtState(tileX: 0, tileY: 0, state: DirtDry,
                            fertilizer: "465",
                            crop: some(cropFor({Spring})))
    dirt.applySpeedIncreases()
    dirt.applySpeedIncreases()
    check dirt.crop.get.phaseDays == @[3, 4, 99999]

  test "deluxe speed-gro uses the 0.33 boost":
    var dirt = HoeDirtState(tileX: 0, tileY: 0, state: DirtDry,
                            fertilizer: "918",
                            crop: some(cropFor({Spring})))
    dirt.applySpeedIncreases()
    # ceil(8 * 0.33) = 3 days removed across the passes.
    check dirt.crop.get.phaseDays == @[2, 3, 99999]

  test "quality fertilizer cannot be applied after the crop sprouted":
    # HoeDirt.CheckApplyFertilizerRules (HoeDirt.cs:1066-1083).
    var dirt = HoeDirtState(tileX: 0, tileY: 0,
                            crop: some(cropFor({Spring}, phase = 1)))
    check dirt.checkApplyFertilizerRules("369") == fasCropAlreadySprouted
    check not dirt.canApplyFertilizer("369")
    # A retaining-soil fertilizer has no sprout restriction.
    check dirt.canApplyFertilizer("370")

  test "one fertilizer per tile, same id reports already applied":
    var dirt = HoeDirtState(tileX: 0, tileY: 0)
    check dirt.applyFertilizer("465") == fasOkay
    check dirt.fertilizer == "465"
    check dirt.applyFertilizer("466") == fasHasAnotherFertilizer
    check dirt.applyFertilizer("(O)465") == fasHasThisFertilizer

suite "wave4 planting season gate and Greenhouse":
  test "out-of-season seed is refused, Greenhouse ignores seasons":
    # HoeDirt.plant season gate (HoeDirt.cs:592-615) and
    # Crop.IsInSeason's SeedsIgnoreSeasonsHere exemption (Crop.cs:355-365).
    let data = CropData(seedItemId: "472", seasons: {Spring},
                        daysInPhase: @[1], harvestItemId: "24",
                        needsWatering: true)
    var rng = initCompatRandom(1)
    var dirt = HoeDirtState(tileX: 0, tileY: 0)
    check not dirt.plantCrop(data, "472", 0, 0, 1, rng, Summer)
    check dirt.crop.isNone
    check dirt.plantCrop(data, "472", 0, 0, 1, rng, Summer,
                         seedsIgnoreSeasons = true)
    check dirt.crop.isSome

  test "Greenhouse crop does not die in winter":
    var rng = initCompatRandom(1)
    var dirt = HoeDirtState(tileX: 0, tileY: 0, state: DirtWatered,
                            crop: some(cropFor({Spring})))
    dirt.dayUpdate(rng, Winter, outdoors = false, seedsIgnoreSeasons = true)
    check dirt.crop.isSome

  test "outdoor winter kills the crop but keeps the dirt":
    var rng = initCompatRandom(1)
    var dirt = HoeDirtState(tileX: 0, tileY: 0, state: DirtWatered,
                            crop: some(cropFor({Spring})))
    dirt.dayUpdate(rng, Winter)
    check dirt.crop.isNone

suite "wave4 trees":
  test "a fertilized seed grows every day":
    # Tree.dayUpdate (Tree.cs:918-924) with the WildTrees default chance 0.2
    # and fertilized chance 1.0.
    var rng = initCompatRandom(1)
    var tree = TreeState(tileX: 0, tileY: 0, growthStage: 0, treeType: "1",
                         health: 10, fertilized: true)
    for _ in 0 ..< 6:
      tree.treeDayUpdate(rng, Spring)
    check tree.growthStage >= 5
    check tree.isGrown

  test "winter blocks growth unless the Greenhouse ignores seasons":
    var rng = initCompatRandom(1)
    var outdoor = TreeState(tileX: 0, tileY: 0, growthStage: 2,
                            treeType: "1", health: 10)
    for _ in 0 ..< 20:
      outdoor.treeDayUpdate(rng, Winter)
    check outdoor.growthStage == 2
    var greenhouse = TreeState(tileX: 0, tileY: 0, growthStage: 2,
                               treeType: "1", health: 10)
    for _ in 0 ..< 40:
      greenhouse.treeDayUpdate(rng, Winter, seedsIgnoreSeasons = true)
    check greenhouse.growthStage > 2

  test "a grown tree blocks, a seed does not":
    # Tree.isPassable (Tree.cs:737-745).
    var tree = TreeState(growthStage: 5, health: 10)
    check tree.treeBlocks
    tree.growthStage = 0
    check not tree.treeBlocks

  test "chopping a grown tree makes a stump then removes it":
    # Tree.performToolAction (Tree.cs:1180-1204) and performTreeFall
    # (Tree.cs:1466-1490) with the generic wood/sap debris (:521-538).
    var tree = TreeState(tileX: 2, tileY: 3, growthStage: 5, treeType: "1",
                         health: 10)
    # health 10, axe level 4 hits for 5: two swings bring it to 0.
    discard tree.treeChop(4, daysPlayed = 1, uniqueId = 7)
    var chop = tree.treeChop(4, daysPlayed = 1, uniqueId = 7)
    check chop.becameStump
    check tree.stump
    var wood = 0
    for drop in chop.drops:
      if drop.itemId == "388":
        wood = drop.count
    check wood >= 12
    chop = tree.treeChop(4, daysPlayed = 1, uniqueId = 7)
    check chop.destroyed
    check tree.health <= -100

  test "a sapling is destroyed in one hit and drops nothing":
    var tree = TreeState(growthStage: 2, health: 10)
    let chop = tree.treeChop(0, 1, 7)
    check chop.destroyed
    check chop.drops.len == 0

suite "wave4 grass and bushes":
  test "grass grows to four weeds outside winter":
    # Grass.dayUpdate (Grass.cs:316-321).
    var rng = initCompatRandom(3)
    var grass = GrassState(grassType: 1, numberOfWeeds: 0)
    for _ in 0 ..< 10:
      grass.grassDayUpdate(rng, Spring)
    check grass.numberOfWeeds == 4

  test "winter stops grass growth":
    var rng = initCompatRandom(3)
    var grass = GrassState(grassType: 1, numberOfWeeds: 0)
    grass.grassDayUpdate(rng, Winter)
    check grass.numberOfWeeds == 0

  test "scythe cuts grass and destroys the empty clump":
    # Grass.performToolAction + TryDropItemsOnCut (Grass.cs:365-517).
    var rng = initCompatRandom(5)
    var grass = GrassState(grassType: 1, numberOfWeeds: 1)
    let cut = grass.grassCut(rng, "47", Spring)
    check cut.acted
    check cut.destroyed
    check grass.numberOfWeeds == 0

  test "bush bloom follows the vanilla date windows":
    # Bush.loadSprite (Bush.cs:270-295): spring 15..18, fall 8..11.
    var bush = BushState(size: 3)
    bush.bushDayUpdate(Spring, 16)
    check bush.tileSheetOffset == 1
    bush.bushDayUpdate(Spring, 20)
    check bush.tileSheetOffset == 0
    bush.bushDayUpdate(Fall, 9)
    check bush.tileSheetOffset == 1

suite "wave4 forage":
  test "seasonal forage only returns that season's items":
    # Utility.getRandomBasicSeasonalForageItem (Utility.cs:2777-2797).
    const spring = ["16", "18", "20", "22"]
    const summer = ["396", "398", "402"]
    const fall = ["404", "406", "408", "410"]
    const winter = ["412", "414", "416", "418"]
    for day in 1 .. 20:
      check forage.basicSeasonalForageItem(Spring, 42, day) in spring
      check forage.basicSeasonalForageItem(Summer, 42, day) in summer
      check forage.basicSeasonalForageItem(Fall, 42, day) in fall
      check forage.basicSeasonalForageItem(Winter, 42, day) in winter

  test "the forest farm spawn loop respects the tile predicate":
    # Farm.DayUpdate forage loop (Farm.cs:465-490).
    var rng = initCompatRandom(11)
    var spawned: seq[ForageState]
    let count = spawnFarmForage(spawned, Spring, 10, 10,
      proc(x, y: int): bool = (x + y) mod 3 == 0, rng)
    check spawned.len == count
    for f in spawned:
      check (f.tileX + f.tileY) mod 3 == 0

  test "winter spawns no forage":
    var rng = initCompatRandom(11)
    var spawned: seq[ForageState]
    check spawnFarmForage(spawned, Winter, 10, 10,
                          proc(x, y: int): bool = true, rng) == 0

suite "wave4 terrain save round-trip":
  const treeFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame><player><name>Wren</name><money>50</money></player><locations><GameLocation><name>Farm</name><terrainFeatures><item><key><Vector2><X>3</X><Y>4</Y></Vector2></key><value><TerrainFeature xsi:type="Tree"><growthStage>3</growthStage><health>10</health><treeType>1</treeType><stump>false</stump><tapped>false</tapped><fertilized>false</fertilized><unknownTreeField keep="yes">x</unknownTreeField></TerrainFeature></value></item><item><key><Vector2><X>5</X><Y>6</Y></Vector2></key><value><TerrainFeature xsi:type="Grass"><grassType>1</grassType><numberOfWeeds>3</numberOfWeeds></TerrainFeature></value></item></terrainFeatures></GameLocation></locations><dayOfMonth>5</dayOfMonth><season>spring</season><yearForSaveGame>1</yearForSaveGame></SaveGame>"""

  test "Tree and Grass load into typed state":
    let save = loadSaveXml(treeFixture)
    check save.state.farm.trees.len == 1
    check save.state.farm.trees[0].growthStage == 3
    check save.state.farm.trees[0].treeType == "1"
    check save.state.farm.grasses.len == 1
    check save.state.farm.grasses[0].numberOfWeeds == 3

  test "an untouched terrain save round-trips byte-for-byte":
    let save = loadSaveXml(treeFixture)
    check save.toXml() == treeFixture

  test "a chopped tree loses exactly its node and keeps unknown fields":
    let save = loadSaveXml(treeFixture)
    save.state.farm.trees.setLen(0)
    let written = save.toXml()
    check "xsi:type=\"Tree\"" notin written
    check "xsi:type=\"Grass\"" in written
    check "unknownTreeField" notin written

  test "grass growth is written back to its own node":
    let save = loadSaveXml(treeFixture)
    save.state.farm.grasses[0].numberOfWeeds = 1
    let written = save.toXml()
    check "<numberOfWeeds>1</numberOfWeeds>" in written
    check "<numberOfWeeds>3</numberOfWeeds>" notin written
