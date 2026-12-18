## Wave 5 farming-2 lane: paddy crops, scythe harvest, tree seed spread and
## moss, bush berries, professions, seasonal forage and the Greenhouse door.
## Every constant cites the decompilation line it comes from.

import std/[options, sets, strutils, unittest]
import stardew_ps3/save_xml
import stardew_ps3/content/[data, map]
import stardew_ps3/sim/[calendar, crops, forage, interaction, items, model,
                       progression, rng, terrain_features, tools, world]

proc cropFixture(phase = 2, harvestId = "24", paddy = false,
                 harvestMethod = 0, regrowDays = 0): CropState =
  CropState(phaseDays: @[4, 4, 99999], basePhaseDays: @[4, 4, 99999],
            currentPhase: phase, dayOfCurrentPhase: 0, needsWatering: true,
            seasons: {Spring}, seedIndex: "472", harvestItemId: harvestId,
            isPaddyCrop: paddy, harvestMethod: harvestMethod,
            regrowDays: regrowDays)

proc noWater(x, y: int): bool = false

suite "wave5 paddy crops":
  test "a paddy crop near water waters itself and skips the retention roll":
    # HoeDirt.dayUpdate (HoeDirt.cs:924-933): paddy water sets state to 1 and
    # the `num == 0` retention guard is skipped.
    var dirt = HoeDirtState(tileX: 0, tileY: 0, state: DirtDry,
                            fertilizer: "370", crop: some(cropFixture(paddy = true)))
    var rng = initCompatRandom(9)
    dirt.dayUpdate(rng, Spring,
                   isWater = proc(x, y: int): bool = true)
    check dirt.state == DirtWatered
    # No NextBool(0.33) draw was consumed, so the stream matches a fresh one.
    var fresh = initCompatRandom(9)
    check rng.nextInt(0, 1_000_000) == fresh.nextInt(0, 1_000_000)

  test "a paddy crop without nearby water keeps the retention roll":
    var dirt = HoeDirtState(tileX: 0, tileY: 0, state: DirtDry,
                            fertilizer: "370", crop: some(cropFixture(paddy = true)))
    var rng = initCompatRandom(9)
    dirt.dayUpdate(rng, Spring, isWater = noWater)
    check dirt.state == DirtDry
    # One NextBool(0.33) draw was consumed, so the stream is one draw ahead.
    var fresh = initCompatRandom(9)
    discard fresh.nextDouble()
    check rng.nextInt(0, 1_000_000) == fresh.nextInt(0, 1_000_000)

  test "the water search is a 3-tile square and honours the cache":
    # HoeDirt.paddyWaterCheck (HoeDirt.cs:890-921): num = 3.
    var dirt = HoeDirtState(tileX: 5, tileY: 5, crop: some(cropFixture(paddy = true)))
    check dirt.paddyWaterCheck(proc(x, y: int): bool =
      x == 8 and y == 5, forceUpdate = true)
    check dirt.nearWaterForPaddy == 1
    # Cached: an always-false predicate is not consulted without forceUpdate.
    check dirt.paddyWaterCheck(noWater)
    check not dirt.paddyWaterCheck(noWater, forceUpdate = true)

  test "planting a paddy crop near water applies the 0.25 growth bonus":
    # HoeDirt.applySpeedIncreases (HoeDirt.cs:624-643): paddy water adds 0.25.
    let data = CropData(seedItemId: "472", seasons: {Spring},
                        daysInPhase: @[4, 4], harvestItemId: "24",
                        needsWatering: true, isPaddyCrop: true)
    var rng = initCompatRandom(1)
    var near = HoeDirtState(tileX: 0, tileY: 0)
    check near.plantCrop(data, "472", 0, 0, 1, rng, Spring,
                         isWater = proc(x, y: int): bool = true)
    # ceil(8 * 0.25) = 2 days removed.
    check near.crop.get.phaseDays == @[3, 3, 99999]

  test "Agriculturist stacks with paddy water and speed-gro":
    # 0.1 (465) + 0.25 (paddy) + 0.1 (profession 5) -> ceil(8 * 0.45) = 4.
    var dirt = HoeDirtState(tileX: 0, tileY: 0, fertilizer: "465",
                            crop: some(cropFixture(paddy = true)))
    dirt.applySpeedIncreases(hasAgriculturist = true, paddyWater = true)
    check dirt.crop.get.phaseDays == @[2, 2, 99999]

