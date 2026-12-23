## Thin NPC integration facade for the PS3 console entry point (Wave 2).
##
## ps3_main.nim must NOT import sim/npc_runtime or content/npc directly: both
## transitively pull std/tables into scope, whose operator overloads break the
## implicit int->cint coercion that drawShopMenu/drawHud/sdvFrame rely on. This
## module owns those imports and exposes only primitives (int, string, bool,
## opaque handles) so the caller stays ABI-clean.
##
## Contract:
## - Handle is an opaque int; 0 means "no runtime" / invalid index.
## - Every accessor takes the handle first; the facade resolves it internally.
## - Draw/collision/tick all go through here; nothing else touches entities.
## - Season change calls respawnForSeason via npcRespawnForSeason.

import std/[json, options, sets, tables]
import ../content/npc as npcdoc
import ./[calendar, npc, npc_runtime]

type
  NpcHandle* = distinct int   ## Opaque reference to a live NpcRuntime.

var
  gRuntimes: seq[NpcRuntime]  ## Indexed by handle value.

proc allocRuntime(): NpcHandle =
  let idx = gRuntimes.len
  gRuntimes.add newNpcRuntime()
  NpcHandle(idx)

proc resolve(handle: NpcHandle): NpcRuntime =
  let idx = int(handle)
  if idx < 0 or idx >= gRuntimes.len:
    return nil
  gRuntimes[idx]

# --- lifecycle ---------------------------------------------------------------

proc npcCreate*(): NpcHandle =
  ## Allocate a fresh empty runtime registry. Returns handle 0+.
  allocRuntime()

proc npcDestroy*(handle: NpcHandle) =
  ## Drop the registry. Safe to call with an invalid handle.
  let idx = int(handle)
  if idx >= 0 and idx < gRuntimes.len:
    gRuntimes[idx] = nil

proc npcSpawnCharacters*(handle: NpcHandle,
                         charactersPath: string,
                         season: int): int =
  ## Load Data/Characters JSON from `charactersPath`, spawn every character
  ## with a usable schedule for `season` (0=Spring..3=Winter), and return the
  ## number of live NPCs. Home region is not a filter: interior maps are
  ## normal schedule targets.
  ##
  ## Reading the JSON file happens inside this facade so ps3_main never sees
  ## std/json either. Missing/unreadable file yields 0 spawned, not a crash.
  let runtime = resolve(handle)
  if runtime.isNil:
    return 0
  var parsed: seq[npcdoc.CharacterData] = @[]
  try:
    let root = parseFile(charactersPath)
    parsed = npcdoc.loadCharactersJson(root)
  except CatchableError:
    parsed = @[]
  runtime.spawnCharacters(parsed, seasonFromSaveIndex(season))
  runtime.npcCount()

proc npcRespawnForSeason*(handle: NpcHandle,
                          charactersPath: string,
                          season: int): int =
  ## Reset schedules after crossing a season boundary. Same contract as
  ## npcSpawnCharacters but intended for mid-session season rollovers so NPCs
  ## pick up their per-season scripts (Abigail's spring/summer/fall/winter).
  npcSpawnCharacters(handle, charactersPath, season)

# --- tick --------------------------------------------------------------------

proc npcUpdateAll*(handle: NpcHandle,
                   mapIsPassable: proc(tx, ty: int): bool,
                   currentTime: int,
                   tileBonus: proc(tx, ty: int): int = nil,
                   currentLocation = ""): int =
  ## Advance every live NPC by one ten-minute step against the supplied
  ## passability predicate, then refresh the spatial index. Returns the count
  ## of NPCs still moving (finished==false). Caller invokes this once per
  ## GameClock ten-minute tick, exactly where vanilla runs
  ## performTenMinuteClockUpdate -> UpdateCharacters (Game1.cs:5882-6023).
  let runtime = resolve(handle)
  if runtime.isNil:
    return 0
  runtime.updateAll(mapIsPassable, currentTime, tileBonus, currentLocation)
  var moving = 0
  for entity in runtime.entities:
    if not entity.finished:
      inc moving
  moving

