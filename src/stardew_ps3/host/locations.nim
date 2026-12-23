## Host location/warp layer extracted from ps3_main (etapa 4).
##
## Owns the presentation-side location state (current map, seasonal view,
## fade, pending warp, warp arming, footstep distance and touch sentinel) and
## the exact transition order vanilla uses: fade to black, swap the map and
## texture bank, then fade back in. The simulation stays untouched: the world
## owns the farmer and the map collision, this module only swaps `world.map`,
## the spawn point and the renderer view.
##
## Everything here is host code. It may import render/scene; the platform
## log/pump callbacks come from host/services so this file never imports the
## PS3 ABI. Sim modules never import this file.

import std/[options, os, sets, strutils, tables]
import ../content/[locations_data, map, mine_data, warps]
from ../content/data import objectById
# LocationKind and its table are part of this module's public surface.
export locations_data
import ../render/scene
import ../render/texture
import ../render/volcano_view
import ../sim/[buffs, calendar, collision, combat, equipment, farmer_stats,
               items, mines, model, monster, monster_data, projectiles_player,
               quarry, raccoon,
               resources, rng, skills, skull_cavern, slingshot,
               trinkets_runtime, types, volcano, weapon_data, world]
from ../sim/movement import warpLookahead
import ./services

type
  Sfx* = enum
    sfxNone = 0
    sfxHoe
    sfxWater
    sfxSeeds
    sfxHarvest
    sfxPickup
    sfxCoin
    sfxDoorOpen
    sfxDoorClose
    sfxToolSwap
    sfxSelect
    sfxShip
    sfxBusDoor
    sfxCancel
    sfxGrassStep
    sfxWoodStep
    sfxStoneStep
    sfxFootstep      # Cowboy_Footstep: title button hover
    sfxGunshot       # Cowboy_gunshot: title button pop
    sfxBigSelect     # bigDeSelect: Exit/back
    sfxMouseClick    # mouseClick: logo clicks during the splash
    sfxDuck          # Duck: splash easter egg
    sfxFishSlap      # fishSlap: splash easter egg
    sfxMossCut       # moss_cut: splash easter egg special
    sfxBirds         # SpringBirds: outdoor daytime ambience
    sfxCrickets      # crickets: summer night ambience
    sfxRainSound     # rainsound: outdoor rain ambience
    sfxSandyStep     # sandyStep: Dirt terrain / indoor dust
    sfxThudStep      # thudStep: indoors or a tile with no Type property
    # Wave 9: the rest of the wave8 audio set. Names follow the XACT cue so the
    # generator join and event scripts stay one-to-one (docs/AUDIO.md).
    sfxSnowStep      # snowyStep: winter grass footsteps (FarmerSprite.cs:916)
    sfxWaterSlosh    # waterSlosh: footsteps on water (GameLocation.cs:7600)
    sfxAxe           # axchop: axe on twigs/fences (Object.cs:1185)
    sfxHammer        # hammer: pickaxe on stones (Pickaxe.cs:135)
    sfxThunder       # thunder: big lightning flash (Farm.cs:1619)
    sfxThunderSmall  # thunder_small: small flash (Farm.cs:1613)
    sfxSwordSwipe    # swordswipe (MeleeWeapon.cs:1165)
    sfxDaggerSwipe   # daggerswipe (MeleeWeapon.cs:980)
    sfxClubSwipe     # clubswipe (MeleeWeapon.cs:1071)
    sfxHitEnemy      # hitEnemy: melee landed (Farmer.cs:1048)
    sfxMonsterDead   # monsterdead: generic kill
    sfxSlimeHit      # slimeHit (GreenSlime.cs:398)
    sfxSlimeDead     # slimedead (GreenSlime.cs:403)
    sfxShadowHit     # shadowHit (ShadowBrute.cs:28)
    sfxShadowDie     # shadowDie (ShadowBrute.cs:54)
    sfxSkeletonHit   # skeletonHit (Skeleton.cs:66)
    sfxSkeletonDie   # skeletonDie (Skeleton.cs:107)
    sfxSerpentHit    # serpentHit (Serpent.cs:169)
    sfxSerpentDie    # serpentDie (Serpent.cs:197)
    sfxMagmaHit      # magma_sprite_hit (Bat.cs:347)
    sfxMagmaDie      # magma_sprite_die (Bat.cs:365)
    sfxRockGolemHit  # rockGolemHit (RockGolem.cs:198)
    sfxRockGolemDie  # rockGolemDie (RockGolem.cs:212)
    sfxClubHit       # clubhit (MeleeWeapon.cs:1379)
    sfxDirtyHit      # dirtyHit: soil/tree/object hit (HoeDirt.cs:547)
    sfxCowboyHit     # cowboy_monsterhit
    sfxCowboyDie     # Cowboy_monsterDie
    # Wave 17: animal-tool cues that exist in the XACT bank and had a staged
    # consumer but no Sfx. Appended at the end so every existing ordinal is
    # unchanged.
    sfxMilking       # Milking: milk pail use (MilkPail.cs:46)
    sfxScissors      # scissors: shears use (Shears.cs:51)

  WarpEntry* = object
    sourceX, sourceY*: int
    target*: LocationKind
    targetX, targetY*: int

  LocationHooks* = object
    ## Callbacks back into ps3_main for the pieces that stay presentation/audio
    ## glue there. Set once from sdvInit before the first useLocation.
    setStatus*: proc(message: string)
    playSfx*: proc(sfx: Sfx)
    refreshMusic*: proc()
    presentView*: proc(view: var FarmView)
    ## Upload one texture slot during loadFarmView so the raw RGBA pixels are
    ## released immediately instead of all being held until presentView.
    uploadSlot*: proc(slot: int, tex: var Texture)

proc monsterHitSfx*(dataName: string): Sfx =
  ## The hit cue for a monster, by its Data/Monsters name. Vanilla plays each
  ## monster class's own sound (GreenSlime.cs:398, Skeleton.cs:66,
  ## ShadowBrute.cs:28, Serpent.cs:169, Bat.cs:347, RockGolem.cs:198); the
  ## port has the extracted cue only for those six families, so everything
  ## else keeps the generic melee hit (Farmer.cs:1048).
  let name = dataName.toLowerAscii
  if "slime" in name or "jelly" in name or "sludge" in name: sfxSlimeHit
  elif "skeleton" in name: sfxSkeletonHit
  elif "shadow" in name: sfxShadowHit
  elif "serpent" in name: sfxSerpentHit
  elif "magma" in name: sfxMagmaHit
  elif "golem" in name: sfxRockGolemHit
  else: sfxHitEnemy

proc monsterDeathSfx*(dataName: string): Sfx =
  ## The death cue for a monster, same family split as monsterHitSfx
  ## (GreenSlime.cs:403, Skeleton.cs:107, ShadowBrute.cs:54, Serpent.cs:197,
  ## Bat.cs:365, RockGolem.cs:212). Unknown monsters use "monsterdead".
  let name = dataName.toLowerAscii
  if "slime" in name or "jelly" in name or "sludge" in name: sfxSlimeDead
  elif "skeleton" in name: sfxSkeletonDie
  elif "shadow" in name: sfxShadowDie
  elif "serpent" in name: sfxSerpentDie
  elif "magma" in name: sfxMagmaDie
  elif "golem" in name: sfxRockGolemDie
  else: sfxMonsterDead

const
  FadeStep* = 16

var
  ## Resolved by the host in sdvInit: HEN does not mount /app_home for a
  ## fake-package title, so this becomes the absolute USRDIR/assets path.
  AssetRoot* = "/app_home/assets"
  gLocation* = locationFarm
  gWarps*: array[LocationKind, seq[MapWarp]]
  ## Maps per location, filled by the host from LocationDefs[].mapFile.
  gMaps*: array[LocationKind, GameMap]
  ## LRU stamp per cached map (see releaseInactiveMaps) and its clock.
  gMapCacheUse: array[LocationKind, uint32]
  gMapCacheClock: uint32
  gView*: FarmView
  gError* = ""
  gFade* = 0
  gFadeDirection* = 0
  gPendingWarp*: Option[WarpEntry]
  gWarpArmed* = true
  gStepDistance* = 0.0'f32
  ## Where the next interior exit warp should land. Set when entering a farm
  ## building's interior (Building.cs:1799-1816) and cleared on the following
  ## map switch; -1 means "use the map's own warp target".
  gInteriorDoorX* = -1
  gInteriorDoorY* = -1
  gLastTouchTileX* = -1
  gLastTouchTileY* = -1
  ## Mine progress (lowestLevelReached/permanentMineChanges). The current
  ## floor's generated state lives next to it; the lobby is level 0.
  gMineState* = initMineState()
  gMineFloor*: MineFloor
  gMineFloorActive* = false
  ## Real level map currently loaded (Maps/Mines/<layout>), or the lobby
  ## stand-in when the level has no dump. world.map follows it while a floor is
  ## live so collision and rendering read the same geometry.
  gMineMap*: GameMap
  ## Live monsters for the current mine floor and the farmer's temporary
  ## invulnerability timer (Farmer.cs:7357). Host state, never serialized.
  gMineMonsters*: seq[MonsterState]
  ## Monster projectiles in flight (Shadow Shaman, Skeleton, Squid Kid).
  gMineProjectiles*: seq[MonsterProjectile]
  ## Player-owned projectiles: slingshot shots, Magic Quiver arrows and Ice
  ## Orb orbs. Pure data from sim/projectiles_player.
  gMinePlayerProjectiles*: seq[PlayerProjectile]
  ## Per-tick state of the equipped trinket (timers, rolled stats).
  gTrinketRuntime*: TrinketRuntime
  gTrinketRuntimeKey* = ""
  gMineMonsterRng*: CompatRandom
  gPlayerInvulnerabilityMs* = 0
  ## Volcano Dungeon floor (wave 12). The ten levels are generated maps built
  ## by render/volcano_view; this is the live floor state, never serialized.
  gVolcanoActive* = false
  gVolcanoLevel* = -1
  gVolcanoFloor*: VolcanoFloor
  gVolcanoMap*: GameMap
  gVolcanoLayout*: VolcanoLayout
  ## Per-visit volcano interactions: cooled lava tiles live in the floor state,
  ## these are the broken objects/opened chests so the map does not respawn
  ## them on the next frame.
  gVolcanoBrokenObjects*: HashSet[VolcanoPoint]
  gVolcanoOpenedChests*: HashSet[VolcanoPoint]
  ## Live Volcano monsters and their projectiles (runtime copy of the generated
  ## spawns). Host state, never serialized.
  gVolcanoMonsters*: seq[VolcanoMonsterState]
  gVolcanoMonsterRng*: CompatRandom
  gVolcanoProjectiles*: seq[MonsterProjectile]
  ## Player-owned projectiles on a Volcano floor (slingshot shots). Same pure
  ## data type as the mine's list.
  gVolcanoPlayerProjectiles*: seq[PlayerProjectile]
  ## Caldera.visited (Caldera.cs:39-46): set on entering, consumed by
  ## DayUpdate to queue volcanoShortcutUnlocked for tomorrow.
  gCalderaVisited* = false
  ## Which houseUpgradeLevel the currently loaded FarmHouse map belongs to.
  ## -1 means no FarmHouse map has been chosen yet; used to reload when the
  ## level changes (debug switch) and to apply the level-3 cellar override.
  gLoadedHouseUpgrade* = -1
  ## Forest raccoon map-override state: -1 none, 0 stump, 1 house. The Forest
  ## map is reloaded from disk whenever the state changes (vanilla's
  ## updateMap), so a repaired stump never leaves the old overlay behind.
  gForestRaccoonApplied* = -1
  locationHooks*: LocationHooks

proc locationName*(location: LocationKind): string =
  ## Display name; FarmCave keeps the warp spelling, SeedShop shows Pierre's.
  case location
  of locationSeedShop: "Pierre's"
  else: locationDef(location).name

proc locationFromName*(name: string): Option[LocationKind] =
  locationForName(name)

