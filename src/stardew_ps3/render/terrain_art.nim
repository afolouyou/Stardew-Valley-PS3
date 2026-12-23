## Source rectangles for the Farm's terrain-feature art (trees, grass, bushes).
##
## Vanilla keeps these sheets separate (TerrainFeatures/tree1_{season},
## tree2_*, tree3_*, TerrainFeatures/grass, TileSheets/bushes) and binds them
## per draw. The PS3 port has 15 texture slots and no world slot is free on the
## Farm (slots 0..11 are all bound: farmer, crops, four map sheets, hoeDirt,
## buildings, item icons, Cursors, craftables, font), so the terrain sheets are
## appended to the object-icon atlas on ObjectsSlot (see
## tools/pack_item_icons.py --terrain and docs/TERRAIN_ART.md, RHI_CONTRACT
## §8.3 R2: slots 12/13/14 are the overlay pool and are rebound by menus,
## rain and buff icons, so persistent world art must not live there).
##
## Every mapping below cites the vanilla method it reproduces. The returned
## rectangles are atlas coordinates; callers clamp them against the live
## texture height so an atlas staged without terrain art simply emits nothing
## instead of sampling out of bounds.

import std/math
import ../sim/[calendar, rng, terrain_features]

type
  TerrainRect* = tuple[x, y, w, h: int]
    ## Source rectangle inside ObjectsSlot.

  GrassWeed* = object
    ## One blade cell of a Grass clump (Grass.draw, Grass.cs:520-529).
    src*: TerrainRect
    dstX*, dstY*, dstW*, dstH*: int
    depth*: float64
    flip*: bool

const
  TerrainAtlasItemBaseY* = 1152
    ## Height of the item-icon region (scene.ItemAtlasHeight). The packer and
    ## this module must agree; tests/all pins the equality.
  TreeSheetHeight* = 160
  TreeSheetWidth* = 144
  TreeWinterSheetWidth* = 48
  GrassSheetWidth* = 66
  GrassSheetHeight* = 240
  BushSheetWidth* = 128
  BushSheetHeight* = 352

  ## Two sheets per row keep the atlas under the 4096 limit with the fruit
  ## block appended (RHI_CONTRACT §8 R3).
  TreeSheetsPerRow* = 2
  TerrainAtlasTreeRows* = 6
  TerrainAtlasTreeBaseY* = TerrainAtlasItemBaseY
  TerrainAtlasGrassY* = TerrainAtlasTreeBaseY +
                        TerrainAtlasTreeRows * TreeSheetHeight
  TerrainAtlasBushY* = TerrainAtlasGrassY + GrassSheetHeight
  TerrainAtlasHeight* = TerrainAtlasBushY + BushSheetHeight

  ## TileSheets/fruitTrees (432x720) is appended after the bush block. The
  ## atlas is 432 px wide from then on (the trunk column starts at x=384), so
  ## the packed texture is wider than the 384 px item/terrain region. The
  ## existing `TerrainAtlasHeight` stays the end of the bush block so every
  ## older caller and test keeps its coordinates; fruit-tree sources live in
  ## [FruitTreeAtlasY, TerrainAtlasExtendedHeight).
  FruitTreeSheetWidth* = 432
  FruitTreeSheetHeight* = 720
  FruitTreeAtlasY* = TerrainAtlasHeight
  TerrainAtlasExtendedHeight* = FruitTreeAtlasY + FruitTreeSheetHeight

const
  ## Order the packer writes: tree type 1..3, season spring..winter.
  SeasonOrder = [Spring, Summer, Fall, Winter]

proc seasonIndex*(season: Season): int =
  case season
  of Spring: 0
  of Summer: 1
  of Fall: 2
  of Winter: 3

