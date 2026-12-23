## Host clock and modal layer extracted from ps3_main (etapa 5).
##
## Owns the game clock instance, the pass-out hand-off, the sleep/shipping
## modal state and the "does time pass" gate. The simulation stays pure: the
## day pass, the pass-out fee and the sleep rules live in sim/world and
## sim/fatigue; this module only drives them and performs the host-side
## follow-up (save, seasonal rebind, status line, shipping report).
##
## Host code only: it may import sim, ui and host/locations. Sim modules never
## import this file.

import std/[options, tables]
import ../sim/[calendar, climate_visual, event_script, fatigue, festival,
               lighting, model, npc_facade, rng, types, volcano, weather,
               world]
import ../ui/[shipping_summary, sleep_prompt]
import ./locations

type
  ClockHooks* = object
    ## Callbacks back into ps3_main for glue that stays there (save, music,
    ## status notice) plus the menus ps3_main still owns (shop, crafting,
    ## GameMenu, machine confirmation). Set once from sdvInit.
    saveNow*: proc()
    refreshMusic*: proc()
    setStatus*: proc(message: string)
    otherModalsOpen*: proc(): bool

  ClockEnv* = object
    ## Live world references and data tables the clock/weather code needs.
    world*: FarmWorld
    npcHandle*: NpcHandle
    uniqueId*: uint64
    festivals*: seq[FestivalInfo]
    passiveFestivals*: Table[string, PassiveFestivalInfo]
    locationContexts*: Table[string, LocationContext]
    npcTilePassable*: proc(tx, ty: int): bool
    npcTerrainBonus*: proc(tx, ty: int): int

var
  gClock*: GameClock
  ## Re-entrancy guard for the synchronous collapse hand-off. FarmWorld.passedOut
  ## is the once-per-day latch (cleared by the next advanceToNextDay); this bool
  ## only stops the same frame from starting a second pass-out while the first
  ## one is still running.
  gPassOutHandling* = false
  ## Bed sleep confirmation. Vanilla turns the FarmHouse bed action into a
  ## Yes/No QuestionDialogue (GameLocation.cs:3786); the pure choice/routing
  ## lives in ui/sleep_prompt, this pair only tracks whether the prompt owns the
  ## pad and which answer is lit.
  gSleepConfirmOpen* = false
  gSleepChoice* = sleepYes
  ## Previous D-pad state for the sleep prompt: navigation is press-driven so a
  ## held direction flips Yes/No once instead of every 60 Hz frame.
  gSleepNavUpPrev* = false
  gSleepNavDownPrev* = false
  ## Overnight shipping report. beginNextDay already sold the bin and credited
  ## the money (Game1.cs:8050-8078); this modal is informational only and is
  ## cleared when the player closes it (Game1.cs:9112-9122). Pages are cached
  ## on open so the draw path never rebuilds the row list per frame.
  gShippingOpen*: ShippingSummaryState
  gShippingPages*: seq[seq[ShippingRow]] = @[]
  ## -1 when no conversation is in flight. The dialogue module writes it; the
  ## time gate above reads it.
  gDialogueNpcIndex* = -1
  clockEnv*: ClockEnv
  clockHooks*: ClockHooks

proc seasonTitle*(date: GameDate): string =
  let season =
    case date.season
    of Spring: "Spring"
    of Summer: "Summer"
    of Fall: "Fall"
    of Winter: "Winter"
  season & " " & $date.day & ", Year " & $date.year

proc otherModalsOpen(): bool =
  not clockHooks.otherModalsOpen.isNil and clockHooks.otherModalsOpen()

proc shouldTimePass*(): bool =
  ## Port of Game1.shouldTimePass (Game1.cs:9277-9310), reduced to the modal
  ## menus the port actually opens. Any open clickable menu freezes the clock;
  ## a DialogueBox is an activeClickableMenu in vanilla (Game1.cs:9539), so the
  ## conversation, shop, crafting page, bed prompt and shipping report all
  ## pause time and NPCs. The host-specific modals (shop, crafting, GameMenu,
  ## machine confirmation) are reported by clockHooks.otherModalsOpen.
  # An active festival event freezes time exactly like any other event:
  # Game1.isFestival() is the first check in shouldTimePass
  # (Game1.cs:9277-9282), before the menu and event branches.
  let festivalRunning = not clockEnv.world.isNil and
    clockEnv.world.festival.festivalActive
  not festivalRunning and
    not gSleepConfirmOpen and gDialogueNpcIndex < 0 and
    not gShippingOpen.open and not otherModalsOpen()

