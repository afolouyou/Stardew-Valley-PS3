## Wave 19 lane FRUIT TREE: <FruitTree> as typed terrain.
##
## Host-only: no RSX, no staged game assets. Covers the save parse/round-trip,
## the in-place sync of the managed fields, growth/harvest and the 4-day
## lightning countdown, plus the fruit-tree draw sources against a synthetic
## 432 x TerrainAtlasExtendedHeight ObjectsSlot atlas.

import std/[options, strutils, unittest]

import stardew_ps3/save_xml
import stardew_ps3/sim/[calendar, climate_visual, crops, farm_day, model, rng,
                         terrain_features]
import stardew_ps3/render/[scene, terrain_art, texture]

const fruitFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money></player><locations><GameLocation xsi:type="Farm"><name>Farm</name><terrainFeatures><item><key><Vector2><X>3</X><Y>4</Y></Vector2></key><value><TerrainFeature xsi:type="FruitTree"><growthStage>4</growthStage><treeType>628</treeType><treeId>628</treeId><daysUntilMature>-7</daysUntilMature><fruitsOnTree xsi:nil="true" /><fruit><Item xsi:type="Object"><isLostItem>false</isLostItem><category>-79</category><hasBeenInInventory>false</hasBeenInInventory><name>Cherry</name><parentSheetIndex>638</parentSheetIndex><itemId>638</itemId><specialItem>false</specialItem><isRecipe>false</isRecipe><quality>0</quality><stack>1</stack></Item></fruit><struckByLightningCountdown>0</struckByLightningCountdown><health>10</health><flipped>false</flipped><stump>false</stump><greenHouseTileTree>false</greenHouseTileTree><growthRate>1</growthRate><customFruitTreeField note="keep">preserved</customFruitTreeField></TerrainFeature></value></item><item><key><Vector2><X>10</X><Y>12</Y></Vector2></key><value><TerrainFeature xsi:type="HoeDirt"><state>1</state><fertilizer>0</fertilizer><Tile><X>10</X><Y>12</Y></Tile></TerrainFeature></value></item></terrainFeatures></GameLocation></locations><dayOfMonth>5</dayOfMonth><currentSeason>spring</currentSeason><year>1</year></SaveGame>"""

proc terrainView(): FarmView =
  result.bank[ObjectsSlot] = Texture(width: 432,
                                    height: TerrainAtlasExtendedHeight)
  result.cameraX = 0
  result.cameraY = 0
  result.viewportWidth = 1280
  result.viewportHeight = 720
  result.playerSlot = 0
  result.cropSlot = -1
  result.dirtSlot = -1
  result.furnitureSlot = -1
  result.buildingSlot = -1
  result.craftablesSlot = -1
  result.npcSlot = -1
  result.animalSlot = -1

proc objectQuads(view: FarmView): int =
  for quad in view.quads:
    if quad.slot == ObjectsSlot:
      inc result

proc checkInsideAtlas(view: FarmView) =
  for quad in view.quads:
    if quad.slot != ObjectsSlot:
      continue
    check quad.srcX >= 0
    check quad.srcY >= 0
    check quad.srcX + quad.srcW <= 432
    check quad.srcY + quad.srcH <= TerrainAtlasExtendedHeight

suite "wave19 fruit tree: save round-trip and sync":
  test "an untouched save round-trips byte-for-byte":
    let save = loadSaveXml(fruitFixture)
    check save.state.farm.fruitTrees.len == 1
    check save.state.farm.terrain.len == 1
    let tree = save.state.farm.fruitTrees[0]
    check tree.tileX == 3 and tree.tileY == 4
    check tree.treeId == "628"
    check tree.growthStage == 4
    check tree.daysUntilMature == -7
    check tree.fruit == @["638"]
    check save.toXml() == fruitFixture

  test "sync edits only the managed fields and keeps unknown children":
    let save = loadSaveXml(fruitFixture)
    var tree = save.state.farm.fruitTrees[0]
    tree.daysUntilMature = -112
    tree.growthStage = 4
    tree.struckByLightningCountdown = 3
    save.state.farm.fruitTrees[0] = tree
    let written = save.toXml()
    check "<customFruitTreeField note=\"keep\">preserved</customFruitTreeField>" in written
    check "<daysUntilMature>-112</daysUntilMature>" in written
    check "<struckByLightningCountdown>3</struckByLightningCountdown>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farm.fruitTrees[0].daysUntilMature == -112
    check reloaded.state.farm.fruitTrees[0].struckByLightningCountdown == 3

  test "harvested fruit is rewritten and the tree stays in the DOM":
    let save = loadSaveXml(fruitFixture)
    var tree = save.state.farm.fruitTrees[0]
    discard tree.fruitTreeShake()
    save.state.farm.fruitTrees[0] = tree
    let written = save.toXml()
    let reloaded = loadSaveXml(written)
    check reloaded.state.farm.fruitTrees.len == 1
    check reloaded.state.farm.fruitTrees[0].fruit.len == 0
    check "<customFruitTreeField note=\"keep\">preserved</customFruitTreeField>" in written

  test "a removed fruit tree deletes exactly its node":
    let save = loadSaveXml(fruitFixture)
    save.state.farm.fruitTrees.setLen(0)
    let reloaded = loadSaveXml(save.toXml())
    check reloaded.state.farm.fruitTrees.len == 0
    # The HoeDirt sibling survives.
    check reloaded.state.farm.terrain.len == 1

suite "wave19 fruit tree: growth and harvest":
  test "stage/day conversion mirrors FruitTree":
    # FruitTree.cs:576-604
    check fruitTreeStageToDays(4) == 0
    check fruitTreeStageToDays(3) == 7
    check fruitTreeStageToDays(2) == 14
    check fruitTreeStageToDays(1) == 21
    check fruitTreeStageToDays(0) == 28
    check fruitTreeDaysToStage(28) == 0
    check fruitTreeDaysToStage(21) == 1
    check fruitTreeDaysToStage(14) == 2
    check fruitTreeDaysToStage(7) == 3
    check fruitTreeDaysToStage(0) == 4

  test "a mature in-season tree grows one fruit per day up to three":
    var tree = FruitTreeState(tileX: 1, tileY: 2, treeId: "628",
                              growthStage: 4, daysUntilMature: 0,
                              growthRate: 1, health: 10.0)
    var rng = initCompatRandom(1)
    for _ in 0 ..< 5:
      discard tree.fruitTreeDayUpdate(rng, inSeason = true, winterHere = false,
                                      growthBlocked = false,
                                      fruitItemId = "638")
    check tree.fruit.len == FruitTreeMaxFruit

  test "an immature tree loses maturity days and reaches stage 4":
    var tree = FruitTreeState(tileX: 1, tileY: 2, treeId: "628",
                              growthStage: 2, daysUntilMature: 14,
                              growthRate: 1, health: 10.0)
    var rng = initCompatRandom(1)
    discard tree.fruitTreeDayUpdate(rng, inSeason = true, winterHere = false,
                                    growthBlocked = false)
    check tree.daysUntilMature == 13
    for _ in 0 ..< 13:
      discard tree.fruitTreeDayUpdate(rng, inSeason = true, winterHere = false,
                                      growthBlocked = false)
    check tree.daysUntilMature == 0
    check tree.growthStage == 4

  test "a stump bears no fruit and a shake drops nothing":
    var tree = FruitTreeState(growthStage: 4, daysUntilMature: 0,
                              stump: true, fruit: @["638"])
    var rng = initCompatRandom(1)
    discard tree.fruitTreeDayUpdate(rng, inSeason = true, winterHere = false,
                                    growthBlocked = false, fruitItemId = "638")
    check tree.fruit.len == 0
    check tree.fruitTreeShake().len == 0

  test "shaking harvests every fruit":
    var tree = FruitTreeState(growthStage: 4, daysUntilMature: 0,
                              health: 10.0, fruit: @["638", "639"])
    let drops = tree.fruitTreeShake()
    check drops.len == 2
    check drops[0].itemId == "638"
    check drops[1].itemId == "639"
    check tree.fruit.len == 0

  test "an axe fells a fruit tree to a stump and then removes it":
    var tree = FruitTreeState(growthStage: 4, daysUntilMature: 0,
                              health: 10.0, treeId: "628")
    var chopped = 0
    while not tree.stump and chopped < 20:
      discard tree.fruitTreeChop(4, Spring)
      inc chopped
    check tree.stump
    check tree.health == 5.0
    let final = tree.fruitTreeChop(4, Spring)
    check final.destroyed
    check tree.health == -100.0

suite "wave19 fruit tree: lightning countdown":
  test "a strike sets four days and the fourth day clears the fruit":
    # Utility.cs:3467 sets 4; FruitTree.cs:537-543 decrements per day.
    var tree = FruitTreeState(growthStage: 4, daysUntilMature: 0,
                              health: 10.0, fruit: @["638", "639"])
    tree.struckByLightningCountdown = FruitTreeLightningCountdown
    var rng = initCompatRandom(1)
    for day in 1 .. 3:
      discard tree.fruitTreeDayUpdate(rng, inSeason = true, winterHere = false,
                                      growthBlocked = false)
      check tree.struckByLightningCountdown == 4 - day
      check tree.fruit.len == 2
    discard tree.fruitTreeDayUpdate(rng, inSeason = true, winterHere = false,
                                    growthBlocked = false)
    check tree.struckByLightningCountdown == 0
    check tree.fruit.len == 0

  test "a struck tree shakes rot instead of fruit":
    var tree = FruitTreeState(growthStage: 4, daysUntilMature: 0,
                              struckByLightningCountdown: 2,
                              fruit: @["638"])
    let drops = tree.fruitTreeShake()
    check drops.len == 1
    check drops[0].itemId == "382"

  test "the farm terrain pick includes fruit trees":
    var farm: FarmState
    farm.terrain.add HoeDirtState(tileX: 0, tileY: 0)
    farm.fruitTrees.add FruitTreeState(tileX: 1, tileY: 1)
    check farm.terrainCount == 2
    let pick = farm.terrainPick(1)
    check pick.kind == tkFruitTree
    check pick.index == 0
    check farm.fruitTreeIndexAt(1, 1) == 0
    check farm.fruitTreeIndexAt(2, 2) == -1
    check farm.terrainFeatureAt(1, 1)

suite "wave19 fruit tree: drawing":
  test "atlas layout stays after the bush block":
    check FruitTreeAtlasY == TerrainAtlasHeight
    check TerrainAtlasExtendedHeight == TerrainAtlasHeight + 720
    check FruitTreeSheetWidth == 432

  test "sprite rows follow Data/FruitTrees":
    check fruitTreeSpriteRow("628") == 0
    check fruitTreeSpriteRow("633") == 5
    check fruitTreeSpriteRow("69") == 7
    check fruitTreeSpriteRow("835") == 8
    check fruitTreeSpriteRow("unknown") == 0

  test "every source rectangle stays inside the extended atlas":
    let grown = FruitTreeState(tileX: 5, tileY: 6, treeId: "628",
                               growthStage: 4, daysUntilMature: 0,
                               health: 10.0, fruit: @["638", "639", "640"])
    let young = FruitTreeState(tileX: 5, tileY: 6, treeId: "628",
                               growthStage: 1, daysUntilMature: 21)
    for season in [Spring, Summer, Fall, Winter]:
      let trunk = fruitTreeTrunkSource(grown, season)
      check trunk.w == 48
      check trunk.x + trunk.w <= FruitTreeSheetWidth
      check trunk.y + trunk.h <= TerrainAtlasExtendedHeight
      let shadow = fruitTreeShadowSource(grown, season)
      check shadow.w == 48
      check shadow.y + shadow.h <= TerrainAtlasExtendedHeight
      let stump = fruitTreeStumpSource(grown)
      check stump.x == 384
      check stump.x + stump.w == FruitTreeSheetWidth
      let growth = fruitTreeGrowthSource(young)
      check growth.w == 48
      check growth.y + growth.h <= TerrainAtlasExtendedHeight

  test "a young tree draws one quad and a grown one draws its parts":
    var state = GameSave(date: GameDate(day: 1, season: Spring, year: 1))
    state.farm.fruitTrees = @[
      FruitTreeState(tileX: 2, tileY: 2, treeId: "628", growthStage: 1,
                     daysUntilMature: 21),
      FruitTreeState(tileX: 4, tileY: 2, treeId: "628", growthStage: 4,
                     daysUntilMature: 0, health: 10.0, fruit: @["638"])]
    var view = terrainView()
    view.drawCropsAndPlayer(state, includeCrops = false,
                            includeBuildings = false,
                            includeFurniture = false)
    # young: 1 growth quad; grown: shadow + trunk + stump + one fruit.
    check objectQuads(view) == 1 + 4
    checkInsideAtlas(view)

  test "unstaged atlas emits no fruit tree quads":
    var state = GameSave(date: GameDate(day: 1, season: Spring, year: 1))
    state.farm.fruitTrees = @[
      FruitTreeState(tileX: 2, tileY: 2, treeId: "628", growthStage: 4,
                     daysUntilMature: 0)]
    var view = FarmView()
    view.drawCropsAndPlayer(state, includeCrops = false,
                            includeBuildings = false,
                            includeFurniture = false)
    check objectQuads(view) == 0