suite "wave5 scythe harvest":
  test "a Scythe HarvestMethod crop is harvested and removed":
    # Crop.cs:604-647 + HoeDirt.cs:714-732.
    var dirt = HoeDirtState(tileX: 1, tileY: 1, state: DirtWatered,
                            crop: some(cropFixture(harvestMethod = 1)))
    let harvested = dirt.harvestCrop(ContentData(), 0, 3, 7, scythe = true)
    check harvested.items.len == 1
    check harvested.items[0].itemId == "24"
    check harvested.removed
    check dirt.crop.isNone

  test "a regrowing crop survives the scythe":
    var dirt = HoeDirtState(tileX: 1, tileY: 1,
                            crop: some(cropFixture(regrowDays = 4)))
    let harvested = dirt.harvestCrop(ContentData(), 0, 3, 7, scythe = true)
    check harvested.regrew
    check dirt.crop.isSome
    check dirt.crop.get.dayOfCurrentPhase == 4

  test "sunflower harvest flips 421 to 431 with a 1..3 stack":
    # Crop.cs:648-657.
    var dirt = HoeDirtState(tileX: 2, tileY: 2,
                            crop: some(cropFixture(harvestId = "421")))
    let harvested = dirt.harvestCrop(ContentData(), 0, 3, 7)
    check harvested.items.len == 1
    check harvested.items[0].itemId == "431"
    check harvested.items[0].stack in 1 .. 3

  test "the scythe tool harvests a Scythe crop through useScythe":
    var state = initGameSave()
    state.farm.terrain.add HoeDirtState(tileX: 1, tileY: 1,
      state: DirtWatered, crop: some(cropFixture(harvestMethod = 1)))
    let game = newFarmWorld(GameMap(), state, ContentData(), 1)
    var scythe = initItemStack("MeleeWeapon", "(W)47", 1)
    let result = useScythe(game, scythe, 1, 1)
    check result.kind == actionHarvested
    check game.state.farm.terrain[0].crop.isNone

  test "a grab crop is not harvested by the plain scythe":
    var state = initGameSave()
    state.farm.terrain.add HoeDirtState(tileX: 1, tileY: 1,
      state: DirtWatered, crop: some(cropFixture()))
    let game = newFarmWorld(GameMap(), state, ContentData(), 1)
    var scythe = initItemStack("MeleeWeapon", "(W)47", 1)
    let result = useScythe(game, scythe, 1, 1)
    check result.message == "Nothing to scythe"
    check game.state.farm.terrain[0].crop.isSome