const
  MapCacheLimit* = 6
    ## Parsed maps kept resident. Two are needed at boot (Farm and the start
    ## location) and a warp normally needs only the destination, so six
    ## covers backtracking without letting a long play session accumulate one
    ## 1-2 MB map per visited location.

proc touchMapCache(location: LocationKind) =
  inc gMapCacheClock
  gMapCacheUse[location] = gMapCacheClock

proc mapFor*(location: LocationKind): GameMap =
  touchMapCache(location)
  gMaps[location]

proc loadedMapCount*(): int =
  ## Number of parsed location maps currently resident.
  for location in LocationKind:
    if gMaps[location].width != 0:
      inc result

proc selectMapEvictions*(loaded: openArray[bool],
                         lastUsed: openArray[uint32],
                         pinned: openArray[bool], limit: int): seq[int] =
  ## Pure LRU selection behind releaseInactiveMaps: indices to evict, least
  ## recently used first, so at most `limit` entries stay resident. Pinned
  ## entries are never chosen, and `lastUsed == 0` marks an entry with no LRU
  ## history (injected outside ensureLocationMap, as host tests do) which is
  ## left alone rather than guessed at.
  var resident = 0
  for i in 0 ..< loaded.len:
    if loaded[i]:
      inc resident
  var evicted = newSeq[bool](loaded.len)
  while resident > limit:
    var victim = -1
    var oldest = high(uint32)
    for i in 0 ..< loaded.len:
      if not loaded[i] or evicted[i] or pinned[i] or lastUsed[i] == 0:
        continue
      if lastUsed[i] <= oldest:
        oldest = lastUsed[i]
        victim = i
    if victim < 0:
      break
    evicted[victim] = true
    result.add victim
    dec resident

proc releaseInactiveMaps*() =
  ## Evict least-recently-used maps beyond MapCacheLimit. The current
  ## location and the Farm are pinned: the live map and world.farmMap read
  ## them directly, and the day pass always runs against the Farm. Everything
  ## else reloads lazily through ensureLocationMap on the next warp, so this
  ## only trades a re-parse for memory.
  var loaded, pinned: array[LocationKind, bool]
  var lastUsed: array[LocationKind, uint32]
  for location in LocationKind:
    loaded[location] = gMaps[location].width != 0
    pinned[location] = location == gLocation or location == locationFarm
    lastUsed[location] = gMapCacheUse[location]
  for index in selectMapEvictions(loaded, lastUsed, pinned, MapCacheLimit):
    let victim = LocationKind(index)
    if victim == locationFarmHouse:
      gLoadedHouseUpgrade = -1
    gMaps[victim] = default(GameMap)
    gWarps[victim] = @[]
    gMapCacheUse[victim] = 0

proc applyMapOverride*(base: var GameMap, overlay: GameMap,
                       offsetX = 0, offsetY = 0) =
  ## Minimal GameLocation.ApplyMapOverride (GameLocation.cs:1684-1834) for the
  ## cases the port needs: paste an overlay map at (offsetX, offsetY) over the
  ## matching layers, replacing non-empty tiles and merging per-tile
  ## properties. Map and layer properties are deliberately left alone (the
  ## cellar overlay carries a Warp property of its own that must not replace
  ## the house's).
  for overlayLayer in overlay.layers:
    if not base.layerIndex.hasKey(overlayLayer.id):
      continue
    let layerIndex = base.layerIndex[overlayLayer.id]
    var layer = base.layers[layerIndex]
    for oy in 0 ..< overlayLayer.height:
      let y = oy + offsetY
      if y < 0 or y >= layer.height:
        continue
      for ox in 0 ..< overlayLayer.width:
        let x = ox + offsetX
        if x < 0 or x >= layer.width:
          continue
        let source = oy * overlayLayer.width + ox
        let target = y * layer.width + x
        if overlayLayer.tiles[source] != EmptyTileCode:
          layer.tiles[target] = overlayLayer.tiles[source]
        if overlayLayer.tileProperties.hasKey(source):
          var properties = layer.tileProperties.mgetOrPut(
            target, initTable[string, string]())
          for key, value in overlayLayer.tileProperties[source]:
            properties[key] = value
          layer.tileProperties[target] = properties
    base.layers[layerIndex] = layer

proc applyCellarOverride(map: var GameMap) =
  ## FarmHouse.AddCellarTiles applies "FarmHouse_Cellar" once the house reaches
  ## upgrade level 3 (FarmHouse.cs:960-968). The overlay adds the stairs tiles
  ## and the TouchAction warps into the Cellar location.
  let path = AssetRoot & "/maps/FarmHouse_Cellar.json"
  if not fileExists(path):
    hostLog("FarmHouse_Cellar override missing: " & path)
    return
  applyMapOverride(map, loadMap(path))
  hostLog("FarmHouse_Cellar override applied")

proc applyForestRaccoonOverride*(world: FarmWorld, inPlace = false) =
  ## Forest.MakeMapModifications (Forest.cs:367-389): with raccoonTreeFallen
  ## and an unrepaired stump apply Forest_RaccoonStump; once stumpFixed apply
  ## Forest_RaccoonHouse. Both pastes are 7x6 at (53,2). The base map is
  ## reloaded first so switching states never stacks two overlays.
  let mail = world.state.farmer.mail.received
  let want =
    if raccoonStumpFixed(mail): 1
    elif raccoonTreeFallen(mail): 0
    else: -1
  if want == gForestRaccoonApplied:
    return
  if gMaps[locationForest].width == 0:
    return
  gMaps[locationForest] = loadMap(AssetRoot & "/maps/Forest.json")
  if want >= 0:
    let name = if want == 1: "Forest_RaccoonHouse" else: "Forest_RaccoonStump"
    let path = AssetRoot & "/maps/" & name & ".json"
    if fileExists(path):
      applyMapOverride(gMaps[locationForest], loadMap(path), 53, 2)
      hostLog(name & " override applied")
  gForestRaccoonApplied = want
  if inPlace and gLocation == locationForest:
    # The view's texture bank is unchanged; the draw path reads world.map
    # every frame, so swapping the map value is enough.
    world.map = gMaps[locationForest]

proc quarryTileOpen(world: FarmWorld, map: GameMap, x, y: int): bool =
  ## Mountain.isTileOpenForQuarryStone (Mountain.cs:323-330): the Back layer
  ## must be Diggable and the tile must have no collision, terrain feature or
  ## object. The port's spawn list stands in for the object/feature check.
  if map.effectiveTileProperty("Back", x, y, "Diggable").len == 0:
    return false
  if not map.isTilePassable(x, y, false):
    return false
  return world.quarry.quarryIndexAt(x, y) < 0

