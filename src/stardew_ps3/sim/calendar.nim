## Stardew calendar and clock rules. Dates advance only through a new day; the
## clock advances in ten-minute steps driven by elapsed simulation time.

type
  Season* = enum
    Spring = 0
    Summer = 1
    Fall = 2
    Winter = 3

  GameDate* = object
    day*: int
    season*: Season
    year*: int

  GameClock* = object
    timeOfDay*: int       ## HHMM, exactly as the original stores it.
    paused*: bool
    accumulatedMs*: float64

const
  DaysPerSeason* = 28
  FirstMorningTime* = 600
  LastPlayableTime* = 2600
  RealMsPerTenGameMinutes* = 7000.0

proc initGameDate*(day: int, season: Season, year: int): GameDate =
  doAssert day in 1 .. DaysPerSeason
  doAssert year >= 1
  GameDate(day: day, season: season, year: year)

proc seasonFromSaveIndex*(index: int): Season =
  case index
  of 0: Spring
  of 1: Summer
  of 2: Fall
  of 3: Winter
  else: Spring

proc saveIndex*(season: Season): int =
  ord(season)

proc seasonName*(season: Season): string =
  case season
  of Spring: "spring"
  of Summer: "summer"
  of Fall: "fall"
  of Winter: "winter"

proc advanceDay*(date: var GameDate) =
  ## Mirrors Game1.newDay: day 29 rolls into the next season, and winter into
  ## the next year.
  inc date.day
  if date.day > DaysPerSeason:
    date.day = 1
    if date.season == Winter:
      date.season = Spring
      inc date.year
    else:
      date.season = Season(ord(date.season) + 1)

proc newGameClock*(): GameClock =
  GameClock(timeOfDay: FirstMorningTime)

proc resetForNewDay*(clock: var GameClock) =
  clock.timeOfDay = FirstMorningTime
  clock.paused = false
  clock.accumulatedMs = 0.0

proc advance*(clock: var GameClock, deltaSeconds: float64): int =
  ## Returns how many ten-minute clock updates occurred. Rendering cadence is
  ## irrelevant: the caller supplies simulated seconds, not frame counts.
  if clock.paused or deltaSeconds <= 0.0:
    return 0
  clock.accumulatedMs += deltaSeconds * 1000.0
  while clock.accumulatedMs >= RealMsPerTenGameMinutes and
        clock.timeOfDay < LastPlayableTime:
    clock.accumulatedMs -= RealMsPerTenGameMinutes
    clock.timeOfDay += 10
    if clock.timeOfDay mod 100 >= 60:
      clock.timeOfDay = clock.timeOfDay - clock.timeOfDay mod 100 + 100
    clock.timeOfDay = min(clock.timeOfDay, LastPlayableTime)
    inc result

proc timeString*(clock: GameClock): string =
  let hour24 = clock.timeOfDay div 100
  let minute = clock.timeOfDay mod 100
  let hour12 = if hour24 mod 12 == 0: 12 else: hour24 mod 12
  let suffix = if hour24 < 12: "am" else: "pm"
  $hour12 & ":" & (if minute < 10: "0" else: "") & $minute & " " & suffix

proc convertTimeToMinutes*(timeOfDay: int): int =
  ## Utility.ConvertTimeToMinutes (Utility.cs:2630-2633): 26-hour HHMM to
  ## minutes since midnight (2600 -> 1560).
  timeOfDay div 100 * 60 + timeOfDay mod 100

proc calculateMinutesUntilMorning*(timeOfDay, daysElapsed = 1): int =
  ## Utility.CalculateMinutesUntilMorning (Utility.cs:2584-2601), used by
  ## Object.minutesElapsed for DaysUntilReady outputs. The useful day is 1600
  ## minutes (26 hours - 6am to 6am), not 1200/1440. This is a literal
  ## transcription with no clamp: Game1's clock already caps timeOfDay at 2600
  ## (Game1.cs:5896), so out-of-contract inputs still evaluate the formula.
  if daysElapsed < 1:
    return 0
  convertTimeToMinutes(2600) - convertTimeToMinutes(timeOfDay) + 400 +
    (daysElapsed - 1) * 1600