proc npcWalkFrame*(handle: NpcHandle) =
  ## One per-frame pixel walk for every live NPC, then refresh the spatial
  ## index. Caller invokes this on the fixed-step frame loop, exactly where
  ## vanilla's Game1.Update runs PathFindController.moveCharacter ->
  ## Character.MovePosition each frame (PathFindController.cs:163).
  let runtime = resolve(handle)
  if runtime.isNil:
    return
  runtime.walkAll()

# --- queries (draw / collision / interaction) --------------------------------

proc npcCount*(handle: NpcHandle): int =
  let runtime = resolve(handle)
  if runtime.isNil: 0 else: runtime.npcCount()

proc npcName*(handle: NpcHandle, index: int): string =
  ## Safe display label for HUD/dialogue prompts. A localized
  ## [LocalizedText ...] token is resolved to its plain name and an empty
  ## displayName falls back to the internal name, so the raw token never
  ## leaks. Empty when out of range.
  let runtime = resolve(handle)
  if runtime.isNil:
    return ""
  let found = runtime.npcAt(index)
  if found.isNone: "" else: npcdoc.displayNameFor(found.get.data)

proc npcInternalName*(handle: NpcHandle, index: int): string =
  ## Stable internal Data/Characters key ("Penny", "Kent", ...) used for
  ## dialogue, friendship and schedule lookups. Empty when out of range.
  let runtime = resolve(handle)
  if runtime.isNil:
    return ""
  let found = runtime.npcAt(index)
  if found.isNone: "" else: npcdoc.internalNameFor(found.get.data)

proc npcFestivalActorName*(handle: NpcHandle, actorIndex: int): string =
  ## Data/Characters name for a FestivalVanillaActorIndex, or "" when no
  ## character claims it. Scans the runtime's full parsed roster (not only the
  ## spawned Town entities) because festival actors include characters whose
  ## home location is elsewhere (Wizard, Sandy, Leo, ...). The Set-Up layer
  ## stores tileIndex = actorIndex * 4 + direction (Event.cs:3282-3306).
  let runtime = resolve(handle)
  if runtime.isNil:
    return ""
  for character in runtime.characters:
    if character.festivalActorIndex == actorIndex:
      return character.name
  ""

proc npcIndexByName*(handle: NpcHandle, name: string): int =
  ## Position in the live registry of the entity with this Data/Characters
  ## name, or -1. Festival actors are drawn and talked to through this index
  ## while their positions come from the Set-Up layer, so the schedule state
  ## of the NPC is never mutated.
  let runtime = resolve(handle)
  if runtime.isNil:
    return -1
  for i in 0 ..< runtime.npcCount:
    let found = runtime.npcAt(i)
    if found.isSome and found.get.data.name == name:
      return i
  -1

proc npcDatable*(handle: NpcHandle, index: int): bool =
  ## CharacterData.datable, the input of Utility.GetMaximumHeartsForCharacter
  ## (Utility.cs:2405): a datable NPC caps at 8 hearts until dating/marriage.
  let runtime = resolve(handle)
  if runtime.isNil:
    return false
  let found = runtime.npcAt(index)
  if found.isNone:
    return false
  found.get.data.datable

proc npcBirthday*(handle: NpcHandle, index: int):
    tuple[season: string, day: int] =
  ## Data/Characters birthday ("fall", 13) of the villager at `index`.
  ## ("", 0) when out of range or not in the data; the gift caller then
  ## treats the day as an ordinary one.
  let runtime = resolve(handle)
  if runtime.isNil:
    return ("", 0)
  let found = runtime.npcAt(index)
  if found.isNone:
    return ("", 0)
  (found.get.data.birthdaySeason, found.get.data.birthdayDay)

proc npcSpritePath*(handle: NpcHandle, index: int): string =
  ## Texture-relative path such as "Characters/Pierre"; renderer maps it to
  ## Characters_<name>.rgba at load time. Empty when out of range.
  let runtime = resolve(handle)
  if runtime.isNil:
    return ""
  let found = runtime.npcAt(index)
  if found.isNone: "" else: found.get.data.spritePath

