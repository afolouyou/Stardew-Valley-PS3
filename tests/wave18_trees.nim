## Wave 18 lane TREES: real tree/grass/bush/forage cells from the packed
## ObjectsSlot atlas instead of procedural rectangles.
##
## Host-only, no RSX and no staged game assets: the atlas layout is exercised
## with a synthetic 384x3664 TextureBank slot, and every source rectangle is
## checked against it so a mapping bug can never become an out-of-bounds UV.

import std/unittest
import stardew_ps3/render/[scene, terrain_art, texture]
import stardew_ps3/sim/[calendar, crops, forage, model, terrain_features]

proc emptySave(): GameSave =
  GameSave(date: GameDate(day: 1, season: Spring, year: 1))

proc terrainView(): FarmView =
  result.bank[ObjectsSlot] = Texture(width: 384, height: TerrainAtlasHeight)
  result.cameraX = 0
  result.cameraY = 0
  result.viewportWidth = 1280
  result.viewportHeight = 720
  result.playerSlot = 0          # unbound: player quads are skipped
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
    check quad.srcX + quad.srcW <= 384
    check quad.srcY + quad.srcH <= TerrainAtlasHeight

suite "wave18 trees: atlas layout":
  test "terrain region starts after the item icons":
    # tools/pack_item_icons.py stacks terrain below the 1152 px item block.
    check TerrainAtlasItemBaseY == ItemAtlasHeight
    check TerrainAtlasTreeBaseY == 1152
    # Two tree sheets per row since wave 19 (six rows) so the atlas with the
    # fruit-tree block stays under the 4096 per-axis limit.
    check TerrainAtlasGrassY == 1152 + 6 * 160
    check TerrainAtlasBushY == TerrainAtlasGrassY + 240
    check TerrainAtlasHeight == TerrainAtlasBushY + 352
    check TerrainAtlasHeight == 2704
    check TerrainAtlasExtendedHeight == 2704 + 720
    check TerrainAtlasExtendedHeight <= 4096

  test "seasonal sheets are distinct bands in packer order":
    check seasonIndex(Spring) == 0
    check seasonIndex(Summer) == 1
    check seasonIndex(Fall) == 2
    check seasonIndex(Winter) == 3
    check treeSheetY("1", Spring) == TerrainAtlasTreeBaseY
    check treeSheetY("1", Winter) == TerrainAtlasTreeBaseY + 1 * 160
    check treeSheetX("1", Spring) == 0
    check treeSheetX("1", Winter) == 144
    check treeSheetY("2", Spring) == TerrainAtlasTreeBaseY + 2 * 160
    check treeSheetY("3", Winter) == TerrainAtlasTreeBaseY + 5 * 160
    check treeSheetX("3", Winter) == 144
    check treeSheetWidth(Winter) == 48
    check treeSheetWidth(Spring) == 144

  test "tree types map to the staged sheet families":
    check treeSpriteFamily("1") == 0
    check treeSpriteFamily("2") == 1
    check treeSpriteFamily("3") == 2
    check treeSpriteFamily("8") == 0   # documented fallback


suite "wave18 trees: tree cells":
  test "growth cells match Tree.draw":
    # Tree.cs:1656-1659
    check treeGrowthCell(0) == (32, 128, 16, 16)
    check treeGrowthCell(1) == (0, 128, 16, 16)
    check treeGrowthCell(2) == (16, 128, 16, 16)
    check treeGrowthCell(3) == (0, 96, 16, 32)
    check treeGrowthCell(4) == (0, 96, 16, 32)

  test "sapling destination keeps the vanilla 4x anchor":
    let dst = treeGrowthDest(10, 20, 0)
    check dst == (640, 1280, 64, 64)
    let tall = treeGrowthDest(10, 20, 3)
    check tall == (640, 1216, 64, 128)

  test "grown canopy and stump stay inside the winter sheet":
    let tree = TreeState(tileX: 4, tileY: 5, growthStage: 5, treeType: "1")
    let canopy = treeCanopySource(tree, Winter, treeSheetWidth(Winter),
                                  TerrainAtlasHeight)
    check canopy.w == 48
    # Clamped to the 48 px winter sheet, then shifted into its column.
    check canopy.x == treeSheetX("1", Winter)
    check canopy.y == treeSheetY("1", Winter)
    check canopy.y + canopy.h <= TerrainAtlasHeight
    let stump = treeStumpSource(tree, Winter, treeSheetWidth(Winter),
                                TerrainAtlasHeight)
    check stump.x == treeSheetX("1", Winter) + 32
    check stump.w == 16

  test "young trees have no canopy or stump":
    let sapling = TreeState(growthStage: 2, treeType: "1")
    check treeCanopySource(sapling, Spring, 144, TerrainAtlasHeight).w == 0
    check treeStumpSource(sapling, Spring, 144, TerrainAtlasHeight).w == 0

  test "canopy depth sorts in front of the trunk and the farmer":
    # Tree.cs:1692/:1701: canopy (num+2)/10000 - x/1e6, trunk num/10000.
    check treeCanopyDepth(5, 10) > treeBaseDepth(10)
    # Farmer on the same tile row: bounding box (X+8, Y, 48, 32) centres at
    # Y+16 (Character.cs:346-355), so StandingPixel.Y = tileY*64 + 16.
    let farmerDepth = float64(10 * 64 + 16) / 10000.0
    check treeCanopyDepth(5, 10) > farmerDepth
    # The trunk sits on the tile base, so it draws in front of a farmer whose
    # bounding-box centre is only at the tile middle.
    check treeBaseDepth(10) > farmerDepth