proc saveNowHook() =
  if not clockHooks.saveNow.isNil:
    clockHooks.saveNow()

proc refreshMusicHook() =
  if not clockHooks.refreshMusic.isNil:
    clockHooks.refreshMusic()

proc statusHook(message: string) =
  if not clockHooks.setStatus.isNil:
    clockHooks.setStatus(message)

proc syncGreenRainFlag*(consumedForecast: string) =
  ## Repairs the persisted sky flags after a day advance from the forecast
  ## that was consumed for the new day (captured BEFORE world.sleep/passOut,
  ## which overwrite weatherForTomorrow with the next roll).
  ## Game1.ApplyWeatherForNewDay sets
  ## IsRaining/IsSnowing/IsLightning/IsDebrisWeather/IsGreenRain from the
  ## resolved LocationWeather (Game1.cs:8872-8880). sim/model now maps every
  ## forecast through skyFlagsFor, but this repair stays as the host-side
  ## guard (the typed flags live in the save) and applies the same
  ## getWeatherModificationsForDate anchors the consumed forecast went through,
  ## so it can never clobber an anchor-forced Rain with the raw roll.
  let world = clockEnv.world
  if world.isNil:
    return
  let season = world.state.date.season
  let forecast = weatherOverridesForDate(
    world.state.date, world.state.daysPlayed, clockEnv.uniqueId, consumedForecast,
    clockEnv.festivals.festivalOn(world.state.date).isSome)
  let flags = skyFlagsFor(forecast, season)
  world.state.isRaining = flags.raining
  world.state.isSnowing = flags.snowing
  world.state.isLightning = flags.lightning
  world.state.isDebrisWeather = flags.debris

proc handlePassOut*() =
  ## One collapse hand-off. The sim owns the day pass, fee and bed-edge spot;
  ## the host owns the location switch and the view/clock/save follow-up. Only
  ## called from advanceClockAndTickNpcs, after shouldTimePass and the menu
  ## gates have already excluded modal frames.
  let world = clockEnv.world
  let fellLocation = locationName(gLocation)
  let fellInFarmHouse = gLocation == locationFarmHouse
  let previousSeason = world.state.date.season
  # The forecast consumed for the new day is the current weatherForTomorrow;
  # capture it before the day pass overwrites it with the next roll.
  let consumedForecast = world.state.weatherForTomorrow
  # Pass the collapse clock so the sim can run CalculateMinutesUntilMorning
  # (2600 -> 400) through the overnight machine pass before the day update.
  if not world.passOut(fellLocation, gClock.timeOfDay):
    return
  let wakeX = int(world.state.farmer.positionX)
  let wakeY = int(world.state.farmer.positionY)
  let wakeFacing = world.state.farmer.facing
  if not fellInFarmHouse:
    # Reuse the normal entry path so FarmHouse's map and texture bank load
    # exactly like a warp. useLocation resets spawn/facing, so reapply the
    # sim's bed-edge result afterwards.
    useLocation(world, locationFarmHouse, wakeX, wakeY)
    world.state.farmer.positionX = float32(wakeX)
    world.state.farmer.positionY = float32(wakeY)
    world.state.farmer.facing = wakeFacing
  gClock.resetForNewDay()
  syncGreenRainFlag(consumedForecast)
  saveNowHook()
  # Same seasonal rebind treatment as performSleep. When the collapse came
  # from another map, useLocation already loaded FarmHouse's new-season view.
  if world.state.date.season != previousSeason:
    if fellInFarmHouse:
      rebindSeasonalView(world, false)
  else:
    refreshMusicHook()
  # Vanilla's pass-out is not a sleep, so do not open the shipping summary
  # here even though the day advance produced one.
  statusHook("You passed out...")

## Day key of the last "rain2 vs rain" draw. Game1.random.NextBool() is
## consumed once per rainy day here; the vanilla call happens inside
## NPC.TryLoadSchedule (NPC.cs:5838-5845), which can run more than once per NPC.
## Reproducing that exact draw count needs the full update order, so the port
## draws one per rainy day from the same shared stream (world.rng).
var lastNpcRain2Day = ""