proc npcTileX*(handle: NpcHandle, index: int): int =
  ## Standing tile derived from the pixel position (Character.Tile,
  ## Character.cs:361-369), so a walking NPC reports the tile under its
  ## bounding-box center just like the PC does.
  let runtime = resolve(handle)
  if runtime.isNil: -1 else:
    let found = runtime.npcAt(index)
    if found.isNone: -1 else: found.get.standingTileX

proc npcTileY*(handle: NpcHandle, index: int): int =
  let runtime = resolve(handle)
  if runtime.isNil: -1 else:
    let found = runtime.npcAt(index)
    if found.isNone: -1 else: found.get.standingTileY

proc npcPositionX*(handle: NpcHandle, index: int): float32 =
  ## Raw pixel position (Character.Position), the renderer's draw anchor.
  let runtime = resolve(handle)
  if runtime.isNil: 0 else:
    let found = runtime.npcAt(index)
    if found.isNone: 0 else: found.get.positionX

proc npcPositionY*(handle: NpcHandle, index: int): float32 =
  let runtime = resolve(handle)
  if runtime.isNil: 0 else:
    let found = runtime.npcAt(index)
    if found.isNone: 0 else: found.get.positionY

proc npcFacing*(handle: NpcHandle, index: int): int =
  let runtime = resolve(handle)
  if runtime.isNil: 2 else:
    let found = runtime.npcAt(index)
    if found.isNone: 2 else: found.get.facing

proc npcLocationName*(handle: NpcHandle, index: int): string =
  ## Current map name ("Town", "FarmHouse", ...). Renderer filters by this so
  ## an NPC teleported off-map does not draw on the wrong screen.
  let runtime = resolve(handle)
  if runtime.isNil: "" else:
    let found = runtime.npcAt(index)
    if found.isNone: "" else: found.get.locationName

proc npcBlocksTile*(handle: NpcHandle, tx, ty: int): bool =
  ## Collision hook: true when some NPC's standing tile equals (tx, ty).
  ## Mirrors GameLocation.isCollidingPosition's NPC branch
  ## (GameLocation.cs:2739); the player's rect test treats a blocked tile as
  ## impassable without needing the entity itself.
  let runtime = resolve(handle)
  if runtime.isNil: false else: runtime.npcBlocksTile(tx, ty)

proc npcBlocksTile*(handle: NpcHandle, location: string,
                    tx, ty: int): bool =
  ## Location-aware collision hook. Tile coordinates alias across maps, so
  ## callers must pass the player's current map name; an NPC standing at
  ## (6,22) in Town must not block the SeedShop floor at (6,22).
  let runtime = resolve(handle)
  if runtime.isNil: false else: runtime.npcBlocksTile(location, tx, ty)

proc npcAtTile*(handle: NpcHandle, tx, ty: int): int =
  ## Spawn-order index of the NPC whose standing tile equals (tx, ty), or -1
  ## when none is there. The dialogue trigger needs both the identity (for
  ## name/portrait lookup via npcName/npcSpritePath) and the fact that someone
  ## stands on the tile in front of the farmer; returning the index keeps this
  ## ABI-clean (plain int) so ps3_main never touches NpcEntity directly.
  let runtime = resolve(handle)
  if runtime.isNil:
    return -1
  for i, entity in runtime.entities.mpairs:
    if entity.standingTileX == tx and entity.standingTileY == ty:
      return i
  -1

proc npcAtTile*(handle: NpcHandle, location: string, tx, ty: int): int =
  ## Location-aware variant used by the dialogue trigger. The flat overload
  ## above scans every entity, so a Town NPC at (x,y) would answer a lookup
  ## on the SeedShop floor at the same tile.
  let runtime = resolve(handle)
  if runtime.isNil: -1 else: runtime.npcAtTile(location, tx, ty)

