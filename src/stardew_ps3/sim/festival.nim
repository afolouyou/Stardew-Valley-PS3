## Festival and passive-festival calendar gates for Wave 3.
##
## Reproduces the two short-circuits that run BEFORE Data/LocationContexts
## WeatherConditions in vanilla's daily weather roll
## (LocationWeather.cs:158-170):
##   - Active festival tomorrow        -> WeatherForTomorrow = "Festival", stop.
##   - Active passive festival tomorrow -> WeatherForTomorrow = "Sun", stop.
## Both consult TOMORROW's date (WorldDate.TotalDays++), matching how
## IS_GREEN_RAIN_DAY rolls ahead of today in sim/weather.nim. Keeping these
## predicates separate from the condition ladder preserves the exact order
## UpdateDailyWeather uses and lets the dialogue resolver reuse them for the
## deferred step 1 of loadCurrentDialogue (festival/birthday overrides).
##
## Pure simulation module: imports only ./calendar because every gate is a
## deterministic function of (date, loaded tables) -- no RNG draw exists in
## any dumped festival or passive condition string ('' or
## 'LOCATION_ACCESSIBLE Desert', Utility.cs:5491+/GameStateQuery.cs:615-626).
## Deliberately NOT importing ./model or ./weather so sim stays acyclic and
## model's save round-trip never learns about the festival tables; the caller
## in ps3_main bridges GameSave fields into these predicates exactly like the
## world's weatherReroll seam does for weather.
##
## Known-data filter: only Farm/FarmHouse/BusStop/Town/SeedShop maps are
## extracted by tools/assetdump today, so festivals whose conditions row names
## Forest or Beach (spring24 Flower Dance, summer11 Luau, summer28 Moonlight
## Jellies, winter8 Festival of Ice) still appear in data/festivals.json but
## never fire on screen until those interiors land. Same reasoning keeps
## DesertFestival inert: LOCATION_ACCESSIBLE Desert requires
## mailReceived("ccVault") (Game1.cs:12357-12360) which the port lacks, so the
## predicate returns false rather than guessing at an accessibility system.

# No std/streams here: it drags std/private/osfiles into the generated C,
# whose copyFile path emits posix_fadvise under `when defined(linux)`, and the
# PS3 cross-toolchain (--os:linux --cpu:powerpc) has no such syscall in its
# newlib headers. open()/readAll() come from system.nim like every other
# sim/content loader; fileExists is imported surgically from oscommon (whose
# generated TU is fadvise-free) to guard the optional-file contract, because
# syncio.open raises IOError on an absent path in Nim 2.2.x rather than
# returning nil like newFileStream would.
import std/[json, options, strutils, tables]
from std/private/oscommon import fileExists
import ./calendar

type
  FestivalInfo* = object
    ## One row of Data/Festivals/FestivalDates joined with its per-id
    ## "conditions" field (Event.tryToLoadFestivalData, Event.cs:4312-4360).
    ## id is the <seasonKey><day> lookup key ("spring13"); displayName comes
    ## from the FestivalDates value ("Egg Festival"); locationName/startTime/
    ## endTime come from splitting conditions on '/' then spaces (the second
    ## half holds two ints). Empty locationName means the per-id file was
    ## missing at dump time; such rows can never match a staged map anyway.
    id*: string
    displayName*: string
    locationName*: string
    startTime*, endTime*: int   ## HHMM, same units as GameClock.timeOfDay.
    ## The event script vanilla runs on the festival day (Data/Festivals/<id>
    ## "set-up", with the _yN variant already resolved). Empty when the dump
    ## did not carry the structural keys; the host then has nothing to run.
    setUp*: string
    dialogueRows*: Table[string, string]
    ## Per-NPC speech rows lifted verbatim from Data/Festivals/<id>, structural
    ## keys filtered out by tools/assetdump's IsFestivalStructuralKey. Keys are
    ## vanilla's raw forms: bare NPC name ("Lewis"), year variants ("Lewis_y2",
    ## "Lewis_y3"...), and relationship suffixes ("Abigail_spouse",
    ## "Abigail_roommate", plus their own _y{n} escalations). Values keep mood
    ## codes ($h/$e/#$b#) and %tokens untouched because sim/dialogue's stripper
    ## handles them once the line is chosen.

  PassiveFestivalInfo* = object
    ## One entry of Data/PassiveFestivals flattened from the dynamic-dispatch
    ## dump (Utility.TryGetPassiveFestivalDataForDay, Utility.cs:5491+).
    ## season/startDay/endDay gate the window; condition carries the raw
    ## GameStateQuery string verbatim ('' or 'LOCATION_ACCESSIBLE Desert');
    ## mapReplacements lists from->to pairs when non-nil. The runtime treats
    ## every condition it cannot evaluate as FALSE (fail closed), which is
    ## correct for this port's payloads: '' passes trivially and
    ## LOCATION_ACCESSIBLE Desert needs the ccVault mail flag absent here.
    season*: Season
    startDay*, endDay*: int
    condition*: string
    mapReplacements*: Table[string, string]

