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

import std/options
import ../content/[map, warps]
import ../render/scene
import ../sim/[calendar, collision, resources, types, world]
from ../sim/movement import warpLookahead
import ./services

type
  LocationKind* = enum
    locationFarm
    locationFarmHouse
    locationBusStop
    locationTown
    locationSeedShop
    locationFarmCave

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

const
  FadeStep* = 16

var
  ## Resolved by the host in sdvInit: HEN does not mount /app_home for a
  ## fake-package title, so this becomes the absolute USRDIR/assets path.
  AssetRoot* = "/app_home/assets"
  gLocation* = locationFarm
  gWarps*: array[LocationKind, seq[MapWarp]]
  gFarmMap*: GameMap
  gHouseMap*: GameMap
  gBusMap*: GameMap
  gTownMap*: GameMap
  gSeedShopMap*: GameMap
  gFarmCaveMap*: GameMap
  gView*: FarmView
  gError* = ""
  gFade* = 0
  gFadeDirection* = 0
  gPendingWarp*: Option[WarpEntry]
  gWarpArmed* = true
  gStepDistance* = 0.0'f32
  gLastTouchTileX* = -1
  gLastTouchTileY* = -1
  locationHooks*: LocationHooks

proc locationName*(location: LocationKind): string =
  case location
  of locationFarm: "Farm"
  of locationFarmHouse: "FarmHouse"
  of locationBusStop: "Bus Stop"
  of locationTown: "Town"
  of locationSeedShop: "Pierre's"
  of locationFarmCave: "FarmCave"

proc locationFromName*(name: string): Option[LocationKind] =
  case name
  of "Farm": some(locationFarm)
  of "FarmHouse": some(locationFarmHouse)
  of "BusStop": some(locationBusStop)
  of "Town": some(locationTown)
  of "SeedShop": some(locationSeedShop)
  of "FarmCave": some(locationFarmCave)
  else: none(LocationKind)

proc mapFor*(location: LocationKind): GameMap =
  case location
  of locationFarm: gFarmMap
  of locationFarmHouse: gHouseMap
  of locationBusStop: gBusMap
  of locationTown: gTownMap
  of locationSeedShop: gSeedShopMap
  of locationFarmCave: gFarmCaveMap

proc ensureLocationMap*(location: LocationKind) =
  ## Town is already close to the PS3's 128 MiB heap limit during startup.
  ## SeedShop is only needed after a successful door action, so defer its
  ## JSON/property-table allocation until then instead of penalizing every
  ## Farm/Town boot.
  if location == locationSeedShop and gSeedShopMap.width == 0:
    gSeedShopMap = loadMap(AssetRoot & "/maps/SeedShop.json")
    gWarps[locationSeedShop] = warps.parseWarps(gSeedShopMap)
    hostLog("seed shop map parsed")

proc safeSpawn*(map: GameMap, x, y, fallbackX, fallbackY: int):
    tuple[x, y: int] =
  if map.isRectPassable(farmerBox(x, y)):
    return (x, y)
  if map.isRectPassable(farmerBox(fallbackX, fallbackY)):
    return (fallbackX, fallbackY)
  (x, y)

proc defaultSpawn*(location: LocationKind): tuple[x, y: int] =
  case location
  of locationFarm: (64 * 64, 16 * 64)
  of locationFarmHouse: (3 * 64, 11 * 64)
  of locationBusStop: (11 * 64, 23 * 64)
  of locationTown: (0, 54 * 64)
  of locationSeedShop: (6 * 64, 29 * 64)
  of locationFarmCave: (8 * 64, 11 * 64)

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
  ensureLocationMap(location)
  gLocation = location
  hostPump()
  hostLog("location " & locationName(location))
  world.map = mapFor(location)
  # GameLocation.loadObjects only runs from the map constructor, never when a
  # location is restored from XML (GameLocation.cs:1549-1566). The port mirrors
  # that with objectsLoaded: a save with a Farm node keeps exactly the litter
  # it had, and only a brand-new Farm gets the Paths spawn.
  if location == locationFarm and not world.state.farm.objectsLoaded:
    world.state.farm.objects = spawnPathsLitter(
      world.map, world.state.date.season, world.rng)
    world.state.farm.objectsLoaded = true
    hostLog("farm litter spawned: " & $world.state.farm.objects.len)
  let fallback = defaultSpawn(location)
  let spawn = safeSpawn(world.map, spawnX, spawnY,
                        fallback.x, fallback.y)
  world.state.farmer.positionX = float32(spawn.x)
  world.state.farmer.positionY = float32(spawn.y)
  if not initial:
    world.state.farmer.facing = 2
  let farmLike = location == locationFarm or
    location == locationFarmHouse
  let indoor = location == locationFarmHouse or
    location == locationSeedShop or location == locationFarmCave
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
                                 else: seasonName(world.state.date.season)))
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

proc rebindSeasonalView*(world: FarmWorld, initial: bool) =
  ## B2: recompose the texture bank for the CURRENT season without a warp.
  ## useLocation already does this on entry; day advance and sleep must do it
  ## too, otherwise crossing spring->summer shows stale seasonal sheets until
  ## the next door transition (useLocation).
  let farmLike = gLocation == locationFarm or gLocation == locationFarmHouse
  let indoor = gLocation == locationFarmHouse or gLocation == locationSeedShop
  # Release the previous bank before allocating the new one so warping between
  # large seasonal maps never peaks above the 128 MiB PS3 heap.
  gView = default(FarmView)
  gView = loadFarmView(AssetRoot, world.map,
                       indoor = indoor,
                       farmer = world.state.farmer,
                       mapSlotStart = (if farmLike: 2 else: 1),
                       loadFarmTextures = farmLike,
                       season = (if indoor: ""
                                 else: seasonName(world.state.date.season)))
  if gView.error.len > 0:
    gError = gView.error
  presentView(gView)
  refreshMusicHook()

proc doorAhead*(world: FarmWorld): bool =
  if gLocation != locationFarmHouse and gLocation != locationFarm:
    return false
  let target = frontTile(int(world.state.farmer.positionX),
                         int(world.state.farmer.positionY),
                         world.facing)
  if gLocation == locationFarmHouse:
    target.x in 2 .. 4 and target.y in 10 .. 11 and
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

proc beginDoorWarp*() =
  if gLocation == locationFarmHouse:
    beginWarp(locationFarm, 64, 15, sfxDoorOpen)
  elif gLocation == locationFarm:
    beginWarp(locationFarmHouse, 3, 11, sfxDoorOpen)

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
    useLocation(world, locationSeedShop, 6 * 64, 29 * 64)
  of locationSeedShop:
    useLocation(world, locationFarmCave, 8 * 64, 11 * 64)
  of locationFarmCave:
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

proc tryMapWarp*(world: FarmWorld, input: PlayerInput): bool =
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
      beginWarp(target.get, found.get.targetX, found.get.targetY,
                sfxDoorClose)
      return true
  false