suite "wave5 tree spread, moss and professions":
  test "a grown Farm tree spreads a seed within three tiles":
    # Tree.dayUpdate (Tree.cs:929-939): NextBool(0.15), then Next(-3,4) twice.
    var rng = initCompatRandom(4)
    var tree = TreeState(tileX: 10, tileY: 10, growthStage: 5,
                         treeType: "7", health: 10)
    var spread: seq[tuple[x, y: int, treeType: string]]
    for _ in 0 ..< 300:
      tree.treeDayUpdate(rng, Spring, farmTrees = true,
        canSpread = proc(x, y: int): bool = true,
        onSpread = proc(x, y: int, treeType: string) =
          spread.add (x, y, treeType))
    check spread.len > 0
    for s in spread:
      check abs(s.x - 10) <= 3
      check abs(s.y - 10) <= 3
      check s.treeType == "7"

  test "no spread callback consumes no RNG":
    var a = initCompatRandom(3)
    var b = initCompatRandom(3)
    var tree = TreeState(tileX: 1, tileY: 1, growthStage: 5, health: 10)
    tree.treeDayUpdate(a, Spring)
    check a.nextInt(0, 1_000_000) == b.nextInt(0, 1_000_000)

  test "Forester multiplies wood by 1.25":
    # Tree.cs:528: (int)(1.25 * (12 + extra)).
    var tree = TreeState(tileX: 2, tileY: 3, growthStage: 5, health: 10)
    discard tree.treeChop(4, daysPlayed = 1, uniqueId = 7)
    var plain = TreeState(tileX: 2, tileY: 3, growthStage: 5, health: 5)
    var forester = TreeState(tileX: 2, tileY: 3, growthStage: 5, health: 5)
    let plainChop = plain.treeChop(4, 1, 7)
    let foresterChop = forester.treeChop(4, 1, 7, forester = true)
    var plainWood, foresterWood: int
    for drop in plainChop.drops:
      if drop.itemId == "388": plainWood = drop.count
    for drop in foresterChop.drops:
      if drop.itemId == "388": foresterWood = drop.count
    check foresterWood == int(1.25 * float(plainWood))

  test "Lumberjack can drop hardwood":
    # Tree.cs:543-571: while (professions.Contains(14) && random.NextBool()).
    var found = false
    for seed in 0 ..< 100:
      var tree = TreeState(tileX: 4, tileY: 4, growthStage: 5, health: 5)
      let chop = tree.treeChop(4, 1, seed.uint64, lumberjack = true)
      for drop in chop.drops:
        if drop.itemId == "709":
          found = true
    check found

  test "chopping the stump yields more wood":
    # Tree.cs:1560-1580: (5 + extra), Forester x1.25.
    var tree = TreeState(tileX: 2, tileY: 3, growthStage: 5, health: 5,
                         stump: true)
    let chop = tree.treeChop(4, 1, 7)
    check chop.destroyed
    var wood = 0
    for drop in chop.drops:
      if drop.itemId == "388": wood = drop.count
    check wood >= 5

  test "winter clears moss, a Greenhouse keeps it":
    # Tree.cs:981-989.
    var outdoor = TreeState(growthStage: 5, health: 10, hasMoss: true)
    var rng = initCompatRandom(1)
    outdoor.treeDayUpdate(rng, Winter)
    check not outdoor.hasMoss
    var greenhouse = TreeState(growthStage: 5, health: 10, hasMoss: true)
    greenhouse.treeDayUpdate(rng, Winter, seedsIgnoreSeasons = true)
    check greenhouse.hasMoss

  test "professions are read from the farmer":
    var farmer = FarmerState(professions: toHashSet([5, 12, 14, 16]))
    check farmer.hasProfession(5)
    check farmer.hasProfession(12)
    check farmer.hasProfession(14)
    check not farmer.hasProfession(7)

suite "wave5 bush berries":
  test "a spring berry bush shakes one salmonberry":
    # Bush.shake (Bush.cs:403-460) + GetShakeOffItem (:462-476).
    var bush = BushState(tileX: 4, tileY: 4, size: 1, tileSheetOffset: 1,
                         datePlanted: 0)
    var rng = initCompatRandom(2)
    let drops = bush.bushShake(rng, Spring, 16, daysPlayed = 10,
                               foragingLevel = 0, uniqueId = 5)
    check drops.len == 1
    check drops[0].itemId == "296"
    check bush.tileSheetOffset == 0

  test "a fall berry bush gives blackberries":
    var bush = BushState(tileX: 4, tileY: 4, size: 1, tileSheetOffset: 1)
    var rng = initCompatRandom(2)
    let drops = bush.bushShake(rng, Fall, 9, 10, 0, 5)
    check drops.len == 1
    check drops[0].itemId == "410"

  test "the tea bush blooms from day 22 when old enough":
    # Bush.inBloom (Bush.cs:230-267): age >= 20 and day >= 22.
    var bush = BushState(tileX: 4, tileY: 4, size: 3, datePlanted: 0)
    var rng = initCompatRandom(2)
    let early = bush.bushShake(rng, Spring, 21, 25, 0, 5)
    check early.len == 0
    let ripe = bush.bushShake(rng, Spring, 22, 25, 0, 5)
    check ripe.len == 1
    check ripe[0].itemId == "815"

  test "out of season a ready bush gives nothing":
    var bush = BushState(tileX: 4, tileY: 4, size: 1, tileSheetOffset: 1)
    var rng = initCompatRandom(2)
    check bush.bushShake(rng, Summer, 1, 10, 0, 5).len == 0

