## Wave 12 - core fidelity.
##
## Pins the ordering fix around getWeatherModificationsForDate (the anchors
## apply to the forecast CONSUMED for today, then the stochastic ladder rolls
## tomorrow), the Farmer.DailyLuck derivation (Special Charm + clamp), the
## debug_start intro skip, and the deliberate "saves stay plain XML" rule.

import std/[strutils, tables, unittest]

import stardew_ps3/sim/[calendar, model, weather]
import stardew_ps3/host/session
import stardew_ps3/[save_xml, save_zlib]

suite "wave12 weather override ordering":
  test "day-3 rain anchor lands on the consumed day":
    # Game1.cs:8834 overrides weatherForTomorrow BEFORE UpdateDailyWeather
    # (:8851) consumes it. DaysPlayed is 0-based, so the Rain anchor at
    # DaysPlayed == 3 is the morning of Spring 4.
    var state = initGameSave()
    state.advanceToNextDay() # -> spring 2, daysPlayed 1
    state.advanceToNextDay() # -> spring 3, daysPlayed 2
    check not state.isRaining
    state.advanceToNextDay() # -> spring 4, daysPlayed 3: Rain today
    check state.isRaining
    state.advanceToNextDay() # -> spring 5
    check not state.isRaining

  test "tutorial Sun guard beats a saved Rain forecast on early days":
    # Game1.cs:8793-8796: date.DayOfMonth == 1 or DaysPlayed <= 4 forces Sun.
    var state = initGameSave()
    state.date = initGameDate(2, Spring, 1)
    state.weatherForTomorrow = "Rain"
    state.advanceToNextDay() # daysPlayed becomes 1
    check not state.isRaining

  test "summer 13 anchor forces Storm today, not only tomorrow":
    # Game1.cs:8805-8808.
    var state = initGameSave()
    state.date = initGameDate(12, Summer, 1)
    state.daysPlayed = 100
    state.weatherForTomorrow = "Sun"
    state.advanceToNextDay() # -> summer 13
    check state.isRaining
    check state.isLightning

  test "green rain day resolves to a rainy sky":
    # getWeatherModificationsForDate (Game1.cs:8801-8804).
    var state = initGameSave()
    state.uniqueIdForThisGame = 1234567'u64
    var target = 0
    for day in 1 .. 28:
      if isGreenRainDay(day, Summer, 1, state.uniqueIdForThisGame):
        target = day
        break
    check target > 1
    state.date = initGameDate(target - 1, Summer, 1)
    state.daysPlayed = 100
    state.weatherForTomorrow = "Sun"
    state.advanceToNextDay()
    check state.isRaining

suite "wave12 weather query modifiers":
  test "@addDailyLuck adds Farmer.DailyLuck to RANDOM":
    # GameStateQuery.cs:202-213. A 0.5 chance with +0.6 luck always passes; the
    # same context without the modifier is used to find a seed where it fails.
    proc ctxFor(days: uint32, luck: float64): WeatherContext =
      WeatherContext(date: initGameDate(1, Spring, 1), daysPlayed: days,
                     uniqueIdForThisGame: 1234567'u64,
                     greenRainEnabled: false, dailyLuck: luck)
    var plain = initTable[string, LocationContext]()
    plain["Default"] = LocationContext(
      conditions: @[WeatherCondition(weather: "Rain", condition: "RANDOM 0.5")])
    var lucky = initTable[string, LocationContext]()
    lucky["Default"] = LocationContext(conditions: @[
      WeatherCondition(weather: "Rain", condition: "RANDOM 0.5 @addDailyLuck")])
    var weakSeed = 0'u32
    for days in 1'u32 .. 200'u32:
      if rollForecast(plain, "Default", ctxFor(days, 0.0)) == "Sun":
        weakSeed = days
        break
    check weakSeed > 0
    check rollForecast(plain, "Default", ctxFor(weakSeed, 0.0)) == "Sun"
    check rollForecast(lucky, "Default", ctxFor(weakSeed, 0.6)) == "Rain"

suite "wave12 daily luck":
  test "Special Charm adds 0.025 (Farmer.cs:1618)":
    var state = initGameSave()
    state.dailyLuck = 0.05
    check abs(effectiveDailyLuck(state) - 0.05) < 1e-12
    state.farmer.mail.received.add SpecialCharmMail
    check state.farmer.hasSpecialCharm
    check abs(effectiveDailyLuck(state) - 0.075) < 1e-12

  test "DailyLuck clamps to [-0.2, 0.2]":
    var state = initGameSave()
    state.dailyLuck = 0.19
    state.farmer.mail.received.add SpecialCharmMail
    check abs(effectiveDailyLuck(state) - 0.2) < 1e-12
    state.dailyLuck = -0.25
    check abs(effectiveDailyLuck(state) - (-0.2)) < 1e-12

  test "derivation never mutates the persisted shared value":
    # <dailyLuck> is team.sharedDailyLuck (SaveGame.cs:108,381), so the save
    # keeps the raw value and only gameplay reads the derived DailyLuck.
    var state = initGameSave()
    state.dailyLuck = 0.15
    state.farmer.mail.received.add SpecialCharmMail
    check abs(effectiveDailyLuck(state) - 0.175) < 1e-12
    check state.dailyLuck == 0.15

suite "wave12 debug start":
  test "world debug starts skip the splash/title":
    for key in ["town", "forest", "desert", "caldera", "cinema", "farm",
                "seedshop", "slots", "introcutscene", "carpenter"]:
      check debugStartSkipsIntro(key)

  test "title submenus and the empty value keep the title":
    check not debugStartSkipsIntro("")
    for key in ["customize", "newgameui", "loadgame", "loadmenu"]:
      check not debugStartSkipsIntro(key)

suite "wave12 save framing":
  test "saves are still written as plain XML, never zlib":
    # save_zlib only decompresses: SaveGame.Load reads both, and keeping the
    # written form plain XML preserves the byte-for-byte round-trip contract.
    let save = loadSaveXml(
      "<SaveGame><player><name>Lin</name><money>10</money></player>" &
      "<dayOfMonth>1</dayOfMonth></SaveGame>")
    let written = save.toXml()
    check not isZlib(written)
    check written.startsWith("<SaveGame")
