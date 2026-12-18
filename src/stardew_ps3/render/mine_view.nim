## Scene construction for a generated mine floor.
##
## The mine uses one map sheet (Maps/Mines/mine) plus Maps/paths, so it rides
## the existing map-slot path of render/scene instead of a new atlas. This
## module turns a MineFloor state into the same submission-ordered SceneQuad
## list the Farm path produces, which keeps the PS3 runtime and the host PPM
## preview comparable.
##
## Presentation-only: sim/mines owns the rules; this file never mutates state.

import std/[options, strutils]
import ../content/map
import ../sim/[mines, model, monster]
import ./[scene, slots]

proc mineCamera(map: GameMap, farmer: FarmerState,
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

proc monsterTint(kind: MonsterKind): uint32 =
  ## Debug silhouette until a packed monster atlas is staged. Colours are only
  ## an on-screen discriminator, never gameplay state.
  case kind
  of mkGreenSlime: 0x8040C040'u32
  of mkBat: 0x807040A0'u32
  of mkDuggy: 0x80C08020'u32
  of mkBug: 0x80A06020'u32
  of mkGrub: 0x80E0E060'u32
  of mkFly: 0x80808040'u32
  of mkRockCrab: 0x80808080'u32
  of mkRockGolem: 0x80606060'u32
  of mkBlueSquid: 0x804060C0'u32

proc buildMineScene*(view: var FarmView, map: GameMap, floor: MineFloor,
                     farmer: FarmerState,
                     monsters: seq[MonsterState] = @[],
                     viewportWidth = 1280, viewportHeight = 720) =
  ## Builds the quad list for one floor: map layers in vanilla draw order,
  ## then generated stones/ores, the ladder marker, and a farmer marker.
  view.quads.setLen(0)
  view.viewportWidth = viewportWidth
  view.viewportHeight = viewportHeight
  let camera = mineCamera(map, farmer, viewportWidth, viewportHeight)
  view.cameraX = camera.x
  view.cameraY = camera.y

  view.drawTileLayer(map, "Back")
  view.drawTileLayer(map, "Buildings")

  # Generated stones/ores use the springobjects atlas (ObjectsSlot 8), the
  # same sheet the Farm uses for map objects (MineShaft.cs:1435-1453).
  for obj in floor.objects:
    let source = objectSourceRect(obj.itemId)
    if source.isNone:
      continue
    let rect = source.get
    view.addSprite(ObjectsSlot,
                   obj.x * 64 - view.cameraX, obj.y * 64 - view.cameraY,
                   64, 64, rect.x, rect.y, rect.w, rect.h)

  # Ladder (173) / shaft (174) marker: the layout map usually carries the
  # Buildings tile already; only draw the generated one when it does not.
  if floor.ladder.isSome:
    let ladder = floor.ladder.get
    var mineSheet = -1
    for i, sheet in map.tileSheets:
      if sheet.image.contains("Mines"):
        mineSheet = i
        break
    if mineSheet < 0 and map.tileSheets.len > 0:
      mineSheet = 0
    if not map.tileAt("Buildings", ladder.x, ladder.y).present and
       mineSheet >= 0 and mineSheet < view.mapSlots.len and
       view.mapSlots[mineSheet] >= 0:
      let sheet = map.tileSheets[mineSheet]
      let index = (if floor.ladderKind == lkShaft: 174 else: 173)
      let srcX = (index mod sheet.sheetWidth) * sheet.tileWidth
      let srcY = (index div sheet.sheetWidth) * sheet.tileHeight
      view.addSprite(view.mapSlots[mineSheet],
                     ladder.x * 64 - view.cameraX,
                     ladder.y * 64 - view.cameraY,
                     64, 64, srcX, srcY, sheet.tileWidth, sheet.tileHeight)

  # Monster bodies. The real sprites live in Characters/Monsters/<name>.xnb,
  # one texture per monster; they need to be packed into one atlas before
  # they can occupy slot 7. Until then this is an explicit debug silhouette
  # (hidden duggies draw nothing, matching IsInvisible).
  for monster in monsters:
    if monster.hidden or monster.health <= 0:
      continue
    view.addBlend(int(monster.positionX) - view.cameraX,
                  int(monster.positionY) - view.cameraY,
                  48, 64, monsterTint(monster.kind))

  # Farmer marker: the full farmer atlas draw lives in the host scene path;
  # the mine preview only needs to show where the player stands.
  view.addBlend(int(farmer.positionX) - view.cameraX,
                int(farmer.positionY) - view.cameraY,
                48, 64, 0x80FFCC00'u32)

  view.drawTileLayer(map, "Front")