proc seasonFromKey*(value: string): Option[Season] =
  ## Inverse of Utility.getSeasonKey (Utility.cs:1676-1684): lowercase enum
  ## names accepted case-insensitively so hand-edited dumps survive. Returns
  ## none for anything else; callers fail closed like vanilla's ErrorResult.
  case value.toLowerAscii
  of "spring": some(Spring)
  of "summer": some(Summer)
  of "fall": some(Fall)
  of "winter": some(Winter)
  else: none(Season)

proc festivalKey*(date: GameDate): string =
  ## The '<seasonKey><day>' composite isFestivalDay builds before consulting
  ## FestivalDates (Utility.cs:320). No separator between name and day.
  seasonName(date.season).toLowerAscii & $date.day

proc festivalOn*(festivals: seq[FestivalInfo], date: GameDate): Option[FestivalInfo] =
  ## Locate tomorrow's scheduled festival by its composite key. Returns none
  ## when the day has no row or the table is empty (pre-dump installs).
  let want = festivalKey(date)
  for info in festivals:
    if info.id == want:
      return some(info)
  none(FestivalInfo)

proc festivalOpenAt*(info: FestivalInfo, timeOfDay: int): bool =
  ## Event.tryToLoadFestival's window (Event.cs:4373): the festival event only
  ## loads from startTime up to but NOT including endTime.
  timeOfDay >= info.startTime and timeOfDay < info.endTime

proc festivalEntryAllowed*(info: FestivalInfo, timeOfDay: int): bool =
  ## The warp gate is looser than the event load: Game1.cs:9967-9970 tests
  ## `timeOfDay <= endTime`, so the closing minute still lets you warp in even
  ## though the event will not start there.
  timeOfDay >= info.startTime and timeOfDay <= info.endTime

type
  FestivalWarpGate* = enum
    fwgAllow       ## no special handling
    fwgTooEarly    ## before start: vanilla refuses / redirects to BusStop
    fwgCloses      ## at or after end: the festival day is over

proc festivalWarpGate*(info: FestivalInfo, targetLocation: string,
                       timeOfDay: int): FestivalWarpGate =
  ## Game1.cs:9956-9985 applies the gate only when the warp target IS the
  ## festival location. Before the start time the player is returned to the
  ## previous position (or sent to BusStop); inside [start, end] the warp is
  ## allowed; after end nothing special happens.
  if targetLocation != info.locationName:
    return fwgAllow
  if timeOfDay > info.endTime:
    return fwgCloses
  if timeOfDay < info.startTime:
    return fwgTooEarly
  fwgAllow

proc whereIsTodaysFest*(festivals: seq[FestivalInfo],
                        date: GameDate): Option[string] =
  ## Game1.whereIsTodaysFest (Game1.cs:5913-5921): the festival location for
  ## today, set once the clock reaches the festival start. Returns none when
  ## today has no festival row or the row has no location.
  let info = festivalOn(festivals, date)
  if info.isNone or info.get.locationName.len == 0:
    return none(string)
  some(info.get.locationName)

proc storesClosedForFestival*(info: FestivalInfo): bool =
  ## GameLocation.AreStoresClosedForFestival (GameLocation.cs:12740-12746):
  ## stores close on a festival day whose start time is before 19:00.
  info.startTime < 1900

proc resolveFestivalVariant(rows: Table[string, string], key: string,
                             year: int): Option[string] =
  ## Event.TryGetFestivalDataForYear (Event.cs:4417-4443) verbatim: walk the
  ## contiguous _y{n} chain upward to find how many variants exist, then pick
  ## one by modular cycling so anniversaries alternate instead of locking onto
  ## the newest text forever. num=1 means only the bare key exists and every
  ## year resolves to it.
  var num = 1
  while rows.hasKey(key & "_y" & $(num + 1)):
    inc num
  var num2 = year mod num
  if num2 == 0:
    num2 = num
  let actualKey = if num2 > 1: key & "_y" & $num2 else: key
  if rows.hasKey(actualKey):
    some(rows[actualKey])
  else:
    none(string)

proc festivalLineFor*(info: FestivalInfo, npcName: string, year: int,
                      marriedToNpc: bool): Option[string] =
  ## Pick this NPC's line for an active festival, reproducing the attempt order
  ## the event engine uses when populating actor dialogue
  ## (Event.cs:12613-12666): _roommate first, then _spouse, then the bare name,
  ## each resolved through the same year-suffix walk. Roommate precedes spouse
  ## because vanilla checks hasCurrentOrPendingRoommate() before spouse status;
  ## this port has neither system yet, so callers pass false for both and only
  ## the bare-name branch can fire -- the seam is explicit rather than implicit.
  ## Returns none when the festival carries no row for this NPC, which lets
  ## talkToNpc fall through to the ordinary daily resolver untouched.
  if marriedToNpc:
    let mate = resolveFestivalVariant(info.dialogueRows, npcName & "_roommate", year)
    if mate.isSome:
      return mate
    let spouse = resolveFestivalVariant(info.dialogueRows, npcName & "_spouse", year)
    if spouse.isSome:
      return spouse
  resolveFestivalVariant(info.dialogueRows, npcName, year)

