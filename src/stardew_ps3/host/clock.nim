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
import ../sim/[calendar, event_script, fatigue, festival, npc_facade, rng,
               types, weather, world]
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

proc handlePassOut*() =
  ## One collapse hand-off. The sim owns the day pass, fee and bed-edge spot;
  ## the host owns the location switch and the view/clock/save follow-up. Only
  ## called from advanceClockAndTickNpcs, after shouldTimePass and the menu
  ## gates have already excluded modal frames.
  let world = clockEnv.world
  let fellLocation = locationName(gLocation)
  let fellInFarmHouse = gLocation == locationFarmHouse
  let previousSeason = world.state.date.season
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
    discard npcUpdateAll(clockEnv.npcHandle, clockEnv.npcTilePassable,
                         gClock.timeOfDay, clockEnv.npcTerrainBonus)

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
    # Green rain belongs to its own event system (Wave 3+); disabled today so
    # IS_GREEN_RAIN_DAY never fires, matching a world where the calendar
    # feature has not unlocked yet.
    greenRainEnabled: false)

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
    rollForecastRng(clockEnv.locationContexts, "Default", makeWeatherContext(),
                    rng, clockEnv.festivals, clockEnv.passiveFestivals)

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
  # The sleep time is the moment the player went to bed; the sim turns it into
  # CalculateMinutesUntilMorning for the overnight machine pass.
  if world.sleep(gClock.timeOfDay):
    gClock.resetForNewDay()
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
