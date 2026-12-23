## Volcano Dungeon floor construction and rendering.
##
## Reference decompilation (read-only), every rule cites the real line:
##   StardewValley.Locations/VolcanoDungeon.cs
##     GenerateLevel (:637-840), ApplySetPieces (:1688-1800),
##     GenerateBlobs (:2013-2038), PlaceGroundTile (:2459-2470),
##     CreateEntrance (:934-969), CreateExit (:971-1008)
##
## The floor is a generated 64x64 map, exactly like vanilla: the layout
## texture (`VolcanoLayouts/Layouts`, 640x640 = 10x10 cells of 64x64) is
## sampled into colours, yellow set pieces are replaced by real map pieces,
## lava becomes blob tiles and the entrance/exit stairs are carved out.
##
## Presentation-only: sim/volcano owns the rules and this module never
## mutates a sim floor. It does mutate the decoded layout while stamping set
## pieces (vanilla does the same: ApplySetPieces writes pixel colours and
## collects switches/gates/chests before GenerateEntities runs).
##
## PS3 budget: one map sheet (Maps/Mines/volcano_dungeon) at a map slot,
## the same 64x64 map draw path as the mine. A floor is one 64x64 Back layer
## plus Buildings/Front overlays; drawTileLayer culls to the viewport, so a
## 1080p frame emits roughly a thousand map quads. Objects and chests reuse
## the springobjects atlas.

import std/[options, os, sets, strutils, tables]
import bones_rhi
import ../content/[map, monster_data, volcano_data]
import ../sim/[model, monster, monster_sprite, projectiles_player, rng, volcano]
import ./[scene, slots, texture]

const VolcanoCell* = 64

type
  VolcanoTileGrid* = object
    ## The intermediate 64x64 tile grid built before it becomes a GameMap.
    back*, buildings*, front*, alwaysFront*: seq[int32]
    backProps*, buildingsProps*, frontProps*: Table[int, Table[string, string]]

  VolcanoMapInfo* = object
    ## Everything ApplySetPieces collected, plus the stamped tile grid.
    grid*: VolcanoTileGrid
    chestTiles*: seq[VolcanoPoint]
    gateTiles*: seq[tuple[index: int, point: VolcanoPoint]]
    switchTiles*: seq[tuple[index: int, point: VolcanoPoint]]
    startTile*, endTile*: Option[VolcanoPoint]

  VolcanoMapWarp* = object
    sourceX*, sourceY*: int
    targetName*: string
    targetX*, targetY*: int

# ---------------------------------------------------------------------------
# Layout texture
# ---------------------------------------------------------------------------

proc volcanoLayoutCell*(textureWidth, textureHeight, layoutIndex: int):
    tuple[x, y: int] =
  ## GenerateLevel (:677-679): num = texture.Width / 64;
  ## source_x = layout % num * 64; source_y = layout / num * 64.
  doAssert textureWidth > 0 and textureWidth mod VolcanoCell == 0
  doAssert textureHeight > 0 and textureHeight mod VolcanoCell == 0
  let columns = textureWidth div VolcanoCell
  let rows = textureHeight div VolcanoCell
  doAssert layoutIndex >= 0 and layoutIndex < columns * rows
  ((layoutIndex mod columns) * VolcanoCell, (layoutIndex div columns) * VolcanoCell)

proc decodeVolcanoLayout*(texture: Texture, layoutIndex: int,
                          flipX = false): VolcanoLayout =
  ## Samples one 64x64 cell and runs sim.decodeLayout on it. ApplyPixels
  ## (:685) flips the cell horizontally before ApplyToColor reads it, so a
  ## flipped floor is decoded from mirrored pixels, not mirrored markers.
  doAssert texture.width > 0 and texture.height > 0
  let cell = volcanoLayoutCell(texture.width, texture.height, layoutIndex)
  var colors = newSeq[Rgb](VolcanoCell * VolcanoCell)
  for y in 0 ..< VolcanoCell:
    for x in 0 ..< VolcanoCell:
      let sourceX = if flipX: cell.x + (VolcanoCell - 1 - x) else: cell.x + x
      var r, g, b, a: uint8
      texture.sampleRgba(sourceX, cell.y + y, r, g, b, a)
      colors[y * VolcanoCell + x] = (r: int(r), g: int(g), b: int(b))
  decodeLayout(VolcanoCell, VolcanoCell, colors)