proc treeSpriteFamily*(treeType: string): int =
  ## Data/WildTrees textures for the staged trees. Types 4/5 are normalised to
  ## 1/2 by Tree's constructor (Tree.cs:177-200); types without a staged sheet
  ## (8, palm, mystic) fall back to the oak sheet so they still draw a tree
  ## instead of nothing. Documented approximation, not vanilla.
  case treeType
  of "2": 1
  of "3": 2
  else: 0

proc treeSheetIndex(treeType: string, season: Season): int =
  treeSpriteFamily(treeType) * 4 + seasonIndex(season)

proc treeSheetY*(treeType: string, season: Season): int =
  TerrainAtlasTreeBaseY +
    (treeSheetIndex(treeType, season) div TreeSheetsPerRow) * TreeSheetHeight

proc treeSheetX*(treeType: string, season: Season): int =
  ## Column within the two-per-row tree block.
  (treeSheetIndex(treeType, season) mod TreeSheetsPerRow) * TreeSheetWidth

proc treeSheetWidth*(season: Season): int =
  ## tree1/2/3_winter are 48 px wide (leafless); the other seasons are 144.
  if season == Winter: TreeWinterSheetWidth else: TreeSheetWidth

proc treeGrowthCell*(growthStage: int): TerrainRect =
  ## Tree.draw's growth-stage switch (Tree.cs:1656-1659):
  ##   0 => (32,128,16,16), 1 => (0,128,16,16), 2 => (16,128,16,16),
  ##   _ => (0,96,16,32)
  case growthStage
  of 0: (32, 128, 16, 16)
  of 1: (0, 128, 16, 16)
  of 2: (16, 128, 16, 16)
  else: (0, 96, 16, 32)

proc treeGrowthSource*(tree: TreeState, season: Season,
                       sheetHeight: int): TerrainRect =
  ## Growth-stage cell moved into the tree's seasonal sheet band.
  if tree.growthStage >= TreeMaxStage:
    return (0, 0, 0, 0)
  let cell = treeGrowthCell(tree.growthStage)
  let y = treeSheetY(tree.treeType, season) + cell.y
  if y + cell.h > sheetHeight:
    return (0, 0, 0, 0)
  (treeSheetX(tree.treeType, season) + cell.x, y, cell.w, cell.h)

proc treeGrowthDest*(tileX, tileY, growthStage: int): tuple[x, y, w, h: int] =
  ## Tree.draw positions the 16x16/16x32 cell at 4x with origin
  ## (8, 16 or 32) at (tile.X*64+32, tile.Y*64 - (h*4-64) + (stage>=3 ? 128 : 64))
  ## (Tree.cs:1665).
  let src = treeGrowthCell(growthStage)
  let originY = if growthStage >= 3: 32 else: 16
  let anchorY = tileY * 64 - (src.h * 4 - 64) +
                (if growthStage >= 3: 128 else: 64)
  (tileX * 64 + 32 - 8 * 4, anchorY - originY * 4, src.w * 4, src.h * 4)

proc treeCanopySource*(tree: TreeState, season: Season,
                       sheetWidth, sheetHeight: int): TerrainRect =
  ## Tree.draw's treeTopSourceRect branch (Tree.cs:1679-1691):
  ##   base (0,0,48,96), X=48 when an alternate sprite applies, X=96 with moss.
  ## The alternate-sprite Data/WildTrees flags are not typed in the port, so
  ## hasSeed stands in for UseAlternateSpriteWhenSeedReady and shakenToday for
  ## UseAlternateSpriteWhenNotShaken. Winter sheets are 48 px wide, so the
  ## rectangle is clamped to the real sheet width (no OOB UV).
  if tree.growthStage < TreeMaxStage or tree.stump:
    return (0, 0, 0, 0)
  var x = 0
  if tree.hasMoss: x = 96
  elif tree.hasSeed or not tree.shakenToday: x = 48
  if x + 48 > sheetWidth: x = max(0, sheetWidth - 48)
  let y = treeSheetY(tree.treeType, season)
  if y + 96 > sheetHeight:
    return (0, 0, 0, 0)
  (treeSheetX(tree.treeType, season) + x, y, 48, 96)

