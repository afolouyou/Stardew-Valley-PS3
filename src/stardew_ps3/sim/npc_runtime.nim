## NPC runtime registry for the PS3 port (Wave 2 integration).
##
## Owns the live NpcEntity list and wires it into FarmWorld's ten-minute
## handler so schedules advance alongside the game clock. Presentation-free:
## callers in ps3_main read npcAt() for draw/collision and never touch the
## entity internals directly.
##
## Design notes vs vanilla:
## - Game1.AddNPCs iterates SpawnIfMissing per location on entry
##   (Game1.cs:7425); here we pre-spawn every scheduled character once at boot
##   and let updateNpc gate movement by timeOfDay instead of re-entering
##   locations. Interiors (Saloon, Blacksmith, MarnieBarn, ...) are ordinary
##   schedule targets: spawn does not filter by home region, and collision /
##   draw queries are scoped to each entity's current map.
## - Vanilla routes cross-map hops through getLocationRoute warp chains
##   (NPC.cs:5343-5446). The port teleports on cross-location entries because
##   only five maps are loaded simultaneously; see sim/npc.nim header.
## - Collision participation is opt-in per tile: the player's pathfinder and
##   the renderer both consult npcBlocksTile(), which mirrors how
##   GameLocation.isCollidingPosition tests NPC bounding boxes
##   (GameLocation.cs:2739) rather than letting NPCs occupy arbitrary space.

import std/[options, sets, tables]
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
    ## Inputs of NPC.TryLoadSchedule's key search (day, hearts, mail, weather).
    ## The season is kept in sync with `season` on every spawn; the rest is
    ## set by the host when it knows the save state (tests set it directly).
    dayContext*: npcdoc.ScheduleDayContext
    ## Per-NPC heart levels used by the <day>_<hearts> / <dow>_<hearts>
    ## schedule keys (NPC.cs:5800-5900).
    heartsByNpc*: Table[string, int]
    ## Names whose friendship is Married, for the marriage_* schedule keys.
    marriedNpcs*: HashSet[string]
    ## Which CommunityCenter map the schedules should target. The three
    ## variants are separate port rows but share one vanilla map name, so the
    ## host sets this from CommunityCenter.updateMap (default: the ruined map).
    communityCenterLocation*: string
    ## Extra Home-condition inputs (NPC.ReadNpcHomeData ->
    ## GameStateQuery.CheckConditions, NPC.cs:851-866) beyond date/mail/hearts:
    ## the other two mail containers, per-NPC relationship types, the festival
    ## calendar and the clock-derived DAYS_PLAYED/TIME/GREEN_RAIN values. The
    ## host fills them from the save; an absent value keeps the clause false.
    homeMailbox*: HashSet[string]
    homeMailTomorrow*: HashSet[string]
    friendshipRelationships*: Table[string, HashSet[string]]
    festivalKeys*: HashSet[string]
    daysPlayed*: int
    timeOfDay*: int
    greenRainTomorrow*: bool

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
    # `finished` only means the day's schedule has no more entries (the NPC
    # went to bed or stands at Home); the character is still present, drawn
    # and interactable, so it must stay in the spatial index. Dropping it made
    # Krobus/Dwarf vanish for talk-shop purposes after the first clock tick.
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
  result.communityCenterLocation = "CommunityCenter_Ruins"
  result.dayContext = npcdoc.ScheduleDayContext(dayOfMonth: 1, year: 1)
  result.heartsByNpc = initTable[string, int]()
  result.marriedNpcs = initHashSet[string]()
  result.homeMailbox = initHashSet[string]()
  result.homeMailTomorrow = initHashSet[string]()
  result.friendshipRelationships = initTable[string, HashSet[string]]()
  result.festivalKeys = initHashSet[string]()