proc syncNpcContext*(world: FarmWorld, handle: NpcHandle, location: string,
                     uniqueId: uint64) =
  ## Push the world state NPC.TryLoadSchedule and NPC.ReadNpcHomeData read
  ## into the runtime: date, weather, current location, mail, per-NPC hearts
  ## and the married set (NPC.cs:5754-5920, :851-866). Cheap enough for the
  ## ten-minute boundary; the runtime only re-spawns schedules when the clock
  ## goes backwards (new day), which is when these inputs actually matter.
  if world.isNil or int(handle) == -1:
    return
  let state = world.state
  let date = state.date
  npcSetDayContext(handle, ord(date.season), date.day, date.year,
                   state.isRaining,
                   isGreenRainDay(date.day, date.season, date.year, uniqueId),
                   location)
  npcSetMailReceived(handle, state.farmer.mail.received,
                     state.farmer.mail.mailbox, state.farmer.mail.forTomorrow)
  # Home-condition clock inputs (GameStateQuery): DAYS_PLAYED/TIME come from
  # the save and clock, IS_GREEN_RAIN_DAY looks at tomorrow
  # (GameStateQuery.cs:366-372).
  var tomorrow = date
  tomorrow.advanceDay()
  npcSetHomeClock(handle, int(state.daysPlayed), gClock.timeOfDay,
                  isGreenRainDay(tomorrow.day, tomorrow.season, tomorrow.year,
                                 uniqueId))
  # Every festival date key of the year, for IS_FESTIVAL_DAY offsets.
  var festivalKeys: seq[string] = @[]
  for fest in clockEnv.festivals:
    festivalKeys.add fest.id
  npcSetFestivalKeys(handle, festivalKeys)
  # Passive festival schedule keys (NPC.cs:5775-5797): active today means the
  # window matches and the condition passes. Same fail-closed condition policy
  # as isPassiveActiveToday (only an empty condition is modelled); the day
  # number is Utility.GetDayOfPassiveFestival (Utility.cs:5571-5579).
  var passiveIds: seq[string] = @[]
  var passiveDays: seq[int] = @[]
  for id, info in clockEnv.passiveFestivals:
    if info.season != date.season or date.day < info.startDay or
       date.day > info.endDay or info.condition.len > 0:
      continue
    passiveIds.add id
    passiveDays.add date.day - info.startDay + 1
  npcSetPassiveFestivals(handle, passiveIds, passiveDays)
  # rain2 vs rain: one draw on the first sync of each rainy day.
  let dayKey = $date.year & "/" & $ord(date.season) & "/" & $date.day
  if state.isRaining:
    if dayKey != lastNpcRain2Day:
      lastNpcRain2Day = dayKey
      npcSetRain2Preference(handle, world.rng.nextBool())
  else:
    npcSetRain2Preference(handle, false)
  var names: seq[string] = @[]
  var hearts: seq[int] = @[]
  var married: seq[string] = @[]
  var relationshipTypes: seq[string] = @[]
  for name, friendship in state.friendships:
    names.add name
    hearts.add max(0, friendship.points) div 250
    # NPC.isMarried checks Farmer.spouse; the friendship Status is the same
    # partner entry, but spouse is authoritative.
    if name == state.farmer.spouse:
      married.add name
    # One FriendshipStatus per entry, mapped exactly like
    # GameStateQuery.PLAYER_NPC_RELATIONSHIP's IsMatch
    # (GameStateQuery.cs:1585-1620).
    relationshipTypes.add block:
      case friendship.status
      of friendFriendly: "friendly"
      of friendDated: "dating"
      of friendEngaged: "engaged"
      of friendMarried:
        if friendship.roommateMarriage: "roommate" else: "married"
      of friendDivorced:
        if friendship.roommateMarriage: "" else: "divorced"
  npcSetFriendships(handle, names, hearts, married, relationshipTypes)