# ---------------------------------------------------------------------------
# Set-piece stamping (ApplySetPieces, :1688-1800)
# ---------------------------------------------------------------------------

proc pieceSizeForArea(area: VolcanoRect): int =
  ## ApplySetPieces (:1690-1706).
  if area.w >= 32: 32
  elif area.w >= 16: 16
  elif area.w >= 8: 8
  elif area.w >= 4: 4
  else: 3

proc newVolcanoGrid*(): VolcanoTileGrid =
  result.back = newSeq[int32](VolcanoCell * VolcanoCell)
  result.buildings = newSeq[int32](VolcanoCell * VolcanoCell)
  result.front = newSeq[int32](VolcanoCell * VolcanoCell)
  result.alwaysFront = newSeq[int32](VolcanoCell * VolcanoCell)

proc copyLayer(source: MapLayer, dest: var seq[int32],
               destProps: var Table[int, Table[string, string]],
               sourceX, sourceY, width, height, destX, destY: int) =
  ## ApplyMapOverride for one layer restricted to a source rectangle.
  for y in 0 ..< height:
    for x in 0 ..< width:
      let sx = sourceX + x
      let sy = sourceY + y
      if sx < 0 or sy < 0 or sx >= source.width or sy >= source.height:
        continue
      let dx = destX + x
      let dy = destY + y
      if dx < 0 or dy < 0 or dx >= VolcanoCell or dy >= VolcanoCell:
        continue
      let sourceIndex = sy * source.width + sx
      let code = source.tiles[sourceIndex]
      if code != EmptyTileCode:
        dest[dy * VolcanoCell + dx] = code
      if source.tileProperties.hasKey(sourceIndex):
        destProps[dy * VolcanoCell + dx] = source.tileProperties[sourceIndex]

