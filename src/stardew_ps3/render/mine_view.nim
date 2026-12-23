## Scene construction for a generated mine floor.
##
## The mine uses one map sheet (Maps/Mines/mine) plus Maps/paths, so it rides
## the existing map-slot path of render/scene instead of a new atlas. This
## module turns a MineFloor state into the same submission-ordered SceneQuad
## list the Farm path produces, which keeps the PS3 runtime and the host PPM
## preview comparable.
##
## Presentation-only: sim/mines owns the rules; this file never mutates state.
##
## Real Maps/Mines layouts carry three layers (Back, Buildings, Front) and one
## tilesheet. drawTileLayer culls to the viewport, so even the largest dumped
## layout (90x65, 10348 non-empty tiles) emits roughly a thousand map quads per
## frame instead of the whole map; objects, containers and the 30-monster cap
## add the rest. Texture slots used on a floor: 0/1 (farmer, map sheet),
## 7 (monsters), 8 (objects), 9 (cursors), 11 (font).

import std/[options, strutils, tables]
import bones_rhi
import ../content/[map, monster_data]
import ../sim/[mines, model, monster, monster_sprite, projectiles_player]
import ../ui/ui_scale
import ./[font, scene, slots]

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
  of mkDustSpirit: 0x80A0A0A0'u32
  of mkSkeleton: 0x80D0D0C0'u32
  of mkGhost: 0x80C0E0E0'u32
  of mkMetalHead: 0x809090A0'u32
  of mkShadowBrute: 0x80402040'u32
  of mkShadowShaman: 0x80603060'u32
  of mkLavaCrab: 0x80C05020'u32
  of mkSquidKid: 0x80C04060'u32
  of mkLeaper: 0x80704040'u32