proc advanceClockAndTickNpcs*() =
  ## Single owner of the game clock step and NPC motion. Vanilla's frame loop
  ## runs Character.MovePosition every frame and pulls schedule entries on
  ## ten-minute boundaries (Game1.cs:5882-6023); the port mirrors both here.
  ## advanceWorldClock owns the clock step and dispatches exactly one
  ## fireTenMinuteTick (and therefore one machine passTimeForObjects step) per
  ## ten-minute boundary; do not call the machine tick again here.
  ## NpcHandle is a distinct int, so equality goes through its underlying value
  ## rather than lifting == onto the nominal type.
  if not shouldTimePass():
    # An open menu freezes the clock and the villagers exactly like vanilla:
    # Game1.cs:6052 gates the time step on shouldTimePass, and
    # GameLocation.cs:4350-4354 skips NPC update when it returns false.
    return
  let world = clockEnv.world
  let steps = world.advanceWorldClock(gClock, FixedStepSeconds)
  # Game1.cs:6452's collapse check runs once, after the clock step, and only
  # while no menu/fade/warp owns the frame. passedOut is the once-per-day
  # latch (cleared by the next advanceToNextDay); the bool covers re-entry
  # during the synchronous hand-off.
  if not gPassOutHandling and not world.passedOut and
     gFadeDirection == 0 and gPendingWarp.isNone and
     passOutDue(world.state.farmer.stamina, gClock.timeOfDay):
    gPassOutHandling = true
    try:
      handlePassOut()
    finally:
      gPassOutHandling = false
    return
  if int(clockEnv.npcHandle) != -1:
    # Per-frame pixel walk (PathFindController.cs:163 -> Character.cs:822+):
    # speed 2 px per fixed step at 60 Hz reproduces vanilla's 840 px per
    # ten-minute step exactly. Runs every tick, not only on ten-minute
    # boundaries.
    npcWalkFrame(clockEnv.npcHandle)
  if steps > 0 and int(clockEnv.npcHandle) != -1 and
     not clockEnv.npcTilePassable.isNil and
     not clockEnv.npcTerrainBonus.isNil:
    # Refresh date/weather/hearts/mail before the schedule tick so a new day
    # (the backwards clock step inside updateAll) re-spawns against today's
    # keys, and so the season never stays frozen at boot.
    syncNpcContext(clockEnv.world, clockEnv.npcHandle, locationName(gLocation),
                   clockEnv.uniqueId)
    discard npcUpdateAll(clockEnv.npcHandle, clockEnv.npcTilePassable,
                         gClock.timeOfDay, clockEnv.npcTerrainBonus,
                         locationName(gLocation))

proc makeWeatherContext*(): WeatherContext =
  ## Everything sim/weather's evaluator needs from the live world. daysPlayed
  ## comes straight from the save: Game1.stats.DaysPlayed is persisted in
  ## <stats> and drives CreateRandomSeed exactly as stored (Game1.cs:7857) —
  ## no date re-derivation, which would be off by one against the 0-based
  ## counter.
  WeatherContext(
    date: clockEnv.world.state.date,
    daysPlayed: uint32(clockEnv.world.state.daysPlayed),
    stepsTaken: clockEnv.world.state.farmer.stepsTaken,
    uniqueIdForThisGame: clockEnv.uniqueId,
    # Farmer.DailyLuck: the shared roll plus the Special Charm, clamped. Only
    # the @addDailyLuck modifier reads it, but it is cheap and keeps the
    # evaluator able to reproduce every RANDOM term.
    dailyLuck: effectiveDailyLuck(clockEnv.world.state),
    # Green rain has no unlock gate in vanilla: Utility.isGreenRainDay exists
    # from year 1 (Utility.cs:4928-4941) and getWeatherModificationsForDate
    # forces it whenever the date matches (Game1.cs:8801-8804). The old
    # `false` here suppressed IS_GREEN_RAIN_DAY entirely (AUDIT og01).
    greenRainEnabled: true)

proc outdoorsHere*(): bool =
  ## Whether the current location draws the outdoor sky. locationDef().interior
  ## is the port's IsOutdoors flag (content/locations_data).
  not locationDef(gLocation).interior

proc currentSky*(): SkyKind =
  ## Today's sky for lighting, particles and the HUD icon, derived from the
  ## persisted Game1 flags. Green rain wins because the date forces it; winter
  ## rain is snow (vanilla converts precipitation in winter); lightning
  ## implies rain.
  if clockEnv.world.isNil:
    return skyClear
  let date = clockEnv.world.state.date
  let green = isGreenRainDay(date.day, date.season, date.year,
                             clockEnv.uniqueId)
  let snow = clockEnv.world.state.isSnowing or
    (date.season == Winter and clockEnv.world.state.isRaining)
  skyKindFor(green, snow, clockEnv.world.state.isLightning,
             clockEnv.world.state.isRaining,
             clockEnv.world.state.isDebrisWeather)