proc stampSetPiece*(assetRoot: string, layout: var VolcanoLayout,
                    info: var VolcanoMapInfo, area: VolcanoRect,
                    areaIndex: int, rng: var CompatRandom,
                    sheetProperties: var seq[Table[string, string]]): bool =
  ## One ApplySetPieces iteration. Returns false when the piece map is not
  ## staged (the caller then leaves the yellow square as plain floor).
  let size = pieceSizeForArea(area)
  let path = assetRoot / "maps" / "Mines" / ("Volcano_SetPieces_" & $size & ".json")
  if not fileExists(path):
    return false
  let piece = loadMap(path)
  if piece.layers.len == 0:
    return false
  # Merge the piece sheet's tile-index properties so stamped tiles keep their
  # Water/Action/etc. The image is the same dungeon sheet.
  if piece.tileSheets.len > 0:
    for tileIndex, props in piece.tileSheets[0].tileProperties:
      if props.len > 0:
        var merged: Table[string, string] = sheetProperties[tileIndex]
        for key, value in props:
          merged[key] = value
        sheetProperties[tileIndex] = merged
  let columns = piece.layers[0].width div size
  let rows = piece.layers[0].height div size
  let pickX = int(rng.nextInt(0, int32(max(1, columns))))
  let pickY = int(rng.nextInt(0, int32(max(1, rows))))
  let sourceX = pickX * size
  let sourceY = pickY * size

  template stamp(layerId: string, dest: untyped, destProps: untyped) =
    let layerIndex = piece.findLayer(layerId)
    if layerIndex >= 0:
      copyLayer(piece.layers[layerIndex], dest, destProps,
                sourceX, sourceY, size, size, area.x, area.y)
  stamp("Back", info.grid.back, info.grid.backProps)
  stamp("Buildings", info.grid.buildings, info.grid.buildingsProps)
  stamp("Front", info.grid.front, info.grid.frontProps)
  stamp("AlwaysFront", info.grid.alwaysFront, info.grid.backProps)

  # Paths markers (:1715-1789). Read the same source rectangle, one extra row
  # like the vanilla loop bounds.
  let pathsIndex = piece.findLayer("Paths")
  if pathsIndex >= 0:
    let paths = piece.layers[pathsIndex]
    for j in 0 ..< size:
      for k in 0 .. size:
        let sx = sourceX + j
        let sy = sourceY + k
        if sx >= paths.width or sy >= paths.height:
          continue
        let tile = decodeTile(paths.tiles[sy * paths.width + sx])
        if not tile.present:
          continue
        let tileIndex = tile.index
        let destX = area.x + j
        let destY = area.y + k
        if destX >= VolcanoCell or destY >= VolcanoCell:
          continue
        if tileIndex >= volcanoTileIndex(10, 14) and
           tileIndex <= volcanoTileIndex(15, 14):
          var gateIndex = tileIndex - volcanoTileIndex(10, 14)
          if gateIndex > 0:
            gateIndex += areaIndex * 10
          var chance = 1.0
          if paths.tileProperties.hasKey(sy * paths.width + sx) and
             paths.tileProperties[sy * paths.width + sx].hasKey("Chance"):
            try:
              chance = parseFloat(
                paths.tileProperties[sy * paths.width + sx]["Chance"])
            except ValueError:
              chance = 1.0
          if rng.nextDouble() < chance:
            info.gateTiles.add (index: gateIndex, point: (x: destX, y: destY))
        elif tileIndex >= volcanoTileIndex(10, 15) and
             tileIndex <= volcanoTileIndex(15, 15):
          var switchIndex = tileIndex - volcanoTileIndex(10, 15)
          if switchIndex > 0:
            switchIndex += areaIndex * 10
          layout.switchPositions.add (x: destX, y: destY)
          info.switchTiles.add (index: switchIndex, point: (x: destX, y: destY))
        elif tileIndex == volcanoTileIndex(10, 20):
          layout.monsterSpawnPoints.add (x: destX, y: destY)
        elif tileIndex == volcanoTileIndex(11, 20):
          layout.pixels[destY * layout.width + destX] = vpLava
        elif tileIndex == volcanoTileIndex(12, 20):
          info.chestTiles.add (x: destX, y: destY)
        elif tileIndex == volcanoTileIndex(13, 20):
          info.grid.buildings[destY * VolcanoCell + destX] =
            encodeTile(0, volcanoTileIndex(0, 0))
        elif tileIndex == volcanoTileIndex(14, 20) and rng.nextBool():
          discard  # barrel: the sim floor's container list covers it
        elif tileIndex == volcanoTileIndex(15, 20) and rng.nextBool():
          discard  # loose item
        elif tileIndex == volcanoTileIndex(10, 21):
          layout.spikerSpawnPoints.add (x: destX, y: destY)
  true

# ---------------------------------------------------------------------------
# 64x64 map assembly
# ---------------------------------------------------------------------------

proc overlayMap*(info: var VolcanoMapInfo, overlay: GameMap,
                destX, destY: int,
                sheetProperties: var seq[Table[string, string]]) =
  ## ApplyMapOverride("Mines\\Volcano_Well"/"Volcano_DwarfShop", null,
  ## Rectangle(...)) (:376-390, :588).
  for sheet in overlay.tileSheets:
    for tileIndex, props in sheet.tileProperties:
      if props.len > 0:
        var merged: Table[string, string] = sheetProperties[tileIndex]
        for key, value in props:
          merged[key] = value
        sheetProperties[tileIndex] = merged
  for layer in overlay.layers:
    case layer.id
    of "Back":
      copyLayer(layer, info.grid.back, info.grid.backProps,
                0, 0, layer.width, layer.height, destX, destY)
    of "Buildings":
      copyLayer(layer, info.grid.buildings, info.grid.buildingsProps,
                0, 0, layer.width, layer.height, destX, destY)
    of "Front":
      copyLayer(layer, info.grid.front, info.grid.frontProps,
                0, 0, layer.width, layer.height, destX, destY)
    else: discard

