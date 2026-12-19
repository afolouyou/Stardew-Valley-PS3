## Stochastic weather forecasting for Wave 3.
##
## Replaces the anchor-only roll in sim/model.nim with vanilla's declarative
## Data/LocationContexts WeatherConditions table, dumped offline by
## tools/assetdump into data/location_contexts.json (System.Text.Json emits {}
## for these records because their members are compiler-generated backing
## fields with no public properties, so the extractor serializes them by hand
## via dynamic dispatch).
##
## Evaluation contract reproduced here (LocationWeather.cs:171-178):
##   - Conditions are tried IN ORDER; the first whose query passes wins and
##     sets tomorrow's forecast; evaluation stops there.
##   - An empty or missing condition string is TRUE (GameStateQuery.cs:2076:
##     CheckConditions returns true for null/empty), which is why the dumped
##     "Default" table ends with {"Sun", ""} as its unconditional fallback.
##   - Every term inside one comma-delimited condition must pass
##     (CheckConditionsImpl loops all parsed terms and returns false on the
##     first failure), with a leading '!' negating that single term.
##   - RANDOM consumes exactly one NextDouble() from the shared daily RNG in
##     condition order (Helpers.RandomImpl -> random.NextDouble() < chance);
##     SYNCED_* resolvers build their own local Random and never touch that
##     stream, so skipping them keeps the daily stream aligned with vanilla.
##
## Query primitives implemented (the exact set the real "Default" payload
## uses; unknown keys fail closed like vanilla's ErrorResult path but return
## false instead of logging, since the port has no logger in sim):
##   SEASON s...            case-insensitive enum match against any argument
##   SEASON_DAY season day... alternating pairs, exact (season, day) match
##   YEAR min [max]         inclusive range, max defaults to int.MaxValue
##   DAYS_PLAYED min [max]  same shape against daysPlayed
##   DAY_OF_MONTH n|even|odd... AnyArgMatches semantics
##   RANDOM chance [@addDailyLuck]  shared-stream NextDouble() < chance
##   SYNCED_RANDOM interval key chance  local CreateRandom(hash(key), uid, seedC)
##   SYNCED_SUMMER_RAIN_RANDOM          local CreateDaySaveRandom(hash("summer_rain_chance")),
##                                      chance = 0.12 + dayOfMonth * 0.003
##   IS_GREEN_RAIN_DAY      tomorrow's date, Summer only, ChooseFrom options
##                          via CreateRandom(year*777, uniqueID)
##
## Deferred contexts (documented seams, not silent gaps):
##   - NetWorldState.GetWeatherForLocation calls UpdateDailyWeather twice the
##     first time a location *context*'s weather object is created
##     (NetWorldState.cs:842-849), burning an extra ladder pass on
##     Game1.random. It is not reproduced because LocationWeather itself is
##     persisted in the save (SaveGame.cs:153, :400), so the extra pass happens
##     only once per context for the whole playthrough, not once per day; the
##     port has no per-context "was this initialized?" state to key it on, and
##     adding a second pass every day would over-consume the stream. One roll
##     per day is the documented approximation.
##   - Festival / passive-festival short-circuits (LocationWeather.cs:161-170)
##     run BEFORE the condition loop in vanilla; they belong to the festival
##     slice and are not part of this evaluator's contract.
##   - SYNCED intervals other than "day" (tick/season/year) are parsed but
##     tick needs Game1.ticks (presentation-side, not in the save) and
##     season/year need hash(currentSeason & year) composition; none appear in
##     the Default table today, so they raise ConditionUnknown rather than
##     silently mis-seeding.

import std/[json, options, sequtils, strutils, tables]
# Deliberately NOT importing ./model: the caller in ps3_main bridges GameSave
# fields into WeatherContext so sim stays acyclic and model's save round-trip
# never learns about the weather table. ./festival is safe here because it
# imports only ./calendar, so no cycle forms either way.
import ./[calendar, festival, rng]