proc treeCanopyDest*(tileX, tileY: int): tuple[x, y, w, h: int] =
  ## Tree.draw at 4x with origin (24,96): destination (tile.X*64+32-96,
  ## tile.Y*64+64-384) (Tree.cs:1692).
  (tileX * 64 - 64, tileY * 64 - 320, 192, 384)

proc treeStumpSource*(tree: TreeState, season: Season,
                      sheetWidth, sheetHeight: int): TerrainRect =
  ## Tree.draw's stumpSourceRect branch (Tree.cs:1694-1700): (32,96,16,32),
  ## X += 96 with moss; clamped for the 48 px winter sheets.
  if tree.growthStage < TreeMaxStage:
    return (0, 0, 0, 0)
  var x = 32
  if tree.hasMoss: x += 96
  if x + 16 > sheetWidth: x = max(0, sheetWidth - 16)
  let y = treeSheetY(tree.treeType, season)
  if y + 32 > sheetHeight:
    return (0, 0, 0, 0)
  (treeSheetX(tree.treeType, season) + x, y, 16, 32)

proc treeStumpDest*(tileX, tileY: int): tuple[x, y, w, h: int] =
  ## Tree.draw at 4x, origin zero: destination (tile.X*64, tile.Y*64-64)
  ## (Tree.cs:1701).
  (tileX * 64, tileY * 64 - 64, 64, 128)

proc treeBaseDepth*(tileY: int): float64 =
  ## num = getBoundingBox().Bottom = (tile.Y+1)*64; stump depth num/10000
  ## (Tree.cs:1648, :1701).
  float64((tileY + 1) * 64) / 10000.0

proc treeCanopyDepth*(tileX, tileY: int): float64 =
  ## Canopy depth (num+2)/10000 - tile.X/1000000 (Tree.cs:1692).
  float64((tileY + 1) * 64 + 2) / 10000.0 - float64(tileX) / 1000000.0

proc treeShadowDepth*(): float64 = 1E-06
  ## Tree.draw's shadow layer (Tree.cs:1671-1677); the shadow itself is left
  ## out because Cursors' shadow cell needs its own atlas region.

proc grassSourceOffset*(grassType: int, season: Season,
                        outdoors = true): int =
  ## Grass.loadSprite (Grass.cs:112-167).
  case grassType
  of 1:
    case season
    of Spring: 0
    of Summer: 20
    of Fall: 40
    of Winter: (if outdoors: 80 else: 0)
  of 2: 60
  of 3: 80
  of 4: 100
  of 7:
    case season
    of Spring: 160
    of Summer: 180
    of Fall: 200
    of Winter: (if outdoors: 220 else: 160)
  else: (grassType + 1) * 20