proc setTile(grid: var VolcanoTileGrid, layer, x, y, tileIndex: int) =
  ## layer: 0 Back, 1 Buildings, 2 Front, 3 AlwaysFront.
  if x < 0 or y < 0 or x >= VolcanoCell or y >= VolcanoCell:
    return
  let index = y * VolcanoCell + x
  case layer
  of 0: grid.back[index] = encodeTile(0, tileIndex)
  of 1: grid.buildings[index] = encodeTile(0, tileIndex)
  of 2: grid.front[index] = encodeTile(0, tileIndex)
  else: grid.alwaysFront[index] = encodeTile(0, tileIndex)

proc clearTile(grid: var VolcanoTileGrid, x, y: int) =
  if x < 0 or y < 0 or x >= VolcanoCell or y >= VolcanoCell:
    return
  let index = y * VolcanoCell + x
  grid.back[index] = EmptyTileCode
  grid.buildings[index] = EmptyTileCode
  grid.front[index] = EmptyTileCode
  grid.alwaysFront[index] = EmptyTileCode

proc carveEntrance(info: var VolcanoMapInfo, point: VolcanoPoint) =
  ## CreateEntrance (:934-969).
  for i in -1 .. 1:
    for j in 0 .. 3:
      info.grid.clearTile(point.x + i, point.y + j)  # all layers
  info.grid.setTile(0, point.x, point.y, volcanoTileIndex(14, 17))
  info.grid.setTile(0, point.x, point.y + 1, volcanoTileIndex(14, 18))
  info.grid.setTile(2, point.x, point.y + 2, volcanoTileIndex(14, 19))
  for j in 0 .. 2:
    info.grid.setTile(1, point.x - 1, point.y + j, volcanoTileIndex(13, 17 + j))
    info.grid.setTile(1, point.x + 1, point.y + j, volcanoTileIndex(15, 17 + j))
  for i in -1 .. 1:
    info.grid.setTile(1, point.x + i, point.y + 3, volcanoTileIndex(12, 4))

proc carveExit(info: var VolcanoMapInfo, point: VolcanoPoint) =
  ## CreateExit (:971-1008) with draw_stairs = true.
  for i in -1 .. 1:
    for j in -4 .. 0:
      info.grid.clearTile(point.x + i, point.y + j)  # all layers
  for j in 0 .. 3:
    info.grid.setTile(1, point.x - 1, point.y - j, volcanoTileIndex(9, 19 - j))
    info.grid.setTile(1, point.x + 1, point.y - j, volcanoTileIndex(11, 19 - j))
    info.grid.setTile(0, point.x, point.y - j, volcanoTileIndex(12, 19 - j))
  info.grid.setTile(1, point.x, point.y - 3, volcanoTileIndex(10, 16))
  for i in -1 .. 1:
    info.grid.setTile(1, point.x + i, point.y - 4, volcanoTileIndex(12, 4))

proc addWarp(warps: var seq[VolcanoMapWarp], sourceX, sourceY: int,
             targetName: string, targetX, targetY: int) =
  warps.add VolcanoMapWarp(sourceX: sourceX, sourceY: sourceY,
                           targetName: targetName,
                           targetX: targetX, targetY: targetY)