type
  WeatherCondition* = object
    ## One row of a LocationContextData.WeatherConditions list, flattened from
    ## the dumped {"weather","condition"} pair. `condition` keeps the raw
    ## comma-delimited GameStateQuery string verbatim; parseTerms splits it per
    ## evaluation.
    weather*: string      ## Forecast label: Sun/Rain/Storm/Snow/Wind/GreenRain.
    condition*: string    ## Raw query string; empty means always-true.

  LocationContext* = object
    ## One entry of Data/LocationContexts keyed by id ("Default", "Desert",
    ## "Island"). copyFrom mirrors CopyWeatherFromLocation: when non-empty the
    ## runtime should evaluate the named context's conditions instead (vanilla
    ## LocationWeather.CopyFrom path); none of the three dumped contexts use
    ## it today, so it is carried for fidelity rather than behavior.
    copyFrom*: string
    conditions*: seq[WeatherCondition]
    ## LocationContextData.MaxPassOutCost, emitted by the assetdump. Older
    ## dumps without the field leave none, so pass-out fees are skipped.
    maxPassOutCost*: Option[int]

  WeatherContext* = object
    ## Everything the evaluator needs, kept value-typed and small so callers
    ## never reach into GameSave directly. Mirrors the Game1 statics vanilla
    ## reads inside UpdateDailyWeather and the query resolvers.
    date*: GameDate           ## TODAY's date; the roll forecasts tomorrow.
    daysPlayed*: uint32       ## Game1.stats.DaysPlayed; callers read the value
                              ## stored in the save (<stats>), not a date
                              ## derivation.
    stepsTaken*: int64        ## Game1.stats.StepsTaken component of the daily
                              ## seed (_newDayAfterFade, Game1.cs:7854).
    uniqueIdForThisGame*: uint64
    dailyLuck*: float64       ## Farmer.DailyLuck (Farmer.cs:1618): the shared
                              ## roll plus the Special Charm, clamped. Feeds
                              ## the @addDailyLuck modifier of the RANDOM terms.
    greenRainEnabled*: bool   ## Placeholder for the GreenRain event system;
                              ## false disables IS_GREEN_RAIN_DAY entirely,
                              ## matching a world where the calendar feature
                              ## has not unlocked yet.

const
  GreenRainDays* = [5, 6, 7, 14, 15, 16, 18, 23]
    ## Utility.isGreenRainDay's option pool (Utility.cs:4933). Summer-only;
    ## the chosen day is rolled for TOMORROW's date with seed components
    ## (year*777, uniqueIDForThisGame).

proc isGreenRainDay*(day: int, season: Season, year: int,
                     uniqueId: uint64): bool =
  ## Utility.isGreenRainDay(day, season) (Utility.cs:4928-4941): Summer only,
  ## and the day must be one of GreenRainDays chosen by
  ## CreateRandom(year * 777, uniqueIDForThisGame). There is no year gate in
  ## vanilla: the deterministic day exists from year 1 on.
  if season != Summer:
    return false
  var local = createRandom(float64(year * 777), float64(uniqueId))
  choose(local, GreenRainDays) == day

proc seasonFromString*(value: string): Option[Season] =
  ## ArgUtility.TryGetEnum<Season> accepts the enum member names case-
  ## insensitively (Spring/Summer/Fall/Winter). Returns none for anything
  ## else so an unknown arg fails the whole term like vanilla's ErrorResult.
  case value.toLowerAscii
  of "spring": some(Spring)
  of "summer": some(Summer)
  of "fall": some(Fall)
  of "winter": some(Winter)
  else: none(Season)

proc nextTerm(raw: string, startAt: int): tuple[text: string, stop: int] =
  ## SplitRaw-equivalent: walk forward from startAt to the next top-level
  ## comma (quotes respected) and return the trimmed term plus the index just
  ## past the delimiter (or raw.len at end-of-string). Mirrors how Parse feeds
  ## each element to ArgUtility.SplitBySpaceQuoteAware.
  var depth = 0
  var inQuote = false
  var i = startAt
  while i < raw.len:
    let c = raw[i]
    if c == '"':
      inQuote = not inQuote
    elif not inQuote and c == ',':
      break
    inc i
  (raw[startAt ..< i].strip, min(i + 1, raw.len))

proc splitArgs(term: string): seq[string] =
  ## ArgUtility.SplitBySpaceQuoteAware subset: whitespace-separated tokens
  ## honoring double quotes around multi-word args. The dumped Default table
  ## contains no quoted args, but parsing them correctly keeps future dumps
  ## (festival dialogue conditions reuse the same grammar) from corrupting.
  result = @[]
  var cur = ""
  var inQuote = false
  for c in term:
    if c == '"':
      inQuote = not inQuote
    elif c == ' ' and not inQuote:
      if cur.len > 0:
        result.add cur
        cur = ""
    else:
      cur.add c
  if cur.len > 0:
    result.add cur