proc grassWeeds*(grass: GrassState, season: Season, daysPlayed: int,
                 uniqueId: uint64, front = false,
                 sheetWidth = GrassSheetWidth,
                 sheetHeight = GrassSheetHeight): seq[GrassWeed] =
  ## Grass.draw with the per-clump values from Grass.setUpRandom
  ## (Grass.cs:337-347, :520-529). setUpRandom reseeds
  ## Utility.CreateRandom(uniqueIDForThisGame, DaysPlayed/28.0,
  ## tile.X*7.0, tile.Y*11.0) every day, so the layout is deterministic.
  result = @[]
  let y = grassSourceOffset(grass.grassType, season)
  if y + 20 > sheetHeight:
    return
  var rng = createRandom(float64(uniqueId), float64(daysPlayed) / 28.0,
                         float64(grass.tileX) * 7.0,
                         float64(grass.tileY) * 11.0)
  var whichWeed: array[4, int]
  var offset1, offset2, offset3, offset4: array[4, int]
  var flip: array[4, bool]
  for i in 0 ..< 4:
    whichWeed[i] = int(rng.nextInt(3))
    offset1[i] = int(rng.nextInt(-2'i32, 3'i32))
    offset2[i] = int(rng.nextInt(-2'i32, 3'i32)) + (if front: -7 else: 0)
    offset3[i] = int(rng.nextInt(-2'i32, 3'i32))
    offset4[i] = int(rng.nextInt(-2'i32, 3'i32)) + (if front: -7 else: 0)
    flip[i] = rng.nextBool()
    discard rng.nextDouble()   # shakeRandom, only feeds rotation
  let count = min(max(grass.numberOfWeeds, 0), 5)
  for i in 0 ..< count:
    var posX: int
    var posY: int
    if i != 4:
      posX = grass.tileX * 64 + (i mod 2 * 64 div 2 + offset3[i] * 4 - 4) + 30
      posY = grass.tileY * 64 + (i div 2 * 64 div 2 + offset4[i] * 4) + 40
    else:
      posX = grass.tileX * 64 + (16 + offset1[i] * 4 - 4) + 30
      posY = grass.tileY * 64 + (16 + offset2[i] * 4) + 40
    # 15x20 source, 4x scale, origin (7.5, 17.5).
    result.add GrassWeed(
      src: (whichWeed[i mod 4] * 15, y, 15, 20),
      dstX: posX - 30, dstY: posY - 70, dstW: 60, dstH: 80,
      depth: float64(posY + 16 - 20) / 10000.0 + float64(posX) / 10000000.0,
      flip: flip[i mod 4])

proc bushSource*(bush: BushState, season: Season,
                 age: int, sheetWidth = BushSheetWidth,
                 sheetHeight = BushSheetHeight): TerrainRect =
  ## Bush.setUpSourceRect (Bush.cs:127-191) for the Farm (townBush false).
  ## `age` is DaysPlayed - datePlanted (Bush.cs:118-126).
  let s = seasonIndex(season)
  var rect: TerrainRect
  case bush.size
  of 0:
    rect = (s * 32 + bush.tileSheetOffset * 16, 224, 16, 32)
  of 1:
    let n = s * 64 + bush.tileSheetOffset * 32
    rect = (n mod sheetWidth, n div sheetWidth * 48, 32, 48)
  of 2:
    case season
    of Spring, Summer: rect = (0, 128, 48, 48)
    of Fall: rect = (48, 128, 48, 48)
    of Winter: rect = (0, 176, 48, 48)
  of 3:
    let stage = min(2, age div 10)
    case season
    of Spring: rect = (stage * 16 + bush.tileSheetOffset * 16, 256, 16, 32)
    of Summer: rect = (64 + stage * 16 + bush.tileSheetOffset * 16, 256, 16, 32)
    of Fall: rect = (stage * 16 + bush.tileSheetOffset * 16, 288, 16, 32)
    of Winter: rect = (64 + stage * 16 + bush.tileSheetOffset * 16, 288, 16, 32)
  of 4:
    rect = (bush.tileSheetOffset * 32, 320, 32, 32)
  else:
    rect = (0, 0, 0, 0)
  if rect.x < 0 or rect.x + rect.w > sheetWidth or
     rect.y + rect.h > sheetHeight:
    return (0, 0, 0, 0)
  (rect.x, TerrainAtlasBushY + rect.y, rect.w, rect.h)

proc bushEffectiveSize*(size: int): int =
  ## Bush.getEffectiveSize (Bush.cs:682-690).
  case size
  of 3: 0
  of 4: 1
  else: size

proc bushDest*(bush: BushState, tileX, tileY: int): tuple[x, y, w, h: int] =
  ## Bush.draw's position/origin at 4x (Bush.cs:698-715).
  let eff = bushEffectiveSize(bush.size)
  let srcW = (eff + 1) * 16
  let srcH = if bush.size in {0, 3}: 32 elif bush.size == 1: 48
             elif bush.size == 2: 48 else: 32
  let x = tileX * 64 + (eff + 1) * 64 div 2
  let drop = if eff > 0 and bush.size != 4: 64 else: 0
  let y = (tileY + 1) * 64 - drop
  (x - srcW div 2 * 4, y - 32 * 4, srcW * 4, srcH * 4)