proc buildVolcanoMap*(templateMap: GameMap, layout: VolcanoLayout,
                      info: var VolcanoMapInfo, level: int,
                      warpsOut: var seq[VolcanoMapWarp]): GameMap =
  ## Turns the stamped grid into the 64x64 GameMap the rest of the port reads.
  ## The template supplies the dungeon tilesheet (16x36); the layout supplies
  ## every tile, so the template's 16x16 geometry is deliberately discarded.
  result.width = VolcanoCell
  result.height = VolcanoCell
  result.tileWidth = 64
  result.tileHeight = 64
  result.name = "VolcanoDungeon" & $level
  result.properties = templateMap.properties
  result.tileSheets = templateMap.tileSheets
  result.doors = initHashSet[(int, int)]()
  for id in ["Back", "Buildings", "Front", "AlwaysFront"]:
    var layer = MapLayer(id: id, width: VolcanoCell, height: VolcanoCell,
                         properties: initTable[string, string]())
    layer.tiles = newSeq[int32](VolcanoCell * VolcanoCell)
    result.layerIndex[id] = result.layers.len
    result.layers.add layer

  # PlaceGroundTile (:2459-2470) runs for every tile first, then the stamped
  # grid (set pieces, well, dwarf shop) wins where it has a tile.
  var groundRng = initCompatRandom(int32(level * 7919 + 13))
  for y in 0 ..< VolcanoCell:
    for x in 0 ..< VolcanoCell:
      let kind = layout.pixelKindAt(x, y)
      let index = y * VolcanoCell + x
      if kind == vpWall or kind == vpOther:
        # GenerateWalls(Black, 0, 4, 4, 4, ...): a full-height wall uses
        # GetTileIndex(source_x + variants*3, source_y) = (12, 4) (:2160).
        result.layers[result.layerIndex["Buildings"]].tiles[index] =
          encodeTile(0, volcanoTileIndex(12, 4))
        result.layers[result.layerIndex["Back"]].tiles[index] =
          encodeTile(0, volcanoTileIndex(1, 0))
      else:
        let ground =
          if groundRng.nextDouble() < 0.3:
            volcanoTileIndex(1 + int(groundRng.nextInt(0, 3)),
                             int(groundRng.nextInt(0, 2)))
          else:
            volcanoTileIndex(1, 0)
        result.layers[result.layerIndex["Back"]].tiles[index] =
          encodeTile(0, ground)

  template mergeLayer(id: string, source: seq[int32]) =
    let layerIndex = result.layerIndex[id]
    for i in 0 ..< source.len:
      if source[i] != EmptyTileCode:
        result.layers[layerIndex].tiles[i] = source[i]
  mergeLayer("Back", info.grid.back)
  mergeLayer("Buildings", info.grid.buildings)
  mergeLayer("Front", info.grid.front)
  mergeLayer("AlwaysFront", info.grid.alwaysFront)
  for index, props in info.grid.backProps:
    result.layers[result.layerIndex["Back"]].tileProperties[index] = props
  for index, props in info.grid.buildingsProps:
    result.layers[result.layerIndex["Buildings"]].tileProperties[index] = props
  for index, props in info.grid.frontProps:
    result.layers[result.layerIndex["Front"]].tileProperties[index] = props

  # Lava: GenerateBlobs(Color.Blue, 0, 16, fill_center: true, is_lava_pool)
  # writes the blob onto Buildings (:744-758). The water bit lives on the
  # Buildings tile so collision blocks it (sim/collision.isTilePassable)
  # without the watering can's Back "Water" refill check firing.
  for y in 0 ..< VolcanoCell:
    for x in 0 ..< VolcanoCell:
      if layout.pixelKindAt(x, y) != vpLava:
        continue
      let mask = layout.lavaNeighborMask(x, y)
      let blob = LavaBlobLookup[mask]
      let index = y * VolcanoCell + x
      if blob.x >= 0:
        result.layers[result.layerIndex["Buildings"]].tiles[index] =
          encodeTile(0, volcanoTileIndex(blob.x, 16 + blob.y))
      result.layers[result.layerIndex["Buildings"]].tileProperties[index] =
        {"Water": "T"}.toTable

  # Entrance/exit stairs and warps (:699-735).
  if info.startTile.isSome:
    let start = info.startTile.get
    info.carveEntrance(start)
    let targetName =
      if level == 0: "IslandNorth"
      else: volcanoLevelName(level - 1)
    let targetX = if level == 0: 40 else: start.x - start.x
    let targetY = if level == 0: 24 else: 0
    warpsOut.addWarp(start.x, start.y + 2, targetName, targetX, targetY)
  if info.endTile.isSome:
    let endpoint = info.endTile.get
    info.carveExit(endpoint)
    let targetName =
      if level == VolcanoCalderaLevel: "Caldera"
      else: volcanoLevelName(level + 1)
    let targetX = if level == VolcanoCalderaLevel: 21 else: endpoint.x - endpoint.x
    let targetY = if level == VolcanoCalderaLevel: 39 else: 1
    warpsOut.addWarp(endpoint.x, endpoint.y - 2, targetName, targetX, targetY)

  # Level 0 also has the fixed exit to the Caldera at (40,48) (:795-800).
  if level == 0:
    warpsOut.addWarp(40, 48, "Caldera", 11, 36)

  var warpText = ""
  for warp in warpsOut:
    warpText.add $warp.sourceX & " " & $warp.sourceY & " " &
      warp.targetName & " " & $warp.targetX & " " & $warp.targetY & " "
  result.properties["Warp"] = warpText.strip