proc ensureQuarry*(world: FarmWorld) =
  ## Mountain's constructor runs quarryDayUpdate ten times
  ## (Mountain.cs:57-62); the port does it on first entry, seeded from the
  ## save so a reload of the same day rebuilds the same quarry.
  if world.quarry.initialized:
    return
  let seed = int32((world.state.uniqueIdForThisGame xor
                    (uint64(world.state.daysPlayed) * 0x9E3779B97F4A7C15'u64)) and
                   0x7fffffff'u64)
  world.quarry = initQuarryState(seed)
  let map = world.map
  world.quarry.quarryPasses(
    world.state.date.year,
    proc(x, y: int): bool = quarryTileOpen(world, map, x, y), 10)
  world.quarry.initialized = true
  hostLog("quarry spawned: " & $world.quarry.spawns.len & " entries")

proc updateQuarryDay*(world: FarmWorld) =
  ## Mountain.DayUpdate (Mountain.cs:219) runs one more quarry pass. Only
  ## meaningful once the Mountain was visited this session.
  if not world.quarry.initialized:
    return
  let map = if gLocation == locationMountain: world.map
            else: gMaps[locationMountain]
  if map.width == 0:
    return
  world.quarry.quarryPasses(
    world.state.date.year,
    proc(x, y: int): bool = quarryTileOpen(world, map, x, y), 1)

proc notifyStatus(message: string)

proc isVolcanoLocation*(location: LocationKind): bool =
  ## The ten generated Volcano Dungeon floors (`VolcanoDungeon0..9`).
  location >= locationVolcanoDungeon0 and location <= locationVolcanoDungeon9

proc volcanoLevelOf*(location: LocationKind): int =
  ord(location) - ord(locationVolcanoDungeon0)

proc volcanoLocationForLevel*(level: int): LocationKind =
  LocationKind(ord(locationVolcanoDungeon0) + clamp(level, 0,
    VolcanoLevelCount - 1))

proc enterVolcanoLevel*(world: FarmWorld, level: int) =
  ## VolcanoDungeon.GenerateContents for one floor: decode the layout cell,
  ## stamp set pieces and the well/dwarf shop, then run the pure generator.
  ## Called from useLocation before the map is handed to the world, so
  ## collision, rendering and warps all read the same generated map.
  let location = volcanoLocationForLevel(level)
  let seed = generationSeed(uint32(world.state.daysPlayed),
                            world.state.uniqueIdForThisGame, level)
  let luckLevel = float64(world.state.farmer.effectiveLuckLevel())
  let shortcut = world.state.farmer.mail.hasOrWillReceiveMail(
    MailVolcanoShortcutUnlocked)
  let layoutIndex = rollLayout(level, seed, luckLevel,
                               world.state.dailyLuck, [], -1, shortcut)
  let flip = layoutFlipX(seed, layoutIndex)
  let texture = loadTexture(AssetRoot &
    "/textures/VolcanoLayouts_Layouts.rgba")
  var layout =
    if texture.width > 0:
      decodeVolcanoLayout(texture, layoutIndex, flip)
    else:
      # Missing staged layout: a plain walled room keeps the floor walkable
      # instead of crashing, and the log makes the missing asset loud.
      hostLog("volcano: VolcanoLayouts_Layouts.rgba missing, using empty room")
      var colors = newSeq[Rgb](VolcanoCell * VolcanoCell)
      for y in 0 ..< VolcanoCell:
        for x in 0 ..< VolcanoCell:
          let border = x == 0 or y == 0 or x == VolcanoCell - 1 or
                       y == VolcanoCell - 1
          colors[y * VolcanoCell + x] =
            if border: (r: 0, g: 0, b: 0)
            else: (r: 255, g: 255, b: 255)
      colors[50 * VolcanoCell + 6] = (r: 0, g: 255, b: 0)
      colors[10 * VolcanoCell + 50] = (r: 255, g: 0, b: 0)
      decodeLayout(VolcanoCell, VolcanoCell, colors)

  var templateMap = loadMap(AssetRoot & "/maps/Mines/VolcanoTemplate.json")
  var sheetProperties =
    if templateMap.tileSheets.len > 0: templateMap.tileSheets[0].tileProperties
    else: newSeq[Table[string, string]]()
  var info = VolcanoMapInfo()
  info.grid = newVolcanoGrid()
  var pieceRng = initCompatRandom(seed xor 0x51A7)
  for index, area in layout.setPieceAreas:
    discard stampSetPiece(AssetRoot, layout, info, area, index, pieceRng,
                          sheetProperties)
  if level == VolcanoWellLevel:
    # :376-390: well at (25,29), dwarf shop at (34,29) plus the counter tile.
    overlayMap(info, loadMap(AssetRoot & "/maps/Mines/Volcano_Well.json"),
               25, 29, sheetProperties)
    overlayMap(info, loadMap(AssetRoot & "/maps/Mines/Volcano_DwarfShop.json"),
               34, 29, sheetProperties)
  elif level == 0:
    # :588: entrance pool at (22,43).
    overlayMap(info, loadMap(AssetRoot & "/maps/Mines/Volcano_Well.json"),
               22, 43, sheetProperties)
  info.startTile = layout.startPosition
  info.endTile = layout.endPosition

  gVolcanoFloor = generateVolcanoContents(
    layout, level, seed, luckLevel, world.state.dailyLuck,
    activeLayouts = [], previousLayout = -1, shortcutUnlocked = shortcut,
    chestTiles = info.chestTiles)
  var volcanoWarps: seq[VolcanoMapWarp]
  templateMap.tileSheets[0].tileProperties = sheetProperties
  var map = buildVolcanoMap(templateMap, layout, info, level, volcanoWarps)
  if level == VolcanoWellLevel:
    if map.layerIndex.hasKey("Buildings"):
      let layerIndex = map.layerIndex["Buildings"]
      map.layers[layerIndex].tiles[30 * VolcanoCell + 36] =
        encodeTile(0, 77)   # volcano shop counter (:385)
  gMaps[location] = map
  gWarps[location] = warps.parseWarps(map)
  gVolcanoActive = true
  gVolcanoLevel = level
  gVolcanoMap = map
  gVolcanoLayout = layout
  gVolcanoBrokenObjects = initHashSet[VolcanoPoint]()
  gVolcanoOpenedChests = initHashSet[VolcanoPoint]()
  # Runtime monsters start from the generated spawn list (the same stats path
  # the mine uses: Data/Monsters + the "reached bottom" buff).
  gVolcanoMonsters.setLen(0)
  gVolcanoProjectiles.setLen(0)
  gVolcanoPlayerProjectiles.setLen(0)
  gVolcanoMonsterRng = createDaySaveRandom(uint32(world.state.daysPlayed),
                                          world.state.uniqueIdForThisGame,
                                          float64(level))
  for spawn in gVolcanoFloor.entities.monsters:
    let dataName = volcanoMonsterDataName(spawn.kind)
    if not world.content.monsters.hasKey(dataName):
      continue
    var data = world.content.monsters[dataName]
    data.applyMineBottomBonus(gVolcanoMonsterRng,
                              world.state.timesReachedMineBottom)
    var monster = initVolcanoMonster(spawn.kind, data, spawn.x, spawn.y,
                                     gVolcanoMonsterRng)
    if spawn.kind == vmSpiker:
      # VolcanoDungeon.cs:1504-1513: direction from the Back-layer tile at the
      # spawn point (default 1). The map is already built above.
      let back = map.tileAt("Back", spawn.x, spawn.y)
      monster.spikerDirection =
        if back.present: spikerDirectionFromBackTile(back.index)
        else: spawn.direction
    gVolcanoMonsters.add monster
  hostLog("volcano: enter level " & $level & " (layout " & $layoutIndex &
          ", " & $gVolcanoFloor.entities.objects.len & " objects, " &
          $gVolcanoFloor.entities.monsters.len & " monsters, " &
          $gVolcanoFloor.chests.len & " chests, " &
          $volcanoWarps.len & " warps)")

proc volcanoChestAt*(x, y: int): int =
  ## Index in gVolcanoFloor.chests for the chest at a tile, or -1.
  if not gVolcanoActive:
    return -1
  for i, chest in gVolcanoFloor.chests:
    if chest.x == x and chest.y == y and
       (x: x, y: y) notin gVolcanoOpenedChests:
      return i
  -1

proc volcanoLavaAt*(world: FarmWorld, x, y: int): bool =
  ## A live lava tile: decoded layout pixel is lava and it is not cooled yet.
  if not gVolcanoActive:
    return false
  gVolcanoLayout.pixelKindAt(x, y) == vpLava and
    not gVolcanoFloor.state.isCooledLava(x, y)

proc volcanoUseWateringCan*(world: FarmWorld, tileX, tileY: int,
                            waterLeft: var int, maxWater: int): bool =
  ## WateringCan.DoFunction on a volcano floor (:2004-2011,
  ## CanRefillWateringCanOnTile :624-635). Returns true when the can handled
  ## the tile (refilled at the well/pool, or cooled lava), so the caller can
  ## skip the ordinary farm watering path.
  if not gVolcanoActive:
    return false
  if canRefillWateringCan(gVolcanoLevel, tileX, tileY):
    waterLeft = maxWater
    notifyStatus("Refilled")
    return true
  if volcanoLavaAt(world, tileX, tileY):
    coolLava(gVolcanoFloor.state, tileX, tileY)
    gVolcanoMap.layers[gVolcanoMap.layerIndex["Buildings"]].tiles[
      tileY * VolcanoCell + tileX] = EmptyTileCode
    if gVolcanoMap.layerIndex.hasKey("Buildings"):
      gVolcanoMap.layers[gVolcanoMap.layerIndex["Buildings"]].tileProperties.del(
        tileY * VolcanoCell + tileX)
    notifyStatus("Lava cooled")
    return true
  false

proc volcanoToolAction*(world: FarmWorld, x, y: int): bool =
  ## The Volcano tools that have a real action: the watering can on the well
  ## pool and on lava. Vanilla dispatches this through WateringCan.DoFunction
  ## -> VolcanoDungeon.performToolAction (:2004-2011); the port's farm
  ## watering path owns HoeDirt, so the volcano branch has to run first.
  if not gVolcanoActive:
    return false
  let slot = world.state.farmer.currentToolIndex
  if slot < 0 or slot >= world.state.farmer.inventory.slots.len:
    return false
  if world.state.farmer.inventory.slots[slot].isNone:
    return false
  var item = world.state.farmer.inventory.slots[slot].get
  if item.itemId.toLowerAscii != "wateringcan":
    return false
  if volcanoUseWateringCan(world, x, y, item.waterLeft, item.wateringCanMax()):
    world.state.farmer.inventory.slots[slot] = some(item)
    return true
  false

proc ensureLocationMap*(location: LocationKind, houseUpgrade = -1) =
  ## Parse a location's map the first time it is needed. The boot only loads
  ## the start location and the Farm; every interior and every other outdoor
  ## map is deferred to its first warp or debug switch. width == 0 is the
  ## "not loaded" sentinel, so a second call is a no-op.
  ##
  ## FarmHouse is special: it is one logical location whose map follows
  ## houseUpgradeLevel (FarmHouse.cs:1801-1806), so a changed level reloads
  ## the map and, at level 3, merges the cellar override. Any other location
  ## ignores houseUpgrade.
  if isVolcanoLocation(location):
    # Generated floors have no map file of their own; useLocation calls
    # enterVolcanoLevel, which builds the real 64x64 map. This only keeps the
    # width == 0 sentinel honest for callers that ask first.
    if gMaps[location].width == 0:
      gMaps[location] = loadMap(AssetRoot & "/maps/Mines/VolcanoTemplate.json")
      touchMapCache(location)
    return
  let def = locationDef(location)
  let house = location == locationFarmHouse and houseUpgrade >= 0
  let needsLoad = gMaps[location].width == 0 or
    (house and gLoadedHouseUpgrade != houseUpgrade)
  if not needsLoad:
    return
  let mapFile = if house: houseMapFile(houseUpgrade) else: def.mapFile
  gMaps[location] = loadMap(AssetRoot & "/maps/" & mapFile)
  touchMapCache(location)
  gWarps[location] = warps.parseWarps(gMaps[location])
  if location == locationForest:
    # Freshly parsed base map: no raccoon overlay is applied yet.
    gForestRaccoonApplied = -1
  if house:
    gLoadedHouseUpgrade = houseUpgrade
    if houseUpgrade >= 3:
      applyCellarOverride(gMaps[location])
  hostLog(def.name & " map parsed" &
    (if house and houseUpgrade > 0: " (upgrade " & $houseUpgrade & ")" else: ""))

proc safeSpawn*(map: GameMap, x, y, fallbackX, fallbackY: int):
    tuple[x, y: int] =
  if map.isRectPassable(farmerBox(x, y)):
    return (x, y)
  if map.isRectPassable(farmerBox(fallbackX, fallbackY)):
    return (fallbackX, fallbackY)
  (x, y)

proc defaultSpawn*(location: LocationKind): tuple[x, y: int] =
  let def = locationDef(location)
  (def.spawnX, def.spawnY)

proc bindCinemaOverlays(location: LocationKind) =
  ## Movie theater art on top of the map bank. The interiors only claim map
  ## sheets at slots 1..2, so Movies (posters + screen frames) and Concessions
  ## sit at 3/4 (render/slots). Uploaded and released one at a time like every
  ## other sheet, so the heap peak stays one texture.
  if location != locationMovieTheater and
     location != locationMovieTheaterScreen:
    return
  gView.bank[MoviesSlot] =
    loadTexture(AssetRoot & "/textures/LooseSprites_Movies.rgba")
  if not locationHooks.uploadSlot.isNil:
    locationHooks.uploadSlot(MoviesSlot, gView.bank[MoviesSlot])
  if location == locationMovieTheater:
    gView.bank[ConcessionsSlot] =
      loadTexture(AssetRoot & "/textures/LooseSprites_Concessions.rgba")
    if not locationHooks.uploadSlot.isNil:
      locationHooks.uploadSlot(ConcessionsSlot, gView.bank[ConcessionsSlot])

proc presentView(view: var FarmView) =
  if not locationHooks.presentView.isNil:
    locationHooks.presentView(view)

proc notifyStatus(message: string) =
  if not locationHooks.setStatus.isNil:
    locationHooks.setStatus(message)

proc emitSfx(sfx: Sfx) =
  if sfx != sfxNone and not locationHooks.playSfx.isNil:
    locationHooks.playSfx(sfx)

proc refreshMusicHook() =
  if not locationHooks.refreshMusic.isNil:
    locationHooks.refreshMusic()

proc useLocation*(world: FarmWorld, location: LocationKind, spawnX, spawnY: int,
                  initial = false) =
  let houseUpgrade =
    if location == locationFarmHouse: world.state.farmer.houseUpgradeLevel
    else: -1
  ensureLocationMap(location, houseUpgrade)
  if not locationDef(location).buildingInterior:
    gInteriorDoorX = -1
    gInteriorDoorY = -1
  # Any location transition leaves the generated shaft floor; the lobby (and
  # every other location) is level 0. enterMineLevel sets the floor again
  # without warping, so this only runs on real map switches.
  gMineFloorActive = false
  gMineMonsters.setLen(0)
  gMineState.mineLevel = 0
  # Same for the Volcano floor: a real map switch leaves it. enterVolcanoLevel
  # below rebuilds it for the target level.
  gVolcanoActive = false
  gVolcanoLevel = -1
  gVolcanoFloor = default(VolcanoFloor)
  gVolcanoMap = default(GameMap)
  gVolcanoMonsters.setLen(0)
  gVolcanoProjectiles.setLen(0)
  gVolcanoPlayerProjectiles.setLen(0)
  # BathHousePool.cleanupBeforePlayerExit (:41-52): leaving the pool stops
  # swimming, and moving outside the bath house takes the swimsuit off.
  world.swimming = false
  world.swimTimerMs = 0
  if not locationDef(location).name.startsWith("BathHouse"):
    world.bathingClothes = false
  gLocation = location
  hostPump()
  hostLog("location " & locationName(location))
  if isVolcanoLocation(location):
    enterVolcanoLevel(world, volcanoLevelOf(location))
  world.map = mapFor(location)
  if location == locationForest:
    applyForestRaccoonOverride(world)
  if location == locationMountain:
    ensureQuarry(world)
  # Caldera.resetLocalState (Caldera.cs:43-52): first visit queues the
  # reachedCaldera mail flag for tomorrow. Pure rule lives in sim/volcano.
  if location == locationCaldera:
    calderaOnEnter(world.state.farmer.mail)
    gCalderaVisited = true
  # GameLocation.loadObjects only runs from the map constructor, never when a
  # location is restored from XML (GameLocation.cs:1549-1566). The port mirrors
  # that with objectsLoaded: a save with a Farm node keeps exactly the litter
  # it had, and only a brand-new Farm gets the Paths spawn.
  if location == locationFarm and not world.state.farm.objectsLoaded:
    world.state.farm.objects = spawnPathsLitter(
      world.map, world.state.date.season, world.rng)
    world.state.farm.objectsLoaded = true
    hostLog("farm litter spawned: " & $world.state.farm.objects.len)
  var fallback = defaultSpawn(location)
  if isVolcanoLocation(location) and gVolcanoFloor.entry.isSome:
    let entry = gVolcanoFloor.entry.get
    fallback = (entry.x * 64, entry.y * 64)
  let spawn = safeSpawn(world.map, spawnX, spawnY,
                        fallback.x, fallback.y)
  world.state.farmer.positionX = float32(spawn.x)
  world.state.farmer.positionY = float32(spawn.y)
  if not initial:
    world.state.farmer.facing = 2
  let farmLike = location == locationFarm or
    location == locationFarmHouse
  let indoor = locationDef(location).interior
  # Release the previous map's texture bank before allocating the new one.
  # Warping between large seasonal maps otherwise peaks above the 128 MiB
  # PS3 heap even though the steady-state footprint fits.
  gView = default(FarmView)
  gView = loadFarmView(AssetRoot, world.map,
                       indoor = indoor,
                       farmer = world.state.farmer,
                       mapSlotStart = (if farmLike: 2 else: 1),
                       loadFarmTextures = farmLike,
                       season = (if indoor: ""
                                 else: seasonName(world.state.date.season)),
                       onSlot = locationHooks.uploadSlot)
  bindCinemaOverlays(location)
  if gView.error.len > 0:
    gError = gView.error
  presentView(gView)
  world.notice = ""
  gStepDistance = 0.0'f32
  # GameLocation uses a sentinel lastTouchActionLocation. On the first tick
  # on a tile it evaluates Back.TouchAction once; after leaving the tile it
  # clears the sentinel and waits for the next tick before evaluating again.
  gLastTouchTileX = -1
  gLastTouchTileY = -1
  gWarpArmed = initial
  refreshMusicHook()
  if not initial:
    notifyStatus("Entered " & locationName(location))
  # Bound the resident map cache after the switch: current and Farm stay
  # pinned, older interiors/outdoors reload lazily if revisited.
  releaseInactiveMaps()

proc useFestivalMap*(world: FarmWorld, map: GameMap, spawnX, spawnY: int) =
  ## changeToTemporaryMap (Event.cs:2880-2900): the festival runs on its own
  ## GameMap, not on the regular location with substitutions. gLocation stays
  ## Town because that is the location the festival belongs to (NPC and
  ## dialogue filtering key off it), while world.map becomes the temporary map.
  ## Town-Christmas has eight tile sheets, so they take slots 1..8 and the NPC
  ## atlas moves to FestivalNpcSlot; the hotbar/object atlas is not bound.
  gLocation = locationTown
  world.map = map
  world.state.farmer.positionX = float32(spawnX)
  world.state.farmer.positionY = float32(spawnY)
  gView = default(FarmView)
  gView = loadFarmView(AssetRoot, world.map,
                       indoor = false,
                       farmer = world.state.farmer,
                       mapSlotStart = 1,
                       loadFarmTextures = false,
                       season = seasonName(world.state.date.season),
                       npcSlotOverride = FestivalNpcSlot,
                       onSlot = locationHooks.uploadSlot)
  if gView.error.len > 0:
    gError = gView.error
  presentView(gView)
  world.notice = ""
  gStepDistance = 0.0'f32
  gWarpArmed = false
  gLastTouchTileX = -1
  gLastTouchTileY = -1
  refreshMusicHook()

proc rebindSeasonalView*(world: FarmWorld, initial: bool) =
  ## B2: recompose the texture bank for the CURRENT season without a warp.
  ## useLocation already does this on entry; day advance and sleep must do it
  ## too, otherwise crossing spring->summer shows stale seasonal sheets until
  ## the next door transition (useLocation).
  let farmLike = gLocation == locationFarm or gLocation == locationFarmHouse
  # Every row marked interior (FarmHouse, SeedShop, the Town interiors, ...)
  # uses the indoor sheet set; a new interior must not fall into the seasonal
  # branch just because it is not one of the two original names.
  let indoor = locationDef(gLocation).interior
  # Release the previous bank before allocating the new one so warping between
  # large seasonal maps never peaks above the 128 MiB PS3 heap.
  gView = default(FarmView)
  gView = loadFarmView(AssetRoot, world.map,
                       indoor = indoor,
                       farmer = world.state.farmer,
                       mapSlotStart = (if farmLike: 2 else: 1),
                       loadFarmTextures = farmLike,
                       season = (if indoor: ""
                                 else: seasonName(world.state.date.season)),
                       onSlot = locationHooks.uploadSlot)
  if gView.error.len > 0:
    gError = gView.error
  bindCinemaOverlays(gLocation)
  presentView(gView)
  refreshMusicHook()

proc doorAhead*(world: FarmWorld): bool =
  if gLocation != locationFarmHouse and gLocation != locationFarm:
    return false
  let target = frontTile(int(world.state.farmer.positionX),
                         int(world.state.farmer.positionY),
                         world.facing)
  let entry = houseEntrySpawn(world.state.farmer.houseUpgradeLevel)
  if gLocation == locationFarmHouse:
    target.x in (entry.x div 64 - 1) .. (entry.x div 64 + 1) and
      target.y in (entry.y div 64 - 1) .. (entry.y div 64 + 1) and
      world.state.farmer.facing == 2
  else:
    target.x in 63 .. 65 and target.y in 14 .. 16 and
      world.state.farmer.facing == 0

proc beginWarp*(target: LocationKind, targetX, targetY: int,
                sound = sfxNone) =
  if gFadeDirection != 0 or gPendingWarp.isSome:
    return
  gPendingWarp = some(WarpEntry(target: target, targetX: targetX,
                                targetY: targetY))
  gFadeDirection = 1
  gWarpArmed = false
  emitSfx(sound)

proc beginDoorWarp*(world: FarmWorld) =
  let entry = houseEntrySpawn(world.state.farmer.houseUpgradeLevel)
  if gLocation == locationFarmHouse:
    beginWarp(locationFarm, 64, 15, sfxDoorOpen)
  elif gLocation == locationFarm:
    beginWarp(locationFarmHouse, entry.x div 64, entry.y div 64, sfxDoorOpen)

proc switchLocation*(world: FarmWorld) =
  ## Direct debug cycle used by the R2 button. Normal play uses the fade and
  ## map-warp/action path above.
  emitSfx(sfxToolSwap)
  gStepDistance = 0.0'f32
  case gLocation
  of locationFarm:
    useLocation(world, locationFarmHouse, 3 * 64, 11 * 64)
  of locationFarmHouse:
    useLocation(world, locationBusStop, 11 * 64, 23 * 64)
  of locationBusStop:
    useLocation(world, locationTown, 0, 54 * 64)
  of locationTown:
    # Cycle the Town interiors before SeedShop so R2 still reaches every new
    # map. Each spawn is the row's default (the door arrival tile).
    useLocation(world, locationSaloon, defaultSpawn(locationSaloon).x,
                defaultSpawn(locationSaloon).y)
  of locationSaloon:
    useLocation(world, locationBlacksmith, defaultSpawn(locationBlacksmith).x,
                defaultSpawn(locationBlacksmith).y)
  of locationBlacksmith:
    useLocation(world, locationArchaeologyHouse,
                defaultSpawn(locationArchaeologyHouse).x,
                defaultSpawn(locationArchaeologyHouse).y)
  of locationArchaeologyHouse:
    useLocation(world, locationJojaMart, defaultSpawn(locationJojaMart).x,
                defaultSpawn(locationJojaMart).y)
  of locationJojaMart:
    useLocation(world, locationHospital, defaultSpawn(locationHospital).x,
                defaultSpawn(locationHospital).y)
  of locationHospital:
    useLocation(world, locationHarveyRoom, defaultSpawn(locationHarveyRoom).x,
                defaultSpawn(locationHarveyRoom).y)
  of locationHarveyRoom:
    useLocation(world, locationManorHouse, defaultSpawn(locationManorHouse).x,
                defaultSpawn(locationManorHouse).y)
  of locationManorHouse:
    useLocation(world, locationHaleyHouse, defaultSpawn(locationHaleyHouse).x,
                defaultSpawn(locationHaleyHouse).y)
  of locationHaleyHouse:
    useLocation(world, locationJoshHouse, defaultSpawn(locationJoshHouse).x,
                defaultSpawn(locationJoshHouse).y)
  of locationJoshHouse:
    useLocation(world, locationSamHouse, defaultSpawn(locationSamHouse).x,
                defaultSpawn(locationSamHouse).y)
  of locationSamHouse:
    useLocation(world, locationTrailer, defaultSpawn(locationTrailer).x,
                defaultSpawn(locationTrailer).y)
  of locationTrailer:
    useLocation(world, locationSeedShop, 6 * 64, 29 * 64)
  of locationSeedShop:
    useLocation(world, locationFarmCave, 8 * 64, 11 * 64)
  of locationFarmCave:
    useLocation(world, locationForest, 118 * 64, 25 * 64)
  of locationForest:
    useLocation(world, locationBackwoods, 14 * 64, 39 * 64)
  of locationBackwoods:
    useLocation(world, locationMountain, 15 * 64, 40 * 64)
  of locationMine:
    useLocation(world, locationFarm, 64 * 64, 16 * 64)
  of locationMountain:
    useLocation(world, locationFarm, 64 * 64, 16 * 64)
  else:
    # Wave 5 rows: walk the appended registry order so R2 still reaches every
    # new map without a branch per location. The last one returns to the Farm.
    const wave5Cycle = [
      locationCommunityCenterRuins, locationCommunityCenterRefurbished,
      locationCommunityCenterJoja, locationWizardHouse,
      locationWizardHouseBasement, locationSewer, locationBeach,
      locationWoods, locationRailroad, locationTent, locationTunnel,
      locationFishShop, locationLeahHouse, locationElliottHouse,
      locationScienceHouse, locationSebastianRoom, locationMarnieBarn,
      locationCoop, locationCoop2, locationCoop3, locationBarn,
      locationBarn2, locationBarn3, locationGreenhouse, locationCellar,
      locationIslandFarmHouse, locationIslandHut, locationIslandS,
      locationIslandEast, locationIslandWest, locationIslandNorth,
      locationIslandSouthEast, locationIslandShrine,
      locationIslandFieldOffice, locationIslandCaptainRoom,
      locationIslandNorthCave1, locationIslandWestCave1,
      locationIslandSouthEastCave, locationIslandPirateCave,
      locationIslandResort, locationIslandSecret, locationIslandHouseBin,
      locationIslandHouseCave, locationIslandHouseRestored,
      locationIslandBridgeBroken, locationIslandBridgeRepaired,
      locationIslandTrader, locationIslandObelisk, locationIslandFarmCave,
      locationDesert, locationSkullCave, locationSkullCaveAltar,
      locationCaldera,
      # Wave 12 registry rows, appended in LocationKind order.
      locationBathHouseEntry, locationBathHouseMensLocker,
      locationBathHouseWomensLocker, locationBathHousePool, locationClub,
      locationSubmarine, locationStadium, locationSummit, locationWitchHut,
      locationWitchSwamp, locationWitchWarpCave, locationBugLand,
      locationMasteryCave, locationQiNutRoom, locationForestRaccoonHouse,
      locationForestRaccoonStump, locationSandyHouse, locationMermaidHouse,
      locationAnimalShop, locationSlimeHutch, locationBeachNightMarket,
      locationMovieTheater, locationMovieTheaterScreen,
      locationVolcanoDungeon0, locationVolcanoDungeon1,
      locationVolcanoDungeon2, locationVolcanoDungeon3,
      locationVolcanoDungeon4, locationVolcanoDungeon5,
      locationVolcanoDungeon6, locationVolcanoDungeon7,
      locationVolcanoDungeon8, locationVolcanoDungeon9]
    var index = -1
    for i, kind in wave5Cycle:
      if kind == gLocation:
        index = i
    if index >= 0 and index + 1 < wave5Cycle.len:
      let next = wave5Cycle[index + 1]
      useLocation(world, next, defaultSpawn(next).x, defaultSpawn(next).y)
    else:
      useLocation(world, locationFarm, 64 * 64, 16 * 64)

proc advanceFade*(world: FarmWorld) =
  if gFadeDirection > 0:
    gFade = min(255, gFade + FadeStep)
    if gFade >= 255:
      if gPendingWarp.isSome:
        let warp = gPendingWarp.get
        useLocation(world, warp.target, warp.targetX * 64, warp.targetY * 64)
        gPendingWarp = none(WarpEntry)
      gFadeDirection = -1
  elif gFadeDirection < 0:
    gFade = max(0, gFade - FadeStep)
    if gFade <= 0:
      gFadeDirection = 0

proc tryMapWarp*(world: FarmWorld, input: PlayerInput,
                 festivalLocationName = "", festivalStart = 0,
                 festivalEnd = 0, timeOfDay = 0,
                 nightMarketActive = false): bool =
  ## festival* describe today's festival when there is one. Before its start
  ## time a warp INTO the festival location is refused and the player is sent
  ## to BusStop instead (Game1.cs:9956-9985); during the window the warp is
  ## allowed. Defaults disable the gate, so debug/test callers are unchanged.
  ## nightMarketActive applies the passive-festival map replacement
  ## (Game1.cs:9692): Beach becomes BeachNightMarket on winter 15-17.
  if not gWarpArmed or gFadeDirection != 0:
    return false
  let found = warps.findWarp(
    gWarps[gLocation], world.map.width, world.map.height,
    int(world.state.farmer.positionX), int(world.state.farmer.positionY),
    input.up, input.down, input.left, input.right,
    warpLookahead(input))
  if found.isSome:
    let target = locationFromName(found.get.targetName)
    if target.isSome:
      # The Casino bouncer only lets card holders through (Farmer.cs:1334-1344,
      # NPC.cs:2770-2777). Disarm the warp until the direction is released so
      # the notice does not repeat every frame.
      if target.get == locationClub and
         "HasClubCard" notin world.state.farmer.mail.received:
        gWarpArmed = false
        notifyStatus("The bouncer blocks the way. A club card is needed.")
        hostLog("warp blocked: Club needs HasClubCard")
        return true
      if festivalLocationName.len > 0 and timeOfDay <= festivalEnd and
         locationName(target.get) == festivalLocationName and
         timeOfDay < festivalStart:
        # Too early for the festival: vanilla redirects the warp to BusStop
        # (34, 23) instead of letting the player into the still-empty venue.
        beginWarp(locationBusStop, 34, 23, sfxDoorClose)
        return true
      # A farm-building interior's own warp points at the shared Farm tile
      # baked into the map. updateInteriorWarps rewrites it to the building's
      # human door + 1 (Building.cs:1799-1816), so prefer the remembered door.
      if locationDef(gLocation).buildingInterior and
         found.get.targetName == "Farm" and gInteriorDoorX >= 0:
        beginWarp(locationFarm, gInteriorDoorX, gInteriorDoorY, sfxDoorClose)
        return true
      # Passive-festival map replacement (Game1.cs:9692): on Night Market
      # days the Beach warp lands on the BeachNightMarket map. Both maps are
      # 104x50, so the source coordinates stay valid.
      let resolved =
        if nightMarketActive and target.get == locationBeach:
          locationBeachNightMarket
        else:
          target.get
      beginWarp(resolved, found.get.targetX, found.get.targetY,
                sfxDoorClose)
      return true
    else:
      # Mountain, Tunnel, Woods, Beach and other targets the port does not
      # have are ignored like vanilla's unsupported locations, but loud.
      hostLog("warp ignored: unsupported target " & found.get.targetName)
  false

proc buildingTileIndexAt*(x, y: int): int =
  ## Buildings-layer tile index at a tile, or -1 when the tile is empty.
  ## A live shaft floor reads its own map, not the lobby stand-in.
  let map = if gMineFloorActive: gMineMap else: gMaps[gLocation]
  let tile = map.tileAt("Buildings", x, y)
  if tile.present: tile.index else: -1

proc mineActionAt*(x, y: int): MineAction =
  ## The pure switch is sim/mines.mineActionForTile (MineShaft.cs:3053-3123).
  ## A ladder created by the generator is not written into the map, so it is
  ## checked here as well (createLadderDown writes tile 173/174, :3587-3612).
  let fromTile = mineActionForTile(buildingTileIndexAt(x, y),
                                   gMineState.mineLevel)
  if fromTile != maNone:
    return fromTile
  if gMineFloorActive and gMineFloor.ladder.isSome:
    let ladder = gMineFloor.ladder.get
    if ladder.x == x and ladder.y == y:
      return if gMineFloor.ladderKind == lkShaft: maShaftPrompt
             else: maLadderDown
  maNone

proc showMineMap(world: FarmWorld, map: GameMap) =
  ## Binds one mine map (real layout or lobby stand-in) to the world and the
  ## texture bank. The mine sheet set is small (one sheet per level), so the
  ## per-descent reload stays cheap; releasing the old bank first keeps the
  ## upload peak at a single sheet.
  gMineMap = map
  world.map = map
  gView = default(FarmView)
  gView = loadFarmView(AssetRoot, map,
                       indoor = true,
                       farmer = world.state.farmer,
                       mapSlotStart = 1,
                       loadFarmTextures = false,
                       onSlot = locationHooks.uploadSlot)
  if gView.error.len > 0:
    gError = gView.error
  presentView(gView)

proc applySkullCavernPalette(map: var GameMap) =
  ## loadLevel swaps the mine sheet to Maps/Mines/mine_desert for area 121
  ## (MineShaft.cs:2845-2860). The tile indices are unchanged; only the image
  ## is a palette swap. The staged dump has no mine_desert_dark, so dark
  ## layouts keep the normal desert sheet.
  for sheet in map.tileSheets.mitems:
    if sheet.image == "Maps/Mines/mine" or
       sheet.image == "Maps/Mines/mine_dark":
      sheet.image = "Maps/Mines/mine_desert"

proc enterMineLevel*(world: FarmWorld, level: int) =
  ## Game1.enterMine(level) equivalent (Game1.cs:10569-10571): level 0 is the
  ## Mine lobby, 1+ is a generated UndergroundMine floor. The real
  ## Maps/Mines/<layout> map is used when staged; otherwise the lobby map is
  ## the documented stand-in geometry.
  let target = max(0, level)
  let wasInShaft = gMineFloorActive
  gMineState.mineLevel = target
  gMineState.closeElevatorMenu()
  gMineMonsters.setLen(0)
  gMineProjectiles.setLen(0)
  gMinePlayerProjectiles.setLen(0)
  gPlayerInvulnerabilityMs = 0
  if target >= 1:
    gMineState.reachMineLevel(target)
    # Skull Cavern floors pick a layout from the port's seeded stream
    # (MineShaft.cs:2720-2750); regular levels keep level % 40.
    let layout =
      if target > MineBottomLevel:
        skullCavernLayout(target, uint32(world.state.daysPlayed),
                          world.state.uniqueIdForThisGame,
                          dailyLuck = effectiveDailyLuck(world.state))
      else:
        -1
    let realMap = loadMineMap(AssetRoot, target, layout)
    var floorMap = realMap.get(gMaps[locationMine])
    if target > MineBottomLevel:
      applySkullCavernPalette(floorMap)
    showMineMap(world, floorMap)
    # Game1.enterMine warps the farmer to (6, 6) facing down.
    world.state.farmer.positionX = float32(6 * 64)
    world.state.farmer.positionY = float32(6 * 64)
    world.state.farmer.facing = 2
    gMineFloor = createMineFloorForMap(target, floorMap,
                                      uint32(world.state.daysPlayed),
                                      world.state.uniqueIdForThisGame,
                                      0, effectiveDailyLuck(world.state),
                                      spawnMonsters = true)
    gMineFloorActive = true
    gMineMonsterRng = createDaySaveRandom(uint32(world.state.daysPlayed),
                                         world.state.uniqueIdForThisGame,
                                         float64(target))
    for spawn in gMineFloor.monsters:
      # Skull Cavern spawns carry the real Data/Monsters key even when their
      # AI reuses a ported kind (sim/skull_cavern).
      let dataName =
        if spawn.dataName.len > 0: spawn.dataName
        else: monsterDataName(spawn.kind, target)
      if not world.content.monsters.hasKey(dataName):
        continue
      var data = world.content.monsters[dataName]
      data.applyMineBottomBonus(gMineMonsterRng,
                                world.state.timesReachedMineBottom)
      var monster = initMonster(spawn.kind, data, target,
                                spawn.tileX, spawn.tileY, gMineMonsterRng)
      monster.dataName = dataName
      gMineMonsters.add monster
    hostLog("mine: enter level " & $target & " (" & $gMineFloor.objects.len &
            " objects, " & $gMineMonsters.len & " monsters, ladder " &
            $gMineFloor.ladder.isSome & ", map " & $floorMap.width & "x" &
            $floorMap.height & ")")
    notifyStatus("Mine level " & $target)
  else:
    gMineFloorActive = false
    gMineFloor = default(MineFloor)
    showMineMap(world, gMaps[locationMine])
    if wasInShaft:
      # Elevator floor 0 from a shaft warps back to the lobby entrance
      # (MineElevatorMenu.cs:84-88: Mine 17,4).
      world.state.farmer.positionX = float32(17 * 64)
      world.state.farmer.positionY = float32(4 * 64)
    hostLog("mine: back to the lobby")
    notifyStatus("Mine lobby")

proc tickMineElevator*(world: FarmWorld, up, down, use, back: bool): bool =
  ## MineElevatorMenu input. Returns true while the menu owns the pad.
  ## Directions are press edges; Cross selects, Circle/Start closes. Selecting
  ## the current floor does nothing (MineElevatorMenu.cs:89-91).
  if not gMineState.elevatorOpen:
    return false
  if up:
    gMineState.moveElevatorCursor(-1)
  elif down:
    gMineState.moveElevatorCursor(1)
  if use:
    let target = gMineState.chooseElevatorFloor()
    if target.isSome:
      if target.get == 0 and not gMineFloorActive:
        # Already standing in the lobby: floor 0 does nothing
        # (MineElevatorMenu.cs:82-86).
        gMineState.closeElevatorMenu()
      elif target.get == gMineState.mineLevel:
        gMineState.closeElevatorMenu()   # riding to the current floor: no-op
      else:
        enterMineLevel(world, target.get)
  elif back:
    gMineState.closeElevatorMenu()
  true

proc breakMineStoneAt*(world: FarmWorld, x, y: int): MineBreakResult =
  ## Pickaxe hit on a generated stone. Presentation/state glue only: the rule
  ## (counter, ladder roll) is sim/mines.breakStoneAt.
  if not gMineFloorActive:
    return
  var professions: seq[int]
  for profession in world.state.farmer.professions:
    professions.add profession
  result = gMineFloor.breakStoneAt(
    x, y, uint32(world.state.daysPlayed), world.state.uniqueIdForThisGame,
    world.state.farmer.effectiveLuckLevel(), effectiveDailyLuck(world.state),
    # checkStoneForItems adds 0.04 while EnemyCount == 0 (:3627-3630); the
    # floor's live monster list is the port's EnemyCount.
    noMonsters = gMineMonsters.len == 0,
    miningLevel = world.state.farmer.miningLevel,
    professions = professions)
  if result.broke:
    if result.ladderSpawned:
      notifyStatus("The stone cracked - a ladder appeared")
    elif result.loot.len > 0:
      notifyStatus("Broke a stone (" & $gMineFloor.stonesLeft & " left)")
    else:
      notifyStatus("Broke a stone (" & $gMineFloor.stonesLeft & " left)")

proc applyMineDeath*(world: FarmWorld) =
  ## Event.MineDeath numbers (Event.cs:216-231) plus the post-event health reset
  ## (Game1.cs:5417-5421). Items are dropped from the inventory via the pure
  ## LoseItemsOnDeath rule.
  let loss = mineDeathMoneyLoss(world.rng, int(world.state.farmer.money),
                                world.state.farmer.combatLevel)
  let lost = loseItemsOnDeath(world.state.farmer.inventory, world.rng,
                              world.state.farmer.combatLevel,
                              effectiveDailyLuck(world.state))
  world.state.farmer.money = max(0, world.state.farmer.money - int64(loss))
  world.state.farmer.stamina = min(world.state.farmer.stamina, 2)
  world.state.farmer.health = 10
  gPlayerInvulnerabilityMs = PlayerInvulnerabilityMs
  world.notice = "You passed out in the mine: -" & $loss & "g" &
    (if lost > 0: ", lost " & $lost & " item(s)" else: "")
  notifyStatus(world.notice)

proc gainCombatXp*(world: FarmWorld, xp: int) =
  if xp <= 0:
    return
  let oldLevel = world.state.farmer.combatLevel
  discard world.state.farmer.gainExperience(skCombat, xp)
  let newLevel = world.state.farmer.combatLevel
  if newLevel > oldLevel:
    let oldMax = world.state.farmer.maxHealth
    world.state.farmer.maxHealth = maxHealthForCombatLevel(newLevel)
    world.state.farmer.health +=
      max(0, world.state.farmer.maxHealth - oldMax)
    notifyStatus("Combat level " & $newLevel)

proc addMonsterDrops(world: FarmWorld, monster: MonsterState) =
  for drop in monster.drops:
    if world.rng.nextDouble() >= drop.chance:
      continue
    if drop.itemId.startsWith("-"):
      try:
        world.state.farmer.money += int64(-parseInt(drop.itemId))
      except ValueError:
        discard
      continue
    var item = initItemStack("Object", drop.itemId, 1)
    let data = world.content.objectById(drop.itemId)
    if data.isSome:
      item.applyObjectData(data.get)
    discard world.state.farmer.inventory.add(item)

proc applyRingSlay(world: FarmWorld) =
  ## Stat side of Ring.onMonsterSlay (Ring.cs:336-394). Napalm's explosion is
  ## left to the location explosion system, which the mine MVP does not have.
  let effects = world.state.farmer.equipment.ringSlayEffects(
    world.rng, world.state.farmer.effectiveLuckLevel())
  world.state.farmer.health = min(
    world.state.farmer.maxHealth,
    world.state.farmer.health + effects.healthGain)
  world.state.farmer.stamina = min(
    world.state.farmer.maxStamina,
    world.state.farmer.stamina + effects.staminaGain)
  for buff in effects.buffs:
    discard world.state.farmer.buffs.applyBuff(buff)
  for drop in effects.drops:
    discard world.state.farmer.inventory.add(
      initItemStack("Object", drop, 1))

proc refreshTrinketRuntime(world: FarmWorld) =
  ## Rebuild the per-tick trinket state only when the equipped trinket (or its
  ## generation seed) changes; otherwise the timers would reset every frame.
  let item = world.state.farmer.equipment.trinket
  let key =
    if item.isSome: item.get.itemId & ":" & $trinketSeed(item.get)
    else: ""
  if key != gTrinketRuntimeKey:
    gTrinketRuntimeKey = key
    gTrinketRuntime =
      if item.isSome: initTrinketRuntime(item.get)
      else: TrinketRuntime()

proc debuffForProjectile(id: string): Buff =
  ## The two debuffs the mine's ranged monsters carry. Buff data mirrors
  ## Data/Buffs: 14 "Darkness" 8000 ms Defense -8, 19 "Frozen" 2000 ms
  ## Speed -8 (buffs.json; Buff.cs). Applied only when the immunity roll and
  ## the Basilisk Paw check allow it.
  if id == "19":
    Buff(id: "19", displayName: "Frozen", durationMs: 2000,
         totalDurationMs: 2000, isDebuff: true,
         effects: BuffAttributes(speed: -8'f32), visible: true)
  elif id == "14":
    Buff(id: "14", displayName: "Darkness", durationMs: 8000,
         totalDurationMs: 8000, isDebuff: true,
         effects: BuffAttributes(defense: -8'f32), visible: true)
  else:
    Buff()

proc tickTrinketEffects(world: FarmWorld, dtMs: int) =
  ## Magic Quiver / Ice Orb spawning and Fairy Box healing, once per fixed
  ## step. Targets are the live monsters' centres.
  refreshTrinketRuntime(world)
  if gTrinketRuntime.kind in {tkMagicQuiver, tkIceRod}:
    var targets: seq[TrinketTarget]
    for monster in gMineMonsters:
      if monster.hidden or monster.health <= 0 or monster.deathMs > 0:
        continue
      let c = monster.center
      targets.add TrinketTarget(x: c.x, y: c.y)
    if gVolcanoActive:
      # The Volcano monsters are a separate list but the same trinket rule
      # applies; without this the quiver never found a target inside the
      # Volcano (Utility.findClosestMonsterWithinRange walks the location's
      # monsters, and the VolcanoDungeon is the active location there).
      for monster in gVolcanoMonsters:
        if monster.dead or monster.health <= 0:
          continue
        let c = monster.volcanoMonsterCenter
        targets.add TrinketTarget(x: c.x, y: c.y)
    let farmerX = int(world.state.farmer.positionX)
    let farmerY = int(world.state.farmer.positionY)
    gMinePlayerProjectiles.add gTrinketRuntime.tickTrinkets(
      dtMs, farmerX, farmerY, targets, world.rng)
  elif gTrinketRuntime.kind == tkFairyBox:
    let heal = gTrinketRuntime.tickFairyHeal(
      dtMs, world.state.farmer.health, world.state.farmer.maxHealth,
      world.rng)
    if heal > 0:
      world.state.farmer.health = min(world.state.farmer.maxHealth,
                                     world.state.farmer.health + heal)

proc updatePlayerProjectiles*(world: FarmWorld, dtMs: int) =
  ## Advance player projectiles and resolve them against the mine monsters.
  ## Slingshot ammo goes through the same damageMonster core as melee
  ## (BasicProjectile.cs:184-247); Ice Orb only sets the frozen stun time
  ## (DebuffingProjectile.cs:139-164).
  updatePlayerProjectiles(gMinePlayerProjectiles, dtMs)
  var pIndex = 0
  while pIndex < gMinePlayerProjectiles.len:
    var projectile = gMinePlayerProjectiles[pIndex]
    if not projectile.alive:
      gMinePlayerProjectiles.delete(pIndex)
      continue
    var mIndex = 0
    while mIndex < gMineMonsters.len and projectile.alive:
      var monster = gMineMonsters[mIndex]
      let box = monster.monsterBox
      if monster.health > 0 and monster.deathMs <= 0 and not monster.hidden and
         projectile.playerProjectileHitsBox(box.x, box.y, box.w, box.h):
        if projectile.kind == ppkIceOrb:
          # Frozen stuns for debuffIntensity; a monster already stunned for
          # longer keeps its timer (DebuffingProjectile.cs:148-162).
          if monster.stunMs < projectile.freezeMs - 1000:
            monster.stunMs = projectile.freezeMs
          dec projectile.pierceLeft
        else:
          let reduced = max(1, projectile.damage - monster.resilience)
          monster.health -= reduced
          if monster.stunMs < 50:
            monster.stunMs = 0
          if gTrinketRuntime.kind == tkFairyBox:
            gTrinketRuntime.onTrinketDamageDealt(reduced)
          if monster.health <= 0:
            gainCombatXp(world, monster.experience)
            addMonsterDrops(world, monster)
            # Parrot Egg's OnDamageMonster adds GoldCoin drops on the killing
            # hit (TrinketEffect.cs:74-84). The port has no GoldCoin object, so
            # each coin becomes one gold directly.
            let trinket = world.state.farmer.equipment.trinket
            if trinket.isSome:
              let coins = trinketParrotExtraCoins(world.rng, trinket.get)
              world.state.farmer.money += int64(coins)
            applyRingSlay(world)
            monster.beginDeath()
          projectile.pierceHit()
        gMineMonsters[mIndex] = monster
      inc mIndex
    gMinePlayerProjectiles[pIndex] = projectile
    if not projectile.alive:
      gMinePlayerProjectiles.delete(pIndex)
    else:
      inc pIndex

proc updateMineMonsters*(world: FarmWorld, dtMs: int) =
  ## Per-tick monster AI and farmer contact damage. Called by the session only
  ## while a generated mine floor is active.
  if not gMineFloorActive:
    return
  refreshTrinketRuntime(world)
  tickInvulnerability(gPlayerInvulnerabilityMs, dtMs)
  let farmerX = int(world.state.farmer.positionX)
  let farmerY = int(world.state.farmer.positionY)
  var index = 0
  while index < gMineMonsters.len:
    var monster = gMineMonsters[index]
    monster.updateMonster(dtMs, farmerX, farmerY, gMineMonsterRng,
                          gMineProjectiles)
    if monster.health <= 0 and monster.deathMs <= 0:
      # Corpse finished fading: GameLocation.removeMonster.
      gMineMonsters.delete(index)
      continue
    if not monster.hidden and monster.deathMs <= 0 and
       monster.damageToFarmer > 0 and
       monster.overlapsFarmer(farmerX, farmerY) and
       gPlayerInvulnerabilityMs <= 0:
      let raw = contactDamage(world.rng, monster.damageToFarmer)
      let hit = farmerTakeDamage(
        world.rng, world.state.farmer.health, raw,
        defense = world.state.farmer.effectiveDefense(),
        invulnerabilityMs = gPlayerInvulnerabilityMs,
        bookDefense = if world.state.farmer.playerStats.getOrDefault(
                           "Book_Defense") != 0: 1 else: 0)
      if hit.damage > 0 and monster.kind == mkGreenSlime:
        # GreenSlime.onDealContactDamage draws before the immunity/paw gates;
        # the draw always happens so the shared RNG stream stays vanilla.
        let slime = slimeAppliesDebuff(world.rng)
        if slime and not world.state.farmer.equipment.basiliskPawEquipped():
          discard world.state.farmer.buffs.applyBuff(Buff(
            id: "13", displayName: "Slimed", durationMs: 2500,
            totalDurationMs: 3000, isDebuff: true,
            effects: BuffAttributes(speed: -4'f32), visible: true))
      if hit.damage > 0:
        gTrinketRuntime.onTrinketDamageTaken(hit.damage)
      if hit.died:
        gMineMonsters.del(index)
        applyMineDeath(world)
        continue
    gMineMonsters[index] = monster
    inc index
  # Trinket effects (Magic Quiver / Ice Orb / Fairy Box) and the player-owned
  # projectiles they and the slingshot spawn.
  tickTrinketEffects(world, dtMs)
  updatePlayerProjectiles(world, dtMs)
  # Ranged attacks: advance the projectiles the monsters just spawned and
  # apply their damage through the same farmer-take-damage rule as contact.
  updateProjectiles(gMineProjectiles, dtMs)
  var projectileIndex = 0
  while projectileIndex < gMineProjectiles.len:
    let projectile = gMineProjectiles[projectileIndex]
    if gPlayerInvulnerabilityMs <= 0 and
       projectileHitsFarmer(projectile, farmerX, farmerY):
      let hit = farmerTakeDamage(
        world.rng, world.state.farmer.health, max(1, projectile.damage),
        defense = world.state.farmer.effectiveDefense(),
        invulnerabilityMs = gPlayerInvulnerabilityMs,
        bookDefense = if world.state.farmer.playerStats.getOrDefault(
                           "Book_Defense") != 0: 1 else: 0)
      if projectile.debuffId.len > 0:
        # BasicProjectile.cs:123 / DebuffingProjectile.cs:102: the immunity
        # roll is always drawn, then buff 28 and the Basilisk Paw can block.
        let resisted = world.rng.nextInt(11) >=
          world.state.farmer.effectiveImmunity()
        if resisted and not world.state.farmer.equipment.basiliskPawEquipped():
          let debuff = debuffForProjectile(projectile.debuffId)
          if debuff.id.len > 0:
            discard world.state.farmer.buffs.applyBuff(debuff)
      if hit.died:
        applyMineDeath(world)
      gMineProjectiles.delete(projectileIndex)
      continue
    inc projectileIndex

proc weaponFromSlot(world: FarmWorld, slot: int): Option[WeaponData] =
  if slot < 0 or slot >= world.state.farmer.inventory.slots.len:
    return none(WeaponData)
  let entry = world.state.farmer.inventory.slots[slot]
  if entry.isNone:
    return none(WeaponData)
  let item = entry.get
  if item.itemType != "MeleeWeapon" and not item.itemId.startsWith("(W)"):
    return none(WeaponData)
  var id = item.itemId
  if id.startsWith("(W)"):
    id = id[3 .. ^1]
  if world.content.weapons.hasKey(id):
    some(world.content.weapons[id])
  else:
    none(WeaponData)

proc attackMineMonsters*(world: FarmWorld, targetX, targetY: int): bool =
  ## Action-button melee hit. The MVP uses the tile in front as the weapon
  ## area: 64x64 for sword/club and 74x48 for a dagger (MeleeWeapon.cs:694-800).
  ## A selected slingshot fires instead (Slingshot.cs:120-167).
  ## Returns true when a weapon was swung, even if nothing was hit.
  if not gMineFloorActive:
    return false
  refreshTrinketRuntime(world)
  let selected = world.selectedItem
  if selected.isSome and selected.get.isSlingshot():
    let effects = world.state.farmer.farmerEffects()
    let shot = fireSlingshot(
      world.state.farmer.inventory, selected.get,
      int(world.state.farmer.positionX), int(world.state.farmer.positionY),
      targetX, targetY, world.rng, effects.attackMultiplier,
      effects.weaponSpeedMultiplier)
    if shot.isSome:
      gMinePlayerProjectiles.add shot.get
    else:
      notifyStatus("Out of slingshot ammo")
    return true
  let weaponOpt = weaponFromSlot(world, world.selectedSlot)
  if weaponOpt.isNone:
    return false
  let weapon = weaponOpt.get
  var areaX = targetX * 64
  var areaY = targetY * 64
  var areaW = 64
  var areaH = 64
  if weapon.kind == wtDagger:
    areaW = 74
    areaH = 48
    areaX -= 5
    areaY += 8
  let farmerX = int(world.state.farmer.positionX)
  let farmerY = int(world.state.farmer.positionY)
  let facing = world.state.farmer.facing
  var index = 0
  while index < gMineMonsters.len:
    var monster = gMineMonsters[index]
    let box = monster.monsterBox
    let overlaps = box.x < areaX + areaW and box.x + box.w > areaX and
      box.y < areaY + areaH and box.y + box.h > areaY
    if overlaps and monster.health > 0 and not monster.isInvincible:
      let center = monster.center
      let farmer = world.state.farmer
      let effects = farmer.farmerEffects()
      let hit = resolveWeaponHit(
        world.rng, weapon, monster.health,
        monster.resilience, monster.missChance,
        center.x, center.y, farmerX, farmerY, facing,
        attack = farmer.effectiveAttack(),
        luckLevel = farmer.effectiveLuckLevel(),
        attackMultiplier = effects.attackMultiplier,
        critChanceMultiplier = effects.criticalChanceMultiplier,
        critPowerMultiplier = effects.criticalPowerMultiplier,
        knockbackMultiplier = effects.knockbackMultiplier,
        weaponPrecisionMultiplier = effects.weaponPrecisionMultiplier,
        professions = farmer.professions,
        statueBlessing = farmer.buffs.hasStatueOfBlessingsCrit(),
        monsterSlipperiness = monster.slipperiness)
      if hit.critical and world.state.farmer.equipment.trinket.isSome:
        # GameLocation.cs:4726-4731: a critical hit with IridiumSpur applies
        # a Speed +1 buff for GeneralStat seconds.
        let trinket = world.state.farmer.equipment.trinket.get
        let duration = trinketCritSpeedBuffDurationMs(trinket)
        if duration > 0:
          discard world.state.farmer.buffs.applyBuff(Buff(
            id: "iridiumspur", displayName: "Iridium Spur",
            durationMs: duration, totalDurationMs: duration,
            effects: BuffAttributes(speed: 1'f32), visible: true))
      monster.positionX += hit.knockbackX
      monster.positionY += hit.knockbackY
      monster.setInvincible(invulnerabilityMs(weapon.kind))
      if hit.appliedDamage > 0 and monster.stunMs < 50:
        monster.stunMs = 0
      if hit.appliedDamage > 0:
        gTrinketRuntime.onTrinketDamageDealt(hit.appliedDamage)
      if monster.health <= 0:
        gainCombatXp(world, monster.experience)
        addMonsterDrops(world, monster)
        let trinket = world.state.farmer.equipment.trinket
        if trinket.isSome:
          # Parrot Egg: each GoldCoin is one gold in the port.
          world.state.farmer.money +=
            int64(trinketParrotExtraCoins(world.rng, trinket.get))
        applyRingSlay(world)
        # Keep the corpse for the 500 ms fade instead of deleting it at once;
        # updateMineMonsters removes it when deathMs runs out.
        monster.beginDeath()
    gMineMonsters[index] = monster
    inc index
  true

proc addVolcanoMonsterDrops(world: FarmWorld, death: VolcanoMonsterDeath) =
  ## Volcano death loot goes through the same inventory path as the mine's
  ## debris (GameLocation.monsterDrop).
  for entry in death.drops:
    case entry.kind
    of mlkMoney:
      world.state.farmer.money += int64(max(1, entry.count))
    of mlkObject:
      var id = entry.itemId
      if id.startsWith("("):
        let close = id.find(')')
        if close > 0:
          id = id[close + 1 .. ^1]
      var item = initItemStack("Object", id, max(1, entry.count))
      let data = world.content.objectById(id)
      if data.isSome:
        item.applyObjectData(data.get)
      discard world.state.farmer.inventory.add(item)
    of mlkWeapon:
      discard world.state.farmer.inventory.add(
        initItemStack("MeleeWeapon", entry.itemId, max(1, entry.count)))

proc updateVolcanoPlayerProjectiles(world: FarmWorld, dtMs: int) =
  ## Advance slingshot shots on a Volcano floor and resolve them against the
  ## Volcano monsters. Same damageMonster core as the mine
  ## (BasicProjectile.cs:184-247); Volcano monsters have no death animation, so
  ## a kill grants XP/drops immediately and removes the monster.
  ## Limitation: only slingshot shots reach this list today. Trinket shots
  ## (Magic Quiver / Ice Orb) are still spawned against the mine's monster list
  ## by tickTrinketEffects, so they do not fire inside the Volcano.
  updatePlayerProjectiles(gVolcanoPlayerProjectiles, dtMs)
  var pIndex = 0
  while pIndex < gVolcanoPlayerProjectiles.len:
    var projectile = gVolcanoPlayerProjectiles[pIndex]
    if not projectile.alive:
      gVolcanoPlayerProjectiles.delete(pIndex)
      continue
    var mIndex = 0
    while mIndex < gVolcanoMonsters.len and projectile.alive:
      var monster = gVolcanoMonsters[mIndex]
      if not monster.dead and monster.health > 0:
        let box = monster.volcanoMonsterBox
        if projectile.playerProjectileHitsBox(box.x, box.y, box.w, box.h):
          if monster.kind == vmSpiker:
            # Spiker.cs:92-95: even a projectile hit returns -1.
            discard
          elif monster.kind == vmLavaLurk and monster.submerged:
            discard  # LavaLurk.cs:250-256
          else:
            let reduced = max(1, projectile.damage - monster.resilience)
            monster.health -= reduced
            if monster.health <= 0:
              monster.dead = true
              let death = volcanoMonsterDeath(
                monster, world.rng,
                slimeHutchBuilt = "slimeHutchBuilt" in
                                  world.state.farmer.mail.received)
              gainCombatXp(world, death.xp)
              addVolcanoMonsterDrops(world, death)
              applyRingSlay(world)
              gVolcanoMonsters.delete(mIndex)
              projectile.pierceHit()
              continue          # the next monster shifted into mIndex
            gVolcanoMonsters[mIndex] = monster
          projectile.pierceHit()
      inc mIndex
    if projectile.alive:
      gVolcanoPlayerProjectiles[pIndex] = projectile
      inc pIndex
    else:
      gVolcanoPlayerProjectiles.delete(pIndex)

proc updateVolcanoTrinketProjectiles*(world: FarmWorld, dtMs: int) =
  ## Magic Quiver / Ice Orb shots inside the Volcano. The trinket list is
  ## shared with the mine (gMinePlayerProjectiles), so the shots spawned by
  ## tickTrinketEffects against the Volcano targets are advanced and resolved
  ## here against the Volcano monsters; the Volcano has no death animation and
  ## grants XP/drops immediately, like updateVolcanoPlayerProjectiles.
  updatePlayerProjectiles(gMinePlayerProjectiles, dtMs)
  var pIndex = 0
  while pIndex < gMinePlayerProjectiles.len:
    var projectile = gMinePlayerProjectiles[pIndex]
    if not projectile.alive:
      gMinePlayerProjectiles.delete(pIndex)
      continue
    var mIndex = 0
    while mIndex < gVolcanoMonsters.len and projectile.alive:
      var monster = gVolcanoMonsters[mIndex]
      if not monster.dead and monster.health > 0:
        let box = monster.volcanoMonsterBox
        if projectile.playerProjectileHitsBox(box.x, box.y, box.w, box.h):
          if monster.kind == vmSpiker:
            # Spiker.cs:92-95: even a projectile hit returns -1.
            discard
          elif monster.kind == vmLavaLurk and monster.submerged:
            discard  # LavaLurk.cs:250-256
          elif projectile.kind == ppkIceOrb:
            # DebuffingProjectile.cs:148-162: keep the longer freeze.
            if monster.stunMs < projectile.freezeMs - 1000:
              monster.stunMs = projectile.freezeMs
            gVolcanoMonsters[mIndex] = monster
            projectile.pierceHit()
          else:
            let reduced = max(1, projectile.damage - monster.resilience)
            monster.health -= reduced
            if gTrinketRuntime.kind == tkFairyBox:
              gTrinketRuntime.onTrinketDamageDealt(reduced)
            if monster.health <= 0:
              monster.dead = true
              let death = volcanoMonsterDeath(
                monster, world.rng,
                slimeHutchBuilt = "slimeHutchBuilt" in
                                  world.state.farmer.mail.received)
              gainCombatXp(world, death.xp)
              addVolcanoMonsterDrops(world, death)
              applyRingSlay(world)
              gVolcanoMonsters.delete(mIndex)
              projectile.pierceHit()
              continue          # the next monster shifted into mIndex
            gVolcanoMonsters[mIndex] = monster
            projectile.pierceHit()
      inc mIndex
    if projectile.alive:
      gMinePlayerProjectiles[pIndex] = projectile
      inc pIndex
    else:
      gMinePlayerProjectiles.delete(pIndex)

proc updateVolcanoMonsters*(world: FarmWorld, dtMs: int) =
  ## Per-tick Volcano monster AI, projectiles, contact and bomb damage. Mirrors
  ## updateMineMonsters; rules live in sim/volcano.
  if not gVolcanoActive:
    return
  tickInvulnerability(gPlayerInvulnerabilityMs, dtMs)
  let farmerX = int(world.state.farmer.positionX)
  let farmerY = int(world.state.farmer.positionY)
  var index = 0
  while index < gVolcanoMonsters.len:
    var monster = gVolcanoMonsters[index]
    let tick = updateVolcanoMonsterAI(
      monster, dtMs, farmerX, farmerY, gVolcanoLayout, gVolcanoMonsterRng,
      gVolcanoProjectiles)
    if tick.exploded:
      if monster.hotHeadBombHits(farmerX, farmerY):
        # HotHead.DropBomb (HotHead.cs:69-113): the bomb's owner is the last
        # attacker, so the farmer takes the explosion damage.
        let hit = farmerTakeDamage(
          world.rng, world.state.farmer.health, monster.damageToFarmer,
          defense = world.state.farmer.effectiveDefense(),
          invulnerabilityMs = gPlayerInvulnerabilityMs,
          bookDefense = if world.state.farmer.playerStats.getOrDefault(
                             "Book_Defense") != 0: 1 else: 0)
        if hit.died:
          applyMineDeath(world)
      # The same blast damages monsters inside bombRadius 2 (the
      # TemporaryAnimatedSprite end behaviour calls GameLocation.explode ->
      # damageMonster). Spiker's takeDamage returns -1 and a submerged Lava
      # Lurk ignores it, both through takeVolcanoMonsterDamage. Remove the
      # exploder first so indices stay valid, then walk backwards.
      let bomb = monster
      gVolcanoMonsters.delete(index)
      var bombIndex = gVolcanoMonsters.len - 1
      while bombIndex >= 0:
        var other = gVolcanoMonsters[bombIndex]
        if other.invincibleMs <= 0 and bomb.hotHeadBombHitsMonster(other):
          discard takeVolcanoMonsterDamage(other, bomb.damageToFarmer, true,
                                           0.0, world.rng)
          if other.dead:
            let death = volcanoMonsterDeath(
              other, world.rng,
              slimeHutchBuilt = "slimeHutchBuilt" in
                                world.state.farmer.mail.received)
            gainCombatXp(world, death.xp)
            addVolcanoMonsterDrops(world, death)
            applyRingSlay(world)
            gVolcanoMonsters.delete(bombIndex)
          else:
            gVolcanoMonsters[bombIndex] = other
        dec bombIndex
      continue
    if monster.dead or monster.health <= 0:
      gVolcanoMonsters.delete(index)
      continue
    let box = monster.volcanoMonsterBox
    let overlapsFarmer = box.x < farmerX + 48 and box.x + box.w > farmerX and
      box.y < farmerY + 32 and box.y + box.h > farmerY
    if overlapsFarmer and monster.damageToFarmer > 0 and
       gPlayerInvulnerabilityMs <= 0:
      let raw = contactDamage(world.rng, monster.damageToFarmer)
      let hit = farmerTakeDamage(
        world.rng, world.state.farmer.health, raw,
        defense = world.state.farmer.effectiveDefense(),
        invulnerabilityMs = gPlayerInvulnerabilityMs,
        bookDefense = if world.state.farmer.playerStats.getOrDefault(
                           "Book_Defense") != 0: 1 else: 0)
      if hit.died:
        gVolcanoMonsters.delete(index)
        applyMineDeath(world)
        continue
    gVolcanoMonsters[index] = monster
    inc index
  updateProjectiles(gVolcanoProjectiles, dtMs)
  var projectileIndex = 0
  while projectileIndex < gVolcanoProjectiles.len:
    let projectile = gVolcanoProjectiles[projectileIndex]
    if gPlayerInvulnerabilityMs <= 0 and
       projectileHitsFarmer(projectile, farmerX, farmerY):
      let hit = farmerTakeDamage(
        world.rng, world.state.farmer.health, max(1, projectile.damage),
        defense = world.state.farmer.effectiveDefense(),
        invulnerabilityMs = gPlayerInvulnerabilityMs,
        bookDefense = if world.state.farmer.playerStats.getOrDefault(
                           "Book_Defense") != 0: 1 else: 0)
      if hit.died:
        applyMineDeath(world)
      gVolcanoProjectiles.delete(projectileIndex)
      continue
    inc projectileIndex
  updateVolcanoPlayerProjectiles(world, dtMs)
  tickTrinketEffects(world, dtMs)
  updateVolcanoTrinketProjectiles(world, dtMs)

proc attackVolcanoMonsters*(world: FarmWorld, targetX, targetY: int): bool =
  ## Melee hit on the Volcano monsters in front of the farmer. Same weapon
  ## area as attackMineMonsters (MeleeWeapon.cs:694-800).
  if not gVolcanoActive:
    return false
  let selected = world.selectedItem
  if selected.isSome and selected.get.isSlingshot():
    # Slingshot.cs:120-167: a selected slingshot fires instead of swinging.
    let effects = world.state.farmer.farmerEffects()
    let shot = fireSlingshot(
      world.state.farmer.inventory, selected.get,
      int(world.state.farmer.positionX), int(world.state.farmer.positionY),
      targetX, targetY, world.rng, effects.attackMultiplier,
      effects.weaponSpeedMultiplier)
    if shot.isSome:
      gVolcanoPlayerProjectiles.add shot.get
    else:
      notifyStatus("Out of slingshot ammo")
    return true
  let weaponOpt = weaponFromSlot(world, world.selectedSlot)
  if weaponOpt.isNone:
    return false
  let weapon = weaponOpt.get
  var areaX = targetX * 64
  var areaY = targetY * 64
  var areaW = 64
  var areaH = 64
  if weapon.kind == wtDagger:
    areaW = 74
    areaH = 48
    areaX -= 5
    areaY += 8
  let farmerX = int(world.state.farmer.positionX)
  let farmerY = int(world.state.farmer.positionY)
  let facing = world.state.farmer.facing
  var index = 0
  while index < gVolcanoMonsters.len:
    var monster = gVolcanoMonsters[index]
    let box = monster.volcanoMonsterBox
    let overlaps = box.x < areaX + areaW and box.x + box.w > areaX and
      box.y < areaY + areaH and box.y + box.h > areaY
    # Spiker is immune to every hit source (Spiker.cs:92-95) and a submerged
    # Lava Lurk ignores damage (LavaLurk.cs:250-256).
    if overlaps and not monster.dead and monster.invincibleMs <= 0 and
       monster.kind != vmSpiker and not monster.submerged:
      let center = monster.volcanoMonsterCenter
      let farmer = world.state.farmer
      let effects = farmer.farmerEffects()
      let hit = resolveWeaponHit(
        world.rng, weapon, monster.health,
        monster.resilience, monster.missChance,
        center.x, center.y, farmerX, farmerY, facing,
        attack = farmer.effectiveAttack(),
        luckLevel = farmer.effectiveLuckLevel(),
        attackMultiplier = effects.attackMultiplier,
        critChanceMultiplier = effects.criticalChanceMultiplier,
        critPowerMultiplier = effects.criticalPowerMultiplier,
        knockbackMultiplier = effects.knockbackMultiplier,
        weaponPrecisionMultiplier = effects.weaponPrecisionMultiplier,
        professions = farmer.professions,
        statueBlessing = farmer.buffs.hasStatueOfBlessingsCrit())
      monster.positionX += hit.knockbackX
      monster.positionY += hit.knockbackY
      monster.invincibleMs = invulnerabilityMs(weapon.kind)
      if monster.kind == vmHotHead and monster.hotHeadFuseMs < 0 and
         monster.health < 25:
        monster.hotHeadFuseMs = 2400
        monster.angry = true
        monster.speed = 5
      if monster.health <= 0 and not monster.dead:
        monster.dead = true
        let death = volcanoMonsterDeath(
          monster, world.rng,
          slimeHutchBuilt = "slimeHutchBuilt" in
                            world.state.farmer.mail.received)
        gainCombatXp(world, death.xp)
        addVolcanoMonsterDrops(world, death)
        applyRingSlay(world)
    gVolcanoMonsters[index] = monster
    inc index
  true

proc spawnVolcanoSentry*(world: FarmWorld, x, y: int) =
  ## BreakableContainer.cs:578/:651 adds a DwarvishSentry at the barrel tile.
  var monster: VolcanoMonsterState
  if world.content.monsters.hasKey("Dwarvish Sentry"):
    var data = world.content.monsters["Dwarvish Sentry"]
    data.applyMineBottomBonus(gVolcanoMonsterRng,
                              world.state.timesReachedMineBottom)
    monster = initVolcanoMonster(vmDwarvishSentry, data, x, y,
                                 gVolcanoMonsterRng)
  else:
    monster = VolcanoMonsterState(kind: vmDwarvishSentry,
                                  dataName: "Dwarvish Sentry",
                                  positionX: float32(x * 64),
                                  positionY: float32(y * 64),
                                  sentryPauseMs: 10000, health: 1,
                                  maxHealth: 1)
  gVolcanoMonsters.add monster


proc handleMineAction*(world: FarmWorld, x, y: int): bool =
  ## Resolves the Buildings tile in front of the farmer through the pure mine
  ## switch and applies the MVP state effects (no monsters, no chests).
  ## Returns true when the tile was a mine tile.
  let action = mineActionAt(x, y)
  case action
  of maNone:
    return false
  of maElevator:
    # Tile 112 opens MineElevatorMenu both in the lobby and inside a shaft
    # (MineShaft.cs:3066-3071); tickMineElevator owns the pad until it closes.
    gMineState.openElevatorMenu()
    emitSfx(sfxSelect)
  of maExit:
    if gMineFloorActive and gMineState.mineLevel > MineBottomLevel:
      # ExitMine_Leave in the Skull Cavern warps back to the little cave
      # (GameLocation.cs:12411-12423: SkullCave 3,4 facing down).
      beginWarp(locationSkullCave, 3, 4, sfxDoorClose)
    elif gMineFloorActive:
      enterMineLevel(world, 0)
    else:
      # The lobby exits are Warp tiles to Mountain (Maps/Mine Warp property);
      # Mountain is not a ported location, so log instead of warping.
      hostLog("mine: exit requested; Mountain is not a ported location")
      notifyStatus("Leave mine (Mountain not available)")
  of maLadderDown:
    enterMineLevel(world, gMineState.mineLevel + 1)
  of maShaftPrompt:
    let fall = rollShaftFall(gMineState.mineLevel,
                             world.state.uniqueIdForThisGame,
                             world.state.daysPlayed)
    hostLog("mine: shaft fall " & $fall.levelsDown & " levels, health cost " &
            $fall.healthCost)
    enterMineLevel(world, gMineState.mineLevel + fall.levelsDown)
  of maCoalCart:
    # MineShaft.cs:3097-3105: open the cart once, drop its coal and consume
    # one cart from the level's permanent data.
    let cart = openCoalCart(gMineState, gMineState.mineLevel)
    if cart.opened:
      emitSfx(sfxShip)
      for itemId in cart.loot:
        discard world.state.farmer.inventory.add(
          initItemStack("Object", itemId, 1))
      notifyStatus("The coal cart spills its coal.")
    else:
      notifyStatus("The coal cart is empty.")
  of maChallengeStatue:
    hostLog("mine: challenge statue (Skull Cavern only)")
  true

proc loadMineProgress*(save: GameSave) =
  ## Seeds the host mine state from the typed save fields (SaveGame.cs:177-185,
  ## Farmer.cs:1230-1240, :1507-1512) at boot.
  gMineState.lowestLevelReached = save.mineLowestLevelReached
  gMineState.deepestMineLevel = save.deepestMineLevel
  gMineState.timesReachedMineBottom = save.timesReachedMineBottom
  gMineState.permanentMineChanges = initTable[int, MineInfo]()
  for level, info in save.minePermanentChanges:
    gMineState.permanentMineChanges[level] = info
  gMineState.mineLevel = 0
  gMineFloorActive = false

proc storeMineProgress*(save: var GameSave) =
  ## Writes the host mine state back into the typed save fields before
  ## serialization. Deep-copies the table so the save never shares its backing
  ## sequence with the runtime state.
  save.mineLowestLevelReached = gMineState.lowestLevelReached
  save.deepestMineLevel = gMineState.deepestMineLevel
  save.timesReachedMineBottom = gMineState.timesReachedMineBottom
  save.minePermanentChanges = initTable[int, MineInfo]()
  for level, info in gMineState.permanentMineChanges:
    save.minePermanentChanges[level] = info