proc npcCountInLocation*(handle: NpcHandle, location: string): int =
  ## Live NPCs standing in `location` (an interior, Town, ...). The interior
  ## draw/dialogue path uses this to know whether a map is populated.
  let runtime = resolve(handle)
  if runtime.isNil: 0 else: runtime.npcCountInLocation(location)

proc npcSetCommunityCenterLocation*(handle: NpcHandle, location: string) =
  ## Tell the schedule translation which CommunityCenter variant is live
  ## (CommunityCenter.updateMap). Takes effect on the next spawn/respawn, so
  ## the host calls it before spawning and after a restoration.
  let runtime = resolve(handle)
  if runtime.isNil or location.len == 0:
    return
  runtime.communityCenterLocation = location

# --- day context (TryLoadSchedule / Home conditions) -------------------------

proc npcSetDayContext*(handle: NpcHandle, season: int, dayOfMonth, year: int,
                       raining, greenRain: bool, targetLocation: string) =
  ## Feed the runtime the world state NPC.TryLoadSchedule and
  ## NPC.ReadNpcHomeData read (NPC.cs:5754-5920, :851-866). `season` is the
  ## save index (0=Spring..3=Winter). Called by the host on boot and on every
  ## ten-minute step so a new day/season resolves against the real date.
  let runtime = resolve(handle)
  if runtime.isNil:
    return
  runtime.season = seasonFromSaveIndex(season)
  runtime.dayContext.season = runtime.season
  runtime.dayContext.dayOfMonth = dayOfMonth
  runtime.dayContext.year = year
  runtime.dayContext.raining = raining
  runtime.dayContext.greenRain = greenRain
  runtime.dayContext.targetLocation = targetLocation

proc npcSetRain2Preference*(handle: NpcHandle, preferRain2: bool) =
  ## The Game1.random.NextBool() pick between "rain2" and "rain" in
  ## NPC.TryLoadSchedule (NPC.cs:5838-5845). The host resolves the draw (one
  ## per rainy day) because the shared random stream lives there; the runtime
  ## only consumes the answer on the next schedule resolve.
  let runtime = resolve(handle)
  if runtime.isNil:
    return
  runtime.dayContext.preferRain2 = preferRain2

proc npcSetPassiveFestivals*(handle: NpcHandle, ids: openArray[string],
                             days: openArray[int]) =
  ## Active passive festivals today with Utility.GetDayOfPassiveFestival's
  ## day number (NPC.cs:5775-5797, Utility.cs:5571-5579). Length mismatch is
  ## truncated to the shorter list.
  let runtime = resolve(handle)
  if runtime.isNil:
    return
  runtime.dayContext.passiveFestivals = @[]
  for i in 0 ..< min(ids.len, days.len):
    runtime.dayContext.passiveFestivals.add (id: ids[i], day: days[i])

proc npcSetMailReceived*(handle: NpcHandle, flags: openArray[string],
                         mailbox: openArray[string] = [],
                         forTomorrow: openArray[string] = []) =
  ## Replace the runtime's three mail containers: mailReceived, mailbox and
  ## mailForTomorrow (Farmer.cs:253-259, used by PLAYER_HAS_MAIL's mail type).
  let runtime = resolve(handle)
  if runtime.isNil:
    return
  runtime.dayContext.mailReceived = initHashSet[string]()
  for flag in flags:
    runtime.dayContext.mailReceived.incl flag
  runtime.homeMailbox = initHashSet[string]()
  for flag in mailbox:
    runtime.homeMailbox.incl flag
  runtime.homeMailTomorrow = initHashSet[string]()
  for flag in forTomorrow:
    runtime.homeMailTomorrow.incl flag