# ---------------------------------------------------------------------------
# Scene
# ---------------------------------------------------------------------------

proc volcanoCamera(map: GameMap, farmer: FarmerState,
                   viewportWidth, viewportHeight: int): tuple[x, y: int] =
  ## Same clamp as scene.cameraTarget, centred on the farmer tile.
  let mapWidth = map.width * map.tileWidth
  let mapHeight = map.height * map.tileHeight
  let centreX = int(farmer.positionX) + 32
  let centreY = int(farmer.positionY) + 32
  if mapWidth <= viewportWidth:
    result.x = (mapWidth - viewportWidth) div 2
  else:
    result.x = clamp(centreX - viewportWidth div 2, 0, mapWidth - viewportWidth)
  if mapHeight <= viewportHeight:
    result.y = (mapHeight - viewportHeight) div 2
  else:
    result.y = clamp(centreY - viewportHeight div 2, 0, mapHeight - viewportHeight)

proc volcanoMonsterTint(kind: VolcanoMonsterKind): uint32 =
  case kind
  of vmBat: 0xC07040A0'u32
  of vmDuggy: 0xC0C08020'u32
  of vmRockCrab: 0xC0808080'u32
  of vmLavaLurk: 0xC0E06020'u32
  of vmHotHead: 0xC0E0A020'u32
  of vmTigerSlime: 0xC0E0C040'u32
  of vmSpiker: 0xC0A0A0C0'u32
  of vmDwarvishSentry: 0xC0C0C0E0'u32

proc volcanoMonsterFrameHeight*(kind: VolcanoMonsterKind): int =
  ## Per-class AnimatedSprite.SpriteHeight from the decompilation:
  ##   LavaLurk.cs:75-76 16, MetalHead.cs:28 16 (Hot Head),
  ##   Spiker.cs:29-30 16, DwarvishSentry.cs:24 16,
  ##   GreenSlime.cs:302 24 (Tiger Slime), RockCrab.cs:78 24.
  ## Bat and Duggy keep the AnimatedSprite 24 px default.
  case kind
  of vmLavaLurk, vmHotHead, vmSpiker, vmDwarvishSentry: 16
  else: 24

proc volcanoMonsterFrameRow*(m: VolcanoMonsterState): int =
  ## Art row for the current state, clamped to the trimmed sheet by
  ## monsterFrameRect. Rows are art data, not gameplay:
  ##   Lava Lurk's 64x32 sheet has the underwater row first and the emerged
  ##   row second; Hot Head.draw (:115-117) adds 80 px (5 rows of 16) while
  ##   angry; Spiker's 32x32 sheet shows its moving pose on row 1.
  case m.kind
  of vmLavaLurk:
    if m.submerged or m.lurkState == vlsDiving: 0 else: 1
  of vmHotHead:
    if m.angry: 5 else: 0
  of vmSpiker:
    if m.spikerMoving: 1 else: 0
  else:
    0

proc drawVolcanoMonster(view: var FarmView, m: VolcanoMonsterState,
                        atlas: MonsterAtlas, animMs: int) =
  ## One monster body from the packed Monsters atlas (slot 7). Falls back to
  ## the tinted marker when the sheet is absent, so a host without the atlas
  ## still shows the monster.
  if not m.dead and m.invincibleMs > 0 and
     not flashVisible(m.invincibleMs, animMs):
    return
  let key = "Characters/Monsters/" & monsterSpriteKey(m.dataName)
  if atlas.sprites.len > 0 and atlas.sprites.hasKey(key):
    let sprite = atlas.sprites[key]
    let frameH = volcanoMonsterFrameHeight(m.kind)
    let columns = max(1, sprite.w div MonsterFrameWidth)
    let column = monsterFrameColumn(animMs) mod columns
    let frame = monsterFrameRect(sprite.x, sprite.y, sprite.h, frameH,
                                 column, volcanoMonsterFrameRow(m))
    let drawH = frameH * 4
    view.addSprite(MonsterSlot,
                   int(m.positionX) - 8 - view.cameraX,
                   int(m.positionY) + 32 - drawH - view.cameraY,
                   MonsterFrameWidth * 4, drawH,
                   frame.x, frame.y, frame.w, frame.h)
  else:
    view.addBlend(int(m.positionX) - view.cameraX,
                  int(m.positionY) - view.cameraY,
                  48, 64, volcanoMonsterTint(m.kind))