proc isPassiveActiveToday*(passives: Table[string, PassiveFestivalInfo],
                            date: GameDate): bool =
  ## TryGetPassiveFestivalDataForDay's window check (Utility.cs:5504-5509):
  ## StartDay <= day <= EndDay within the right season, plus the condition
  ## gate. Conditions this port cannot evaluate (anything beyond '') return
  ## false so the passive never fires -- matches how LOCATION_ACCESSIBLE
  ## Desert behaves in a world without the Community Center vault mail flag.
  for _, info in passives:
    if info.season != date.season:
      continue
    if date.day < info.startDay or date.day > info.endDay:
      continue
    if info.condition.len == 0:
      return true
    # Non-empty condition: only '' and LOCATION_ACCESSIBLE <map> exist in the
    # real payload; neither is satisfiable in this port today. Fail closed.
  false

proc loadFestivals*(path: string): seq[FestivalInfo] =
  ## festivals.json is optional at runtime: an install without it leaves
  ## festivalOn returning none for every day, exactly like a missing
  ## Data/Festivals/FestivalDates XNB would leave vanilla's isFestivalDay
  ## always false. Shape is the array-of-{id,displayName,locationName,
  ## startTime,endTime} emitted by tools/assetdump's StringBuilder block.
  result = @[]
  # Optional-file contract matching loadShops/loadDialogues: absent dump
  # yields empty containers so booting without tools/assetdump output
  # disables both gates silently. fileExists guards first because
  # syncio.open raises IOError on an absent path in Nim 2.2.x (verified by
  # host probe), unlike newFileStream's nil return which we cannot use here
  # -- std/streams drags posix_fadvise into the generated C and breaks the
  # PS3 cross-build.
  if not fileExists(path):
    return
  let stream = open(path, fmRead)
  defer: stream.close()
  let root = parseJson(stream.readAll())
  if root.kind != JArray:
    raise newException(ValueError, "festivals must be an array: " & path)
  for node in root:
    if node.kind != JObject:
      continue
    var rows = initTable[string, string]()
    if node.hasKey("dialogueRows") and node["dialogueRows"].kind == JObject:
      for key, value in node["dialogueRows"]:
        if value.kind == JString:
          rows[key] = value.getStr
    # Structural festival fields (set-up, mainEvent, secretSanta) live under
    # "structural" so dialogue keys can never collide with them. Only set-up
    # is consumed by the MVP; the rest stay in the JSON untouched.
    var setUp = ""
    if node.hasKey("structural") and node["structural"].kind == JObject:
      setUp = node["structural"]{"set-up"}.getStr("")
    result.add FestivalInfo(
      id: node{"id"}.getStr(""),
      displayName: node{"displayName"}.getStr(""),
      locationName: node{"locationName"}.getStr(""),
      startTime: node{"startTime"}.getInt(0),
      endTime: node{"endTime"}.getInt(0),
      setUp: setUp,
      dialogueRows: rows)

proc loadPassiveFestivals*(path: string): Table[string, PassiveFestivalInfo] =
  ## passive_festivals.json is optional like every other dump artifact; an
  ## empty table disables the Sun-forcing short-circuit entirely. Inner keys
  ## mirror the dynamic-dispatch dump: season (lowercase name), startDay,
  ## endDay, condition (raw query string), mapReplacements (object or null).
  result = initTable[string, PassiveFestivalInfo]()
  # Same optional-file contract as loadFestivals above: fileExists guards
  # first because syncio.open raises IOError on an absent path in Nim 2.2.x,
  # and std/streams cannot be used here without dragging posix_fadvise into
  # the generated C and breaking the PS3 cross-build.
  if not fileExists(path):
    return
  let stream = open(path, fmRead)
  defer: stream.close()
  let root = parseJson(stream.readAll())
  if root.kind != JObject:
    raise newException(ValueError, "passive festivals must be an object: " & path)
  for id, node in root:
    if node.kind != JObject:
      continue
    var info = PassiveFestivalInfo(
      season: Spring,          # overwritten below; placeholder for the record
      startDay: node{"startDay"}.getInt(1),
      endDay: node{"endDay"}.getInt(28),
      condition: node{"condition"}.getStr(""),
      mapReplacements: initTable[string, string]())
    let parsed = seasonFromKey(node{"season"}.getStr(""))
    if parsed.isNone:
      continue               # unparseable season: skip the whole entry
    info.season = parsed.get
    if node.hasKey("mapReplacements") and node["mapReplacements"].kind == JObject:
      # 'from'/'to' are reserved words in Nim; srcMap/dstMap name the same
      # pair vanilla stores as MapReplacements keys/values.
      for srcMap, dstMap in node["mapReplacements"]:
        if dstMap.kind == JString:
          info.mapReplacements[srcMap] = dstMap.getStr
    result[id] = info