proc npcSetFriendships*(handle: NpcHandle, names: openArray[string],
                        hearts: openArray[int],
                        marriedNames: openArray[string],
                        relationshipTypes: openArray[string] = []) =
  ## Replace the per-NPC heart levels and the married set from the save's
  ## friendshipData (hearts = points / 250, Farmer.cs:2785-2788) and
  ## Farmer.spouse (NPC.isMarried). relationshipTypes[i] is the single
  ## lowercase relationship type of names[i] (friendly/dating/engaged/married/
  ## roommate/divorced) for PLAYER_NPC_RELATIONSHIP. Length mismatches are
  ## truncated to the shorter list.
  let runtime = resolve(handle)
  if runtime.isNil:
    return
  runtime.heartsByNpc.clear()
  for i in 0 ..< min(names.len, hearts.len):
    runtime.heartsByNpc[names[i]] = hearts[i]
  runtime.marriedNpcs.clear()
  for name in marriedNames:
    runtime.marriedNpcs.incl name
  runtime.friendshipRelationships.clear()
  for i in 0 ..< min(names.len, relationshipTypes.len):
    if relationshipTypes[i].len == 0:
      continue
    var kinds = initHashSet[string]()
    kinds.incl relationshipTypes[i]
    runtime.friendshipRelationships[names[i]] = kinds

proc npcSetFestivalKeys*(handle: NpcHandle, keys: openArray[string]) =
  ## Replace the festival calendar ("spring13" ids) used by IS_FESTIVAL_DAY's
  ## day offset (GameStateQuery.cs:352-375).
  let runtime = resolve(handle)
  if runtime.isNil:
    return
  runtime.festivalKeys = initHashSet[string]()
  for key in keys:
    runtime.festivalKeys.incl key

proc npcSetHomeClock*(handle: NpcHandle, daysPlayed, timeOfDay: int,
                      greenRainTomorrow: bool) =
  ## Clock-derived Home-condition inputs: DAYS_PLAYED, TIME and the
  ## green-rain query (which looks at tomorrow, GameStateQuery.cs:366-372).
  let runtime = resolve(handle)
  if runtime.isNil:
    return
  runtime.daysPlayed = daysPlayed
  runtime.timeOfDay = timeOfDay
  runtime.greenRainTomorrow = greenRainTomorrow

proc npcCommunityCenterLocation*(handle: NpcHandle): string =
  let runtime = resolve(handle)
  if runtime.isNil: "CommunityCenter_Ruins"
  else: runtime.communityCenterLocation

proc npcDepthBias*(): float64 =
  ## Fractional y-sort offset applied to NPC quads so they interleave with
  ## crops/furniture correctly (between CropBias 0.0032 and FurnitureBias
  ## -0.0008). Exposed as a constant getter rather than a magic number in
  ## scene.nim so the value has one authoritative home.
  NpcDepthBias.float64

proc npcSrcX*(handle: NpcHandle, index: int): int =
  ## Left edge of this NPC's 64px sheet in Characters_NPCs_atlas.rgba:
  ## explicit atlasX (0 or 64) from the two-column packer, or 0 for the
  ## legacy single-column atlas.
  let runtime = resolve(handle)
  if runtime.isNil:
    return 0
  let found = runtime.npcAt(index)
  if found.isNone:
    return 0
  if npcdoc.hasExplicitAtlas(found.get.data):
    found.get.data.atlasX
  else:
    0

proc npcAtlasSheet*(handle: NpcHandle, index: int): int =
  ## Legacy accessor kept for the console host. The NPC art is back on one
  ## 256-wide sheet, so every character is sheet 0.
  discard handle
  discard index
  0

proc npcSrcY*(handle: NpcHandle, index: int): int =
  ## Top edge of this NPC's sheet. Explicit atlasY wins; legacy fixtures that
  ## only carry atlasRows keep the cumulative single-column fallback
  ## sum(atlasRows[0..index-1]) * 32.
  let runtime = resolve(handle)
  if runtime.isNil:
    return 0
  let found = runtime.npcAt(index)
  if found.isNone:
    return 0
  if npcdoc.hasExplicitAtlas(found.get.data):
    return found.get.data.atlasY
  var offset = 0
  for i in 0 ..< index:
    let prev = runtime.npcAt(i)
    if prev.isSome:
      offset += max(1, prev.get.data.atlasRows) * 32
  offset

proc npcSrcYOffset*(handle: NpcHandle, index: int): int =
  ## Backwards-compatible alias for the legacy single-column Y accessor.
  npcSrcY(handle, index)