proc spawnCharacters*(runtime: NpcRuntime,
                      characters: seq[npcdoc.CharacterData],
                      season: Season) =
  ## Create one NpcEntity per character that has a usable schedule for the
  ## given season. Home location is not a filter: interiors (Saloon,
  ## Blacksmith, MarnieBarn, ...) host most villagers during the day, and the
  ## runtime scopes collision/draw by each entity's current map anyway. A
  ## character with no parseable entries is skipped (no position to stand on).
  ##
  ## Schedule map names are translated to the port's registered locations
  ## here (AnimalShop -> MarnieBarn, CommunityCenter -> the live variant, ...)
  ## because the raw scripts use the original map names.
  runtime.characters = characters
  runtime.season = season
  runtime.lastUpdateTime = -1
  runtime.entities.setLen(0)
  for character in characters:
    # A character whose sheet could not be packed (explicit atlas -1) would
    # sample garbage from the atlas; vanilla simply has no drawable sprite for
    # those either, so keep them out of the registry.
    if not character.hasArt:
      continue
    var day = runtime.dayContext
    day.season = season
    day.hearts = runtime.heartsByNpc.getOrDefault(character.name, 0)
    day.married = character.name in runtime.marriedNpcs
    var parsed = parseScheduleForSeason(character, season, day)
    if parsed.entries.len == 0:
      # No schedule for today: vanilla keeps the NPC on its CharacterData.Home
      # map/tile (NPC.ReadNpcHomeData, NPC.cs:851-866). This is what makes
      # Krobus stand in the Sewer, the Dwarf in the Mine, Gunther in the
      # museum and the Wizard in WizardHouse; without it they never existed in
      # the registry at all. Conditional rows are evaluated against the day
      # context (mail/date); an unsupported condition falls through to the
      # next row, exactly like ReadNpcHomeData skipping it.
      var homeCtx = npcdoc.HomeContext(
        date: GameDate(day: day.dayOfMonth, season: season, year: day.year),
        mailReceived: day.mailReceived,
        mailboxMail: runtime.homeMailbox,
        tomorrowMail: runtime.homeMailTomorrow,
        friendshipRelationships: runtime.friendshipRelationships,
        festivalKeys: runtime.festivalKeys,
        daysPlayed: runtime.daysPlayed,
        timeOfDay: runtime.timeOfDay,
        greenRainTomorrow: runtime.greenRainTomorrow,
        targetLocation: day.targetLocation,
        weather: (if day.raining: "Rain" else: "Sunny"))
      # Passive festivals active today feed IS_PASSIVE_FESTIVAL_TODAY; the
      # "open" variant depends on the clock window and stays unknown here.
      for passive in day.passiveFestivals:
        homeCtx.passiveFestivalsToday.incl passive.id
      # Friendship-backed Home clauses read the same save data as the heart
      # keys: points = hearts * 250 (Farmer.cs:2785-2788) and a name in the
      # table means an entry exists in friendshipData.
      homeCtx.friendshipPoints = initTable[string, int]()
      for name, hearts in runtime.heartsByNpc:
        homeCtx.friendshipPoints[name] = hearts * 250
        homeCtx.metNpcs.incl name
      let home = character.defaultHome(homeCtx)
      if home.isNone:
        continue
      parsed.entries = @[ScheduleEntry(
        time: 0,
        locationName: home.get.location,
        tileX: home.get.tileX,
        tileY: home.get.tileY,
        facing: home.get.direction)]
      parsed.defaultLocation = home.get.location
      parsed.defaultX = home.get.tileX
      parsed.defaultY = home.get.tileY
      parsed.defaultFacing = home.get.direction
    parsed.applyLocationAliases(runtime.communityCenterLocation)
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

proc npcsInLocation*(runtime: NpcRuntime, location: string): seq[int] =
  ## Spawn-order indices of every live NPC standing in `location`, in spawn
  ## order. The interior dialogue/draw path filters on this instead of scanning
  ## all entities per frame.
  for i, entity in runtime.entities:
    if entity.locationName == location:
      result.add i

proc npcCountInLocation*(runtime: NpcRuntime, location: string): int =
  for entity in runtime.entities:
    if entity.locationName == location:
      inc result

proc npcByName*(runtime: NpcRuntime, name: string): int =
  ## Spawn-order index of the entity with this internal Data/Characters name,
  ## or -1. Used to reach the shopkeeper/interior NPC without a tile scan.
  for i, entity in runtime.entities:
    if entity.data.name == name:
      return i
  -1

proc updateAll*(runtime: NpcRuntime,
                mapIsPassable: proc(tx, ty: int): bool,
                currentTime: int,
                tileBonus: proc(tx, ty: int): int = nil,
                currentLocation = "") =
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
    updateNpc(entity, mapIsPassable, currentTime, tileBonus, currentLocation)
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