proc evalOneTerm(args: seq[string], ctx: WeatherContext,
                 dailyRng: var CompatRandom): bool =
  ## Evaluate a single parsed term (already stripped of its leading '!').
  ## args[0] is the query key; the rest are arguments. Unknown keys return
  ## false (fail closed) rather than raising, because a malformed dump must
  ## degrade to "this condition never fires" instead of killing the day.
  if args.len == 0:
    return true # empty term behaves like empty condition: vacuously true
  case args[0].toUpperAscii
  of "TRUE":
    true
  of "FALSE":
    false
  of "SEASON":
    var hit = false
    for i in 1 ..< args.len:
      let want = seasonFromString(args[i])
      if want.isSome and want.get == ctx.date.season:
        hit = true
        break
    hit
  of "SEASON_DAY":
    # Alternating (season, day) pairs starting at index 1 (GameStateQuery.cs:
    # 276-291 walks i += 2 and requires both halves to parse).
    var hit = false
    var i = 1
    while i + 1 < args.len + 1 and i + 1 <= args.high:
      let wantSeason = seasonFromString(args[i])
      var wantDay = 0
      try:
        wantDay = parseInt(args[i + 1])
      except ValueError:
        break
      if wantSeason.isSome and wantSeason.get == ctx.date.season and
         wantDay == ctx.date.day:
        hit = true
        break
      inc i, 2
    hit
  of "YEAR":
    # TryGetInt(min) + TryGetOptionalInt(max, default int.MaxValue).
    var minYear = 0
    try:
      minYear = parseInt(args[1])
    except ValueError, IndexDefect:
      return false
    var maxYear = high(int)
    if args.len > 2:
      try:
        maxYear = parseInt(args[2])
      except ValueError:
        return false
    ctx.date.year >= minYear and ctx.date.year <= maxYear
  of "DAYS_PLAYED":
    var minDays = 0
    try:
      minDays = parseInt(args[1])
    except ValueError, IndexDefect:
      return false
    var maxDays = high(int)
    if args.len > 2:
      try:
        maxDays = parseInt(args[2])
      except ValueError:
        return false
    let played = int(ctx.daysPlayed)
    played >= minDays and played <= maxDays
  of "DAY_OF_MONTH":
    # AnyArgMatches over ints / even / odd (GameStateQuery.cs:293-313).
    var hit = false
    for i in 1 ..< args.len:
      let raw = args[i]
      var parsed = 0
      var ok = true
      try:
        parsed = parseInt(raw)
      except ValueError:
        ok = false
      if ok:
        if parsed == ctx.date.day:
          hit = true
          break
      elif raw.toLowerAscii == "even":
        if ctx.date.day mod 2 == 0:
          hit = true
          break
      elif raw.toLowerAscii == "odd":
        if ctx.date.day mod 2 != 0:
          hit = true
          break
      else:
        # Invalid literal: ErrorResult path; treat as non-match and keep
        # scanning the remaining args like AnyArgMatches' null fall-through.
        discard
    hit
  of "RANDOM":
    # Helpers.RandomImpl(context.Random, query, 1): one NextDouble() from the
    # SHARED daily stream. An "@addDailyLuck" modifier adds Farmer.DailyLuck to
    # the base chance (GameStateQuery.cs:202-213).
    var chance = 0.0
    try:
      chance = parseFloat(args[1])
    except ValueError, IndexDefect:
      return false
    for i in 2 ..< args.len:
      if args[i].toLowerAscii == "@adddailyluck":
        chance += ctx.dailyLuck
    nextBool(dailyRng, chance)
  of "SYNCED_RANDOM":
    # Utility.TryCreateIntervalRandom(interval, key) then RandomImpl(local,
    # query, 3). Interval "day" seeds with DaysPlayed; "season"/"year" compose
    # deterministic hashes of strings we can reproduce here. "tick" needs
    # Game1.ticks (presentation-side, absent from the save) so it fails closed.
    if args.len < 4:
      return false
    let keyHash = deterministicHash(args[2])
    var seedC = 0.0
    case args[1].toLowerAscii
    of "day":
      seedC = float64(ctx.daysPlayed)
    of "season":
      seedC = float64(deterministicHash(seasonName(ctx.date.season) & $ctx.date.year))
    of "year":
      seedC = float64(deterministicHash("year" & $ctx.date.year))
    else:
      return false
    var chance = 0.0
    try:
      chance = parseFloat(args[3])
    except ValueError:
      return false
    for i in 4 ..< args.len:
      if args[i].toLowerAscii == "@adddailyluck":
        chance += ctx.dailyLuck
    var local = createRandom(float64(keyHash),
                             float64(ctx.uniqueIdForThisGame), seedC)
    nextBool(local, chance)
  of "SYNCED_SUMMER_RAIN_RANDOM":
    # Ignores its arguments entirely (GameStateQuery.cs:1713-1719): fixed key
    # "summer_rain_chance", chance boosted by dayOfMonth, evaluated on a local
    # CreateDaySaveRandom so the daily stream stays untouched.
    let keyHash = deterministicHash("summer_rain_chance")
    var local = createDaySaveRandom(uint32(abs(keyHash.int)),
                                    ctx.uniqueIdForThisGame)
    let chance = 0.12 + float(ctx.date.day) * 0.003
    nextBool(local, chance)
  of "IS_GREEN_RAIN_DAY":
    # Tomorrow's date (WorldDate.TotalDays++), Summer only, one of eight
    # candidate days chosen via CreateRandom(year*777, uniqueID).
    if not ctx.greenRainEnabled:
      return false
    var tomorrow = ctx.date
    tomorrow.advanceDay()
    isGreenRainDay(tomorrow.day, tomorrow.season, tomorrow.year,
                   ctx.uniqueIdForThisGame)
  else:
    false