proc buildVolcanoScene*(view: var FarmView, map: GameMap, floor: VolcanoFloor,
                        farmer: FarmerState,
                        viewportWidth = 1280, viewportHeight = 720,
                        monsters: seq[VolcanoMonsterState] = @[],
                        monsterAtlas: MonsterAtlas = MonsterAtlas(),
                        projectiles: seq[MonsterProjectile] = @[],
                        playerProjectiles: seq[PlayerProjectile] = @[]) =
  ## Draws the same layer order as VolcanoDungeon: Back, Buildings, Front,
  ## AlwaysFront. Monsters come from the packed Monsters atlas when it is
  ## supplied (tinted markers otherwise); objects and chests stay markers
  ## until their sheets are packed. Reuses the map-slot path of scene.
  view.quads.setLen(0)
  view.viewportWidth = viewportWidth
  view.viewportHeight = viewportHeight
  let camera = volcanoCamera(map, farmer, viewportWidth, viewportHeight)
  view.cameraX = camera.x
  view.cameraY = camera.y

  view.drawTileLayer(map, "Back")
  view.drawTileLayer(map, "Buildings")

  # Objects (stones/ores/barrels) as tinted squares: the volcano node sheet is
  # the dungeon tilesheet, not springobjects, so a sprite index would lie.
  for obj in floor.entities.objects:
    let tint =
      case obj.kind
      of vokStone: 0xE0A08060'u32
      of vokOre: 0xE0E0C040'u32
      of vokBarrel: 0xE0C08040'u32
      of vokPlant: 0xE060C060'u32
      of vokItem: 0xE0FFFFFF'u32
    view.addBlend(obj.x * 64 - view.cameraX, obj.y * 64 - view.cameraY,
                  64, 64, tint)

  for chest in floor.chests:
    view.addBlend(chest.x * 64 - view.cameraX, chest.y * 64 - view.cameraY,
                  64, 64, 0xE0C8A030'u32)

  if monsters.len > 0:
    # Live runtime positions (pixels) once the host is simulating the floor.
    for monster in monsters:
      if monster.dead:
        continue
      view.drawVolcanoMonster(monster, monsterAtlas, monster.animMs)
  else:
    for monster in floor.entities.monsters:
      let state = VolcanoMonsterState(kind: monster.kind,
                                      dataName: volcanoMonsterDataName(
                                        monster.kind),
                                      positionX: float32(monster.x * 64),
                                      positionY: float32(monster.y * 64),
                                      health: 1, maxHealth: 1)
      view.drawVolcanoMonster(state, monsterAtlas, 0)

  # Monster projectiles: same 8x8 tinted placeholder as the mine until
  # TileSheets/Projectiles is staged. Debuff shots violet, plain shots amber.
  for projectile in projectiles:
    let tint =
      if projectile.kind == mpkDebuff: 0xD0C060D0'u32
      else: 0xD0F0C040'u32
    view.addBlend(int(projectile.x) - view.cameraX,
                  int(projectile.y) - view.cameraY, 8, 8, tint)

  # Player slingshot shots: stone grey placeholder, matching the mine.
  for projectile in playerProjectiles:
    view.addBlend(int(projectile.x) - view.cameraX,
                  int(projectile.y) - view.cameraY,
                  PlayerProjectileSize, PlayerProjectileSize, 0xD0C8C0A0'u32)

  view.addBlend(int(farmer.positionX) - view.cameraX,
                int(farmer.positionY) - view.cameraY,
                48, 64, 0x80FFCC00'u32)

  view.drawTileLayer(map, "Front")
  view.drawTileLayer(map, "AlwaysFront")