suite "wave5 forage persistence and season change":
  test "a season change clears spawned forage, the same season does not":
    # GameLocation.seasonUpdate (GameLocation.cs:16324-16340).
    var forageSeq = @[ForageState(tileX: 1, tileY: 1, itemId: "16"),
                      ForageState(tileX: 2, tileY: 2, itemId: "18")]
    check seasonUpdate(forageSeq, Spring, Spring) == 0
    check forageSeq.len == 2
    check seasonUpdate(forageSeq, Spring, Summer) == 2
    check forageSeq.len == 0

  const forageFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame><player><name>Wren</name></player><locations><GameLocation xsi:type="Farm"><name>Farm</name><objects><item><key><Vector2><X>7</X><Y>8</Y></Vector2></key><value><Object><category>-80</category><name>Daffodil</name><itemId>18</itemId><isSpawnedObject>true</isSpawnedObject><quality>0</quality><tileLocation><X>7</X><Y>8</Y></tileLocation></Object></value></item></objects></GameLocation></locations><dayOfMonth>5</dayOfMonth><season>spring</season><yearForSaveGame>1</yearForSaveGame></SaveGame>"""

  test "spawned forage is typed on load and round-trips untouched":
    let save = loadSaveXml(forageFixture)
    check save.state.farm.forage.len == 1
    check save.state.farm.forage[0].itemId == "18"
    check save.toXml() == forageFixture

  test "picking forage removes exactly its node":
    let save = loadSaveXml(forageFixture)
    save.state.farm.forage.setLen(0)
    let written = save.toXml()
    check "isSpawnedObject>true" notin written
    check "<name>Farm</name>" in written

suite "wave5 Greenhouse door":
  test "the greenhouse warp needs the ccPantry mail":
    # GreenhouseBuilding.OnUseHumanDoor (GreenhouseBuilding.cs:42-51).
    check greenhouseUnlocked(MailState(received: @["ccPantry"]))
    check not greenhouseUnlocked(MailState(received: @["ccVault"]))
    check greenhouseUnlocked(MailState(mailbox: @["ccPantry"]))

suite "wave5 terrain save fields":
  const treeFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame><player><name>Wren</name><professions><int>5</int><int>12</int></professions></player><locations><GameLocation><name>Farm</name><terrainFeatures><item><key><Vector2><X>3</X><Y>4</Y></Vector2></key><value><TerrainFeature xsi:type="Tree"><growthStage>5</growthStage><health>10</health><treeType>1</treeType><stump>false</stump><tapped>false</tapped><fertilized>false</fertilized><hasMoss>true</hasMoss><unknownTreeField keep="yes">x</unknownTreeField></TerrainFeature></value></item><item><key><Vector2><X>5</X><Y>6</Y></Vector2></key><value><TerrainFeature xsi:type="Bush"><size>1</size><tileSheetOffset>1</tileSheetOffset><health>0</health><datePlanted>12</datePlanted></TerrainFeature></value></item></terrainFeatures></GameLocation></locations><dayOfMonth>5</dayOfMonth><season>spring</season><yearForSaveGame>1</yearForSaveGame></SaveGame>"""

  test "moss, datePlanted and professions load into typed state":
    let save = loadSaveXml(treeFixture)
    check save.state.farm.trees[0].hasMoss
    check save.state.farm.bushes[0].datePlanted == 12
    check save.state.farmer.professions == toHashSet([5, 12])

  test "an untouched terrain save round-trips byte-for-byte":
    let save = loadSaveXml(treeFixture)
    check save.toXml() == treeFixture

  test "a spread tree gains a new Tree node":
    # ensureTerrainNodes materialises a Tree grown at runtime.
    let save = loadSaveXml(treeFixture)
    save.state.farm.trees.add TreeState(tileX: 9, tileY: 9, treeType: "1",
                                        growthStage: 1, health: 10)
    let written = save.toXml()
    check written.count("xsi:type=\"Tree\"") == 2
    check "<X>9</X>" in written