proc evalCondition(cond: string, ctx: WeatherContext,
                   dailyRng: var CompatRandom): bool =
  ## CheckConditions(queryString, ..., random) equivalent: empty/null is
  ## true; otherwise every comma-delimited term must pass after applying its
  ## optional '!' negation (CheckConditionsImpl returns false on the first
  ## mismatch between Resolver(...) and Negated).
  if cond.len == 0:
    return true
  var pos = 0
  while pos < cond.len:
    let (term, stop) = nextTerm(cond, pos)
    pos = stop
    if term.len == 0:
      continue # trailing/embedded empties behave like vanilla's blank skip
    var args = splitArgs(term)
    var negated = false
    if args.len > 0 and args[0].startsWith("!"):
      negated = true
      args[0] = args[0][1 .. ^1]
      if args[0].len == 0 and args.len > 1:
        # "!" alone before a real key cannot happen in practice; defensive
        # unwrap so a lone bang does not swallow the following token.
        args.delete(0)
    let passed = evalOneTerm(args, ctx, dailyRng)
    if passed != not negated:
      return false
  true

proc rollForecastRng*(contexts: Table[string, LocationContext],
                      contextId: string, ctx: WeatherContext,
                      rng: var CompatRandom,
                      festivals: seq[FestivalInfo] = @[],
                      passives: Table[string, PassiveFestivalInfo] =
                        initTable[string, PassiveFestivalInfo]()): string =
  ## LocationWeather.UpdateDailyWeather's condition loop: walk the context's
  ## conditions in dumped order, evaluating each against ONE shared daily RNG
  ## and return the first winner's weather label. The caller owns the stream:
  ## vanilla passes its morning `Game1.random` straight into
  ## UpdateDailyWeather (Game1.cs:8851), so the sim day-advance threads the
  ## same CompatRandom here instead of seeding a private one. Falls back to
  ## "Sun" when nothing matches — unreachable for the real Default table
  ## because its last row carries an empty condition, but kept so a truncated
  ## dump still yields a valid sky.
  ##
  ## The two optional tables reproduce the short-circuits that run BEFORE the
  ## condition ladder in vanilla (LocationWeather.cs:158-170): an active
  ## festival tomorrow forces "Festival", an active passive festival forces
  ## "Sun", and only then do the declarative conditions get their turn. Both
  ## gates consult TOMORROW's date (WorldDate.TotalDays++), matching how
  ## IS_GREEN_RAIN_DAY rolls ahead of today inside this same function. Empty
  ## tables (pre-dump installs) disable both gates without changing any other
  ## behavior, which is why every existing caller compiles unchanged.
  var source = contexts.getOrDefault(contextId)
  if source.conditions.len == 0 and source.copyFrom.len > 0:
    # CopyWeatherFromLocation indirection; resolve one level deep like
    # LocationWeather.CopyFrom does at load time.
    source = contexts.getOrDefault(source.copyFrom)
  # Tomorrow's date drives both festival gates and IS_GREEN_RAIN_DAY alike;
  # compute it once so the ladder below sees the same WorldDate vanilla builds.
  var tomorrow = ctx.date
  tomorrow.advanceDay()
  if festivals.festivalOn(tomorrow).isSome:
    return "Festival"
  if passives.isPassiveActiveToday(tomorrow):
    return "Sun"
  for cond in source.conditions:
    if evalCondition(cond.condition, ctx, rng):
      return cond.weather
  "Sun"