proc bushDepth*(tileX, tileY: int): float64 =
  ## (boundingBox.Center.Y + 48)/10000 - tile.X/1000000 (Bush.cs:715).
  float64(tileY * 64 + 32 + 48) / 10000.0 - float64(tileX) / 1000000.0

# --- fruit trees -----------------------------------------------------------
# FruitTree.draw (FruitTree.cs:985-1045) reads one sheet, TileSheets/fruitTrees,
# whose row is Data/FruitTrees TextureSpriteRow * 5 * 16. The 8 vanilla rows
# (628..633, 69, 835) are 0..5, 7, 8; a tree with an unknown id falls back to
# row 0, the documented approximation (the data table lives in content/, which
# the render layer does not import).

proc fruitTreeSpriteRow*(treeId: string): int =
  ## Data/FruitTrees TextureSpriteRow for the vanilla fruit tree ids.
  case treeId
  of "628": 0
  of "629": 1
  of "630": 2
  of "631": 3
  of "632": 4
  of "633": 5
  of "69": 7
  of "835": 8
  else: 0

proc fruitTreeSeasonX*(season: Season): int =
  ## FruitTree.draw's cosmetic-season column offset: (12 + season * 3) * 16.
  (12 + seasonIndex(season) * 3) * 16

proc fruitTreeGrowthSource*(tree: FruitTreeState,
                            sheetHeight = TerrainAtlasExtendedHeight): TerrainRect =
  ## Growth stages 0..3 (FruitTree.cs:998-1004): 48x80 cells.
  if tree.growthStage >= FruitTreeMaxStage:
    return (0, 0, 0, 0)
  let row = fruitTreeSpriteRow(tree.treeId)
  let y = FruitTreeAtlasY + row * 5 * 16
  if y + 80 > sheetHeight:
    return (0, 0, 0, 0)
  (min(tree.growthStage, 3) * 48, y, 48, 80)

proc fruitTreeGrowthDest*(tree: FruitTreeState):
    tuple[x, y, w, h: int] =
  ## FruitTree.cs:1005 at 4x with origin (24,80): the 48x80 cell is anchored
  ## at (tile.X*64+32, tile.Y*64+128) before the per-tile sway offset.
  let swayX = int(clamp(sin(float64(tree.tileX) * 200.0 / (PI * 2.0)) * -16.0,
                        -8.0, 64.0) / 2.0)
  let swayY = int(clamp(sin(float64(tree.tileX) * 200.0 / (PI * 2.0)) * -16.0,
                        -8.0, 64.0) / 2.0)
  (tree.tileX * 64 + 32 + swayX - 24 * 4,
   tree.tileY * 64 + 128 + swayY - 80 * 4, 48 * 4, 80 * 4)

proc fruitTreeShadowSource*(tree: FruitTreeState, season: Season,
                            sheetHeight = TerrainAtlasExtendedHeight): TerrainRect =
  ## The ground patch behind a grown tree (FruitTree.cs:1014): 48x16.
  if tree.growthStage < FruitTreeMaxStage or tree.stump:
    return (0, 0, 0, 0)
  let y = FruitTreeAtlasY + fruitTreeSpriteRow(tree.treeId) * 5 * 16 + 64
  if y + 16 > sheetHeight:
    return (0, 0, 0, 0)
  (fruitTreeSeasonX(season), y, 48, 16)

