## NPC runtime registry for the PS3 port (Wave 2 integration).
##
## Owns the live NpcEntity list and wires it into FarmWorld's ten-minute
## handler so schedules advance alongside the game clock. Presentation-free:
## callers in ps3_main read npcAt() for draw/collision and never touch the
## entity internals directly.
##
## Design notes vs vanilla:
## - Game1.AddNPCs iterates SpawnIfMissing per location on entry
##   (Game1.cs:7425); here we pre-spawn every Town character once at boot and
##   let updateNpc gate movement by timeOfDay instead of re-entering locations.
## - Vanilla routes cross-map hops through getLocationRoute warp chains
##   (NPC.cs:5343-5446). The port teleports on cross-location entries because
##   only five maps are loaded simultaneously; see sim/npc.nim header.
## - Collision participation is opt-in per tile: the player's pathfinder and
##   the renderer both consult npcBlocksTile(), which mirrors how
##   GameLocation.isCollidingPosition tests NPC bounding boxes
##   (GameLocation.cs:2739) rather than letting NPCs occupy arbitrary space.

import std/[options, tables]
import ../content/npc as npcdoc
import ./[calendar, npc]

type
  NpcRuntime* = ref object
    entities*: seq[NpcEntity]
    ## Index of each entity's standing tile -> position in entities. Rebuilt
    ## after every schedule tick so lookups stay O(1) without scanning the
    ## whole list per frame. Keys are packed (ty shl 16) or tx like pathfind.
    tileIndex*: Table[int, int]
    ## Same mapping, additionally keyed by the entity's current location.
    ## Tile coordinates alias across maps (a Town NPC at 6,22 must not block
    ## the SeedShop floor), so location-aware collision queries go through
    ## this index instead of the flat one.
    locationTileIndex*: Table[string, int]
    ## Schedule inputs kept so a new day can reset every NPC to its first
    ## entry without asking the caller to reload characters.json.
    characters*: seq[npcdoc.CharacterData]
    season*: Season
    lastUpdateTime*: int

const
  NpcDepthBias* = 0.0024   ## ~24 px / 10000, between CropBias (0.0032) and
                           ## FurnitureBias (-0.0008), so an NPC draws behind
                           ## crops on its own row but in front of furniture,
                           ## matching vanilla's character layer ordering.

proc packTile(x, y: int): int =
  (y shl 16) or x

proc locationTileKey(location: string, x, y: int): string =
  location & ":" & $packTile(x, y)

proc rebuildTileIndex(runtime: NpcRuntime) =
  runtime.tileIndex.clear()
  runtime.locationTileIndex.clear()
  for i, entity in runtime.entities:
    if not entity.finished:
      runtime.tileIndex[packTile(entity.standingTileX,
                                 entity.standingTileY)] = i
      runtime.locationTileIndex[locationTileKey(entity.locationName,
                                                entity.standingTileX,
                                                entity.standingTileY)] = i

proc newNpcRuntime*(): NpcRuntime =
  new(result)
  result.entities = @[]
  result.tileIndex = initTable[int, int]()
  result.locationTileIndex = initTable[string, int]()
  result.lastUpdateTime = -1

proc spawnCharacters*(runtime: NpcRuntime,
                      characters: seq[npcdoc.CharacterData],
                      season: Season) =
  ## Create one NpcEntity per character whose home/default location is Town,
  ## resolving today's schedule for the given season. Characters outside Town
  ## are skipped: their sprites are not staged and their schedules reference
  ## unimplemented maps (Mountain, Forest, Beach), so spawning them would put
  ## invisible blockers around the farm.
  runtime.characters = characters
  runtime.season = season
  runtime.lastUpdateTime = -1
  runtime.entities.setLen(0)
  for character in characters:
    if character.homeLocation != "Town":
      continue
    let parsed = parseScheduleForSeason(character, season)
    if parsed.entries.len == 0:
      continue
    runtime.entities.add newNpcEntity(character, parsed)
  runtime.rebuildTileIndex()