proc buildMineScene*(view: var FarmView, map: GameMap, floor: MineFloor,
                     farmer: FarmerState,
                     monsters: seq[MonsterState] = @[],
                     monsterAtlas: MonsterAtlas = MonsterAtlas(),
                     viewportWidth = 1280, viewportHeight = 720,
                     projectiles: seq[MonsterProjectile] = @[],
                     playerProjectiles: seq[PlayerProjectile] = @[]) =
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

  # Containers (barrels/chests) come from the Objects atlas, exactly like the
  # mine's stones and ores (BreakableContainer is a big craftable Object).
  for container in floor.containers:
    if container.opened:
      continue
    let source = objectSourceRect(container.itemId)
    if source.isNone:
      continue
    let rect = source.get
    view.addSprite(ObjectsSlot,
                   container.x * 64 - view.cameraX,
                   container.y * 64 - view.cameraY,
                   64, 64, rect.x, rect.y, rect.w, rect.h)

  # Monster bodies from the packed monsters atlas (slot 7 while the mine floor
  # is live). Hidden duggies draw nothing (IsInvisible); a sheet cell missing
  # from the atlas falls back to the debug silhouette so the mine still shows
  # the monster.
  for monster in monsters:
    if monster.hidden:
      continue
    let alpha = deathAlpha(monster.deathMs)
    if monster.invincibleMs > 0 and
       not flashVisible(monster.invincibleMs, monster.animMs):
      continue
    let key = "Characters/Monsters/" & monsterSpriteKey(monster.dataName)
    if monsterAtlas.sprites.len > 0 and monsterAtlas.sprites.hasKey(key):
      let sprite = monsterAtlas.sprites[key]
      let frame = monsterFrame(sprite.x, sprite.y, sprite.h, monster.kind,
                               monster.animState, monster.animMs)
      let frameH = monsterFrameHeight(monster.kind)
      let drawH = frameH * 4
      view.addSprite(MonsterSlot,
                     int(monster.positionX) - 8 - view.cameraX,
                     int(monster.positionY) + 32 - drawH - view.cameraY,
                     MonsterFrameWidth * 4, drawH,
                     frame.x, frame.y, frame.w, frame.h,
                     alpha = alpha)
    else:
      view.addBlend(int(monster.positionX) - view.cameraX,
                    int(monster.positionY) - view.cameraY,
                    48, 64, monsterTint(monster.kind))

  # Monster projectiles: an 8x8 tinted square until a projectile sheet is
  # packed (Projectile.projectileSheet is not staged). Debuff shots are violet,
  # plain shots amber.
  for projectile in projectiles:
    let tint =
      if projectile.kind == mpkDebuff: 0xD0C060D0'u32
      else: 0xD0F0C040'u32
    view.addBlend(int(projectile.x) - view.cameraX,
                  int(projectile.y) - view.cameraY, 8, 8, tint)

  # Player projectiles: same 8x8 placeholder until TileSheets/Projectiles is
  # packed. Slingshot shots are stone grey, Magic Quiver arrows cyan and Ice
  # Orb orbs pale blue.
  for projectile in playerProjectiles:
    let tint =
      case projectile.kind
      of ppkSlingshot: 0xD0C8C0A0'u32
      of ppkMagicQuiver: 0xD040E0E0'u32
      of ppkIceOrb: 0xD0A0D0FF'u32
    view.addBlend(int(projectile.x) - view.cameraX,
                  int(projectile.y) - view.cameraY,
                  PlayerProjectileSize, PlayerProjectileSize, tint)

  # Farmer marker: the full farmer atlas draw lives in the host scene path;
  # the mine preview only needs to show where the player stands.
  view.addBlend(int(farmer.positionX) - view.cameraX,
                int(farmer.positionY) - view.cameraY,
                48, 64, 0x80FFCC00'u32)

  view.drawTileLayer(map, "Front")

proc drawMineElevator*(commands: ptr RhiCmd, count, maxCommands: cint,
                       state: MineState, screenWidth, screenHeight: int): cint =
  ## MineElevatorMenu (StardewValley.Menus/MineElevatorMenu.cs): a small panel
  ## listing floor 0 and every unlocked 5-level floor, with the highlighted row
  ## inverted. Five columns like the vanilla grid, one linear cursor order.
  let floors = elevatorFloors(state.lowestLevelReached)
  const columns = 5
  let rows = max(1, (floors.len + columns - 1) div columns)
  let panelW = uiPx(420)
  let panelH = uiPx(96 + rows * 44)
  let px = (screenWidth - panelW) div 2
  let py = (screenHeight - panelH) div 2
  result = count
  result = cint(uiBlend(commands, int(result), int(maxCommands), int32(px),
                        int32(py), int32(panelW), int32(panelH),
                        0xE0201810'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), int32(px),
                       int32(py), int32(panelW), int32(uiPx(4)),
                       0xFFC8A060'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), int32(px),
                       int32(py + panelH - uiPx(4)), int32(panelW),
                       int32(uiPx(4)), 0xFFC8A060'u32))
  discard beginText(fontSprite)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    cint(px + uiPx(24)), cint(py + uiPx(16)), "Mine Elevator",
                    cint(vanillaScale(fontSprite, 2)), 0xFFFFE0A0'u32)
  let cellW = uiPx(72)
  let cellH = uiPx(34)
  for i, floor in floors:
    let col = i mod columns
    let row = i div columns
    let x = px + uiPx(24) + col * cellW
    let y = py + uiPx(64) + row * uiPx(44)
    if i == state.elevatorCursor:
      result = cint(uiFill(commands, int(result), int(maxCommands),
                           int32(x - uiPx(6)), int32(y - uiPx(4)),
                           int32(cellW - uiPx(8)), int32(cellH),
                           0xFFC8A060'u32))
    let label = if floor == 0: "Lobby" else: $floor
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(x), cint(y), label, cint(vanillaScale(fontSmall, 2)),
                      if i == state.elevatorCursor: 0xFF201810'u32
                      else: 0xFFFFFFFF'u32)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    cint(px + uiPx(24)), cint(py + panelH - uiPx(34)),
                    "Up/Down choose   Cross ride   Circle close",
                    cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)

const MineDarkTint* = 0xC0101018'u32
  ## Dark-area lighting colour (MineShaft.cs:721-726: black ambient fog in
  ## area 0, dim khaki elsewhere).

proc addMineDarkness*(view: var FarmView, farmerWorldX, farmerWorldY: int,
                      radius = 160) =
  ## Dark mine levels (MineShaft.cs:718-727) dim everything but a square
  ## around the farmer. The renderer has no light mask, so this paints four
  ## opaque bands around the lit square instead of a radial light; torches and
  ## glow rings would widen `radius`.
  let cx = farmerWorldX - view.cameraX
  let cy = farmerWorldY - view.cameraY
  let left = max(0, cx - radius)
  let top = max(0, cy - radius)
  let right = min(view.viewportWidth, cx + radius)
  let bottom = min(view.viewportHeight, cy + radius)
  if top > 0:
    view.addBlend(0, 0, view.viewportWidth, top, MineDarkTint)
  if bottom < view.viewportHeight:
    view.addBlend(0, bottom, view.viewportWidth,
                  view.viewportHeight - bottom, MineDarkTint)
  if left > 0:
    view.addBlend(0, top, left, bottom - top, MineDarkTint)
  if right < view.viewportWidth:
    view.addBlend(right, top, view.viewportWidth - right, bottom - top,
                  MineDarkTint)
