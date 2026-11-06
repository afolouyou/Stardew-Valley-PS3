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
## rerollStochasticForecast seam does for weather.
##
## Known-data filter: only Farm/FarmHouse/BusStop/Town/SeedShop maps are
## extracted by tools/assetdump today, so festivals whose conditions row names
## Forest or Beach (spring24 Flower Dance, summer11 Luau, summer28 Moonlight
## Jellies, winter8 Festival of Ice) still appear in data/festivals.json but
## never fire on screen until those interiors land. Same reasoning keeps
## DesertFestival inert: LOCATION_ACCESSIBLE Desert requires
## mailReceived("ccVault") (Game1.cs:12357-12360) which the port lacks, so the
## predicate returns false rather than guessing at an accessibility system.

import std/[json, options, streams, strutils, tables]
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
  # newFileStream returns nil for a missing path instead of raising like
  # open()/fmRead does; this is the same optional-file contract loadShops and
  # loadDialogues follow so a pre-dump install disables the gates silently.
  let stream = newFileStream(path, fmRead)
  if stream.isNil:
    return
  defer: stream.close()
  let root = parseJson(stream.readAll())
  if root.kind != JArray:
    raise newException(ValueError, "festivals must be an array: " & path)
  for node in root:
    if node.kind != JObject:
      continue
    result.add FestivalInfo(
      id: node{"id"}.getStr(""),
      displayName: node{"displayName"}.getStr(""),
      locationName: node{"locationName"}.getStr(""),
      startTime: node{"startTime"}.getInt(0),
      endTime: node{"endTime"}.getInt(0))

proc loadPassiveFestivals*(path: string): Table[string, PassiveFestivalInfo] =
  ## passive_festivals.json is optional like every other dump artifact; an
  ## empty table disables the Sun-forcing short-circuit entirely. Inner keys
  ## mirror the dynamic-dispatch dump: season (lowercase name), startDay,
  ## endDay, condition (raw query string), mapReplacements (object or null).
  result = initTable[string, PassiveFestivalInfo]()
  # Same optional-file contract as loadFestivals above: newFileStream returns
  # nil for a missing path instead of raising like open()/fmRead does.
  let stream = newFileStream(path, fmRead)
  if stream.isNil:
    return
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