proc npcCount*(runtime: NpcRuntime): int =
  runtime.entities.len

proc npcAt*(runtime: NpcRuntime, index: int): Option[NpcEntity] =
  if index < 0 or index >= runtime.entities.len:
    return none(NpcEntity)
  some(runtime.entities[index])

proc npcBlocking*(runtime: NpcRuntime, tx, ty: int): Option[NpcEntity] =
  ## The NPC whose standing tile equals (tx, ty), if any. Used by collision
  ## and interaction so exactly one blocker exists per tile even when two
  ## entities momentarily overlap during a teleport.
  let found = runtime.tileIndex.getOrDefault(packTile(tx, ty), -1)
  if found < 0:
    return none(NpcEntity)
  npcAt(runtime, found)

proc npcBlocking*(runtime: NpcRuntime, location: string,
                  tx, ty: int): Option[NpcEntity] =
  ## Location-aware variant. Tile coordinates alias across maps, so the flat
  ## index must never be used while the player is outside the NPC's map.
  let found = runtime.locationTileIndex.getOrDefault(
    locationTileKey(location, tx, ty), -1)
  if found < 0:
    return none(NpcEntity)
  npcAt(runtime, found)

proc npcBlocksTile*(runtime: NpcRuntime, tx, ty: int): bool =
  runtime.npcBlocking(tx, ty).isSome

proc npcBlocksTile*(runtime: NpcRuntime, location: string,
                    tx, ty: int): bool =
  runtime.npcBlocking(location, tx, ty).isSome

proc npcAtTile*(runtime: NpcRuntime, location: string,
                tx, ty: int): int =
  ## Spawn-order index of the NPC standing on (tx, ty) in `location`, or -1.
  ## Same location scoping as npcBlocking(location): tile coordinates alias
  ## across maps, so a Town NPC at (6,22) must not answer for SeedShop's
  ## (6,22). The dialogue trigger reads this index.
  runtime.locationTileIndex.getOrDefault(
    locationTileKey(location, tx, ty), -1)

proc updateAll*(runtime: NpcRuntime,
                mapIsPassable: proc(tx, ty: int): bool,
                currentTime: int,
                tileBonus: proc(tx, ty: int): int = nil) =
  ## Pull every live NPC's next due schedule entry, then refresh the spatial
  ## index. Called once per ten-minute clock step, exactly where vanilla runs
  ## performTenMinuteClockUpdate -> UpdateCharacters (Game1.cs:5882-6023).
  ## `tileBonus` threads the map's terrain preference into each route search
  ## (PathFindController.cs:539-548); nil keeps ties broken by Manhattan
  ## order alone.
  ##
  ## A backwards clock step is the new-day reset (the clock jumps from 2600
  ## back to 600). Without rewinding the schedules here every NPC stays
  ## finished after the first sleep and the town freezes.
  if runtime.lastUpdateTime >= 0 and currentTime < runtime.lastUpdateTime:
    runtime.spawnCharacters(runtime.characters, runtime.season)
  runtime.lastUpdateTime = currentTime
  for entity in runtime.entities.mitems:
    updateNpc(entity, mapIsPassable, currentTime, tileBonus)
  runtime.rebuildTileIndex()

proc walkAll*(runtime: NpcRuntime) =
  ## One per-frame pixel walk for every live NPC, then refresh the spatial
  ## index so collision and interaction read the tile the NPC stands on right
  ## now. Vanilla runs controller.moveCharacter -> Character.MovePosition
  ## every frame (PathFindController.cs:163, Character.cs:822+); the port's
  ## equivalent lives on the fixed-step frame loop.
  for entity in runtime.entities.mitems:
    entity.walkFrame()
  runtime.rebuildTileIndex()

proc respawnForSeason*(runtime: NpcRuntime,
                       characters: seq[npcdoc.CharacterData],
                       season: Season) =
  ## Reset schedules after crossing a season boundary so NPCs pick up their
  ## per-season scripts (Abigail's spring/summer/fall/winter buckets).
  runtime.spawnCharacters(characters, season)