proc currentLight*(lightLevel = 0.0,
                   indoor = IndoorLight,
                   night = IndoorNightLight): LightRgb =
  ## Game1.outdoorLight + Game1.ambientLight composited for the current
  ## location and clock. The formulas live in sim/lighting; this only feeds
  ## them the live clock and location values. `lightLevel` is
  ## GameLocation.lightLevel and `indoor`/`night` are the map's
  ## AmbientLight/AmbientNightLight overrides (GameLocation.cs:6162-6181,
  ## :7186); the defaults reproduce a location with no override and no lamp.
  if clockEnv.world.isNil:
    return LightWhite
  let outdoors = outdoorsHere()
  let raining = clockEnv.world.state.isRaining
  let season = clockEnv.world.state.date.season
  let ambient = ambientLight(outdoors, false, raining, gClock.timeOfDay,
                             gClock.accumulatedMs, season, indoor, night,
                             lightLevel = lightLevel)
  let outdoor = outdoorLight(gClock.timeOfDay, gClock.accumulatedMs,
                             RealMsPerTenGameMinutes, season, raining,
                             ambient)
  compositedLight(outdoor, ambient, outdoors, raining)

proc installWeatherReroll*() =
  ## Wire the world's weatherReroll hook to sim/weather's pure evaluator once
  ## the world exists. The hook runs inside FarmWorld.advanceToNextDay on the
  ## freshly seeded morning stream, so the forecast roll consumes the same
  ## shared Game1.random that Farm.DayUpdate's litter draws continue from
  ## (UpdateWeatherForNewDay passes `random` straight into
  ## UpdateDailyWeather, Game1.cs:8851). Pre-dump installs leave the hook nil
  ## and keep the anchor-only roll.
  if clockEnv.locationContexts.len == 0:
    return
  clockEnv.world.weatherReroll = proc(rng: var CompatRandom): string {.closure.} =
    # The two optional tables drive the pre-ladder short-circuits
    # (LocationWeather.cs:158-170): an active festival tomorrow forces
    # "Festival", an active passive festival forces "Sun", and only then does
    # the declarative condition ladder run. Empty tables disable both gates,
    # which is why pre-dump installs still get correct early-game skies.
    let ctx = makeWeatherContext()
    # Only the stochastic ladder runs here. getWeatherModificationsForDate's
    # deterministic anchors are applied to the CONSUMED forecast inside
    # sim/model.applyWeatherForNewDay (Game1.cs:8834 runs before :8851), so
    # re-applying them to tomorrow's roll would shift the tutorial-day
    # guarantees by one day (AUDIT og01).
    rollForecastRng(clockEnv.locationContexts, "Default", ctx,
                    rng, clockEnv.festivals,
                    clockEnv.passiveFestivals)


const ShippingRowsPerPage = 10

proc openShippingModal*() =
  ## Push the overnight report over the new day, but only when the sleep path
  ## actually produced lines. The money is already in the wallet at this point;
  ## this only builds the display rows (Game1.cs:9112-9122).
  if openShippingSummary(gShippingOpen, clockEnv.world.state.shippingSummary):
    gShippingPages = paginateShipping(
      shippingRows(clockEnv.world.state.shippingSummary), ShippingRowsPerPage)
  else:
    gShippingPages = @[]

proc performSleep*() =
  ## The pre-existing sleep path, extracted so the prompt's Yes answer can call
  ## it after closing. No behavior change: advance the day, reset the clock,
  ## save, and rebind seasonal art when the season rolled over.
  let world = clockEnv.world
  let previousSeason = world.state.date.season
  # Capture today's consumed forecast before the day pass overwrites it.
  let consumedForecast = world.state.weatherForTomorrow
  # The sleep time is the moment the player went to bed; the sim turns it into
  # CalculateMinutesUntilMorning for the overnight machine pass.
  if world.sleep(gClock.timeOfDay):
    gClock.resetForNewDay()
    # Caldera.DayUpdate (Caldera.cs:103-110): a visit today queues the volcano
    # shortcut mail for tomorrow. Runs after the day pass, like the vanilla
    # DayUpdate of the new day.
    calderaDayUpdate(world.state.farmer.mail, gCalderaVisited)
    gCalderaVisited = false
    syncGreenRainFlag(consumedForecast)
    saveNowHook()
    statusHook("Slept - " & seasonTitle(world.state.date))
    # B2: sleeping across a season boundary must recompose the texture bank
    # for the new season before the player walks outside; otherwise Farm,
    # Bus Stop and Town keep showing the old season's sheets until the next
    # warp. Indoors (this is always FarmHouse here) has no seasonal sheet,
    # so only the outdoor locations need the rebind.
    if world.state.date.season != previousSeason:
      rebindSeasonalView(world, false)
    else:
      refreshMusicHook()
    openShippingModal()