suite "wave18 trees: grass and bushes":
  test "grass source offsets follow Grass.loadSprite":
    # Grass.cs:112-167
    check grassSourceOffset(1, Spring) == 0
    check grassSourceOffset(1, Summer) == 20
    check grassSourceOffset(1, Fall) == 40
    check grassSourceOffset(1, Winter) == 80
    check grassSourceOffset(2, Spring) == 60
    check grassSourceOffset(7, Winter) == 220
    check grassSourceOffset(9, Spring) == 200

  test "grass clump layout is deterministic and in bounds":
    let grass = GrassState(tileX: 12, tileY: 8, grassType: 1,
                           numberOfWeeds: 4)
    let a = grassWeeds(grass, Spring, 40, 1234'u64)
    let b = grassWeeds(grass, Spring, 40, 1234'u64)
    check a.len == 4
    for i in 0 ..< a.len:
      check a[i].src == b[i].src
      check a[i].dstX == b[i].dstX
      check a[i].src.x + a[i].src.w <= 66
      check a[i].src.y + a[i].src.h <= 240
      check a[i].dstW == 60 and a[i].dstH == 80
      check abs(a[i].dstX - 12 * 64) < 64
      check abs(a[i].dstY - 8 * 64) < 96

  test "empty grass draws nothing":
    let grass = GrassState(tileX: 0, tileY: 0, numberOfWeeds: 0)
    check grassWeeds(grass, Spring, 0, 0'u64).len == 0

  test "bush source rectangles stay inside TileSheets/bushes":
    for size in 0 .. 4:
      for season in [Spring, Summer, Fall, Winter]:
        let bush = BushState(tileX: 2, tileY: 3, size: size,
                             tileSheetOffset: 1, datePlanted: 0)
        let rect = bushSource(bush, season, 25)
        check rect.w > 0
        check rect.x >= 0 and rect.x + rect.w <= 128
        check rect.y >= TerrainAtlasBushY
        check rect.y + rect.h <= TerrainAtlasHeight

  test "bush effective size mirrors Bush.getEffectiveSize":
    check bushEffectiveSize(0) == 0
    check bushEffectiveSize(3) == 0
    check bushEffectiveSize(4) == 1
    check bushEffectiveSize(2) == 2


suite "wave18 trees: scene command budget":
  test "one of each feature emits its vanilla quad count":
    var state = emptySave()
    state.farm.trees = @[TreeState(tileX: 2, tileY: 2, growthStage: 5,
                                   treeType: "1")]
    state.farm.grasses = @[GrassState(tileX: 4, tileY: 2, grassType: 1,
                                     numberOfWeeds: 3)]
    state.farm.bushes = @[BushState(tileX: 6, tileY: 2, size: 0)]
    state.farm.forage = @[ForageState(tileX: 8, tileY: 2, itemId: "16")]
    var view = terrainView()
    view.drawCropsAndPlayer(state, includeCrops = false,
                            includeBuildings = false,
                            includeFurniture = false)
    # grown tree: trunk + canopy; grass: 3 blades; bush: 1; forage: 1.
    check objectQuads(view) == 2 + 3 + 1 + 1
    check view.quads.len <= 6000
    view.checkInsideAtlas()

  test "young tree emits one quad and no canopy":
    var state = emptySave()
    state.farm.trees = @[TreeState(tileX: 2, tileY: 2, growthStage: 3,
                                   treeType: "2")]
    var view = terrainView()
    view.drawCropsAndPlayer(state, includeCrops = false,
                            includeBuildings = false,
                            includeFurniture = false)
    check objectQuads(view) == 1
    view.checkInsideAtlas()

  test "a dense farm stays under the 6000 command target":
    var state = emptySave()
    for i in 0 ..< 900:
      state.farm.trees.add TreeState(tileX: i mod 60, tileY: i div 60,
                                    growthStage: 5, treeType: "1")
    var view = terrainView()
    view.drawCropsAndPlayer(state, includeCrops = false,
                            includeBuildings = false,
                            includeFurniture = false)
    check objectQuads(view) == 1800
    check view.quads.len <= 6000
    view.checkInsideAtlas()

  test "unstaged atlas emits no terrain quads":
    var state = emptySave()
    state.farm.trees = @[TreeState(tileX: 2, tileY: 2, growthStage: 5)]
    state.farm.grasses = @[GrassState(tileX: 4, tileY: 2, numberOfWeeds: 4)]
    var view = FarmView()
    view.drawCropsAndPlayer(state, includeCrops = false,
                            includeBuildings = false,
                            includeFurniture = false)
    check objectQuads(view) == 0
