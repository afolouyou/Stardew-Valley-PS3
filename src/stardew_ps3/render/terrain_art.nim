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

  TerrainAtlasTreeBaseY* = TerrainAtlasItemBaseY
  TerrainAtlasGrassY* = TerrainAtlasTreeBaseY + 12 * TreeSheetHeight
  TerrainAtlasBushY* = TerrainAtlasGrassY + GrassSheetHeight
  TerrainAtlasHeight* = TerrainAtlasBushY + BushSheetHeight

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

proc treeSheetY*(treeType: string, season: Season): int =
  TerrainAtlasTreeBaseY +
    (treeSpriteFamily(treeType) * 4 + seasonIndex(season)) * TreeSheetHeight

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
  (cell.x, y, cell.w, cell.h)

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
  (x, y, 48, 96)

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
  (x, y, 16, 32)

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