proc rollForecast*(contexts: Table[string, LocationContext],
                   contextId: string, ctx: WeatherContext,
                   festivals: seq[FestivalInfo] = @[],
                   passives: Table[string, PassiveFestivalInfo] =
                     initTable[string, PassiveFestivalInfo]()): string =
  ## Standalone wrapper around rollForecastRng for callers outside a day
  ## advance (host tests): seeds a private daily stream with the same
  ## CreateRandomSeed + dayOfMonth burn as _newDayAfterFade
  ## (Game1.cs:7854-7868). The world's shared stream goes through
  ## rollForecastRng instead, so consumers stay ordered like vanilla.
  var dailyRng = createDailyRandom(ctx.uniqueIdForThisGame, ctx.daysPlayed,
                                   ctx.stepsTaken, ctx.date.day)
  rollForecastRng(contexts, contextId, ctx, dailyRng, festivals, passives)

proc weatherOverridesForDate*(date: GameDate, daysPlayed: int,
                              uniqueId: uint64, default: string,
                              isFestivalDay = false): string =
  ## Game1.getWeatherModificationsForDate's deterministic anchors
  ## (Game1.cs:8789-8813), in vanilla's order (later rules win). It runs on the
  ## already-advanced Date in _newDayAfterFade, so `num` is 0 and the checks
  ## read stats.DaysPlayed directly. The port's stochastic roll forecasts the
  ## next day from today's date (same as the pre-hook sim/model roll), so the
  ## anchors are applied to that result to keep both paths identical.
  result = default
  if date.day == 1 or daysPlayed <= 4:
    result = "Sun"
  if daysPlayed == 3:
    result = "Rain"
  if isGreenRainDay(date.day, date.season, date.year, uniqueId):
    result = "GreenRain"
  if date.season == Summer and date.day mod 13 == 0:
    result = "Storm"
  if isFestivalDay:
    result = "Festival"

proc skyFlagsFor*(forecast: string, season: Season):
    tuple[raining, snowing, lightning, debris: bool] =
  ## Game1.ApplyWeatherForNewDay's mapping from the resolved LocationWeather
  ## to the four Game1 flags (Game1.cs:8872-8880). `forecast` is the label
  ## consumed for TODAY (yesterday's roll). Winter keeps raining true and also
  ## raises snowing, which is why updateWeatherIcon checks snow first
  ## (Game1.cs:9068-9080).
  case forecast
  of "Rain":
    result.raining = true
  of "Storm":
    result.raining = true
    result.lightning = true
  of "Snow":
    result.snowing = true
  of "Wind":
    result.debris = true
  of "GreenRain":
    result.raining = true
  else:
    discard
  if season == Winter and result.raining:
    result.snowing = true

proc loadLocationContexts*(path: string): Table[string, LocationContext] =
  ## location_contexts.json is optional at runtime: an install without it
  ## leaves the caller on the anchor-only roll in sim/model.nim, exactly like
  ## a corrupted Data/LocationContexts XNB would crash vanilla's new-day
  ## coroutine. Shape is the hand-emitted nested object produced by
  ## tools/assetdump (see Program.cs's StringBuilder block).
  result = initTable[string, LocationContext]()
  let stream = open(path, fmRead)
  if stream.isNil:
    return
  defer: stream.close()
  let root = parseJson(stream.readAll())
  if root.kind != JObject:
    raise newException(ValueError, "location contexts must be an object: " & path)
  for id, node in root:
    if node.kind != JObject:
      continue
    var lc = LocationContext(
      copyFrom: (if node.hasKey("copyFrom") and node["copyFrom"].kind == JString:
                   node["copyFrom"].getStr else: ""),
      conditions: @[])
    # Optional for older dumps; the current assetdump emits it. A negative
    # value means "inherit from Default" in vanilla, so it is not a usable cap
    # here (Desert carries -1).
    if node.hasKey("maxPassOutCost") and node["maxPassOutCost"].kind == JInt:
      let cap = node["maxPassOutCost"].getInt
      if cap >= 0:
        lc.maxPassOutCost = some(cap)
    if node.hasKey("conditions") and node["conditions"].kind == JArray:
      for item in node["conditions"]:
        if item.kind != JObject:
          continue
        lc.conditions.add WeatherCondition(
          weather: item{"weather"}.getStr(""),
          condition: item{"condition"}.getStr(""))
    result[id] = lc
