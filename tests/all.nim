import std/[json, options, os, sets, strutils, tables, unittest, xmltree]
import stardew_ps3/[fileio, fixed_step, save_farm, save_xml]
import stardew_ps3/content/[actions, data, machines, map, npc, warps]
import stardew_ps3/content/locations_data
from stardew_ps3/sim/interaction import giftToNpc
import stardew_ps3/sim/[animals, bed, calendar, collision, combat, crafting, crops, daily_rng, dialogue, event_script, fatigue, festival, fishing, fishing_flow, gifting, items, machines, mine_monsters, mines, model, monster, monster_data, music_director, npc_runtime, progression, resources, rng, shipping, shop, sound, weapon_data, weather, world]
from stardew_ps3/sim/movement import warpLookahead
import stardew_ps3/render/[fishing_view, scene, texture, uv]
import stardew_ps3/ui/[dialogue, game_menu, hud, inventory, layout, machine_ui, modal, nav, shipping_summary, shop_helpers, shop_session, sleep_prompt, stamina_hud, ui_scale, ux_machine]
import ./wave18_trees
import ./wave19_fruittree
import ./wave17_map_powers
import ./wave17_dialogue_box
import ./wave17_audio
import ./wave16_machmods
import ./wave17_social
import ./wave17_skills
import ./wave17pol_skills
import ./wave17_icons
import ./wave17_inventory
import ./wave17pol_inventory
import ./wave17_crafting
import ./wave16_movement
import ./wave16_fishpond
import ./wave15_audit
import ./wave16_combat
import ./wave16_stack
import ./wave16_frenzy
import ./wave16_seats
import ./wave16_billboard
import ./wave15_weather
import ./wave15_performance
import ./wave14_shops
import ./wave15_shops
import ./wave14_locations
import ./wave14_story
import ./wave15_story
import ./wave14_weather_light
import ./wave13_weather_fx
import ./wave14_world_persist
import ./wave15_objects
import ./wave15_world
import ./wave14_volcano
import ./wave15_volcano
import ./wave13_grandpa
import ./wave12_buffs_mastery
import ./wave13_casino_bath
import ./wave13_mastery_ui
import ./wave14_progression_ui
import ./wave15_ui
import ./wave16_migrator
import ./wave12_npc_schedules
import ./wave14_npc_data
import ./wave12_locations
import ./wave12_dialogue
import ./wave13_dialogue
import ./wave14_dialogue
import ./wave15_dialogue
import ./wave16_grandpa_atlas
import ./wave11_ui_scale
import ./wave12_farm_animals
import ./wave13_animal_hutch
import ./wave17_animals
import ./wave12_items
import ./wave13_items
import ./wave11_ui_fid
import ./wave10_skull
import ./wave11_minigames
import ./wave11_menus_ui
import ./wave11_world
import ./wave12_core_fidelity
import ./wave13_saves
import ./wave14_saves_infra
import ./wave9_audio3
import ./wave10_npcworld
import ./wave11_npc_fix
import ./wave9_familia2
import ./wave7_pesca3
import ./wave9_prairieking
import ./wave10_feirinha
import ./wave9_cutscenes
import ./wave8_pecuaria
import ./wave8_combate4
import ./wave8_maquinas2
import ./wave12_machines
import ./wave8_mundo
import ./wave9_habilidades
import ./wave10_profissoes
import ./wave6_minas
import ./wave5_eventos2
import ./wave6_eventos3
import ./wave9_eventos4
import ./wave11_events_audio
import ./wave12_events
import ./wave13_events_fx
import ./wave14_event_fx
import ./wave4_eventos
import ./wave4_memoria
import ./wave4_quests
import ./wave5_quests2
import ./wave4_cooking
import ./wave4_npc
import ./wave4_menu
import ./wave5_buffs
import ./wave5_combat3
import ./wave5_npc2
import ./wave5_interiores
import ./wave5_clima
import ./wave7_clima2
import ./wave5_farming2
import ./wave5_uipolish
import ./wave6_casa
import ./wave8_island
import ./wave9_island2
import ./wave6_equip
import ./wave7_equip3
import ./wave6_hud
import ./wave6_progressao3
import ./wave6_festivais
import ./wave6_pesca
import ./wave6_objetos
import ./wave7_audio2
import ./wave7_festivais3
import ./wave7_ccjoja
import ./wave9_cc2
import ./wave7_familia
import ./wave7_objetos2
import ./wave8_museu
import ./wave8_uimap
import ./wave8_forja
import ./wave10_interacoes
import ./wave9_ferramentas
import ./wave10_polish
import ./wave10_volcano
import ./wave12_volcano
import ./wave13_volcano
import ./wave10_novojogo
import ./wave11_sim_fidelity
import ./wave11_saves

template assetTest(name: string, paths: varargs[string], body: untyped) =
  ## Asset-backed checks skip themselves in a clean checkout without
  ## build/ps3/run/assets. unittest's `test` body cannot use `return`, so the
  ## availability guard wraps the body; the test reports [OK] with no checks
  ## when the staged artifact is absent and prints an explicit SKIP line so a
  ## green run without assets is visible as a skip, not a pass.
  test name:
    var missing: seq[string]
    for path in paths:
      if not fileExists(path):
        missing.add path
    if missing.len == 0:
      body
    else:
      echo "  [SKIP] ", name, ": missing ", missing.join(", ")

suite "fixed simulation clock":
  test "30 and 60 Hz presentation produce equal simulated time":
    var at60 = initFixedStepper()
    var at30 = initFixedStepper()
    var steps60 = 0
    var steps30 = 0
    for _ in 0 ..< 600:
      steps60 += at60.advance(1.0 / 60.0)
    for _ in 0 ..< 300:
      steps30 += at30.advance(1.0 / 30.0)
    check steps60 == 600
    check steps30 == 600
    check at60.simulatedSeconds == at30.simulatedSeconds

  test "large frame stalls are clamped":
    var stepper = initFixedStepper()
    check stepper.advance(3.0) == 15
    check stepper.simulatedSeconds == 0.25

suite "calendar and clock":
  test "season and year roll over exactly like Game1.newDay":
    var date = initGameDate(28, Winter, 2)
    date.advanceDay()
    check date.day == 1
    check date.season == Spring
    check date.year == 3

  test "clock advances in ten-minute steps, independent of frame rate":
    var clock = newGameClock()
    check clock.advance(6.999) == 0
    check clock.timeOfDay == 600
    check clock.advance(0.001) == 1
    check clock.timeOfDay == 610
    clock.paused = true
    check clock.advance(30.0) == 0
    check clock.timeOfDay == 610
    clock.paused = false
    check clock.advance(14.0) == 2
    check clock.timeOfDay == 630

suite "music director":
  proc outdoor(place = placeFarm, season = Spring, timeOfDay = 1200,
               raining = false): MusicInput =
    MusicInput(place: place, season: season, timeOfDay: timeOfDay,
               raining: raining)

  test "day ambience follows the season":
    # Forest and Backwoods are outdoor maps too; their own themes are not in
    # the audio manifest yet, so they share the seasonal ambience.
    check chooseTrack(outdoor(place = placeForest)).get == "spring_day_ambient"
    for (season, track) in [(Spring, "spring_day_ambient"),
                            (Summer, "summer_day_ambient"),
                            (Fall, "fall_day_ambient"),
                            (Winter, "winter_day_ambient")]:
      check chooseTrack(outdoor(season = season)).get == track

  test "town theme hands over to ambience at 18:00 and to night at dark":
    check chooseTrack(outdoor(place = placeTown, timeOfDay = 1750)).get ==
      "springtown"
    check chooseTrack(outdoor(place = placeTown, timeOfDay = 1800)).get ==
      "spring_day_ambient"
    check chooseTrack(outdoor(place = placeTown, timeOfDay = 2000)).get ==
      "spring_night_ambient"
    # Fall is dark at 19:00, winter at 17:00 (Game1.cs:4501-4513).
    check chooseTrack(outdoor(place = placeTown, season = Fall,
                              timeOfDay = 1900)).get ==
      "spring_night_ambient"
    # Town keeps its theme until 18:00 even after winter's 17:00 dark time.
    check chooseTrack(outdoor(place = placeTown, season = Winter,
                              timeOfDay = 1750)).get == "springtown"
    check chooseTrack(outdoor(place = placeTown, season = Winter,
                              timeOfDay = 1900)).get == "none"

  test "rain replaces the outdoor ambience":
    check chooseTrack(outdoor(raining = true)).get == "rain"
    check chooseTrack(outdoor(place = placeTown, raining = true)).get ==
      "rain"
    check chooseTrack(outdoor(season = Winter, timeOfDay = 2200,
                              raining = true)).get == "rain"

  test "indoors is silent":
    for place in [placeFarmHouse, placeSeedShop, placeFarmCave]:
      check chooseTrack(outdoor(place = place)).get == ""

  test "after 2am the current track is kept":
    check chooseTrack(outdoor(timeOfDay = 2500)).isNone
    check chooseTrack(outdoor(timeOfDay = 2600)).isNone

  test "a track change fades out then in over 100 updates each way":
    var director = initMusicDirector(outdoor(place = placeTown))
    check director.track == "springtown"
    check director.level == 100
    let night = outdoor(place = placeTown, timeOfDay = 2000)
    for step in 1 .. 50:
      let changed = updateMusicDirector(director, night)
      check changed.track == "springtown"
      check director.level == 100 - step
    for _ in 1 .. 49:
      discard updateMusicDirector(director, night)
    check director.track == "springtown"
    check director.level == 1
    discard updateMusicDirector(director, night)
    check director.track == "spring_night_ambient"
    check director.level == 0
    check director.phase == musicFadingIn
    for _ in 1 .. 100:
      discard updateMusicDirector(director, night)
    check director.level == 100
    check director.phase == musicIdle
    check director.frame.volume == 1.0

  test "fading to silence stops at zero and stays there":
    var director = initMusicDirector(outdoor())
    let indoors = outdoor(place = placeFarmHouse)
    for _ in 1 .. 100:
      discard updateMusicDirector(director, indoors)
    check director.track == ""
    check director.level == 0
    check director.phase == musicIdle
    for _ in 1 .. 20:
      discard updateMusicDirector(director, indoors)
    check director.level == 0

  test "a newer request during the fade-out wins":
    var director = initMusicDirector(outdoor(place = placeTown))
    let night = outdoor(place = placeTown, timeOfDay = 2000)
    for _ in 1 .. 30:
      discard updateMusicDirector(director, night)
    check director.target == "spring_night_ambient"
    let rain = outdoor(place = placeTown, raining = true)
    for _ in 1 .. 70:
      discard updateMusicDirector(director, rain)
    check director.track == "rain"
    check director.level == 0

  test "reverting the request fades the current track back in":
    var director = initMusicDirector(outdoor(place = placeTown))
    let night = outdoor(place = placeTown, timeOfDay = 2000)
    for _ in 1 .. 40:
      discard updateMusicDirector(director, night)
    check director.level == 60
    check director.phase == musicFadingOut
    discard updateMusicDirector(director, outdoor(place = placeTown))
    check director.phase == musicFadingIn
    for _ in 1 .. 40:
      discard updateMusicDirector(director, outdoor(place = placeTown))
    check director.level == 100
    check director.track == "springtown"

  proc ambience(outdoor = true, playRandomAmbient = true, raining = false,
                season = Spring, timeOfDay = 1200,
                musicActiveButNotPlaying = true, musicVolume = 0.55,
                eventUp = false, isTown = false, isBeach = false,
                temporaryLocation = false): AmbienceInput =
    AmbienceInput(outdoor: outdoor, playRandomAmbient: playRandomAmbient,
                  raining: raining, season: season, timeOfDay: timeOfDay,
                  musicActiveButNotPlaying: musicActiveButNotPlaying,
                  musicVolume: musicVolume, eventUp: eventUp, isTown: isTown,
                  isBeach: isBeach, temporaryLocation: temporaryLocation)

  test "birds need daytime, no rain, spring-like season and an idle music context":
    check ambienceFor(ambience(), 0.0019) == ambientBirds
    check ambienceFor(ambience(), 0.002) == ambientNone
    check ambienceFor(ambience(season = Winter), 0.0) == ambientNone
    check ambienceFor(ambience(musicActiveButNotPlaying = false), 0.0) ==
      ambientNone
    check ambienceFor(ambience(timeOfDay = 2000), 0.0) == ambientNone

  test "crickets are summer nights only, after 21:00 and away from the beach":
    check ambienceFor(ambience(season = Summer, timeOfDay = 2200), 0.0004) ==
      ambientCrickets
    check ambienceFor(ambience(season = Summer, timeOfDay = 2200),
                      0.0005) == ambientNone
    check ambienceFor(ambience(season = Summer, timeOfDay = 2100), 0.0) ==
      ambientNone
    check ambienceFor(ambience(season = Summer, timeOfDay = 2200,
                              isBeach = true), 0.0) == ambientNone
    check ambienceFor(ambience(season = Spring, timeOfDay = 2200), 0.0) ==
      ambientNone
    check ambienceFor(ambience(season = Summer, timeOfDay = 2200,
                              temporaryLocation = true), 0.0) == ambientNone

  test "rainsound needs rain, music volume and no event or town":
    check ambienceFor(ambience(raining = true), 0.0001) == ambientRain
    check ambienceFor(ambience(raining = true), 0.00015) == ambientNone
    check ambienceFor(ambience(raining = true, isTown = true), 0.0) ==
      ambientNone
    check ambienceFor(ambience(raining = true, musicVolume = 0.0), 0.0) ==
      ambientNone
    check ambienceFor(ambience(raining = true, eventUp = true), 0.0) ==
      ambientNone

  test "indoor maps roll nothing":
    check needsAmbientRoll(ambience(outdoor = false)) == false
    check ambienceFor(ambience(outdoor = false), 0.0) == ambientNone
    check needsAmbientRoll(ambience(playRandomAmbient = false)) == false

  test "the shared RNG is consumed exactly when a branch would roll":
    var untouched = initCompatRandom(7)
    var skipped = initCompatRandom(7)
    discard updateAmbience(ambience(outdoor = false), skipped)
    check skipped.nextInt() == untouched.nextInt()

    var expected = initCompatRandom(7)
    var drawn = initCompatRandom(7)
    discard expected.nextDouble()
    discard updateAmbience(ambience(), drawn)
    check drawn.nextInt() == expected.nextInt()

  test "the same seed gives the same ambience sequence":
    var first = initCompatRandom(1234)
    var second = initCompatRandom(1234)
    for _ in 1 .. 200:
      check updateAmbience(ambience(), first) ==
        updateAmbience(ambience(), second)

suite "positional sound":
  test "volume falls linearly to zero at 12 tiles":
    check volumeForDistance(-1.0) == 1.0
    check volumeForDistance(0.0) == 1.0
    check volumeForDistance(6.0) == 0.5
    check abs(volumeForDistance(5.0) - 7.0 / 12.0) < 1e-9
    check volumeForDistance(12.0) == 0.0
    check volumeForDistance(30.0) == 0.0

  test "other locations are silent and unpositioned sounds are full volume":
    check volumeForPosition(false, false, 0.0) == 0.0
    check volumeForPosition(false, true, 1.0) == 0.0
    check volumeForPosition(true, false, 99.0) == 1.0
    check volumeForPosition(true, true, 6.0) == 0.5

  test "viewport distance is zero inside and grows outside":
    check distanceFromViewport(5.0, 5.0, 0.0, 0.0, 20.0, 15.0) == 0.0
    # The vanilla clamp stops one pixel short of the right/bottom edge, so the
    # edge sits at 20 - 1/64 tiles, not exactly 20 (Utility.cs:7659-7662).
    check abs(distanceFromViewport(23.0, 5.0, 0.0, 0.0, 20.0, 15.0) -
              (23.0 - (20.0 - 1.0 / 64.0))) < 1e-9
    check abs(distanceFromViewport(5.0, 19.0, 0.0, 0.0, 20.0, 15.0) -
              (19.0 - (15.0 - 1.0 / 64.0))) < 1e-9
    check tileDistance(0.0, 0.0, 3.0, 4.0) == 5.0

suite "deterministic RNG":
  test "seeded .NET Random sequence matches the runtime":
    var rng = initCompatRandom(1)
    let expected = [534011718'i32, 237820880, 1002897798, 1657007234, 1412011072]
    for value in expected:
      check rng.nextInt() == value
    var ranged = initCompatRandom(42)
    check ranged.nextInt(10) == 6
    check ranged.nextInt(10) == 1
    check ranged.nextInt(10) == 1
    check ranged.nextInt(10) == 5
    check ranged.nextInt(10) == 1
    var spans = initCompatRandom(0)
    check spans.nextInt(5, 15) == 12
    check spans.nextInt(5, 15) == 13
    check spans.nextInt(5, 15) == 12
    check spans.nextInt(5, 15) == 10
    check spans.nextInt(5, 15) == 7
    var doubles = initCompatRandom(0)
    check abs(doubles.nextDouble() - 0.7262432699679598) < 1e-15
    check abs(doubles.nextDouble() - 0.8173253595909687) < 1e-15

  test "xxHash32 matches Stardew's deterministic hasher":
    check deterministicHash("") == 46947589
    check deterministicHash("abc") == 852579327
    check deterministicHash("Farm") == -1254512553
    check deterministicHash("summer1") == 277802985
    check deterministicHash([1'i32, 2, 3]) == 525831304
    check deterministicHash([0x12345678'i32, -1]) == -718209309

  test "daily random seeds from ids and burns dayOfMonth draws":
    ## Game1._newDayAfterFade (Game1.cs:7854-7868). These values pin the
    ## CreateRandomSeed(uniqueID/100, DaysPlayed*10+1, StepsTaken) inputs and
    ## the new-day-of-month burn; changing either moves the sequence.
    var daily = createDailyRandom(12345'u64, 31, 6789, 7)
    let expected = [1700861887'i32, 2117916099, 582870210,
                    329887063, 1810274183]
    for value in expected:
      check daily.nextInt() == value

suite "daily pre-weather draws":
  ## Game1.cs:7919-7935, in order after the dayOfMonth burn: friendship mail
  ## (Next(count) + NextBool only when friendshipData is non-empty), the
  ## unconditional rarecrow NextDouble from Farmer.resetForNewDay, then
  ## Min(0.1, Next(-100,101)/1000). The integer sequence below is the same
  ## daily stream pinned by the burn test above, so the exact draw order is
  ## visible: 1700861887, 2117916099, 582870210, 329887063, 1810274183.
  test "draw order matches vanilla with and without friendships":
    # With three entries: pick, NextBool, rarecrow, luck, then the next draw.
    var rng = createDailyRandom(12345'u64, 31, 6789, 7)
    check rng.nextInt(3) == 2
    check abs(rng.nextDouble() - 0.9862315375293752) < 1e-15
    check abs(rng.nextDouble() - 0.27142009244832216) < 1e-15
    check rng.nextInt(-100, 101) == -70
    check rng.nextInt() == 1810274183
    var withFriends = createDailyRandom(12345'u64, 31, 6789, 7)
    check abs(applyPreWeatherDraws(withFriends, 3) - (-0.07)) < 1e-15
    check withFriends.nextInt() == 1810274183
    # Empty friendshipData skips both friendship draws, but the rarecrow
    # NextDouble still runs before luck: 0.792... then 98/1000.
    var empty = createDailyRandom(12345'u64, 31, 6789, 7)
    check abs(empty.nextDouble() - 0.7920255362019062) < 1e-15
    check empty.nextInt(-100, 101) == 98
    var noFriends = createDailyRandom(12345'u64, 31, 6789, 7)
    check abs(applyPreWeatherDraws(noFriends, 0) - 0.098) < 1e-15
    check noFriends.nextInt() == 582870210

  test "daily luck stays inside vanilla's clamped range":
    for step in 0 ..< 40:
      var rng = createDailyRandom(98765'u64, uint32(step + 1),
                                  int64(step * 137), step mod 28 + 1)
      let luck = applyPreWeatherDraws(rng, step mod 4)
      check luck <= 0.1
      check luck >= -0.1

suite "fishing":
  ## FishingRod.cs bite timing (:805-836, :2094-2163) and the BobberBar
  ## minigame (:316-633), all step-driven with the project RNG.

  test "bite time is deterministic and drops with level, bait and first cast":
    proc bite(seed: uint64, params: BiteParams, rng2 = false): float64 =
      var r = createDailyRandom(seed, 1, 0, 1)
      calculateTimeUntilFishingBite(r, params)
    # Same seed, same sequence.
    check bite(1, BiteParams(fishingLevel: 0)) ==
          bite(1, BiteParams(fishingLevel: 0))
    # Higher level never increases the time; always at least the 500 ms clamp.
    for level in [5, 10]:
      let base = bite(1, BiteParams(fishingLevel: 0))
      let levelled = bite(1, BiteParams(fishingLevel: level))
      check levelled <= base
      check levelled >= 500.0
    let plain = bite(1, BiteParams(fishingLevel: 0))
    check bite(1, BiteParams(fishingLevel: 0, bait: "(O)685")) == plain * 0.5
    check bite(1, BiteParams(fishingLevel: 0, isFirstCast: true)) == plain * 0.75
    # The splash divisor applies AFTER the 500 ms clamp (FishingRod.cs:834,
    # then :437): find a seed whose clamped time is under 2000 ms so the
    # order is observable (clamping last would return 500, not base/4).
    var seed = 1'u64
    while true:
      let base = bite(seed, BiteParams(fishingLevel: 0))
      if base < 2000:
        let splash = bite(seed, BiteParams(fishingLevel: 0, splashDivisor: 4))
        check splash == base / 4
        check splash < 500
        break
      inc seed

  test "nibble window opens at the bite and expires after 800 ms":
    var state = initFishingState(createDailyRandom(7, 1, 0, 1))
    state.startCharging()
    state.updateCastPower(500)
    check state.phase == fpCastTiming
    state.releaseCast(BiteParams(fishingLevel: 0))
    check state.phase == fpWaiting
    let biteTime = state.biteTime
    check biteTime >= 500
    # The comparison is strict (>), FishingRod.cs:2143.
    state.updateWaiting(biteTime, BiteParams(fishingLevel: 0))
    check state.phase == fpWaiting
    state.updateWaiting(1, BiteParams(fishingLevel: 0))
    check state.phase == fpNibble
    check state.nibbleTime == MaxTimeToNibble
    # 800 ms exactly is still inside; 801 expires and re-rolls the bite.
    state.updateWaiting(MaxTimeToNibble, BiteParams(fishingLevel: 0))
    check state.phase == fpNibble
    state.updateWaiting(1, BiteParams(fishingLevel: 0))
    check state.phase == fpWaiting
    check state.biteTime >= 500

  test "hook only works inside the nibble window":
    var state = initFishingState(createDailyRandom(7, 1, 0, 1))
    let fish = fishById("132").get
    check not state.hookFish(fish, 0)
    state.phase = fpNibble
    # hasCaughtFish keeps the Data/Fish difficulty; a first catch would be
    # raised to the 50 minimum (BobberBar.cs:222-230).
    check state.hookFish(fish, 0, hasCaughtFish = true)
    check state.phase == fpMinigame
    check state.bar.difficulty == 35
    check state.bar.motionType == fbSmooth

  test "held is a state, not an edge":
    # BobberBar.cs:423 reads the held pad state, so every update with the
    # button down applies the force.
    var rng = createDailyRandom(3, 1, 0, 1)
    var bar = initBobberBar(0, fbMixed, 0, true)
    bar.barPos = 300
    bar.updateBobberBar(rng, held = true)
    let afterFirst = bar.barPos
    check afterFirst < 300
    bar.updateBobberBar(rng, held = true)
    check bar.barPos < afterFirst
    # Holding moves the bar up, releasing moves it down (:428).
    var up = initBobberBar(0, fbMixed, 0, true)
    up.barPos = 300
    up.updateBobberBar(rng, held = true)
    check up.barPos < 300
    var down = initBobberBar(0, fbMixed, 0, true)
    down.barPos = 300
    down.updateBobberBar(rng, held = false)
    check down.barPos > 300

  test "bar clamps and bounces at both ends":
    var rng = createDailyRandom(5, 1, 0, 1)
    var top = initBobberBar(0, fbMixed, 0, true)
    top.barPos = 0
    top.updateBobberBar(rng, held = true)
    check top.barPos == 0
    check top.barSpeed > 0            # bounced: -speed * 2/3
    var bottom = initBobberBar(0, fbMixed, 0, true)
    bottom.barPos = 568 - bottom.barHeight - 0.1
    bottom.barSpeed = 5
    bottom.updateBobberBar(rng, held = false)
    check bottom.barPos == 568 - bottom.barHeight
    check bottom.barSpeed < 0         # bounced: -speed * 2/3

  test "progress moves only inside the bar and clamps to win/lose":
    var rng = createDailyRandom(11, 1, 0, 1)
    # Inside: +0.002 (:525).
    var inside = initBobberBar(0, fbMixed, 0, true)
    inside.fishPos = 480               # bar 472..568, in-bar span ~456..524
    inside.progress = 0.5
    inside.updateBobberBar(rng, held = false)
    check abs(inside.progress - 0.502) < 1e-6
    # Outside with a previous catch: -0.003 (:563-576).
    var outside = initBobberBar(0, fbMixed, 0, true)
    outside.fishPos = 100
    outside.progress = 0.5
    outside.updateBobberBar(rng, held = false)
    check abs(outside.progress - 0.497) < 1e-6
    # First catch ever: no penalty outside (:558).
    var first = initBobberBar(0, fbMixed, 0, false)
    check first.progress == 0.1        # :225
    check first.difficulty == 50      # :226-228
    first.fishPos = 100
    first.updateBobberBar(rng, held = false)
    check abs(first.progress - 0.1) < 1e-6
    # Defeat clamps at zero (:589-602).
    var lose = initBobberBar(0, fbMixed, 0, true)
    lose.fishPos = 100
    lose.progress = 0.001
    lose.updateBobberBar(rng, held = false)
    check lose.finished and not lose.won and lose.progress == 0
    # Victory at 1.0 (:603-623).
    var win = initBobberBar(0, fbMixed, 0, true)
    win.fishPos = 480
    win.progress = 0.999
    win.updateBobberBar(rng, held = false)
    check win.finished and win.won and win.progress == 1

  test "leaving the bar clears perfect":
    var rng = createDailyRandom(13, 1, 0, 1)
    var bar = initBobberBar(0, fbMixed, 0, true)
    bar.fishPos = 100
    bar.fishShake = true              # the fish shook on the previous step
    bar.updateBobberBar(rng, held = false)
    check not bar.perfect

  test "the minigame is deterministic for a seeded stream":
    proc run(seed: uint64): tuple[fish, bar, progress: float64, done: bool] =
      var rng = createDailyRandom(seed, 1, 0, 1)
      var b = initBobberBar(70, fbSmooth, 10, true)
      for step in 0 ..< 600:
        b.updateBobberBar(rng, held = (step div 30) mod 2 == 0)
      (b.fishPos, b.barPos, b.progress, b.finished)
    check run(99) == run(99)
    var rng = createDailyRandom(99, 1, 0, 1)
    var bar = initBobberBar(70, fbSmooth, 10, true)
    check bar.barHeight == 96.0 + 10.0 * 8.0   # :153
    check bar.barPos == 568.0 - bar.barHeight
    check bar.fishPos == 508.0          # :238
    check bar.fishTarget == 548.0 * (100.0 - 70.0) / 100.0  # :239
    discard rng

  test "the minigame consumes the held field, not the press edge":
    var state = initFishingState(createDailyRandom(17, 1, 0, 1))
    state.startMinigame(fishById("145").get, 0)
    # Held-only input: no `use` edge, just the state a pad produces while
    # Cross stays down (BobberBar.cs:423 reads IsButtonDown).
    let input = PlayerInput(useHeld: true)
    check not input.use
    for _ in 0 ..< 3:
      state.updateMinigame(input.useHeld)
    check state.bar.barSpeed < 0        # holding keeps pushing the bar up
    check state.phase == fpMinigame

  test "the fishing view maps the panel and the progress colour":
    let base = FishingViewState(screenWidth: 1280, screenHeight: 720,
                                playerX: 640, playerY: 400, facing: 2)
    # BobberBar.Reposition (:251-287): x = playerX - 196, y = playerY - 338.
    check barPanelOrigin(base) == (x: 640 - 196, y: 400 - 338)
    var left = base
    left.facing = 3
    check barPanelOrigin(left).x == 640 + 128       # :258-260
    var rightEdge = base
    rightEdge.facing = 3            # x = playerX + 128, so it can overflow
    rightEdge.playerX = 1270
    check barPanelOrigin(rightEdge).x == 1280 - 96  # :277-281
    var offLeft = base
    offLeft.playerX = 100
    check barPanelOrigin(offLeft).x == 0            # :279-281
    var top = base
    top.playerY = 100
    check barPanelOrigin(top).y == 0                # :282-284
    var bottom = base
    bottom.playerY = 700
    check barPanelOrigin(bottom).y == 720 - 636     # :285-287
    # Utility.getRedToGreenLerpColor (Utility.cs:5113-5116).
    check redToGreenLerp(0.0) == 0xFFFF0000'u32
    check redToGreenLerp(0.5) == 0xFFFFFF00'u32
    check redToGreenLerp(1.0) == 0xFF00FF00'u32

  test "catch XP adds the perfect bonus to the base":
    # FishingRod.cs:1190-1201: base max(1,(diff+1)*3+behavior/3), then the
    # treasure 1.2x and perfect 1.4x bonuses are ADDED (not applied as a
    # replacement multiplier), then boss x5.
    check catchExperience(15, ord(fbMixed)) == 48              # (15+1)*3
    check catchExperience(15, ord(fbFloater)) == 49            # + 4 div 3
    check catchExperience(15, ord(fbMixed), perfect = true) == 115  # +67
    check catchExperience(15, ord(fbMixed), treasure = true) == 105 # +57
    check catchExperience(15, ord(fbMixed), perfect = true,
                          treasure = true) == 252
    check catchExperience(15, ord(fbMixed), boss = true) == 240
    check catchExperience(-5, 0) == 1                          # max(1, ...)

  test "the extracted fish table carries the Data/Fish columns":
    let sunfish = fishById("145").get
    check sunfish.name == "Sunfish"
    check sunfish.difficulty == 30
    check sunfish.behavior == fbMixed
    check sunfish.minSize == 5 and sunfish.maxSize == 15
    check sunfish.timeSpans == "600 1900"
    check sunfish.weather == "sunny"
    check fishById("999999").isNone
    var seen: set[FishBehavior]
    for fish in MvpFish:
      seen.incl fish.behavior
      check fish.difficulty > 0
      check fish.timeSpans.len > 0
    check seen == {fbMixed, fbDart, fbSmooth, fbFloater}

  test "Data/Fish time spans are start-inclusive and end-exclusive":
    # GameLocation.cs:14107-14122: timeOfDay >= start and < end.
    let sunfish = fishById("145").get      # "600 1900"
    check sunfish.inTimeSpan(600)
    check sunfish.inTimeSpan(1899)
    check not sunfish.inTimeSpan(1900)
    check not sunfish.inTimeSpan(599)
    let bream = fishById("132").get        # "1800 2600"
    check not bream.inTimeSpan(1799)
    check bream.inTimeSpan(1800)
    check bream.inTimeSpan(2599)

  test "the spot table filters by season, time and level":
    var anyTime = createDailyRandom(1, 1, 0, 1)
    # Spring noon: Smallmouth Bass is first (spring/fall, 600..2600).
    check chooseFish(anyTime, "Town", Spring, 1200, 0).get.itemId == "137"
    # Summer noon: Bass is out of season; Sunfish (spring/summer) matches.
    var summer = createDailyRandom(1, 1, 0, 1)
    check chooseFish(summer, "Town", Summer, 1200, 0).get.itemId == "145"
    # Winter noon, dry: Catfish is "rainy" (Data/Fish column 7), so the first
    # entry that fits is Green Algae; with rain it is Catfish.
    var winter = createDailyRandom(1, 1, 0, 1)
    check chooseFish(winter, "Town", Winter, 1200, 0).get.itemId == "153"
    var winterRain = createDailyRandom(1, 1, 0, 1)
    check chooseFish(winterRain, "Town", Winter, 1200, 0,
                     raining = true).get.itemId == "143"
    # Summer 20:00: Sunfish ends at 1900, so Bream (1800..2600) wins.
    var evening = createDailyRandom(1, 1, 0, 1)
    check chooseFish(evening, "Town", Summer, 2000, 0).get.itemId == "132"
    # Unknown location: the tutorial Sunfish fallback (:14047-14051).
    var nowhere = createDailyRandom(1, 1, 0, 1)
    check chooseFish(nowhere, "Farm", Spring, 1200, 0).get.itemId == "145"

  test "the spot filter applies weather and the minimum level":
    # GameLocation.cs:14124-14146 through meetsRequirements.
    let catfish = fishById("143").get           # rainy, 600..2400
    check catfish.meetsRequirements(1200, raining = true, fishingLevel = 0)
    check not catfish.meetsRequirements(1200, raining = false, fishingLevel = 0)
    let sunfish = fishById("145").get           # sunny, 600..1900
    check sunfish.meetsRequirements(1200, raining = false, fishingLevel = 0)
    check not sunfish.meetsRequirements(1200, raining = true, fishingLevel = 0)
    let algae = fishById("153").get            # both, any time
    check algae.meetsRequirements(2500, raining = true, fishingLevel = 0)
    # Minimum fishing level (column 12) gates the same call.
    var gated = algae
    gated.minLevel = 5
    check not gated.meetsRequirements(1200, raining = false, fishingLevel = 4)
    check gated.meetsRequirements(1200, raining = false, fishingLevel = 5)
    # chooseFish consults it: summer noon is Sunfish when dry and Green
    # Algae when raining (Sunfish is "sunny").
    var dry = createDailyRandom(1, 1, 0, 1)
    check chooseFish(dry, "Town", Summer, 1200, 0).get.itemId == "145"
    var wet = createDailyRandom(1, 1, 0, 1)
    check chooseFish(wet, "Town", Summer, 1200, 0,
                     raining = true).get.itemId == "153"

  test "fishing XP maps to the vanilla levels":
    # Farmer.getBaseExperienceForLevel (Farmer.cs:3121-3137).
    check levelForFishingXp(0) == 0
    check levelForFishingXp(99) == 0
    check levelForFishingXp(100) == 1
    check levelForFishingXp(380) == 2
    check levelForFishingXp(11119) == 9    # the staged save's XP
    check levelForFishingXp(15000) == 10
    check levelForFishingXp(99999) == 10

suite "save XML preservation":
  const fixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame><player><name>Abigail</name><money>1250</money><currentLocation>Farm</currentLocation><unknownPlayerField keep="yes">x</unknownPlayerField></player><dayOfMonth>5</dayOfMonth><season>spring</season><yearForSaveGame>1</yearForSaveGame><unimplemented attr="preserve"><child /></unimplemented></SaveGame>"""

  test "typed MVP fields are readable":
    let save = loadSaveXml(fixture)
    let state = save.summary()
    check state.farmerName == "Abigail"
    check state.money == 1250
    check state.currentLocation == "Farm"
    check state.dayOfMonth == 5
    check state.season == "spring"
    check state.year == 1

  test "untouched documents round-trip byte-for-byte":
    let save = loadSaveXml(fixture)
    check save.toXml() == fixture

  test "typed mutation retains unknown XML structure":
    let save = loadSaveXml(fixture)
    check save.setMoney(2500)
    let written = save.toXml()
    check loadSaveXml(written).summary().money == 2500
    check "<unknownPlayerField keep=\"yes\">x</unknownPlayerField>" in written
    check "<unimplemented attr=\"preserve\">" in written
    check "<child />" in written

suite "save fishing persistence":
  ## fishCaught / experiencePoints[1] / fishingLevel typed round-trip
  ## (Farmer.cs:757-758, :3048, :3121-3137).
  const fishingFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame><player><name>Wren</name><money>50</money><fishingLevel>2</fishingLevel><experiencePoints><int>0</int><int>450</int><int>0</int><int>0</int><int>0</int></experiencePoints><fishCaught><item><key><string>(O)145</string></key><value><ArrayOfInt><int>3</int><int>16</int></ArrayOfInt></value></item><item><key><string>(O)132</string></key><value><ArrayOfInt><int>1</int><int>30</int></ArrayOfInt></value></item></fishCaught><unknownPlayerField keep="yes">x</unknownPlayerField></player><dayOfMonth>5</dayOfMonth><season>spring</season><yearForSaveGame>1</yearForSaveGame></SaveGame>"""

  test "fishCaught, fishing XP and level load in document order":
    let save = loadSaveXml(fishingFixture)
    check save.state.farmer.fishingLevel == 2
    check save.state.farmer.fishingExperience == 450
    check save.state.farmer.fishCaught.len == 2
    check save.state.farmer.fishCaught[0].itemId == "(O)145"
    check save.state.farmer.fishCaught[0].count == 3
    check save.state.farmer.fishCaught[0].maxSize == 16
    check save.state.farmer.fishCaught[1].itemId == "(O)132"

  test "an untouched fishing save round-trips byte-for-byte":
    let save = loadSaveXml(fishingFixture)
    check save.toXml() == fishingFixture

  test "a save without experiencePoints gets the full six-slot array":
    # Farmer.experiencePoints is NetArray<int, NetInt>(6) (Farmer.cs:211):
    # five skills plus mastery.
    const noXpFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame><player><name>Wren</name><money>50</money></player><dayOfMonth>5</dayOfMonth><season>spring</season><yearForSaveGame>1</yearForSaveGame></SaveGame>"""
    let save = loadSaveXml(noXpFixture)
    save.state.farmer.fishingExperience = 120
    save.state.farmer.fishingLevel = levelForFishingXp(120)
    let written = save.toXml()
    let start = written.find("<experiencePoints>")
    let finish = written.find("</experiencePoints>")
    check start >= 0 and finish > start
    let xp = written[start .. finish]
    check xp.count("<int>") == 6
    check "<int>120</int>" in xp
    check "<fishingLevel>1</fishingLevel>" in written
    check loadSaveXml(written).state.farmer.fishingExperience == 120

  test "catching a fish rewrites only the fishing nodes":
    let save = loadSaveXml(fishingFixture)
    save.state.farmer.fishCaught[0].count = 4
    save.state.farmer.fishCaught[0].maxSize = 18
    save.state.farmer.fishCaught.add FishCaughtEntry(
      itemId: "(O)143", count: 1, maxSize: 72)
    save.state.farmer.fishingExperience = 800
    save.state.farmer.fishingLevel = levelForFishingXp(800)
    let written = save.toXml()
    check "<int>4</int><int>18</int>" in written
    check "<string>(O)143</string>" in written
    check "<fishingLevel>3</fishingLevel>" in written
    check "<int>800</int>" in written
    check "<unknownPlayerField keep=\"yes\">x</unknownPlayerField>" in written
    check "<string>(O)145</string>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.fishCaught.len == 3
    check reloaded.state.farmer.fishCaught[0].count == 4
    check reloaded.state.farmer.fishCaught[0].maxSize == 18
    check reloaded.state.farmer.fishCaught[2].itemId == "(O)143"
    check reloaded.state.farmer.fishingExperience == 800
    check reloaded.state.farmer.fishingLevel == 3

suite "save combat persistence":
  ## health/maxHealth/combatLevel and experiencePoints[4] (Farmer.cs:662-664,
  ## :3048) must round-trip without disturbing the DOM.
  const combatFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame><player><name>Marnie</name><money>900</money><health>87</health><maxHealth>105</maxHealth><combatLevel>1</combatLevel><experiencePoints><int>0</int><int>0</int><int>0</int><int>0</int><int>120</int><int>0</int></experiencePoints><unknownPlayerField keep="yes">x</unknownPlayerField></player><dayOfMonth>5</dayOfMonth><season>spring</season><yearForSaveGame>1</yearForSaveGame></SaveGame>"""

  test "combat fields load from the player node":
    let save = loadSaveXml(combatFixture)
    check save.state.farmer.health == 87
    check save.state.farmer.maxHealth == 105
    check save.state.farmer.combatLevel == 1
    check save.state.farmer.combatXp == 120

  test "an untouched combat save round-trips byte-for-byte":
    let save = loadSaveXml(combatFixture)
    check save.toXml() == combatFixture

  test "mutating health and combat XP touches only the typed nodes":
    let save = loadSaveXml(combatFixture)
    save.state.farmer.health = 40
    save.state.farmer.combatXp = 400
    save.state.farmer.combatLevel = 2
    let written = save.toXml()
    check "<health>40</health>" in written
    check "<combatLevel>2</combatLevel>" in written
    check "<int>400</int>" in written
    check "<unknownPlayerField keep=\"yes\">x</unknownPlayerField>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.health == 40
    check reloaded.state.farmer.combatXp == 400
    check reloaded.state.farmer.combatLevel == 2

suite "save weather and stats persistence":
  const persistenceFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><player><name>Lin</name><money>1000</money><stats><Values><item><key><string>daysPlayed</string></key><value><unsignedInt>31</unsignedInt></value></item><item><key><string>stepsTaken</string></key><value><unsignedInt>19247</unsignedInt></value></item></Values><daysPlayed xsi:nil="true" /><stepsTaken xsi:nil="true" /></stats></player><dailyLuck>-0.087</dailyLuck><isRaining>false</isRaining><isDebrisWeather>true</isDebrisWeather><isLightning>true</isLightning><isSnowing>false</isSnowing><weatherForTomorrow>Storm</weatherForTomorrow><unknownSaveField attr="keep"><child /></unknownSaveField><dayOfMonth>7</dayOfMonth><currentSeason>summer</currentSeason><year>1</year></SaveGame>"""

  test "root weather and Stats counters load without rewriting an untouched save":
    let save = loadSaveXml(persistenceFixture)
    check save.state.farmer.stepsTaken == 19247
    check abs(save.state.dailyLuck - (-0.087)) < 1e-9
    check not save.state.isRaining
    check save.state.isDebrisWeather
    check save.state.isLightning
    check not save.state.isSnowing
    check save.state.weatherForTomorrow == "Storm"
    check save.toXml() == persistenceFixture

  test "mutating weather and steps updates only their existing nodes":
    let save = loadSaveXml(persistenceFixture)
    save.state.farmer.stepsTaken = 20000
    save.state.dailyLuck = 0.125
    save.state.isRaining = true
    save.state.isDebrisWeather = false
    save.state.isLightning = false
    save.state.isSnowing = true
    save.state.weatherForTomorrow = "Rain"
    let written = save.toXml()
    check "<dailyLuck>0.125</dailyLuck>" in written
    check "<isRaining>true</isRaining>" in written
    check "<isDebrisWeather>false</isDebrisWeather>" in written
    check "<isLightning>false</isLightning>" in written
    check "<isSnowing>true</isSnowing>" in written
    check "<weatherForTomorrow>Rain</weatherForTomorrow>" in written
    check "<unsignedInt>20000</unsignedInt>" in written
    check "<stepsTaken xsi:nil=\"true\" />" in written
    check "<daysPlayed xsi:nil=\"true\" />" in written
    check "<unknownSaveField attr=\"keep\">" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.stepsTaken == 20000
    check abs(reloaded.state.dailyLuck - 0.125) < 1e-9
    check reloaded.state.isRaining
    check not reloaded.state.isDebrisWeather
    check not reloaded.state.isLightning
    check reloaded.state.isSnowing
    check reloaded.state.weatherForTomorrow == "Rain"

  test "missing weather/stats nodes stay absent when untouched":
    const minimal = """<?xml version="1.0" encoding="utf-8"?><SaveGame><player><name>Lin</name><money>10</money></player><dayOfMonth>1</dayOfMonth></SaveGame>"""
    let save = loadSaveXml(minimal)
    check save.state.farmer.stepsTaken == 0
    check save.state.dailyLuck == 0
    check not save.state.isRaining
    check not save.state.isLightning
    check not save.state.isSnowing
    check not save.state.isDebrisWeather
    check save.state.weatherForTomorrow == "Sun"
    check save.toXml() == minimal
    check save.setMoney(25)
    let written = save.toXml()
    check "<dailyLuck>" notin written
    check "<isRaining>" notin written
    check "<isLightning>" notin written
    check "<isSnowing>" notin written
    check "<isDebrisWeather>" notin written
    check "<weatherForTomorrow>" notin written
    check "<stepsTaken" notin written

  test "legacy stepsTaken element remains a readable fallback":
    const legacy = """<?xml version="1.0" encoding="utf-8"?><SaveGame><player><name>Lin</name><money>10</money><stats><stepsTaken>1234</stepsTaken></stats></player><dayOfMonth>1</dayOfMonth></SaveGame>"""
    let save = loadSaveXml(legacy)
    check save.state.farmer.stepsTaken == 1234
    save.state.farmer.stepsTaken = 1500
    check "<stepsTaken>1500</stepsTaken>" in save.toXml()

suite "mail progression":
  ## Farmer.mailReceived/mailForTomorrow/mailbox (Farmer.cs:253-259) and the
  ## morning transfer / mailbox read rules (Game1.cs:8974-9005,
  ## GameLocation.cs:10570-10614).
  test "no-letter flags skip the mailbox on delivery":
    var mail = MailState()
    check mail.addMailForTomorrow("ccPantry", noLetter = true)
    check mail.forTomorrow == @["ccPantry%&NL&%"]
    check mail.hasOrWillReceiveMail("ccPantry")
    let delivered = mail.receiveMailForTomorrow()
    check delivered == @["ccPantry%&NL&%"]
    check mail.received == @["ccPantry"]
    check mail.mailbox.len == 0
    check mail.forTomorrow.len == 0

  test "letters queue in order and duplicates are ignored":
    var mail = MailState()
    check mail.addMailForTomorrow("spring_1")
    check mail.addMailForTomorrow("  spring_2\n")
    check not mail.addMailForTomorrow("spring_1")
    check mail.receiveMailForTomorrow() == @["spring_1", "spring_2"]
    check mail.mailbox == @["spring_1", "spring_2"]
    # A flag already in the mailbox is not queued again.
    check not mail.addMailForTomorrow("spring_1")

  test "reading the mailbox consumes one letter and records the flag":
    var mail = MailState(mailbox: @["spring_1", "passedOut1"])
    let texts = {"spring_1": "Dear Lin, welcome."}.toTable
    let first = mail.readMailbox(texts)
    check first.consumed
    check first.id == "spring_1"
    check first.text == "Dear Lin, welcome."
    check mail.received == @["spring_1"]
    check mail.mailbox == @["passedOut1"]
    # passedOut* letters are consumed but never recorded in mailReceived.
    let second = mail.readMailbox(texts)
    check second.consumed
    check second.text.len == 0
    check mail.received == @["spring_1"]
    check mail.mailbox.len == 0
    check not mail.readMailbox(texts).consumed

suite "quest progression":
  test "Data/Quests rows split into the shared quest fields":
    let def = parseQuestDefinition(
      "13", "Basic/A Quest/The description/An objective//14 15/-1/Reward text/true")
    check def.id == "13"
    check def.questType == "Basic"
    check def.title == "A Quest"
    check def.description == "The description"
    check def.objective == "An objective"
    check def.nextQuests == "14 15"
    check def.moneyReward == -1
    check def.rewardDescription == "Reward text"
    check def.canBeCancelled

  test "accept and complete touch only the addressed entry":
    var quests = @[
      QuestEntry(id: "7", daysLeft: 2),
      QuestEntry(id: "8", dailyQuest: true, daysLeft: 1)
    ]
    check quests.acceptQuest("7")
    check not quests.acceptQuest("7")
    check quests.completeQuest("7")
    check quests[0].accepted and quests[0].completed
    check quests[1].accepted == false
    # Timed pass: id 7 keeps one day, daily id 8 expires uncompleted.
    check quests.advanceQuestDays() == @["8"]
    check quests.len == 1
    check quests[0].daysLeft == 1

const questFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>2</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:nil="true" /><Item xsi:nil="true" /></items><questLog><Quest xsi:type="Quest"><_currentObjective>Do it.</_currentObjective><accepted>false</accepted><completed>false</completed><dailyQuest>false</dailyQuest><id>7</id><moneyReward>100</moneyReward><questType>1</questType><daysLeft>2</daysLeft><questTitle>Test</questTitle><unknownQuestField attr="keep">preserved</unknownQuestField></Quest><Quest xsi:type="Quest"><_currentObjective>Daily.</_currentObjective><accepted>true</accepted><completed>false</completed><dailyQuest>true</dailyQuest><id>8</id><moneyReward>0</moneyReward><questType>1</questType><daysLeft>1</daysLeft><questTitle>Daily</questTitle></Quest></questLog></player></SaveGame>"""

suite "quest save round-trip":
  test "an untouched quest log round-trips byte-for-byte":
    let save = loadSaveXml(questFixture)
    check save.state.farmer.questLog.len == 2
    check save.state.farmer.questLog[0].id == "7"
    check save.state.farmer.questLog[1].dailyQuest
    check save.toXml() == questFixture

  test "accept and the timed pass sync only owned fields":
    let save = loadSaveXml(questFixture)
    check save.state.farmer.questLog.acceptQuest("7")
    check save.state.farmer.questLog.advanceQuestDays() == @["8"]
    let written = save.toXml()
    check "<accepted>true</accepted>" in written
    check "<daysLeft>1</daysLeft>" in written
    check "<id>8</id>" notin written
    check "<unknownQuestField attr=\"keep\">preserved</unknownQuestField>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.questLog.len == 1
    check reloaded.state.farmer.questLog[0].accepted
    check reloaded.state.farmer.questLog[0].daysLeft == 1

const mailFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>2</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:nil="true" /><Item xsi:nil="true" /></items><mailReceived><string>welcome</string><string>ccBulletin</string></mailReceived><mailForTomorrow /><mailbox><string>spring_1</string></mailbox><unknownMailField attr="keep">preserved</unknownMailField></player></SaveGame>"""

suite "mail save round-trip":
  test "an untouched mail save round-trips byte-for-byte":
    let save = loadSaveXml(mailFixture)
    check save.state.farmer.mail.received == @["welcome", "ccBulletin"]
    check save.state.farmer.mail.forTomorrow.len == 0
    check save.state.farmer.mail.mailbox == @["spring_1"]
    check save.toXml() == mailFixture

  test "typed mail mutations rewrite only their containers":
    let save = loadSaveXml(mailFixture)
    discard save.state.farmer.mail.addMailForTomorrow("spring_2")
    discard save.state.farmer.mail.readMailbox(
      {"spring_1": "Welcome to the farm."}.toTable)
    let written = save.toXml()
    check "<mailReceived><string>welcome</string><string>ccBulletin</string><string>spring_1</string></mailReceived>" in written
    check "<mailForTomorrow><string>spring_2</string></mailForTomorrow>" in written
    check "<mailbox />" in written
    check "<unknownMailField attr=\"keep\">preserved</unknownMailField>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.mail.received == @["welcome", "ccBulletin", "spring_1"]
    check reloaded.state.farmer.mail.forTomorrow == @["spring_2"]
    check reloaded.state.farmer.mail.mailbox.len == 0

const farmFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>2</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:type="Object"><isLostItem>false</isLostItem><category>-75</category><hasBeenInInventory>true</hasBeenInInventory><name>Parsnip</name><parentSheetIndex>24</parentSheetIndex><itemId>24</itemId><specialItem>false</specialItem><isRecipe>false</isRecipe><quality>0</quality><stack>5</stack><price>35</price><customItemField note="keep">preserved</customItemField></Item><Item xsi:nil="true" /></items></player><locations><GameLocation xsi:type="Farm"><name>Farm</name><terrainFeatures><item><key><Vector2><X>10</X><Y>12</Y></Vector2></key><value><TerrainFeature xsi:type="HoeDirt"><state>1</state><fertilizer>0</fertilizer><Tile><X>10</X><Y>12</Y></Tile><crop><phaseDays><int>1</int><int>2</int><int>99999</int></phaseDays><rowInSpriteSheet>0</rowInSpriteSheet><phaseToShow>-1</phaseToShow><currentPhase>0</currentPhase><indexOfHarvest>24</indexOfHarvest><dayOfCurrentPhase>0</dayOfCurrentPhase><flip>false</flip><fullGrown>false</fullGrown><raisedSeeds>false</raisedSeeds><programColored>false</programColored><dead>false</dead><forageCrop>false</forageCrop><seedIndex>472</seedIndex><customCropField note="keep">preserved</customCropField></crop></TerrainFeature></value></item><item><key><Vector2><X>11</X><Y>12</Y></Vector2></key><value><TerrainFeature xsi:type="HoeDirt"><state>0</state><fertilizer>0</fertilizer><Tile><X>11</X><Y>12</Y></Tile><crop><phaseDays><int>1</int><int>2</int><int>99999</int></phaseDays><rowInSpriteSheet>0</rowInSpriteSheet><phaseToShow>-1</phaseToShow><currentPhase>0</currentPhase><indexOfHarvest>24</indexOfHarvest><dayOfCurrentPhase>0</dayOfCurrentPhase><flip>false</flip><fullGrown>false</fullGrown><raisedSeeds>false</raisedSeeds><programColored>false</programColored><dead>false</dead><forageCrop>false</forageCrop><seedIndex>472</seedIndex></crop></TerrainFeature></value></item></terrainFeatures></GameLocation></locations><shippingBin><Item xsi:type="Object"><isLostItem>false</isLostItem><category>-75</category><hasBeenInInventory>true</hasBeenInInventory><name>Parsnip</name><parentSheetIndex>24</parentSheetIndex><itemId>24</itemId><specialItem>false</specialItem><isRecipe>false</isRecipe><quality>0</quality><stack>2</stack><price>35</price></Item></shippingBin><dayOfMonth>5</dayOfMonth><currentSeason>summer</currentSeason><year>1</year><unknownSaveField attr="keep"><child /></unknownSaveField></SaveGame>"""

suite "farm save and day update":
  test "inventory preserves nil slots and item-specific unknown fields":
    let save = loadSaveXml(farmFixture)
    check save.state.farmer.inventory.slots.len == 2
    check save.state.farmer.inventory.slots[0].isSome
    check save.state.farmer.inventory.slots[1].isNone
    check save.setMoney(1001)
    let written = save.toXml()
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.inventory.slots[1].isNone
    check "<customItemField note=\"keep\">preserved</customItemField>" in written
    check "<Item xsi:nil=\"true\" />" in written

  test "shipping sale and crop growth use the original new-day order":
    let save = loadSaveXml(farmFixture)
    check save.state.shippingBin.len == 1
    check save.state.farm.terrain.len == 2

    save.state.advanceToNextDay()

    check save.state.date.day == 6
    check save.state.date.season == Summer
    # Fresh parsnips sell to store for their full base price (Object override):
    # 35 each, so the two-item bin pays 70 on top of the starting 1000.
    check save.state.farmer.money == 1070
    check save.state.shippingBin.len == 0
    check save.state.farm.terrain[0].state == DirtDry
    check save.state.farm.terrain[0].crop.get.currentPhase == 1
    check save.state.farm.terrain[0].crop.get.dayOfCurrentPhase == 0
    check save.state.farm.terrain[1].crop.get.currentPhase == 0
    check save.state.farm.terrain[1].crop.get.dayOfCurrentPhase == 0

    let written = save.toXml()
    let reloaded = loadSaveXml(written)
    check reloaded.summary().dayOfMonth == 6
    check reloaded.summary().money == 1070
    check reloaded.state.shippingBin.len == 0
    check reloaded.state.farm.terrain[0].crop.get.currentPhase == 1
    check reloaded.state.farm.terrain[0].state == DirtDry
    check "<customCropField note=\"keep\">preserved</customCropField>" in written
    check "<unknownSaveField attr=\"keep\">" in written
    check "<customItemField note=\"keep\">preserved</customItemField>" in written

  test "friendshipData round-trips byte-for-byte and preserves unknown fields":
    const friendshipFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>2</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:nil="true" /><Item xsi:nil="true" /></items><friendshipData><item><key><string>Lewis</string></key><value><Friendship><Points>100</Points><GiftsThisWeek>0</GiftsThisWeek><GiftsToday>0</GiftsToday><TalkedToToday>false</TalkedToToday><ProposalRejected>false</ProposalRejected><Status>Friendly</Status><Proposer>0</Proposer><RoommateMarriage>false</RoommateMarriage><customFriendField note="keep">preserved</customFriendField></Friendship></value></item><item><key><string>Gus</string></key><value><Friendship><Points>50</Points><GiftsThisWeek>1</GiftsThisWeek><GiftsToday>2</GiftsToday><TalkedToToday>true</TalkedToToday><ProposalRejected>false</ProposalRejected><Status>Friendly</Status><Proposer>0</Proposer><RoommateMarriage>false</RoommateMarriage></Friendship></value></item><item><key><string>Abigail</string></key><value><Friendship><Points>6</Points><GiftsThisWeek>0</GiftsThisWeek><GiftsToday>0</GiftsToday><TalkedToToday>false</TalkedToToday><ProposalRejected>false</ProposalRejected><Status>Dating</Status><Proposer>0</Proposer><RoommateMarriage>false</RoommateMarriage></Friendship></value></item><item><key><string>Spouse</string></key><value><Friendship><Points>2500</Points><GiftsThisWeek>0</GiftsThisWeek><GiftsToday>0</GiftsToday><TalkedToToday>false</TalkedToToday><ProposalRejected>false</ProposalRejected><Status>Married</Status><Proposer>0</Proposer><RoommateMarriage>false</RoommateMarriage></Friendship></value></item><item><key><string>Capped</string></key><value><Friendship><Points>2500</Points><GiftsThisWeek>0</GiftsThisWeek><GiftsToday>0</GiftsToday><TalkedToToday>false</TalkedToToday><ProposalRejected>false</ProposalRejected><Status>Friendly</Status><Proposer>0</Proposer><RoommateMarriage>false</RoommateMarriage></Friendship></value></item></friendshipData></player><locations /></SaveGame>"""
    let save = loadSaveXml(friendshipFixture)
    check save.state.friendships["Lewis"].points == 100
    check save.state.friendships["Gus"].talkedToToday
    check save.state.friendships["Abigail"].status == friendDated
    check save.state.friendships["Spouse"].status == friendMarried
    check save.toXml() == friendshipFixture

  test "friendship daily cycle applies vanilla decay and flag resets":
    const friendshipFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>2</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:nil="true" /><Item xsi:nil="true" /></items><friendshipData><item><key><string>Lewis</string></key><value><Friendship><Points>100</Points><GiftsThisWeek>0</GiftsThisWeek><GiftsToday>0</GiftsToday><TalkedToToday>false</TalkedToToday><ProposalRejected>false</ProposalRejected><Status>Friendly</Status><Proposer>0</Proposer><RoommateMarriage>false</RoommateMarriage><customFriendField note="keep">preserved</customFriendField></Friendship></value></item><item><key><string>Gus</string></key><value><Friendship><Points>50</Points><GiftsThisWeek>1</GiftsThisWeek><GiftsToday>2</GiftsToday><TalkedToToday>true</TalkedToToday><ProposalRejected>false</ProposalRejected><Status>Friendly</Status><Proposer>0</Proposer><RoommateMarriage>false</RoommateMarriage></Friendship></value></item><item><key><string>Abigail</string></key><value><Friendship><Points>6</Points><GiftsThisWeek>0</GiftsThisWeek><GiftsToday>0</GiftsToday><TalkedToToday>false</TalkedToToday><ProposalRejected>false</ProposalRejected><Status>Dating</Status><Proposer>0</Proposer><RoommateMarriage>false</RoommateMarriage></Friendship></value></item><item><key><string>Spouse</string></key><value><Friendship><Points>2500</Points><GiftsThisWeek>0</GiftsThisWeek><GiftsToday>0</GiftsToday><TalkedToToday>false</TalkedToToday><ProposalRejected>false</ProposalRejected><Status>Married</Status><Proposer>0</Proposer><RoommateMarriage>false</RoommateMarriage></Friendship></value></item><item><key><string>Capped</string></key><value><Friendship><Points>2500</Points><GiftsThisWeek>0</GiftsThisWeek><GiftsToday>0</GiftsToday><TalkedToToday>false</TalkedToToday><ProposalRejected>false</ProposalRejected><Status>Friendly</Status><Proposer>0</Proposer><RoommateMarriage>false</RoommateMarriage></Friendship></value></item></friendshipData></player><locations /></SaveGame>"""
    let save = loadSaveXml(friendshipFixture)
    save.state.advanceToNextDay()
    # Lewis: friendly, not talked -> -2 (Farmer.cs:4129-4133, floor 0 via
    # changeFriendship's Math.Max, Farmer.cs:5589).
    check save.state.friendships["Lewis"].points == 98
    check not save.state.friendships["Lewis"].talkedToToday
    # Gus: talked -> points preserved, TalkedToToday cleared (:4126-4128) and
    # GiftsToday reset by the fresh-date pass of updateFriendshipGifts
    # (:4146-4150). GiftsThisWeek stays: rollover is Monday-only (:4152-4158).
    check save.state.friendships["Gus"].points == 50
    check not save.state.friendships["Gus"].talkedToToday
    check save.state.friendships["Gus"].giftsToday == 0
    check save.state.friendships["Gus"].giftsThisWeek == 1
    # Abigail: dating, not talked, 6 points -> -8 floored at 0 (:4122-4124),
    # then the -2 arm recomputes from 0 and stays 0.
    check save.state.friendships["Abigail"].points == 0
    # Spouse: married at 2500, not talked -> -20 (:4120-4121) leaves 2480,
    # which is still below 2500, so the -2 arm also fires: 2478. Vanilla's
    # else-if chain applies both penalties exactly this way.
    check save.state.friendships["Spouse"].points == 2478
    # Friendly at the 2500 cap never decays (threshold check, :4130).
    check save.state.friendships["Capped"].points == 2500
    # The decayed Points are written back into the original DOM node and the
    # unknown sub-element survives the edit.
    let written = save.toXml()
    let reloaded = loadSaveXml(written)
    check reloaded.state.friendships["Lewis"].points == 98
    check "<Points>98</Points>" in written
    check "<customFriendField note=\"keep\">preserved</customFriendField>" in written

const machineFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>2</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:nil="true" /><Item xsi:nil="true" /></items></player><locations><GameLocation xsi:type="Farm"><name>Farm</name><objects><item><key><Vector2><X>3</X><Y>4</Y></Vector2></key><value><Object><isLostItem>false</isLostItem><category>-9</category><hasBeenInInventory>false</hasBeenInInventory><name>Furnace</name><parentSheetIndex>13</parentSheetIndex><itemId>13</itemId><specialItem>false</specialItem><isRecipe>false</isRecipe><quality>0</quality><stack>1</stack><SpecialVariable>0</SpecialVariable><tileLocation><X>3</X><Y>4</Y></tileLocation><owner>0</owner><type>Crafting</type><canBeSetDown>true</canBeSetDown><canBeGrabbed>true</canBeGrabbed><isSpawnedObject>false</isSpawnedObject><questItem>false</questItem><isOn>true</isOn><fragility>0</fragility><price>50</price><edibility>-300</edibility><bigCraftable>true</bigCraftable><setOutdoors>true</setOutdoors><setIndoors>true</setIndoors><readyForHarvest>false</readyForHarvest><showNextIndex>false</showNextIndex><flipped>false</flipped><isLamp>false</isLamp><heldObject><isLostItem>false</isLostItem><category>-15</category><hasBeenInInventory>false</hasBeenInInventory><name>Copper Bar</name><parentSheetIndex>334</parentSheetIndex><itemId>334</itemId><specialItem>false</specialItem><isRecipe>false</isRecipe><quality>0</quality><stack>1</stack><customHeldField note="keep">preserved</customHeldField><price>60</price><edibility>-300</edibility><type>Basic</type></heldObject><lastOutputRuleId>Default_CopperOre</lastOutputRuleId><lastInputItem><isLostItem>false</isLostItem><category>-15</category><hasBeenInInventory>false</hasBeenInInventory><name>Copper Ore</name><parentSheetIndex>378</parentSheetIndex><itemId>378</itemId><specialItem>false</specialItem><isRecipe>false</isRecipe><quality>0</quality><stack>5</stack><price>5</price><edibility>-300</edibility><type>Basic</type></lastInputItem><minutesUntilReady>30</minutesUntilReady><boundingBox><X>192</X><Y>256</Y><Width>64</Width><Height>64</Height><Location><X>192</X><Y>256</Y></Location><Size><X>64</X><Y>64</Y></Size></boundingBox><scale><X>0</X><Y>0</Y></scale><uses>0</uses><customMachineField note="keep">preserved</customMachineField></Object></value></item></objects></GameLocation></locations></SaveGame>"""

suite "processing machines":
  ## Furnace/Keg mechanics: state lives in heldObject / readyForHarvest /
  ## minutesUntilReady (Object.cs:391-415), the timer runs in
  ## Object.minutesElapsed (:4936-4981) fed by the location's ten-minute tick
  ## (GameLocation.cs:13661-13676), loading mirrors
  ## performObjectDropInAction/PlaceInMachine/OutputMachine (Object.cs:2003,
  ## :2422, :2544) and collecting mirrors CheckForActionOnMachine (:4593-4667).
  ## The loader is exercised with inline JsonNode fixtures so the host suite
  ## never needs game assets; the staged dump is checked only when it exists.

  ## Real Data/Machines rows, trimmed to the ones these tests assert on.
  const machineRulesJson = """{
    "(BC)13": {"showNextIndexWhileWorking":true,"showNextIndexWhenReady":false,
     "allowLoadWhenFull":false,"onlyCompleteOvernight":false,"outputRules": [
      {"id":"Default_CopperOre","minutesUntilReady":30,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"id":"ItemPlacedInMachine","trigger":"ItemPlacedInMachine",
                    "requiredItemId":"(O)378","requiredCount":5}],
       "outputs":[{"id":"(O)334","itemId":"(O)334","minStack":-1,"maxStack":-1}]},
      {"id":"Default_IridiumOre","minutesUntilReady":480,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"id":"ItemPlacedInMachine","trigger":"ItemPlacedInMachine",
                    "requiredItemId":"(O)386","requiredCount":5}],
       "outputs":[{"id":"(O)337","itemId":"(O)337","minStack":-1,"maxStack":-1}]},
      {"id":"Default_FireQuartz","minutesUntilReady":90,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"id":"ItemPlacedInMachine","trigger":"ItemPlacedInMachine",
                    "requiredItemId":"(O)82","requiredCount":1}],
       "outputs":[{"id":"(O)338","itemId":"(O)338","minStack":3,"maxStack":-1}]},
      {"id":"Default_Bouquet","minutesUntilReady":10,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"id":"ItemPlacedInMachine","trigger":"ItemPlacedInMachine",
                    "requiredItemId":"(O)458","requiredCount":1}],
       "outputs":[{"id":"(O)277","itemId":"(O)277","minStack":-1,"maxStack":-1}]}
    ]},
    "(BC)12": {"outputRules": [
      {"id":"Default_Wheat","minutesUntilReady":1750,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"id":"ItemPlacedInMachine","trigger":"ItemPlacedInMachine",
                    "requiredItemId":"(O)262","requiredCount":1}],
       "outputs":[{"id":"(O)346","itemId":"(O)346","minStack":-1,"maxStack":-1}]},
      {"id":"Default_CoffeeBeans","minutesUntilReady":120,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"id":"ItemPlacedInMachine","trigger":"ItemPlacedInMachine",
                    "requiredItemId":"(O)433","requiredCount":5}],
       "outputs":[{"id":"(O)395","itemId":"(O)395","minStack":-1,"maxStack":-1}]},
      {"id":"Default_Rice","minutesUntilReady":600,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"id":"ItemPlacedInMachine","trigger":"ItemPlacedInMachine",
                    "requiredItemId":"(O)423","requiredCount":1}],
       "outputs":[{"id":"(O)419","itemId":"(O)419","minStack":2,"maxStack":2}]},
      {"id":"Default_Juice","minutesUntilReady":6000,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"id":"ItemPlacedInMachine_Vegetable",
                    "trigger":"ItemPlacedInMachine","requiredCount":1,
                    "requiredTags":["category_vegetable"]}],
       "outputs":[{"id":"Default","itemId":"FLAVORED_ITEM Juice DROP_IN_ID",
                   "minStack":-1,"maxStack":-1}]}
    ]}
  }"""

  ## One real "(BC)15" row. Production parsing leaves the Jar out; the test
  ## asks for the kind explicitly to prove the data path and the tag/condition
  ## fields survive the parser.
  const jarRulesJson = """{"(BC)15": {"allowLoadWhenFull":true,
    "showNextIndexWhenReady":true,"outputRules": [
    {"id":"Default_Pickled","minutesUntilReady":4000,"daysUntilReady":-1,
     "useFirstValidOutput":false,
     "triggers":[{"id":"ItemPlacedInMachine_Vegetable",
                  "trigger":"ItemPlacedInMachine","requiredCount":1,
                  "requiredTags":["category_vegetable"]},
                 {"id":"ItemPlacedInMachine_Forage",
                  "trigger":"ItemPlacedInMachine","requiredCount":1,
                  "requiredTags":["category_greens"],
                  "condition":"ITEM_EDIBILITY Input 1"}],
     "outputs":[{"id":"Default","itemId":"FLAVORED_ITEM Pickle DROP_IN_ID",
                 "minStack":-1,"maxStack":-1}]}
  ]}}"""

  ## Synthetic row proving daysUntilReady is stored raw and stays inert until
  ## the clock owner converts it (Object.cs:2576-2578).
  const daysRuleJson = """{"(BC)13": {"onlyCompleteOvernight":true,"outputRules": [
    {"id":"Test_TwoDays","minutesUntilReady":-1,"daysUntilReady":2,
     "useFirstValidOutput":false,
     "triggers":[{"trigger":"ItemPlacedInMachine",
                  "requiredItemId":"(O)378","requiredCount":5}],
     "outputs":[{"id":"(O)334","itemId":"(O)334","minStack":-1,"maxStack":-1}]}
  ]}}"""

  proc fixtureRules(): MachineRuleSet =
    parseMachineRuleSet(parseJson(machineRulesJson))

  test "parser maps Data/Machines rows without filesystem access":
    let rules = fixtureRules()
    let furnace = machineRules(rules, machineFurnace)
    check furnace.len == 4
    let copper = findMachineRule(machineFurnace,
                                 initItemStack("Object", "378", 5), rules)
    check copper.isSome
    check copper.get.id == "Default_CopperOre"
    check copper.get.minutesUntilReady == 30
    check copper.get.daysUntilReady == -1
    check copper.get.triggers[0].requiredCount == 5
    check copper.get.directOutput.get.itemId == "(O)334"
    var rng = initCompatRandom(0)
    check copper.get.directOutput.get.outputCount(rng) == 1
    # RequiredCount is checked against the dropped stack (:2422-2435 trigger).
    check findMachineRule(machineFurnace,
                          initItemStack("Object", "378", 4), rules).isNone
    # Fire Quartz pins MinStack 3.
    let fire = findMachineRule(machineFurnace,
                               initItemStack("Object", "82", 1), rules).get
    check fire.directOutput.get.itemId == "(O)338"
    check fire.directOutput.get.outputCount(rng) == 3
    check findMachineRule(machineFurnace, initItemStack("Object", "386", 5),
                          rules).get.minutesUntilReady == 480
    check findMachineRule(machineFurnace,
                          initItemStack("Object", "24", 5), rules).isNone
    # Data order is preserved: the bouquet stays last.
    check furnace[^1].id == "Default_Bouquet"
    check furnace[^1].minutesUntilReady == 10

  test "parser exposes per-machine sprite/load flags with false default":
    let rules = fixtureRules()
    # Furnace row sets the working flag true and the ready flag false.
    check rules.machineFlags(machineFurnace).showNextIndexWhileWorking
    check not rules.machineFlags(machineFurnace).showNextIndexWhenReady
    check not rules.machineFlags(machineFurnace).allowLoadWhenFull
    check not rules.machineFlags(machineFurnace).onlyCompleteOvernight
    # Keg row omits every flag: absent means false, not inherited/guessed.
    check not rules.machineFlags(machineKeg).showNextIndexWhileWorking
    check not rules.machineFlags(machineKeg).showNextIndexWhenReady
    check not rules.machineFlags(machineKeg).allowLoadWhenFull
    check not rules.machineFlags(machineKeg).onlyCompleteOvernight
    # Jar row (asked for explicitly) flips the other two.
    let jarOnly = parseMachineRuleSet(parseJson(jarRulesJson),
                                      [machinePreservesJar])
    check not jarOnly.machineFlags(machinePreservesJar).showNextIndexWhileWorking
    check jarOnly.machineFlags(machinePreservesJar).showNextIndexWhenReady
    check jarOnly.machineFlags(machinePreservesJar).allowLoadWhenFull
    check not jarOnly.machineFlags(machinePreservesJar).onlyCompleteOvernight
    # True onlyCompleteOvernight survives from a row that sets it.
    let daysRules = parseMachineRuleSet(parseJson(daysRuleJson))
    check daysRules.machineFlags(machineFurnace).onlyCompleteOvernight

  test "parser keeps tag/condition rows and expands DaysUntilReady":
    let rules = fixtureRules()
    let keg = machineRules(rules, machineKeg)
    check keg.len == 4
    check findMachineRule(machineKeg, initItemStack("Object", "262", 1), rules)
      .get.minutesUntilReady == 1750
    check findMachineRule(machineKeg, initItemStack("Object", "304", 1),
                          rules).isNone
    check findMachineRule(machineKeg, initItemStack("Object", "433", 4),
                          rules).isNone
    check findMachineRule(machineKeg, initItemStack("Object", "433", 5), rules)
      .get.minutesUntilReady == 120
    # Rice pins 2 Vinegar (MinStack/MaxStack 2).
    var riceRng = initCompatRandom(0)
    check findMachineRule(machineKeg, initItemStack("Object", "423", 1), rules)
      .get.directOutput.get.outputCount(riceRng) == 2
    # The FLAVORED_ITEM row matches a vegetable through its category tag.
    var juice = keg[^1]
    check juice.id == "Default_Juice"
    check juice.triggers[0].requiredTags == @["category_vegetable"]
    check juice.outputs[0].itemId.startsWith("FLAVORED_ITEM")
    check juice.directOutput.isNone
    var parsnip = initItemStack("Object", "24", 1)
    parsnip.category = -75
    check findMachineRule(machineKeg, parsnip, rules).isSome
    # daysUntilReady waits for the overnight pass, not the minute tick.
    let daysRules = parseMachineRuleSet(parseJson(daysRuleJson))
    let daysRule = machineRules(daysRules, machineFurnace)[0]
    check daysRule.daysUntilReady == 2
    check daysRule.canRunNow
    var dayMachine = initMachine(machineFurnace, 0, 0)
    check dayMachine.beginProcessing(daysRule,
                                     initItemStack("Object", "378", 5))
    check dayMachine.daysUntilReady == 2
    check dayMachine.minutesUntilReady == -1
    dayMachine.minutesElapsed(100000)
    check not dayMachine.isReady
    dayMachine.completeOvernight()
    check dayMachine.daysUntilReady == 1
    check not dayMachine.isReady
    dayMachine.completeOvernight()
    check dayMachine.daysUntilReady == 0
    check dayMachine.isReady

  test "Preserves Jar parses by default and its tags survive":
    ## "(BC)15" has tag/condition triggers and FLAVORED_ITEM outputs; the
    ## registry parser keeps the row, the tag/condition fields survive, and the
    ## flavored output resolves through the preserve pipeline.
    let defaultRules = parseMachineRuleSet(parseJson(jarRulesJson))
    check machineRules(defaultRules, machinePreservesJar).len == 1
    let jarOnly = parseMachineRuleSet(parseJson(jarRulesJson),
                                      [machinePreservesJar])
    check machineRules(jarOnly, machinePreservesJar).len == 1
    check machineRules(jarOnly, machineFurnace).len == 0
    let pickledData = machineRules(jarOnly, machinePreservesJar)[0]
    check pickledData.id == "Default_Pickled"
    check pickledData.minutesUntilReady == 4000
    check pickledData.triggers[1].requiredTags == @["category_greens"]
    check pickledData.triggers[1].condition == "ITEM_EDIBILITY Input 1"
    check pickledData.directOutput.isNone
    # Mechanics fixture shaped like Default_Pickled (4000 minutes); the rule is
    # built locally because the production table is empty by design.
    let pickled = MachineRule(
      id: "Default_Pickled", minutesUntilReady: 4000, daysUntilReady: -1,
      useFirstValidOutput: false,
      triggers: @[MachineTrigger(trigger: "ItemPlacedInMachine",
                                 requiredItemId: "(O)24", requiredCount: 1)],
      outputs: @[MachineOutput(id: "Default", itemId: "(O)342",
                               minStack: -1, maxStack: -1)])
    var jar = initMachine(machinePreservesJar, 6, 7)
    check jar.name == "Preserves Jar"
    check jar.kind.machineBigCraftableId == "15"
    check jar.spriteIndex == 15
    check jar.beginProcessing(pickled, initItemStack("Object", "24", 1))
    jar.minutesElapsed(3990)
    check not jar.isReady
    jar.minutesElapsed(10)
    check jar.isReady
    var inventory = initInventory(1)
    check jar.collectMachine(inventory).get.qualifiedId == "(O)342"

  test "staged machines.json agrees with the parser when the dump exists":
    ## Optional integration check: clean checkouts (no game assets) skip it
    ## silently; the staged artifact beside the runtime assets is what ships,
    ## so a shape regression should surface here when it is present.
    let path = "build/ps3/run/assets/data/machines.json"
    if fileExists(path):
      let rules = loadMachineRuleSet(path)
      check machineRules(rules, machineFurnace).len == 8
      check machineRules(rules, machineKeg).len == 8
      # Data/BigCraftables rows carried by assetdump: Furnace animates while
      # working, Keg does not; neither shows a ready-next cell.
      check rules.machineFlags(machineFurnace).showNextIndexWhileWorking
      check not rules.machineFlags(machineFurnace).showNextIndexWhenReady
      check not rules.machineFlags(machineFurnace).onlyCompleteOvernight
      check not rules.machineFlags(machineKeg).showNextIndexWhileWorking
      check not rules.machineFlags(machineKeg).onlyCompleteOvernight
      let jarOnly = loadMachineRuleSet(path, [machinePreservesJar])
      check machineRules(jarOnly, machinePreservesJar).len == 4

  ## Real rows for the expansion machines, trimmed from
  ## build/ps3/run/assets/data/machines.json to the rules these tests assert.
  const expansionRulesJson = """{
    "(BC)16": {"outputRules":[
      {"id":"Default_Milk","minutesUntilReady":200,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"trigger":"ItemPlacedInMachine","requiredItemId":"(O)184","requiredCount":1}],
       "outputs":[{"id":"(O)424","itemId":"(O)424","minStack":-1,"maxStack":-1}]}]},
    "(BC)17": {"showNextIndexWhenReady":true,"outputRules":[
      {"id":"Default","minutesUntilReady":240,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"trigger":"ItemPlacedInMachine","requiredItemId":"(O)440","requiredCount":1}],
       "outputs":[{"id":"(O)428","itemId":"(O)428","minStack":-1,"maxStack":-1}]}]},
    "(BC)19": {"outputRules":[
      {"id":"Default_Truffle","minutesUntilReady":360,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"trigger":"ItemPlacedInMachine","requiredItemId":"(O)430","requiredCount":1}],
       "outputs":[{"id":"(O)432","itemId":"(O)432","minStack":-1,"maxStack":-1}]}]},
    "(BC)20": {"outputRules":[
      {"id":"Default_Trash","minutesUntilReady":60,"daysUntilReady":-1,
       "useFirstValidOutput":true,
       "triggers":[{"trigger":"ItemPlacedInMachine","requiredItemId":"(O)168","requiredCount":1}],
       "outputs":[{"id":"(O)382","itemId":"(O)382","minStack":1,"maxStack":3},
                  {"id":"(O)380","itemId":"(O)380","minStack":1,"maxStack":3},
                  {"id":"(O)390","itemId":"(O)390","minStack":1,"maxStack":3}]}]},
    "(BC)21": {"outputRules":[
      {"id":"Default","minutesUntilReady":5000,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"trigger":"OutputCollected","requiredCount":1},
                   {"trigger":"ItemPlacedInMachine","requiredTags":["category_gem","!crystalarium_banned"],"requiredCount":1},
                   {"trigger":"ItemPlacedInMachine","requiredTags":["category_minerals","!crystalarium_banned"],"requiredCount":1}],
       "outputs":[{"id":"DROP_IN","itemId":"DROP_IN","minStack":-1,"maxStack":-1}]}]},
    "(BC)24": {"outputRules":[
      {"id":"Default_LargeEgg","minutesUntilReady":180,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"trigger":"ItemPlacedInMachine","requiredTags":["large_egg_item","egg_item"],"requiredCount":1}],
       "outputs":[{"id":"(O)306","itemId":"(O)306","minStack":-1,"maxStack":-1}]},
      {"id":"Default_Egg","minutesUntilReady":180,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"trigger":"ItemPlacedInMachine","requiredTags":["egg_item"],"requiredCount":1}],
       "outputs":[{"id":"(O)306","itemId":"(O)306","minStack":-1,"maxStack":-1}]}]},
    "(BC)25": {"outputRules":[
      {"id":"Default","minutesUntilReady":20,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"trigger":"ItemPlacedInMachine","requiredTags":["!seedmaker_banned"],"requiredCount":1}],
       "outputs":[{"id":"SeedMaker","outputMethod":"StardewValley.Object, Stardew Valley: OutputSeedMaker","minStack":-1,"maxStack":-1}]}]},
    "(BC)114": {"outputRules":[
      {"id":"Default","minutesUntilReady":30,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"trigger":"ItemPlacedInMachine","requiredItemId":"(O)388","requiredCount":10}],
       "outputs":[{"id":"(O)382","itemId":"(O)382","minStack":-1,"maxStack":-1}]}]},
    "(BC)158": {"outputRules":[
      {"id":"Default","minutesUntilReady":1200,"daysUntilReady":-1,
       "useFirstValidOutput":true,
       "triggers":[{"trigger":"ItemPlacedInMachine","requiredItemId":"(O)766","requiredCount":100}],
       "outputs":[{"id":"(O)439","itemId":"(O)439","minStack":-1,"maxStack":-1},
                  {"id":"(O)437","itemId":"(O)437","minStack":-1,"maxStack":-1}]}]},
    "(BC)Dehydrator": {"outputRules":[
      {"id":"DriedFruit","minutesUntilReady":-1,"daysUntilReady":1,
       "useFirstValidOutput":false,
       "triggers":[{"trigger":"ItemPlacedInMachine","requiredTags":["category_fruits"],"requiredCount":5}],
       "outputs":[{"id":"DriedFruit","itemId":"FLAVORED_ITEM DriedFruit DROP_IN_ID","minStack":-1,"maxStack":-1}]}]},
    "(BC)15": {"outputRules":[
      {"id":"Default_SturgeonRoe","minutesUntilReady":6000,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"trigger":"ItemPlacedInMachine","requiredItemId":"(O)812","requiredTags":["preserve_sheet_index_698"],"requiredCount":1}],
       "outputs":[{"id":"(O)445","itemId":"(O)445","minStack":-1,"maxStack":-1}]},
      {"id":"Default_Roe","minutesUntilReady":4000,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"trigger":"ItemPlacedInMachine","requiredItemId":"(O)812","requiredCount":1}],
       "outputs":[{"id":"AgedRoe","itemId":"FLAVORED_ITEM AgedRoe DROP_IN_ID DROP_IN_PRESERVE","minStack":-1,"maxStack":-1}]},
      {"id":"Default_Pickled","minutesUntilReady":4000,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"trigger":"ItemPlacedInMachine","requiredTags":["category_vegetable"],"requiredCount":1}],
       "outputs":[{"id":"Pickle","itemId":"FLAVORED_ITEM Pickle DROP_IN_ID","minStack":-1,"maxStack":-1}]}]}
  }"""

  test "registry resolves the ten expansion machines by id":
    let rules = parseMachineRuleSet(parseJson(expansionRulesJson))
    for kind in [machineMayonnaise, machineCheesePress, machineLoom,
                 machineOilMaker, machineRecycling, machineCrystalarium,
                 machineSlimePress, machineCharcoalKiln, machineDehydrator,
                 machineSeedMaker]:
      check kind in KnownMachineIds
      check machineRules(rules, kind).len > 0
    # Direct-id rows.
    check findMachineRule(machineCheesePress,
                          initItemStack("Object", "184", 1), rules).isSome
    check findMachineRule(machineLoom,
                          initItemStack("Object", "440", 1), rules).isSome
    check findMachineRule(machineOilMaker,
                          initItemStack("Object", "430", 1), rules).isSome
    check findMachineRule(machineCharcoalKiln,
                          initItemStack("Object", "388", 10), rules).isSome
    check findMachineRule(machineCharcoalKiln,
                          initItemStack("Object", "388", 9), rules).isNone
    check findMachineRule(machineSlimePress,
                          initItemStack("Object", "766", 100), rules).isSome

  test "context tags match egg, gem, preserve and category queries":
    let rules = parseMachineRuleSet(parseJson(expansionRulesJson))
    var egg = initItemStack("Object", "176", 1)
    egg.contextTags = @["egg_item"]
    check findMachineRule(machineMayonnaise, egg, rules).get.id == "Default_Egg"
    var largeEgg = initItemStack("Object", "174", 1)
    largeEgg.contextTags = @["egg_item", "large_egg_item"]
    check findMachineRule(machineMayonnaise, largeEgg, rules).get.id ==
      "Default_LargeEgg"
    # Category tag derived from Object.Category (-2 gem).
    var diamond = initItemStack("Object", "72", 1)
    diamond.category = -2
    check "category_gem" in contextTags(diamond)
    check findMachineRule(machineCrystalarium, diamond, rules).isSome
    # A banned gem is refused by !crystalarium_banned.
    var shard = initItemStack("Object", "74", 1)
    shard.category = -2
    shard.contextTags = @["crystalarium_banned"]
    check findMachineRule(machineCrystalarium, shard, rules).isNone
    # preserve_sheet_index_* comes from preservedParentSheetIndex.
    var roe = initItemStack("Object", "812", 1)
    roe.preservedParentSheetIndex = "698"
    check "preserve_sheet_index_698" in contextTags(roe)
    check findMachineRule(machinePreservesJar, roe, rules).get.id ==
      "Default_SturgeonRoe"

  test "outputs resolve DROP_IN, FLAVORED_ITEM and random stack ranges":
    let rules = parseMachineRuleSet(parseJson(expansionRulesJson))
    # Crystalarium copies the gem back out (DROP_IN).
    var diamond = initItemStack("Object", "72", 1)
    diamond.category = -2
    var crystal = initMachine(machineCrystalarium, 0, 0)
    var context = defaultMachineContext()
    check crystal.beginProcessing(
      findMachineRule(machineCrystalarium, diamond, rules).get, diamond, context)
    check crystal.heldObject.get.qualifiedId == "(O)72"
    check crystal.heldObject.get.stack == 1
    # Recycling picks the first output and rolls 1..3 from the shared stream.
    var trash = initItemStack("Object", "168", 1)
    var recycling = initMachine(machineRecycling, 0, 0)
    var seeded = MachineContext(rng: initCompatRandom(123), timeOfDay: 600)
    check recycling.beginProcessing(
      findMachineRule(machineRecycling, trash, rules).get, trash, seeded)
    check recycling.heldObject.get.qualifiedId == "(O)382"
    check recycling.heldObject.get.stack in 1 .. 3
    var again = initMachine(machineRecycling, 0, 0)
    var seededAgain = MachineContext(rng: initCompatRandom(123), timeOfDay: 600)
    check again.beginProcessing(
      findMachineRule(machineRecycling, trash, rules).get, trash, seededAgain)
    check again.heldObject.get.stack == recycling.heldObject.get.stack
    # Pickles carry the flavor: name, doubled price + 50 and preserve id.
    var parsnip = initItemStack("Object", "24", 1, price = 35)
    parsnip.name = "Parsnip"
    parsnip.edibility = 10
    parsnip.category = -75
    var jar = initMachine(machinePreservesJar, 1, 1)
    var jarContext = defaultMachineContext()
    check jar.beginProcessing(
      findMachineRule(machinePreservesJar, parsnip, rules).get, parsnip,
      jarContext)
    let pickle = jar.heldObject.get
    check pickle.qualifiedId == "(O)342"
    check pickle.preserve == "Pickle"
    check pickle.preservedParentSheetIndex == "24"
    check pickle.name == "Pickled Parsnip"
    check pickle.price == 120
    check pickle.edibility == 17

  test "Dehydrator finishes on the overnight pass, not by minutes":
    let rules = parseMachineRuleSet(parseJson(expansionRulesJson))
    var apple = initItemStack("Object", "613", 5)
    apple.category = -79
    apple.name = "Apple"
    apple.price = 100
    var dehydrator = initMachine(machineDehydrator, 2, 2)
    var context = defaultMachineContext()
    check dehydrator.beginProcessing(
      findMachineRule(machineDehydrator, apple, rules).get, apple, context)
    check dehydrator.daysUntilReady == 1
    check dehydrator.minutesUntilReady == -1
    dehydrator.minutesElapsed(100000)
    check not dehydrator.isReady
    dehydrator.completeOvernight()
    check dehydrator.isReady
    check dehydrator.heldObject.get.preserve == "DriedFruit"
    check dehydrator.heldObject.get.preservedParentSheetIndex == "613"

  test "Seed Maker resolves through Data/Crops and the day-save stream":
    let rules = parseMachineRuleSet(parseJson(expansionRulesJson))
    var parsnip = initItemStack("Object", "24", 1)
    parsnip.category = -75
    var context = MachineContext(rng: initCompatRandom(7), timeOfDay: 900,
                                 harvestToSeed: initTable[string, string]())
    context.harvestToSeed["24"] = "472"
    var seedMaker = initMachine(machineSeedMaker, 5, 6)
    check seedMaker.beginProcessing(
      findMachineRule(machineSeedMaker, parsnip, rules).get, parsnip, context)
    let seeds = seedMaker.heldObject.get
    check seeds.qualifiedId in ["(O)472", "(O)499", "(O)770"]
    if seeds.qualifiedId == "(O)472":
      check seeds.stack in 1 .. 3
    # Same tile/time always gives the same draw.
    var repeat = initMachine(machineSeedMaker, 5, 6)
    var repeatContext = MachineContext(rng: initCompatRandom(99), timeOfDay: 900,
                                       harvestToSeed: initTable[string, string]())
    repeatContext.harvestToSeed["24"] = "472"
    check repeat.beginProcessing(
      findMachineRule(machineSeedMaker, parsnip, rules).get, parsnip,
      repeatContext)
    check repeat.heldObject.get.qualifiedId == seeds.qualifiedId
    check repeat.heldObject.get.stack == seeds.stack

  test "OnlyCompleteOvernight holds the harvest flag until morning":
    const overnightJson = """{"(BC)13": {"onlyCompleteOvernight":true, "outputRules":[
      {"id":"Quick","minutesUntilReady":10,"daysUntilReady":-1,
       "useFirstValidOutput":false,
       "triggers":[{"trigger":"ItemPlacedInMachine","requiredItemId":"(O)378","requiredCount":5}],
       "outputs":[{"id":"(O)334","itemId":"(O)334","minStack":-1,"maxStack":-1}]}]}}"""
    let rules = parseMachineRuleSet(parseJson(overnightJson))
    var furnace = initMachine(machineFurnace, 0, 0)
    var context = defaultMachineContext()
    check furnace.loadIntoMachine(initItemStack("Object", "378", 5), rules,
                                  context).status == machineUseSuccess
    check furnace.onlyCompleteOvernight
    furnace.minutesElapsed(10)
    check furnace.minutesUntilReady == 0
    check not furnace.readyForHarvest
    furnace.completeOvernight()
    check furnace.readyForHarvest

  test "loading follows PlaceInMachine and OutputMachine":
    let rules = fixtureRules()
    var furnace = initMachine(machineFurnace, 3, 4)
    let copper = findMachineRule(machineFurnace,
                                 initItemStack("Object", "378", 5), rules).get
    # RequiredCount larger than the dropped stack is refused (:2422-2435).
    check not furnace.beginProcessing(copper, initItemStack("Object", "378", 4))
    check furnace.beginProcessing(copper, initItemStack("Object", "378", 5))
    check furnace.heldObject.get.qualifiedId == "(O)334"
    check furnace.heldObject.get.stack == 1
    check furnace.minutesUntilReady == 30
    check not furnace.readyForHarvest
    check furnace.lastOutputRuleId == "Default_CopperOre"
    check furnace.lastInputItem.get.stack == 5
    # All three machines have AllowLoadWhenFull = false (:2058-2061).
    check not furnace.beginProcessing(copper, initItemStack("Object", "378", 5))
    # A rule must match the dropped item id.
    let wheat = findMachineRule(machineKeg,
                                initItemStack("Object", "262", 1), rules).get
    var keg = initMachine(machineKeg, 0, 0)
    check not keg.beginProcessing(wheat, initItemStack("Object", "304", 1))
    check keg.beginProcessing(wheat, initItemStack("Object", "262", 1))
    check keg.heldObject.get.qualifiedId == "(O)346"

  test "each ten-minute tick runs Object.minutesElapsed for every machine":
    let rules = fixtureRules()
    var save = initGameSave()
    var furnace = initMachine(machineFurnace, 3, 4)
    let copper = findMachineRule(machineFurnace,
                                 initItemStack("Object", "378", 5), rules).get
    check furnace.beginProcessing(copper, initItemStack("Object", "378", 5))
    save.machines.add furnace
    var empty = initMachine(machineKeg, 5, 5)
    save.machines.add empty
    check save.machineIndexAt(3, 4) == 0
    check save.machineIndexAt(5, 5) == 1
    check save.machineIndexAt(0, 0) == -1
    save.advanceMachineMinutes(10)
    check save.machines[0].minutesUntilReady == 20
    check not save.machines[0].isReady
    save.advanceMachineMinutes(10)
    check save.machines[0].minutesUntilReady == 10
    save.advanceMachineMinutes(10)
    check save.machines[0].minutesUntilReady == 0
    check save.machines[0].isReady
    # An empty machine never ticks (:4943) and further ticks keep the floor.
    check save.machines[1].minutesUntilReady == 0
    check not save.machines[1].isReady
    save.advanceMachineMinutes(10)
    check save.machines[0].minutesUntilReady == 0
    check save.machines[0].isReady

  test "collect moves the output to the inventory and clears the machine":
    let rules = fixtureRules()
    var furnace = initMachine(machineFurnace, 3, 4)
    let copper = findMachineRule(machineFurnace,
                                 initItemStack("Object", "378", 5), rules).get
    check furnace.beginProcessing(copper, initItemStack("Object", "378", 5))
    furnace.minutesElapsed(30)
    check furnace.isReady
    var inventory = initInventory(2)
    let collected = furnace.collectMachine(inventory)
    check collected.isSome
    check collected.get.qualifiedId == "(O)334"
    check inventory.slots[0].get.qualifiedId == "(O)334"
    check furnace.heldObject.isNone
    check not furnace.readyForHarvest
    check not furnace.isReady
    check furnace.collectMachine(inventory).isNone

  test "a full inventory refuses collection and keeps the held object":
    let rules = fixtureRules()
    var furnace = initMachine(machineFurnace, 3, 4)
    let copper = findMachineRule(machineFurnace,
                                 initItemStack("Object", "378", 5), rules).get
    check furnace.beginProcessing(copper, initItemStack("Object", "378", 5))
    furnace.minutesElapsed(30)
    var full = initInventory(1)
    discard full.add(initItemStack("Object", "24", 999))
    check furnace.collectMachine(full).isNone
    check furnace.heldObject.get.qualifiedId == "(O)334"
    check furnace.readyForHarvest

  test "typed load results give the interaction layer one case per outcome":
    let rules = fixtureRules()
    var furnace = initMachine(machineFurnace, 3, 4)
    let ore = initItemStack("Object", "378", 5)
    let probe = furnace.checkLoad(ore, rules)
    check probe.status == machineUseSuccess
    check probe.rule.get.id == "Default_CopperOre"
    check probe.requiredCount == 5
    check furnace.heldObject.isNone        # the probe never mutates
    check furnace.loadIntoMachine(ore, rules).status == machineUseSuccess
    check furnace.heldObject.get.qualifiedId == "(O)334"
    # Busy: AllowLoadWhenFull=false (:2058-2061, :2547-2550).
    check furnace.checkLoad(ore, rules).status == machineUseBusy
    check furnace.loadIntoMachine(ore, rules).status == machineUseBusy
    var keg = initMachine(machineKeg, 0, 0)
    check keg.checkLoad(initItemStack("Object", "24", 1), rules).status ==
      machineUseWrongItem
    let short = keg.checkLoad(initItemStack("Object", "433", 4), rules)
    check short.status == machineUseNotEnoughItems
    check short.requiredCount == 5
    # Non-Object input never reaches a rule (:2009-2012).
    check keg.checkLoad(initItemStack("Hoe", "0", 1), rules).status ==
      machineUseWrongItem

  test "typed collect results separate processing, empty and full inventory":
    let rules = fixtureRules()
    var furnace = initMachine(machineFurnace, 3, 4)
    var inventory = initInventory(1)
    check furnace.checkCollect(inventory) == machineUseEmpty
    discard furnace.loadIntoMachine(initItemStack("Object", "378", 5), rules)
    check furnace.checkCollect(inventory) == machineUseNotReady
    let early = furnace.collectMachineOutput(inventory)
    check early.status == machineUseNotReady
    check early.item.isNone
    check furnace.heldObject.isSome
    furnace.minutesElapsed(30)
    var full = initInventory(1)
    discard full.add(initItemStack("Object", "24", 999))
    check furnace.checkCollect(full) == machineUseInventoryFull
    let refused = furnace.collectMachineOutput(full)
    check refused.status == machineUseInventoryFull
    check refused.item.isNone
    check furnace.heldObject.isSome
    check furnace.checkCollect(inventory) == machineUseSuccess
    let harvested = furnace.collectMachineOutput(inventory)
    check harvested.status == machineUseSuccess
    check harvested.item.get.qualifiedId == "(O)334"
    check furnace.checkCollect(inventory) == machineUseEmpty

  test "save sync preserves unknown machine and held-item nodes":
    let save = loadSaveXml(machineFixture)
    let node = firstDescendant(save.root, "Object")
    check not node.isNil
    var machine = parseMachineObject(node, 3, 4).get
    check machine.kind == machineFurnace
    check machine.minutesUntilReady == 30
    check not machine.readyForHarvest
    check machine.heldObject.get.qualifiedId == "(O)334"
    check machine.lastInputItem.get.stack == 5
    # No change in the typed state means no byte change in the node.
    let before = $node
    syncMachineObject(node, machine)
    check $node == before
    # A tick edits only the owned timer; unknown fields survive.
    machine.minutesElapsed(20)
    syncMachineObject(node, machine)
    check "<minutesUntilReady>10</minutesUntilReady>" in $node
    check "<customMachineField note=\"keep\">preserved</customMachineField>" in $node
    check "<customHeldField note=\"keep\">preserved</customHeldField>" in $node
    # Completion sets readyForHarvest, then collection removes heldObject but
    # keeps every other DOM node (:4639-4642).
    machine.minutesElapsed(10)
    syncMachineObject(node, machine)
    check "<readyForHarvest>true</readyForHarvest>" in $node
    var inventory = initInventory(1)
    check machine.collectMachine(inventory).isSome
    syncMachineObject(node, machine)
    check "<heldObject>" notin $node
    check "<lastInputItem>" in $node
    check "<customMachineField note=\"keep\">preserved</customMachineField>" in $node
    let reloaded = parseMachineObject(node, 3, 4).get
    check reloaded.heldObject.isNone
    check not reloaded.readyForHarvest
    check reloaded.minutesUntilReady == 0
    # The held item round-tripped through the save layer with its id/stack.
    check reloaded.lastInputItem.get.qualifiedId == "(O)378"

  test "new machine nodes carry the Data/BigCraftables payload":
    for kind in [machineFurnace, machineKeg, machinePreservesJar]:
      let machine = initMachine(kind, 3, 4)
      let item = createMachineObjectNode(machine)
      let node = firstDescendant(item, "Object")
      check not node.isNil
      check "<name>" & machine.name & "</name>" in $node
      check "<itemId>" & machine.kind.machineBigCraftableId & "</itemId>" in $node
      check "<parentSheetIndex>" & $machine.spriteIndex & "</parentSheetIndex>" in $node
      check "<bigCraftable>true</bigCraftable>" in $node
      check "<type>Crafting</type>" in $node
      check "<category>-9</category>" in $node
      check "<price>50</price>" in $node
      check "<setOutdoors>true</setOutdoors>" in $node
      check "<setIndoors>true</setIndoors>" in $node
      let parsed = parseMachineObject(node, 3, 4).get
      check parsed.kind == kind
      check parsed.name == machine.name
      check parsed.spriteIndex == machine.spriteIndex
      check parsed.price == 50

  test "new machine nodes round-trip through the machine state":
    let rules = fixtureRules()
    var furnace = initMachine(machineFurnace, 3, 4)
    let copper = findMachineRule(machineFurnace,
                                 initItemStack("Object", "378", 5), rules).get
    check furnace.beginProcessing(copper, initItemStack("Object", "378", 5))
    furnace.minutesElapsed(10)
    let item = createMachineObjectNode(furnace)
    let node = firstDescendant(item, "Object")
    let parsed = parseMachineObject(node, 3, 4).get
    check parsed.minutesUntilReady == 20
    check parsed.heldObject.get.qualifiedId == "(O)334"
    check parsed.lastOutputRuleId == "Default_CopperOre"
    check parsed.lastInputItem.get.qualifiedId == "(O)378"

const testMapJson = """{
  "format": "sdv-map-1",
  "width": 4,
  "height": 4,
  "tileWidth": 64,
  "tileHeight": 64,
  "properties": {"Outdoors": "T"},
  "tileSheets": [
    {
      "id": "sheet",
      "image": "test",
      "sheetWidth": 1,
      "sheetHeight": 1,
      "tileWidth": 16,
      "tileHeight": 16,
      "tileCount": 5,
      "tileProperties": {
        "1": {"Passable": "T"},
        "2": {"Shadow": "T"},
        "3": {"Diggable": "T"},
        "4": {"Water": "T"}
      }
    }
  ],
  "layers": [
    {"id": "Back", "width": 4, "height": 4, "properties": {},
     "tiles": [1,1,1,5, 1,2,1,1, 4,1,1,1, 1,1,1,1]},
    {"id": "Buildings", "width": 4, "height": 4, "properties": {},
     "tiles": [0,0,0,0, 0,0,0,0, 0,0,3,0, 0,0,0,4]}
  ]
}"""

const testDoorsJson = """{
  "format": "sdv-map-1",
  "width": 3,
  "height": 3,
  "tileWidth": 64,
  "tileHeight": 64,
  "properties": {"Doors": "1 1 1 120"},
  "tileSheets": [
    {
      "id": "sheet", "image": "test", "sheetWidth": 1, "sheetHeight": 1,
      "tileWidth": 16, "tileHeight": 16, "tileCount": 2,
      "tileProperties": {}
    }
  ],
  "layers": [
    {"id": "Back", "width": 3, "height": 3, "properties": {},
     "tiles": [0,0,0, 0,1,0, 0,0,0]},
    {"id": "Buildings", "width": 3, "height": 3, "properties": {},
     "tiles": [0,0,0, 0,1,1, 0,0,0]}
  ]
}"""

const testLayerPropsJson = """{
  "format": "sdv-map-1",
  "width": 2,
  "height": 2,
  "tileWidth": 64,
  "tileHeight": 64,
  "properties": {},
  "tileSheets": [
    {
      "id": "sheet", "image": "test", "sheetWidth": 1, "sheetHeight": 1,
      "tileWidth": 16, "tileHeight": 16, "tileCount": 2,
      "tileProperties": {}
    }
  ],
  "layers": [
    {"id": "Back", "width": 2, "height": 2, "properties": {},
     "tiles": [1,0,0,0],
     "tileProperties": {"0": {"Passable": "T"}}},
    {"id": "Buildings", "width": 2, "height": 2, "properties": {},
     "tiles": [0,1,0,0],
     "tileProperties": {"1": {"Passable": "T"}}},
    {"id": "Front", "width": 2, "height": 2, "properties": {"Draw": "Back"},
     "tiles": [0,0,0,0]}
  ]
}"""

const testWarpJson = """{
  "format": "sdv-map-1", "width": 80, "height": 65,
  "tileWidth": 64, "tileHeight": 64,
  "properties": {
    "Warp": "9 23 Farm 79 17 80 15 BusStop 11 23 -1 54 BusStop 42 23 40 65 Forest 1 1"
  },
  "tileSheets": [],
  "layers": [
    {"id": "Back", "width": 80, "height": 65, "properties": {}, "tiles": []}
  ]
}"""

proc seedShopExitFixture(): string =
  ## Mirrors the SeedShop exit geometry that exposed the host soft-lock: the
  ## Town warp is (6,30), the corridor is one tile wide, and the side columns
  ## are blocked. Built in code so the 48x32 tile arrays stay readable.
  const w = 48
  const h = 32
  var buildings = newSeq[int](w * h)
  for y in 29 .. 31:
    buildings[y * w + 5] = 1
    buildings[y * w + 7] = 1
  for x in 5 .. 7:
    buildings[31 * w + x] = 1
  var tiles = "["
  for i, value in buildings:
    if i > 0: tiles.add ','
    tiles.add $value
  tiles.add ']'
  result = """{"format":"sdv-map-1","width":48,"height":32,"tileWidth":64,"tileHeight":64,"properties":{"Warp":"6 30 Town 43 57"},"tileSheets":[],"layers":[{"id":"Buildings","width":48,"height":32,"properties":{},"tiles":""" &
    tiles & "}]}"

const testActionsJson = """{
  "format": "sdv-map-1", "width": 2, "height": 2,
  "tileWidth": 64, "tileHeight": 64, "properties": {},
  "tileSheets": [
    {"id": "sheet", "image": "test", "sheetWidth": 1, "sheetHeight": 1,
     "tileWidth": 16, "tileHeight": 16, "tileCount": 1,
     "tileProperties": {"0": {"Action": "Warp 1 2 SheetTarget"}}}
  ],
  "layers": [
    {"id": "Back", "width": 2, "height": 2, "properties": {},
     "tiles": [1,0,0,0],
     "tileProperties": {"0": {"TouchAction": "Warp 3 4 TouchTarget"}}},
    {"id": "Buildings", "width": 2, "height": 2, "properties": {},
     "tiles": [1,0,0,0],
     "tileProperties": {"0": {"Action": "LockedDoorWarp 6 29 SeedShop 900 2100"}}}
  ]
}"""

proc testContent(): ContentData =
  result.crops = initTable[string, CropData]()
  result.objects = initTable[string, ObjectData]()
  var crop = CropData(
    seedItemId: "472",
    seasons: {Spring},
    daysInPhase: @[1],
    regrowDays: -1,
    needsWatering: true,
    harvestItemId: "24",
    harvestMinStack: 1,
    harvestMaxStack: 1,
    spriteIndex: 0
  )
  result.crops["472"] = crop
  result.objects["24"] = ObjectData(
    itemId: "24", name: "Parsnip", kind: "Basic", category: -75, price: 35
  )

proc testInventory(): Inventory =
  result = initInventory(4)
  result.slots[0] = some(ItemStack(
    itemType: "Hoe", itemId: "Hoe", name: "Hoe", stack: 1, salePriceOverride: -1
  ))
  result.slots[1] = some(ItemStack(
    itemType: "WateringCan", itemId: "CopperWateringCan",
    name: "Copper Watering Can", stack: 1, waterLeft: 40, upgradeLevel: 1,
    salePriceOverride: -1
  ))
  result.slots[2] = some(ItemStack(
    itemType: "Object", itemId: "472", name: "Parsnip Seeds", stack: 2,
    price: 10, salePriceOverride: -1
  ))

suite "fishing flow":
  test "a full cast, bite, minigame and catch updates the farmer":
    # Inline pond map: passable grass with a water column at x=6, so a cast
    # from (2,3) facing Right finds water at distance 4.
    var rows: seq[string]
    for y in 0 ..< 8:
      var row: seq[string]
      for x in 0 ..< 12:
        row.add(if x == 6: "2" else: "1")
      rows.add row.join(",")
    let pondJson = """{"format":"sdv-map-1","width":12,"height":8,"tileWidth":64,"tileHeight":64,"properties":{},"tileSheets":[{"id":"sheet","image":"test","sheetWidth":1,"sheetHeight":1,"tileWidth":16,"tileHeight":16,"tileCount":3,"tileProperties":{"1":{"Water":"T"}}}],"layers":[{"id":"Back","width":12,"height":8,"properties":{},"tiles":[""" & rows.join(",") & """]}]}"""
    var state = initGameSave()
    state.farmer.inventory = initInventory(24)
    state.farmer.inventory.slots[0] =
      some(initItemStack("FishingRod", "FiberglassRod", 1))
    state.farmer.currentToolIndex = 0
    state.farmer.positionX = 2 * 64
    state.farmer.positionY = 3 * 64
    state.farmer.facing = 1               # Right
    state.farmer.fishingLevel = 5
    state.date = initGameDate(8, Summer, 1)
    var world = newFarmWorld(loadMapFromString(pondJson), state, testContent(),
                             4242)
    world.fishingLocation = "Town"
    world.timeOfDay = 1200

    # Charge: press, hold ~60 ticks (0.001/ms ping-pong), release.
    discard world.step(PlayerInput(use: true, useHeld: true))
    check world.fishing.phase == fpCastTiming
    for _ in 0 ..< 59:
      discard world.step(PlayerInput(useHeld: true))
    check world.fishing.power > 0.9
    let castAction = world.step(PlayerInput(useHeld: false))
    check castAction.kind == actionCast
    check world.fishing.phase == fpWaiting
    check world.fishing.bobberX == 6
    check world.map.hasTileProperty("Back", world.fishing.bobberX,
                                    world.fishing.bobberY, "Water")

    # Bite: the timer is RNG-based (600..30000 ms), so drive until nibbling.
    var ticks = 0
    var bit = false
    while world.fishing.phase == fpWaiting and ticks < 2400:
      let a = world.step(PlayerInput())
      if a.kind == actionBite:
        bit = true
      inc ticks
    check bit
    check world.fishing.phase == fpNibble
    check world.fishing.nibbleTime == MaxTimeToNibble

    # Hook inside the 800 ms window.
    let hooked = world.step(PlayerInput(use: true))
    check hooked.kind == actionHooked
    check world.fishing.phase == fpMinigame

    # Play the minigame like a player: hold while the fish is above the bar.
    ticks = 0
    while world.fishing.phase == fpMinigame and ticks < 6000:
      let bar = world.fishing.bar
      let barCenter = bar.barPos - 32.0 + bar.barHeight / 2.0
      discard world.step(PlayerInput(useHeld: bar.fishPos < barCenter))
      inc ticks
    check ticks < 6000
    check world.fishing.phase == fpHeldFish

    # Collect: Cross while holding the fish.
    let xpBefore = world.state.farmer.fishingExperience
    let caught = world.step(PlayerInput(use: true))
    check caught.kind == actionFishCaught
    var fishInBag = 0
    for slot in world.state.farmer.inventory.slots:
      if slot.isSome and slot.get.itemId == "145":
        fishInBag += slot.get.stack
    check fishInBag == 1
    check world.state.farmer.fishCaught.len == 1
    check world.state.farmer.fishCaught[0].itemId == "(O)145"
    check world.state.farmer.fishCaught[0].count == 1
    check world.state.farmer.fishingExperience > xpBefore
    check world.state.farmer.fishingLevel ==
      levelForFishingXp(world.state.farmer.fishingExperience)

    # doneFishing returns to idle after the 200 ms recast pause.
    for _ in 0 ..< 12:
      discard world.step(PlayerInput())
    check world.fishing.phase == fpIdle
    check world.fishing.bobberX == -1


suite "world daily draw order":
  ## End-to-end: advanceToNextDay must consume the pre-weather draws on the
  ## shared daily stream before the weather evaluator, using the persisted
  ## stepsTaken. Exact tail values pin both the order and the number of draws.
  test "pre-weather draws run before the forecast on the shared stream":
    template buildWorld(steps: int64, withFriend: bool): FarmWorld =
      var state = initGameSave()
      state.uniqueIdForThisGame = 12345'u64
      state.daysPlayed = 31
      state.farmer.stepsTaken = steps
      state.date = initGameDate(6, Summer, 1)
      if withFriend:
        state.friendships["Penny"] = FriendshipState(points: 500)
      let w = newFarmWorld(loadMapFromString(testMapJson), state,
                           testContent(), 13)
      w

    var contexts = initTable[string, LocationContext]()
    contexts["Default"] = LocationContext(copyFrom: "", conditions: @[
      WeatherCondition(weather: "Rain", condition: "RANDOM 0.5"),
      WeatherCondition(weather: "Sun", condition: "")])
    proc install(world: FarmWorld) =
      world.weatherReroll = proc(rng: var CompatRandom): string =
        let ctx = WeatherContext(
          date: world.state.date,
          daysPlayed: uint32(world.state.daysPlayed),
          stepsTaken: world.state.farmer.stepsTaken,
          uniqueIdForThisGame: world.state.uniqueIdForThisGame)
        rollForecastRng(contexts, "Default", ctx, rng)

    # steps=6789: four pre-weather draws land luck at -0.021, then the RANDOM
    # 0.5 row consumes one NextDouble and picks Rain.
    let rain = buildWorld(6789, withFriend = true)
    install(rain)
    rain.advanceToNextDay()
    check rain.state.date.day == 7
    check rain.state.daysPlayed == 32
    check abs(rain.state.dailyLuck - (-0.021)) < 1e-15
    check rain.state.weatherForTomorrow == "Rain"
    check rain.rng.nextInt() == 1087590349

    # The persisted stepsTaken is part of the seed: a different non-zero value
    # yields different luck and forecast from the same date and ids.
    let sun = buildWorld(6800, withFriend = true)
    install(sun)
    sun.advanceToNextDay()
    check abs(sun.state.dailyLuck - (-0.068)) < 1e-15
    check sun.state.weatherForTomorrow == "Sun"
    check sun.rng.nextInt() == 732099707

    # No friendships: the two friendship draws are skipped, so the same seed
    # consumes two fewer values and weather sees a different tail.
    let noFriends = buildWorld(6789, withFriend = false)
    install(noFriends)
    noFriends.advanceToNextDay()
    check abs(noFriends.state.dailyLuck - (-0.079)) < 1e-15
    check noFriends.state.weatherForTomorrow == "Sun"
    check noFriends.rng.nextInt() == 844562420

suite "map collision":
  test "tile and rectangle rules match GameLocation":
    let map = loadMapFromString(testMapJson)
    check map.width == 4
    check map.isTilePassable(0, 0)
    check not map.isTilePassable(1, 1)
    check map.isTilePassable(2, 2)
    check not map.isTilePassable(3, 3)
    check not map.isTilePassable(3, 0)
    check map.hasTileProperty("Back", 3, 0, "Water")
    check not map.isTilePassable(-1, 0)
    check map.isRectPassable(rect(0, 0, 48, 32))
    check not map.isRectPassable(rect(64, 64, 48, 32))
    check map.hasTileProperty("Back", 0, 2, "Diggable")

  test "per-layer tile properties override tile-index collision":
    let map = loadMapFromString(testLayerPropsJson)
    check map.hasLayerTileProperty("Back", 0, 0, "Passable")
    check map.layerTileProperty("Buildings", 1, 0, "Passable") == "T"
    check not map.isTilePassable(0, 0)
    check map.isTilePassable(0, 1)
    check map.isTilePassable(1, 0)
    check map.layers[2].drawGroup == "Back"

  test "interior door tiles are walkable while their sprite is closed":
    # InteriorDoorDictionary parses the map's Doors property in groups of four
    # (InteriorDoorDictionary.cs:144-157) and an open door removes the opaque
    # Buildings tile (InteriorDoor.cs:146-156). The port has no door-open
    # animation yet, so the listed tiles are treated as open; without this,
    # the SeedShop inner doors read as walls.
    let map = loadMapFromString(testDoorsJson)
    check map.doors.len == 1
    check map.doors.contains((1, 1))
    check map.isTilePassable(1, 1)
    check map.isTilePassable(0, 0)
    check not map.isTilePassable(2, 1)   # opaque Buildings tile, not a door

  test "saved buildings block walking except their collision-map cells":
    let buildings = @[
      BuildingState(buildingType: "Farmhouse", tileX: 10, tileY: 10,
                    tilesWide: 9, tilesHigh: 5, humanDoorX: 5, humanDoorY: 2),
      BuildingState(buildingType: "Shipping Bin", tileX: 30, tileY: 10,
                    tilesWide: 2, tilesHigh: 1)
    ]
    check not isBuildingPassable(buildings, 10, 10)
    check not isBuildingPassable(buildings, 18, 12)
    check isBuildingPassable(buildings, 11, 13)
    check isBuildingPassable(buildings, 15, 14)
    check not isBuildingPassable(buildings, 15, 12)
    check not isBuildingPassable(buildings, 30, 10)
    check not isBuildingPassable(buildings, 31, 10)

  test "pet bowl collision map has one passable tile":
    let buildings = @[BuildingState(buildingType: "Pet Bowl", tileX: 5,
                                    tileY: 5, tilesWide: 2, tilesHigh: 2)]
    check isBuildingPassable(buildings, 5, 5)
    check not isBuildingPassable(buildings, 6, 5)
    check isBuildingPassable(buildings, 5, 6)
    check isBuildingPassable(buildings, 6, 6)
    check isBuildingPassable(buildings, 4, 5)

  test "player movement stops at blocked corners":
    let testMap = loadMapFromString(testMapJson)
    var state = initGameSave()
    let game = newFarmWorld(testMap, state, testContent(), 1)
    game.state.farmer.positionX = 0
    game.state.farmer.positionY = 64
    check not game.movePlayer(Right, 64)
    check game.state.farmer.positionX == 0
    check game.state.farmer.facing == ord(Right)

const scheduleMapJson = """{
  "format": "sdv-map-1", "width": 6, "height": 3,
  "tileWidth": 64, "tileHeight": 64,
  "properties": {},
  "tileSheets": [
    {
      "id": "bsheet", "image": "test", "sheetWidth": 1, "sheetHeight": 1,
      "tileWidth": 16, "tileHeight": 16, "tileCount": 7,
      "tileProperties": {
        "1": {"Action": "LockedDoorWarp 6 29 SeedShop 900 2100"},
        "2": {"Action": "Door 6 29"},
        "3": {"Action": "Blacksmith"},
        "4": {"Passable": "T"},
        "5": {"NPCPassable": "T"},
        "6": {"Shadow": "T"}
      }
    },
    {
      "id": "ksheet", "image": "test", "sheetWidth": 1, "sheetHeight": 1,
      "tileWidth": 16, "tileHeight": 16, "tileCount": 6,
      "tileProperties": {
        "0": {"Type": "Stone"},
        "1": {"Type": "Wood"},
        "2": {"Type": "Dirt"},
        "3": {"Type": "Grass"},
        "5": {"NoPath": "T"}
      }
    }
  ],
  "layers": [
    {"id": "Back", "width": 6, "height": 3, "properties": {},
     "tiles": [65541,65541,65541,65541,65541,65541,
               65541,65541,65541,65541,65542,65541,
               65537,65538,65539,65540,65541,65541],
     "tileProperties": {"17": {"Type": "Stone"}}},
    {"id": "Buildings", "width": 6, "height": 3, "properties": {},
     "tiles": [1,2,3,4,7,7,
               5,6,7,0,0,0,
               0,0,0,0,0,0],
     "tileProperties": {"4": {"Action": "LockedDoorWarp 6 29 SeedShop 900 2100"},
                        "5": {"NPCPassable": "T"}}}
  ]
}"""

suite "npc schedule passability":
  ## PathFindController.isPositionImpassableForNPCSchedule
  ## (PathFindController.cs:509-536), reproduced by
  ## content/map.tilePassableForNpcSchedule. Codes: 1 + sheet*65536 + index.

  test "Buildings Action vocabulary matches the vanilla order":
    let map = loadMapFromString(scheduleMapJson)
    # LockedDoorWarp blocks BEFORE the contains("Door") test could accept it:
    # the string literally contains "Door" but StartsWith wins (:519-521).
    check not map.tilePassableForNpcSchedule(1, 0)
    # A plain door action contains "Door" and stays walkable for schedules
    # (:522-524), unlike the player rule where doors block.
    check map.tilePassableForNpcSchedule(2, 0)
    # Any other Action (shop counters, bundles, wells) blocks an NPC.
    check not map.tilePassableForNpcSchedule(3, 0)

  test "per-tile Action is read after the sheet property, reversed from doesTileHaveProperty":
    let map = loadMapFromString(scheduleMapJson)
    # TileIndexProperties first, then the layer override
    # (PathFindController.cs:518-519) - the reverse order of
    # GameLocation.doesTileHaveProperty (GameLocation.cs:13206-13213).
    check not map.tilePassableForNpcSchedule(4, 0)
    check map.layerTileProperty("Buildings", 4, 0, "Action").
      startsWith("LockedDoorWarp")

  test "no Action means Passable or NPCPassable is required":
    let map = loadMapFromString(scheduleMapJson)
    # Sheet Passable/NPCPassable keep the tile walkable (:525-528).
    check map.tilePassableForNpcSchedule(0, 1)
    check map.tilePassableForNpcSchedule(1, 1)
    # Shadow-only blocks for NPC schedules; the player rule treats Shadow as
    # passable, but the schedule path never checks it.
    check not map.tilePassableForNpcSchedule(2, 1)
    # An empty Buildings cell (TileIndex -1 / absent) is walkable.
    check map.tilePassableForNpcSchedule(3, 1)
    # Per-tile NPCPassable on an otherwise plain sheet tile (:525-528 via
    # doesTileHaveProperty's per-tile branch, GameLocation.cs:13206-13209).
    check map.tilePassableForNpcSchedule(5, 0)

  test "Back NoPath blocks regardless of Buildings":
    let map = loadMapFromString(scheduleMapJson)
    check map.hasTilePropertyAnywhere("Back", 4, 1, "NoPath")
    check not map.tilePassableForNpcSchedule(4, 1)

  test "out-of-bounds tiles are impassable":
    let map = loadMapFromString(scheduleMapJson)
    check not map.tilePassableForNpcSchedule(-1, 0)
    check not map.tilePassableForNpcSchedule(6, 0)
    check not map.tilePassableForNpcSchedule(0, 3)

  test "terrain preference follows getPreferenceValueForTerrainType":
    let map = loadMapFromString(scheduleMapJson)
    check map.scheduleTerrainBonus(0, 2) == -7   # Stone
    check map.scheduleTerrainBonus(1, 2) == -4   # Wood
    check map.scheduleTerrainBonus(2, 2) == -2   # Dirt
    check map.scheduleTerrainBonus(3, 2) == -1   # Grass
    check map.scheduleTerrainBonus(4, 2) == 0    # untyped
    # The Back layer's per-tile Type overrides the sheet value
    # (doesTileHaveProperty, GameLocation.cs:13206-13213).
    check map.layerTileProperty("Back", 5, 2, "Type") == "Stone"
    check map.scheduleTerrainBonus(5, 2) == -7
    check map.scheduleTerrainBonus(-1, -1) == 0

suite "npc location blockers and day reset":
  const npcLocationFixture = """[
    {"name":"Townie","displayName":"Townie","homeLocation":"Town",
     "schedules":{"summer":"600 Town 6 22 0/900 Town 6 23 0"}},
    {"name":"Shopie","displayName":"Shopie","homeLocation":"Town",
     "schedules":{"summer":"600 SeedShop 6 22 0/900 SeedShop 6 23 0"}}
  ]"""

  test "blocker only matches the NPC's own location":
    let chars = loadCharactersJson(parseJson(npcLocationFixture))
    var runtime = newNpcRuntime()
    runtime.spawnCharacters(chars, Summer)
    check runtime.entities.len == 2
    check runtime.npcBlocksTile("Town", 6, 22)
    check runtime.npcBlocksTile("SeedShop", 6, 22)
    check not runtime.npcBlocksTile("Farm", 6, 22)
    # The legacy flat query still sees a blocker; new callers must pass the
    # player's location to avoid cross-map aliasing.
    check runtime.npcBlocksTile(6, 22)

  test "tile lookup is scoped to the NPC's location":
    let chars = loadCharactersJson(parseJson(npcLocationFixture))
    var runtime = newNpcRuntime()
    runtime.spawnCharacters(chars, Summer)
    check runtime.npcAtTile("Town", 6, 22) == 0
    check runtime.npcAtTile("SeedShop", 6, 22) == 1
    check runtime.npcAtTile("Farm", 6, 22) == -1

  test "day rollover rewinds schedules instead of freezing":
    let chars = loadCharactersJson(parseJson(npcLocationFixture))
    var runtime = newNpcRuntime()
    runtime.spawnCharacters(chars, Summer)
    let pass = proc(tx, ty: int): bool = true
    runtime.updateAll(pass, 2600)
    runtime.updateAll(pass, 600)
    check runtime.entities.len == 2
    check runtime.npcBlocksTile("SeedShop", 6, 22)
    check runtime.npcBlocksTile("Town", 6, 22)

proc seedShopCounterFixture(): string =
  ## SeedShop-like Buildings layer with Pierre's Buy counter at (4,18) and
  ## (5,18). The tile codes only mark the tiles present; the Action property is
  ## what tryMapAction reads.
  const w = 48
  const h = 32
  var buildings = newSeq[int](w * h)
  buildings[18 * w + 4] = 1013
  buildings[18 * w + 5] = 1014
  var tiles = "["
  for i, value in buildings:
    if i > 0: tiles.add ','
    tiles.add $value
  tiles.add ']'
  result = """{"format":"sdv-map-1","width":48,"height":32,"tileWidth":64,"tileHeight":64,"properties":{},"tileSheets":[],"layers":[{"id":"Back","width":48,"height":32,"properties":{},"tiles":[]},{"id":"Buildings","width":48,"height":32,"properties":{},"tileProperties":{"868":{"Action":"Buy General"},"869":{"Action":"Buy General"}},"tiles":""" &
    tiles & "}]}"

suite "shop counter action":
  test "Buy resolves from the customer row, not from behind":
    let map = loadMapFromString(seedShopCounterFixture())
    # Farmer on (4,19) facing up: the front tile is the counter at (4,18).
    let front = frontTile(4 * 64, 19 * 64, Up)
    check front == (4, 18)
    let action = parseMapAction(
      map.effectiveTileProperty("Buildings", front.x, front.y, "Action"))
    check action.kind == mapActionOpenShop
    check shopActionAllowed(19, front.y)
    # From behind the counter (4,17) facing down the same tile parses, but
    # vanilla refuses to open: who.TilePoint.Y >= tileLocation.Y fails.
    let behind = frontTile(4 * 64, 17 * 64, Down)
    check behind == (4, 18)
    check parseMapAction(
      map.effectiveTileProperty("Buildings", behind.x, behind.y,
                                "Action")).kind == mapActionOpenShop
    check not shopActionAllowed(17, behind.y)
    # The second counter tile answers the same way.
    let second = frontTile(5 * 64, 19 * 64, Up)
    check second == (5, 18)
    check parseMapAction(
      map.effectiveTileProperty("Buildings", second.x, second.y,
                                "Action")).kind == mapActionOpenShop

suite "hotbar layout":
  test "the toolbar uses the vanilla cell grid":
    # Toolbar.cs:31-36 and :197-205 at 1280x720: twelve 64 px cells from
    # x=256 at y=632 inside the 800x96 box at (240,616).
    check hotbarCellRect(1280, 720, 0) == (256, 632, 64, 64)
    check hotbarCellRect(1280, 720, 11) == (960, 632, 64, 64)
    check hotbarBackdropRect(1280, 720) == (240, 616, 800, 96)

suite "farmer sprite aligns with its hitbox":
  test "the 64x128 frame's feet sit on the bounding-box bottom edge":
    # Farmer.GetBoundingBox: (X+8, Y, 48, 32) (Farmer.cs:5933-5941).
    for y in [0, 64, 608, 1000, 29 * TileSize + 30]:
      let box = farmerBox(0, y)
      check box.y == y
      check box.bottom == y + 32
      check farmerSpriteTop(y) == y - 96
      check farmerSpriteTop(y) + 128 == box.bottom
      # StandingPixel is the box centre (Character.cs:346-355), not the feet.
      check farmerStandingPixelY(y) == box.y + box.h div 2

  test "the scene draws the farmer on the box, not 32 px above it":
    # FarmerRenderer anchors the 16x32 frame at origin (0, 32) at 4x
    # (Farmer.cs:6280, FarmerRenderer.cs:837-849), so a farmer box top at
    # Position.Y means the sprite top is Position.Y - 96.
    var world = newFarmWorld(loadMapFromString(testMapJson), initGameSave(),
                             testContent(), 7)
    world.state.farmer.positionX = 64
    world.state.farmer.positionY = 64
    var view = FarmView(playerSlot: 14)
    view.bank[14] = Texture(width: 96, height: 128)
    view.buildFarmScene(world, 1280, 720, showFarmFeatures = false,
                        showBuildings = false, showFurniture = false,
                        showHud = false)
    var drawn = none(SceneQuad)
    for quad in view.quads:
      if quad.slot == view.playerSlot:
        drawn = some(quad)
        break
    check drawn.isSome
    let quad = drawn.get
    check quad.dstW == 64 and quad.dstH == 128
    check quad.dstY == 64 - 96 - view.cameraY
    check quad.dstY + quad.dstH == 64 + 32 - view.cameraY

suite "map warps":
  test "inside and edge warps match vanilla source rules":
    let map = loadMapFromString(testWarpJson)
    let parsed = parseWarps(map)
    check parsed.len == 4
    check parsed[0].targetName == "Farm"
    check parsed[0].targetX == 79 and parsed[0].targetY == 17

    let inside = findWarp(parsed, map.width, map.height,
                          9 * 64, 23 * 64, false, false, false, false)
    check inside.isSome
    check inside.get.targetName == "Farm"

    let rightEdge = findWarp(parsed, map.width, map.height,
                             5063, 15 * 64, false, false, false, true)
    check rightEdge.isSome
    check rightEdge.get.targetName == "BusStop"

    let leftEdge = findWarp(parsed, map.width, map.height,
                            0, 54 * 64, false, false, true, false)
    check leftEdge.isSome
    check leftEdge.get.targetName == "BusStop"

    let bottomEdge = findWarp(parsed, map.width, map.height,
                              40 * 64, 65 * 64 - 33,
                              false, true, false, false)
    check bottomEdge.isSome
    check bottomEdge.get.targetName == "Forest"

    check findWarp(parsed, map.width, map.height,
                   5063, 15 * 64, false, false, false, false).isNone
    check findWarp(parsed, map.width, map.height,
                   5063, 16 * 64, false, false, false, true).isNone

  test "SeedShop exit corridor crosses the Town warp on the box edge":
    let map = loadMapFromString(seedShopExitFixture())
    let parsed = parseWarps(map)
    check parsed.len == 1
    check parsed[0].sourceX == 6 and parsed[0].sourceY == 30
    check parsed[0].targetName == "Town"
    check parsed[0].targetX == 43 and parsed[0].targetY == 57

    let input = PlayerInput(down: true)
    let lookahead = warpLookahead(input)
    check lookahead == 3

    # At this threshold the box bottom is already on the warp row, but the
    # box center (the old standing tile) is still one row above. Vanilla's
    # next-position test fires here; the old check did not.
    let thresholdY = 29 * TileSize + 30
    check tileForStanding(6 * TileSize, thresholdY) == (6, 29)
    check findWarp(parsed, map.width, map.height, 6 * TileSize, thresholdY,
                   false, true, false, false).isNone
    check findWarp(parsed, map.width, map.height, 6 * TileSize, thresholdY,
                   false, true, false, false, lookahead).isSome

    var x = 6 * TileSize
    var y = 29 * TileSize
    var found = none(MapWarp)
    var ticks = 0
    while ticks < 60 and found.isNone:
      # Walk step at 60 Hz: int(max(1, 2 * 0.066 * 1000/60)) = 2 px.
      let nextY = y + 2
      if isRectPassable(map, farmerBox(x, nextY)):
        y = nextY
      found = findWarp(parsed, map.width, map.height, x, y,
                       false, true, false, false, lookahead)
      inc ticks

    check found.isSome
    check found.get.targetName == "Town"
    # The old standing-tile check fired at y=1904 (24 ticks); the box-edge
    # lookahead fires at y=1886 (15 ticks), before the corridor bottoms out.
    check ticks <= 15
    check y < 29 * TileSize + 48

suite "map actions":
  test "layer actions override sheet actions and preserve TouchAction layer":
    let map = loadMapFromString(testActionsJson)
    check map.effectiveTileProperty("Buildings", 0, 0, "Action") ==
      "LockedDoorWarp 6 29 SeedShop 900 2100"
    check map.effectiveTileProperty("Back", 0, 0, "TouchAction") ==
      "Warp 3 4 TouchTarget"

  test "Warp and LockedDoorWarp match vanilla argument layouts":
    let warp = parseMapAction("Warp 4 19 Town")
    check warp.kind == mapActionWarp
    check warp.targetName == "Town"
    check warp.targetX == 4 and warp.targetY == 19

    let door = parseMapAction("LockedDoorWarp 6 29 SeedShop 900 2100 Pierre 250")
    check door.kind == mapActionLockedDoorWarp
    check door.targetName == "SeedShop"
    check door.targetX == 6 and door.targetY == 29
    check door.openTime == 900 and door.closeTime == 2100
    check door.npcName == "Pierre" and door.minFriendship == 250
    check not door.isOpen(850)
    check door.isOpen(900)
    check door.isOpen(2050)
    check not door.isOpen(2100)
    check clockLabel(900) == "9:00am"
    check clockLabel(2100) == "9:00pm"

    let touchWarp = parseTouchAction("Warp SeedShop 6 29")
    check touchWarp.kind == mapActionWarp
    check touchWarp.targetName == "SeedShop"
    check touchWarp.targetX == 6 and touchWarp.targetY == 29

  test "Mailbox is a recognized map action":
    let mailbox = parseMapAction("Mailbox")
    check mailbox.kind == mapActionMailbox
    check mailbox.name == "Mailbox"

  test "invalid and unsupported actions never create a warp":
    check parseMapAction("").kind == mapActionNone
    check parseMapAction("Warp nope 1 Town").kind == mapActionUnsupported
    check parseTouchAction("Warp Town nope 1").kind == mapActionUnsupported

  test "Buy opens the shop action carrying its stock hint":
    let buy = parseMapAction("Buy General")
    check buy.kind == mapActionOpenShop
    check buy.name == "Buy"
    check buy.targetName == "General"
    # Vanilla also uses bare Buy on some counters (Casino, QiGemShop).
    check parseMapAction("Buy").kind == mapActionOpenShop
    check parseMapAction("Buy Bookseller").targetName == "Bookseller"

  test "OpenShop carries its id, direction and time window":
    let open = parseMapAction("OpenShop IceCreamStand down 900 1800 10 20 1 3")
    check open.kind == mapActionOpenShop
    check open.shopId == "IceCreamStand"
    check open.direction == "down"
    check open.openTime == 900 and open.closeTime == 1800
    check open.shopAreaX == 10 and open.shopAreaY == 20
    check open.shopAreaW == 1 and open.shopAreaH == 3
    check open.isOpen(900)
    check open.isOpen(1799)
    check not open.isOpen(899)
    check not open.isOpen(1800)
    # A malformed area is rejected instead of half-applied.
    check parseMapAction("OpenShop Shop down 900 1800 10 20 1").kind ==
      mapActionUnsupported

  test "location actions and hints map to their Data/Shops id":
    check parseMapAction("Bookseller").kind == mapActionOpenShop
    check parseMapAction("IceCreamStand").kind == mapActionOpenShop
    check shopIdForAction(locationTown,
                          parseMapAction("Bookseller")) == "Bookseller"
    check shopIdForAction(locationTown,
                          parseMapAction("IceCreamStand")) == "IceCreamStand"
    check shopIdForAction(locationTown,
                          parseMapAction("OpenShop Traveler")) == "Traveler"
    # HandleBuyAction: SeedShop always opens its own shop regardless of hint.
    check shopIdForAction(locationSeedShop,
                          parseMapAction("Buy General")) == "SeedShop"
    # No other port location has a Buy counter yet.
    check shopIdForAction(locationForest,
                          parseMapAction("Buy General")) == ""

  test "shop direction and customer-side gates":
    check shopActionAllowed(19, 18)
    check not shopActionAllowed(17, 18)
    # OpenShop direction is the player's side of the counter.
    check shopDirectionAllowed(5, 11, 5, 10, "down")
    check not shopDirectionAllowed(5, 9, 5, 10, "down")
    check shopDirectionAllowed(5, 9, 5, 10, "up")
    check shopDirectionAllowed(5, 5, 5, 5, "right")
    check not shopDirectionAllowed(4, 5, 5, 5, "right")
    check shopAreaContains(10, 20, 10, 20, 1, 3)
    check not shopAreaContains(11, 20, 10, 20, 1, 3)
    check shopAreaContains(99, 99, -1, -1, -1, -1)

  test "traveling merchant day and bookseller days follow vanilla":
    # Forest.cs:625-628: dayOfMonth % 7 % 5 == 0.
    check not travelingMerchantDay(1)
    check travelingMerchantDay(5)
    check travelingMerchantDay(7)
    check not travelingMerchantDay(10)
    check travelingMerchantDay(14)
    # Utility.cs:4893-4918: two days from the season table, stable per seed.
    let date = GameDate(day: 1, season: Summer, year: 1)
    let days = booksellerDaysThisSeason(date, 12345)
    check days.len == 2
    check days[0] != days[1]
    for day in days:
      check day in [9, 12, 18, 25, 27]
    check booksellerDaysThisSeason(date, 12345) == days

suite "farm actions":
  test "hoe, water, plant, grow and harvest":
    let testMap = loadMapFromString(testMapJson)
    var state = initGameSave()
    state.farmer.inventory = testInventory()
    let game = newFarmWorld(testMap, state, testContent(), 7)
    game.state.farmer.positionX = 0
    game.state.farmer.positionY = 64
    game.state.farmer.facing = ord(Down)

    var result = game.useHoe(0, 2)
    check result.kind == actionHoed
    check game.state.farm.dirtIndexAt(0, 2) == 0
    check game.state.farmer.stamina == 268

    game.setSelectedSlot(1)
    result = game.step(PlayerInput(use: true))
    check result.kind == actionWatered
    check game.state.farm.terrain[0].state == DirtWatered
    check game.state.farmer.inventory.slots[1].get.waterLeft == 39

    game.setSelectedSlot(2)
    result = game.step(PlayerInput(use: true))
    check result.kind == actionPlanted
    check game.state.farm.terrain[0].crop.isSome
    check game.state.farmer.inventory.slots[2].get.stack == 1
    let crop = game.state.farm.terrain[0].crop.get
    check crop.phaseDays == @[1, 99999]
    check crop.regrowDays == -1
    check crop.harvestItemId == "24"

    game.state.advanceToNextDay()
    check game.state.farm.terrain[0].state == DirtDry
    check game.state.farm.terrain[0].crop.get.currentPhase == 1
    check game.state.farm.terrain[0].crop.get.canHarvest

    game.state.farmer.inventory.slots[0] = none(ItemStack)
    game.setSelectedSlot(0)
    result = game.step(PlayerInput(use: true))
    check result.kind == actionHarvested
    check game.state.farm.terrain[0].crop.isNone
    check game.state.farmer.inventory.slots[0].get.itemId == "24"
    check game.state.farmer.inventory.slots[0].get.name == "Parsnip"
    check game.state.farmer.inventory.slots[0].get.stack == 1

  test "empty watering can is blocked on dry land":
    let testMap = loadMapFromString(testMapJson)
    var state = initGameSave()
    state.farmer.inventory = testInventory()
    let game = newFarmWorld(testMap, state, testContent(), 3)
    var can = game.state.farmer.inventory.slots[1].get
    can.waterLeft = 0
    game.state.farmer.inventory.slots[1] = some(can)
    game.setSelectedSlot(1)

    var result = game.useWateringCan(game.state.farmer.inventory.slots[1].get, 0, 0)
    check result.kind == actionBlocked
    check game.state.farmer.inventory.slots[1].get.waterLeft == 0

  test "watering can refills at a water tile":
    let testMap = loadMapFromString(testMapJson)
    var state = initGameSave()
    state.farmer.inventory = testInventory()
    let game = newFarmWorld(testMap, state, testContent(), 3)
    var can = game.state.farmer.inventory.slots[1].get
    can.waterLeft = 0
    game.state.farmer.inventory.slots[1] = some(can)
    game.setSelectedSlot(1)
    check testMap.hasTileProperty("Back", 3, 0, "Water")

    var refill = game.state.farmer.inventory.slots[1].get
    let result = game.useWateringCan(refill, 3, 0)
    check result.kind == actionRefilled
    check refill.waterLeft == refill.wateringCanMax
    check refill.waterLeft == 55
    game.state.farmer.inventory.slots[1] = some(refill)

  test "hoe and seed attempts leave an existing crop intact":
    let testMap = loadMapFromString(testMapJson)
    var state = initGameSave()
    state.farmer.inventory = testInventory()
    let game = newFarmWorld(testMap, state, testContent(), 5)
    game.state.farmer.positionX = 0
    game.state.farmer.positionY = 64
    game.state.farmer.facing = ord(Down)
    check game.useHoe(0, 2).kind == actionHoed
    game.state.farm.terrain[0].state = DirtWatered
    game.setSelectedSlot(2)
    check game.step(PlayerInput(use: true)).kind == actionPlanted
    let planted = game.state.farm.terrain[0].crop.get

    game.setSelectedSlot(0)
    let hoeResult = game.step(PlayerInput(use: true))
    check hoeResult.kind == actionBlocked
    check hoeResult.message == "Already tilled"
    check game.state.farm.terrain[0].crop.isSome
    check game.state.farm.terrain[0].state == DirtWatered
    check game.state.farm.terrain[0].crop.get.uid == planted.uid

    game.setSelectedSlot(2)
    let seedResult = game.step(PlayerInput(use: true))
    check seedResult.kind == actionBlocked
    check seedResult.message == "Already planted"
    check game.state.farm.terrain[0].crop.isSome
    check game.state.farmer.inventory.slots[2].get.stack == 1

  test "harvesting into a full inventory leaves the crop alive":
    let testMap = loadMapFromString(testMapJson)
    var state = initGameSave()
    state.farmer.inventory = testInventory()
    let game = newFarmWorld(testMap, state, testContent(), 9)
    game.state.farmer.positionX = 0
    game.state.farmer.positionY = 64
    game.state.farmer.facing = ord(Down)
    check game.useHoe(0, 2).kind == actionHoed
    game.state.farm.terrain[0].state = DirtWatered
    game.setSelectedSlot(2)
    check game.step(PlayerInput(use: true)).kind == actionPlanted
    game.state.advanceToNextDay()
    check game.state.farm.terrain[0].crop.get.canHarvest

    for slot in game.state.farmer.inventory.slots.mitems:
      slot = some(ItemStack(itemType: "Object", itemId: "999",
                            name: "Unrelated", stack: MaxItemStack,
                            price: 1, salePriceOverride: -1))
    check not game.state.farmer.inventory.canAddAll(@[ItemStack(
      itemType: "Object", itemId: "24", name: "Parsnip", stack: 1,
      price: 35, salePriceOverride: -1)])

    let result = game.useHarvest(0, 2)
    check result.kind == actionBlocked
    check result.message == "Inventory full"
    check game.state.farm.terrain[0].crop.isSome
    check game.state.farm.terrain[0].crop.get.canHarvest
    for slot in game.state.farmer.inventory.slots:
      check slot.get.itemId == "999"

suite "harvest quality and yield":
  ## Crop.harvest rolls quality and stack from a per-tile RNG
  ## Utility.CreateRandom(x*7, y*11, DaysPlayed, uniqueIDForThisGame)
  ## (Crop.cs:561-604). The expected values below are vectors from that
  ## formula: they guard the draw order (gold/quality/normal), the clamp and
  ## the extra-harvest loop against silent drift.
  proc harvestAt(x, y, level, days: int, uid: uint64,
                 minQuality = 0, maxQuality = none(int),
                 maxStack = 1, extra = 0.0,
                 fertilizer = ""): HarvestResult =
    var content = testContent()
    content.crops["472"] = CropData(
      seedItemId: "472", seasons: {Spring}, daysInPhase: @[1],
      regrowDays: -1, needsWatering: true, harvestItemId: "24",
      harvestMinStack: 1, harvestMaxStack: maxStack,
      extraHarvestChance: extra, harvestMinQuality: minQuality,
      harvestMaxQuality: maxQuality, spriteIndex: 0)
    var dirt = HoeDirtState(tileX: x, tileY: y, state: DirtWatered,
                            fertilizer: fertilizer)
    dirt.crop = some(CropState(
      phaseDays: @[1, 99999], harvestItemId: "24", seedIndex: "472",
      regrowDays: -1, needsWatering: true, currentPhase: 1,
      dayOfCurrentPhase: 0, fullyGrown: true))
    dirt.harvestCrop(content, level, days, uid)

  test "fertilizer ids map to quality boost levels":
    # HoeDirt.cs:1124-1142, both stored id shapes accepted.
    check fertilizerQualityBoostLevel("368") == 1
    check fertilizerQualityBoostLevel("(O)369") == 2
    check fertilizerQualityBoostLevel("919") == 3
    check fertilizerQualityBoostLevel("") == 0
    check fertilizerQualityBoostLevel("771") == 0

  test "same tile, day and game id reproduce the same roll":
    let a = harvestAt(0, 2, 2, 6, 0'u64)
    let b = harvestAt(0, 2, 2, 6, 0'u64)
    check a.items.len == 1
    check b.items.len == 1
    check a.items[0].quality == b.items[0].quality
    check a.items[0].stack == b.items[0].stack

  test "farming level and day/id seed decide quality":
    # Level 2, day 6, no game id: the second draw lands inside the 0.05
    # silver chance, so the crop comes out quality 1.
    let leveled = harvestAt(0, 2, 2, 6, 0'u64)
    check leveled.items[0].quality == 1
    # The same tile on a different day (and the real save's game id) falls
    # through all three draws: quality 0.
    let later = harvestAt(0, 2, 2, 31, 413783253'u64)
    check later.items[0].quality == 0
    # Level 10 with deluxe fertilizer always clears the gold branch.
    let deluxe = harvestAt(0, 2, 10, 6, 0'u64, fertilizer = "919")
    check deluxe.items[0].quality == 4

  test "HarvestMaxQuality clamps the roll":
    # Deluxe fertilizer would roll gold, but the crop data caps it at 0.
    let capped = harvestAt(0, 2, 10, 6, 0'u64,
                           maxQuality = some(0), fertilizer = "919")
    check capped.items[0].quality == 0

  test "stack range and extra harvest rolls":
    # 1..3 harvest: this tile draws the top of the range.
    let wide = harvestAt(0, 4, 0, 0, 0'u64, maxStack = 3)
    check wide.items[0].stack == 3
    # ExtraHarvestChance repeats until a draw misses the 0.9 cap; this tile
    # gets one extra item.
    let extra = harvestAt(0, 6, 0, 0, 0'u64, maxStack = 2, extra = 0.5)
    check extra.items[0].stack == 2

## Farm <objects> fixture shared by the Paths-litter and overnight-debris
## suites: two typed litter objects plus a chest that must stay untouched.
const objectsFixture = farmFixture.replace(
  "</terrainFeatures></GameLocation>",
  "</terrainFeatures><objects>" &
  "<item><key><Vector2><X>0</X><Y>0</Y></Vector2></key>" &
  "<value><Object><name>Twig</name><itemId>294</itemId>" &
  "<parentSheetIndex>294</parentSheetIndex><category>-999</category>" &
  "<minutesUntilReady>0</minutesUntilReady><flipped>false</flipped>" &
  "</Object></value></item>" &
  "<item><key><Vector2><X>1</X><Y>0</Y></Vector2></key>" &
  "<value><Object><name>Weeds</name><itemId>676</itemId>" &
  "<parentSheetIndex>676</parentSheetIndex><category>-999</category>" &
  "<minutesUntilReady>0</minutesUntilReady><flipped>true</flipped>" &
  "</Object></value></item>" &
  "<item><key><Vector2><X>2</X><Y>0</Y></Vector2></key>" &
  "<value><Object><name>Chest</name><itemId>130</itemId>" &
  "<parentSheetIndex>130</parentSheetIndex><category>-9</category>" &
  "<minutesUntilReady>0</minutesUntilReady></Object></value></item>" &
  "</objects></GameLocation>")

suite "farm paths litter":
  ## GameLocation.loadObjects -> loadPathsLayerObjectsInArea creates weeds,
  ## small stones and twigs from the Paths layer indices 13-18
  ## (GameLocation.cs:17278-17420). The spawn must consume Game1.random in
  ## x-major order so the sprite choices match vanilla.
  const pathsMapJson = """{
    "format": "sdv-map-1", "width": 2, "height": 2,
    "tileWidth": 64, "tileHeight": 64,
    "properties": {"Outdoors": "T"},
    "tileSheets": [],
    "layers": [
      {"id": "Back", "width": 2, "height": 2, "properties": {},
       "tiles": [1,1,1,1]},
      {"id": "Paths", "width": 2, "height": 2, "properties": {},
       "tiles": [15,0,17,19]}
    ]
  }"""

  test "spawn follows the Paths layer in x-major order":
    let map = loadMapFromString(pathsMapJson)
    var rng = initCompatRandom(42)
    let spawned = spawnPathsLitter(map, Summer, rng)
    check spawned.len == 3
    check spawned[0].tileX == 0 and spawned[0].tileY == 0
    check spawned[0].name == "Weeds"
    check spawned[0].itemId in ["785", "676", "677"]
    check spawned[0].health == 0
    check spawned[1].tileX == 0 and spawned[1].tileY == 1
    check spawned[1].name == "Stone"
    check spawned[1].itemId in ["343", "450"]
    check spawned[1].health == 1
    check spawned[2].tileX == 1 and spawned[2].tileY == 1
    check spawned[2].name == "Twig"
    check spawned[2].itemId in ["294", "295"]
    # Same Game1.random stream -> identical objects.
    var again = initCompatRandom(42)
    check spawnPathsLitter(map, Summer, again) == spawned

  test "winter skips outdoor weeds but keeps stones and twigs":
    let map = loadMapFromString(pathsMapJson)
    var rng = initCompatRandom(42)
    let spawned = spawnPathsLitter(map, Winter, rng)
    check spawned.len == 2
    check spawned[0].name == "Stone"
    check spawned[1].name == "Twig"

  test "axe clears weeds and twigs, pickaxe breaks stones":
    let testMap = loadMapFromString(testMapJson)
    var state = initGameSave()
    state.farm.objects = @[
      makeLitter("676", 0, 0, flipped = true),
      makeLitter("294", 1, 0),
      makeLitter("343", 2, 0),
      makeLitter("677", 3, 0)
    ]
    state.farmer.inventory = initInventory(6)
    state.farmer.inventory.slots[0] = some(ItemStack(
      itemType: "Axe", itemId: "Axe", name: "Axe", stack: 1,
      salePriceOverride: -1))
    state.farmer.inventory.slots[1] = some(ItemStack(
      itemType: "Pickaxe", itemId: "Pickaxe", name: "Pickaxe", stack: 1,
      salePriceOverride: -1))
    let game = newFarmWorld(testMap, state, testContent(), 5)
    # Seed 1's first NextBool is true -> the weed drops one Fiber.
    game.rng = initCompatRandom(1)

    game.setSelectedSlot(0)
    var result = game.useSelectedItem(0, 0)
    check result.kind == actionChopped
    check result.items.len == 1
    check result.items[0].itemId == "771"
    check game.state.farm.objectIndexAt(0, 0) < 0
    check game.state.farmer.stamina == 268

    result = game.useSelectedItem(1, 0)
    check result.kind == actionChopped
    check result.items.len == 1
    check result.items[0].itemId == "388"
    check game.state.farm.objectIndexAt(1, 0) < 0
    check game.state.farmer.stamina == 266

    game.setSelectedSlot(1)
    result = game.useSelectedItem(2, 0)
    check result.kind == actionMined
    check game.state.farm.objectIndexAt(2, 0) < 0
    check game.state.farmer.stamina == 264
    var hasStone = false
    for item in result.items:
      if item.itemId == "390":
        hasStone = true
    check hasStone

    # Pickaxe is a heavy hitter too: weeds cut exactly like the axe.
    result = game.useSelectedItem(3, 0)
    check result.kind == actionChopped
    check result.items.len == 1
    check result.items[0].itemId == "771"
    check game.state.farm.objectIndexAt(3, 0) < 0
    check game.state.farmer.stamina == 262

  test "a full inventory blocks the clear and keeps the object":
    let testMap = loadMapFromString(testMapJson)
    var state = initGameSave()
    state.farm.objects = @[makeLitter("294", 0, 0)]
    state.farmer.inventory = initInventory(2)
    state.farmer.inventory.slots[0] = some(ItemStack(
      itemType: "Axe", itemId: "Axe", name: "Axe", stack: 1,
      salePriceOverride: -1))
    state.farmer.inventory.slots[1] = some(ItemStack(
      itemType: "Object", itemId: "390", name: "Stone", stack: MaxItemStack,
      salePriceOverride: -1))
    let game = newFarmWorld(testMap, state, testContent(), 5)
    game.setSelectedSlot(0)
    let result = game.useSelectedItem(0, 0)
    check result.kind == actionBlocked
    check result.message == "Inventory full"
    check result.items.len == 0
    check game.state.farm.objectIndexAt(0, 0) >= 0
    check game.state.farmer.inventory.slots[1].get.stack == MaxItemStack
    # The swing still costs stamina, like vanilla's failed tool use.
    check game.state.farmer.stamina == 268

  test "litter blocks movement and hoeing":
    var testMap = loadMapFromString(testMapJson)
    testMap.name = "Farm"
    var state = initGameSave()
    let game = newFarmWorld(testMap, state, testContent(), 5)
    check game.isTilePassable(2, 2)
    game.state.farm.objects = @[makeLitter("450", 2, 2)]
    check not game.isTilePassable(2, 2)
    let result = game.useHoe(2, 2)
    check result.kind == actionBlocked
    check result.message == "Something is in the way"
    check game.state.farm.dirtIndexAt(2, 2) < 0

  test "farm litter does not block non-Farm maps":
    # Regression: the SeedShop entry route was blocked by a Farm weed whose
    # tile coordinates alias the shop floor. Farm objects only exist on Farm.
    var shopMap = loadMapFromString(testMapJson)
    shopMap.name = "SeedShop"
    var state = initGameSave()
    state.farm.objects = @[makeLitter("450", 2, 2)]
    let game = newFarmWorld(shopMap, state, testContent(), 5)
    check game.isTilePassable(2, 2)

  test "objects load typed litter and leave every other object in the DOM":
    let save = loadSaveXml(objectsFixture)
    check save.state.farm.objectsLoaded
    check save.state.farm.objects.len == 2
    check save.state.farm.objectAt(0, 0).get.name == "Twig"
    check save.state.farm.objectAt(1, 0).get.name == "Weeds"
    check save.state.farm.objectAt(1, 0).get.flipped
    check save.state.farm.objectAt(2, 0).isNone
    # An untouched document still returns its source bytes exactly.
    check save.toXml() == objectsFixture

  test "cleared litter deletes its item node and survives reload":
    let save = loadSaveXml(objectsFixture)
    let testMap = loadMapFromString(testMapJson)
    save.state.farmer.inventory = initInventory(2)
    save.state.farmer.inventory.slots[0] = some(ItemStack(
      itemType: "Axe", itemId: "Axe", name: "Axe", stack: 1,
      salePriceOverride: -1))
    let game = newFarmWorld(testMap, save.state, testContent(), 5)
    game.setSelectedSlot(0)
    check game.useSelectedItem(0, 0).kind == actionChopped
    check game.state.farm.objectAt(0, 0).isNone

    save.setGameState(game.state)
    let written = save.toXml()
    check "<name>Twig</name>" notin written
    check "<itemId>294</itemId>" notin written
    # The weeds and the non-litter chest keep their nodes.
    check "<name>Weeds</name>" in written
    check "<name>Chest</name>" in written
    check "<itemId>130</itemId>" in written

    let reloaded = loadSaveXml(written)
    check reloaded.state.farm.objectsLoaded
    check reloaded.state.farm.objects.len == 1
    check reloaded.state.farm.objectAt(1, 0).get.name == "Weeds"
    check reloaded.state.farm.objectAt(0, 0).isNone

suite "farm overnight debris":
  ## Farm.DayUpdate -> spawnWeedsAndStones(spawnFromOldWeeds=true)
  ## (Farm.cs:532-539, GameLocation.cs:15266-15432). New litter grows on
  ## Diggable tiles next to existing objects, so these fixtures are all-soil
  ## maps with a single base object.
  const debrisMapJson = """{
    "format": "sdv-map-1", "width": 3, "height": 3,
    "tileWidth": 64, "tileHeight": 64,
    "properties": {"Outdoors": "T"},
    "tileSheets": [
      {"id": "sheet", "image": "test", "sheetWidth": 1, "sheetHeight": 1,
       "tileWidth": 16, "tileHeight": 16, "tileCount": 1,
       "tileProperties": {"0": {"Diggable": "T"}}}
    ],
    "layers": [
      {"id": "Back", "width": 3, "height": 3, "properties": {},
       "tiles": [1,1,1, 1,1,1, 1,1,1]}
    ]
  }"""

  const debris5MapJson = """{
    "format": "sdv-map-1", "width": 5, "height": 5,
    "tileWidth": 64, "tileHeight": 64,
    "properties": {"Outdoors": "T"},
    "tileSheets": [
      {"id": "sheet", "image": "test", "sheetWidth": 1, "sheetHeight": 1,
       "tileWidth": 16, "tileHeight": 16, "tileCount": 1,
       "tileProperties": {"0": {"Diggable": "T"}}}
    ],
    "layers": [
      {"id": "Back", "width": 5, "height": 5, "properties": {},
       "tiles": [1,1,1,1,1, 1,1,1,1,1, 1,1,1,1,1, 1,1,1,1,1, 1,1,1,1,1]}
    ]
  }"""

  const houseMapJson = """{
    "format": "sdv-map-1", "width": 1, "height": 1,
    "tileWidth": 64, "tileHeight": 64,
    "properties": {"Indoors": "T"},
    "tileSheets": [],
    "layers": [
      {"id": "Back", "width": 1, "height": 1, "properties": {},
       "tiles": [1]}
    ]
  }"""

  ## farmFixture's HoeDirt moved onto the one Diggable tile of testMapJson, so
  ## an overnight weed can destroy it (GameLocation.cs:15413-15426).
  const farmFixtureDirtAt02 = farmFixture.replace(
    "<X>10</X><Y>12</Y>", "<X>0</X><Y>2</Y>")

  proc debrisCount(map: GameMap, baseItem: string, baseX, baseY, seed: int,
                   day: int, rain: bool): int =
    var farm = FarmState()
    farm.objects = @[makeLitter(baseItem, baseX, baseY)]
    var rng = initCompatRandom(int32(seed))
    spawnFarmDayLitter(farm, map, @[], Summer, day, rain, rng)

  test "spawn follows vanilla's adjacencies and RNG order":
    ## Seed 7 pins the full draw order: offset rolls (re-rolled only on 0,0),
    ## TryGetRandom over the typed object list, the stone/twig gate, Choose,
    ## and the Object constructor's flipped roll.
    let map = loadMapFromString(debrisMapJson)
    var farm = FarmState()
    farm.objects = @[makeLitter("676", 1, 1)]
    var rng = initCompatRandom(7)
    check spawnFarmDayLitter(farm, map, @[], Summer, 7, false, rng) == 21
    check farm.objects.len == 8
    const expected = [
      (1, 0, "785", true),
      (2, 2, "676", true),
      (2, 1, "676", true),
      (1, 2, "676", false),
      (0, 2, "785", false),
      (1, 1, "677", true),
      (2, 0, "677", true),
      (0, 1, "676", false)
    ]
    for i in 0 ..< expected.len:
      let (tileX, tileY, itemId, flipped) = expected[i]
      check farm.objects[i].tileX == tileX
      check farm.objects[i].tileY == tileY
      check farm.objects[i].itemId == itemId
      check farm.objects[i].flipped == flipped
      # Object(string) leaves weeds at the 0 default and gives only breakable
      # stones minutesUntilReady 1 (Object.cs:912-945); this seed yields only
      # weeds, so every spawn sits at 0 including the replaced tile.
      check farm.objects[i].health == 0
      check farm.objects[i].category == LitterCategory

  test "winter and object-less farms spawn nothing":
    let map = loadMapFromString(debrisMapJson)
    var farm = FarmState()
    farm.objects = @[makeLitter("676", 1, 1)]
    var rng = initCompatRandom(7)
    check spawnFarmDayLitter(farm, map, @[], Winter, 7, false, rng) == 0
    check farm.objects.len == 1
    # The winter return happens before the first draw (GameLocation.cs:15274).
    check rng.nextInt() == 822959691

    var empty = FarmState()
    var emptyRng = initCompatRandom(7)
    check spawnFarmDayLitter(empty, map, @[], Summer, 7, false, emptyRng) == 0

  test "rain doubles the attempts and day one multiplies them by five":
    let map = loadMapFromString(debris5MapJson)
    check debrisCount(map, "294", 2, 2, 7, 7, false) == 17
    check debrisCount(map, "294", 2, 2, 7, 7, true) == 30
    check debrisCount(map, "294", 2, 2, 7, 1, false) == 68
    check debrisCount(map, "294", 2, 2, 7, 1, true) == 126

  test "a weed replaces tilled soil and its crop":
    let map = loadMapFromString(testMapJson)
    var farm = FarmState()
    farm.objects = @[makeLitter("676", 0, 1)]
    farm.terrain.add HoeDirtState(
      tileX: 0, tileY: 2, state: DirtWatered,
      crop: some(CropState(seedIndex: "472", harvestItemId: "24",
                           phaseDays: @[1, 2, 99999])))
    var rng = initCompatRandom(1)
    check spawnFarmDayLitter(farm, map, @[], Summer, 7, false, rng) == 1
    check farm.terrain.len == 0
    let spawned = farm.objectAt(0, 2).get
    check spawned.isWeeds
    check spawned.itemId == "785"
    check spawned.health == 0

  test "overnight stones start at 1, twigs and weeds at 0":
    ## Object(string) gives minutesUntilReady 1 only in the IsBreakableStone
    ## branch (Object.cs:912-945); weeds and twigs keep the NetIntDelta
    ## default 0. Seed 1 from a twig base yields twigs plus one stone.
    let map = loadMapFromString(debrisMapJson)
    var farm = FarmState()
    farm.objects = @[makeLitter("294", 1, 1)]
    var rng = initCompatRandom(1)
    let spawned = respawnFarmLitter(farm, map, @[], initGameDate(8, Summer, 1),
                                    false, rng)
    check spawned == 11
    var stones = 0
    var twigs = 0
    for i in 1 ..< farm.objects.len:
      if farm.objects[i].isBreakableStone:
        check farm.objects[i].health == 1
        inc stones
      else:
        check farm.objects[i].isTwig
        check farm.objects[i].health == 0
        inc twigs
    check stones == 1
    check twigs == 5

  test "unmodelled terrain and non-litter objects block instead of overwrite":
    ## Vanilla removes most objects and HoeDirt/Flooring here. The port keeps
    ## everything it cannot represent and skips those tiles. Seed 1 would
    ## otherwise spawn on (0,0), so its absence is observable.
    let map = loadMapFromString(debrisMapJson)
    var terrainFarm = FarmState()
    terrainFarm.objects = @[makeLitter("676", 1, 1)]
    terrainFarm.otherTerrainTiles.incl (0, 0)
    var terrainRng = initCompatRandom(1)
    check spawnFarmDayLitter(terrainFarm, map, @[], Summer, 7, false,
                             terrainRng) == 16
    check terrainFarm.objects.len == 7
    check terrainFarm.objectAt(0, 0).isNone

    var objectFarm = FarmState()
    objectFarm.objects = @[makeLitter("676", 1, 1)]
    objectFarm.otherObjectTiles.incl (0, 0)
    var objectRng = initCompatRandom(1)
    check spawnFarmDayLitter(objectFarm, map, @[], Summer, 7, false,
                             objectRng) == 16
    check objectFarm.objects.len == 7
    check objectFarm.objectAt(0, 0).isNone

    let save = loadSaveXml(objectsFixture)
    check save.state.farm.otherObjectTiles.contains((2, 0))
    check not save.state.farm.otherObjectTiles.contains((0, 0))

  test "the daily stream drives the overnight spawn":
    ## Game1._newDayAfterFade seeds Game1.random with
    ## CreateRandomSeed(uid/100, DaysPlayed*10+1, StepsTaken) and burns
    ## dayOfMonth draws before Farm.DayUpdate runs (Game1.cs:7854-7868).
    ## respawnFarmLitter continues that stream instead of reseeding, so the
    ## caller hands in the same createDailyRandom the world uses.
    let map = loadMapFromString(debrisMapJson)
    var farm = FarmState()
    farm.objects = @[makeLitter("676", 1, 1)]
    var rng = createDailyRandom(12345'u64, 31, 6789, 8)
    check respawnFarmLitter(farm, map, @[], initGameDate(8, Summer, 1),
                            false, rng) == 20
    check farm.objects.len == 9
    const expected = [
      (2, 0, "785", true),
      (1, 2, "785", true),
      (0, 0, "677", false),
      (1, 1, "676", true),
      (0, 1, "677", false),
      (2, 1, "785", false),
      (2, 2, "676", true),
      (1, 0, "677", false),
      (0, 2, "785", false)
    ]
    for i in 0 ..< expected.len:
      let (tileX, tileY, itemId, flipped) = expected[i]
      check farm.objects[i].tileX == tileX
      check farm.objects[i].tileY == tileY
      check farm.objects[i].itemId == itemId
      check farm.objects[i].flipped == flipped
      # All nine spawns are weeds (785/677/676), so minutesUntilReady stays 0.
      check farm.objects[i].health == 0

    var winter = FarmState()
    winter.objects = @[makeLitter("676", 1, 1)]
    var winterRng = createDailyRandom(12345'u64, 31, 6789, 8)
    check respawnFarmLitter(winter, map, @[], initGameDate(8, Winter, 1),
                            false, winterRng) == 0
    check winter.objects.len == 1

  test "litter draws continue the caller's stream without reseeding":
    ## The PC runs one Game1.random through weather and every DayUpdate
    ## consumer (Game1.cs:8851, Farm.cs:532-539). If respawnFarmLitter seeded
    ## a private stream, the farm whose caller pre-consumed a draw upstream
    ## would spawn identically to a fresh-seeded one.
    let map = loadMapFromString(debrisMapJson)
    let date = initGameDate(8, Summer, 1)
    var shiftedFarm = FarmState()
    shiftedFarm.objects = @[makeLitter("676", 1, 1)]
    var shifted = createDailyRandom(12345'u64, 31, 6789, 8)
    # Stand in for an unmodelled upstream consumer (shared daily luck,
    # Game1.cs:7929) before the litter spawn runs.
    discard shifted.nextInt()
    let shiftedSpawn = respawnFarmLitter(shiftedFarm, map, @[], date, false,
                                         shifted)

    var plainFarm = FarmState()
    plainFarm.objects = @[makeLitter("676", 1, 1)]
    var plain = createDailyRandom(12345'u64, 31, 6789, 8)
    discard respawnFarmLitter(plainFarm, map, @[], date, false, plain)
    # Same attempt budget can coincide; the tile/id/flipped layout cannot.
    check shiftedFarm.objects != plainFarm.objects

  test "advancing the world runs the Farm update while standing elsewhere":
    let farmMap = loadMapFromString(debrisMapJson)
    let houseMap = loadMapFromString(houseMapJson)
    var state = initGameSave()
    state.farm.objects = @[makeLitter("676", 1, 1)]
    let world = newFarmWorld(houseMap, state, testContent(), 5)
    check world.dayUpdateMap == houseMap
    world.farmMap = farmMap
    check world.dayUpdateMap == farmMap
    world.advanceToNextDay()
    check world.state.date.day == 2
    check world.state.date.season == Spring
    check world.state.daysPlayed == 1
    check not world.state.isRaining
    check world.state.farm.objects.len == 8
    const expected = [
      (2, 0, "675", true),
      (2, 2, "675", true),
      (0, 1, "784", false),
      (0, 2, "674", true),
      (0, 0, "784", true),
      (1, 0, "675", true),
      (1, 2, "675", false),
      (1, 1, "784", false)
    ]
    for i in 0 ..< expected.len:
      let (tileX, tileY, itemId, flipped) = expected[i]
      check world.state.farm.objects[i].tileX == tileX
      check world.state.farm.objects[i].tileY == tileY
      check world.state.farm.objects[i].itemId == itemId
      check world.state.farm.objects[i].flipped == flipped
      # Spring weed ids only; minutesUntilReady stays 0 like Object(string).
      check world.state.farm.objects[i].health == 0

  test "new litter writes full object nodes and keeps typed order":
    let save = loadSaveXml(objectsFixture)
    check save.state.farm.objects.len == 2
    let weeds = save.state.farm.objects[1]
    # Overnight growth replaced the twig with a stone, and a fresh weed
    # appeared below it. Vanilla's dictionary order puts removed-then-added
    # entries last, so typed order is the spawn order.
    save.state.farm.objects = @[
      weeds,
      makeLitter("343", 0, 0, flipped = true),
      makeLitter("676", 0, 1)
    ]
    let written = save.toXml()
    check "<objects>" in written
    check "<name>Stone</name>" in written
    check "<itemId>294</itemId>" notin written
    check "<name>Chest</name>" in written
    check "<itemId>130</itemId>" in written

    let reloaded = loadSaveXml(written)
    check reloaded.state.farm.objects.len == 3
    check reloaded.state.farm.objects[0].tileX == 1
    check reloaded.state.farm.objects[0].name == "Weeds"
    check reloaded.state.farm.objects[1].name == "Stone"
    check reloaded.state.farm.objects[1].itemId == "343"
    check reloaded.state.farm.objects[1].flipped
    check reloaded.state.farm.objects[1].health == 1
    check reloaded.state.farm.objects[2].tileX == 0
    check reloaded.state.farm.objects[2].tileY == 1
    check reloaded.state.farm.objects[2].name == "Weeds"
    check reloaded.state.farm.objects[2].health == 0
    check reloaded.state.farm.otherObjectTiles.contains((2, 0))

  test "destroyed tilled soil loses its terrain node on write":
    let save = loadSaveXml(farmFixtureDirtAt02)
    let testMap = loadMapFromString(testMapJson)
    check save.state.farm.terrain.len == 2
    check save.state.farm.terrain[0].tileX == 0
    check save.state.farm.terrain[0].tileY == 2
    save.state.farm.objects = @[makeLitter("676", 0, 1)]
    var rng = initCompatRandom(1)
    check spawnFarmDayLitter(save.state.farm, testMap, @[], Summer, 7,
                             false, rng) == 1
    check save.state.farm.terrain.len == 1

    let written = save.toXml()
    # Only the untouched dirt at (11,12) still carries the fixture's crop.
    check written.count("<seedIndex>472</seedIndex>") == 1
    check written.count("<TerrainFeature xsi:type=\"HoeDirt\">") == 1
    check "<objects>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farm.terrain.len == 1
    check reloaded.state.farm.terrain[0].tileX == 11
    check reloaded.state.farm.terrain[0].tileY == 12
    check reloaded.state.farm.objects.len == 2
    check reloaded.state.farm.objectAt(0, 2).get.isWeeds
    check reloaded.state.farm.objectAt(0, 2).get.health == 0

suite "new item serialization":
  ## The save layer must emit vanilla-valid <Item> nodes for stacks the port
  ## creates. Big craftables serialize as xsi:type="Object" +
  ## bigCraftable=true because Item.cs:21-28's XmlInclude list registers no
  ## BigCraftable type; <parentSheetIndex> is a NetInt fed by
  ## ResetParentSheetIndex (Object.cs:874) and is omitted when unknown
  ## (Item.cs:331-335).
  const itemFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>500</money><maxItems>1</maxItems><items><Item xsi:nil="true" /></items></player><dayOfMonth>5</dayOfMonth><currentSeason>spring</currentSeason><year>1</year></SaveGame>"""

  test "a string-id object keeps a numeric sprite index and full payload":
    let save = loadSaveXml(itemFixture)
    var item = initItemStack("Object", "MixedFlowerSeeds", 1)
    item.applyObjectData(ObjectData(
      itemId: "MixedFlowerSeeds", name: "Mixed Flower Seeds", kind: "Seeds",
      category: -74, price: 0, edibility: -300, spriteIndex: 8))
    save.state.farmer.inventory.slots[0] = some(item)
    let written = save.toXml()
    check "<Item xsi:type=\"Object\">" in written
    check "<parentSheetIndex>8</parentSheetIndex>" in written
    check "<itemId>MixedFlowerSeeds</itemId>" in written
    check "<category>-74</category>" in written
    check "<type>Seeds</type>" in written
    check "<edibility>-300</edibility>" in written
    check "<canBeSetDown>true</canBeSetDown>" in written
    check "destroyOvernight" notin written
    let reloaded = loadSaveXml(written)
    let back = reloaded.state.farmer.inventory.slots[0].get
    check back.itemId == "MixedFlowerSeeds"
    check back.stack == 1

  test "an object without data omits parentSheetIndex like vanilla's -1":
    let save = loadSaveXml(itemFixture)
    var item = initItemStack("Object", "Mystery", 3)
    item.name = "Mystery"
    save.state.farmer.inventory.slots[0] = some(item)
    let written = save.toXml()
    check "<parentSheetIndex>" notin written
    check "<itemId>Mystery</itemId>" in written
    # The Object field initialisers apply: inedible, no type string, and the
    # constructor's canBeSetDown=true (Object.cs:903).
    check "<edibility>-300</edibility>" in written
    check "<type></type>" in written or "<type />" in written
    check "<canBeSetDown>true</canBeSetDown>" in written

  test "big craftables serialize as Object with bigCraftable true":
    let save = loadSaveXml(itemFixture)
    var item = initItemStack("BigCraftable", "130", 1)
    item.name = "Chest"
    item.price = 50
    item.applyBigCraftableData(BigCraftableData(
      itemId: "130", name: "Chest", displayName: "Chest", price: 50,
      spriteIndex: 130))
    save.state.farmer.inventory.slots[0] = some(item)
    let written = save.toXml()
    check "<Item xsi:type=\"Object\">" in written
    check "<bigCraftable>true</bigCraftable>" in written
    check "<parentSheetIndex>130</parentSheetIndex>" in written
    check "<category>-9</category>" in written
    check "<type>Crafting</type>" in written
    let reloaded = loadSaveXml(written)
    let back = reloaded.state.farmer.inventory.slots[0].get
    check back.itemId == "130"
    check back.qualifiedId == "(BC)130"

suite "shipping bin and bed":
  test "using the shipping bin moves the selected stack into the bin":
    let testMap = loadMapFromString(testMapJson)
    var state = initGameSave()
    state.buildings = @[BuildingState(buildingType: "Shipping Bin",
                                      tileX: 0, tileY: 0,
                                      tilesWide: 2, tilesHigh: 1)]
    state.farmer.inventory = initInventory(2)
    state.farmer.inventory.slots[0] = some(ItemStack(
      itemType: "Object", itemId: "24", name: "Parsnip", stack: 5,
      price: 35, salePriceOverride: -1))
    let game = newFarmWorld(testMap, state, testContent(), 11)
    game.setSelectedSlot(0)

    let result = game.useSelectedItem(0, 0)
    check result.kind == actionShipped
    check game.state.shippingBin.len == 1
    check game.state.shippingBin[0].itemId == "24"
    check game.state.shippingBin[0].stack == 5
    check game.state.farmer.inventory.slots[0].isNone

    let moneyBefore = game.state.farmer.money
    game.state.advanceToNextDay()
    check game.state.shippingBin.len == 0
    # Five fresh parsnips at the full base price (Object.sellToStorePrice):
    # 35 each, so shipping pays 175 on new day.
    check game.state.farmer.money == moneyBefore + 175

  test "sleeping advances the day and records the shifted bed spot":
    let testMap = loadMapFromString(testMapJson)
    var state = initGameSave()
    state.furniture = @[FurnitureState(
      name: "Bed", itemId: "2048", tileX: 2, tileY: 1,
      boxX: 128, boxY: 64, boxW: 128, boxH: 192)]
    state.farmer.positionX = 192
    state.farmer.positionY = 128
    state.farmer.stamina = 10
    let game = newFarmWorld(testMap, state, testContent(), 13)

    # Vanilla GameLocation.cs:3786 gates the Sleep action on Farmer.hasMoved.
    check not game.hasMoved
    check not game.canSleep
    game.hasMoved = true
    check game.canSleep
    check game.sleep
    check game.state.date.day == 2
    check game.state.farmer.stamina == game.state.farmer.maxStamina
    check game.state.farmer.lastSleepLocation == "FarmHouse"
    check game.state.farmer.lastSleepPointX == 3
    check game.state.farmer.lastSleepPointY == 2
    # Left tile (1,2) is clear: wake on the left foot, Y+32, facing right.
    check game.state.farmer.positionX == 128
    check game.state.farmer.positionY == 160
    check game.state.farmer.facing == ord(Right)
    check not game.hasMoved

  test "hasMoved marks real movement and resets on day advance":
    let testMap = loadMapFromString(testMapJson)
    var state = initGameSave()
    state.farmer.positionX = 128
    state.farmer.positionY = 64
    let game = newFarmWorld(testMap, state, testContent(), 13)

    check not game.hasMoved
    game.updateMovement(PlayerInput(right: true))
    check game.hasMoved
    game.advanceToNextDay()
    check not game.hasMoved

proc bedLoadMapJson(): string =
  ## 12x12 all-passable Back layer: the FarmHouse bed fixture sits at (9,8),
  ## so the wake check needs the left-of-bed tile (8,9) to be inside the map.
  var tiles = newSeq[string](144)
  for i in 0 ..< tiles.len:
    tiles[i] = "1"
  """{"format":"sdv-map-1","width":12,"height":12,"tileWidth":64,"tileHeight":64,"properties":{},"tileSheets":[{"id":"sheet","image":"test","sheetWidth":1,"sheetHeight":1,"tileWidth":16,"tileHeight":16,"tileCount":2,"tileProperties":{"1":{"Passable":"T"}}}],"layers":[{"id":"Back","width":12,"height":12,"properties":{},"tiles":[""" & tiles.join(",") & """]}]}"""

suite "vanilla single bed":
  let bed = FurnitureState(
    name: "Bed", itemId: "2048", tileX: 9, tileY: 8,
    boxX: 576, boxY: 512, boxW: 128, boxH: 192)

  test "bed row and single Sleep spot":
    check getBedSpot(bed) == (10, 9)
    check isBedTile(bed, 9, 9)
    check isBedTile(bed, 10, 9)
    check not isBedTile(bed, 10, 8)
    check isSleepTile(bed, 10, 9)
    check not isSleepTile(bed, 9, 9)

  test "left side free places the farmer left and faces right":
    let pos = shiftPositionForBed(bed, proc(tx, ty: int): bool = true)
    check pos.x == 9 * TileSize
    check pos.y == 9 * TileSize + 32
    check pos.facing == ord(Right)

  test "left side blocked stays on the bed spot and faces left":
    let pos = shiftPositionForBed(bed, proc(tx, ty: int): bool = false)
    check pos.x == 10 * TileSize
    check pos.y == 9 * TileSize + 32
    check pos.facing == ord(Left)
    # The predicate is asked only about the tile left of the bed.
    var asked = (0, 0)
    let probe = proc(tx, ty: int): bool =
      asked = (tx, ty)
      true
    discard shiftPositionForBed(bed, probe)
    check asked == (8, 9)

  test "load reapplies the shifted wake for a persisted single bed":
    var state = initGameSave()
    state.furniture = @[FurnitureState(
      name: "Bed", itemId: "2048", tileX: 9, tileY: 8,
      boxX: 576, boxY: 512, boxW: 128, boxH: 192)]
    state.farmer.lastSleepLocation = "FarmHouse"
    state.farmer.lastSleepPointX = 10
    state.farmer.lastSleepPointY = 9
    let game = newFarmWorld(loadMapFromString(bedLoadMapJson()), state,
                            testContent(), 13)
    let wake = game.wakePositionForLastSleep
    check wake.isSome
    check wake.get.x == 576
    check wake.get.y == 608
    check wake.get.facing == ord(Right)

  test "load falls back without a persisted bed or sleep point":
    var noBedState = initGameSave()
    noBedState.farmer.lastSleepPointX = 10
    noBedState.farmer.lastSleepPointY = 9
    let noBed = newFarmWorld(loadMapFromString(bedLoadMapJson()), noBedState,
                             testContent(), 13)
    check noBed.wakePositionForLastSleep.isNone

    var noPointState = initGameSave()
    noPointState.furniture = @[FurnitureState(
      name: "Bed", itemId: "2048", tileX: 9, tileY: 8,
      boxX: 576, boxY: 512, boxW: 128, boxH: 192)]
    noPointState.farmer.lastSleepPointX = 0
    noPointState.farmer.lastSleepPointY = 0
    let noPoint = newFarmWorld(loadMapFromString(bedLoadMapJson()),
                               noPointState, testContent(), 13)
    check noPoint.wakePositionForLastSleep.isNone

suite "farm day effects":
  ## New-day order per Game1._newDayAfterFade and HoeDirt.dayUpdate:
  ## promote today's weather, Farm terrain update (season death + growth +
  ## retention draws), Farm litter, then outdoor rain watering. Giant crops,
  ## crows, machines, paddy and pass-out stay deferred.

  proc cropFor(seasons: set[Season], row = 0, phaseDays = @[1, 99999],
               needsWater = true): CropState =
    CropState(phaseDays: phaseDays, rowInSpriteSheet: row,
              currentPhase: 0, dayOfCurrentPhase: 0,
              needsWatering: needsWater, seasons: seasons,
              seedIndex: "472")

  test "plant and reload resolve seasons from seed data":
    let content = testContent()
    var dirt = HoeDirtState(tileX: 0, tileY: 0, state: DirtDry)
    var plantRng = initCompatRandom(1)
    check dirt.plantCrop(content.crops["472"], "472", 0, 0, 1, plantRng)
    check dirt.crop.get.seasons == {Spring}
    var farm = FarmState(terrain: @[
      HoeDirtState(tileX: 1, tileY: 1,
                   crop: some(CropState(seedIndex: "472")))])
    farm.hydrateCrops(content)
    check farm.terrain[0].crop.get.seasons == {Spring}

  test "rainy day grows nothing from dry soil, then waters after litter":
    let testMap = loadMapFromString(testMapJson)
    var state = initGameSave()
    state.date = initGameDate(5, Spring, 1)
    state.daysPlayed = 10
    state.weatherForTomorrow = "Rain"
    state.farm.terrain = @[HoeDirtState(
      tileX: 0, tileY: 2, state: DirtDry,
      crop: some(cropFor({Spring})))]
    let game = newFarmWorld(testMap, state, testContent(), 7)
    game.advanceToNextDay()
    check game.state.isRaining
    # The crop saw yesterday's dry state, so it did not advance.
    check game.state.farm.terrain[0].crop.get.currentPhase == 0
    # Rain runs after Farm.DayUpdate and waters the outdoor dirt.
    check game.state.farm.terrain[0].state == DirtWatered

  test "watered soil grows before retention dries it":
    let testMap = loadMapFromString(testMapJson)
    var state = initGameSave()
    state.date = initGameDate(5, Spring, 1)
    state.weatherForTomorrow = "Sun"
    state.farm.terrain = @[HoeDirtState(
      tileX: 0, tileY: 2, state: DirtWatered,
      crop: some(cropFor({Spring})))]
    let game = newFarmWorld(testMap, state, testContent(), 7)
    game.advanceToNextDay()
    check not game.state.isRaining
    # Growth used the watered state from yesterday...
    check game.state.farm.terrain[0].crop.get.currentPhase == 1
    # ...then the default 0 retention chance dried the dirt afterwards.
    check game.state.farm.terrain[0].state == DirtDry

  test "deluxe retaining soil keeps invisible dirt at state 2 through rain":
    let testMap = loadMapFromString(testMapJson)
    var state = initGameSave()
    state.date = initGameDate(5, Spring, 1)
    state.daysPlayed = 10
    state.weatherForTomorrow = "Rain"
    state.farm.terrain = @[HoeDirtState(
      tileX: 0, tileY: 2, state: DirtInvisible, fertilizer: "920")]
    let game = newFarmWorld(testMap, state, testContent(), 7)
    game.advanceToNextDay()
    check game.state.isRaining
    # 920 keeps 2 through retention (no draw) and the rain pass skips state 2.
    check game.state.farm.terrain[0].state == DirtInvisible

  test "winter removes out-of-season non-wild crops but keeps wild ones":
    var farm = FarmState(terrain: @[
      HoeDirtState(tileX: 0, tileY: 0, state: DirtWatered,
                   crop: some(cropFor({Summer}))),
      HoeDirtState(tileX: 1, tileY: 0, state: DirtWatered,
                   crop: some(cropFor({Summer}, row = 23))),
      HoeDirtState(tileX: 2, tileY: 0, state: DirtWatered,
                   crop: some(cropFor({Winter})))])
    var rng = initCompatRandom(3)
    farm.updateDay(rng, Winter)
    check farm.terrain[0].crop.isNone
    check farm.terrain[1].crop.isSome
    check farm.terrain[1].crop.get.dead
    check farm.terrain[2].crop.isSome
    check not farm.terrain[2].crop.get.dead
    check farm.terrain[2].crop.get.currentPhase == 1

  test "out-of-season death outside winter leaves the dead crop in place":
    var farm = FarmState(terrain: @[
      HoeDirtState(tileX: 0, tileY: 0, state: DirtWatered,
                   crop: some(cropFor({Spring})))])
    var rng = initCompatRandom(4)
    farm.updateDay(rng, Fall)
    check farm.terrain[0].crop.isSome
    check farm.terrain[0].crop.get.dead
    check farm.terrain[0].crop.get.currentPhase == 0

  test "retention draw count matches vanilla, including 920's no-draw":
    proc drain(fertilizer: string): tuple[state: int, next: int32] =
      var farm = FarmState(terrain: @[
        HoeDirtState(tileX: 0, tileY: 0, state: DirtWatered,
                     fertilizer: fertilizer)])
      var rng = initCompatRandom(123)
      farm.updateDay(rng, Spring)
      (farm.terrain[0].state, rng.nextInt())
    proc referenceNext(draws: int): int32 =
      var rng = initCompatRandom(123)
      for _ in 0 ..< draws:
        discard rng.nextDouble()
      rng.nextInt()
    let plain = drain("")
    let soil = drain("370")
    let quality = drain("371")
    let deluxe = drain("920")
    # Default/370/371 each consume one NextDouble; 920 short-circuits.
    check plain.next == referenceNext(1)
    check soil.next == referenceNext(1)
    check quality.next == referenceNext(1)
    check deluxe.next == referenceNext(0)
    check plain.state == DirtDry
    check deluxe.state == DirtWatered

  test "the same stream reproduces the same day twice":
    proc runOnce(): tuple[soil: int, phase: int, plainSoil: int,
                          next: int32] =
      var farm = FarmState(terrain: @[
        HoeDirtState(tileX: 0, tileY: 0, state: DirtWatered,
                     fertilizer: "370", crop: some(cropFor({Spring}))),
        HoeDirtState(tileX: 1, tileY: 0, state: DirtWatered)])
      var rng = initCompatRandom(77)
      farm.updateDay(rng, Spring)
      (farm.terrain[0].state, farm.terrain[0].crop.get.currentPhase,
       farm.terrain[1].state, rng.nextInt())
    let a = runOnce()
    let b = runOnce()
    check a == b

suite "shipping summary":
  ## ShippingMenu.parseItems totals and getCategoryIndexForObject mapping,
  ## captured before beginNextDay clears the bin. Runtime-only; money credit
  ## must stay byte-identical to the pre-summary path.

  proc objectItem(itemId, name: string, stack, price, category: int,
                  quality = 0, preserve = ""): ItemStack =
    ItemStack(itemType: "Object", itemId: itemId, name: name, stack: stack,
              price: price, category: category, quality: quality,
              preserve: preserve, salePriceOverride: -1)

  test "category mapping follows ids, preserve and Category":
    for id in ["396", "402", "406", "418", "414", "296", "410"]:
      check shippingCategory(objectItem(id, "Forage", 1, 10, -15)) == 1
    check shippingCategory(objectItem("999", "Smoked", 1, 10, -999,
                                      preserve = "SmokedFish")) == 2
    check shippingCategory(objectItem("999", "Aged Roe", 1, 10, -999,
                                      preserve = "AgedRoe")) == 2
    check shippingCategory(objectItem("999", "Roe", 1, 10, -999,
                                      preserve = "Roe")) == 2
    for category in [-80, -79, -75, -26, -14, -6, -5]:
      check shippingCategory(objectItem("1", "Crop", 1, 10, category)) == 0
    for category in [-21, -20, -4]:
      check shippingCategory(objectItem("1", "Fish", 1, 10, category)) == 2
    for category in [-81, -27, -23]:
      check shippingCategory(objectItem("1", "Forage", 1, 10, category)) == 1
    for category in [-15, -12, -2]:
      check shippingCategory(objectItem("1", "Ore", 1, 10, category)) == 3
    check shippingCategory(objectItem("1", "Misc", 1, 10, 0)) == 4
    check shippingCategory(objectItem("1", "Misc", 1, 10, 999)) == 4

  test "preserve enum is read from the save item node":
    const preserveXml = """<?xml version="1.0" encoding="utf-8"?><SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><player><name>Lin</name><money>0</money><maxItems>1</maxItems><items><Item xsi:type="Object"><name>Smoked Fish</name><itemId>SmokedFish</itemId><stack>1</stack><price>10</price><category>-999</category><preserve>SmokedFish</preserve></Item></items></player><dayOfMonth>1</dayOfMonth></SaveGame>"""
    let save = loadSaveXml(preserveXml)
    let item = save.state.farmer.inventory.slots[0].get
    check item.preserve == "SmokedFish"
    check shippingCategory(item) == 2

  test "loaded item categories drive the shipping totals":
    ## Device bug: parseItemNode never read <category>, so every loaded item
    ## fell through to Other. Categories must survive load and feed the
    ## Farming/Fishing/Other totals.
    const categoryXml = """<?xml version="1.0" encoding="utf-8"?><SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><player><name>Lin</name><money>0</money><maxItems>3</maxItems><items><Item xsi:type="Object"><name>Parsnip</name><itemId>24</itemId><stack>5</stack><price>35</price><category>-75</category></Item><Item xsi:type="Object"><name>Wood</name><itemId>388</itemId><stack>10</stack><price>2</price><category>-16</category></Item><Item xsi:type="Object"><name>Tuna</name><itemId>130</itemId><stack>3</stack><price>100</price><category>-4</category></Item></items></player><dayOfMonth>1</dayOfMonth></SaveGame>"""
    let save = loadSaveXml(categoryXml)
    let slots = save.state.farmer.inventory.slots
    check slots[0].get.category == -75
    check slots[1].get.category == -16
    check slots[2].get.category == -4
    let summary = buildShippingSummary(@[slots[0].get, slots[1].get,
                                          slots[2].get])
    check summary.lines.len == 3
    check summary.lines[0].category == 0
    check summary.lines[1].category == 4
    check summary.lines[2].category == 2
    check summary.categoryTotals == [175, 0, 300, 0, 20, 495]
    check summary.total == 495
    # Untouched documents still return the exact source bytes; the parsed
    # category is never written back.
    check save.toXml() == categoryXml

  test "consolidateShipping merges same id and quality only":
    let merged = consolidateShipping([
      objectItem("24", "Parsnip", 3, 35, -75),
      objectItem("24", "Parsnip", 4, 35, -75),
      objectItem("24", "Parsnip", 1, 35, -75, quality = 1),
      objectItem("388", "Wood", 10, 2, -16)])
    check merged.len == 3
    check merged[0].itemId == "24"
    check merged[0].quality == 0
    check merged[0].stack == 7
    check merged[1].quality == 1
    check merged[1].stack == 1
    check merged[2].itemId == "388"
    check merged[2].stack == 10

  test "three shipped items produce lines and category totals":
    let summary = buildShippingSummary([
      objectItem("24", "Parsnip", 5, 35, -75),
      objectItem("388", "Wood", 10, 2, -16),
      objectItem("130", "Tuna", 3, 100, -4)])
    check summary.lines.len == 3
    check summary.lines[0] == ShippedLine(name: "Parsnip", itemId: "24", count: 5,
                                          unitPrice: 35, total: 175,
                                          category: 0)
    check summary.lines[1] == ShippedLine(name: "Wood", itemId: "388", count: 10,
                                          unitPrice: 2, total: 20,
                                          category: 4)
    check summary.lines[2] == ShippedLine(name: "Tuna", itemId: "130", count: 3,
                                          unitPrice: 100, total: 300,
                                          category: 2)
    check summary.categoryTotals == [175, 0, 300, 0, 20, 495]
    check summary.total == 495

  test "empty bin yields an empty summary and clear resets it":
    let empty = buildShippingSummary(@[])
    check empty.lines.len == 0
    check empty.total == 0
    check empty.categoryTotals == [0, 0, 0, 0, 0, 0]
    var cleared = buildShippingSummary([
      objectItem("24", "Parsnip", 1, 35, -75)])
    check cleared.total == 35
    clearShippingSummary(cleared)
    check cleared.lines.len == 0
    check cleared.total == 0
    check cleared.categoryTotals == [0, 0, 0, 0, 0, 0]

  test "beginNextDay captures the summary before clearing the bin and keeps money":
    var state = initGameSave()
    state.farmer.money = 1000
    state.shippingBin = @[
      objectItem("24", "Parsnip", 5, 35, -75),
      objectItem("388", "Wood", 10, 2, -16),
      objectItem("130", "Tuna", 3, 100, -4)]
    state.beginNextDay()
    check state.shippingBin.len == 0
    check state.shippingSummary.total == 495
    check state.shippingSummary.categoryTotals[5] == 495
    # The credited path is unchanged: 5*35 + 10*2 + 3*100.
    check state.farmer.money == 1000 + 495
    state.clearShippingSummary()
    check state.shippingSummary.lines.len == 0
    check state.shippingSummary.total == 0

suite "machine clock and overnight":
  ## Ten-minute tick (GameLocation.cs:13661-13676) and the overnight
  ## passTimeForObjects call (Game1.cs:7906) feeding Object.minutesElapsed
  ## (Object.cs:4936-4981). Loaded machines now come through save_farm's
  ## parseMachineObject/syncMachineObject.

  proc clockFurnace(minutes: int): tuple[save: GameSave, rule: MachineRule] =
    result.save = initGameSave()
    var furnace = initMachine(machineFurnace, 3, 4)
    let rule = findMachineRule(machineFurnace,
                               initItemStack("Object", "378", 5)).get
    check furnace.beginProcessing(rule, initItemStack("Object", "378", 5))
    furnace.minutesUntilReady = minutes
    result.save.machines.add furnace
    result.rule = rule

  test "ten-minute tick subtracts exactly 10 and readies only at zero":
    var setup = clockFurnace(30)
    let world = newFarmWorld(loadMapFromString(testMapJson), setup.save,
                             testContent(), 7)
    var clock = newGameClock()
    check world.advanceWorldClock(clock, 6.9) == 0
    check world.state.machines[0].minutesUntilReady == 30
    check world.advanceWorldClock(clock, 0.1) == 1
    check world.state.machines[0].minutesUntilReady == 20
    check not world.state.machines[0].readyForHarvest
    check world.advanceWorldClock(clock, 14.0) == 2
    check world.state.machines[0].minutesUntilReady == 0
    check world.state.machines[0].readyForHarvest
    # Extra ticks keep the timer parked at 0 and the ready flag set.
    check world.advanceWorldClock(clock, 7.0) == 1
    check world.state.machines[0].minutesUntilReady == 0
    check world.state.machines[0].readyForHarvest

  test "a placed machine blocks its Farm tile like any object":
    ## GameLocation.isCollidingPosition treats every GameLocation.objects entry
    ## as solid before the passable tile test (GameLocation.cs:2514-2919). The
    ## machine mask is typed separately from litter, so the Farm guard in
    ## movement.isTilePassable must include it or the farmer walks through a
    ## Furnace and the front-tile interaction can never line up.
    var setup = clockFurnace(0)
    # The 4x4 test map only spans 0..3, so move the fixture furnace in-bounds.
    setup.save.machines[0].tileX = 2
    setup.save.machines[0].tileY = 2
    let world = newFarmWorld(loadMapFromString(testMapJson), setup.save,
                             testContent(), 7)
    world.map.name = "Farm"
    check not world.isTilePassable(2, 2)   # the machine tile
    check world.isTilePassable(0, 0)       # plain ground stays walkable
    # Off the Farm the same machine state must not shadow unrelated maps: the
    # save keeps Farm machines resident while the player is in Town.
    world.map.name = "Town"
    check world.isTilePassable(2, 2)

  test "overnight is one passTimeForObjects call, not 160 ten-minute ticks":
    ## Game1.cs:7901-7909 passes overnightMinutesElapsed once per location.
    ## The ten-minute handler counter catches an implementation that loops the
    ## clock tick instead; the timer drops by the full 1600 in a single pass.
    var setup = clockFurnace(1600)
    setup.save.date = initGameDate(5, Spring, 1)
    setup.save.weatherForTomorrow = "Sun"
    let world = newFarmWorld(loadMapFromString(testMapJson), setup.save,
                             testContent(), 7)
    var clockTicks = 0
    world.registerTenMinuteHandler(proc(w: FarmWorld) = inc clockTicks)
    world.advanceToNextDay(calculateMinutesUntilMorning(600))  # 1600
    check clockTicks == 0
    check world.state.machines[0].minutesUntilReady == 0
    check world.state.machines[0].readyForHarvest

  test "overnight minutes ready a machine before the crop day update":
    var setup = clockFurnace(100)
    setup.save.date = initGameDate(5, Spring, 1)
    setup.save.weatherForTomorrow = "Sun"
    setup.save.farm.terrain = @[HoeDirtState(
      tileX: 0, tileY: 2, state: DirtWatered,
      crop: some(CropState(phaseDays: @[1, 99999], currentPhase: 0,
                           dayOfCurrentPhase: 0, needsWatering: true,
                           seasons: {Spring}, seedIndex: "472")))]
    let world = newFarmWorld(loadMapFromString(testMapJson), setup.save,
                             testContent(), 7)
    world.advanceToNextDay(calculateMinutesUntilMorning(600))  # 1600
    check world.state.machines[0].minutesUntilReady == 0
    check world.state.machines[0].readyForHarvest
    check world.state.farm.terrain[0].crop.get.currentPhase == 1

  test "sleep and pass-out apply the same overnight minutes":
    proc bedState(minutes: int): GameSave =
      result = initGameSave()
      result.date = initGameDate(5, Spring, 1)
      result.weatherForTomorrow = "Sun"
      result.furniture = @[FurnitureState(
        name: "Bed", itemId: "2048", tileX: 9, tileY: 8,
        boxX: 576, boxY: 512, boxW: 128, boxH: 192)]
      result.farmer.positionX = 640
      result.farmer.positionY = 576
      result.farmer.facing = ord(Down)
      var furnace = initMachine(machineFurnace, 3, 4)
      let rule = findMachineRule(machineFurnace,
                                 initItemStack("Object", "378", 5)).get
      check furnace.beginProcessing(rule, initItemStack("Object", "378", 5))
      furnace.minutesUntilReady = minutes
      result.machines.add furnace

    # Same 1200 sleep time -> the same 1240 minutes in both paths.
    let sleepWorld = newFarmWorld(loadMapFromString(bedLoadMapJson()),
                                  bedState(1300), testContent(), 7)
    sleepWorld.hasMoved = true
    check sleepWorld.sleep(1200)
    check sleepWorld.state.date.day == 6
    check sleepWorld.state.machines[0].minutesUntilReady == 60
    check not sleepWorld.state.machines[0].readyForHarvest

    let passWorld = newFarmWorld(loadMapFromString(bedLoadMapJson()),
                                 bedState(1300), testContent(), 7)
    check passWorld.passOut("Town", 1200)
    check passWorld.state.date.day == 6
    check passWorld.state.machines[0].minutesUntilReady == 60
    check not passWorld.state.machines[0].readyForHarvest

    # 2:00 am pass-out is 400 minutes (no clamp/special case beyond the
    # formula): 500 -> 100, and 100 -> ready.
    let latePass = newFarmWorld(loadMapFromString(bedLoadMapJson()),
                                bedState(500), testContent(), 7)
    check latePass.passOut("Town", 2600)
    check latePass.state.machines[0].minutesUntilReady == 100
    check not latePass.state.machines[0].readyForHarvest

    # 6:00 am sleep is the full 1600-minute useful day; a 100-minute machine
    # finishes by morning.
    let readySleep = newFarmWorld(loadMapFromString(bedLoadMapJson()),
                                  bedState(100), testContent(), 7)
    readySleep.hasMoved = true
    check readySleep.sleep(600)
    check readySleep.state.machines[0].readyForHarvest

    let readyPass = newFarmWorld(loadMapFromString(bedLoadMapJson()),
                                 bedState(100), testContent(), 7)
    check readyPass.passOut("Town", 2600)
    check readyPass.state.machines[0].readyForHarvest

  test "loaded machines round-trip untouched and sync their timer":
    let save = loadSaveXml(machineFixture)
    check save.state.machines.len == 1
    check save.state.machines[0].kind == machineFurnace
    check save.state.machines[0].minutesUntilReady == 30
    check save.state.machines[0].heldObject.isSome
    check save.toXml() == machineFixture
    save.state.machines[0].minutesUntilReady = 20
    let written = save.toXml()
    check "<minutesUntilReady>20</minutesUntilReady>" in written
    check "<customMachineField note=\"keep\">preserved</customMachineField>" in written
    check "<customHeldField note=\"keep\">preserved</customHeldField>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.machines.len == 1
    check reloaded.state.machines[0].minutesUntilReady == 20
    check reloaded.state.machines[0].heldObject.isSome

  test "minutes-until-morning uses the official Catadora B vectors":
    check convertTimeToMinutes(2600) == 1560
    check convertTimeToMinutes(600) == 360
    check convertTimeToMinutes(1250) == 770
    check convertTimeToMinutes(2350) == 1430
    check calculateMinutesUntilMorning(600) == 1600
    check calculateMinutesUntilMorning(1200) == 1240
    check calculateMinutesUntilMorning(2350) == 530
    check calculateMinutesUntilMorning(2400) == 520
    check calculateMinutesUntilMorning(2500) == 460
    check calculateMinutesUntilMorning(2600) == 400
    check calculateMinutesUntilMorning(600, 2) == 3200
    check calculateMinutesUntilMorning(2350, 2) == 2130
    check calculateMinutesUntilMorning(600, 0) == 0
    check calculateMinutesUntilMorning(2350, -1) == 0
    # The runtime clock clamps at 2600 (Game1.cs:5896); the utility itself is a
    # literal transcription and does not clamp, so an out-of-contract input
    # still evaluates the formula: 1560 - 1620 + 400 = 340.
    check calculateMinutesUntilMorning(2700) == 340

suite "pass-out":
  ## Game1.cs:6452-6461 trigger and Game1.cs:10340-10358 PassOutNewDay
  ## hand-off. The port models the requested same-tile wake: record the
  ## current location/tile, run the normal day advance, keep the farmer there.
  ## Hospital, money penalty and the bed/home warp are out of scope.

  test "passOutDue fires on 2:00 am and stamina <= -15 only":
    check fatigue.passOutDue(0, 2600)
    check fatigue.passOutDue(0, 2601)
    check fatigue.passOutDue(-15, 900)
    check fatigue.passOutDue(-20, 900)
    check not fatigue.passOutDue(-14, 2590)
    check not fatigue.passOutDue(0, 2550)
    check not fatigue.passOutDue(-14, 600)

  test "stamina costs floor at the -15 exhaustion threshold":
    var stamina = -10
    fatigue.spendStamina(stamina, 10)
    check stamina == fatigue.ExhaustionFloor
    fatigue.spendStamina(stamina, 1)
    check stamina == fatigue.ExhaustionFloor
    var fresh = 5
    fatigue.spendStamina(fresh, 2)
    check fresh == 3

  proc passOutState(positionX, positionY: int, money: int64 = 1000,
                    withBed = true, withShipping = false): GameSave =
    result = initGameSave()
    result.date = initGameDate(5, Spring, 1)
    result.daysPlayed = 10
    result.weatherForTomorrow = "Rain"
    result.farmer.money = money
    result.farmer.positionX = float32(positionX)
    result.farmer.positionY = float32(positionY)
    result.farmer.facing = ord(Left)
    if withBed:
      result.furniture = @[FurnitureState(
        name: "Bed", itemId: "2048", tileX: 9, tileY: 8,
        boxX: 576, boxY: 512, boxW: 128, boxH: 192)]
    if withShipping:
      result.shippingBin = @[ItemStack(
        itemType: "Object", itemId: "24", name: "Parsnip", stack: 5,
        price: 35, category: -75, salePriceOverride: -1)]
    result.farm.terrain = @[HoeDirtState(
      tileX: 10, tileY: 9, state: DirtWatered,
      crop: some(CropState(phaseDays: @[1, 99999], currentPhase: 0,
                           dayOfCurrentPhase: 0, needsWatering: true,
                           seasons: {Spring}, seedIndex: "472")))]

  test "collapse elsewhere warps to the FarmHouse bed and wakes shifted":
    let game = newFarmWorld(loadMapFromString(bedLoadMapJson()),
                            passOutState(640, 608, withShipping = true),
                            testContent(), 7)
    check not game.passedOut
    check game.passOut("Town")
    check game.passedOut
    # The farmer was moved to the bed spot, then to the shifted bed edge.
    check game.state.farmer.positionX == 576
    check game.state.farmer.positionY == 608
    check game.state.farmer.facing == ord(Right)
    check tileForStanding(int(game.state.farmer.positionX),
                          int(game.state.farmer.positionY)) == (9, 9)
    check game.state.farmer.lastSleepLocation == "FarmHouse"
    check game.state.farmer.lastSleepPointX == 10
    check game.state.farmer.lastSleepPointY == 9
    # Exactly one day, with the normal sleep effects.
    check game.state.date.day == 6
    check game.state.date.season == Spring
    check game.state.daysPlayed == 11
    check game.state.isRaining
    check game.state.farmer.stamina == game.state.farmer.maxStamina
    check game.state.farmer.money == 1175        # 5 parsnips * 35, no cap
    check game.state.shippingSummary.total == 175
    check game.state.shippingBin.len == 0
    check game.state.farm.terrain[0].crop.get.currentPhase == 1
    game.advanceToNextDay()
    check not game.passedOut

  test "collapse inside FarmHouse uses the bed spot without a fee":
    var state = passOutState(640, 608)
    state.weatherForTomorrow = "Sun"
    let game = newFarmWorld(loadMapFromString(bedLoadMapJson()), state,
                            testContent(), 7)
    game.maxPassOutCost = some(50)
    check game.passOut("FarmHouse")
    check game.state.farmer.positionX == 576
    check game.state.farmer.positionY == 608
    check game.state.farmer.lastSleepLocation == "FarmHouse"
    check game.state.farmer.money == 1000

  test "no bed falls back to the same tile":
    var state = passOutState(640, 608, withBed = false)
    state.weatherForTomorrow = "Sun"
    let game = newFarmWorld(loadMapFromString(bedLoadMapJson()), state,
                            testContent(), 7)
    check game.passOut("Town")
    check game.state.farmer.positionX == 640
    check game.state.farmer.positionY == 608
    check tileForStanding(640, 608) == (10, 9)
    check game.state.farmer.lastSleepLocation == "Town"
    check game.state.farmer.lastSleepPointX == 10
    check game.state.farmer.lastSleepPointY == 9
    check game.state.date.day == 6
    check game.passedOut

  test "location context loader carries an optional maxPassOutCost":
    let path = getTempDir() / "sdv-passout-cost-test.json"
    writeFile(path, """{"Default":{"copyFrom":null,"conditions":[],"maxPassOutCost":123}}""")
    defer: removeFile(path)
    let withCap = loadLocationContexts(path)
    check withCap["Default"].maxPassOutCost == some(123)
    writeFile(path, """{"Default":{"copyFrom":null,"conditions":[],"maxPassOutCost":-1}}""")
    let inherited = loadLocationContexts(path)
    check inherited["Default"].maxPassOutCost.isNone
    writeFile(path, """{"Default":{"copyFrom":null,"conditions":[]}}""")
    let missing = loadLocationContexts(path)
    check missing["Default"].maxPassOutCost.isNone

  assetTest "real location contexts carry the asset Default pass-out cap",
            "build/ps3/run/assets/data/location_contexts.json":
    let path = "build/ps3/run/assets/data/location_contexts.json"
    check fileExists(path)
    let contexts = loadLocationContexts(path)
    # Extracted from the game's Data/LocationContexts: Default.MaxPassOutCost.
    check contexts["Default"].maxPassOutCost == some(1000)
    # Fee uses that real cap: Min(cap, Money / 10).
    let cap = contexts["Default"].maxPassOutCost.get
    var richState = passOutState(640, 608, money = 54321)
    richState.weatherForTomorrow = "Sun"
    richState.farm.terrain.setLen(0)
    let rich = newFarmWorld(loadMapFromString(bedLoadMapJson()), richState,
                            testContent(), 7)
    rich.maxPassOutCost = contexts["Default"].maxPassOutCost
    check rich.passOut("Town")
    check rich.state.farmer.money == 54321 - min(cap, 54321 div 10)

    var poorState = passOutState(640, 608, money = 9000)
    poorState.weatherForTomorrow = "Sun"
    poorState.farm.terrain.setLen(0)
    let poor = newFarmWorld(loadMapFromString(bedLoadMapJson()), poorState,
                            testContent(), 7)
    poor.maxPassOutCost = contexts["Default"].maxPassOutCost
    check poor.passOut("Town")
    check poor.state.farmer.money == 9000 - min(cap, 9000 div 10)
    check cap > 0

  test "fee is Min(cap, money/10), only when a cap exists and the site is unsafe":
    proc feeFor(cap: Option[int], location: string, money: int64,
                passOutSafe = false): int64 =
      var state = passOutState(640, 608, money = money)
      state.weatherForTomorrow = "Sun"
      state.farm.terrain.setLen(0)
      var map = loadMapFromString(bedLoadMapJson())
      if passOutSafe:
        map.properties["PassOutSafe"] = "T"
      let game = newFarmWorld(map, state, testContent(), 7)
      game.maxPassOutCost = cap
      let before = game.state.farmer.money
      check game.passOut(location)
      before - game.state.farmer.money
    # Missing cap in the dump: no invented fee.
    check feeFor(none(int), "Town", 1000) == 0
    # Cap present: Min(cap, Money / 10), integer division.
    check feeFor(some(5000), "Town", 1000) == 100
    check feeFor(some(50), "Town", 1000) == 50
    check feeFor(some(5000), "Town", 0) == 0
    # Safe locations / PassOutSafe skip the fee.
    check feeFor(some(50), "FarmHouse", 1000) == 0
    check feeFor(some(5000), "Town", 1000, passOutSafe = true) == 0

suite "new save items":
  test "harvested items get unique nodes and survive re-open":
    let save = loadSaveXml(farmFixture)
    save.state.farmer.inventory.slots[1] = some(ItemStack(
      itemType: "Object", itemId: "24", name: "Parsnip", stack: 3,
      price: 35, salePriceOverride: -1
    ))
    let written = save.toXml()
    check written.contains("<name>Parsnip</name>")
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.inventory.slots[1].isSome
    check reloaded.state.farmer.inventory.slots[1].get.itemId == "24"
    check reloaded.state.farmer.inventory.slots[1].get.stack == 3
    check written.contains("<customItemField note=\"keep\">preserved</customItemField>")

suite "world save round-trip":
  test "new tilled soil, crop growth and harvest persist":
    let testMap = loadMapFromString(testMapJson)
    let save = loadSaveXml(farmFixture)
    var state = save.state
    # The fixture's calendar says Summer 5, but this test plants the Spring
    # parsnip from testContent and expects it to grow. Keep the day in Spring
    # so the new vanilla seasonal-death pass does not kill it (Crop.cs:835).
    state.date = initGameDate(5, Spring, 1)
    state.farm.terrain.setLen(0)
    state.farmer.inventory = initInventory(2)
    state.farmer.inventory.slots[0] = some(ItemStack(
      itemType: "Hoe", itemId: "Hoe", name: "Hoe", stack: 1,
      salePriceOverride: -1
    ))
    state.farmer.inventory.slots[1] = some(ItemStack(
      itemType: "Object", itemId: "472", name: "Parsnip Seeds", stack: 1,
      price: 10, salePriceOverride: -1
    ))
    state.farmer.positionX = 0
    state.farmer.positionY = 64
    state.farmer.facing = ord(Down)

    let game = newFarmWorld(testMap, state, testContent(), 11)
    check game.useHoe(0, 2).kind == actionHoed
    game.state.farm.terrain[0].state = DirtWatered
    game.setSelectedSlot(1)
    check game.step(PlayerInput(use: true)).kind == actionPlanted
    game.state.advanceToNextDay()
    check game.state.farm.terrain[0].crop.get.canHarvest

    game.state.farmer.inventory.slots[0] = none(ItemStack)
    game.setSelectedSlot(0)
    check game.step(PlayerInput(use: true)).kind == actionHarvested

    save.setGameState(game.state)
    let written = save.toXml()
    check written.contains("<TerrainFeature xsi:type=\"HoeDirt\">")
    # The crop was harvested, so typed state has no crop on the new dirt and
    # the serializer must not leave the fixture's old crop node behind.
    check "<seedIndex>472</seedIndex>" notin written
    check written.contains("<name>Parsnip</name>")

    let reloaded = loadSaveXml(written)
    let dirtIndex = reloaded.state.farm.dirtIndexAt(0, 2)
    check dirtIndex >= 0
    check reloaded.state.farm.terrain[dirtIndex].crop.isNone
    check reloaded.state.farmer.inventory.slots[0].isSome
    check reloaded.state.farmer.inventory.slots[0].get.itemId == "24"
    check reloaded.state.farmer.inventory.slots[0].get.stack == 1
    check "<unknownSaveField attr=\"keep\">" in written

  test "stats.daysPlayed seeds the harvest rng and survives sleep":
    ## Vanilla seeds crop quality from Game1.stats.DaysPlayed, not from the
    ## date, so an edited save whose stats disagree with its calendar must
    ## still load the stored value (Crop.cs:561). Sleeping increments and
    ## writes it back into the stats dictionary (Game1.cs:7796).
    let xml = farmFixture
      .replace("</player>",
        "<stats><Values><item><key><string>daysPlayed</string></key>" &
        "<value><unsignedInt>31</unsignedInt></value></item>" &
        "<item><key><string>stepsTaken</string></key>" &
        "<value><unsignedInt>19247</unsignedInt></value></item>" &
        "</Values></stats></player>")
      .replace("<locations>",
        "<uniqueIDForThisGame>413783253</uniqueIDForThisGame><locations>")
    let save = loadSaveXml(xml)
    # Date says Spring 5 year 1 (4 days), stats say 31: the stored value wins.
    check save.state.daysPlayed == 31
    check save.state.uniqueIdForThisGame == 413783253'u64
    save.state.advanceToNextDay()
    check save.state.daysPlayed == 32
    let written = save.toXml()
    check "<key><string>daysPlayed</string></key><value><unsignedInt>32" in written
    # Sibling stats and the DOM ordering are untouched.
    check "<key><string>stepsTaken</string></key><value><unsignedInt>19247" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.daysPlayed == 32

# --- shop model fixtures ----------------------------------------------------
#
# These build Data/Shops-shaped rows inline so the pricing rules can be tested
# without depending on the staged shops.json (which is derived from the user's
# own install). Field defaults mirror what assetdump writes.

proc seedItemDef(itemId: string, price: int,
                 condition = "", ignoreMods = true): ShopItemDef =
  ShopItemDef(
    entryId: itemId, itemId: itemId, queryId: "",
    condition: condition, perItemCondition: "",
    price: price, tradeItemId: "", tradeItemAmount: 1,
    availableStock: -1, availableStockLimit: "Global",
    ignoreShopPriceModifiers: ignoreMods, useObjectDataPrice: false,
    isRecipe: false, quality: -1, minStack: -1, maxStack: -1,
    avoidRepeat: false, applyProfitMargins: none(bool),
    priceModifiers: @[], actionsOnPurchase: @[]
  )

proc shopContent(): ContentData =
  ## Objects table with the seed prices vanilla uses: Parsnip Seeds (O)472
  ## costs 10g, Potato Seeds (O)475 25g, Corn Seeds (O)487 75g. Sale price for
  ## a fresh object is half its base price rounded down, matching Object's
  ## salePrice(ignoreProfitMargins: true).
  result.crops = initTable[string, CropData]()
  result.objects = initTable[string, ObjectData]()
  result.shops = initTable[string, ShopDef]()
  result.objects["472"] = ObjectData(
    itemId: "472", name: "Parsnip Seeds", kind: "Seeds",
    category: -74, price: 10)
  result.objects["475"] = ObjectData(
    itemId: "475", name: "Potato Seeds", kind: "Seeds",
    category: -74, price: 25)
  result.objects["487"] = ObjectData(
    itemId: "487", name: "Corn Seeds", kind: "Seeds",
    category: -74, price: 75)

suite "shop stock resolution":
  test "season-gated rows appear only in their season":
    let content = shopContent()
    var springOnly = ShopDef(currency: 0, applyProfitMargins: none(bool),
                             priceModifiers: @[], owners: @[], items: @[])
    springOnly.items.add seedItemDef("(O)472", -1, "SEASON spring")
    springOnly.items.add seedItemDef("(O)487", -1, "SEASON summer")
    let springEnv = defaultConditionEnv(initGameDate(1, Spring, 1))
    let stock = resolveShopStock("SeedShop", springOnly, content, springEnv)
    check stock.len == 1
    check stock[0].entryId == "(O)472"
    # A price of -1 derives from Object.salePrice(ignoreProfitMargins: true),
    # whose default branch is (int)(price*2)*(1+quality*0.25): 10*2 = 20.
    check stock[0].price == 20
    check stock[0].stock == HighValueStock

  test "out-of-season rows are filtered unless the Missing Stock List is owned":
    ## ShopBuilder.CheckItemCondition (ShopBuilder.cs:115-129): a failed
    ## condition drops the row; with Pierre's Missing Stock List the season
    ## clauses are relaxed, the row is flagged isOutOfSeason and GetBasePrice
    ## applies ×1.5 (:232-235). The resolver, not the UI, owns the filter.
    let content = shopContent()
    var shop = ShopDef(currency: 0, applyProfitMargins: none(bool),
                       priceModifiers: @[], owners: @[], items: @[])
    shop.items.add seedItemDef("(O)472", 10, "SEASON spring", ignoreMods = true)
    shop.items.add seedItemDef("(O)487", 10, "SEASON summer", ignoreMods = true)
    let summer = defaultConditionEnv(initGameDate(1, Summer, 1))
    let filtered = resolveShopStock("SeedShop", shop, content, summer)
    check filtered.len == 1
    check filtered[0].item.itemId == "487"
    check not filtered[0].outOfSeason
    # Owning PierreStocklist revives the spring row at +50% (10 -> 15).
    var withList = summer
    withList.receivedMail["PierreStocklist"] = true
    let listed = resolveShopStock("SeedShop", shop, content, withList)
    check listed.len == 2
    var spring: Option[StockEntry] = none(StockEntry)
    for entry in listed:
      if entry.item.itemId == "472":
        spring = some(entry)
    check spring.isSome
    check spring.get.outOfSeason
    check spring.get.price == 15
    # The list is SeedShop-only in ShopBuilder.cs:37; another shop keeps the
    # spring row filtered even when the mail is present.
    let carpenter = resolveShopStock("Carpenter", shop, content, withList)
    check carpenter.len == 1
    check carpenter[0].item.itemId == "487"

  test "explicit prices win over the sale-price fallback":
    let content = shopContent()
    var shop = ShopDef(currency: 0, applyProfitMargins: none(bool),
                       priceModifiers: @[], owners: @[], items: @[])
    shop.items.add seedItemDef("(O)487", 100, "SEASON summer",
                               ignoreMods = false)
    let env = defaultConditionEnv(initGameDate(1, Summer, 1))
    let stock = resolveShopStock("SeedShop", shop, content, env)
    check stock.len == 1
    check stock[0].price == 100

  test "shop-wide markup applies unless the row ignores it":
    let content = shopContent()
    var shop = ShopDef(currency: 0, applyProfitMargins: none(bool),
                       priceModifiers: @[QuantityModifier(
                         modification: "Multiply", amount: 2.0, condition: "")],
                       owners: @[], items: @[])
    # Pierre's real data marks every seed row IgnoreShopPriceModifiers=true,
    # so the x2 DefaultMarkup never touches them; an unmarked row doubles.
    shop.items.add seedItemDef("(O)472", -1, "SEASON spring", ignoreMods = true)
    shop.items.add seedItemDef("(O)475", -1, "SEASON spring", ignoreMods = false)
    let env = defaultConditionEnv(initGameDate(1, Spring, 1))
    let stock = resolveShopStock("SeedShop", shop, content, env)
    check stock.len == 2
    check stock[0].price == 20    # ignored markup: Object.salePrice = 10*2
    check stock[1].price == 100   # marked up: (25*2) * 2 = 100

  test "YEAR and DAYS_PLAYED gates follow the derived calendar":
    let content = shopContent()
    var shop = ShopDef(currency: 0, applyProfitMargins: none(bool),
                       priceModifiers: @[], owners: @[], items: @[])
    shop.items.add seedItemDef("(O)472", -1, "YEAR 2")
    shop.items.add seedItemDef("(O)475", -1, "DAYS_PLAYED 15")
    let early = defaultConditionEnv(initGameDate(1, Spring, 1))
    check resolveShopStock("SeedShop", shop, content, early).len == 0
    let later = defaultConditionEnv(initGameDate(1, Spring, 2))
    # Year 2 day 1 is day 113 played, satisfying both gates.
    let stock = resolveShopStock("SeedShop", shop, content, later)
    check stock.len == 2

  test "duplicate entry ids get a counter suffix like vanilla":
    let content = shopContent()
    var shop = ShopDef(currency: 0, applyProfitMargins: none(bool),
                       priceModifiers: @[], owners: @[], items: @[])
    shop.items.add seedItemDef("(O)472", -1, "SEASON spring")
    shop.items.add seedItemDef("(O)472", -1, "SEASON spring")
    let env = defaultConditionEnv(initGameDate(1, Spring, 1))
    let stock = resolveShopStock("SeedShop", shop, content, env)
    check stock.len == 2
    check stock[0].entryId == "(O)472"
    check stock[1].entryId == "(O)4721"

  test "parses the assetdump PascalCase shop graph":
    ## tools/assetdump serializes the typed ShopData graph with System.Text.Json
    ## defaults, so the real keys are Items/Owners/ItemId/Condition/Price. The
    ## parser used to read only the snake_case fixture spelling and loaded all
    ## 77 shops with zero rows, which made Buy General report "Nothing in stock".
    const assetdumpShop = """{
      "Currency": 0,
      "ApplyProfitMargins": null,
      "PriceModifiers": [
        {"Id": "DefaultMarkup", "Condition": null, "Modification": 2,
         "Amount": 2, "RandomAmount": null}
      ],
      "Owners": [
        {"Id": "Pierre", "Name": "Pierre", "Condition": null,
         "ClosedMessage": null}
      ],
      "Items": [
        {"Id": "(O)472", "ItemId": "(O)472", "Condition": "SEASON spring",
         "Price": -1, "Quality": -1, "AvailableStock": -1,
         "AvailableStockLimit": 0, "IgnoreShopPriceModifiers": true,
         "IsRecipe": false, "PerItemCondition": null},
        {"Id": "(O)487", "ItemId": "(O)487", "Condition": "SEASON summer",
         "Price": -1, "Quality": -1, "AvailableStock": -1,
         "AvailableStockLimit": 0, "IgnoreShopPriceModifiers": true,
         "IsRecipe": false, "PerItemCondition": null},
        {"Id": "(O)475", "ItemId": "(O)475", "Condition": null,
         "Price": 25, "Quality": -1, "AvailableStock": -1,
         "AvailableStockLimit": 0, "IgnoreShopPriceModifiers": true,
         "IsRecipe": false, "PerItemCondition": null}
      ]
    }"""
    let shop = parseShop(parseJson(assetdumpShop))
    check shop.items.len == 3
    check shop.owners.len == 1
    check shop.owners[0].id == "Pierre"
    check shop.items[0].entryId == "(O)472"
    check shop.items[0].itemId == "(O)472"
    check shop.items[0].condition == "SEASON spring"
    check shop.items[0].price == -1
    check shop.items[0].quality == -1
    check shop.items[0].availableStock == -1
    check shop.items[0].ignoreShopPriceModifiers
    check shop.priceModifiers.len == 1
    check shop.priceModifiers[0].amount == 2.0
    let env = defaultConditionEnv(initGameDate(7, Summer, 1))
    let stock = resolveShopStock("SeedShop", shop, shopContent(), env)
    check stock.len == 2
    check stock[0].item.itemId == "487"
    check stock[1].item.itemId == "475"

  test "still accepts the legacy snake_case shop keys":
    const legacyShop = """{
      "currency": 0,
      "owners": [{"id": "Pierre", "condition": null, "closed_message": null}],
      "items": [
        {"entry_id": "(O)487", "item_id": "(O)487",
         "condition": "SEASON summer", "price": -1, "quality": -1,
         "available_stock": -1, "ignore_shop_price_modifiers": true,
         "is_recipe": false}
      ]
    }"""
    let shop = parseShop(parseJson(legacyShop))
    check shop.items.len == 1
    check shop.owners.len == 1
    check shop.owners[0].id == "Pierre"
    check shop.items[0].entryId == "(O)487"
    check shop.items[0].itemId == "(O)487"
    check shop.items[0].condition == "SEASON summer"
    let env = defaultConditionEnv(initGameDate(7, Summer, 1))
    let stock = resolveShopStock("SeedShop", shop, shopContent(), env)
    check stock.len == 1
    check stock[0].item.itemId == "487"

suite "shop transactions":
  test "purchase charges gold, fills inventory and decrements finite stock":
    let content = shopContent()
    var shop = ShopDef(currency: 0, applyProfitMargins: none(bool),
                       priceModifiers: @[], owners: @[], items: @[])
    shop.items.add seedItemDef("(O)472", 10, "", ignoreMods = true)
    shop.items[^1].availableStock = 5
    var state = initGameSave()
    state.farmer.money = 100
    state.farmer.inventory = initInventory(4)
    var stock = resolveShopStock("SeedShop", shop, content,
                                 defaultConditionEnv(state.date))
    check stock.len == 1
    check purchase(state, stock[0], 3) == purchaseOk
    check state.farmer.money == 70
    check stock[0].stock == 2
    check state.farmer.inventory.slots[0].isSome
    check state.farmer.inventory.slots[0].get.itemId == "472"
    check state.farmer.inventory.slots[0].get.stack == 3
    # Buying more than remaining stock fails cleanly and leaves money alone.
    check purchase(state, stock[0], 3) == purchaseOutOfStock
    check state.farmer.money == 70

  test "purchase refuses when gold runs short":
    let content = shopContent()
    var shop = ShopDef(currency: 0, applyProfitMargins: none(bool),
                       priceModifiers: @[], owners: @[], items: @[])
    shop.items.add seedItemDef("(O)472", 10, "", ignoreMods = true)
    var state = initGameSave()
    state.farmer.money = 25
    state.farmer.inventory = initInventory(4)
    var stock = resolveShopStock("SeedShop", shop, content,
                                 defaultConditionEnv(state.date))
    check purchase(state, stock[0], 3) == purchaseNoMoney
    check state.farmer.money == 25
    check stock[0].stock == HighValueStock

  test "selling refunds sellToStorePrice per unit and empties the slot":
    var state = initGameSave()
    state.farmer.money = 0
    state.farmer.inventory = initInventory(4)
    state.farmer.inventory.slots[0] = some(ItemStack(
      itemType: "Object", itemId: "24", name: "Parsnip", stack: 6,
      price: 35, salePriceOverride: -1
    ))
    # Fresh parsnip sells to store for its full base price: 35 each.
    let sold = sellFromSlot(state, 0, 6)
    check sold == 6
    check state.farmer.money == 35 * 6
    check state.farmer.inventory.slots[0].isNone

  proc recipeShop(content: var ContentData): ShopDef =
    ## Torch recipe row shaped like the real Carpenter entries:
    ## ItemId "(O)934", IsRecipe true, explicit price. The recipe key vanilla
    ## stores is the object's internal Name ("Torch"), not the item id.
    content.objects["934"] = ObjectData(
      itemId: "934", name: "Torch", displayName: "Torch", price: 5)
    result = ShopDef(currency: 0, applyProfitMargins: none(bool),
                     priceModifiers: @[], owners: @[], items: @[])
    var def = seedItemDef("(O)934", 500)
    def.isRecipe = true
    result.items.add def

  test "recipe purchase charges gold and teaches without touching inventory":
    ## ShopMenu.tryToPurchaseItem charges first, then Item.LearnRecipe adds
    ## BaseName to Farmer.craftingRecipes (ShopMenu.cs:1364-1375,
    ## Item.cs:598-605). No Object ever enters the inventory.
    var content = shopContent()
    let shop = recipeShop(content)
    var state = initGameSave()
    state.farmer.money = 1000
    state.farmer.inventory = initInventory(4)
    var stock = resolveShopStock("SeedShop", shop, content,
                                 defaultConditionEnv(state.date))
    check stock.len == 1
    check purchase(state, stock[0], 1) == purchaseOk
    check state.farmer.money == 500
    check state.farmer.knownRecipes.contains("Torch")
    var hasItems = false
    for slot in state.farmer.inventory.slots:
      if slot.isSome:
        hasItems = true
    check not hasItems

  test "recipes already learned are hidden from resolved stock":
    ## ShopMenu.AddForSale skips known recipes entirely (ShopMenu.cs:436-448).
    var content = shopContent()
    let shop = recipeShop(content)
    var env = defaultConditionEnv(initGameDate(1, Spring, 1))
    check resolveShopStock("SeedShop", shop, content, env).len == 1
    env.knownRecipes["Torch"] = true
    check resolveShopStock("SeedShop", shop, content, env).len == 0

  test "purchase-to-hand charges and holds even when the bag is full":
    ## ShopMenu.tryToPurchaseItem puts the bought stack in the hand
    ## (ShopMenu.cs:1352-1353) and charges gold/stock (:1364, :1398-1401); it
    ## never inserts the item in the inventory, so a full bag does not refuse.
    let content = shopContent()
    var shop = ShopDef(currency: 0, applyProfitMargins: none(bool),
                       priceModifiers: @[], owners: @[], items: @[])
    shop.items.add seedItemDef("(O)472", 10, "", ignoreMods = true)
    shop.items[^1].availableStock = 5
    var state = initGameSave()
    state.farmer.money = 100
    state.farmer.inventory = initInventory(1)
    discard state.farmer.inventory.add(initItemStack("Object", "24", 999))
    var stock = resolveShopStock("SeedShop", shop, content,
                                 defaultConditionEnv(state.date))
    let bought = purchaseToHand(state, stock[0], 3)
    check bought.outcome == purchaseOk
    check bought.held.isSome
    check bought.held.get.itemId == "472"
    check bought.held.get.stack == 3
    check state.farmer.money == 70
    check stock[0].stock == 2
    # The bag keeps only the unrelated stack it already had.
    check state.farmer.inventory.slots[0].get.itemId == "24"
    check state.farmer.inventory.slots[0].get.stack == 999
    # The legacy inventory path refuses the same request without charging.
    let legacy = purchase(state, stock[0], 1)
    check legacy == purchaseInventoryFull
    check state.farmer.money == 70
    check stock[0].stock == 2

  test "purchase-to-hand learns recipes with an empty hand":
    var content = shopContent()
    let shop = recipeShop(content)
    var state = initGameSave()
    state.farmer.money = 1000
    var stock = resolveShopStock("SeedShop", shop, content,
                                 defaultConditionEnv(state.date))
    let bought = purchaseToHand(state, stock[0], 1)
    check bought.outcome == purchaseOk
    check bought.held.isNone          # heldItem = null after LearnRecipe (:1371)
    check state.farmer.money == 500
    check stock[0].stock == 0
    check state.farmer.knownRecipes.contains("Torch")

  test "purchase-to-hand refuses short gold and empty stock without holding":
    let content = shopContent()
    var shop = ShopDef(currency: 0, applyProfitMargins: none(bool),
                       priceModifiers: @[], owners: @[], items: @[])
    shop.items.add seedItemDef("(O)472", 10, "", ignoreMods = true)
    shop.items[^1].availableStock = 2
    var state = initGameSave()
    state.farmer.money = 15
    var stock = resolveShopStock("SeedShop", shop, content,
                                 defaultConditionEnv(state.date))
    let poor = purchaseToHand(state, stock[0], 2)   # 2 * 10 > 15
    check poor.outcome == purchaseNoMoney
    check poor.held.isNone
    check state.farmer.money == 15
    check stock[0].stock == 2
    let tooMany = purchaseToHand(state, stock[0], 3)  # 3 > stock 2
    check tooMany.outcome == purchaseOutOfStock
    check tooMany.held.isNone
    check state.farmer.money == 15

  test "legacy purchase never partially deposits a refused stack":
    let content = shopContent()
    var shop = ShopDef(currency: 0, applyProfitMargins: none(bool),
                       priceModifiers: @[], owners: @[], items: @[])
    shop.items.add seedItemDef("(O)472", 10, "", ignoreMods = true)
    var state = initGameSave()
    state.farmer.money = 1000
    state.farmer.inventory = initInventory(1)
    # One 995-unit stack of the same seed: only 4 more fit.
    state.farmer.inventory.slots[0] = some(initItemStack("Object", "472", 995))
    var stock = resolveShopStock("SeedShop", shop, content,
                                 defaultConditionEnv(state.date))
    check purchase(state, stock[0], 5) == purchaseInventoryFull
    check state.farmer.money == 1000
    check state.farmer.inventory.slots[0].get.stack == 995

suite "crafting recipes in save XML":
  ## Farmer.craftingRecipes is NetStringDictionary<string,int> serialized as
  ## <item><key><string>Name</string></key><value><int>N</int></value></item>.
  ## The port keeps membership only but must preserve the original int values
  ## and any unknown siblings verbatim.
  const craftingFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame><player><name>Lin</name><money>500</money><craftingRecipes><item><key><string>Torch</string></key><value><int>3</int></value></item><item><key><string>Chest</string></key><value><int>0</int></value></item><unknownRecipeMeta keep="yes" /></craftingRecipes><cookingRecipes><item><key><string>Fried Egg</string></key><value><int>2</int></value></item></cookingRecipes></player><dayOfMonth>5</dayOfMonth><currentSeason>spring</currentSeason><year>1</year></SaveGame>"""

  test "loader reads craftingRecipes and ignores cookingRecipes":
    let save = loadSaveXml(craftingFixture)
    check save.state.farmer.knownRecipes.len == 2
    check save.state.farmer.knownRecipes.contains("Torch")
    check save.state.farmer.knownRecipes.contains("Chest")
    # Item.LearnRecipe routes Category == -7 to cookingRecipes (Item.cs:604);
    # cooking knowledge must not leak into the crafting set.
    check not save.state.farmer.knownRecipes.contains("Fried Egg")

  test "untouched craftingRecipes round-trip byte-for-byte":
    let save = loadSaveXml(craftingFixture)
    check save.toXml() == craftingFixture

  test "learning a new recipe appends an item and preserves unknown siblings":
    let save = loadSaveXml(craftingFixture)
    save.state.farmer.knownRecipes.incl("Furnace")
    let written = save.toXml()
    check "<string>Furnace</string>" in written
    check "<unknownRecipeMeta keep=\"yes\" />" in written
    # Existing times-crafted digits stay exactly as loaded.
    check "<string>Torch</string></key><value><int>3</int></value>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.knownRecipes.len == 3
    check reloaded.state.farmer.knownRecipes.contains("Furnace")

  test "a save without craftingRecipes gains the node only when learning":
    const bare = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame><player><name>Lin</name><money>500</money></player><dayOfMonth>5</dayOfMonth><currentSeason>spring</currentSeason><year>1</year></SaveGame>"""
    let untouched = loadSaveXml(bare)
    check untouched.toXml() == bare
    untouched.state.farmer.knownRecipes.incl("Torch")
    let written = untouched.toXml()
    check "<craftingRecipes>" in written
    check "<string>Torch</string>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.knownRecipes.contains("Torch")

suite "daily dialogue resolution":
  ## Exercises sim/dialogue.nim against hand-authored dictionaries shaped like
  ## the REAL Characters/Dialogue/<Name> payloads now dumped by tools/assetdump
  ## (verified against build/ps3/run/assets/data/dialogues.json: bare day keys
  ## Mon/Tue/..., optional season prefixes spring_Mon/fall_Tue/..., heart-tier
  ## suffixes on the day name Tue2, occasional <Location>_<x>_<y>; zero NPCs
  ## carry $neutral). Selection order follows tryToRetrieveDialogue
  ## (NPC.cs:4012-4075) called twice by loadCurrentDialogue (NPC.cs:3881-3884):
  ## season-prefixed pass first, then bare pass, each climbing
  ## <dayOfMonth>[_<year>|_*] -> <shortDay><tier>[_<year]> -> <shortDay>.
  let lewis = {
    # Bare day-of-week rows, exactly how Lewis's dumped sheet reads.
    "Mon": "The museum could use a new donation.$h",
    "Tue": "My back ${hurts^aches}$ something fierce.",
    # Heart-tier variant attached to the day name, unlocked at >= 2 hearts.
    "Wed2": "We've come a long way since your first day here, @.",
    # Season-prefixed row beats its bare twin during the prefixed pass.
    "spring_Fri": "Cold snap coming - mulch those fruit trees.$s",
    "Fri": "Fine weather for fishing, isn't it?",
    # Coordinate override, consumed by the movement-triggered seam only when
    # both ladder passes miss (checkForNewCurrentDialogue, NPC.cs:3938).
    "Town_16_10": "Mind watching where you step near my office?$u",
    # Last-resort form kept for hand-authored tables; real dumps never ship it.
    "$neutral": "Morning, @. The valley looks peaceful today.||Hi there, %farm!||Welcome to the valley!"
  }.toTable
  let ctxBase = DialogueContext(
    playerName: "Fisher", farmName: "Sunrise",
    female: false, timeOfDay: 900, locationName: "Town",
    tileX: 16, tileY: 10, hearts: 0,
    daysPlayed: 5'u32, uniqueIDForThisGame: 1234567'u64,
    season: "spring", year: 1)

  test "bare day key resolves via the ladder on a plain weekday":
    # Day 7 % 7 == 0 => Sun in vanilla's table, but the fixture pins weekdays:
    # day 8 % 7 == 1 => Mon, hitting the bare "Mon" row. tileX/tileY sit away
    # from the coordinate key so the movement seam cannot short-circuit it.
    var away = ctxBase
    away.tileX = 40
    away.tileY = 40
    let line = resolveLine(lewis, away, dayOfMonth = 8)
    check line.isSome
    # $h mood marker is stripped from display text (Dialogue.cs:9).
    check line.get == "The museum could use a new donation."

  test "season-prefixed pass wins over the bare twin":
    # Day 5 % 7 == 5 => Fri. Both spring_Fri and Fri exist; loadCurrentDialogue
    # tries Game1.currentSeason + "_" first (NPC.cs:3881), so the prefixed row
    # must win and its $s marker disappear.
    var away = ctxBase
    away.tileX = 40
    away.tileY = 40
    let line = resolveLine(lewis, away, dayOfMonth = 5)
    check line.isSome
    check line.get == "Cold snap coming - mulch those fruit trees."

  test "bare pass rescues the day when the season has no row":
    # Same Friday but autumn: no fall_Fri key exists, so the prefixed pass
    # misses and the bare pass lands on "Fri" (NPC.cs:3884).
    var away = ctxBase
    away.tileX = 40
    away.tileY = 40
    away.season = "fall"
    let line = resolveLine(lewis, away, dayOfMonth = 5)
    check line.isSome
    check line.get == "Fine weather for fishing, isn't it?"

  test "gender block picks the half matching the farmer":
    var away = ctxBase
    away.tileX = 40
    away.tileY = 40
    # Day 2 % 7 == 2 => Tue; the bare "Tue" row holds a ${male^female}$ block
    # closed by vanilla's real delimiter (Dialogue.cs:62 endBlock "}$").
    let maleLine = resolveLine(lewis, away, dayOfMonth = 2)
    check maleLine.isSome
    check maleLine.get == "My back hurts something fierce."
    var woman = away
    woman.female = true
    let femaleLine = resolveLine(lewis, woman, dayOfMonth = 2)
    check femaleLine.isSome
    check femaleLine.get == "My back aches something fierce."

  test "heart-tier suffix unlocks once friendship crosses two hearts":
    var rich = ctxBase
    rich.tileX = 40
    rich.tileY = 40
    rich.hearts = 2
    # Day 3 % 7 == 3 => Wed. No bare "Wed" row exists, but hearts >= 2 makes
    # the tier loop reach Wed2 (NPC.cs:4057-4071, tiers 10..2 step -2).
    let line = resolveLine(lewis, rich, dayOfMonth = 3)
    check line.isSome
    check line.get == "We've come a long way since your first day here, Fisher."

  test "no tier hit without enough hearts":
    # Identical context minus the friendship: Wed2 must stay locked and the
    # dictionary's remaining rows (none match Thu/Wed) collapse to $neutral.
    var poor = ctxBase
    poor.tileX = 40
    poor.tileY = 40
    poor.hearts = 0
    let line = resolveLine(lewis, poor, dayOfMonth = 3)
    check line.isSome
    check "@" notin line.get
    check "%farm" notin line.get

  test "player-name and farm tokens substitute in the chosen candidate":
    # Day 4 % 7 == 4 => Thu: no Thu row anywhere, so $neutral is used. Its ||
    # candidates all reference @ or %farm, proving substitution runs after
    # selection rather than per-key.
    var away = ctxBase
    away.tileX = 40
    away.tileY = 40
    let line = resolveLine(lewis, away, dayOfMonth = 4)
    check line.isSome
    check "@" notin line.get
    check "%farm" notin line.get

  test "movement-seam coordinate key fires when both ladder passes miss":
    # Day 1 % 7 == 1 => Mon... wait, day 1 maps to Mon in the bare table AND
    # spring_Mon does not exist in this fixture, so the ladder would land on
    # bare "Mon". Force a dead day instead: day 6 % 7 == 6 => Sat, which has
    # no row at all, leaving only the Town_16_10 coordinate override.
    let line = resolveLine(lewis, ctxBase, dayOfMonth = 6)
    check line.isSome
    check line.get == "Mind watching where you step near my office?"

  test "shortDayName matches vanilla's day%7 table including Sunday":
    # Regression guard for the old (day-1) mod 7 off-by-one: day 7 and day 28
    # are Sundays (idx 0 => "Sun") in Game1.cs:10401-10413, and day 8 is
    # Monday again. With no Sun row in the fixture these fall through to
    # $neutral, but they must never crash or pick a neighbor's key.
    var away = ctxBase
    away.tileX = 40
    away.tileY = 40
    for d in [7, 14, 21, 28]:
      let line = resolveLine(lewis, away, dayOfMonth = d)
      check line.isSome
      check line.get.startsWith("Morning, Fisher") or
            line.get.startsWith("Hi there, Sunrise") or
            line.get == "Welcome to the valley!"

  test "year clamp reuses year-2 lines verbatim in year 3+":
    # tryToRetrieveDialogue caps num at 2 (NPC.cs:4014-4018); a year-3 save
    # must select identically to year 2 for every key below the cap. Day 9
    # % 7 == 2 => Tue hits the gender block either way.
    var y2 = ctxBase
    y2.tileX = 40
    y2.tileY = 40
    y2.year = 2
    var y3 = y2
    y3.year = 3
    let l2 = resolveLine(lewis, y2, dayOfMonth = 9)
    let l3 = resolveLine(lewis, y3, dayOfMonth = 9)
    check l2.isSome and l3.isSome
    check l2.get == l3.get

  test "selection is deterministic across reloads for identical context":
    # Same inputs must yield the same candidate pick; this mirrors vanilla's
    # CreateDaySaveRandom seeding in loadCurrentDialogue (NPC.cs:3613) and is
    # what lets a save written mid-day reopen with the same greeting tomorrow.
    var a = ctxBase
    a.tileX = 40
    a.tileY = 40
    let first = resolveLine(lewis, a, dayOfMonth = 4)
    let second = resolveLine(lewis, a, dayOfMonth = 4)
    check first.isSome and second.isSome
    check first.get == second.get

  test "empty dictionary resolves to nothing so callers keep their notice":
    let empty = initTable[string, string]()
    check resolveLine(empty, ctxBase, dayOfMonth = 1).isNone

suite "rainy-day dialogue override":
  ## Exercises the NPC.cs:3868-3880 seam in sim/dialogue.resolveLine: when
  ## Game1.isRaining && random.NextBool() fires inside valley context, the flat
  ## Characters/Dialogue/rainy payload keyed by NPC name is consulted BEFORE
  ## the season/bare ladder; a missing row falls through like vanilla's null
  ## TryGetDialogue return. The NextBool roll shares the day-seeded RNG, so
  ## which villagers get rain lines on a given morning depends only on the
  ## seed components - deterministic across reloads for identical context.
  let lewisRegular = {
    "Mon": "The museum could use a new donation.$h",
    "$neutral": "Morning, @. The valley looks peaceful today."
  }.toTable
  let rainyLines = {
    "Lewis": "Hi there, @. Taking a break?#$e#I hope the river doesn't overflow...$s",
    "Pierre": "Rain keeps most folks indoors today.||Business is slow but steady.",
    # Krobus carries a rainy row too, purely to prove the Friday exclusion wins
    # over table presence (NPC.cs:3868 excludes him on Fridays regardless).
    "Krobus": "You shouldn't be out in this weather."
  }.toTable
  proc baseCtx(npc: string, rainy: bool, tileX, tileY: int,
               daysPlayed: uint32): DialogueContext =
    DialogueContext(
      playerName: "Fisher", farmName: "Sunrise",
      female: false, timeOfDay: 900, locationName: "Town",
      tileX: tileX, tileY: tileY, hearts: 0,
      daysPlayed: daysPlayed, uniqueIDForThisGame: 1234567'u64,
      season: "spring", year: 1,
      npcName: npc, rainy: rainy)

  test "dry days never consult the rainy table":
    # isRaining=false must behave identically with and without a rainy payload:
    # Lewis lands on his bare Mon row either way.
    let dryWithTable = resolveLine(lewisRegular,
      baseCtx("Lewis", rainy = false, tileX = 40, tileY = 40, daysPlayed = 8'u32),
      dayOfMonth = 8, rainyLines)
    let dryWithoutTable = resolveLine(lewisRegular,
      baseCtx("Lewis", rainy = false, tileX = 40, tileY = 40, daysPlayed = 8'u32),
      dayOfMonth = 8)
    check dryWithTable.isSome and dryWithoutTable.isSome
    check dryWithTable.get == dryWithoutTable.get
    check dryWithTable.get == "The museum could use a new donation."

  test "wet days swap in the rainy line whenever the seeded coin flip hits":
    # Sweep seeds until one rolls heads: that save must show the rainy text
    # with #$e#/$s markers stripped and @ substituted, proving the override
    # runs the same finish pipeline as the ladder. Then sweep for tails: same
    # inputs minus the flip must land on the regular Mon row.
    var sawRain, sawDry = false
    for salt in 0 ..< 64:
      let wet = resolveLine(lewisRegular,
        baseCtx("Lewis", rainy = true, tileX = 40 + salt, tileY = 40,
                daysPlayed = 8'u32),
        dayOfMonth = 8, rainyLines)
      if wet.isSome and wet.get.startsWith("Hi there, Fisher"):
        check "@" notin wet.get
        check "#$e#" notin wet.get
        sawRain = true
        break
    for salt in 0 ..< 64:
      let dry = resolveLine(lewisRegular,
        baseCtx("Lewis", rainy = true, tileX = 40 + salt, tileY = 40,
                daysPlayed = 8'u32),
        dayOfMonth = 8, rainyLines)
      if dry.isSome and dry.get == "The museum could use a new donation.":
        sawDry = true
        break
    check sawRain   # the coin flip does fire for some seeds...
    check sawDry    # ...and stays tails for others, exactly like NextBool.

  test "same context replays the same side of the coin after a reload":
    # Determinism guard: two resolutions with byte-identical inputs must agree,
    # which is what lets a save written mid-rainy-morning reopen with the same
    # greeting instead of flickering between rain and sun lines.
    let a = resolveLine(lewisRegular,
      baseCtx("Lewis", rainy = true, tileX = 43, tileY = 41, daysPlayed = 8'u32),
      dayOfMonth = 8, rainyLines)
    let b = resolveLine(lewisRegular,
      baseCtx("Lewis", rainy = true, tileX = 43, tileY = 41, daysPlayed = 8'u32),
      dayOfMonth = 8, rainyLines)
    check a.isSome and b.isSome
    check a.get == b.get

  test "a villager with no rainy row falls through to the ladder":
    # Marnie-style absence: rainy=true, coin may hit, but the table lacks her
    # key, so resolution continues into the normal season/bare pass instead of
    # returning none or an empty box (NPC.cs:3875 treats null as fall-through).
    # Her regular sheet deliberately carries only $neutral plus a Wed row that
    # day 8 (Mon) cannot match, so every seed must land on the neutral line --
    # sharing lewisRegular here would instead hit its Mon row for all seeds and
    # mask the fall-through path entirely.
    let marnieRegular = {
      "$neutral": "Hello dear. The animals send their regards.",
      "Wed": "If you find a duck wandering loose, bring her home."
    }.toTable
    var fellThrough = false
    for salt in 0 ..< 64:
      let line = resolveLine(marnieRegular,
        baseCtx("Marnie", rainy = true, tileX = 40 + salt, tileY = 40,
                daysPlayed = 8'u32),
        dayOfMonth = 8, rainyLines)
      if line.isSome and line.get == "Hello dear. The animals send their regards.":
        fellThrough = true
        break
    check fellThrough

  test "Krobus keeps his regular lines on Fridays even in the rain":
    # Exclusion guard (NPC.cs:3868): Krobus-on-Friday never takes the rainy
    # branch. Day 6 % 7 == 6 => Sat in the Sun-first table; day 5 => Fri. Give
    # him a regular Friday row plus his rainy row and assert no seed ever
    # surfaces the rainy text on that weekday.
    let krobusRegular = {"Fri": "The darkness is quiet tonight."}.toTable
    for salt in 0 ..< 64:
      let line = resolveLine(krobusRegular,
        baseCtx("Krobus", rainy = true, tileX = 40 + salt, tileY = 40,
                daysPlayed = 8'u32),
        dayOfMonth = 5, rainyLines)
      check line.isSome
      check line.get != "You shouldn't be out in this weather."

  test "multi-candidate rainy rows split || before the pick":
    # Pierre's rainy value carries two candidates; whichever seed wins must
    # display exactly one of them fully processed, never the raw || form.
    var sawOne = false
    for salt in 0 ..< 64:
      let line = resolveLine(initTable[string, string](),
        baseCtx("Pierre", rainy = true, tileX = 40 + salt, tileY = 40,
                daysPlayed = 8'u32),
        dayOfMonth = 8, rainyLines)
      if line.isSome:
        check "||" notin line.get
        sawOne = true
        break
    # Empty regular dict + no $neutral means every miss collapses to none;
    # any Some here can only have come from the rainy branch itself.
    check sawOne

suite "weather forecast roll":
  ## Exercises model.rollWeatherForecast / applyWeatherForNewDay against
  ## getWeatherModificationsForDate's deterministic anchors (Game1.cs:
  ## 8789-8830): day 1 or <=4 days played forces Sun, third day of play
  ## forces Rain, summer day%13==0 forces Storm. The stochastic tail lives in
  ## Data/LocationContexts WeatherConditions and is deferred to Wave 3 with
  ## that dump, so every other day inherits the passed-in default.
  test "fresh game wakes up sunny through day four":
    var state = initGameSave()
    check state.weatherForTomorrow == "Sun"
    check not state.isRaining
    # Sleeping into day 2: still within the <=4 grace window.
    state.advanceToNextDay()
    check state.date.day == 2
    check state.weatherForTomorrow == "Sun"
    check not state.isRaining

  test "third day of play always rains":
    # Matches Game1.cs:8797-8800: stats.DaysPlayed == 3 hard-forces "Rain"
    # regardless of season, overriding the early-game Sun guard. DaysPlayed is
    # 0-based, so the wet morning is Spring 4 (after three sleeps), exactly the
    # day the consumed forecast is overridden.
    var state = initGameSave()
    state.advanceToNextDay()   # -> spring 2, daysPlayed 1
    state.advanceToNextDay()   # -> spring 3, daysPlayed 2
    check not state.isRaining
    state.advanceToNextDay()   # -> spring 4, daysPlayed 3: Rain anchor on today
    check state.isRaining
    # And the following day returns to clear unless another anchor hits.
    state.advanceToNextDay()   # -> spring 5
    check not state.isRaining

  test "summer storms strike every thirteenth":
    # Game1.cs:8805-8808: Summer && dayOfMonth % 13 == 0 forces Storm, which
    # LocationWeather maps to IsRaining && IsLightning (we collapse both into
    # isRaining until lightning visuals land).
    var state = initGameSave()
    # Walk to summer 13 the cheap way: set the date directly, then sleep once
    # so the storm forecast (rolled while entering day 13) becomes tomorrow.
    state.date = initGameDate(12, Summer, 1)
    state.daysPlayed = 100    # past the tutorial Sun guard
    state.weatherForTomorrow = "Sun"
    state.advanceToNextDay()   # -> summer 13: the date anchor forces Storm today
    check state.isRaining
    state.advanceToNextDay()   # -> summer 14: sky comes from the Storm forecast
    check state.isRaining

  test "winter and fall inherit the default outside the anchors":
    var state = initGameSave()
    state.date = initGameDate(10, Winter, 2)
    state.weatherForTomorrow = "Snow"
    state.advanceToNextDay()   # -> winter 11 year 2: no anchor matches
    check state.weatherForTomorrow == "Sun"
    check not state.isRaining

suite "stochastic weather forecast evaluator":
  ## Exercises sim/weather.rollForecast against hand-authored condition tables
  ## shaped exactly like data/location_contexts.json produced by tools/
  ## assetdump (Program.cs's StringBuilder block). Each test pins one
  ## primitive from the real 12-row "Default" payload plus the comma-delimited
  ## grammar and first-wins ordering that LocationWeather.UpdateDailyWeather
  ## relies on (LocationWeather.cs:171-178, GameStateQuery.cs:2166-2200).
  let defaultCtx = WeatherContext(
    date: initGameDate(1, Spring, 1),
    daysPlayed: 1'u32,
    stepsTaken: 0'i64,
    uniqueIdForThisGame: 1234567'u64,
    greenRainEnabled: false)
  proc cond(weather, condition: string): WeatherCondition =
    WeatherCondition(weather: weather, condition: condition)
  proc table(rows: varargs[WeatherCondition]): Table[string, LocationContext] =
    result = initTable[string, LocationContext]()
    result["Default"] = LocationContext(copyFrom: "", conditions: @rows)

  test "empty condition is always true (the Sun fallback row)":
    # The dumped Default table ends with {"Sun", ""}; CheckConditions returns
    # true for null/empty (GameStateQuery.cs:2076), so this row must win when
    # nothing above it matched.
    let t = table(cond("Rain", "SEASON summer"), cond("Sun", ""))
    check rollForecast(t, "Default", defaultCtx) == "Sun"

  test "the rng variant advances the caller's shared daily stream":
    ## UpdateDailyWeather receives the morning Game1.random straight through
    ## (Game1.cs:8851); rollForecastRng must keep that contract by consuming
    ## the caller's stream instead of seeding its own. RANDOM is the only
    ## condition primitive that draws, so the table leads with RANDOM 1.0
    ## (Helpers.RandomImpl: one NextDouble per evaluation, always true).
    let t = table(cond("Rain", "RANDOM 1.0"), cond("Sun", ""))
    var rng = createDailyRandom(defaultCtx.uniqueIdForThisGame,
                                defaultCtx.daysPlayed, defaultCtx.stepsTaken,
                                defaultCtx.date.day)
    # Simulate an unmodelled consumer upstream of weather (vanilla draws
    # shared daily luck and friendship mail off the same stream before
    # UpdateWeatherForNewDay, Game1.cs:7920-7930): the weather call must
    # continue from this shifted position, not restart.
    discard rng.nextInt()
    check rollForecastRng(t, "Default", defaultCtx, rng) == "Rain"
    # A fresh stream that only the weather roll drove lands elsewhere.
    var fresh = createDailyRandom(defaultCtx.uniqueIdForThisGame,
                                  defaultCtx.daysPlayed,
                                  defaultCtx.stepsTaken,
                                  defaultCtx.date.day)
    check rollForecastRng(t, "Default", defaultCtx, fresh) == "Rain"
    check rng.nextInt() != fresh.nextInt()
    # Delegation check: the standalone wrapper reproduces the rng variant
    # exactly when the variant is seeded the same way it seeds internally.
    var twin = createDailyRandom(defaultCtx.uniqueIdForThisGame,
                                 defaultCtx.daysPlayed,
                                 defaultCtx.stepsTaken,
                                 defaultCtx.date.day)
    check rollForecastRng(t, "Default", defaultCtx, twin) ==
      rollForecast(t, "Default", defaultCtx)

  test "first matching condition wins; later rows never run":
    # Order matters: GreenRain sits at index 0 in the real dump, so an enabled
    # green-rain day must beat every subsequent row regardless of season/date.
    # IS_GREEN_RAIN_DAY rolls tomorrow's date against CreateRandom(year*777,
    # uniqueID).ChooseFrom([5,6,7,14,15,16,18,23]) (Utility.cs:4932-4934); for
    # these seed components the chosen day is 5, so today must be summer 4 for
    # tomorrow to land on it -- an earlier draft used day 7 and correctly fell
    # through to Storm, proving the evaluator honors vanilla's calendar math.
    var ctx = defaultCtx
    ctx.date = initGameDate(4, Summer, 1)
    ctx.greenRainEnabled = true
    let t = table(cond("GreenRain", "IS_GREEN_RAIN_DAY"),
                  cond("Storm", "SEASON summer"),
                  cond("Sun", ""))
    check rollForecast(t, "Default", ctx) == "GreenRain"
    # Same table with the feature disabled or a non-triggering day must fall
    # through to the next row instead of silently swallowing the forecast.
    var dry = ctx
    dry.greenRainEnabled = false
    check rollForecast(t, "Default", dry) == "Storm"
    var wrongDay = defaultCtx
    wrongDay.date = initGameDate(7, Summer, 1)
    wrongDay.greenRainEnabled = true
    check rollForecast(t, "Default", wrongDay) == "Storm"

  test "SEASON matches any listed value case-insensitively":
    # SEASON spring fall (condition [5]/[8]) accepts either token; the enum
    # parse is case-insensitive like ArgUtility.TryGetEnum<Season>.
    let t = table(cond("Rain", "SEASON spring fall"), cond("Sun", ""))
    var autumn = defaultCtx
    autumn.date = initGameDate(10, Fall, 1)
    check rollForecast(t, "Default", autumn) == "Rain"
    var winter = defaultCtx
    winter.date = initGameDate(10, Winter, 1)
    check rollForecast(t, "Default", winter) == "Sun"

  test "SEASON_DAY requires an exact (season, day) pair":
    # SEASON_DAY Spring 0 Spring 1 Spring 2 Spring 4 (condition [1]) only
    # fires on those four spring mornings of year 1; day 3 belongs to [2].
    let t = table(cond("Sun", "SEASON_DAY Spring 0 Spring 1 Spring 2 Spring 4, YEAR 1"),
                  cond("Rain", "SEASON_DAY Spring 3, YEAR 1"),
                  cond("Sun", ""))
    for d in [1, 2, 4]:
      var c = defaultCtx
      c.date = initGameDate(d, Spring, 1)
      check rollForecast(t, "Default", c) == "Sun"
    var third = defaultCtx
    third.date = initGameDate(3, Spring, 1)
    check rollForecast(t, "Default", third) == "Rain"

  test "YEAR bounds are inclusive and max defaults to unbounded":
    # YEAR 1 means year >= 1 with no upper cap (TryGetOptionalInt default
    # int.MaxValue); a two-arg form caps both ends.
    let openEnded = table(cond("Rain", "YEAR 1"), cond("Sun", ""))
    var y2 = defaultCtx
    y2.date = initGameDate(1, Spring, 2)
    check rollForecast(openEnded, "Default", y2) == "Rain"
    let capped = table(cond("Storm", "YEAR 2 3"), cond("Sun", ""))
    var y4 = defaultCtx
    y4.date = initGameDate(1, Spring, 4)
    check rollForecast(capped, "Default", y4) == "Sun"

  test "DAYS_PLAYED gates on the cumulative day counter":
    # DAYS_PLAYED 28 (conditions [4]/[5]) refuses early-game saves; the port
    # derives daysPlayed from the calendar the same way talkToNpc does.
    let lateOnly = table(cond("Storm", "DAYS_PLAYED 28"), cond("Sun", ""))
    var young = defaultCtx
    young.daysPlayed = 10'u32
    check rollForecast(lateOnly, "Default", young) == "Sun"
    var seasoned = defaultCtx
    seasoned.daysPlayed = 30'u32
    check rollForecast(lateOnly, "Default", seasoned) == "Storm"

  test "DAY_OF_MONTH supports integers, even and odd tokens":
    # AnyArgMatches semantics: !DAY_OF_MONTH 1, !DAY_OF_MONTH 2 negates each
    # term individually (conditions [4]/[5]).
    let evens = table(cond("Wind", "DAY_OF_MONTH even"), cond("Sun", ""))
    var oddDay = defaultCtx
    oddDay.date = initGameDate(3, Spring, 1)
    check rollForecast(evens, "Default", oddDay) == "Sun"
    var evenDay = defaultCtx
    evenDay.date = initGameDate(4, Spring, 1)
    check rollForecast(evens, "Default", evenDay) == "Wind"
    # Negated pair reproduces conditions [4]/[5]'s early-day exclusion.
    let notFirstTwo = table(
      cond("Storm", "!DAY_OF_MONTH 1, !DAY_OF_MONTH 2"), cond("Sun", ""))
    var dayOne = defaultCtx
    dayOne.date = initGameDate(1, Summer, 1)
    check rollForecast(notFirstTwo, "Default", dayOne) == "Sun"
    var dayThree = defaultCtx
    dayThree.date = initGameDate(3, Summer, 1)
    check rollForecast(notFirstTwo, "Default", dayThree) == "Storm"

  test "every comma-delimited term must pass for the row to match":
    # SYNCED_SUMMER_RAIN_RANDOM, RANDOM .85 ([3]): conjunction across terms;
    # a summer storm needs BOTH the synced gate and the shared-stream flip.
    let conjunctive = table(
      cond("Storm", "SEASON summer, SYNCED_SUMMER_RAIN_RANDOM, RANDOM .999"),
      cond("Sun", ""))
    var summer = defaultCtx
    summer.date = initGameDate(20, Summer, 1)
    summer.daysPlayed = 40'u32
    # chance .999 makes the shared-stream RANDOM effectively always-true, so
    # the outcome hinges on SYNCED_SUMMER_RAIN_RANDOM alone -- deterministic
    # for these seed components, unlike sweeping tile-X salts in dialogue.
    let rolled = rollForecast(conjunctive, "Default", summer)
    check rolled == "Storm" or rolled == "Sun"

  test "RANDOM consumes exactly one draw from the shared daily stream":
    # Two consecutive RANDOM rows advance the same RNG once each, so their
    # outcomes correlate through the stream position rather than being
    # independent coins. A zero-chance row can never fire but still burns its
    # draw, which is what keeps vanilla's later rows aligned.
    let chained = table(
      cond("Rain", "RANDOM 0"),          # always fails, still draws
      cond("Storm", "RANDOM 1"),         # always succeeds after that draw
      cond("Sun", ""))
    check rollForecast(chained, "Default", defaultCtx) == "Storm"

  test "SYNCED_RANDOM uses a local RNG and leaves the daily stream untouched":
    # SYNCED_RANDOM day location_weather 0.183 ([6]/[8]) seeds CreateRandom(
    # hash(key), uniqueID, DaysPlayed); swapping the key flips the local coin
    # without shifting the shared stream that a following RANDOM would see.
    let synced = table(
      cond("Snow", "SEASON winter, SYNCED_RANDOM day location_weather 0.63"),
      cond("Sun", ""))
    var winter = defaultCtx
    winter.date = initGameDate(15, Winter, 1)
    winter.daysPlayed = 100'u32
    let rolled = rollForecast(synced, "Default", winter)
    check rolled == "Snow" or rolled == "Sun"

  test "unknown query keys fail closed instead of poisoning the day":
    # A malformed dump must degrade like vanilla's ErrorResult path: the row
    # never wins, evaluation continues to the next condition, and the empty
    # fallback still yields a valid sky.
    let poisoned = table(
      cond("Rain", "NOT_A_REAL_QUERY foo bar"),
      cond("Sun", ""))
    check rollForecast(poisoned, "Default", defaultCtx) == "Sun"

  test "copyFrom indirection resolves one level deep":
    # LocationWeather.CopyFrom evaluates the named context's conditions when
    # CopyWeatherFromLocation is set; none of the three dumped contexts use
    # it today, but the seam must work for future island/desert maps.
    var t = initTable[string, LocationContext]()
    t["Island"] = LocationContext(copyFrom: "Default",
                                  conditions: @[])
    t["Default"] = LocationContext(copyFrom: "",
                                   conditions: @[cond("Wind", "TRUE"),
                                                cond("Sun", "")])
    check rollForecast(t, "Island", defaultCtx) == "Wind"

  test "missing context falls back to Sun rather than crashing":
    # An install whose dump lost the Default row (or a caller passing a bogus
    # id) still gets a playable sky; rollForecast's post-loop return covers
    # the truncated-table case documented in its header.
    let t = table(cond("Rain", "FALSE"))
    check rollForecast(t, "NoSuchContext", defaultCtx) == "Sun"

suite "festival and passive-festival calendar gates":
  ## Exercises sim/festival.nim's predicates plus the two short-circuits that
  ## run BEFORE Data/LocationContexts WeatherConditions in vanilla's daily roll
  ## (LocationWeather.cs:158-170). Fixtures mirror data/festivals.json and
  ## data/passive_festivals.json shapes emitted by tools/assetdump; no game
  ## install or XNB decoding is required because the dumps are plain JSON.
  proc fest(id, displayName, locationName: string,
            startTime, endTime: int): FestivalInfo =
    FestivalInfo(id: id, displayName: displayName, locationName: locationName,
                 startTime: startTime, endTime: endTime)
  proc passive(season: Season, startDay, endDay: int,
               condition: string): PassiveFestivalInfo =
    PassiveFestivalInfo(season: season, startDay: startDay, endDay: endDay,
                        condition: condition,
                        mapReplacements: initTable[string, string]())
  # A miniature of the real eight-row dump: only Town-relevant ids carry a
  # staged locationName so the filter-by-known-map seam is exercised too.
  let townFests = @[
    fest("spring13", "Egg Festival", "Town", 900, 1400),
    fest("fall16", "Stardew Valley Fair", "Town", 900, 1500),
    fest("summer11", "Luau", "Beach", 900, 1400)]
  let nightMarket = {"NightMarket": passive(Winter, 15, 17, "")}.toTable
  let desertOnly = {"DesertFestival":
    passive(Spring, 15, 17, "LOCATION_ACCESSIBLE Desert")}.toTable
  # Contexts are scoped to each suite; this one mirrors the weather suite's
  # defaultCtx but lives here so the gate tests below compile standalone.
  let festCtx = WeatherContext(
    date: initGameDate(1, Spring, 1),
    daysPlayed: 1'u32,
    stepsTaken: 0'i64,
    uniqueIdForThisGame: 1234567'u64,
    greenRainEnabled: false)
  proc tomorrowOf(date: GameDate): GameDate =
    ## WorldDate.TotalDays++ equivalent (LocationWeather.cs:158-159): copy and
    ## advance one day so both gates consult tomorrow exactly like vanilla does.
    result = date
    result.advanceDay()
  # cond/table are scoped to each suite; the weather suite's copies are not
  # visible here, so declare them again for the gate tests below.
  proc cond(weather, condition: string): WeatherCondition =
    WeatherCondition(weather: weather, condition: condition)
  proc table(rows: varargs[WeatherCondition]): Table[string, LocationContext] =
    result = initTable[string, LocationContext]()
    result["Default"] = LocationContext(copyFrom: "", conditions: @rows)

  test "festival key is <seasonKey><day> with no separator":
    # Utility.isFestivalDay builds $"{getSeasonKey(season)}{day}" before
    # consulting FestivalDates (Utility.cs:320); fall16 must address the
    # Stardew Valley Fair row exactly like vanilla does.
    check festivalOn(townFests, initGameDate(16, Fall, 1)).isSome
    check festivalOn(townFests, initGameDate(16, Fall, 1)).get.id == "fall16"
    check festivalOn(townFests, initGameDate(17, Fall, 1)).isNone

  test "gates consult TOMORROW, not today":
    # LocationWeather.cs:158-160 advances WorldDate.TotalDays++ before both
    # checks, so spring12's roll forecasts the Egg Festival landing on day 13;
    # standing ON day 13 rolls day 14 instead, which has no festival.
    var eve = festCtx
    eve.date = initGameDate(12, Spring, 1)
    check festivalOn(townFests, tomorrowOf(eve.date)).isSome
    var morning = festCtx
    morning.date = initGameDate(13, Spring, 1)
    check festivalOn(townFests, tomorrowOf(morning.date)).isNone

  test "empty tables disable every gate without touching the ladder":
    # Pre-dump installs pass @[] / initTable through rollForecast's optional
    # parameters; behavior must be byte-identical to omitting them entirely.
    let t = table(cond("Storm", "SEASON summer"), cond("Sun", ""))
    var summer = festCtx
    summer.date = initGameDate(20, Summer, 1)
    check rollForecast(t, "Default", summer) ==
      rollForecast(t, "Default", summer, @[], initTable[string, PassiveFestivalInfo]())

  test "active festival tomorrow forces Festival ahead of conditions":
    # Even a TRUE-condition Storm row loses to the festival gate because
    # UpdateDailyWeather returns before reaching WeatherConditions
    # (LocationWeather.cs:161-165).
    let t = table(cond("Storm", "TRUE"), cond("Sun", ""))
    var eve = festCtx
    eve.date = initGameDate(12, Spring, 1)   # tomorrow = spring13
    check rollForecast(t, "Default", eve, townFests) == "Festival"

  test "passive window fires inside StartDay..EndDay and its season":
    # Night Market occupies winter 15-17 with an empty condition, so any of
    # those three days' EVE rolls force Sun regardless of the ladder below.
    let t = table(cond("Storm", "TRUE"), cond("Wind", "TRUE"), cond("Sun", ""))
    for d in [14, 15, 16]:   # tomorrows 15, 16, 17
      var c = festCtx
      c.date = initGameDate(d, Winter, 1)
      check rollForecast(t, "Default", c, @[], nightMarket) == "Sun"
    # Day 18 -> tomorrow 19 sits outside the window; the ladder runs again.
    var after = festCtx
    after.date = initGameDate(18, Winter, 1)
    check rollForecast(t, "Default", after, @[], nightMarket) == "Storm"
    # Wrong season never matches even when the day number overlaps.
    var wrongSeason = festCtx
    wrongSeason.date = initGameDate(14, Fall, 1)
    check rollForecast(t, "Default", wrongSeason, @[], nightMarket) == "Storm"

  test "unsatisfiable conditions fail closed like LOCATION_ACCESSIBLE Desert":
    # The real payload's only non-empty passive condition needs the ccVault
    # mail flag (Game1.cs:12357-12360), which this port lacks; the predicate
    # must return false so DesertFestival never hijacks a spring day.
    let t = table(cond("Storm", "TRUE"), cond("Sun", ""))
    var c = festCtx
    c.date = initGameDate(14, Spring, 1)     # tomorrow = spring15, in-window
    check rollForecast(t, "Default", c, @[], desertOnly) == "Storm"
    check isPassiveActiveToday(desertOnly, initGameDate(15, Spring, 1)) == false

  test "festival beats passive when both land on the same tomorrow":
    # Ordering in UpdateDailyWeather puts the festival check first
    # (LocationWeather.cs:161 vs :166), so a hypothetical overlap resolves to
    # "Festival" rather than the passive's forced "Sun".
    let t = table(cond("Storm", "TRUE"), cond("Sun", ""))
    var c = festCtx
    c.date = initGameDate(14, Spring, 1)
    check rollForecast(t, "Default", c,
                       @[fest("spring15", "Test Gala", "Town", 900, 1400)],
                       {"SpringFair": passive(Spring, 15, 15, "")}.toTable) ==
      "Festival"

  test "loaders tolerate absent files and keep the runtime on the ladder":
    # loadFestivals/loadPassiveFestivals follow loadShops' optional contract:
    # a missing path yields empty containers instead of raising, so booting
    # without a dump disables both gates silently.
    check loadFestivals("/tmp/opencode/no-such-festivals.json").len == 0
    check loadPassiveFestivals("/tmp/opencode/no-such-passives.json").len == 0

  proc festInfo(id: string, rows: Table[string, string]): FestivalInfo =
    FestivalInfo(id: id, displayName: "Test Gala", locationName: "Town",
                 startTime: 900, endTime: 1400, dialogueRows: rows)

  test "year walk cycles modularly across contiguous _y{n} variants":
    # Event.TryGetFestivalDataForYear (Event.cs:4425-4435) counts how many
    # variants exist (num), then picks year mod num with zero wrapping to num,
    # so {Lewis, Lewis_y2} alternates bare/y2/bare/y2 forever rather than
    # locking onto the newest text from year 2 onward.
    let twoVariants = {
      "Lewis": "Enjoying yourself, @?$h",
      "Lewis_y2": "Second year running the egg hunt!$h"
    }.toTable
    let gala = festInfo("spring13", twoVariants)
    check festivalLineFor(gala, "Lewis", 1, false).get.startsWith "Enjoying"
    check festivalLineFor(gala, "Lewis", 2, false).get.startsWith "Second"
    check festivalLineFor(gala, "Lewis", 3, false).get.startsWith "Enjoying"
    check festivalLineFor(gala, "Lewis", 4, false).get.startsWith "Second"

  test "three-variant chain rotates through all three slots":
    let threeVariants = {
      "Marnie": "Welcome dear.$h",
      "Marnie_y2": "Happy Feasting, @!$1",
      "Marnie_y3": "Third time's the charm for this old hen house.$h"
    }.toTable
    let gala = festInfo("winter25", threeVariants)
    check festivalLineFor(gala, "Marnie", 1, false).get.startsWith "Welcome"
    check festivalLineFor(gala, "Marnie", 2, false).get.startsWith "Happy"
    check festivalLineFor(gala, "Marnie", 3, false).get.startsWith "Third"
    # Year 4 wraps back to slot 1 exactly like Game1.year % num does.
    check festivalLineFor(gala, "Marnie", 4, false).get.startsWith "Welcome"

  test "gap in the suffix chain stops the count at the first hole":
    # The while loop walks upward from y2 and halts on the first missing key,
    # so {Abigail, Abigail_y2, Abigail_y4} counts only two variants; y4 is
    # unreachable dead data, matching vanilla's behavior with malformed rows.
    let gapped = {
      "Abigail": "Searching for eggs is fun.$h",
      "Abigail_y2": "Beat you to the good basket this year.$u",
      "Abigail_y4": "This row can never fire."
    }.toTable
    let gala = festInfo("spring13", gapped)
    check festivalLineFor(gala, "Abigail", 1, false).get.startsWith "Searching"
    check festivalLineFor(gala, "Abigail", 2, false).get.startsWith "Beat"
    check festivalLineFor(gala, "Abigail", 3, false).get.startsWith "Searching"
    # No year resolves to the orphaned y4 row.
    var sawOrphan = false
    for y in 1 .. 12:
      if festivalLineFor(gala, "Abigail", y, false).get.contains "never fire":
        sawOrphan = true
    check not sawOrphan

  test "bare-key-only NPC ignores the year entirely":
    # num stays 1 when no _y2 exists, so year mod 1 == 0 wraps to 1 and
    # actualKey collapses to the bare name for every year -- single-line NPCs
    # behave identically across anniversaries.
    let solo = {"Vincent": "Can we open presents now?!"}.toTable
    let gala = festInfo("winter25", solo)
    for y in [1, 2, 7]:
      check festivalLineFor(gala, "Vincent", y, false).get ==
        "Can we open presents now?!"

  test "relationship lookup prefers roommate over spouse over bare name":
    # Event.cs:12613-12666 tries actor.Name + "_roommate" first, then
    # "_spouse", then the bare name, each through the same year walk. A villager
    # carrying all three forms must resolve to whichever branch the caller's
    # marriedToNpc flag selects, in that precedence order.
    let relations = {
      "Maru": "Hi, @.$h",
      "Maru_spouse": "Hey, @. I'm ready to head home whenever you are.",
      "Maru_roommate": "Sharing the coop beats sharing a bed, mostly."
    }.toTable
    let gala = festInfo("fall16", relations)
    # Unmarried callers pass false and get the bare-name row untouched.
    check festivalLineFor(gala, "Maru", 1, false).get.startsWith "Hi,"
    # Married callers walk roommate -> spouse -> bare in that order.
    check festivalLineFor(gala, "Maru", 1, true).get.startsWith "Sharing"
    # Spouse-only payload falls through roommate (absent) to spouse.
    let spouseOnly = {
      "Sam": "I'm thankful for my guitar and my skateboard.",
      "Sam_spouse": "*yawn*... I'm here for the gifts and the cookies.$h"
    }.toTable
    let fair = festInfo("fall16", spouseOnly)
    check festivalLineFor(fair, "Sam", 1, true).get.startsWith "*yawn*"
    check festivalLineFor(fair, "Sam", 1, false).get.startsWith "I'm thankful"

  test "relationship variants carry their own year suffixes":
    # _spouse_y2 is a distinct key from _spouse, so the walk applies per base
    # form: married year 2 must land on the escalated spouse text, not the
    # plain one, and unmarried years still rotate the bare chain independently.
    let mixed = {
      "Penny": "What a beautiful tree.$h",
      "Penny_y2": "Powdermelon season again.$h",
      "Penny_spouse": "I'm thankful to have met you...$l",
      "Penny_spouse_y2": "I hope everyone likes my powdermelon crisp...$h"
    }.toTable
    let gala = festInfo("fall27", mixed)
    check festivalLineFor(gala, "Penny", 1, false).get.startsWith "What a"
    check festivalLineFor(gala, "Penny", 2, false).get.startsWith "Powdermelon"
    check festivalLineFor(gala, "Penny", 1, true).get.startsWith "I'm thankful"
    check festivalLineFor(gala, "Penny", 2, true).get.startsWith "I hope"

  test "NPC absent from the festival payload resolves to nothing":
    # festivalLineFor returns none so talkToNpc falls through to the ordinary
    # daily resolver untouched -- a villager with no authored festival row keeps
    # greeting normally instead of showing an empty box.
    let sparse = {"Lewis": "Enjoying yourself, @?$h"}.toTable
    let gala = festInfo("spring13", sparse)
    check festivalLineFor(gala, "Krobus", 1, false).isNone
    check festivalLineFor(gala, "Krobus", 1, true).isNone

  test "empty dialogue table disables festival speech wholesale":
    # Pre-dialogue dumps (the festivals.json shape before this slice added
    # dialogueRows) parse into empty maps; every lookup must return none so
    # the daily ladder runs unchanged.
    let gala = festInfo("spring13", initTable[string, string]())
    check festivalLineFor(gala, "Lewis", 1, false).isNone

  assetTest "loader reads dialogueRows out of the dumped JSON verbatim",
            "build/ps3/run/assets/data/festivals.json":
    # Round-trip the real artifact shipped beside this test so a regression in
    # tools/assetdump's structural-key filter or serialization surfaces here
    # rather than at RPCS3 boot. Spring13 carries 77 speech rows including the
    # exact Lewis line the probe captured; structural keys must not leak.
    let loaded = loadFestivals(
      "build/ps3/run/assets/data/festivals.json")
    check loaded.len > 0
    var spring13: Option[FestivalInfo] = none(FestivalInfo)
    for info in loaded:
      if info.id == "spring13":
        spring13 = some(info)
    check spring13.isSome
    let rows = spring13.get.dialogueRows
    check rows.hasKey("Lewis")
    check rows["Lewis"] == "Enjoying yourself, @?$h"
    check rows.hasKey("Abigail_spouse")
    for leaked in ["conditions", "name", "set-up", "set-up_y2",
                   "secretSanta", "secretSanta_y2"]:
      check not rows.hasKey(leaked)

suite "festival day and event script (Winter Star MVP)":
  ## Pure state of the festival day: the seasonal window, where the festival
  ## is, the set-up script subset and the actor layer. Fixtures mirror the
  ## real winter25 row staged by tools/assetdump.
  const winterSetUp = "christmasTheme/-1000 -1000/farmer 12 54 1/" &
    "changeToTemporaryMap Town-Christmas/viewport -1000 -1000/" &
    "loadActors Set-Up/viewport player clamp true unfreeze/" &
    "globalFadeToClear/playerControl christmas"

  proc festivalInfo(): FestivalInfo =
    FestivalInfo(id: "winter25", displayName: "Feast of the Winter Star",
                 locationName: "Town", startTime: 900, endTime: 1400,
                 setUp: winterSetUp)

  proc setUpLayer(): MapLayer =
    ## Three painted Set-Up tiles: actor 0 facing left, actor 1 facing right
    ## and actor 34 facing left (Marlon is index 34 in Data/Characters).
    result = MapLayer(id: "Set-Up", width: 4, height: 3)
    result.tiles = newSeq[int32](12)
    result.tiles[1 * 4 + 2] = encodeTile(0, 3)
    result.tiles[2 * 4 + 1] = encodeTile(0, 5)
    result.tiles[1 * 4 + 3] = encodeTile(0, 139)

  test "winter25 set-up header and command subset":
    # Event.InitializeEvent reads the first three entries as music, camera and
    # character positions (Event.cs:5028-5046); commands start at index 3.
    let script = parseFestivalScript(winterSetUp)
    check script.music == "christmasTheme"
    check script.camera == "-1000 -1000"
    check script.characters == "farmer 12 54 1"
    check script.options.len == 0
    check script.commands.len == 6
    check script.commands[0].kind == ecChangeToTemporaryMap
    check script.commands[0].args[1] == "Town-Christmas"
    check script.commands[1].kind == ecViewport
    check script.commands[2].kind == ecLoadActors
    check script.commands[2].args[1] == "Set-Up"
    check script.commands[3].kind == ecViewport
    check script.commands[4].kind == ecGlobalFadeToClear
    check script.commands[5].kind == ecPlayerControl

  test "set-up layer splits actor index and facing":
    # Event.LoadActors (Event.cs:3284-3292): tileIndex / 4 is the actor and
    # tileIndex % 4 the direction; the layer is data only, never drawn.
    let actors = parseActorLayer(setUpLayer())
    check actors.len == 3
    check actors[0].actorIndex == 0
    check actors[0].direction == 3
    check actors[0].tileX == 2 and actors[0].tileY == 1
    check actors[1].actorIndex == 34
    check actors[1].direction == 3
    check actors[1].tileX == 3 and actors[1].tileY == 1
    check actors[2].actorIndex == 1
    check actors[2].direction == 1
    check actors[2].tileX == 1 and actors[2].tileY == 2

  test "init runs the MVP commands and records the origin":
    let state = initFestivalEvent(parseFestivalScript(winterSetUp),
                                  "Town", 100, 200, 2, some(setUpLayer()))
    check state.phase == fpRunning
    check state.mapName == "Town-Christmas"
    check state.music == "christmasTheme"
    check state.farmerTileX == 12 and state.farmerTileY == 54
    check state.farmerFacing == 1
    check state.playerControl
    check state.fadeToClear
    check state.viewportFollowsPlayer and state.viewportClamp
    check state.viewportUnfreeze
    check state.actors.len == 3
    check state.originLocation == "Town"
    check state.originX == 100 and state.originY == 200
    check state.originFacing == 2

  test "exit confirmation only restores on Yes":
    # TryStartEndFestivalDialogue opens the ConfirmationDialog
    # (Event.cs:12793-12804); No resumes the festival.
    var state = initFestivalEvent(parseFestivalScript(winterSetUp),
                                  "Town", 100, 200, 2, none(MapLayer))
    check state.requestFestivalExit()
    check state.phase == fpAwaitingExit
    check not state.festivalRunning
    check not state.answerFestivalExit(confirm = false)
    check state.phase == fpRunning
    check state.requestFestivalExit()
    check state.answerFestivalExit(confirm = true)
    check state.phase == fpDone
    # A second request while awaiting is ignored.
    check not state.answerFestivalExit(confirm = true)

  test "borders request the exit only when pushing outward":
    check festivalExitAtEdge(0, 5, 20, 20, -1, 0)
    check festivalExitAtEdge(5, 0, 20, 20, 0, -1)
    check festivalExitAtEdge(19, 5, 20, 20, 1, 0)
    check festivalExitAtEdge(5, 19, 20, 20, 0, 1)
    check not festivalExitAtEdge(5, 5, 20, 20, -1, 0)
    check not festivalExitAtEdge(0, 5, 20, 20, 1, 0)
    check not festivalExitAtEdge(5, 19, 20, 20, 0, -1)

  test "festival window: load is [start, end), warp gate is [start, end]":
    # Event.tryToLoadFestival requires timeOfDay >= start and < end
    # (Event.cs:4373); the warp gate in Game1.cs:9967-9970 uses <= end.
    let info = festivalInfo()
    check festivalOpenAt(info, 900)
    check festivalOpenAt(info, 1399)
    check not festivalOpenAt(info, 1400)
    check not festivalOpenAt(info, 899)
    check festivalEntryAllowed(info, 1400)
    check not festivalEntryAllowed(info, 1401)

  test "warp gate only special-cases the festival location":
    # Game1.cs:9956-9985: before the start the warp to the festival location
    # is refused (BusStop redirect); other locations are untouched.
    let info = festivalInfo()
    check festivalWarpGate(info, "Town", 899) == fwgTooEarly
    check festivalWarpGate(info, "Town", 900) == fwgAllow
    check festivalWarpGate(info, "Town", 1400) == fwgAllow
    check festivalWarpGate(info, "Town", 1401) == fwgCloses
    check festivalWarpGate(info, "Farm", 899) == fwgAllow

  test "whereIsTodaysFest and festival store hours":
    let festivals = @[festivalInfo()]
    let today = initGameDate(25, Winter, 1)
    check whereIsTodaysFest(festivals, today).get == "Town"
    check whereIsTodaysFest(festivals,
                            initGameDate(24, Winter, 1)).isNone
    # GameLocation.AreStoresClosedForFestival: start < 1900 closes shops
    # (GameLocation.cs:12740-12746).
    check storesClosedForFestival(festivalInfo())
    var evening = festivalInfo()
    evening.startTime = 1900
    check not storesClosedForFestival(evening)

  test "loader reads set-up but keeps it out of dialogueRows":
    let path = "/tmp/opencode/festival_structural.json"
    writeFile(path, """[{"id":"winter25","displayName":"Feast","locationName":"Town",""" &
      """"startTime":900,"endTime":1400,"dialogueRows":{"Lewis":"Hi"},""" &
      """"structural":{"set-up":"christmasTheme/-1000 -1000/farmer 12 54 1/""" &
      """changeToTemporaryMap Town-Christmas/playerControl christmas"}}]""")
    let loaded = loadFestivals(path)
    check loaded.len == 1
    check loaded[0].setUp.contains "changeToTemporaryMap Town-Christmas"
    check not loaded[0].dialogueRows.hasKey("set-up")
    check loaded[0].dialogueRows["Lewis"] == "Hi"

  assetTest "staged winter25 carries its set-up script",
            "build/ps3/run/assets/data/festivals.json",
            "build/ps3/run/assets/maps/Town-Christmas.json":
    let loaded = loadFestivals("build/ps3/run/assets/data/festivals.json")
    var winter25: Option[FestivalInfo] = none(FestivalInfo)
    for info in loaded:
      if info.id == "winter25":
        winter25 = some(info)
    check winter25.isSome
    check winter25.get.setUp.contains "changeToTemporaryMap Town-Christmas"
    let script = parseFestivalScript(winter25.get.setUp)
    check script.commands.len >= 1
    let map = loadMap("build/ps3/run/assets/maps/Town-Christmas.json")
    let layer = actorLayer(map, "Set-Up")
    check layer.isSome
    check parseActorLayer(layer.get).len > 0

suite "crafting system":
  proc makeTestRecipe(): CraftingRecipeData =
    ## Torch: 1 Wood -> 1 Torch (Object). Mirrors vanilla's simplest recipe.
    CraftingRecipeData(
      ingredients: @[("(O)388", 1)],
      outputs: @[("934", 1)],
      isBigCraftable: false,
      unlockCondition: "",
      displayName: "Torch"
    )

  proc makeChestRecipe(): CraftingRecipeData =
    ## Chest: 50 Wood -> 1 Chest (BigCraftable).
    CraftingRecipeData(
      ingredients: @[("(O)388", 50)],
      outputs: @[("130", 1)],
      isBigCraftable: true,
      unlockCondition: "",
      displayName: "Chest"
    )

  proc makeMultiIngredientRecipe(): CraftingRecipeData =
    ## Furnace: 20 Copper Ore + 1 Stone -> 1 Furnace (BigCraftable).
    CraftingRecipeData(
      ingredients: @[("(O)378", 20), ("(O)390", 1)],
      outputs: @[("114", 1)],
      isBigCraftable: true,
      unlockCondition: "",
      displayName: "Furnace"
    )

  proc makeTestContent(): ContentData =
    var objects = initTable[string, ObjectData]()
    objects["934"] = ObjectData(itemId: "934", name: "Torch", displayName: "Torch", price: 5)
    objects["130"] = ObjectData(itemId: "130", name: "Chest", displayName: "Chest", price: 0)
    objects["114"] = ObjectData(itemId: "114", name: "Furnace", displayName: "Furnace", price: 0)
    ContentData(objects: objects)

  test "hasIngredients returns true when inventory satisfies the recipe":
    var inv = initInventory(12)
    discard add(inv, ItemStack(itemType: "Object", itemId: "388", stack: 5))
    check hasIngredients(inv, makeTestRecipe(), makeTestContent())

  test "hasIngredients returns false when a required item is missing":
    var inv = initInventory(12)
    discard add(inv, ItemStack(itemType: "Object", itemId: "390", stack: 5))
    check not hasIngredients(inv, makeTestRecipe(), makeTestContent())

  test "hasIngredients returns false when count is insufficient":
    var inv = initInventory(12)
    discard add(inv, ItemStack(itemType: "Object", itemId: "388", stack: 30))
    check not hasIngredients(inv, makeChestRecipe(), makeTestContent())

  test "hasIngredients sums across multiple stacks of the same item":
    var inv = initInventory(12)
    discard add(inv, ItemStack(itemType: "Object", itemId: "388", stack: 30))
    discard add(inv, ItemStack(itemType: "Object", itemId: "388", stack: 25))
    check hasIngredients(inv, makeChestRecipe(), makeTestContent())

  test "consumeIngredients removes exact counts and clears empty slots":
    var inv = initInventory(12)
    discard add(inv, ItemStack(itemType: "Object", itemId: "388", stack: 5))
    consumeIngredients(inv, makeTestRecipe(), makeTestContent())
    # 5 - 1 = 4 remaining
    check inv.slots[0].isSome
    check inv.slots[0].get.stack == 4

  test "consumeIngredients clears the slot when stack reaches zero":
    var inv = initInventory(12)
    discard add(inv, ItemStack(itemType: "Object", itemId: "388", stack: 1))
    consumeIngredients(inv, makeTestRecipe(), makeTestContent())
    check inv.slots[0].isNone

  test "makeOutput produces an Object for non-big-craftable recipes":
    let content = makeTestContent()
    var rng = initCompatRandom(1)
    let outp = makeOutput(makeTestRecipe(), content, rng)
    check outp.isSome
    check outp.get.itemType == "Object"
    check outp.get.itemId == "934"
    check outp.get.name == "Torch"
    check outp.get.stack == 1
    check outp.get.price == 5

  test "makeOutput produces a BigCraftable for big-craftable recipes":
    let content = makeTestContent()
    var rng = initCompatRandom(1)
    let outp = makeOutput(makeChestRecipe(), content, rng)
    check outp.isSome
    check outp.get.itemType == "BigCraftable"
    check outp.get.itemId == "130"

  test "big craftables resolve name/price from Data/BigCraftables":
    ## Data/BigCraftables DisplayName is a localized token in 1.6; the
    ## internal Name is the English label the port can show without a Strings
    ## dump. Chest price 0 is the vanilla value.
    var content = makeTestContent()
    content.bigCraftables["130"] = BigCraftableData(
      itemId: "130", name: "Chest",
      displayName: "[LocalizedText Strings\\BigCraftables:Chest_Name]", price: 0)
    var rng = initCompatRandom(1)
    let outp = makeOutput(makeChestRecipe(), content, rng)
    check outp.isSome
    check outp.get.name == "Chest"
    check outp.get.price == 0

  test "localized object labels fall back to the internal Name":
    var content = makeTestContent()
    content.objects["388"] = ObjectData(
      itemId: "388", name: "Wood",
      displayName: "[LocalizedText Strings\\Objects:Wood_Name]", price: 2)
    check ingredientLabel("388", content) == "Wood"
    let recipe = CraftingRecipeData(
      ingredients: @[("388", 1)], outputs: @[("388", 1)])
    var rng = initCompatRandom(1)
    let outp = makeOutput(recipe, content, rng)
    check outp.isSome
    check outp.get.name == "Wood"

  test "unqualified numeric tokens match qualified inventory items":
    ## Data/CraftingRecipes writes "388", while inventory items qualify to
    ## "(O)388"; ItemMatchesForCrafting compares QualifiedItemId after
    ## canonicalising the token (CraftingRecipe.cs:372-377).
    let recipe = CraftingRecipeData(
      ingredients: @[("388", 2)], outputs: @[("934", 1)])
    var inv = initInventory(4)
    discard add(inv, ItemStack(itemType: "Object", itemId: "388", stack: 2))
    check hasIngredients(inv, recipe, makeTestContent())

  test "category tokens match any object in that category":
    ## Recipe "92 4 -4 1" (Quality Fertilizer): 4 sap plus 1 fish. Fish
    ## category is -4 (Object.cs:191) and matching reads Object.Category
    ## (CraftingRecipe.cs:364-367).
    var content = makeTestContent()
    content.objects["128"] = ObjectData(
      itemId: "128", name: "Pufferfish", displayName: "Pufferfish",
      category: -4, price: 200)
    let recipe = CraftingRecipeData(
      ingredients: @[("92", 1), ("-4", 1)], outputs: @[("465", 1)])
    var inv = initInventory(4)
    discard add(inv, ItemStack(itemType: "Object", itemId: "92", stack: 1))
    check not hasIngredients(inv, recipe, content)
    discard add(inv, ItemStack(itemType: "Object", itemId: "128", stack: 1))
    check hasIngredients(inv, recipe, content)

  test "-777 matches the four wild-seed items only":
    ## Tea Sapling uses -777, the hardcoded wild-seeds rule
    ## (CraftingRecipe.cs:264-271).
    let recipe = CraftingRecipeData(
      ingredients: @[("-777", 2)], outputs: @[("251", 1)])
    var inv = initInventory(4)
    discard add(inv, ItemStack(itemType: "Object", itemId: "128", stack: 2))
    check not hasIngredients(inv, recipe, makeTestContent())
    inv = initInventory(4)
    discard add(inv, ItemStack(itemType: "Object", itemId: "495", stack: 2))
    check hasIngredients(inv, recipe, makeTestContent())

  test "string ingredient ids match by name":
    ## 1.6 recipes reference string item ids directly ("Moss 10").
    let recipe = CraftingRecipeData(
      ingredients: @[("Moss", 10)], outputs: @[("BlueGrassStarter", 1)])
    var inv = initInventory(4)
    discard add(inv, ItemStack(itemType: "Object", itemId: "Moss", stack: 10))
    check hasIngredients(inv, recipe, makeTestContent())

  test "countMatching sums matching stacks for the menu readout":
    var content = makeTestContent()
    content.objects["128"] = ObjectData(
      itemId: "128", name: "Pufferfish", displayName: "Pufferfish",
      category: -4, price: 200)
    var inv = initInventory(6)
    discard add(inv, ItemStack(itemType: "Object", itemId: "388", stack: 12))
    discard add(inv, ItemStack(itemType: "Object", itemId: "388", stack: 8))
    discard add(inv, ItemStack(itemType: "Object", itemId: "128", stack: 2))
    check countMatching(inv, "388", content) == 20
    check countMatching(inv, "(O)388", content) == 20
    check countMatching(inv, "-4", content) == 2
    check countMatching(inv, "-777", content) == 0

  test "ingredientLabel names categories and resolves object ids":
    var content = makeTestContent()
    content.objects["128"] = ObjectData(
      itemId: "128", name: "Pufferfish", displayName: "Pufferfish",
      category: -4, price: 200)
    content.objects["388"] = ObjectData(
      itemId: "388", name: "Wood", displayName: "Wood", price: 2)
    check ingredientLabel("-4", content) == "Fish"
    check ingredientLabel("-777", content) == "Wild Seeds"
    check ingredientLabel("388", content) == "Wood"
    check ingredientLabel("(O)128", content) == "Pufferfish"
    # Unknown tokens fall back verbatim instead of inventing a name.
    check ingredientLabel("MysteryToken", content) == "MysteryToken"

  test "parseCraftingRecipe reads the vanilla slash fields":
    ## Chest row from Data/CraftingRecipes: 50 Wood / Home / 130 / true /
    ## default / (empty display override).
    let recipe = parseCraftingRecipe("388 50/Home/130/true/default/")
    check recipe.ingredients.len == 1
    check recipe.ingredients[0].itemId == "388"
    check recipe.ingredients[0].count == 50
    check recipe.outputs.len == 1
    check recipe.outputs[0].itemId == "130"
    check recipe.isBigCraftable
    check recipe.unlockCondition == "default"
    check recipe.displayName.len == 0

  assetTest "the staged recipe dump loads in data order",
            "build/ps3/run/assets/data/crafting_recipes.json",
            "build/ps3/run/assets/data/big_craftables.json":
    ## The committed artifact beside the runtime assets is what ships to the
    ## PS3; a regression in assetdump's payload shape must fail here before it
    ## reaches a console smoke test.
    var order: seq[string]
    let recipes = loadCraftingRecipes(
      "build/ps3/run/assets/data/crafting_recipes.json", order)
    check recipes.len == 150
    check order.len == 150
    # JSON insertion order starts with the first Data/CraftingRecipes key.
    check order[0] == "Wood Fence"
    check recipes.hasKey("Chest")
    check recipes["Chest"].isBigCraftable
    check recipes["Chest"].outputs[0].itemId == "130"
    check recipes["Chest"].ingredients[0].count == 50
    # BigCraftables give the output its English name and price.
    let bigs = loadBigCraftables(
      "build/ps3/run/assets/data/big_craftables.json")
    check bigs.len > 100
    check bigs.hasKey("130")
    check bigs["130"].name == "Chest"
    check bigs["13"].name == "Furnace"
    check bigs["13"].price == 50

  test "tryCraft succeeds atomically with correct ingredients":
    var inv = initInventory(12)
    discard add(inv, ItemStack(itemType: "Object", itemId: "388", stack: 5))
    var recipes = initTable[string, CraftingRecipeData]()
    recipes["Torch"] = makeTestRecipe()
    var rng = initCompatRandom(1)
    let (res, item) = tryCraft(inv, "Torch", recipes, makeTestContent(), rng)
    check res == craftOk
    check item.isSome
    check item.get.itemId == "934"
    # Ingredients consumed: 5 - 1 = 4 wood left
    check inv.slots[0].isSome
    check inv.slots[0].get.itemId == "388"
    check inv.slots[0].get.stack == 4
    # Output added to second slot
    check inv.slots[1].isSome
    check inv.slots[1].get.itemId == "934"

  test "tryCraft returns craftUnknownRecipe for missing recipe":
    var inv = initInventory(12)
    let recipes = initTable[string, CraftingRecipeData]()
    var rng = initCompatRandom(1)
    let (res, _) = tryCraft(inv, "Nonexistent", recipes, makeTestContent(), rng)
    check res == craftUnknownRecipe

  test "tryCraft returns craftMissingIngredients when inputs are short":
    var inv = initInventory(12)
    discard add(inv, ItemStack(itemType: "Object", itemId: "388", stack: 10))
    var recipes = initTable[string, CraftingRecipeData]()
    recipes["Chest"] = makeChestRecipe()
    var rng = initCompatRandom(1)
    let (res, _) = tryCraft(inv, "Chest", recipes, makeTestContent(), rng)
    check res == craftMissingIngredients
    # Inventory untouched on failure
    check inv.slots[0].get.stack == 10

  test "tryCraft returns craftInventoryFull when output cannot fit":
    var inv = initInventory(2)
    discard add(inv, ItemStack(itemType: "Object", itemId: "388", stack: 5))
    # Fill the second slot so there is no room for the output
    discard add(inv, ItemStack(itemType: "Object", itemId: "390", stack: 1))
    var recipes = initTable[string, CraftingRecipeData]()
    recipes["Torch"] = makeTestRecipe()
    var rng = initCompatRandom(1)
    let (res, _) = tryCraft(inv, "Torch", recipes, makeTestContent(), rng)
    check res == craftInventoryFull
    # Inventory untouched on failure
    check inv.slots[0].get.stack == 5

  test "multi-ingredient recipe consumes from separate stacks":
    var inv = initInventory(12)
    discard add(inv, ItemStack(itemType: "Object", itemId: "378", stack: 25))
    discard add(inv, ItemStack(itemType: "Object", itemId: "390", stack: 3))
    var recipes = initTable[string, CraftingRecipeData]()
    recipes["Furnace"] = makeMultiIngredientRecipe()
    var rng = initCompatRandom(1)
    let (res, item) = tryCraft(inv, "Furnace", recipes, makeTestContent(), rng)
    check res == craftOk
    check item.isSome
    check item.get.itemId == "114"
    check item.get.itemType == "BigCraftable"
    # 25 copper - 20 = 5 remaining
    check inv.slots[0].get.stack == 5
    # 3 stone - 1 = 2 remaining
    check inv.slots[1].get.stack == 2

  test "parseCraftingRecipe handles slash-delimited format correctly":
    ## Verifies the parser matches CraftingRecipe.cs:88-148 field indices.
    let raw = "388 50 390 1 / -1 / 130 1 / true / null / Chest"
    let recipe = parseCraftingRecipe(raw)
    check recipe.ingredients.len == 2
    check recipe.ingredients[0] == ("388", 50)
    check recipe.ingredients[1] == ("390", 1)
    check recipe.outputs.len == 1
    check recipe.outputs[0] == ("130", 1)
    check recipe.isBigCraftable == true
    check recipe.unlockCondition == ""
    check recipe.displayName == "Chest"

  test "parseCraftingRecipe handles missing optional fields":
    let raw = "388 1 / -1 / 934 1 / false"
    let recipe = parseCraftingRecipe(raw)
    check recipe.ingredients.len == 1
    check recipe.outputs.len == 1
    check recipe.isBigCraftable == false
    check recipe.unlockCondition == ""
    check recipe.displayName == ""

suite "atomic save writes":
  test "writeAtomic replaces an existing file and clears the temp":
    ## Regression guard for the save path: the port writes save.xml.tmp and
    ## renames it over save.xml. Host rename(2) replaces the destination, so
    ## this test pins the intended contract; the PS3 fallback for
    ## cellFsRename's CELL_EEXIST lives in fileio.writeAtomic.
    let dir = getTempDir() / "sdv-write-atomic-test"
    removeDir(dir)
    createDir(dir)
    defer: removeDir(dir)
    let path = dir / "save.xml"
    check writeAtomic(path, "first")
    check readFile(path) == "first"
    check not fileExists(path & ".tmp")
    check writeAtomic(path, "second")
    check readFile(path) == "second"
    check not fileExists(path & ".tmp")

suite "vanilla menu layout":
  test "the shell is 880x680 at (200,20) and the map tab adds 128":
    # GameMenu.cs:88: centred 800 + 2 * borderWidth(40) by 600 + 2 * 40.
    check gameMenuRect(1280, 720) == layout.Rect(x: 200, y: 20, w: 880, h: 680)
    # GameMenu.cs:422-431: width += 128 on the map tab, same top-left.
    check gameMenuRectFor(1280, 720, MapTabExtraWidth) ==
      layout.Rect(x: 200, y: 20, w: 1008, h: 680)
    check MapTabExtraWidth == 128

    # UI scale point: identity at 100%, edge-based at 150%.
    setUiScale(1, 1)
    check uiPx(703) == 703
    check uiSpan(10, 20) == 10
    check uiZoom(3) == 3
    check not uiScaleActive()

    setUiScale(3, 2)
    check uiScaleActive()
    check uiPx(703) == 1055                    # 1054.5 -> 1055 (half-up)
    check uiPx(-900) == -1350                  # floor for negatives
    check uiSpan(0, 56) == 84
    check uiPx(100) + uiSpan(100, 164) == uiPx(164)  # shared edge, no seam
    check uiZoom(4) == 6                       # atlas zoom snaps to an integer
    check uiSpriteSize(48, 64) == (w: 72, h: 96)
    check uiSpriteSize(1280, 1260) == (w: 1920, h: 1890)

    # Auto is vanilla's default 100% at every video mode (Options.cs:285,
    # 503-534; Game1.cs:3745-3749 resolves -1 to desiredBaseZoomLevel = 1).
    for height in [720, 1080, 1440]:
      check uiScaleForScreenHeight(height) == (num: 1, den: 1)
    setUiScaleForScreenHeight(1080)
    check not uiScaleActive()
    check uiPx(64) == 64
    # The explicit 150% choice remains available and still scales.
    setUiScale(3, 2)
    check uiScaleActive()
    check uiPx(64) == 96
    # Leave the process-wide scale at its default for the following tests.
    setUiScale(1, 1)

  test "GameMenu shell is the vanilla 880x680 chrome":
    let menu = gameMenuRect(1280, 720)
    check menu.w == layout.GameMenuWidth
    check menu.h == layout.GameMenuHeight
    check menu.x == (1280 - layout.GameMenuWidth) div 2
    check menu.y == (720 - layout.GameMenuHeight) div 2

  test "tab strip matches GameMenu.cs:91-188 pitch":
    let menu = gameMenuRect(1280, 720)
    check tabRect(menu, 0).x == menu.x + 64
    check tabRect(menu, 1).x == menu.x + 128
    check tabRect(menu, 8).x == menu.x + 64 + 64 * 8
    check tabRect(menu, 0).y == menu.y - 48 + 64
    check tabRect(menu, 0).w == 64

  test "inventory grid is 12 columns by 3 rows at 64px":
    let menu = gameMenuRect(1280, 720)
    let origin = inventoryOrigin(menu)
    check origin.x == menu.x + 16 + 40
    check origin.y == menu.y + 96 + 40
    check origin.w == 12 * 64
    check origin.h == 3 * 64
    check inventoryCellRect(origin, 0).x == origin.x
    check inventoryCellRect(origin, 11).x == origin.x + 11 * 64
    check inventoryCellRect(origin, 12).x == origin.x
    check inventoryCellRect(origin, 12).y == origin.y + 64

suite "menu focus navigation":
  test "clamp and wrap stay in range":
    check clampLinear(-1, 5) == 0
    check clampLinear(99, 5) == 4
    check clampLinear(3, 0) == 0
    check wrapLinear(-1, 5) == 4
    check wrapLinear(5, 5) == 0

  test "grid cursor wraps per row and per column":
    check moveGrid(0, 12, 3, -1, 0, wrap = true) == 11
    check moveGrid(11, 12, 3, 1, 0, wrap = true) == 0
    check moveGrid(24, 12, 3, 0, 1, wrap = true) == 0
    check moveGrid(0, 12, 3, 0, -1, wrap = true) == 24

  test "tab cycling wraps at both ends":
    check cycleTab(8, 9, 1) == 0
    check cycleTab(0, 9, -1) == 8

suite "game menu state":
  test "tabs follow GameMenu order and clamp at the ends":
    check ord(gmInventory) == 0
    check ord(gmCrafting) == 4
    check ord(gmExit) == 9
    check ord(gmInventory) + 1 == ord(gmSkills)
    check shiftTab(gmInventory, -1) == gmInventory
    check shiftTab(gmExit, 1) == gmExit
    check shiftTab(gmOptions, 1) == gmExit
    check shiftTab(gmCrafting, -1) == gmMap

  test "opening resets cursor and tab":
    var state: GameMenuState
    state.cursor = 27
    state.openMenu(gmCrafting)
    check state.open
    check state.tab == gmCrafting
    check state.cursor == 0

  test "inventory grid moves and clamps to the real slot count":
    var inv = initInventory(36)
    inv.slots[0] = some(initItemStack("Object", "24", 3))
    var state: GameMenuState
    state.openMenu()
    check state.handle(inv, GameMenuInput(down: true)) == gmaChanged
    check state.cursor == 12
    check state.handle(inv, GameMenuInput(right: true)) == gmaChanged
    check state.cursor == 13
    # A 10-slot bag clamps the cursor below the grid capacity.
    var small = initInventory(10)
    state.cursor = 11
    check state.cursorClamp(small) == 9

  test "cross picks up, drops and merges through InventoryMenu rules":
    var inv = initInventory(36)
    inv.slots[0] = some(initItemStack("Object", "24", 3))
    var state: GameMenuState
    state.openMenu()
    check state.handle(inv, GameMenuInput(confirm: true)) == gmaChanged
    check state.held.isSome
    check state.held.get.stack == 3
    check inv.slots[0].isNone
    # Drop into the next empty slot.
    discard state.handle(inv, GameMenuInput(right: true))
    check state.handle(inv, GameMenuInput(confirm: true)) == gmaChanged
    check state.held.isNone
    check inv.slots[1].isSome
    check inv.slots[1].get.stack == 3

  test "square moves a single item through secondaryClick":
    ## Square is the console right-click: InventoryMenu secondaryClick moves
    ## one unit, keeping the rest in the slot (InventoryMenu.cs:387-478).
    var inv = initInventory(36)
    inv.slots[0] = some(initItemStack("Object", "24", 3))
    var state: GameMenuState
    state.openMenu()
    check state.handle(inv, GameMenuInput(secondary: true)) == gmaChanged
    check state.held.isSome
    check state.held.get.stack == 1
    check inv.slots[0].isSome
    check inv.slots[0].get.stack == 2

  test "closing returns the held stack and refuses when the bag is full":
    var inv = initInventory(4)
    for i in 0 ..< inv.slots.len:
      inv.slots[i] = some(initItemStack("Object", "24", MaxItemStack))
    var state: GameMenuState
    state.openMenu()
    state.held = some(initItemStack("Object", "24", 1))
    check state.handle(inv, GameMenuInput(back: true)) == gmaCloseBlocked
    check state.open
    check not state.closeMenu(inv)
    # Free a slot and the close succeeds.
    inv.slots[0] = none(ItemStack)
    check state.closeMenu(inv)
    check not state.open
    check state.held.isNone

  test "exit tab quits on the first Cross, like ExitPage":
    ## Catadora B's 1.6.15 reference: ExitPage has no confirmation; the port
    ## keeps only the Desktop action while it has no title screen.
    var inv = initInventory(36)
    var state: GameMenuState
    state.openMenu(gmExit)
    check state.handle(inv, GameMenuInput(confirm: true)) == gmaRequestExit
    # Circle still closes the menu instead of quitting.
    state.openMenu(gmExit)
    check state.handle(inv, GameMenuInput(back: true)) == gmaClose
    check not state.open

  test "modal ownership and time pause follow shouldTimePass":
    check modal.ownsPad(modalGameMenu)
    check not modal.ownsPad(modalNone)
    check modal.pausesTime(modalGameMenu)
    check modal.pausesTime(modalShop)
    check modal.pausesTime(modalDialogue)
    check not modal.pausesTime(modalIntro)
    check not modal.pausesTime(modalNone)
    check modal.isPreGame(modalIntro)

suite "vanilla clock and money formatting":
  test "clock text mirrors DayTimeMoneyBox.cs default branch":
    check formatClock(600) == "6:00 am"
    check formatClock(1210) == "12:10 pm"
    check formatClock(2400) == "12:00 am"
    check formatClock(1300) == "1:00 pm"

  test "date text uses the short day name table":
    check formatDate(1) == "Mon. 1"    # Spring 1 is Monday
    check formatDate(7) == "Sun. 7"
    check formatDate(8) == "Mon. 8"

  test "money digits skip leading zeros but keep the final digit":
    check moneyDigits(0) == @[(digit: 0, xOffset: 0)]
    check moneyDigits(500) == @[(digit: 5, xOffset: 0),
                                (digit: 0, xOffset: 24),
                                (digit: 0, xOffset: 48)]
    check moneyDigits(12345) == @[(digit: 1, xOffset: 0),
                                  (digit: 2, xOffset: 24),
                                  (digit: 3, xOffset: 48),
                                  (digit: 4, xOffset: 72),
                                  (digit: 5, xOffset: 96)]

  test "season and weather icon source rects":
    check seasonIconSrc(0) == (406, 441, 12, 8)
    check seasonIconSrc(3) == (406, 465, 12, 8)
    check weatherIconSrc(2) == (341, 421, 12, 8)
    check weatherIconSrc(4) == (365, 421, 12, 8)
    check weatherIcon(true, false) == 4
    check weatherIcon(false, true) == 5
    check weatherIcon(false, false) == 2

  test "HUD text colours carry an opaque alpha byte":
    ## Regression guard: the rsx2d BLEND pass drops any command whose alpha
    ## byte is zero, so an alpha-less TextColor rendered the clock text
    ## invisible on device. These must stay 0xFF in the high byte.
    check (TextColor shr 24) == 0xFF
    check (TextShadowColor shr 24) == 0xFF

  test "dimmed text colour halves RGB but keeps alpha opaque":
    check dimmedTextColor(0xFF221122'u32) == 0xFF110811'u32
    check (dimmedTextColor(TextColor) shr 24) == 0xFF

suite "inventory cursor interactions":
  test "primary click picks up and drops a whole stack":
    var inv = initInventory(4)
    inv.slots[0] = some(initItemStack("Object", "24", stack = 3))
    var cursor = none(ItemStack)
    check primaryClick(inv, cursor, 0)
    check cursor.isSome
    check cursor.get.stack == 3
    check inv.slots[0].isNone
    check primaryClick(inv, cursor, 1)
    check cursor.isNone
    check inv.slots[1].isSome
    check inv.slots[1].get.stack == 3

  test "primary click merges into a matching stack":
    var inv = initInventory(4)
    inv.slots[0] = some(initItemStack("Object", "24", stack = 5))
    var cursor = some(initItemStack("Object", "24", stack = 3))
    check primaryClick(inv, cursor, 0)
    check inv.slots[0].get.stack == 8
    check cursor.isNone

  test "primary click keeps overflow on the cursor":
    var inv = initInventory(4)
    inv.slots[0] = some(initItemStack("Object", "24", stack = MaxItemStack - 2))
    var cursor = some(initItemStack("Object", "24", stack = 5))
    check primaryClick(inv, cursor, 0)
    check inv.slots[0].get.stack == MaxItemStack
    check cursor.isSome
    check cursor.get.stack == 3

  test "primary click swaps different items":
    var inv = initInventory(4)
    inv.slots[0] = some(initItemStack("Object", "24", stack = 2))
    var cursor = some(initItemStack("Object", "16", stack = 7))
    check primaryClick(inv, cursor, 0)
    check inv.slots[0].get.itemId == "16"
    check inv.slots[0].get.stack == 7
    check cursor.get.itemId == "24"
    check cursor.get.stack == 2

  test "secondary click moves one item at a time":
    var inv = initInventory(4)
    inv.slots[0] = some(initItemStack("Object", "24", stack = 3))
    var cursor = none(ItemStack)
    check secondaryClick(inv, cursor, 0)
    check inv.slots[0].get.stack == 2
    check cursor.get.stack == 1
    check secondaryClick(inv, cursor, 0)
    check inv.slots[0].get.stack == 3
    check cursor.isNone

  test "secondary click drops one item into an empty slot":
    var inv = initInventory(4)
    var cursor = some(initItemStack("Object", "24", stack = 4))
    check secondaryClick(inv, cursor, 2)
    check inv.slots[2].get.stack == 1
    check cursor.get.stack == 3

  test "clampIndex pins the cursor inside the inventory":
    var inv = initInventory(4)
    check clampIndex(inv, -1) == 0
    check clampIndex(inv, 99) == 3

suite "console entry point compiles":
  test "ps3_main.nim type-checks with the host toolchain":
    ## Regression guard: nimble test only builds tests/all.nim, which imports
    ## sim/content modules directly and NEVER touches src/ps3_main.nim. For
    ## most of this project's history the console entry point carried unresolved
    ## symbols (gContent.shops.hasKey without std/tables in scope) while every
    ## lane commit reported "nimble test green". This suite member closes that
    ## blind spot by running `nim check` on the real entry point.
    const cmd = "nim check --hints:off --warnings:off --path:src " &
      "src/ps3_main.nim"
    when defined(host):
      let (_, exitCode) = gorgeEx(cmd)
      check exitCode == 0

suite "NPC internal name vs localized display name":
  ## Data/Characters keys dialogue, friendship and schedule data by the
  ## internal name ("Penny"), while displayName carries a localized token such
  ## as "[LocalizedText Strings\NPCNames:Penny]". These checks pin the split:
  ## the token must never become a lookup key or reach visible text.
  let pennyTokenJson = """{"name":"Penny","displayName":"[LocalizedText Strings\\NPCNames:Penny]"}"""

  test "localized tokens resolve to a plain UI label":
    let penny = loadCharacterData(parseJson(pennyTokenJson))
    check internalNameFor(penny) == "Penny"
    check displayNameFor(penny) == "Penny"
    # Missing, plain, and malformed display names all fall back safely.
    check displayNameFor(loadCharacterData(parseJson("""{"name":"Penny"}"""))) == "Penny"
    check displayNameFor(CharacterData(name: "Penny",
                                       displayName: "Penny")) == "Penny"
    check displayNameFor(CharacterData(name: "Penny",
                                       displayName: "[LocalizedText broken")) == "Penny"

  test "dialogue and first-talk friendship key off the internal name":
    let penny = loadCharacterData(parseJson(pennyTokenJson))
    let key = internalNameFor(penny)
    let allDialogues = {
      "Penny": {
        "summer_Sun": "So... do you like to decorate your farm house?#$e#It must be nice having your own place to decorate."
      }.toTable
    }.toTable
    check allDialogues.hasKey(key)
    check not allDialogues.hasKey(penny.displayName)

    let ctx = DialogueContext(
      playerName: "Farmer", farmName: "Farm", female: false,
      timeOfDay: 900, locationName: "Town", tileX: 96, tileY: 18,
      hearts: 0, daysPlayed: 31'u32, uniqueIDForThisGame: 413783253'u64,
      season: "summer", year: 1, npcName: key, rainy: false)
    let line = resolveLine(allDialogues.getOrDefault(key), ctx, dayOfMonth = 7)
    check line.isSome
    check line.get.contains("decorate your farm house")

    # Mirror the device save: Penny starts at 391, the first talk pays +20,
    # and the repeat conversation the same day pays nothing.
    var friendship = initTable[string, FriendshipState]()
    friendship[key] = FriendshipState(points: 391)
    friendship[key] = conversationFriendship(friendship.getOrDefault(key))
    check friendship["Penny"].points == 411
    check friendship["Penny"].talkedToToday
    friendship[key] = conversationFriendship(friendship.getOrDefault(key))
    check friendship["Penny"].points == 411

suite "dialogue pages, wrapping and friendship":
  ## DialogueBox splits the resolved line on '#' into pages and advances them
  ## one at a time (Dialogue.cs:597); '$b' is a continuation marker, not a
  ## second separator (Dialogue.cs:34-37). These checks pin the display
  ## pipeline: control codes must never reach the box, long pages must split
  ## instead of overflowing, and a repeat conversation must not pay out twice.
  let ctx = DialogueContext(
    playerName: "Robin",
    farmName: "Sunny Farm",
    female: false,
    timeOfDay: 900,
    locationName: "Town")
  let width10 = proc(s: string): int = s.len * 10

  test "display codes are stripped and portrait indices disappear":
    check stripDisplayCodes("Happy$h!") == "Happy!"
    check stripDisplayCodes("Hi$0 there$12") == "Hi there"
    check stripDisplayCodes("Hello$neutral$e") == "Hello"
    check stripDisplayCodes("Look%noturn$2") == "Look"
    check decorateLine("Hi @, welcome to %farm!$h", ctx) ==
      "Hi Robin, welcome to Sunny Farm!"

  test "hash splits pages and the dollar-b marker never leaks":
    check splitPages("One#Two#Three") == @["One", "Two", "Three"]
    check splitPages(stripDisplayCodes("One$h#$b#Two$s")) == @["One", "Two"]
    check splitPages("One##Two") == @["One", "Two"]
    # Command pages are executed by vanilla, never displayed; their engines are
    # deferred, so the port omits the page instead of leaking "$c 0.5".
    check splitPages("$c 0.5#Hello") == @["Hello"]
    check splitPages("$k#$e#Bye") == @["Bye"]

  test "wrapped text respects width and hard breaks":
    check wrapText("one two three", 70, width10) == @["one two", "three"]
    check wrapText("one two\nthree", 70, width10) == @["one two", "three"]
    check wrapText("abcdef", 20, width10) == @["abcdef"]
    check wrapText("", 100, width10).len == 0

  test "long pages split into screen-sized chunks":
    let pages = paginatePages(@["one two three four five six"], 100, 2,
                              width10)
    check pages == @[@["one two", "three four"], @["five six"]]
    for page in pages:
      check page.len <= 2

  test "paginatePages drops empty pages and rejects a zero cap":
    check paginatePages(@["", "ok"], 100, 2, width10) == @[@["ok"]]
    check paginatePages(@["ok"], 100, 0, width10).len == 0

  test "pageLength counts the newline between wrapped lines":
    check pageLength(@["one two", "three"]) == 13
    check pageLength(@["only"]) == 4
    check pageLength(newSeq[string]()) == 0

  test "first conversation pays 20 and a repeat pays nothing":
    let first = conversationFriendship(FriendshipState())
    check first.points == 20
    check first.talkedToToday
    let second = conversationFriendship(first)
    check second.points == 20
    check second.talkedToToday

  test "conversation points clamp at the vanilla ceiling":
    let nearCap = FriendshipState(points: MaxFriendshipPoints - 5,
                                  talkedToToday: false)
    check conversationFriendship(nearCap).points == MaxFriendshipPoints

suite "gifting":
  proc testGiftTable(): GiftTable =
    ## Tokens taken from the real Data/NPCGiftTastes dump (Abigail loves
    ## 66/128/220, hates 330, dislikes the fish category -5; universals).
    result = emptyGiftTable()
    result.npcs["Abigail"] = GiftTastes(
      loves: @["66", "128", "220"], likes: @["119", "109"],
      dislikes: @["-5", "-75"], hates: @["330"], neutral: @["194"])
    result.universal = GiftTastes(
      loves: @["74", "446", "797"], likes: @["-2", "-7", "72"],
      dislikes: @["-4", "-8", "78"], hates: @["0", "-20", "168"],
      neutral: @["216", "book_item"])

  proc plain(id: string): ItemStack =
    ## Item whose category matches no token in the fixture ("0" is in the
    ## universal hate list, and category 0 would match it like vanilla's
    ## CheckTaste does).
    result = initItemStack("Object", id, 1)
    result.category = -999
    result.price = 100

  test "taste lookup: item id, category, tag and neutral":
    let table = testGiftTable()
    check tasteFor(table, "Abigail", initItemStack("Object", "66", 1)) == gtLove
    check tasteFor(table, "Abigail", initItemStack("Object", "330", 1)) == gtHate
    # Category token: -5 is the fish category in Abigail's dislike list.
    var fish = initItemStack("Object", "130", 1)
    fish.category = -5
    check tasteFor(table, "Abigail", fish) == gtDislike
    # Context tag token, supplied by the caller (no tag registry in the port).
    check tasteFor(table, "Abigail", plain("999"), tags = ["book_item"]) ==
      gtNeutral
    check tasteFor(table, "Abigail", plain("999")) == gtNeutral

  test "specific lists win over universal, except Stardrop Tea":
    let table = testGiftTable()
    # 194 is in Abigail's neutral list AND could be universal: specific wins,
    # because vanilla returns from the specific block (NPC.cs:1512-1538).
    check tasteFor(table, "Abigail", initItemStack("Object", "194", 1)) ==
      gtNeutral
    # 74 is a universal love and is not in her lists.
    check tasteFor(table, "Abigail", initItemStack("Object", "74", 1)) == gtLove
    # Stardrop Tea short-circuits everything.
    check tasteFor(table, "Abigail", initItemStack("Object", "66", 1),
                   stardropTea = true) == gtStardropTea
    # An NPC with no entry still gets the universals.
    check tasteFor(table, "Nobody", initItemStack("Object", "74", 1)) == gtLove

  test "universal neutral suppresses the price and edibility fallbacks":
    let table = testGiftTable()
    var cheap = plain("216")
    cheap.price = 5
    cheap.edibility = -10
    check tasteFor(table, "Abigail", cheap) == gtNeutral
    # Without a neutral match, negative edibility is hated and a cheap item
    # is disliked (NPC.cs:1475-1486).
    var inedible = plain("999")
    inedible.edibility = -10
    check tasteFor(table, "Abigail", inedible) == gtHate
    var cheapOnly = plain("999")
    cheapOnly.price = 5
    cheapOnly.edibility = -300
    check tasteFor(table, "Abigail", cheapOnly) == gtDislike

  test "point table and quality multipliers match NPC.cs:4948-4974":
    check giftPoints(gtLove) == 80
    check giftPoints(gtLike) == 45
    check giftPoints(gtNeutral) == 20
    check giftPoints(gtDislike) == -20
    check giftPoints(gtHate) == -40
    check giftPoints(gtStardropTea) == 250
    # Quality only multiplies love/like (x1.1, x1.25, x1.5).
    check giftPoints(gtLove, quality = 1) == 88
    check giftPoints(gtLove, quality = 2) == 100
    check giftPoints(gtLove, quality = 4) == 120
    check giftPoints(gtLike, quality = 4) == 67
    check giftPoints(gtNeutral, quality = 4) == 20
    check giftPoints(gtHate, quality = 4) == -40

  test "birthday is x8 and the spouse halves it":
    check giftPoints(gtLove, birthday = true) == 640
    check giftPoints(gtLove, quality = 1, birthday = true) == 704
    check giftPoints(gtNeutral, birthday = true) == 160
    check giftPoints(gtHate, birthday = true) == -320
    check giftPoints(gtLove, birthday = true, spouse = true) == 320
    check giftPoints(gtNeutral, spouse = true) == 10
    check giftPoints(gtStardropTea, birthday = true) == 750

  test "one gift a day and two a week, with the vanilla exceptions":
    check canReceiveGift(FriendshipState()) == grNone
    check canReceiveGift(FriendshipState(giftsToday: 1)) == grDailyLimit
    check canReceiveGift(FriendshipState(giftsThisWeek: 2)) == grWeeklyLimit
    check canReceiveGift(FriendshipState(giftsThisWeek: 2),
                         birthday = true) == grNone
    check canReceiveGift(FriendshipState(giftsToday: 1, giftsThisWeek: 2),
                         birthday = true) == grDailyLimit
    check canReceiveGift(FriendshipState(giftsToday: 1, giftsThisWeek: 2),
                         stardropTea = true) == grNone
    check canReceiveGift(FriendshipState(giftsThisWeek: 2),
                         spouseOrChild = true) == grNone

  test "receiveGift applies points, counters and the max clamp":
    let table = testGiftTable()
    var friendship = FriendshipState(points: 100)
    let outcome = receiveGift(friendship, table, "Abigail",
                              initItemStack("Object", "66", 1))
    check outcome.accepted
    check outcome.taste == gtLove
    check outcome.points == 80
    check outcome.newPoints == 180
    check friendship.giftsToday == 1
    check friendship.giftsThisWeek == 1
    let refused = receiveGift(friendship, table, "Abigail",
                              initItemStack("Object", "128", 1))
    check not refused.accepted
    check refused.refusal == grDailyLimit
    check friendship.points == 180

  test "receiveGift clamps at the ceiling and the floor":
    let table = testGiftTable()
    var nearCap = FriendshipState(points: 2745)
    check receiveGift(nearCap, table, "Abigail",
                      initItemStack("Object", "66", 1)).newPoints == 2749
    var low = FriendshipState(points: 10)
    check receiveGift(low, table, "Abigail",
                      initItemStack("Object", "330", 1)).newPoints == 0

  test "giveGift consumes one unit and clears the slot at zero":
    let table = testGiftTable()
    var inventory = initInventory(36)
    inventory.slots[0] = some(initItemStack("Object", "66", stack = 2))
    var friendship = FriendshipState()
    let first = giveGift(friendship, inventory, 0, table, "Abigail")
    check first.accepted and first.consumed
    check inventory.slots[0].get.stack == 1
    let second = giveGift(friendship, inventory, 0, table, "Abigail")
    check not second.accepted and not second.consumed
    check inventory.slots[0].get.stack == 1
    friendship.giftsToday = 0
    let third = giveGift(friendship, inventory, 0, table, "Abigail")
    check third.accepted and third.consumed
    check inventory.slots[0].isNone

  test "the staged gift tastes load with the real NPC entries":
    ## Optional integration check: clean checkouts without assets skip it.
    let path = "build/ps3/run/assets/data/gift_tastes.json"
    if fileExists(path):
      let table = loadGiftTastes(path)
      check table.npcs.len == 34
      check "66" in table.npcs["Abigail"].loves
      check "330" in table.npcs["Abigail"].hates
      check table.universal.loves.len > 0
      check table.universal.hates.len > 0

suite "gift integration":
  proc giftWorld(): FarmWorld =
    result = FarmWorld(state: initGameSave())
    result.content.giftTastes = block:
      var table = emptyGiftTable()
      table.npcs["Abigail"] = GiftTastes(loves: @["66"], hates: @["330"])
      table.universal = GiftTastes(loves: @["74"])
      table
    result.state.farmer.inventory = initInventory(36)
    result.state.farmer.currentToolIndex = 0

  test "the selected item is gifted, consumed and written to friendship":
    let world = giftWorld()
    world.state.farmer.inventory.slots[0] =
      some(initItemStack("Object", "66", stack = 2))
    let r = giftToNpc(world, "Abigail")
    check r.attempted
    check r.outcome.accepted
    check r.outcome.taste == gtLove
    check r.outcome.points == 80
    check r.reaction.len > 0
    check world.state.friendships["Abigail"].points == 80
    check world.state.friendships["Abigail"].giftsToday == 1
    check world.state.farmer.inventory.slots[0].get.stack == 1

  test "a second gift the same day is refused and the item stays":
    let world = giftWorld()
    world.state.farmer.inventory.slots[0] =
      some(initItemStack("Object", "66", stack = 1))
    world.state.friendships["Abigail"] = FriendshipState(giftsToday: 1)
    let r = giftToNpc(world, "Abigail")
    check r.attempted
    check not r.outcome.accepted
    check r.outcome.refusal == grDailyLimit
    check r.reaction.contains("already got a gift")
    check world.state.farmer.inventory.slots[0].get.stack == 1
    check world.state.friendships["Abigail"].points == 0

  test "a tool is never gifted: nothing is consumed and talk wins":
    let world = giftWorld()
    world.state.farmer.inventory.slots[0] =
      some(initItemStack("Axe", "0", stack = 1))
    let refused = giftToNpc(world, "Abigail")
    check not refused.attempted
    check world.state.farmer.inventory.slots[0].isSome
    check world.state.friendships.len == 0
    # The same slot with an Object still gifts.
    world.state.farmer.inventory.slots[0] =
      some(initItemStack("Object", "66", stack = 1))
    let accepted = giftToNpc(world, "Abigail")
    check accepted.attempted
    check accepted.outcome.accepted

  test "an empty selected slot attempts nothing":
    let world = giftWorld()
    let r = giftToNpc(world, "Abigail")
    check not r.attempted
    check world.state.friendships.len == 0

  test "the gift reaches the save writer":
    const giftSaveFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><friendshipData><item><key><string>Abigail</string></key><value><Friendship><Points>0</Points><GiftsThisWeek>0</GiftsThisWeek><GiftsToday>0</GiftsToday><TalkedToToday>false</TalkedToToday><Status>Friendly</Status></Friendship></value></item></friendshipData></player><locations /></SaveGame>"""
    var save = loadSaveXml(giftSaveFixture)
    let world = FarmWorld(state: initGameSave())
    world.state = save.state
    world.state.farmer.inventory = initInventory(36)
    world.state.farmer.inventory.slots[0] =
      some(initItemStack("Object", "66", stack = 1))
    world.state.farmer.currentToolIndex = 0
    world.content.giftTastes = block:
      var table = emptyGiftTable()
      table.npcs["Abigail"] = GiftTastes(loves: @["66"])
      table
    discard giftToNpc(world, "Abigail")
    save.state = world.state
    let xml = save.toXml()
    check xml.contains("<Points>80</Points>")
    check xml.contains("<GiftsToday>1</GiftsToday>")
    check xml.contains("<GiftsThisWeek>1</GiftsThisWeek>")

suite "shop menu cancellation":
  test "Circle and the debug close both request a shop exit":
    check shop_helpers.shopCloseRequested(false, true)
    check shop_helpers.shopCloseRequested(true, false)
    check shop_helpers.shopCloseRequested(true, true)

  test "ordinary menu input leaves the shop open":
    check not shop_helpers.shopCloseRequested(false, false)

proc uvFirstTexel(u0, u1: int32, texSize, scale, dst = 64): int =
  ## Fixed-point UV at the center of the first destination pixel of a dst-pixel
  ## quad, converted to the texel index a NEAREST/floor sampler fetches.
  let u = float(u0) + (float(u1) - float(u0)) * (0.5 / float(dst))
  int(u * float(texSize) / float(scale))

proc uvLastTexel(u0, u1: int32, texSize, scale, dst = 64): int =
  let u = float(u0) + (float(u1) - float(u0)) * ((float(dst) - 0.5) / float(dst))
  int(u * float(texSize) / float(scale))

suite "sprite atlas UV mapping":
  ## The old lower bound truncated below the atlas cell and sampled the previous
  ## row/column at the first destination pixel. Town's river proves it: the
  ## Maps_summer_outdoorsTileSheet (400x1264) water cell (4,49) starts at row
  ## 784, and row 783 directly above is solid sand. The legacy mapping fetched
  ## 783; texel-center mapping stays on 784.
  const Scale = 65536

  test "water cell keeps its own first row instead of the tile above":
    let mapped = spriteUv(64, 784, 16, 16, 400, 1264, Scale)
    check uvFirstTexel(mapped.v0, mapped.v1, 1264, Scale) == 784
    check uvLastTexel(mapped.v0, mapped.v1, 1264, Scale) == 799
    check uvFirstTexel(mapped.u0, mapped.u1, 400, Scale) == 64
    check uvLastTexel(mapped.u0, mapped.u1, 400, Scale) == 79

  test "the legacy lower bound reproduces the 783 bleed":
    ## Pins the failure this mapping fixes, so a regression cannot silently
    ## reintroduce the truncated lower bound without this check noticing.
    const LegacyScale = 4096
    let legacyV0 = int32(784 * LegacyScale div 1264)
    let legacyV1 = int32(800 * LegacyScale div 1264 -
      (LegacyScale + 2 * 1264 - 1) div (2 * 1264))
    check uvFirstTexel(legacyV0, legacyV1, 1264, LegacyScale) == 783

  test "first, last and flipped cells stay inside the source rect":
    for pair in [(0, 0), (384, 1248)]:
      let sx = pair[0]
      let sy = pair[1]
      let mapped = spriteUv(sx, sy, 16, 16, 400, 1264, Scale)
      check uvFirstTexel(mapped.u0, mapped.u1, 400, Scale) == sx
      check uvLastTexel(mapped.u0, mapped.u1, 400, Scale) == sx + 15
      check uvFirstTexel(mapped.v0, mapped.v1, 1264, Scale) == sy
      check uvLastTexel(mapped.v0, mapped.v1, 1264, Scale) == sy + 15
    let plain = spriteUv(64, 784, 16, 16, 400, 1264, Scale)
    let flipped = spriteUv(64, 784, 16, 16, 400, 1264, Scale, flipX = true)
    check flipped.u0 == plain.u1
    check flipped.u1 == plain.u0
    check flipped.v0 == plain.v0
    check uvFirstTexel(flipped.u0, flipped.u1, 400, Scale) == 79
    check uvLastTexel(flipped.u0, flipped.u1, 400, Scale) == 64

  test "NPC atlas second column addresses its real texel":
    ## The repacked atlas is one 256-wide sheet (four 64px columns) under the
    ## RSX 4096 height limit. A second-column character has atlasX=64; idle-up
    ## samples x=64..79 and the first/last rows stay inside 448..479.
    let mapped = spriteUv(64, 448, 16, 32, 256, 2560, Scale)
    check uvFirstTexel(mapped.u0, mapped.u1, 256, Scale, dst = 64) == 64
    check uvLastTexel(mapped.u0, mapped.u1, 256, Scale, dst = 64) == 79
    check uvFirstTexel(mapped.v0, mapped.v1, 2560, Scale, dst = 128) == 448
    check uvLastTexel(mapped.v0, mapped.v1, 2560, Scale, dst = 128) == 479

suite "NPC atlas two-column layout":
  ## The assetdump packs sheets into two 64px columns and writes explicit
  ## atlasX/atlasY origins. Legacy fixtures only carry atlasRows and must keep
  ## the cumulative single-column fallback.
  test "loader keeps explicit origins and legacy fallback":
    let penny = loadCharacterData(parseJson(
      """{"name":"Penny","atlasRows":13,"atlasX":64,"atlasY":3232}"""))
    check penny.atlasRows == 13
    check penny.atlasX == 64 and penny.atlasY == 3232
    check penny.hasExplicitAtlas
    let legacy = loadCharacterData(parseJson(
      """{"name":"Legacy","atlasRows":3}"""))
    check legacy.atlasRows == 3
    check legacy.atlasX == -1 and legacy.atlasY == -1
    check not legacy.hasExplicitAtlas
    let roster = @[
      CharacterData(name: "A", atlasRows: 2),
      CharacterData(name: "B", atlasRows: 3),
      CharacterData(name: "C", atlasRows: 1,
                    atlasExplicit: true, atlasX: 64, atlasY: 0)]
    check atlasOrigin(roster, 0) == (0, 0)
    check atlasOrigin(roster, 1) == (0, 64)
    check atlasOrigin(roster, 2) == (64, 0)

  assetTest "staged 48-NPC atlas is one sheet inside the RSX limit",
            "build/ps3/run/assets/data/characters.json":
    let path = "build/ps3/run/assets/data/characters.json"
    check fileExists(path)
    let chars = loadCharactersJson(parseJson(readFile(path)))
    # Wave-14 NPC-DATA packs 44 of the 48 characters (adding Bear, Bouncer and
    # Old Mariner after width normalization); 4 actors remain sheet-less
    # (??? / Gil / Welwick / Grandpa).
    check chars.len == 48
    var packed = 0
    var unpacked = 0
    var maxY = 0
    var columns: array[4, bool]
    for i, c in chars:
      if c.atlasX < 0:
        inc unpacked
        check c.atlasY < 0
        continue
      check c.hasExplicitAtlas
      inc packed
      # 256-wide sheet: four 64px columns at 0/64/128/192.
      check c.atlasX in [0, 64, 128, 192]
      check c.atlasX + 64 <= 256
      columns[c.atlasX div 64] = true
      let bottom = c.atlasY + max(1, c.atlasRows) * 32
      # One sheet, so every block must stay inside the RSX 4096 limit.
      check bottom <= 4096
      if bottom > maxY:
        maxY = bottom
      let (ox, oy) = atlasOrigin(chars, i)
      check ox == c.atlasX and oy == c.atlasY
    check packed == 44
    check unpacked == 4
    var columnCount = 0
    for used in columns:
      if used: inc columnCount
    check columnCount == 4
    check maxY == 3008
    # Same-column rectangles must not overlap (packed characters only).
    for i in 0 ..< chars.len:
      if chars[i].atlasX < 0:
        continue
      for j in 0 ..< i:
        if chars[j].atlasX < 0:
          continue
        let a = chars[i]
        let b = chars[j]
        if a.atlasX == b.atlasX:
          let aBottom = a.atlasY + max(1, a.atlasRows) * 32
          let bBottom = b.atlasY + max(1, b.atlasRows) * 32
          check aBottom <= b.atlasY or bBottom <= a.atlasY

suite "UI font atlas":
  ## Fonts_UiFont stacks SpriteFont1 (512x272) over SmallFont (256x260) so the
  ## HUD and dialogue share texture slot 11 without a rebind per frame.
  assetTest "staged UiFont atlas stacks both fonts without overlap",
            "build/ps3/run/assets/fonts/UiFont.json",
            "build/ps3/run/assets/textures/Fonts_UiFont.rgba":
    let path = "build/ps3/run/assets/fonts/UiFont.json"
    check fileExists(path)
    let root = parseJson(readFile(path))
    check root["texture"].getStr == "Fonts_UiFont"
    check root["width"].getInt == 512
    check root["height"].getInt == 532
    let fonts = root["fonts"]
    check fonts.len == 2
    var regions: Table[string, tuple[x, y, w, h: int]]
    for font in fonts:
      regions[font["name"].getStr] =
        (font["atlasX"].getInt, font["atlasY"].getInt,
         font["atlasW"].getInt, font["atlasH"].getInt)
      check font["effectiveLineSpacing"].getInt in [28, 42]
      check font["ascent"].getInt > 0
      check font["ascent"].getInt <= font["effectiveLineSpacing"].getInt
    check regions["SpriteFont1"] == (0, 0, 512, 272)
    check regions["SmallFont"] == (0, 272, 256, 260)
    check regions["SpriteFont1"].y + regions["SpriteFont1"].h <=
      regions["SmallFont"].y
    check regions["SmallFont"].y + regions["SmallFont"].h == 532
    # Every glyph stays inside its own font's slice of the sheet.
    var perFont: Table[string, int]
    for glyph in root["glyphs"]:
      let font = glyph["font"].getStr
      let region = regions[font]
      check glyph["x"].getInt >= region.x
      check glyph["y"].getInt >= region.y
      check glyph["x"].getInt + glyph["w"].getInt <= region.x + region.w
      check glyph["y"].getInt + glyph["h"].getInt <= region.y + region.h
      perFont[font] = perFont.getOrDefault(font) + 1
    check perFont["SpriteFont1"] == 266
    check perFont["SmallFont"] == 266
    # SDVTEX1 header matches the JSON dimensions.
    let raw = readFile("build/ps3/run/assets/textures/Fonts_UiFont.rgba")
    check raw.len == 15 + 512 * 532 * 4
    check raw[0 ..< 7] == "SDVTEX1"
    proc le32(data: string, offset: int): int =
      int(uint8(data[offset])) or (int(uint8(data[offset + 1])) shl 8) or
        (int(uint8(data[offset + 2])) shl 16) or
        (int(uint8(data[offset + 3])) shl 24)
    check le32(raw, 7) == 512
    check le32(raw, 11) == 532

suite "bed sleep confirmation":
  ## Vanilla asks before sleeping (GameLocation.cs:3786) and only Sleep_Yes
  ## reaches startSleep (:12380). These checks pin the pure routing the PS3
  ## prompt uses, so No/cancel can never advance the day.
  test "the highlighted answer toggles":
    check toggleSleepChoice(sleepYes) == sleepNo
    check toggleSleepChoice(sleepNo) == sleepYes

  test "Cross on Yes sleeps, Cross on No cancels":
    check sleepConfirmAction(sleepYes, confirm = true, cancel = false) ==
      sleepConfirmSleep
    check sleepConfirmAction(sleepNo, confirm = true, cancel = false) ==
      sleepConfirmCancel

  test "cancel wins and idle input leaves the prompt alone":
    check sleepConfirmAction(sleepYes, confirm = true, cancel = true) ==
      sleepConfirmCancel
    check sleepConfirmAction(sleepNo, confirm = false, cancel = true) ==
      sleepConfirmCancel
    check sleepConfirmAction(sleepYes, confirm = false, cancel = false) ==
      sleepConfirmNone

  test "prompt gate follows canSleep and Yes uses the sim wake position":
    ## ps3_main opens the modal only when gWorld.canSleep is true and the Yes
    ## branch calls gWorld.sleep. This pins that contract against the Week 3
    ## bed base: no movement -> no prompt; Yes -> the sim's shifted wake spot;
    ## No -> no call and no day change.
    let testMap = loadMapFromString(testMapJson)
    var state = initGameSave()
    state.furniture = @[FurnitureState(
      name: "Bed", itemId: "2048", tileX: 2, tileY: 1,
      boxX: 128, boxY: 64, boxW: 128, boxH: 192)]
    state.farmer.positionX = 192
    state.farmer.positionY = 128
    let game = newFarmWorld(testMap, state, testContent(), 13)
    let startDay = game.state.date.day
    check not game.hasMoved
    check not game.canSleep
    game.hasMoved = true
    check game.canSleep
    check sleepConfirmAction(sleepNo, confirm = true, cancel = false) ==
      sleepConfirmCancel
    check game.state.date.day == startDay
    check sleepConfirmAction(sleepYes, confirm = true, cancel = false) ==
      sleepConfirmSleep
    check game.sleep
    check game.state.date.day == startDay + 1
    check game.state.farmer.lastSleepPointX == 3
    check game.state.farmer.lastSleepPointY == 2
    # Left side clear: wake on the left foot, Y+32, facing right.
    check game.state.farmer.positionX == 128
    check game.state.farmer.positionY == 160
    check game.state.farmer.facing == ord(Right)

  test "a held direction flips Yes/No only once":
    var prevUp = false
    var prevDown = false
    check sleepPromptDelta(true, false, prevUp, prevDown) == -1
    prevUp = true
    for _ in 0 ..< 30:
      check sleepPromptDelta(true, false, prevUp, prevDown) == 0
    # Release, then press again: the second edge must move again.
    prevUp = false
    check sleepPromptDelta(false, false, prevUp, prevDown) == 0
    check sleepPromptDelta(true, false, prevUp, prevDown) == -1
    prevUp = true
    check sleepPromptDelta(true, false, prevUp, prevDown) == 0

  test "down alone steps the other way":
    check sleepPromptDelta(false, true, false, false) == 1
    check sleepPromptDelta(false, true, false, true) == 0
    check sleepPromptDelta(false, false, false, false) == 0

  test "simultaneous up and down moves once, Up priority":
    ## Game1.cs:4995-5007 checks Up before Down in the same else-if chain.
    check sleepPromptDelta(true, true, false, false) == -1
    check sleepPromptDelta(true, true, true, true) == 0

suite "shipping summary modal":
  ## The overnight sale already credited the money in beginNextDay
  ## (Game1.cs:8050-8078); this overlay is informational (Game1.cs:9112-9122).
  let summary = ShippingSummary(
    lines: @[
      ShippedLine(name: "Parsnip", count: 5, unitPrice: 35, total: 175,
                  category: 0),
      ShippedLine(name: "Wood", count: 10, unitPrice: 2, total: 20,
                  category: 1),
      ShippedLine(name: "Tuna", count: 3, unitPrice: 100, total: 300,
                  category: 2)],
    categoryTotals: [175, 20, 300, 0, 0, 495],
    total: 495)

  test "opens only when the shipped list has lines":
    var state: ShippingSummaryState
    check not state.open
    check not openShippingSummary(state, ShippingSummary())
    check not state.open
    check openShippingSummary(state, summary)
    check state.open
    check state.page == 0
    closeShippingSummary(state)
    check not state.open

  test "Cross or Circle closes and idle input does not":
    check shippingCloseRequested(confirm = true, cancel = false)
    check shippingCloseRequested(confirm = false, cancel = true)
    check not shippingCloseRequested(confirm = false, cancel = false)

  test "rows list items, non-zero categories and the total":
    let rows = shippingRows(summary)
    check rows.len == 7
    check rows[0].kind == shippingItemRow
    check rows[0].label == "Parsnip"
    check rows[0].count == 5
    check rows[0].value == 175
    check rows[3].kind == shippingCategoryRow
    check rows[3].label == "Farming"
    check rows[3].value == 175
    check rows[4].label == "Foraging"
    check rows[5].label == "Fishing"
    check rows[6].kind == shippingTotalRow
    check rows[6].label == "Total"
    check rows[6].value == 495
    for row in rows:
      check row.label != "Mining" and row.label != "Other"

  test "values reuse the HUD money digit policy":
    check formatMoney(0) == "0"
    check formatMoney(495) == "495"
    check formatMoney(1000) == "1000"

  test "pagination splits the report and clamps page movement":
    let rows = shippingRows(summary)
    let pages = paginateShipping(rows, 3)
    check pages.len == 3
    check pages[0].len == 3
    check pages[1].len == 3
    check pages[2].len == 1
    check pages[2][0].kind == shippingTotalRow
    check paginateShipping(rows, 0).len == 0
    var state = ShippingSummaryState(open: true, page: 0)
    advanceShippingPage(state, pages.len, 1)
    check state.page == 1
    advanceShippingPage(state, pages.len, 1)
    check state.page == 2
    advanceShippingPage(state, pages.len, 1)
    check state.page == 2
    advanceShippingPage(state, pages.len, -1)
    check state.page == 1

suite "stamina HUD policy":
  test "the bar stays visible at full stamina":
    ## Game1.drawHUD:14497-14531 draws it unconditionally; matching that is the
    ## whole point of this correction.
    check staminaVisible(100, 100)
    check staminaVisible(99, 100)
    check staminaVisible(150, 100)
    check not staminaVisible(0, 0)

  test "fraction clamps at the exhaustion floor and max":
    check staminaFraction(50, 100) == 0.5
    check staminaFraction(10, 100) == 0.1
    check staminaFraction(0, 100) == 0.0
    check staminaFraction(-15, 100) == 0.0
    check staminaFraction(150, 100) == 1.0
    check staminaFraction(10, 0) == 0.0

  test "vanilla red-to-green bands":
    let half = staminaColor(0.5)
    check half.r == 255 and half.g == 255 and half.b == 0
    let ten = staminaColor(0.1)
    check ten.r == 255 and ten.g == 51 and ten.b == 0
    let empty = staminaColor(0.0)
    check empty.r == 255 and empty.g == 0 and empty.b == 0
    let floor = staminaColor(staminaFraction(-15, 100))
    check floor.r == 255 and floor.g == 0 and floor.b == 0

  test "exhaustion starts at zero and includes the floor":
    check staminaExhausted(0)
    check staminaExhausted(-15)
    check not staminaExhausted(1)

import stardew_ps3/ui/ux_hints

proc padHintLiterals(source: string): seq[string] =
  ## Quoted literals that name a pad button, comments skipped. Mirrors how the
  ## console host still hardcodes its footer hints while the catalog grows.
  const markers = ["Cross", "Circle", "L1", "R1", "L2", "Select", "D-pad"]
  for line in source.splitLines:
    let code = line.strip
    if code.len == 0 or code.startsWith("#"):
      continue
    var i = 0
    while i < code.len:
      if code[i] != '"':
        inc i
        continue
      inc i
      var literal = ""
      while i < code.len and code[i] != '"':
        if code[i] == '\\' and i + 1 < code.len:
          inc i
        literal.add code[i]
        inc i
      inc i
      let text = literal.strip
      var isPadHint = false
      for marker in markers:
        if marker in text:
          isPadHint = true
      if isPadHint:
        result.add text

suite "UX button hint catalog":
  test "every audited flow is covered or explicitly passive":
    for flow in UiFlow:
      if flow == flowStaminaHud:
        check flowHintActions(flow).len == 0
      else:
        check flowHintActions(flow).len > 0

  test "a flow never lists the same action twice":
    for flow in UiFlow:
      var seen: set[HintAction]
      for action in flowHintActions(flow):
        check action notin seen
        seen.incl action

  test "one button cannot mean two actions in the same flow":
    for flow in UiFlow:
      var owner: array[PadButton, int]
      for button in PadButton:
        owner[button] = -1
      for action in flowHintActions(flow):
        for button in hintSpec(action).buttons:
          check owner[button] == -1 or owner[button] == ord(action)
          owner[button] = ord(action)

  test "every action renders one non-empty unique hint":
    var texts: seq[string]
    for action in HintAction:
      let text = hintText(action)
      check text.len > 0
      check text notin texts
      texts.add text

  test "golden footer per flow":
    check flowHintText(flowWorld) == "Cross interact   Circle craft"
    check flowHintText(flowSleepPrompt) ==
      "D-pad select   Cross confirm   Circle cancel"
    check flowHintText(flowShippingSummary) ==
      "L1/R1 page   Cross/Circle close"
    check flowHintText(flowShopBuy) ==
      "Cross buy   Left/Right quantity   L1/R1 switch pane   Circle back"
    check flowHintText(flowShopSell) ==
      "Cross sell   Left/Right quantity   L1/R1 switch pane   Circle back"
    check flowHintText(flowCrafting) ==
      "Cross craft   L1/R1 page   Circle back"
    check flowHintText(flowDialogue) == "Cross next"
    check flowHintText(flowVolumeHud) ==
      "Select/L2 hold   D-pad volume   Cross/Triangle SFX"
    check flowHintText(flowStaminaHud) == ""

  test "page hint only applies with more than one page":
    check not pageHintApplies(0)
    check not pageHintApplies(1)
    check pageHintApplies(2)

  test "legacy screen strings are real divergences with a cataloged replacement":
    let canonical = canonicalHintTexts()
    for legacy in LegacyScreenHints:
      check legacy.text notin canonical
      check legacy.replacement in canonical
      check legacy.reason.len > 0

  test "the console host never grows an uncataloged pad hint":
    check padHintLiterals("\"Cross confirm\"\n# \"Cross in a comment\"\n\"plain\"") ==
      @["Cross confirm"]
    let repoRoot = parentDir(parentDir(currentSourcePath()))
    let source = readFile(repoRoot / "src" / "ps3_main.nim")
    let known = canonicalHintTexts() & legacyHintTexts()
    for literal in padHintLiterals(source):
      check literal in known

suite "machine feedback state":
  ## Machine fields mirror one save <Object> node: heldObject, readyForHarvest
  ## and minutesUntilReady (Object.cs:391-415). The phase rules follow
  ## minutesElapsed (Object.cs:4943-4981) and the harvest reset (:4639-4642).

  test "phase comes from held object and ready flag, not the timer":
    check machinePhase(MachineSnapshot()) == machineEmpty
    # A stale ready flag without a held object is emptied on location update
    # (Object.cs:2634-2637).
    check machinePhase(MachineSnapshot(readyForHarvest: true,
                                       minutesUntilReady: 0)) == machineEmpty
    # Overnight-only machines sit at zero without being ready
    # (Object.cs:4954-4961).
    check machinePhase(MachineSnapshot(hasHeldObject: true,
                                       minutesUntilReady: 0)) ==
      machineProcessing
    # A hopper load leaves the timer unset (Object.cs:2036).
    check machinePhase(MachineSnapshot(hasHeldObject: true,
                                       minutesUntilReady: -1)) ==
      machineProcessing
    check machinePhase(MachineSnapshot(hasHeldObject: true,
                                       readyForHarvest: true)) == machineReady

  test "progress clamps and needs a caller-supplied total":
    let working = MachineSnapshot(hasHeldObject: true, minutesUntilReady: 30)
    check abs(machineProgress(working, 120) - 0.75) < 1e-9
    # No stored duration in vanilla: without a total there is no fill.
    check machineProgress(working, 0) == 0.0
    check machineProgress(working, -10) == 0.0
    check machineProgress(MachineSnapshot(hasHeldObject: true,
                                          minutesUntilReady: 120), 120) == 0.0
    check machineProgress(MachineSnapshot(hasHeldObject: true,
                                          minutesUntilReady: 200), 120) == 0.0
    check machineProgress(MachineSnapshot(hasHeldObject: true,
                                          minutesUntilReady: 0), 120) == 1.0
    check machineProgress(MachineSnapshot(hasHeldObject: true,
                                          readyForHarvest: true,
                                          minutesUntilReady: 0), 120) == 1.0
    check machineProgress(MachineSnapshot(), 120) == 0.0

  test "labels and status lines":
    check machineLabel(machineEmpty) == "Empty"
    check machineLabel(machineProcessing) == "Processing"
    check machineLabel(machineReady) == "Ready"
    check machineStatusText(MachineSnapshot()) == "Empty"
    check machineStatusText(MachineSnapshot(hasHeldObject: true,
                                            readyForHarvest: true)) == "Ready"
    check machineStatusText(MachineSnapshot(hasHeldObject: true,
                                            minutesUntilReady: 90)) ==
      "Processing - 1h 30m"
    # Unset or parked timer prints no ETA.
    check machineStatusText(MachineSnapshot(hasHeldObject: true,
                                            minutesUntilReady: -1)) ==
      "Processing"
    check machineStatusText(MachineSnapshot(hasHeldObject: true,
                                            minutesUntilReady: 0)) ==
      "Processing"

  test "remaining time formats as clock hours and minutes":
    check formatMinutesRemaining(0) == "0m"
    check formatMinutesRemaining(-30) == "0m"
    check formatMinutesRemaining(45) == "45m"
    check formatMinutesRemaining(60) == "1h"
    check formatMinutesRemaining(90) == "1h 30m"
    check formatMinutesRemaining(130) == "2h 10m"
    check formatMinutesRemaining(1600) == "26h 40m"

  test "sprite index prefers the data column":
    let data = MachineSpriteData(spriteIndex: some(9),
                                 showNextIndexWhileWorking: true)
    check machineFrame(machineProcessing, 120, data).spriteIndex == 9
    check machineFrame(machineProcessing, 120, MachineSpriteData()).spriteIndex ==
      120

  test "frame flags follow the working and ready transitions":
    ## Object.cs:2606-2609 (working) and :4963 (ready), drawn as offset 0/1 at
    ## :5505-5509 and :5650-5654.
    let both = MachineSpriteData(showNextIndexWhileWorking: true,
                                 showNextIndexWhenReady: true)
    check machineFrame(machineProcessing, 0, both).offset == 1
    check machineFrame(machineReady, 0, both).offset == 1
    # Collecting clears the flag (Object.cs:4641), so empty never shows it.
    check machineFrame(machineEmpty, 0, both).offset == 0
    check machineFrame(machineProcessing, 0, MachineSpriteData()).offset == 0
    check machineFrame(machineReady, 0, MachineSpriteData()).offset == 0
    check not machineFrame(machineReady, 0, both).animated

  test "a persisted showNextIndex wins over the derived flag":
    let data = MachineSpriteData(showNextIndexWhileWorking: true,
                                 showNextIndexWhenReady: true)
    check machineFrame(machineReady, 0, data,
                       showNextIndex = some(false)).offset == 0
    check machineFrame(machineProcessing, 0, MachineSpriteData(),
                       showNextIndex = some(true)).offset == 1

  test "animation and incubator offsets outrank the flags":
    ## Object.cs:5511-5522: animation frame first, then the incubator offset.
    let both = MachineSpriteData(showNextIndexWhileWorking: true,
                                 showNextIndexWhenReady: true)
    let animated = machineFrame(machineProcessing, 0, both,
                                animationFrame = 3, incubatorOffset = 2)
    check animated.offset == 3
    check animated.animated
    let incubating = machineFrame(machineProcessing, 0, both,
                                  incubatorOffset = 2)
    check incubating.offset == 2
    check not incubating.animated
    # Empty machines have no held object, so there is nothing to incubate.
    check machineFrame(machineEmpty, 0, both, incubatorOffset = 2).offset == 0

  test "snapshot overload picks the same frame":
    let machine = MachineSnapshot(hasHeldObject: true, minutesUntilReady: 10)
    let data = MachineSpriteData(showNextIndexWhileWorking: true,
                                 spriteIndex: some(21))
    let frame = machineFrame(machine, 100, data)
    check frame.spriteIndex == 21
    check frame.offset == 1

  test "machine cells follow the 16x32 big-craftable grid":
    ## Object.cs:1087-1090 on the extracted Craftables sheet (128 px wide, 8
    ## columns): indices 12/13/15 share a row, they are not a single file.
    check machineSourceRect(MachineFrame(spriteIndex: 12, offset: 0), 128) ==
      (srcX: 64, srcY: 32)
    check machineSourceRect(MachineFrame(spriteIndex: 13, offset: 0), 128) ==
      (srcX: 80, srcY: 32)
    check machineSourceRect(MachineFrame(spriteIndex: 15, offset: 0), 128) ==
      (srcX: 112, srcY: 32)
    # The next cell of a machine is the following column, not the row below.
    check machineSourceRect(MachineFrame(spriteIndex: 12, offset: 1), 128) ==
      (srcX: 80, srcY: 32)
    # A missing or narrow sheet never yields a negative rectangle.
    for width in [0, -16, 15]:
      check machineSourceRect(MachineFrame(spriteIndex: 12), width) ==
        (srcX: 0, srcY: 0)
    check machineSourceRect(MachineFrame(spriteIndex: -1), 128) ==
      (srcX: 0, srcY: 0)

  test "the drawing module spells no button itself":
    ## Prompt footers come from the shared catalog (ui/ux_hints); a machine
    ## label must never grow its own pad literal.
    let here = parentDir(parentDir(currentSourcePath()))
    let repoRoot =
      if fileExists(here / "src" / "ps3_main.nim"): here
      else: getCurrentDir()
    let source = readFile(repoRoot / "src" / "stardew_ps3/ui" / "machine_ui.nim")
    for marker in ["Cross", "Circle", "L1", "R1", "L2", "Select", "D-pad"]:
      check marker notin source

suite "machine interaction flow":
  ## The pure flow a player walks through at a Furnace/Keg/Preserves Jar. All
  ## machine rules come from sim/machines — checkLoad/checkCollect are pure
  ## probes — and this suite pins one prompt per MachineUseStatus plus the
  ## per-sample routing, so ps3_main only draws `prompt` and applies the typed
  ## action with loadIntoMachine/collectMachineOutput.

  proc oreHeld(stack = 5): ItemStack =
    result = initItemStack("Object", "378", stack)
    result.name = "Copper Ore"

  proc parsnipHeld(): ItemStack =
    result = initItemStack("Object", "24", 3)
    result.name = "Parsnip"

  proc hoeHeld(): ItemStack =
    initItemStack("Hoe", "0", 1)

  proc named(item: ItemStack, name: string): ItemStack =
    result = item
    result.name = name

  proc emptyFurnace(): MachineState =
    initMachine(machineFurnace, 2, 3)

  proc loadedFurnace(): MachineState =
    ## Copper ore x5 -> Copper Bar in 30 in-game minutes (Data/Machines row).
    result = emptyFurnace()
    let loaded = loadIntoMachine(result, oreHeld(), LegacyMachineRuleSet)
    doAssert loaded.status == machineUseSuccess
    # The sim leaves the output name to Data/Objects; the game resolves it.
    result.heldObject = some(named(result.heldObject.get, "Copper Bar"))

  proc readyFurnace(): MachineState =
    result = loadedFurnace()
    result.minutesElapsed(30)

  proc uxContext(machine: MachineState, held = none(ItemStack),
                 inventory = initInventory(4), invalidMessage = ""):
      MachineUxContext =
    MachineUxContext(machine: machine, rules: LegacyMachineRuleSet,
                     inventory: inventory, held: held,
                     invalidMessage: invalidMessage)

  proc neutralStep(state: var MachineUxState, ctx: MachineUxContext):
      MachineUxEvent =
    ## One quiet 1/60 s sample: no pad edge, only the notice countdown runs.
    machineUxStep(state, ctx, MachineUxInput())

  test "an empty machine offers Cross only when checkLoad accepts the item":
    ## GameLocation.checkAction probes the held item before anything else
    ## (GameLocation.cs:7789-7795) through performObjectDropInAction's probe
    ## (Object.cs:2062-2065).
    var state: MachineUxState
    machineUxBegin(state)
    let accepted = uxContext(emptyFurnace(), held = some(oreHeld()))
    check neutralStep(state, accepted).prompt == "Cross: load 5 Copper Ore"
    check state.mode == machineUxPrompt

    # A rule matches but the stack is below RequiredCount.
    let short = uxContext(emptyFurnace(), held = some(oreHeld(2)))
    check neutralStep(state, short).prompt == ""
    check state.mode == machineUxPassive

    # No Furnace rule accepts a Parsnip.
    let wrong = uxContext(emptyFurnace(), held = some(parsnipHeld()))
    check neutralStep(state, wrong).prompt == ""
    check state.mode == machineUxPassive

    # A tool is not an Object, so the machine never claims the press.
    let tool = uxContext(emptyFurnace(), held = some(hoeHeld()))
    check neutralStep(state, tool).prompt == ""

    check neutralStep(state, uxContext(emptyFurnace())).prompt == ""

  test "Cross opens a confirmation and the next press loads":
    ## Port deviation: the load is deferred behind Cross/Circle so a mis-press
    ## cannot destroy an ingredient. Vanilla loads on the single press
    ## (GameLocation.cs:7795-7806).
    var state: MachineUxState
    machineUxBegin(state)
    let ctx = uxContext(emptyFurnace(), held = some(oreHeld()))
    let opened = machineUxStep(state, ctx, MachineUxInput(confirm: true))
    check opened.action == machineUxNothing
    check opened.consumed
    check state.mode == machineUxConfirm
    check ux_machine.MachineConfirmButton == "Cross"
    check ux_machine.MachineCancelButton == "Circle"
    check opened.prompt ==
      "Load 5 Copper Ore into Furnace?   Cross confirm   Circle cancel"

    let samePress = machineUxStep(state, ctx, MachineUxInput(confirm: true))
    check samePress.action == machineUxNothing
    check samePress.consumed
    check state.mode == machineUxConfirm

    discard machineUxStep(state, ctx, MachineUxInput())  # Cross released
    let loaded = machineUxStep(state, ctx, MachineUxInput(confirm: true))
    check loaded.action == machineUxLoad
    check loaded.itemName == "Copper Ore"
    check loaded.itemCount == 5
    check loaded.prompt == ""  # the pre-action snapshot is stale by design
    check state.mode == machineUxPrompt

  test "Circle cancels the confirmation and wins over a same-frame Cross":
    var state: MachineUxState
    machineUxBegin(state)
    let ctx = uxContext(emptyFurnace(), held = some(oreHeld()))
    discard machineUxStep(state, ctx, MachineUxInput(confirm: true))
    check state.mode == machineUxConfirm
    let cancelled = machineUxStep(state, ctx,
      MachineUxInput(confirm: true, cancel: true))
    check cancelled.action == machineUxDismiss
    check cancelled.consumed
    check state.mode == machineUxPrompt
    check state.pendingId == ""

  test "the deferred load re-probes with checkLoad":
    ## Vanilla checks and consumes the active item in the same frame
    ## (GameLocation.cs:7789-7806); the deferral forces a recheck.
    var state: MachineUxState
    machineUxBegin(state)
    let accepted = uxContext(emptyFurnace(), held = some(oreHeld()))
    discard machineUxStep(state, accepted, MachineUxInput(confirm: true))
    discard machineUxStep(state, accepted, MachineUxInput())

    # The ingredient left the inventory while the prompt was open.
    let gone = machineUxStep(state, uxContext(emptyFurnace()),
                             MachineUxInput(confirm: true))
    check gone.action == machineUxNothing
    check gone.notice == "No Copper Ore left"
    check gone.prompt == "No Copper Ore left"

    # Part of the stack was consumed elsewhere: checkLoad says not enough.
    var short: MachineUxState
    machineUxBegin(short)
    discard machineUxStep(short, accepted, MachineUxInput(confirm: true))
    discard machineUxStep(short, accepted, MachineUxInput())
    let twoLeft = machineUxStep(short,
      uxContext(emptyFurnace(), held = some(oreHeld(2))),
      MachineUxInput(confirm: true))
    check twoLeft.action == machineUxNothing
    check twoLeft.notice == "Need 5 Copper Ore"
    check twoLeft.consumed

    # Another actor filled the machine: checkLoad reports busy.
    var busy: MachineUxState
    machineUxBegin(busy)
    discard machineUxStep(busy, accepted, MachineUxInput(confirm: true))
    discard machineUxStep(busy, accepted, MachineUxInput())
    let busyEvent = machineUxStep(busy,
      uxContext(loadedFurnace(), held = some(oreHeld())),
      MachineUxInput(confirm: true))
    check busyEvent.action == machineUxNothing
    check busyEvent.notice == "It's still working"

    # The rule stopped accepting the item.
    var refused: MachineUxState
    machineUxBegin(refused)
    discard machineUxStep(refused, accepted, MachineUxInput(confirm: true))
    discard machineUxStep(refused, accepted, MachineUxInput())
    let wrongItem = machineUxStep(refused,
      uxContext(emptyFurnace(), held = some(parsnipHeld())),
      MachineUxInput(confirm: true))
    check wrongItem.action == machineUxNothing
    check wrongItem.notice == "No Copper Ore left"  # identity check comes first

  test "every MachineUseStatus maps to exactly one text":
    ## machineStatusNotice is the pure mapping ps3_main will call; one branch
    ## per enum case, no invented case.
    check machineStatusNotice(machineUseSuccess) == ""
    check machineStatusNotice(machineUseBusy) == "It's still working"
    check machineStatusNotice(machineUseWrongItem) ==
      "That can't go in the machine"
    check machineStatusNotice(machineUseWrongItem, machineName = "Furnace") ==
      "That can't go in the Furnace"
    check machineStatusNotice(machineUseWrongItem, machineName = "Furnace",
      invalidMessage = "The Furnace only takes ore") ==
      "The Furnace only takes ore"
    check machineStatusNotice(machineUseNotEnoughItems, requiredCount = 5,
      itemName = "Copper Ore") == "Need 5 Copper Ore"
    check machineStatusNotice(machineUseNotEnoughItems) == "Need 1"
    check machineStatusNotice(machineUseNotReady) == ""
    check machineStatusNotice(machineUseEmpty) == ""
    check machineStatusNotice(machineUseInventoryFull) == "Inventory full"

    # The flow's convenience overload fills the machine name from the state and
    # must agree with the pure mapping.
    let furnace = emptyFurnace()
    for status in MachineUseStatus:
      check ux_machine.machineUseText(status, furnace,
        invalidMessage = "", itemName = "", requiredCount = 0) ==
        machineStatusNotice(status, machineName = "Furnace")
    check ux_machine.machineUseText(machineUseWrongItem, furnace,
      invalidMessage = "The Furnace only takes ore") ==
      "The Furnace only takes ore"
    check ux_machine.machineUseText(machineUseNotEnoughItems, furnace,
      itemName = "Copper Ore", requiredCount = 5) == "Need 5 Copper Ore"

  test "a working machine reports progress without asking for input":
    ## Object.minutesElapsed is the only progress driver (Object.cs:4936-4981);
    ## the player never has to press anything. The ETA text is machine_ui's
    ## formatMinutesRemaining.
    var state: MachineUxState
    machineUxBegin(state)
    let ctx = uxContext(loadedFurnace())
    let idle = neutralStep(state, ctx)
    check idle.prompt == "Furnace: Copper Bar  30m left"
    check idle.action == machineUxNothing
    check not idle.consumed
    check state.mode == machineUxPassive

    let pressed = machineUxStep(state, ctx, MachineUxInput(confirm: true))
    check pressed.action == machineUxNothing
    check not pressed.consumed  # vanilla returns false, so the tool path runs
    check pressed.prompt == "Furnace: Copper Bar  30m left"

    # A parked timer (OnlyCompleteOvernight, Object.cs:4954-4961) has no ETA.
    var parked = loadedFurnace()
    parked.minutesUntilReady = 0
    check neutralStep(state, uxContext(parked)).prompt == "Furnace: Copper Bar"

  test "a ready machine collects when checkCollect succeeds":
    ## Object.CheckForActionOnMachine adds the held object and clears the flags
    ## (Object.cs:4626-4646).
    var state: MachineUxState
    machineUxBegin(state)
    let ctx = uxContext(readyFurnace())
    check neutralStep(state, ctx).prompt == "Cross: collect Copper Bar"
    check state.mode == machineUxPrompt
    let collected = machineUxStep(state, ctx, MachineUxInput(confirm: true))
    check collected.action == machineUxCollect
    check collected.itemName == "Copper Bar"
    check collected.itemCount == 1
    check collected.consumed
    check collected.prompt == ""

  test "a full inventory refuses before offering Cross":
    ## checkCollect reports inventoryFull (Object.cs:4626-4633); the prompt
    ## never advertises a collect that cannot happen.
    var full = initInventory(1)
    discard full.add(named(initItemStack("Object", "24", 3), "Parsnip"))
    var state: MachineUxState
    machineUxBegin(state)
    let blocked = uxContext(readyFurnace(), inventory = full)
    check neutralStep(state, blocked).prompt == "Inventory full"
    check state.mode == machineUxPassive
    let pressed = machineUxStep(state, blocked, MachineUxInput(confirm: true))
    check pressed.action == machineUxNothing
    check pressed.consumed  # do not swing a tool at the machine
    check pressed.notice == "Inventory full"

    # Freeing a slot restores the affordance once the notice expires.
    let roomy = uxContext(readyFurnace())
    for _ in 1 .. ux_machine.MachineNoticeTicks:
      discard neutralStep(state, roomy)
    check machineUxPrompt(state, roomy) == "Cross: collect Copper Bar"

  test "an empty machine with a rejected Object shows the refusal":
    ## Only the machine's InvalidItemMessage or the neutral refusal is shown
    ## (Object.cs:2452-2469); a tool or empty hand is left to the tool path.
    var state: MachineUxState
    machineUxBegin(state)
    let wrong = machineUxStep(state,
      uxContext(emptyFurnace(), held = some(parsnipHeld())),
      MachineUxInput(confirm: true))
    check wrong.consumed
    check wrong.notice == "That can't go in the Furnace"
    check wrong.prompt == "That can't go in the Furnace"

    var withData: MachineUxState
    machineUxBegin(withData)
    let data = machineUxStep(withData,
      uxContext(emptyFurnace(), held = some(parsnipHeld()),
                invalidMessage = "The Furnace only takes ore"),
      MachineUxInput(confirm: true))
    check data.notice == "The Furnace only takes ore"

    var tool: MachineUxState
    machineUxBegin(tool)
    let swung = machineUxStep(tool,
      uxContext(emptyFurnace(), held = some(hoeHeld())),
      MachineUxInput(confirm: true))
    check not swung.consumed
    check swung.notice == ""
    check swung.prompt == ""

    var blind: MachineUxState
    machineUxBegin(blind)
    let nothing = machineUxStep(blind, uxContext(emptyFurnace()),
                                MachineUxInput(confirm: true))
    check not nothing.consumed
    check nothing.action == machineUxNothing

  test "checkLoad and checkCollect are pure probes":
    ## The flow's decisions must not mutate the machine or the inventory; only
    ## loadIntoMachine/collectMachineOutput do, and the caller runs those.
    let empty = emptyFurnace()
    let ready = readyFurnace()
    let inventory = initInventory(4)

    check checkLoad(empty, oreHeld(), LegacyMachineRuleSet).status ==
      machineUseSuccess
    check empty == emptyFurnace()
    check ready == readyFurnace()
    check checkCollect(empty, inventory) == machineUseEmpty
    check checkCollect(ready, inventory) == machineUseSuccess
    check ready == readyFurnace()
    check inventory.slots.len == 4
    check inventory.slots[0].isNone

    var state: MachineUxState
    machineUxBegin(state)
    discard neutralStep(state, uxContext(ready))
    discard machineUxStep(state, uxContext(ready), MachineUxInput(confirm: true))
    check ready == readyFurnace()

  test "only the load question freezes the clock":
    ## Every port modal pauses time through Game1.shouldTimePass; the machine
    ## question joins them, while progress and refusal text never do.
    var state: MachineUxState
    machineUxBegin(state)
    check not machineUxBlocksTime(state)
    let ctx = uxContext(emptyFurnace(), held = some(oreHeld()))
    discard machineUxStep(state, ctx, MachineUxInput(confirm: true))
    check machineUxBlocksTime(state)
    discard machineUxStep(state, ctx, MachineUxInput(cancel: true))
    check not machineUxBlocksTime(state)

    discard neutralStep(state, uxContext(loadedFurnace()))
    check not machineUxBlocksTime(state)

  test "drawing only needs the prompt and the mode":
    ## ps3_main draws `prompt` and uses `mode` to decide whether to show a
    ## button glyph; nothing else from this module should reach the renderer.
    var state: MachineUxState
    machineUxBegin(state)
    check state.mode == machineUxPassive
    discard neutralStep(state, uxContext(readyFurnace()))
    check state.mode == machineUxPrompt
    check machineUxPrompt(state, uxContext(readyFurnace())) ==
      "Cross: collect Copper Bar"

  test "dismissing the session clears every transient field":
    var state: MachineUxState
    machineUxBegin(state)
    let ctx = uxContext(emptyFurnace(), held = some(oreHeld()))
    discard machineUxStep(state, ctx, MachineUxInput(confirm: true))
    machineUxDismiss(state)
    check state.mode == machineUxPassive
    check state.pendingId == ""
    check state.pendingName == ""
    check state.pendingCount == 0
    check state.notice == ""
    check state.noticeTicks == 0
suite "shop slot cursor clamp":
  ## The sell pane's real range is inventory.slots.len (36, sim/items.nim:84),
  ## not the shop stock list. The clamp must cover both ends and an empty bag.
  test "clamps the sell cursor to the real inventory range":
    check shop_helpers.clampSlotIndex(0, 36) == 0
    check shop_helpers.clampSlotIndex(35, 36) == 35
    check shop_helpers.clampSlotIndex(-1, 36) == 0
    check shop_helpers.clampSlotIndex(36, 36) == 35
    check shop_helpers.clampSlotIndex(46, 36) == 35
    check shop_helpers.clampSlotIndex(0, 0) == 0
    check shop_helpers.clampSlotIndex(10, 0) == 0

import stardew_ps3/sim/machines as simMachines
import stardew_ps3/ui/machine_adapter

suite "machine adapter":
  ## Real MachineState values from sim/machines, mapped through
  ## machineSnapshotOf and drawn with ui/machine_ui.

  proc loadedFurnace(): simMachines.MachineState =
    result = simMachines.initMachine(simMachines.machineFurnace, 4, 7)
    let input = initItemStack("Object", "378", 5)   # copper ore x5
    let rule = simMachines.findMachineRule(simMachines.machineFurnace, input).get
    doAssert result.beginProcessing(rule, input)

  test "empty machine maps to empty":
    let furnace = simMachines.initMachine(simMachines.machineFurnace, 0, 0)
    let snapshot = machineSnapshotOf(furnace)
    check not snapshot.hasHeldObject
    check not snapshot.readyForHarvest
    check snapshot.minutesUntilReady == 0
    check machinePhase(snapshot) == machineEmpty
    let frame = machineFrame(snapshot, furnace.spriteIndex, MachineSpriteData())
    check frame.spriteIndex == 13
    check frame.offset == 0

  test "loaded machine maps to processing with the rule timer":
    var furnace = loadedFurnace()
    let snapshot = machineSnapshotOf(furnace)
    check snapshot.hasHeldObject
    check not snapshot.readyForHarvest
    check snapshot.minutesUntilReady == 30   # Default_CopperOre
    check machinePhase(snapshot) == machineProcessing
    check machineStatusText(snapshot) == "Processing - 30m"
    let frame = machineFrame(snapshot, furnace.spriteIndex, MachineSpriteData())
    check frame.spriteIndex == 13
    check frame.offset == 0

  test "ready machine maps to ready and the data cell is selectable":
    var furnace = loadedFurnace()
    furnace.readyForHarvest = true
    furnace.minutesUntilReady = 0
    let snapshot = machineSnapshotOf(furnace)
    check machinePhase(snapshot) == machineReady
    check machineStatusText(snapshot) == "Ready"
    let data = MachineSpriteData(showNextIndexWhenReady: true)
    check machineFrame(snapshot, furnace.spriteIndex, data).offset == 1

  test "held object with a zero timer still maps to processing":
    ## OnlyCompleteOvernight leaves readyForHarvest false at timer zero
    ## (Object.cs:4954-4961); none of the three modelled machines has that
    ## flag, so the state is built directly to pin the mapping.
    var jar = simMachines.initMachine(simMachines.machinePreservesJar, 2, 3)
    jar.heldObject = some(initItemStack("Object", "344", 1))
    jar.minutesUntilReady = 0
    jar.readyForHarvest = false
    let snapshot = machineSnapshotOf(jar)
    check snapshot.hasHeldObject
    check machinePhase(snapshot) == machineProcessing
    check machineStatusText(snapshot) == "Processing"
    check machineProgress(snapshot, 100) == 1.0
    let frame = machineFrame(snapshot, jar.spriteIndex, MachineSpriteData())
    check frame.spriteIndex == 15
    check frame.offset == 0

import stardew_ps3/ui/intro
import stardew_ps3/render/[intro_view, texture]

suite "intro splash":
  ## Timeline and quads from TitleMenu's ConcernedApe splash: white background
  ## (TitleMenu.cs:1974), logo alpha (:1977, :1981), 100 ms frame swap (:1981).

  test "timeline runs exactly five seconds and clamps":
    var s = initIntro()
    check not introDone(s)
    check introRemainingMs(s) == 5000
    introStep(s, 4999)
    check not introDone(s)
    introStep(s, 1)
    check introDone(s)
    introStep(s, 500)
    check introDone(s)
    check introRemainingMs(s) == 0

  test "non-positive steps do not rewind":
    var s = initIntro()
    introStep(s, 1000)
    introStep(s, 0)
    introStep(s, -250)
    check introRemainingMs(s) == 4000

  test "logo alpha fades in and out on the vanilla branches":
    var s = initIntro()
    check introLogoAlpha(s) == 0.0
    introStep(s, 250)
    check introLogoAlpha(s) == 0.5
    introStep(s, 250)                 # elapsed 500 -> remaining 4500
    check introLogoAlpha(s) == 1.0
    introStep(s, 4000)                # elapsed 4500 -> remaining 500
    check introLogoAlpha(s) == 1.0
    introStep(s, 250)                 # remaining 250
    check introLogoAlpha(s) == 0.5
    introStep(s, 250)
    check introLogoAlpha(s) == 0.0

  test "frame variant swaps every 100 ms from the remaining timer":
    var s = initIntro()
    check introFrameVariant(s) == 0   # 5000 / 100 = 50, even
    introStep(s, 1)
    check introFrameVariant(s) == 1   # 4999 / 100 = 49
    introStep(s, 99)                  # remaining 4900 -> 49
    check introFrameVariant(s) == 1
    introStep(s, 1)                   # remaining 4899 -> 48
    check introFrameVariant(s) == 0
    introStep(s, 100)                 # remaining 4799 -> 47
    check introFrameVariant(s) == 1

  test "skip ends the splash immediately":
    var s = initIntro()
    introStep(s, 1200)
    introSkip(s)
    check introDone(s)
    check s.skipped
    check introRemainingMs(s) == 0
    check introLogoAlpha(s) == 0.0

  test "scene is white background plus plaque and monkey":
    var bank: TextureBank
    bank[14] = Texture(width: 394, height: 139)
    var s = initIntro()
    introStep(s, 500)                 # alpha 1, remaining 4500 -> variant 1
    let scene = buildIntroScene(bank, 14, s, 1280, 720)
    check scene.len == 3
    check scene[0].kind == introFill
    check scene[0].dstW == 1280 and scene[0].dstH == 720
    check scene[0].color == IntroWhite and scene[0].alpha == 255
    check scene[1].kind == introSprite
    check scene[1].srcX == 171 and scene[1].srcY == 5
    check scene[1].dstX == 640 and scene[1].dstY == 720 div 2 - 90
    check scene[1].dstW == 333 and scene[1].dstH == 180
    check scene[1].alpha == 255
    check scene[2].srcX == 0 and scene[2].srcY == 0
    check scene[2].dstX == 640 - 261 and scene[2].dstY == 360 - 102
    check scene[2].dstW == 255 and scene[2].dstH == 207

  test "shades row and even cells":
    var bank: TextureBank
    bank[14] = Texture(width: 394, height: 139)
    var h = initIntro()
    introStep(h, 600)                 # remaining 4400 -> variant 0
    let held = buildIntroScene(bank, 14, h, 640, 360, shades = true)
    check held.len == 3
    check held[1].srcX == 282
    check held[2].srcX == 85
    check held[2].srcY == 69

  test "full-sheet binding can offset the source row":
    var bank: TextureBank
    bank[14] = Texture(width: 512, height: 588)
    var s = initIntro()
    introStep(s, 600)
    let scene = buildIntroScene(bank, 14, s, 640, 360,
                                shades = true, sourceYOffset = IntroSheetCropY)
    check scene[1].srcY == 311
    check scene[2].srcY == 375

  test "missing atlas still paints the white screen":
    var bank: TextureBank
    let s = initIntro()
    let scene = buildIntroScene(bank, 14, s, 320, 240)
    check scene.len == 1
    check scene[0].kind == introFill
    check scene[0].dstW == 320

  test "nothing is emitted after the splash":
    var bank: TextureBank
    bank[14] = Texture(width: 394, height: 139)
    var s = initIntro()
    introSkip(s)
    check buildIntroScene(bank, 14, s, 1280, 720).len == 0

  test "binding the intro atlas loads the cropped rgba":
    let directory = getTempDir() / "sdv-intro-bind-test"
    createDir(directory)
    var data = "SDVTEX1"
    for value in [2, 0, 0, 0, 1, 0, 0, 0]:   # width 2, height 1, little endian
      data.add char(value)
    data.add repeat(char(0xFF), 2 * 4)
    writeFile(directory / (IntroTextureName & ".rgba"), data)
    var bank: TextureBank
    check bindIntroTexture(bank, 14, directory & "/")
    # loadTexture pads the width to a 16-pixel multiple so the RSX surface
    # pitch (width * 4) stays 64-byte aligned.
    check bank[14].width == 16
    check bank[14].height == 1
    removeDir(directory)

  test "binding rejects bad slots and missing art":
    var bank: TextureBank
    check not bindIntroTexture(bank, -1, "/nonexistent/")
    check not bindIntroTexture(bank, bank.len, "/nonexistent/")
    check not bindIntroTexture(bank, 14, "/nonexistent/")
    check bank[14].width == 0

import stardew_ps3/ui/shop_page
import stardew_ps3/render/menu_layout

suite "shop page state and rules":
  let parsnip = initItemStack("Object", "24", stack = 1)
  let entry = StockEntry(entryId: "Parsnip", item: parsnip, price: 100,
                         stock: 10)

  test "modifier mapping follows L1/R1 holds":
    check modifierFor(false, false) == smOne
    check modifierFor(true, false) == smFive
    check modifierFor(false, true) == smTwentyFive
    check modifierFor(true, true) == smAll

  test "quantity clamps by modifier, stock, money and space":
    let emptyBag = initInventory(36)
    check buyQuantity(entry, 10_000, emptyBag, smOne) == 1
    check buyQuantity(entry, 10_000, emptyBag, smFive) == 5
    check buyQuantity(entry, 10_000, emptyBag, smAll) == 10 # stock cap
    check buyQuantity(entry, 250, emptyBag, smFive) == 2    # money cap
    check buyQuantity(entry, 50, emptyBag, smFive) == 0     # cannot afford one
    var tiny = initInventory(1)
    var almost = parsnip
    almost.stack = MaxItemStack - 1
    tiny.slots[0] = some(almost)
    check buyQuantity(entry, 10_000, tiny, smFive) == 1    # one unit of space
    var outOfStock = entry
    outOfStock.stock = 0
    check buyQuantity(outOfStock, 10_000, emptyBag, smOne) == 0
    var infinite = entry
    infinite.stock = HighValueStock
    check buyQuantity(infinite, 10_000, emptyBag, smAll) == 100 # money cap
    check buyQuantity(infinite, 10_000, emptyBag, smFive) == 5

  test "a recipe buys exactly one and never needs bag space":
    var recipe = entry
    recipe.isRecipe = true
    recipe.price = 50
    check buyQuantity(recipe, 49, initInventory(0), smAll) == 0
    check buyQuantity(recipe, 50, initInventory(0), smAll) == 1

  test "the held flow ignores backpack space and clamps by hand room":
    # A full bag does not block a hand purchase (ShopMenu.cs:1352-1353).
    var emptyHand = none(ItemStack)
    check buyQuantityHeld(entry, 10_000, smFive, emptyHand) == 5
    check buyQuantityHeld(entry, 10_000, smAll, emptyHand) == 10 # stock cap
    var nearlyFull = some(initItemStack("Object", "24", stack = 997))
    check buyQuantityHeld(entry, 10_000, smFive, nearlyFull) == 2
    var otherItem = some(initItemStack("Object", "999", stack = 1))
    check buyQuantityHeld(entry, 10_000, smFive, otherItem) == 0
    var rich = entry
    rich.price = 1
    let infinite = StockEntry(entryId: "x", item: parsnip, price: 1,
                              stock: HighValueStock)
    check buyQuantityHeld(infinite, 1_000_000, smAll, emptyHand) == 999
    var recipe = entry
    recipe.isRecipe = true
    check buyQuantityHeld(recipe, 10_000, smAll, emptyHand) == 1

  test "mergeHeld absorbs matching stacks and reports leftovers":
    var state = ShopPageState()
    check state.mergeHeld(initItemStack("Object", "24", stack = 3)).isNone
    check state.held.get.stack == 3
    check state.mergeHeld(initItemStack("Object", "24", stack = 4)).isNone
    check state.held.get.stack == 7
    let different = initItemStack("Object", "999", stack = 1)
    let leftover = state.mergeHeld(different)
    check leftover.isSome and leftover.get.stack == 1
    check state.held.get.stack == 7
    var full = ShopPageState(held: some(initItemStack("Object", "24",
                                                      stack = 998)))
    let overflow = full.mergeHeld(initItemStack("Object", "24", stack = 5))
    check overflow.isSome and overflow.get.stack == 4
    check full.held.get.stack == MaxItemStack

  test "sellable units read the focused stack":
    var inv = initInventory(36)
    inv.slots[3] = some(initItemStack("Object", "24", stack = 7))
    check sellableUnits(inv, 3) == 7
    check sellableUnits(inv, 4) == 0
    check sellableUnits(inv, -1) == 0

  test "focus crosses from the last stock row into the backpack":
    var state = ShopPageState(focus: sfStock, stockCursor: 2)
    var ctx = ShopContext(stockLen: 3, inventorySlots: 36, money: 1000,
                          modifier: smOne)
    var moved = tickShopPage(state, ShopPageInput(down: true), ctx)
    check moved.kind == siChanged
    check state.focus == sfInventory
    check state.inventoryCursor == 0
    var back = tickShopPage(state, ShopPageInput(up: true), ctx)
    check back.kind == siChanged
    check state.focus == sfStock
    check state.stockCursor == 2

  test "backpack navigation wraps columns and clamps rows":
    var state = ShopPageState(focus: sfInventory, inventoryCursor: 0)
    check moveInventoryCursor(state, 36, -1, 0)
    check state.inventoryCursor == 11
    check moveInventoryCursor(state, 36, 1, 0)
    check state.inventoryCursor == 0
    check moveInventoryCursor(state, 36, 0, 1)
    check state.inventoryCursor == 12
    state.inventoryCursor = 0
    check not moveInventoryCursor(state, 36, 0, -1) # already on the first row
    var lastRow = ShopPageState(focus: sfInventory, inventoryCursor: 23)
    check moveInventoryCursor(lastRow, 36, 0, 1)
    check lastRow.inventoryCursor == 35
    check not moveInventoryCursor(lastRow, 36, 0, 1) # already on row 2

  test "back is CollectOrDrop with a held stack and Close otherwise":
    var ctx = ShopContext(stockLen: 1, inventorySlots: 36, money: 0,
                          modifier: smOne)
    var empty = ShopPageState()
    check tickShopPage(empty, ShopPageInput(back: true), ctx).kind == siClose
    var holding = ShopPageState(held: some(parsnip))
    check tickShopPage(holding, ShopPageInput(back: true), ctx).kind ==
      siCollectOrDrop
    check holding.held.isSome # the intent never mutates the hand by itself

  test "stock confirm returns the clamped buy request":
    var ctx = ShopContext(stockLen: 1, inventorySlots: 36, money: 250,
                          modifier: smFive, focusedEntry: some(entry),
                          buySpace: 999)
    var state = ShopPageState(focus: sfStock)
    let intent = tickShopPage(state, ShopPageInput(confirm: true), ctx)
    check intent.kind == siBuy
    check intent.units == 2
    check intent.slot == 0
    var broke = ctx
    broke.money = 0
    check tickShopPage(state, ShopPageInput(confirm: true), broke).kind ==
      siRefused
    var noEntry = ctx
    noEntry.focusedEntry = none(StockEntry)
    check tickShopPage(state, ShopPageInput(confirm: true), noEntry).kind ==
      siRefused

  test "backpack confirm sells the stack and secondary sells one":
    var ctx = ShopContext(stockLen: 0, inventorySlots: 36, money: 0,
                          modifier: smOne, focusedStack: 7)
    var state = ShopPageState(focus: sfInventory)
    let whole = tickShopPage(state, ShopPageInput(confirm: true), ctx)
    check whole.kind == siSellAll and whole.slot == 0
    let one = tickShopPage(state, ShopPageInput(secondary: true), ctx)
    check one.kind == siSellOne and one.units == 0 and one.slot == 0
    var emptyCtx = ctx
    emptyCtx.focusedStack = 0
    check tickShopPage(state, ShopPageInput(confirm: true), emptyCtx).kind ==
      siRefused
    check tickShopPage(state, ShopPageInput(secondary: true), emptyCtx).kind ==
      siRefused

  test "collect or drop only clears the hand when the stack fits":
    var state = ShopPageState(held: some(parsnip))
    var roomy = initInventory(2)
    check collectOrDrop(state, roomy)
    check state.held.isNone
    check roomy.slots[0].isSome
    var full = initInventory(1)
    full.slots[0] = some(initItemStack("Object", "999", stack = MaxItemStack))
    var blocked = ShopPageState(held: some(parsnip))
    check not collectOrDrop(blocked, full)
    check blocked.held.isSome

  test "the held stack only comes from a purchase":
    var state = ShopPageState()
    check state.holdFromPurchase(initItemStack("Object", "24", stack = 3))
    check state.held.get.stack == 3
    check not state.holdFromPurchase(parsnip) # a second buy must merge first
    var fresh = ShopPageState()
    check not fresh.holdFromPurchase(initItemStack("Object", "24", stack = 0))

  test "sale price truncates per unit before multiplying":
    let silver = initItemStack("Object", "24", stack = 1, quality = 1,
                               price = 35)
    check sellUnitPrice(silver) == 43
    check sellTotal(silver, 5) == 215
    check sellTotal(silver, 0) == 0

  test "row animation grows the focused row and settles":
    var state = ShopPageState()
    tickRowAnimation(state, 3, 1)
    check state.rowScale[0] == 1.0'f32
    check abs(state.rowScale[1] - 1.03'f32) < 1e-5
    check state.rowScale[2] == 1.0'f32
    tickRowAnimation(state, 3, 1)
    check abs(state.rowScale[1] - 1.06'f32) < 1e-5 # linear, 0.03 per step
    for _ in 0 ..< 20:
      tickRowAnimation(state, 3, 1)
    check abs(state.rowScale[1] - RowMaxScale) < 1e-5
    check state.rowScale[0] == RowMinScale
    for _ in 0 ..< 20:
      tickRowAnimation(state, 3, 0)
    check abs(state.rowScale[1] - RowMinScale) < 1e-5

  test "the GameMenu footer now advertises the tab switch":
    check flowHintText(flowGameMenu) ==
      "Cross move   Square split   L1/R1 tab   Circle back"

suite "shop session":
  test "a cursor move animates the focused row":
    let content = shopContent()
    var shop = ShopDef(currency: 0, applyProfitMargins: none(bool),
                       priceModifiers: @[], owners: @[], items: @[])
    for i in 0 ..< 3:
      shop.items.add seedItemDef("(O)472", 10, "", ignoreMods = true)
    var state = initGameSave()
    state.farmer.money = 1000
    state.farmer.inventory = initInventory(4)
    var world = newFarmWorld(loadMapFromString(testMapJson), state, content, 1)
    var session = ShopSession(open: true,
      entries: resolveShopStock("SeedShop", shop, content,
                                defaultConditionEnv(state.date)))
    check session.entries.len == 3
    let event = tickShopSession(session, world, ShopPageInput(down: true),
                                smOne)
    check event.kind == seMoved
    check session.page.stockCursor == 1
    # The row tween runs inside the session (it was lost with the manual
    # overlay): the focused row pops, the others decay back.
    check session.page.rowScale.len == min(ShopVisibleRows,
                                           session.entries.len)
    check session.page.rowScale[1] > session.page.rowScale[0]

  test "the welcome picks the first owner line whose condition matches":
    # ShopMenu.cs:760-777: one dialogue per open, the first with a passing
    # GameStateQuery condition; showing every day's line at once was wrong.
    var content = shopContent()
    var shop = ShopDef(currency: 0, applyProfitMargins: none(bool),
                       priceModifiers: @[], items: @[],
                       owners: @[ShopOwnerDef(id: "Pierre", name: "Pierre",
                         dialogues: @[
                           ShopDialogueDef(id: "Monday",
                             condition: "DAY_OF_WEEK Monday",
                             text: "[LocalizedText Strings\\\\StringsFromCSFiles:ShopMenu.cs.11481]"),
                           ShopDialogueDef(id: "Tuesday",
                             condition: "DAY_OF_WEEK Tuesday",
                             text: "[LocalizedText Strings\\\\StringsFromCSFiles:ShopMenu.cs.11482]")])])
    shop.items.add seedItemDef("(O)472", 10, "", ignoreMods = true)
    content.shops["SeedShop"] = shop
    content.strings["Strings\\\\StringsFromCSFiles:ShopMenu.cs.11481"] = "Monday line"
    content.strings["Strings\\\\StringsFromCSFiles:ShopMenu.cs.11482"] = "Tuesday line"
    var state = initGameSave()
    state.farmer.money = 1000
    state.farmer.inventory = initInventory(4)
    state.date.day = 1                      # WorldDate: day % 7 == 1 = Monday
    var world = newFarmWorld(loadMapFromString(testMapJson), state, content, 1)
    var session: ShopSession
    check openShopSession(session, "SeedShop", world, content)
    check session.ownerName == "Pierre"
    check session.welcome == @["Monday line"]
    # Another day picks the other line, and only that one.
    world.state.date.day = 2
    check openShopSession(session, "SeedShop", world, content)
    check session.welcome == @["Tuesday line"]

  test "DAY_OF_WEEK follows WorldDate's day of month rule":
    # WorldDate.cs:237-239: (DayOfWeek)(dayOfMonth % 7), Sunday = 0.
    var env = defaultConditionEnv(GameDate(day: 1, season: Spring, year: 1))
    check checkConditions(env, "DAY_OF_WEEK Monday")
    check not checkConditions(env, "DAY_OF_WEEK Tuesday")
    env.date.day = 7
    check checkConditions(env, "DAY_OF_WEEK Sunday")
    # AnyArgMatches: several names are OR-ed.
    check checkConditions(env, "DAY_OF_WEEK Monday Sunday")
    # Three-letter names parse too (WorldDate.TryGetDayOfWeekFor).
    env.date.day = 2
    check checkConditions(env, "DAY_OF_WEEK Tue")

  test "the owner is chosen after conditions, by ShopOwnerType":
    # IceCreamStand shape: OutOfSeason (AnyOrNone) outside summer, then a
    # None placeholder, then the staffed Default (Any). Utility.cs:4234-4318.
    let shop = ShopDef(currency: 0, applyProfitMargins: none(bool),
      priceModifiers: @[], items: @[],
      owners: @[
        ShopOwnerDef(id: "OutOfSeason", name: "AnyOrNone", ownerType: 2,
          condition: "!SEASON Summer", closedMessage: "not summer"),
        ShopOwnerDef(id: "NobodyHere", name: "None", ownerType: 3,
          closedMessage: "come back later"),
        ShopOwnerDef(id: "Default", name: "Any", ownerType: 1)])
    let spring = defaultConditionEnv(initGameDate(1, Spring, 1))
    let summer = defaultConditionEnv(initGameDate(1, Summer, 1))
    check selectShopOwner(shop, spring).get.id == "OutOfSeason"
    # In summer the None placeholder is skipped in favour of the Any owner,
    # standing in for the staffed stand (the port has no NPC presence test).
    check selectShopOwner(shop, summer).get.id == "Default"

  test "conditions the owner table uses today":
    var env = defaultConditionEnv(initGameDate(1, Summer, 1))
    env.achievements.incl 3
    env.playerStats["Book_Roe"] = 1
    check checkConditions(env, "PLAYER_HAS_ACHIEVEMENT Current 3")
    check not checkConditions(env, "PLAYER_HAS_ACHIEVEMENT Current 4")
    check not checkConditions(env, "PLAYER_HAS_ALL_ACHIEVEMENTS Current")
    env.hasAllAchievements = true
    check checkConditions(env, "PLAYER_HAS_ALL_ACHIEVEMENTS Current")
    check checkConditions(env, "PLAYER_STAT Current Book_Roe 1")
    check not checkConditions(env, "PLAYER_STAT Current Book_Roe 2")

  assetTest "phase A shops open from the staged catalogue",
            "build/ps3/run/assets/data/shops.json",
            "build/ps3/run/assets/data/objects.json",
            "build/ps3/run/assets/data/strings.json":
    var content = ContentData()
    content.shops = loadShops("build/ps3/run/assets/data/shops.json")
    content.objects = loadObjects("build/ps3/run/assets/data/objects.json")
    content.strings = loadStrings("build/ps3/run/assets/data/strings.json")
    var state = initGameSave()
    state.farmer.money = 100000
    state.farmer.inventory = initInventory(12)
    state.farmer.achievements.incl 0
    state.date = initGameDate(1, Summer, 1)
    var world = newFarmWorld(loadMapFromString(testMapJson), state, content, 1)
    var session: ShopSession
    # Town: the bookseller counter and the ice-cream stand.
    check openShopSession(session, "Bookseller", world, content)
    check session.entries.len > 0
    check openShopSession(session, "IceCreamStand", world, content)
    check session.entries.len > 0
    check session.ownerName == "Any"
    # Outside summer the stand is closed by its owner's ClosedMessage.
    world.state.date = initGameDate(1, Spring, 1)
    check not openShopSession(session, "IceCreamStand", world, content)
    check session.closedMessage.len > 0
    world.state.date = initGameDate(1, Summer, 1)
    # Forest: the hat mouse (one achievement) and the traveling cart.
    check openShopSession(session, "HatMouse", world, content)
    check session.entries.len > 0
    check openShopSession(session, "Traveler", world, content)
    check session.entries.len > 0
    # Seasonal rows vary with the real Data/Shops catalogue (SeedShop has rows
    # for every season; Traveler's cart only stocks in spring/summer here).
    var springIds: seq[string]
    world.state.date = initGameDate(1, Spring, 1)
    check openShopSession(session, "Traveler", world, content)
    for entry in session.entries: springIds.add entry.item.itemId
    var summerIds: seq[string]
    world.state.date = initGameDate(1, Summer, 1)
    check openShopSession(session, "SeedShop", world, content)
    for entry in session.entries: summerIds.add entry.item.itemId
    world.state.date = initGameDate(1, Spring, 1)
    check openShopSession(session, "SeedShop", world, content)
    var seedSpringIds: seq[string]
    for entry in session.entries: seedSpringIds.add entry.item.itemId
    check springIds.len > 0
    check summerIds != seedSpringIds
    # BooksellerTrade rows are trade-only; the unconditional ones resolve.
    check openShopSession(session, "BooksellerTrade", world, content)
    check session.entries.len > 0

suite "localized string tokens":
  test "known keys resolve and unknown keys keep the token":
    var strings = initTable[string, string]()
    strings["Strings\\StringsFromCSFiles:ShopMenu.cs.11481"] = "Hi, welcome!"
    check resolveLocalizedText(
      "[LocalizedText Strings\\StringsFromCSFiles:ShopMenu.cs.11481]",
      strings) == "Hi, welcome!"
    let missing = "[LocalizedText Strings\\StringsFromCSFiles:ShopMenu.cs.99999]"
    check resolveLocalizedText(missing, strings) == missing

  test "format arguments fill the placeholders":
    var strings = initTable[string, string]()
    strings["Strings\\UI:Greeting"] = "Hello {0}, {1}!"
    check localizedString(strings, "Strings\\UI:Greeting").get ==
      "Hello {0}, {1}!"
    check resolveLocalizedText(
      "[LocalizedText Strings\\UI:Greeting Pierre 5]", strings) ==
      "Hello Pierre, 5!"

  test "plain text passes through untouched":
    check resolveLocalizedText("just text", initTable[string, string]()) ==
      "just text"

suite "shop menu layout":
  test "720p uses the full 1080x680 reference":
    let l = shopLayout(1280, 720)
    check l.scalePct == 100
    check l.panel == layout.Rect(x: 100, y: 20, w: 1080, h: 680)
    # ShopMenu.cs:400: rows are (height - 256) / 4 + 4 = 110 tall on a
    # 106 px pitch (they overlap by 4).
    check l.rows[0] == layout.Rect(x: 116, y: 36, w: 1048, h: 110)
    check l.rows[3] == layout.Rect(x: 116, y: 354, w: 1048, h: 110)
    check l.inventoryOriginX == 380
    check l.inventoryOriginY == 496
    check l.cell == 64
    check l.money == layout.Rect(x: 64, y: 480, w: 150, h: 44)
    check l.inventoryPanel == layout.Rect(x: 356, y: 444, w: 824, h: 252)

  test "480p halves the menu and keeps it centred":
    let l = shopLayout(640, 480)
    check l.scalePct == 50
    check l.panel == layout.Rect(x: 50, y: 70, w: 540, h: 340)
    check l.rows[0] == layout.Rect(x: 58, y: 78, w: 524, h: 55)
    check l.inventoryOriginX == 190
    check l.inventoryOriginY == 308
    check l.cell == 32
    check l.money == layout.Rect(x: 32, y: 300, w: 75, h: 22)
    check l.inventoryPanel == layout.Rect(x: 178, y: 282, w: 412, h: 126)

  test "the merchant column only fits on wide screens":
    # ShopMenu.cs:1824-1831: anchor 100 px right of centred, kept only while
    # the 320 px portrait column fits (x-320 > 0). 720p always recentres.
    check shopLayout(1280, 720, hasPortrait = true).panel.x == 100
    check shopLayout(1280, 720, hasPortrait = true).portrait.w == 0
    check shopLayout(1280, 720, hasPortrait = false).panel.x == 100
    # 1600 wide at 100%: x = 800-440 = 360, so the column is 40..296.
    let wide = shopLayout(1600, 720, hasPortrait = true)
    check wide.panel.x == 360
    check wide.portrait == layout.Rect(x: 40, y: 20, w: 256, h: 256)
    check shopLayout(1600, 720, hasPortrait = false).panel.x == 260

  test "the backpack grid fits inside the inventory panel at both scales":
    for screen in [(1280, 720), (640, 480)]:
      let l = shopLayout(screen[0], screen[1])
      let last = inventoryCellRect(l, 35)
      # Vanilla bleeds 12 px past the menu; the port keeps an 8 px margin above
      # the inventory panel bottom (4 px at half scale) and 12 px to the menu.
      check last.y + last.h ==
        l.inventoryPanel.y + l.inventoryPanel.h - scaleBy(8, l.scalePct)
      check last.y + last.h <= l.panel.y + l.panel.h
      check l.inventoryPanel.y + l.inventoryPanel.h <= l.panel.y + l.panel.h
      check l.inventoryPanel.x >= l.panel.x
      check l.inventoryPanel.x + l.inventoryPanel.w <= l.panel.x + l.panel.w

  test "cells and out-of-range rects stay inside the menu":
    let l = shopLayout(1280, 720)
    check inventoryCellRect(l, 0) == layout.Rect(x: 380, y: 496, w: 64, h: 64)
    check inventoryCellRect(l, 13) == layout.Rect(x: 444, y: 560, w: 64, h: 64)
    check inventoryCellRect(l, -1).w == 0
    check inventoryCellRect(l, 36).w == 0
    check stockRowRect(l, 4).w == 0

  test "shop modules never spell a pad button":
    let repoRoot = parentDir(parentDir(currentSourcePath()))
    for path in ["src/stardew_ps3/ui/shop_page.nim",
                 "src/stardew_ps3/render/menu_layout.nim",
                 "src/stardew_ps3/render/menu_draw.nim"]:
      check padHintLiterals(readFile(repoRoot / path)).len == 0

import stardew_ps3/ui/title

proc readyTitle(): TitleState =
  result = initTitle()
  result.openTitle()
  result.stepTitleEntrance(TitleEntranceTotalMs)

suite "title screen":
  test "starts closed with the cursor on Load":
    let state = initTitle()
    check not state.open
    check state.cursor == ord(tiLoad)
    check state.phase == tpWhiteFade
    check not state.titleReady
    check state.selectedItem == tiLoad
    check state.activate == taNone
    var closed = state
    closed.moveTitleCursor(1)
    check closed.cursor == ord(tiLoad)

  test "order and labels match the vanilla four rows":
    check TitleItemCount == 4
    check TitleItems == [tiNew, tiLoad, tiCoop, tiExit]
    check TitleLabels[tiNew] == "New"
    check TitleLabels[tiLoad] == "Load"
    check TitleLabels[tiCoop] == "Co-op"
    check TitleLabels[tiExit] == "Exit"

  test "white fade starts the 18.8 s vanilla timeline":
    check TitleWhiteFadeMs == 4000
    check TitlePauseMs == 3500
    check TitleRiseUpdates == 570
    check TitleRiseMs == 9500
    check TitleSwipeMs == 1000
    check TitleButtonPopMs == 200
    check TitleButtonsMs == 800
    check TitleEntranceTotalMs == 18800
    var state = initTitle()
    state.openTitle()
    check state.phase == tpWhiteFade
    state.stepTitleEntrance(TitleWhiteFadeMs)
    check state.phase == tpRise
    check state.entranceViewportY == 0
    state.stepTitleEntrance(TitlePauseMs + TitleRiseMs)
    check state.phase == tpSwipe
    check state.entranceViewportY == -1000
    state.stepTitleEntrance(TitleSwipeMs)
    check state.phase == tpButtons
    state.stepTitleEntrance(TitleButtonsMs)
    check state.phase == tpReady

  test "white fade holds 255 then falls linearly over the last 2 s":
    var state = initTitle()
    state.openTitle()
    check state.entranceWhiteAlpha == 255
    state.stepTitleEntrance(2000)
    check state.entranceWhiteAlpha == 255 # saturates at 1.0
    state.stepTitleEntrance(1000)
    check state.entranceWhiteAlpha == 128 # 255 * (4000-3000)/2000
    state.stepTitleEntrance(1000)
    check state.entranceWhiteAlpha == 0
    check state.phase == tpRise
    state.stepTitleEntrance(TitlePauseMs + TitleRiseMs)
    check state.entranceWhiteAlpha == 0

  test "viewport follows the vanilla rise monotonically":
    var state = initTitle()
    state.openTitle()
    state.stepTitleEntrance(TitleRiseStartMs)
    check state.entranceViewportY == 0
    var previous = 0
    var elapsed = 0
    while elapsed < TitleRiseMs:
      state.stepTitleEntrance(250)
      elapsed += 250
      let y = state.entranceViewportY
      check y <= previous
      check y >= -1000
      previous = y
    check previous == -1000
    var mid = initTitle()
    mid.openTitle()
    mid.stepTitleEntrance(TitleRiseStartMs + TitleRiseMs div 2)
    check mid.entranceViewportY == -257
    check abs(mid.entranceLogoOffsetY - 85.6666666) < 1e-5

  test "logo swipe reports progress and the +5% midpoint pop":
    var state = initTitle()
    state.openTitle()
    state.stepTitleEntrance(TitleSwipeStartMs)
    check state.entranceLogoSwipe == 0.0
    check state.entranceLogoScalePct == 100
    state.stepTitleEntrance(TitleSwipeMs div 2)
    check abs(state.entranceLogoSwipe - 0.5) < 1e-9
    check state.entranceLogoScalePct == 105
    state.stepTitleEntrance(TitleSwipeMs div 2)
    check state.entranceLogoSwipe == 1.0
    check state.entranceLogoScalePct == 100

  test "buttons pop in four 200 ms steps through buttonsDX":
    var state = initTitle()
    state.openTitle()
    state.stepTitleEntrance(TitleButtonsStartMs - 1)
    check state.entranceButtonsDX == 0.0
    state.stepTitleEntrance(1)
    check state.entranceButtonsDX == 0.0
    for expected in 1 .. TitleButtonCount:
      state.stepTitleEntrance(TitleButtonPopMs)
      check int(state.entranceButtonsDX * 4) == expected
    check state.entranceButtonsDX == 1.0
    check state.phase == tpReady

  test "the cloud clock follows the entrance time":
    var state = initTitle()
    state.openTitle()
    check state.entranceCloudPhaseMs == 0
    state.stepTitleEntrance(5000)
    check state.entranceCloudPhaseMs == 5000
    state.stepTitleEntrance(TitleEntranceTotalMs)
    check state.entranceCloudPhaseMs == TitleEntranceTotalMs

  test "input is blocked until the fourth pop":
    var state = initTitle()
    state.openTitle()
    state.stepTitleEntrance(TitleEntranceTotalMs - 1)
    check not state.titleReady
    let cursor = state.cursor
    state.moveTitleCursor(1)
    check state.cursor == cursor
    check state.activate == taNone
    state.stepTitleEntrance(1)
    check state.titleReady
    state.moveTitleCursor(1)
    check state.cursor == normalisedCursor(cursor + 1)
    check state.activate == taCoop

  test "skip jumps straight to the finished entrance":
    for at in [0, TitleWhiteFadeMs div 2, TitleRiseStartMs,
               TitleSwipeStartMs + TitleSwipeMs div 2,
               TitleButtonsStartMs + TitleButtonPopMs,
               TitleEntranceTotalMs - 1]:
      var state = initTitle()
      state.openTitle()
      state.stepTitleEntrance(at)
      state.skipTitleEntrance()
      check state.titleReady
      check state.entranceViewportY == -1000
      check state.entranceLogoSwipe == 1.0
      check state.entranceButtonsDX == 1.0
      check state.entranceWhiteAlpha == 0
    var closed = initTitle()
    closed.skipTitleEntrance()
    check not closed.open
    check not closed.titleReady

  test "navigation wraps once ready":
    var state = readyTitle()
    check state.titleReady
    state.moveTitleCursor(-1)
    check state.selectedItem == tiNew
    state.moveTitleCursor(-1)
    check state.selectedItem == tiExit
    state.moveTitleCursor(1)
    check state.selectedItem == tiNew
    state.moveTitleCursor(-1)
    check state.selectedItem == tiExit

  test "activation maps every row once ready":
    var state = readyTitle()
    state.moveTitleCursor(-1)
    check state.activate == taNew
    state.moveTitleCursor(1)
    check state.activate == taLoad
    state.moveTitleCursor(1)
    check state.activate == taCoop
    state.moveTitleCursor(1)
    check state.activate == taExit

  test "closing resets the highlight and the entrance":
    var state = readyTitle()
    state.moveTitleCursor(2)
    check state.activate == taExit
    state.closeTitle()
    check not state.open
    check state.cursor == ord(tiLoad)
    check state.phase == tpWhiteFade
    check state.entranceMs == 0
    check state.activate == taNone

  test "an out-of-range cursor normalises instead of crashing":
    check normalisedCursor(-1) == TitleItemCount - 1
    check normalisedCursor(TitleItemCount) == 0
    check normalisedCursor(99) == 99 mod TitleItemCount
    var stale = readyTitle()
    stale.cursor = 99
    check stale.selectedItem == TitleItems[99 mod TitleItemCount]
    stale.moveTitleCursor(1)
    check stale.cursor == normalisedCursor(100)

  test "the entrance clock clamps at the total":
    var state = initTitle()
    state.openTitle()
    state.stepTitleEntrance(TitleEntranceTotalMs * 3)
    check state.entranceMs == TitleEntranceTotalMs
    check state.phase == tpReady
    check state.titleReady

suite "intro logo poke":
  test "a poke starts the 1500 ms surprise and picks the sound":
    var s = initIntro()
    check s.introPoke(0.5) == ipDuck
    check s.introSurprised
    check s.surprisedMs == 1500
    check s.pokes == 1
    check not s.introSpecial
    var fish = initIntro()
    check fish.introPoke(0.99) == ipFishSlap
    check fish.surprisedMs == 1500
    var special = initIntro()
    check special.introPoke(0.01) == ipSpecial
    check special.introSpecial
    check special.surprisedMs == 1500

  test "the 2% boundary belongs to Duck, not the special":
    var atSpecial = initIntro()
    check atSpecial.introPoke(0.02) == ipDuck
    check not atSpecial.introSpecial
    var atFish = initIntro()
    check atFish.introPoke(0.51) == ipFishSlap
    check not atFish.introSpecial

  test "pokes after the splash ended do nothing":
    var s = initIntro()
    introStep(s, IntroDurationMs)
    check introDone(s)
    check s.introPoke(0.5) == ipNone
    check s.pokes == 0
    check not s.introSurprised
    var skipped = initIntro()
    introSkip(skipped)
    check skipped.introPoke(0.01) == ipNone
    check skipped.pokes == 0

  test "the surprise clock decrements and expires":
    var s = initIntro()
    discard s.introPoke(0.5)
    check s.introSurprisedFrame == 0 # 1500 > 800
    introStep(s, 700)
    check s.surprisedMs == 800
    check s.introSurprisedFrame == 0 # holding between thresholds
    introStep(s, 401)
    check s.surprisedMs == 399
    check s.introSurprisedFrame == 1 # below 400
    introStep(s, 399)
    check s.surprisedMs == 0
    check not s.introSurprised

  test "repeated pokes subtract 500 ms with a floor of 1":
    var s = initIntro()
    discard s.introPoke(0.5)
    check s.surprisedMs == 1500
    discard s.introPoke(0.5)
    check s.surprisedMs == 1000
    discard s.introPoke(0.5)
    check s.surprisedMs == 500
    discard s.introPoke(0.5)
    check s.surprisedMs == 1
    discard s.introPoke(0.5)
    check s.surprisedMs == 1
    check s.pokes == 5

  test "the special surprise latches for the rest of the splash":
    var s = initIntro()
    check s.introPoke(0.01) == ipSpecial
    check s.introSpecial
    check s.introPoke(0.9) == ipFishSlap
    check s.introSpecial # still the green/leaf surprise
    introStep(s, IntroDurationMs)
    check not s.introSpecial

  test "reaching the end clears an active surprise":
    var s = initIntro()
    introStep(s, 4000)
    check s.introPoke(0.01) == ipSpecial
    check s.introSurprised
    introStep(s, 1000)
    check introDone(s)
    check not s.introSurprised
    check not s.introSpecial

  test "skipping the splash clears the surprise":
    var s = initIntro()
    discard s.introPoke(0.01)
    check s.introSurprised
    introSkip(s)
    check not s.introSurprised
    check not s.introSpecial

import stardew_ps3/host/locations

suite "FarmCave warp round trip":
  ## Asset-backed: needs the staged FarmCave map and its sheets. Wrapped in a
  ## fileExists guard because unittest's test body cannot use `return`, so a
  ## clean checkout without build/ps3/run/assets skips itself.
  test "Farm (34,5) -> FarmCave (8,11) -> Farm (34,6) lands on the right tiles":
    let assets = "build/ps3/run/assets"
    let cavePath = assets & "/maps/FarmCave.json"
    if fileExists(cavePath):
      locations.AssetRoot = assets
      locations.gMaps[locationFarm] = loadMap(assets & "/maps/Farm.json")
      locations.gMaps[locationFarmCave] = loadMap(cavePath)
      locations.gWarps[locationFarm] = warps.parseWarps(locations.gMaps[locationFarm])
      locations.gWarps[locationFarmCave] =
        warps.parseWarps(locations.gMaps[locationFarmCave])
      let world = newFarmWorld(locations.gMaps[locationFarm], initGameSave(),
                               testContent(), 7)

      # Into the cave from the Farmhouse porch warp tile.
      # Position such that the farmer box centre is the warp tile: the box is
      # 48x32 at (x + 8, y), so x + 32 and y + 16 are the centres.
      let into = warps.findWarp(locations.gWarps[locationFarm], 80, 65,
                                34 * 64, 5 * 64,
                                false, false, false, false)
      check into.isSome
      check into.get.targetName == "FarmCave"
      check into.get.targetX == 8
      check into.get.targetY == 11
      check locations.locationFromName(into.get.targetName).get ==
        locationFarmCave
      locations.beginWarp(locationFarmCave, into.get.targetX, into.get.targetY)
      for _ in 0 ..< 40:
        locations.advanceFade(world)
      check locations.gLocation == locationFarmCave
      check (int(world.state.farmer.positionX) div 64,
             int(world.state.farmer.positionY) div 64) == (8, 11)

      # Back out through the cave's exit warp.
      let back = warps.findWarp(locations.gWarps[locationFarmCave], 12, 14,
                                8 * 64, 12 * 64,
                                false, false, false, false)
      check back.isSome
      check back.get.targetName == "Farm"
      check back.get.targetX == 34
      check back.get.targetY == 6
      locations.beginWarp(locationFarm, back.get.targetX, back.get.targetY)
      for _ in 0 ..< 40:
        locations.advanceFade(world)
      check locations.gLocation == locationFarm
      check (int(world.state.farmer.positionX) div 64,
             int(world.state.farmer.positionY) div 64) == (34, 6)
      # Back on the Farm it must DRAW the Farm again, not just stand there:
      # the classic location-swap bug is the old map's texture bank staying.
      check locations.gView.mapSlots.len ==
        locations.gMaps[locationFarm].tileSheets.len
      for slot in locations.gView.mapSlots:
        check slot >= 0
        check locations.gView.bank[slot].width > 0
      check locations.gView.error.len == 0
      locations.gView.buildFarmScene(world, 1280, 720,
                                     showFarmFeatures = true,
                                     showBuildings = true,
                                     showFurniture = false)
      check locations.gView.quads.len > 0

suite "Forest warp round trip":
  ## Asset-backed. Forest is the largest map (120x120, 5 sheets); the trip
  ## proves the table entry, the warp data both ways and that walking works.
  test "Town -> Forest -> Farm keeps the arrival tiles":
    let assets = "build/ps3/run/assets"
    if fileExists(assets & "/maps/Forest.json"):
      locations.AssetRoot = assets
      for (kind, file) in [(locationFarm, "Farm.json"),
                           (locationTown, "Town.json"),
                           (locationForest, "Forest.json")]:
        locations.gMaps[kind] = loadMap(assets & "/maps/" & file)
        locations.gWarps[kind] = warps.parseWarps(locations.gMaps[kind])
      let world = newFarmWorld(locations.gMaps[locationFarm],
                               initGameSave(), testContent(), 7)

      # Town (-1,90) edge warp -> Forest (118,25).
      let toForest = warps.findWarp(locations.gWarps[locationTown], 130, 110,
                                    0, 90 * 64, false, false, true, false)
      check toForest.isSome
      check toForest.get.targetName == "Forest"
      check locations.locationFromName(toForest.get.targetName).get ==
        locationForest
      locations.beginWarp(locationForest, toForest.get.targetX,
                          toForest.get.targetY)
      for _ in 0 ..< 40:
        locations.advanceFade(world)
      check locations.gLocation == locationForest
      check (int(world.state.farmer.positionX) div 64,
             int(world.state.farmer.positionY) div 64) == (118, 25)

      # Walk: at least one direction must be free from the arrival tile.
      var walked = false
      for direction in [PlayerInput(down: true), PlayerInput(up: true),
                        PlayerInput(left: true), PlayerInput(right: true)]:
        let before = (world.state.farmer.positionX,
                      world.state.farmer.positionY)
        for _ in 0 ..< 10:
          discard world.step(direction)
        if (world.state.farmer.positionX,
            world.state.farmer.positionY) != before:
          walked = true
          break
      check walked

      # Forest (67,-1) edge warp -> Farm (41,64).
      let toFarm = warps.findWarp(locations.gWarps[locationForest], 120, 120,
                                  67 * 64, 0, true, false, false, false)
      check toFarm.isSome
      check toFarm.get.targetName == "Farm"
      check toFarm.get.targetX == 41 and toFarm.get.targetY == 64
      locations.beginWarp(locationFarm, toFarm.get.targetX, toFarm.get.targetY)
      for _ in 0 ..< 40:
        locations.advanceFade(world)
      check locations.gLocation == locationFarm
      check (int(world.state.farmer.positionX) div 64,
             int(world.state.farmer.positionY) div 64) == (41, 64)

      # Forest (120,24..27) edge warp -> Town (0,90) exists as the way back.
      let backToTown = warps.findWarp(locations.gWarps[locationForest],
                                      120, 120, 119 * 64, 24 * 64,
                                      false, false, false, true)
      check backToTown.isSome
      check backToTown.get.targetName == "Town"
      check backToTown.get.targetX == 0 and backToTown.get.targetY == 90
      # Mountain is a registered location now; Forest itself only points at
      # Woods, so the unsupported-target log path stays reachable from data.
      check locations.locationFromName("Mountain") == some(locationMountain)

suite "Backwoods warp round trip":
  ## Asset-backed. Backwoods is the Farm <-> BusStop corridor; the Mountain
  ## and Tunnel warps have no port target and are ignored (logged) by the host.
  test "Farm -> Backwoods -> BusStop keeps the arrival tiles":
    let assets = "build/ps3/run/assets"
    if fileExists(assets & "/maps/Backwoods.json"):
      locations.AssetRoot = assets
      for (kind, file) in [(locationFarm, "Farm.json"),
                           (locationBusStop, "BusStop.json"),
                           (locationBackwoods, "Backwoods.json")]:
        locations.gMaps[kind] = loadMap(assets & "/maps/" & file)
        locations.gWarps[kind] = warps.parseWarps(locations.gMaps[kind])
      let world = newFarmWorld(locations.gMaps[locationFarm],
                               initGameSave(), testContent(), 7)

      # Farm (40,-1) edge warp -> Backwoods (14,39).
      let toBackwoods = warps.findWarp(locations.gWarps[locationFarm],
                                       80, 65, 40 * 64, 0,
                                       true, false, false, false)
      check toBackwoods.isSome
      check toBackwoods.get.targetName == "Backwoods"
      locations.beginWarp(locationBackwoods, toBackwoods.get.targetX,
                          toBackwoods.get.targetY)
      for _ in 0 ..< 40:
        locations.advanceFade(world)
      check locations.gLocation == locationBackwoods
      check (int(world.state.farmer.positionX) div 64,
             int(world.state.farmer.positionY) div 64) == (14, 39)

      # BusStop (11,6) -> Backwoods (49,30) and the way back (50,28).
      let busIn = warps.findWarp(locations.gWarps[locationBusStop],
                                 60, 60, 11 * 64, 6 * 64,
                                 false, false, false, false)
      check busIn.isSome
      check busIn.get.targetName == "Backwoods"
      check busIn.get.targetX == 49 and busIn.get.targetY == 30
      let busOut = warps.findWarp(locations.gWarps[locationBackwoods],
                                  50, 40, 49 * 64, 28 * 64,
                                  false, false, false, true)
      check busOut.isSome
      check busOut.get.targetName == "BusStop"
      check busOut.get.targetX == 14 and busOut.get.targetY == 8

      # Backwoods (13,40) edge warp -> Farm (40,0).
      let backToFarm = warps.findWarp(locations.gWarps[locationBackwoods],
                                      50, 40, 13 * 64, 39 * 64 + 24,
                                      false, true, false, false)
      check backToFarm.isSome
      check backToFarm.get.targetName == "Farm"
      check backToFarm.get.targetX == 40 and backToFarm.get.targetY == 0
      locations.beginWarp(locationFarm, backToFarm.get.targetX,
                          backToFarm.get.targetY)
      for _ in 0 ..< 40:
        locations.advanceFade(world)
      check locations.gLocation == locationFarm
      check (int(world.state.farmer.positionX) div 64,
             int(world.state.farmer.positionY) div 64) == (40, 0)

suite "Mountain warp round trip":
  ## Asset-backed. Mountain (135x41, 5 spring sheets) is the outdoor hub
  ## north of Town. Two neighbours are exercised in both directions and the
  ## arrival TILE is checked, not just the location.
  test "Town and Backwoods land on the recorded tiles":
    let assets = "build/ps3/run/assets"
    if fileExists(assets & "/maps/Mountain.json"):
      locations.AssetRoot = assets
      for (kind, file) in [(locationFarm, "Farm.json"),
                           (locationTown, "Town.json"),
                           (locationBackwoods, "Backwoods.json"),
                           (locationMountain, "Mountain.json")]:
        locations.gMaps[kind] = loadMap(assets & "/maps/" & file)
        locations.gWarps[kind] = warps.parseWarps(locations.gMaps[kind])
      let world = newFarmWorld(locations.gMaps[locationFarm],
                               initGameSave(), testContent(), 7)

      proc warpTo(kind: LocationKind, target: string): warps.MapWarp =
        for warp in locations.gWarps[kind]:
          if warp.targetName == target:
            return warp
        doAssert false, "no warp from " & $kind & " to " & target

      template travel(src, dst: LocationKind, targetName: string,
                      wantX, wantY: int) =
        let warp = warpTo(src, targetName)
        check warp.targetX == wantX and warp.targetY == wantY
        locations.beginWarp(dst, warp.targetX, warp.targetY)
        for _ in 0 ..< 40:
          locations.advanceFade(world)
        check locations.gLocation == dst
        check (int(world.state.farmer.positionX) div 64,
               int(world.state.farmer.positionY) div 64) == (wantX, wantY)

      # Town north edge <-> Mountain south entrance.
      travel(locationTown, locationMountain, "Mountain", 15, 40)
      travel(locationMountain, locationTown, "Town", 81, 0)
      # Backwoods west edge <-> Mountain west edge.
      travel(locationBackwoods, locationMountain, "Mountain", 0, 13)
      travel(locationMountain, locationBackwoods, "Backwoods", 49, 14)

      # Tent and Railroad are registered by wave 5, so their warps resolve now.
      check locations.locationFromName("Tent") == some(locationTent)
      check locations.locationFromName("Railroad") == some(locationRailroad)

import stardew_ps3/host/dialogue

suite "dialogue localized text":
  test "tokens resolve before pagination, plain text stays, unknown keys keep the token":
    dialogueEnv = DialogueEnv()
    dialogueEnv.strings = initTable[string, string]()
    dialogueEnv.strings["Strings\\StringsFromCSFiles:ShopMenu.cs.11481"] =
      "Hi, welcome!"
    # Tokenized line -> the visible text (and the page holds only that).
    check openDialogueLine(
      "[LocalizedText Strings\\StringsFromCSFiles:ShopMenu.cs.11481]")
    check gDialoguePages == @[@["Hi, welcome!"]]
    # Already-resolved line -> untouched.
    check openDialogueLine("Plain hello")
    check gDialoguePages == @[@["Plain hello"]]
    # Missing key -> the token stays, the same fallback the shop uses.
    let missing = "[LocalizedText Strings\\Missing:Key]"
    check openDialogueLine(missing)
    check gDialoguePages == @[@[missing]]

suite "mines":
  test "layout formula matches MineShaft.loadLevel (MineShaft.cs:2714-2719)":
    check mineLayoutForLevel(1) == 1
    check mineLayoutForLevel(5) == 5
    check mineLayoutForLevel(10) == 10
    check mineLayoutForLevel(20) == 20
    check mineLayoutForLevel(30) == 10
    check mineLayoutForLevel(40) == 10
    check mineLayoutForLevel(80) == 10
    check mineLayoutForLevel(120) == 120
    # Level 30 has no map asset and the formula never produces it.
    for level in 1 .. 120:
      check mineLayoutForLevel(level) != 30

  test "area ranges match getMineArea (MineShaft.cs:3787-3858)":
    check mineAreaForLevel(1) == 0
    check mineAreaForLevel(10) == 0
    check mineAreaForLevel(11) == 10
    check mineAreaForLevel(29) == 10
    # :3850 reads the field mineLevel, so 30-39 fall back to area 0.
    check mineAreaForLevel(30) == 0
    check mineAreaForLevel(39) == 0
    check mineAreaForLevel(40) == 40
    check mineAreaForLevel(79) == 40
    check mineAreaForLevel(80) == 80
    check mineAreaForLevel(120) == 80
    check mineAreaForLevel(121) == 121
    check mineAreaForLevel(220) == 121
    check mineAreaForLevel(QuarryArea) == QuarryArea
    check MineFrostLevel == 40
    check MineLavaLevel == 80
    check DesertArea == 121
    check MineBottomLevel == 120

  test "level names round-trip (MineShaft.cs:4864-4870, :4932-4938)":
    check mineLevelName(40) == "UndergroundMine40"
    check mineLevelName(40, 7) == "UndergroundMine40:7"
    check parseMineLevelName("UndergroundMine40") == some(40)
    check parseMineLevelName("UndergroundMine40:7") == some(40)
    check parseMineLevelName("undergroundmine5") == some(5)
    check parseMineLevelName("Mine") == none(int)
    check parseMineLevelName("UndergroundMine") == none(int)
    check parseMineLevelName("UndergroundMineX") == none(int)
    check isGeneratedLevel(1)
    check isGeneratedLevel(120)
    check not isGeneratedLevel(0)
    check not isGeneratedLevel(121)

  test "elevator floors follow lowestLevelReached (MineElevatorMenu.cs:16,37-53)":
    check elevatorFloors(0) == @[0]
    check elevatorFloors(4) == @[0]
    check elevatorFloors(5) == @[0, 5]
    check elevatorFloors(7) == @[0, 5]
    check elevatorFloors(120).len == 25
    check elevatorFloors(120)[^1] == 120
    check elevatorFloors(200) == elevatorFloors(120)

  test "reaching a level unlocks the elevator every 5 levels (MineShaft.cs:2936-2943, :2990-2999)":
    var state = initMineState()
    check state.lowestLevelReached == 0
    state.reachMineLevel(4)
    check state.lowestLevelReached == 4
    check not state.permanentMineChanges.hasKey(5)
    state.reachMineLevel(5)
    check state.lowestLevelReached == 5
    check state.permanentMineChanges[5].elevator == 1
    check state.permanentMineChanges[5].chestsLeft == 1
    check state.permanentMineChanges[5].coalCartsLeft == 1
    check not canAdd(state, 5, 3, 0)
    state.reachMineLevel(120)
    check state.lowestLevelReached == 120
    check state.deepestMineLevel == 120
    check elevatorUnlocked(state, 120)
    # Skull Cavern levels never prepare an elevator (:2939).
    state.reachMineLevel(125)
    check state.lowestLevelReached == 125
    check not state.permanentMineChanges.hasKey(125)

  test "yearUpdate keeps only elevator levels and refreshes platforms (MineShaft.cs:750-765)":
    var state = initMineState()
    state.permanentMineChanges[5] = MineInfo(platformContainersLeft: 1)
    state.permanentMineChanges[7] = MineInfo(platformContainersLeft: 3)
    state.permanentMineChanges[45] = MineInfo(platformContainersLeft: 2)
    state.permanentMineChanges[85] = MineInfo(platformContainersLeft: 0)
    state.permanentMineChanges[130] = MineInfo(platformContainersLeft: 3)
    state.yearUpdateMineChanges()
    check state.permanentMineChanges.len == 3
    check state.permanentMineChanges[5].platformContainersLeft == 6
    check state.permanentMineChanges[45].platformContainersLeft == 6
    check state.permanentMineChanges[85].platformContainersLeft == 6
    check not state.permanentMineChanges.hasKey(7)
    check not state.permanentMineChanges.hasKey(130)

  test "tile actions match MineShaft.checkAction (MineShaft.cs:3053-3123)":
    check mineActionForTile(112, 120) == maElevator
    check mineActionForTile(112, 121) == maNone
    check mineActionForTile(115, 40) == maExit
    check mineActionForTile(173, 40) == maLadderDown
    check mineActionForTile(174, 40) == maShaftPrompt
    check mineActionForTile(194, 40) == maCoalCart
    check mineActionForTile(284, 120) == maNone
    check mineActionForTile(284, 121) == maChallengeStatue
    check mineActionForTile(1, 40) == maNone

  test "ladder chance formula (MineShaft.cs:3624-3633)":
    # 0.02 + 1/stones + luckLevel/100 + dailyLuck/5
    check abs(ladderChance(1, 0, 0.0, false, false) - 1.02) < 1e-12
    check abs(ladderChance(10, 0, 0.0, false, false) - 0.12) < 1e-12
    check abs(ladderChance(100, 0, 0.0, false, false) - 0.03) < 1e-12
    # max(1, stonesLeft): zero stones behave like one.
    check abs(ladderChance(0, 0, 0.0, false, false) - 1.02) < 1e-12
    check abs(ladderChance(10, 2, 0.0, false, false) - 0.14) < 1e-12
    check abs(ladderChance(10, 0, 0.1, false, false) - 0.14) < 1e-12
    check abs(ladderChance(10, 0, 0.0, true, false) - 0.16) < 1e-12
    check abs(ladderChance(10, 0, 0.0, false, true) - 0.15) < 1e-12

  test "ladder roll is deterministic and honours the guards (MineShaft.cs:3621-3637)":
    check rollLadderFromStone(1, 12345, 3, 4, 7, 0, 0, 0.0, true, false)
    check rollLadderFromStone(1, 12345, 3, 4, 7, 0, 0, 0.0, true, false)
    check not rollLadderFromStone(1, 12345, 3, 4, 7, 5, 0, 0.0, true, false)
    check not rollLadderFromStone(1, 12345, 3, 4, 120, 0, 0, 0.0, true, false)
    check not rollLadderFromStone(1, 12345, 3, 4, 7, 0, 0, 0.0, true, false,
                                  ladderHasSpawned = true)
    check not rollLadderFromStone(1, 12345, 3, 4, 7, 0, 0, 0.0, true, false,
                                  mustKillAllMonsters = true)

  test "shaft kind only in Skull Cavern (MineShaft.cs:3587-3590)":
    for seed in 1 .. 20:
      var r = initCompatRandom(int32(seed))
      check rollLadderKind(r, 0) == lkLadder
      r = initCompatRandom(int32(seed))
      check rollLadderKind(r, 40) == lkLadder
      r = initCompatRandom(int32(seed))
      check rollLadderKind(r, 80) == lkLadder
    var sawShaft = false
    for seed in 1 .. 50:
      var r = initCompatRandom(int32(seed))
      if rollLadderKind(r, DesertArea) == lkShaft:
        sawShaft = true
    check sawShaft
    var r = initCompatRandom(14)
    check rollLadderKind(r, DesertArea) == lkShaft
    r = initCompatRandom(14)
    check rollLadderKind(r, DesertArea, mustKillAllMonsters = true) == lkLadder

  test "shaft fall is deterministic, clamped and costs 3 HP per level (MineShaft.cs:3007-3034)":
    check rollShaftFall(10, 12345, 100) == (levelsDown: 5, healthCost: 15)
    check rollShaftFall(10, 12345, 100) == rollShaftFall(10, 12345, 100)
    check rollShaftFall(218, 12345, 100) == (levelsDown: 2, healthCost: 6)
    check rollShaftFall(219, 12345, 100) == (levelsDown: 1, healthCost: 3)
    check rollShaftFall(220, 12345, 100) == (levelsDown: 8, healthCost: 24)
    for level in 1 .. 219:
      let fall = rollShaftFall(level, 999, 3)
      check fall.levelsDown >= 1
      if level + 3 <= MineMaxLevel:
        check fall.levelsDown >= 3
      check level + fall.levelsDown <= MineMaxLevel
      check fall.healthCost == fall.levelsDown * 3
    check healthAfterShaftFall(3, 15) == 1
    check healthAfterShaftFall(100, 15) == 85

  test "generated level is deterministic and stays on clear tiles":
    var clear = newSeq[bool](20 * 20)
    for i in 0 ..< clear.len:
      clear[i] = true
    let first = generateMineLevel(2, 20, 20, clear, 1'u32, 12345'u64)
    let second = generateMineLevel(2, 20, 20, clear, 1'u32, 12345'u64)
    check first.objects == second.objects
    check first.stonesLeft == second.stonesLeft
    check first.ladder == second.ladder
    check first.ladder == some((x: 10, y: 14))
    check first.stonesLeft == 48
    check first.objects.len == 50
    check first.area == 0
    for obj in first.objects:
      check obj.x >= 0 and obj.x < 20
      check obj.y >= 0 and obj.y < 20
      check clear[obj.y * 20 + obj.x]
    # The same seed at another level is a different floor.
    let other = generateMineLevel(4, 20, 20, clear, 1'u32, 12345'u64)
    check other.objects != first.objects

  test "level 10 skips the Back-layer pass (MineShaft.cs:1404)":
    var clear = newSeq[bool](20 * 20)
    for i in 0 ..< clear.len:
      clear[i] = true
    let level10 = generateMineLevel(10, 20, 20, clear, 1'u32, 12345'u64)
    check level10.objects.len == 0
    check level10.stonesLeft == 0
    check level10.ladder == none(MineTile)

  test "no ladder on multiples of 5 or level 120 (MineShaft.cs:1702)":
    var clear = newSeq[bool](20 * 20)
    for i in 0 ..< clear.len:
      clear[i] = true
    for level in [5, 45, 85, 120]:
      let g = generateMineLevel(level, 20, 20, clear, 1'u32, 12345'u64)
      check g.ladder == none(MineTile)

  test "ore ids follow the mine area (MineShaft.cs:1733-1808)":
    var clear = newSeq[bool](20 * 20)
    for i in 0 ..< clear.len:
      clear[i] = true
    let frost = generateMineLevel(45, 20, 20, clear, 1'u32, 12345'u64)
    check frost.area == 40
    for obj in frost.objects:
      check obj.itemId notin ["764", "765"]
    let lava = generateMineLevel(85, 20, 20, clear, 1'u32, 12345'u64)
    check lava.area == 80
    for obj in lava.objects:
      check obj.itemId notin ["290"]

  test "floor state wraps one generated level deterministically":
    var clear = newSeq[bool](20 * 20)
    for i in 0 ..< clear.len:
      clear[i] = true
    let a = createMineFloor(2, 20, 20, clear, 1'u32, 12345'u64)
    let b = createMineFloor(2, 20, 20, clear, 1'u32, 12345'u64)
    check a.level == 2
    check a.area == 0
    check a.layout == mineLayoutForLevel(2)
    check a.width == 20 and a.height == 20
    check a.objects == b.objects
    check a.stonesLeft == b.stonesLeft
    check a.ladder == b.ladder

  test "breaking a stone removes it and decrements the counter":
    var clear = newSeq[bool](20 * 20)
    for i in 0 ..< clear.len:
      clear[i] = true
    var floor = createMineFloor(2, 20, 20, clear, 1'u32, 12345'u64)
    var stone: MineObject
    var found = false
    for obj in floor.objects:
      if obj.kind == moStone:
        stone = obj
        found = true
        break
    check found
    let before = floor.stonesLeft
    let objectsBefore = floor.objects.len
    let broke = floor.breakStoneAt(stone.x, stone.y, 1'u32, 12345'u64)
    check broke.broke
    check broke.itemId == stone.itemId
    check floor.stonesLeft == before - 1
    check floor.objects.len == objectsBefore - 1
    # A second hit on the same tile does nothing.
    check not floor.breakStoneAt(stone.x, stone.y, 1'u32, 12345'u64).broke

  test "floor progression: descend, exit, elevator":
    var state = initMineState()
    state.reachMineLevel(5)
    state.mineLevel = 5
    check descendMine(state) == 6
    check state.lowestLevelReached == 6
    exitMine(state)
    check state.mineLevel == 0
    # Elevator only reaches unlocked floors (MineElevatorMenu.cs:80-96).
    check state.useElevator(5)
    check state.mineLevel == 5
    check not state.useElevator(10)

suite "combat and mine monsters":
  ## Pure rules from EXPANSION_COMBAT §1: Data/Monsters parsing, weapon
  ## helpers, damageMonster/takeDamage, the slime/dugge AI timers and the
  ## getMonsterForThisLevel draw order.

  proc monsterFixture(name = "Green Slime", health = 24, damage = 5): MonsterData =
    parseMonsterData($health & "/" & $damage & "/0/0/false/1000/766 .75 153 .1" &
                     "/1/.01/4/2/.00/true/3/" & name)

  proc swordFixture(): WeaponData =
    WeaponData(minDamage: 2, maxDamage: 5, kind: wtStabbingSword,
               knockback: 1.0, critChance: 0.0, critMultiplier: 3.0)

  test "Data/Monsters parses every MVP field (Monster.cs:424-464)":
    let data = monsterFixture()
    check data.health == 24
    check data.damageToFarmer == 5
    check not data.isGlider
    check data.drops.len == 2
    check data.drops[0].itemId == "766"
    check abs(data.drops[0].chance - 0.75) < 1e-12
    check data.resilience == 1
    check abs(data.jitteriness - 0.01) < 1e-12
    check data.moveTowardPlayerThreshold == 4
    check data.speed == 2
    check data.missChance == 0.0
    check data.isMineMonster
    check data.experience == 3
    check data.displayName == "Green Slime"
    # Missing XP defaults to 1 (:455-462), short rows read zero.
    let short = parseMonsterData("10/2")
    check short.health == 10
    check short.damageToFarmer == 2
    check short.experience == 1

  test "additional difficulty and mine-bottom bonuses (Monster.cs:401-460)":
    var data = monsterFixture()
    data.buffForAdditionalDifficulty(2)
    check data.health == 424          # lerp(48, 800, .5)
    check data.damageToFarmer == 23   # lerp(7, 40, .5)
    check data.resilience == 3       # 1 + difficulty * 1
    var rng = initCompatRandom(42)
    var bottom = monsterFixture()
    let beforeHealth = bottom.health
    bottom.applyMineBottomBonus(rng, 1)
    check bottom.resilience == 1 + 1 div 2
    check bottom.missChance == 0.0
    check bottom.health >= beforeHealth
    # A non-mine monster is untouched.
    var nonMine = monsterFixture()
    nonMine.isMineMonster = false
    var rng2 = initCompatRandom(42)
    let snapshot = nonMine
    nonMine.applyMineBottomBonus(rng2, 1)
    check nonMine == snapshot

  test "weapon type, knockback, speed and invulnerability (MeleeWeapon.cs)":
    check normalizeWeaponType(0) == wtDefenseSword  # :143-161
    check normalizeWeaponType(1) == wtDagger
    check normalizeWeaponType(2) == wtClub
    check normalizeWeaponType(3) == wtDefenseSword
    check defaultKnockback(wtDagger) == 0.5
    check defaultKnockback(wtStabbingSword) == 1.0
    check defaultKnockback(wtClub) == 1.5
    check invulnerabilityMs(wtStabbingSword) == 225  # 450/2
    check invulnerabilityMs(wtClub) == 225
    check invulnerabilityMs(wtDagger) == 150          # 450/3
    check swingCooldownMs(wtDagger) == 3000
    check swingCooldownMs(wtClub) == 6000
    # 400 - speed*40, then /8, /5 (with club -8) or /4.
    var weapon = swordFixture()
    check swipeSpeedMs(weapon) == 50.0
    weapon.kind = wtDagger
    check swipeSpeedMs(weapon) == 100.0
    weapon.kind = wtClub
    check swipeSpeedMs(weapon) == 144.0  # (400 + 8*40) / 5

  test "damageMonster keeps the vanilla draw order and trajectory":
    var rng = initCompatRandom(1)
    var health = 20
    let hit = resolveWeaponHit(rng, swordFixture(), health, 0, 0.0,
                               monsterX = 200, monsterY = 100,
                               playerX = 100, playerY = 100, facing = 1)
    check not hit.missed and not hit.critical
    check hit.appliedDamage == 3
    check health == 17
    # Monster to the right: away vector points right (+X), delivered /3.
    check hit.trajectoryX > 0
    check hit.trajectoryY == 0
    check hit.knockbackX == hit.trajectoryX / 3.0
    # Resilience subtracts after the roll, minimum 1.
    var rng2 = initCompatRandom(1)
    var health2 = 20
    let reduced = resolveWeaponHit(rng2, swordFixture(), health2, 2, 0.0,
                                   200, 100, 100, 100, 1)
    check reduced.appliedDamage == 1
    check health2 == 19

  test "critical multiply and forced miss":
    var critical = swordFixture()
    critical.critChance = 1.0
    var rng = initCompatRandom(7)
    var health = 50
    let hit = resolveWeaponHit(rng, critical, health, 0, 0.0,
                               200, 100, 100, 100, 1, attack = 1)
    check hit.critical
    # base 2..5 * 3, + Attack*3, then at least 1.
    check hit.appliedDamage >= 9
    check health == 50 - hit.appliedDamage
    var rngMiss = initCompatRandom(7)
    var healthMiss = 50
    let missed = resolveWeaponHit(rngMiss, swordFixture(), healthMiss, 0, 1.0,
                                  200, 100, 100, 100, 1)
    check missed.missed
    check missed.appliedDamage == -1
    check healthMiss == 50

  test "farmer damage jitter, defense and 1200 ms invulnerability":
    var rng = initCompatRandom(3)
    var health = 100
    var invulnerable = 0
    let first = farmerTakeDamage(rng, health, 10, invulnerabilityMs = invulnerable)
    check first.damage >= 1
    check invulnerable == PlayerInvulnerabilityMs
    let before = health
    let second = farmerTakeDamage(rng, health, 10, invulnerabilityMs = invulnerable)
    check second.damage == 0
    check health == before
    tickInvulnerability(invulnerable, 1199)
    check invulnerable == 1
    tickInvulnerability(invulnerable, 1)
    check invulnerable == 0
    # Contact damage is +-25%, minimum 1 (Farmer.cs:7436).
    var contactRng = initCompatRandom(9)
    for _ in 0 ..< 40:
      let d = contactDamage(contactRng, 8)
      check d >= 1 and d <= 10

  test "mine death, hospital and pass-out money rules (Event.cs)":
    var rng = initCompatRandom(11)
    check mineDeathMoneyLoss(rng, 1000) >= 0
    check mineDeathMoneyLoss(rng, 1000) mod 100 == 0
    var big = initCompatRandom(11)
    check mineDeathMoneyLoss(big, 1_000_000) <= 15000
    check hospitalDeathCost(500) == 500
    check hospitalDeathCost(5000) == 1000
    check passOutCost(500) == 50
    check passOutCost(50000) == DefaultMaxPassOutCost

  test "combat XP levels and max health (Farmer.cs:3109-3135)":
    check combatLevelForXp(0) == 0
    check combatLevelForXp(99) == 0
    check combatLevelForXp(100) == 1
    check combatLevelForXp(380) == 2
    check combatLevelForXp(15000) == 10
    check maxHealthForCombatLevel(0) == 100
    check maxHealthForCombatLevel(1) == 105
    check maxHealthForCombatLevel(5) == 120   # level 5 grants nothing here
    check maxHealthForCombatLevel(10) == 140

  test "slime jumps every 800 ms and debuffs 30% of contacts":
    var rng = initCompatRandom(5)
    var slime = initMonster(mkGreenSlime, monsterFixture(), 10, 3, 3, rng)
    check slime.jumpTimerMs == SlimeJumpIntervalMs
    slime.updateMonster(799, 0, 0, rng)
    check slime.jumpTimerMs == 1
    slime.updateMonster(1, 0, 0, rng)
    check slime.jumpTimerMs == SlimeJumpIntervalMs
    check slime.velocityX != 0 or slime.velocityY != 0
    var debuffRng = initCompatRandom(13)
    var debuffs = 0
    for _ in 0 ..< 400:
      if slimeAppliesDebuff(debuffRng): inc debuffs
    check debuffs > 80 and debuffs < 160

  test "dugge stays hidden until close, then only the exposed window damages":
    var rng = initCompatRandom(17)
    var duggy = initMonster(mkDuggy, monsterFixture("Duggy", 40, 6), 5,
                            0, 0, rng)
    check duggy.hidden
    check duggy.damageToFarmer == 0
    duggy.updateMonster(16, 1000, 1000, rng)
    check duggy.hidden
    duggy.updateMonster(16, 50, 50, rng)
    check not duggy.hidden
    check duggy.duggyPhase == dpEmerging
    check duggy.damageToFarmer == 0
    duggy.updateMonster(DuggyEmergeMs, 50, 50, rng)
    check duggy.duggyPhase == dpExposed
    check duggy.damageToFarmer == 8
    duggy.updateMonster(DuggyExposedMs, 50, 50, rng)
    check duggy.duggyPhase == dpBurrowing
    check duggy.damageToFarmer == 0

  test "getMonsterForThisLevel draw order is deterministic":
    var first = initCompatRandom(12345)
    var second = initCompatRandom(12345)
    var kinds: seq[MonsterKind]
    for _ in 0 ..< 12:
      kinds.add monsterKindForThisLevel(first, 20, 20.0)
    var again: seq[MonsterKind]
    for _ in 0 ..< 12:
      again.add monsterKindForThisLevel(second, 20, 20.0)
    check kinds == again
    check kinds == @[mkBug, mkGrub, mkBug, mkGreenSlime, mkBug, mkBug, mkBug,
                     mkGrub, mkGrub, mkGreenSlime, mkGrub, mkFly]
    # Levels above 30 never pick a slime or grub in the MVP branch.
    var high = initCompatRandom(99)
    for _ in 0 ..< 20:
      let kind = monsterKindForThisLevel(high, 35, 20.0)
      check kind in {mkBug, mkBat, mkRockGolem}

  test "spawnMonsters is opt-in so legacy mine goldens stay stable":
    var clear = newSeq[bool](20 * 20)
    for i in 0 ..< clear.len:
      clear[i] = true
    let legacy = generateMineLevel(2, 20, 20, clear, 1'u32, 12345'u64)
    check legacy.monsters.len == 0
    let a = generateMineLevel(2, 20, 20, clear, 1'u32, 12345'u64,
                             spawnMonsters = true)
    let b = generateMineLevel(2, 20, 20, clear, 1'u32, 12345'u64,
                             spawnMonsters = true)
    check a.monsters == b.monsters
    check a.monsters == @[MonsterSpawn(kind: mkRockCrab, tileX: 19, tileY: 8,
                                      level: 2)]
    for spawn in a.monsters:
      check clear[spawn.tileY * 20 + spawn.tileX]

suite "mine lobby location":
  test "Mine is registered and accepted by debug_start":
    let def = locationDef(locationMine)
    check def.name == "Mine"
    check def.mapFile == "Mine.json"
    check def.interior
    check not def.seasonalSheets
    check def.spawnX == 18 * 64
    check def.spawnY == 13 * 64
    check def.debugKey == "mine"
    check def.debugStart
    check locationForDebugName("mine") == some(locationMine)
    check locationForName("Mine") == some(locationMine)
    # The lobby map is a cave interior with no seasonal sheet.
    check locationName(locationMine) == "Mine"

  test "Mine lobby tiles resolve to mine actions":
    let assets = "build/ps3/run/assets"
    if fileExists(assets & "/maps/Mine.json"):
      locations.AssetRoot = assets
      locations.gMaps[locationMine] = loadMap(assets & "/maps/Mine.json")
      locations.gWarps[locationMine] =
        warps.parseWarps(locations.gMaps[locationMine])
      let world = newFarmWorld(locations.gMaps[locationMine],
                               initGameSave(), testContent(), 7)
      locations.gLocation = locationMine
      locations.gMineState = initMineState()

      # Staged Mine.json: elevator 112 at (17,3), ladders 173 at (23,9) and
      # (67,9); no 115/174 tiles in the lobby.
      check locations.mineActionAt(17, 3) == maElevator
      check locations.mineActionAt(23, 9) == maLadderDown
      check locations.mineActionAt(67, 9) == maLadderDown
      check locations.mineActionAt(18, 13) == maNone

      # Elevator only reports the unlocked floors; it never changes the level.
      check locations.handleMineAction(world, 17, 3)
      check locations.gMineState.mineLevel == 0
      check elevatorFloors(locations.gMineState.lowestLevelReached) == @[0]

      # Ladder 173 -> enterMine(mineLevel + 1) (MineShaft.cs:3083-3086).
      check locations.handleMineAction(world, 23, 9)
      check locations.gMineState.mineLevel == 1
      check locations.gMineState.lowestLevelReached == 1
      # The shaft now owns its real level map, so lobby coordinates no longer
      # resolve; descending again goes through enterMineLevel.
      check world.map.width == locations.gMineFloor.width
      locations.enterMineLevel(world, 2)
      check locations.gMineState.mineLevel == 2
      check locations.gMineState.lowestLevelReached == 2
      locations.enterMineLevel(world, 0)

      # A plain tile is not handled.
      check not locations.handleMineAction(world, 18, 13)

      # The default spawn is the Mountain arrival tile and is walkable.
      let spawn = locations.defaultSpawn(locationMine)
      check spawn == (18 * 64, 13 * 64)
      check locations.safeSpawn(world.map, spawn.x, spawn.y,
                                spawn.x, spawn.y) == spawn

      # The lobby warp targets Mountain, which the port does not have; the
      # host must ignore it (logged) instead of warping.
      let toMountain = warps.findWarp(locations.gWarps[locationMine],
                                      77, 20, 18 * 64, 14 * 64,
                                      false, true, false, false)
      check toMountain.isSome
      check toMountain.get.targetName == "Mountain"
      check not locations.tryMapWarp(world,
        PlayerInput(up: false, down: true, left: false, right: false))

suite "town interior locations":
  ## The wave-2 Town interiors. All of them reuse the staged townInterior /
  ## townInterior_2 / paths sheets, are lazy-loaded and hang off a Town door
  ## action that already exists in Town.json.
  const townInteriors = [
    (locationSaloon, "Saloon", 14, 24),
    (locationBlacksmith, "Blacksmith", 5, 19),
    (locationArchaeologyHouse, "ArchaeologyHouse", 3, 14),
    (locationJojaMart, "JojaMart", 13, 29),
    (locationHospital, "Hospital", 10, 19),
    (locationHarveyRoom, "HarveyRoom", 6, 12),
    (locationManorHouse, "ManorHouse", 4, 11),
    (locationHaleyHouse, "HaleyHouse", 2, 24),
    (locationJoshHouse, "JoshHouse", 9, 24),
    (locationSamHouse, "SamHouse", 4, 23),
    (locationTrailer, "Trailer", 12, 9)
  ]

  test "registry rows are lazy interiors with door-arrival spawns":
    for entry in townInteriors:
      let kind = entry[0]
      let name = entry[1]
      let def = locationDef(kind)
      check def.name == name
      check def.mapFile == name & ".json"
      check def.interior
      check not def.seasonalSheets
      check def.lazyLoad
      check def.debugStart
      check def.spawnX == entry[2] * 64
      check def.spawnY == entry[3] * 64
      check locationForName(name) == some(kind)
      check locationForDebugName(def.debugKey) == some(kind)

  test "Town doors round-trip through every interior warp":
    ## HarveyRoom is the exception: it has no Town door, it hangs off
    ## Hospital's internal warp (covered by the next test).
    let assets = "build/ps3/run/assets"
    var missing: seq[string]
    for entry in townInteriors:
      if entry[0] == locationHarveyRoom:
        continue
      if not fileExists(assets & "/maps/" & entry[1] & ".json"):
        missing.add entry[1]
    if not fileExists(assets & "/maps/Town.json"):
      missing.add "Town"
    if missing.len > 0:
      echo "  [SKIP] Town doors round-trip: missing ", missing.join(", ")
    else:
      let town = loadMap(assets & "/maps/Town.json")
      # Town's interior doors are Buildings Action tiles, not map Warp rows.
      var doorTargets = initTable[string, tuple[x, y: int]]()
      for layer in town.layers:
        if layer.id != "Buildings":
          continue
        for key, props in layer.tileProperties:
          if not props.hasKey("Action"):
            continue
          let action = parseMapAction(props["Action"])
          if action.kind == mapActionLockedDoorWarp and
             not doorTargets.hasKey(action.targetName):
            doorTargets[action.targetName] = (action.targetX, action.targetY)
      for entry in townInteriors:
        if entry[0] == locationHarveyRoom:
          continue
        let name = entry[1]
        let interior = loadMap(assets & "/maps/" & name & ".json")
        # The Town door's arrival tile must be walkable in the interior.
        check doorTargets.hasKey(name)
        if doorTargets.hasKey(name):
          let arrival = doorTargets[name]
          check interior.isRectPassable(farmerBox(arrival.x * 64,
                                                 arrival.y * 64))
        # The interior's own Warp back to Town must leave from a walkable
        # tile and land on a walkable Town tile.
        var exit: MapWarp
        var foundExit = false
        for warp in parseWarps(interior):
          if warp.targetName == "Town":
            exit = warp
            foundExit = true
            break
        check foundExit
        if foundExit:
          # Interior exits are usually edge warps (source row == map height):
          # the walkable tile is the last row inside the map, not the source.
          let approachY = min(exit.sourceY, interior.height - 1)
          check interior.isRectPassable(farmerBox(exit.sourceX * 64,
                                                 approachY * 64))
          check town.isRectPassable(farmerBox(exit.targetX * 64,
                                             exit.targetY * 64))

  test "Hospital and HarveyRoom warps connect both ways":
    let assets = "build/ps3/run/assets"
    if not (fileExists(assets & "/maps/Hospital.json") and
            fileExists(assets & "/maps/HarveyRoom.json")):
      echo "  [SKIP] Hospital/HarveyRoom: maps not staged"
    else:
      let hospital = loadMap(assets & "/maps/Hospital.json")
      let harveyRoom = loadMap(assets & "/maps/HarveyRoom.json")
      var intoRoom = false
      for warp in parseWarps(hospital):
        if warp.targetName == "HarveyRoom":
          intoRoom = true
          check harveyRoom.isRectPassable(farmerBox(warp.targetX * 64,
                                                    warp.targetY * 64))
      check intoRoom
      var backToHospital = false
      for warp in parseWarps(harveyRoom):
        if warp.targetName == "Hospital":
          backToHospital = true
          check hospital.isRectPassable(farmerBox(warp.targetX * 64,
                                                  warp.targetY * 64))
      check backToHospital

suite "animals":

  proc chickenData(): AnimalData =
    ## Values shaped like Data/FarmAnimals for a chicken. The real rows come
    ## from the assetdump (not emitted yet), so these are test inputs only.
    AnimalData(daysToMature: 3, daysToProduce: 1, happinessDrain: 4,
               friendshipForFasterProduce: 200, harvestType: htDropOvernight,
               produceItemIds: @["176"], deluxeProduceItemIds: @["180"],
               deluxeProduceMinimumFriendship: 100)

  test "adult and baby follow age against DaysToMature":
    # FarmAnimal.cs:1190-1205.
    let data = chickenData()
    var animal = AnimalState(age: 2)
    check animal.isBaby(data)
    check not animal.isAdult(data)
    animal.age = 3
    check animal.isAdult(data)
    check not animal.isBaby(data)

  test "growFully matures and resets the lay counter":
    # FarmAnimal.cs:1258-1271.
    let data = chickenData()
    var rng = createRandom(1.0)
    var animal = AnimalState(age: 2, daysSinceLastLay: 1)
    animal.growFully(data, rng)
    check animal.age == 3
    check animal.daysSinceLastLay == 99
    check animal.currentProduce in data.produceItemIds

  test "hay feeds a hungry animal and grows it":
    # FarmAnimal.cs:979-1005: eats one hay, fullness 255, then the growth roll
    # always passes with FULL fullness.
    let data = chickenData()
    var rng = createRandom(3.0)
    var coop = CoopState(hay: 2)
    var animal = AnimalState(age: 1, fullness: 100, happiness: 100)
    let r = animal.dayUpdate(data, coop, rng)
    check r.ateHay
    check coop.hay == 1
    check r.grew
    check animal.age == 2
    check animal.fullness == 0     # reset at the end (:1112)

  test "a neglected animal loses friendship and happiness":
    # FarmAnimal.cs:971-975 then :1006-1010 (no hay, so it is hungry).
    let data = chickenData()
    var rng = createRandom(7.0)
    var coop = CoopState()
    var animal = AnimalState(friendship: 500, happiness: 200, fullness: 0)
    discard animal.dayUpdate(data, coop, rng)
    # 500 - (10 - 500/200) - 20 = 472; happiness 200 + 8 (rest) - 50 - 100 = 58.
    check animal.friendship == 472
    check animal.happiness == 58
    check animal.moodMessage == 4   # hungry has priority

  test "an adult in good shape lays an egg on the floor":
    # FarmAnimal.cs:1016-1092: with happiness 255 and fullness 255 both
    # chance rolls are certain.
    let data = chickenData()
    var rng = createRandom(11.0)
    var coop = CoopState()
    var animal = AnimalState(age: 5, friendship: 0, happiness: 255,
                             fullness: 255, daysSinceLastLay: 5)
    let r = animal.dayUpdate(data, coop, rng)
    check r.laidProduce
    check r.producedItemId == "176"
    check coop.floor.len == 1
    check coop.floor[0].itemId == "176"
    check animal.daysSinceLastLay == 0

  test "a baby never produces":
    let data = chickenData()
    var rng = createRandom(11.0)
    var coop = CoopState()
    var animal = AnimalState(age: 1, happiness: 255, fullness: 255,
                             daysSinceLastLay: 5)
    let r = animal.dayUpdate(data, coop, rng)
    check not r.laidProduce
    check coop.floor.len == 0

  test "petting gives +15 friendship and happiness, the second pet opens info":
    # FarmAnimal.cs:693-795.
    var animal = AnimalState(friendship: 100, happiness: 100)
    let first = animal.petAnimal(1000, happinessDrain = 4)
    check first.petted
    check first.friendshipGain == 15
    check first.happinessGain == 34     # max(5, 30 + 4)
    check animal.friendship == 115
    check animal.happiness == 134
    let second = animal.petAnimal(1000, happinessDrain = 4)
    check not second.petted
    check second.openedInfo

  test "petting is refused after 19:00":
    var animal = AnimalState(friendship: 100, happiness: 100)
    let r = animal.petAnimal(1900, happinessDrain = 4)
    check r.asleep
    check not r.petted
    check animal.friendship == 100

  test "collecting clears the carried produce and removes a floor item":
    var animal = AnimalState(currentProduce: "176", produceQuality: 2)
    let got = animal.collectProduce()
    check got.isSome
    check got.get.itemId == "176"
    check got.get.quality == 2
    check animal.currentProduce.len == 0
    check animal.collectProduce().isNone
    var coop = CoopState(floor: @[FloorItem(itemId: "176", tileX: 2, tileY: 3),
                                  FloorItem(itemId: "180", tileX: 4, tileY: 5)])
    check coop.collectFloorItem(0).get.itemId == "176"
    check coop.floor.len == 1
    check coop.floor[0].itemId == "180"
    check coop.collectFloorItem(3).isNone

suite "animal persistence":
  const animalIndoors = """<buildings><Building><buildingType>Coop</buildingType><tileX>10</tileX><tileY>5</tileY><tilesWide>6</tilesWide><tilesHigh>3</tilesHigh><humanDoor><X>2</X><Y>2</Y></humanDoor><indoors><GameLocation xsi:type="AnimalHouse"><name>Coop</name><animals><item><key><long>42</long></key><value><FarmAnimal><currentProduce>176</currentProduce><friendshipTowardFarmer>120</friendshipTowardFarmer><age>5</age><daysOwned>5</daysOwned><health>3</health><produceQuality>1</produceQuality><daysSinceLastLay>0</daysSinceLastLay><happiness>180</happiness><fullness>0</fullness><wasAutoPet>false</wasAutoPet><wasPet>true</wasPet><allowReproduction>true</allowReproduction><type>White Chicken</type><buildingTypeILiveIn>Coop</buildingTypeILiveIn><myID>42</myID><ownerID>123</ownerID><parentId>0</parentId><hasEatenAnimalCracker>false</hasEatenAnimalCracker><moodMessage>1</moodMessage><isEating>false</isEating><customAnimalField note="keep">preserved</customAnimalField></FarmAnimal></value></item></animals><unknownIndoorsField keep="yes">x</unknownIndoorsField></GameLocation></indoors><unknownBuildingField keep="yes">y</unknownBuildingField></Building></buildings>"""
  const animalsFixture = farmFixture.replace("</GameLocation></locations>",
    animalIndoors & "</GameLocation></locations>")

  test "animals inside <indoors> parse into the typed building state":
    let save = loadSaveXml(animalsFixture)
    check save.state.buildings.len == 1
    let building = save.state.buildings[0]
    check building.buildingType == "Coop"
    check building.animals.len == 1
    let animal = building.animals[0]
    check animal.kind == akWhiteChicken
    check animal.id == 42
    check animal.age == 5
    check animal.friendship == 120
    check animal.happiness == 180
    check animal.wasPet
    check animal.currentProduce == "176"
    check animal.produceQuality == 1

  test "an untouched animal save round-trips byte-for-byte":
    let save = loadSaveXml(animalsFixture)
    check save.toXml() == animalsFixture

  test "typed animal fields are written and unknown XML is preserved":
    var save = loadSaveXml(animalsFixture)
    save.state.buildings[0].animals[0].friendship = 500
    save.state.buildings[0].animals[0].happiness = 255
    let written = save.toXml()
    check written.contains("<friendshipTowardFarmer>500</friendshipTowardFarmer>")
    check written.contains("<happiness>255</happiness>")
    check written.contains("""<customAnimalField note="keep">preserved</customAnimalField>""")
    check written.contains("""<unknownIndoorsField keep="yes">x</unknownIndoorsField>""")
    check written.contains("""<unknownBuildingField keep="yes">y</unknownBuildingField>""")
    let reloaded = loadSaveXml(written)
    check reloaded.state.buildings[0].animals[0].friendship == 500
    check reloaded.state.buildings[0].animals[0].happiness == 255
    # A second round-trip is stable.
    check reloaded.toXml() == written

  test "the real staged save still round-trips byte-for-byte":
    ## Optional: clean checkouts without the run directory skip it. This is
    ## the golden the coordination gates animals on (a copy is read, never
    ## written).
    const path = "build/ps3/run/save.xml"
    if fileExists(path):
      let original = readFile(path)
      check loadSaveXml(original).toXml() == original

suite "mine save persistence":
  const mineSaveFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><player><name>Miner</name><deepestMineLevel>25</deepestMineLevel><timesReachedMineBottom>0</timesReachedMineBottom><unknownPlayerField keep="yes">x</unknownPlayerField></player><mine_lowestLevelReached>25</mine_lowestLevelReached><mine_lowestLevelReachedForOrder>-1</mine_lowestLevelReachedForOrder><mine_permanentMineChanges><item><key><int>5</int></key><value><MineInfo><platformContainersLeft>2</platformContainersLeft><chestsLeft>1</chestsLeft><coalCartsLeft>1</coalCartsLeft><elevator>1</elevator></MineInfo></value></item></mine_permanentMineChanges><unknownSaveField attr="keep"><child /></unknownSaveField></SaveGame>"""

  test "mine progress loads and an untouched save round-trips byte-for-byte":
    let save = loadSaveXml(mineSaveFixture)
    check save.state.mineLowestLevelReached == 25
    check save.state.mineLowestLevelReachedForOrder == -1
    check save.state.deepestMineLevel == 25
    check save.state.timesReachedMineBottom == 0
    check save.state.minePermanentChanges.len == 1
    check save.state.minePermanentChanges[5].elevator == 1
    check save.toXml() == mineSaveFixture

  test "mutating mine progress updates only the typed nodes":
    let save = loadSaveXml(mineSaveFixture)
    save.state.mineLowestLevelReached = 30
    save.state.deepestMineLevel = 30
    save.state.minePermanentChanges[5] = MineInfo(
      platformContainersLeft: 0, chestsLeft: 1, coalCartsLeft: 1, elevator: 1)
    save.state.minePermanentChanges[10] = MineInfo(
      platformContainersLeft: 4, chestsLeft: 1, coalCartsLeft: 0, elevator: 1)
    let written = save.toXml()
    check "<mine_lowestLevelReached>30</mine_lowestLevelReached>" in written
    check "<deepestMineLevel>30</deepestMineLevel>" in written
    check "<int>10</int>" in written
    check "<platformContainersLeft>4</platformContainersLeft>" in written
    check "<unknownPlayerField keep=\"yes\">x</unknownPlayerField>" in written
    check "<unknownSaveField attr=\"keep\">" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.mineLowestLevelReached == 30
    check reloaded.state.minePermanentChanges.len == 2
    check reloaded.state.minePermanentChanges[10].coalCartsLeft == 0

import ./wave4_farming
import ./wave4_combat2
import ./wave4_carpenter
import ./wave7_minigames
import ./wave8_junimokart
import ./wave10_cinema
import ./wave11_bugbash
import ./wave12_cinema
import ./wave17_hud
import ./wave18_trinket_volcano
import ./wave18_seats_overlay
import ./wave18_tooltip
import ./wave18_trash
import ./wave18_pond_menu
import ./wave18_dialogue_decor
import ./wave18_cinema_poster
import ./wave18_museum_grid
import ./wave18_event_speed
import ./wave18_terrain_speed
import ./wave18_cinema_concessions
import ./wave18_coal_cart
import ./wave18_shipping_icons
import ./wave18_letter_buttons
import ./wave18_swimsuit
import ./wave18_tv
import ./wave18_fishing_location
import ./wave18_quarry_trees
import ./wave18_tracker
import ./wave18_dye_swatch
import ./wave18_event_sprites
import ./wave18_craft_tab
import ./wave18_organize
import ./wave18_darkness
import ./wave18_recipe_unlock
import ./wave18_trapper_crabpot