proc fruitTreeTrunkSource*(tree: FruitTreeState, season: Season,
                           sheetHeight = TerrainAtlasExtendedHeight): TerrainRect =
  ## The main canopy/trunk (FruitTree.cs:1016): 48x64.
  if tree.growthStage < FruitTreeMaxStage or (tree.stump):
    return (0, 0, 0, 0)
  let y = FruitTreeAtlasY + fruitTreeSpriteRow(tree.treeId) * 5 * 16
  if y + 64 > sheetHeight:
    return (0, 0, 0, 0)
  (fruitTreeSeasonX(season), y, 48, 64)

proc fruitTreeStumpSource*(tree: FruitTreeState,
                           sheetHeight = TerrainAtlasExtendedHeight): TerrainRect =
  ## The trunk/stump foreground (FruitTree.cs:1020): (384, row*80+48, 48, 32).
  if tree.growthStage < FruitTreeMaxStage:
    return (0, 0, 0, 0)
  let y = FruitTreeAtlasY + fruitTreeSpriteRow(tree.treeId) * 5 * 16 + 48
  if y + 32 > sheetHeight:
    return (0, 0, 0, 0)
  (384, y, 48, 32)

proc fruitTreeShadowDest*(tree: FruitTreeState): tuple[x, y, w, h: int] =
  ## Origin (24,16) at (tile.X*64+32, tile.Y*64+64), 4x.
  (tree.tileX * 64 - 64, tree.tileY * 64, 48 * 4, 16 * 4)

proc fruitTreeTrunkDest*(tree: FruitTreeState): tuple[x, y, w, h: int] =
  ## Origin (24,80) at (tile.X*64+32, tile.Y*64+64), 4x.
  (tree.tileX * 64 - 64, tree.tileY * 64 - 256, 48 * 4, 64 * 4)

proc fruitTreeStumpDest*(tree: FruitTreeState): tuple[x, y, w, h: int] =
  ## Origin (24,32) at (tile.X*64+32, tile.Y*64+64), 4x.
  (tree.tileX * 64 - 64, tree.tileY * 64 - 64, 48 * 4, 32 * 4)

proc fruitTreeDepth*(tileX, tileY: int): float64 =
  ## boundingBox.Bottom/10000 - tile.X/1e6 (FruitTree.cs:1005, :1016).
  float64((tileY + 1) * 64) / 10000.0 - float64(tileX) / 1000000.0

proc fruitTreeCanopyDepth*(tileX, tileY: int): float64 =
  ## The canopy layer sorts 0.001 below the trunk base (FruitTree.cs:1016).
  fruitTreeDepth(tileX, tileY) + 0.001

proc fruitTreeShadowDepth*(): float64 =
  ## The ground patch is at layer depth 1E-07 (FruitTree.cs:1014).
  1E-07

proc fruitTreeFruitCount*(tree: FruitTreeState): int =
  ## At most three fruit sprites are drawn (FruitTree.cs:1022-1039).
  min(tree.fruit.len, 3)

proc fruitTreeFruitPos*(tree: FruitTreeState,
                        index: int): tuple[x, y: int] =
  ## Fruit sprite origins from FruitTree.cs:1027-1038, each a 16x16 object icon
  ## at 4x (64x64 destination).
  case index
  of 0:
    (tree.tileX * 64 - 64 + (tree.tileX * 200) mod 64 div 2,
     tree.tileY * 64 - 192 - (tree.tileX mod 64) div 3)
  of 1:
    (tree.tileX * 64 + 32,
     tree.tileY * 64 - 256 + (tree.tileX * 232) mod 64 div 3)
  of 2:
    (tree.tileX * 64 + (tree.tileX * 200) mod 64 div 3,
     tree.tileY * 64 - 160 + (tree.tileX * 200) mod 64 div 3)
  else: (0, 0)

proc fruitTreeFruitItem*(tree: FruitTreeState, index: int): string =
  ## A struck tree draws rot (382) instead of its fruit (FruitTree.cs:1024).
  if index < 0 or index >= tree.fruit.len:
    return ""
  if tree.struckByLightningCountdown > 0:
    "382"
  else:
    tree.fruit[index]
