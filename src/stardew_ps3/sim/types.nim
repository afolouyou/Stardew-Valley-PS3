## Shared simulation types extracted from sim/world.nim (Wave 0.5 Lane C).
## Every sim module imports this instead of ./world, breaking the circular
## dependency that blocked earlier split attempts. Contains only type and const
## declarations — no procs, no initialization side effects.

import std/options
import ../content/[data, map]
import ./[calendar, collision, crops, event_script, fishing, items, model, quarry, rng]
# FarmWorld carries FishingState, so hosts that import sim/world also see the
# fishing vocabulary (phases, FishEntry) without a second import.
export fishing

type
  FarmWorld* = ref object
    map*: GameMap
    ## The Farm location map. Day updates must use it even when the player is
    ## standing somewhere else (sleep happens in the FarmHouse). Host tests
    ## that build the world directly on the Farm map leave this empty.
    farmMap*: GameMap
    state*: GameSave
    content*: ContentData
    rng*: CompatRandom
    notice*: string
    ## Farmer.hasMoved (Farmer.cs:272, :3640, :8386): the FarmHouse Sleep
    ## action only opens after real movement since the last day advance
    ## (GameLocation.cs:3786). Runtime-only; it lives here, not in GameSave, so
    ## save equality and the byte-preserving XML round-trip stay untouched.
    hasMoved*: bool
    ## Farmer tool charge (Farmer.toolPower / toolHold, Farmer.cs:436-438,
    ## :6932-6995; Game1.cs:13030-13050). Runtime-only like hasMoved: the
    ## charge is never saved. `toolChargeMs` accumulates while the use button
    ## is held; each 600 ms tier raises the power used on release.
    toolChargeMs*: int
    toolCharging*: bool
    ## Farmer.passedOut (runtime-only, never saved). passOut sets it after the
    ## forced day advance so the caller can react to the collapse; the next
    ## advanceToNextDay starts by clearing it, mirroring NewDay's reset
    ## (Game1.cs:10380).
    passedOut*: bool
    ## LocationContexts.Default.MaxPassOutCost from data/location_contexts.json.
    ## ps3_main copies the loaded Default value here; an older dump without the
    ## field leaves none and passOut charges nothing.
    maxPassOutCost*: Option[int]
    ## Event-handler registries. Nil until first registration, so the common
    ## case costs nothing per tick. Consumers arrive in Waves 1-2.
    tenMinuteHandlers*: seq[proc(world: FarmWorld)]
    dayStartHandlers*: seq[proc(world: FarmWorld)]
    dayEndHandlers*: seq[proc(world: FarmWorld)]
    seasonChangeHandlers*: seq[proc(world: FarmWorld, newSeason: Season)]
    ## Wave 2 NPC collision hook. Set by ps3_main to a closure over the
    ## npc_facade's npcBlocksTile(handle, tx, ty); nil means "no NPCs block",
    ## which is the pre-Wave-2 behavior and keeps every existing call site and
    ## host test compiling unchanged. The sim layer never learns what an NPC
    ## is - it only asks this predicate - so movement/collision stay free of
    ## std/json and std/tables transitive imports.
    npcBlocker*: proc(tx, ty: int): bool
    ## Wave 3 stochastic weather hook. Set by ps3_main when Data/LocationContexts
    ## is loaded: advanceToNextDay calls it with the freshly seeded daily
    ## stream and replaces weatherForTomorrow with the returned forecast,
    ## matching UpdateWeatherForNewDay consuming Game1.random before any
    ## location DayUpdate (Game1.cs:8851, before the DayUpdate pass). Nil
    ## keeps the anchor-only roll in model.nim, which is correct for pre-dump
    ## installs and every host test.
    weatherReroll*: proc(rng: var CompatRandom): string
    ## Fishing (runtime only, never saved): the rod state machine, the
    ## Data/Locations name of the map ("Farm", "Town", ...) and the clock time
    ## the spot filter reads. Hosts assign location/time each tick.
    fishing*: FishingState
    fishingLocation*: string
    timeOfDay*: int
    ## Festival-day event (runtime only, never saved). fpInactive outside a
    ## festival; the host starts it on entering the festival location inside
    ## the time window and clock.shouldTimePass freezes time while it runs
    ## (Game1.isFestival -> shouldTimePass false, Game1.cs:9277-9282).
    festival*: FestivalEventState
    ## Bath house runtime state (Farmer.swimming / bathingClothes /
    ## swimTimer, Farmer.cs:717, :784). Never serialized: the port does not
    ## type the vanilla <bathingClothes> node yet, and the pool is a
    ## per-visit state. `swimTimerMs` counts down between recovery ticks.
    swimming*: bool
    bathingClothes*: bool
    swimTimerMs*: int
    ## Mountain quarry runtime: stones/ores/trees spawned by
    ## Mountain.quarryDayUpdate (Mountain.cs:238-321). Not saved yet.
    quarry*: QuarryState

  PlayerInput* = object
    up*: bool
    right*: bool
    down*: bool
    left*: bool
    use*: bool              ## Edge-triggered by the caller, not held state.
    useHeld*: bool          ## Held state of the same button. The fishing
                            ## minigame reads the HELD pad state, not the
                            ## press edge (BobberBar.cs:423 reads oldPad.X/A),
                            ## so hosts fill this alongside `use`.
    running*: bool          ## Run button held; selects speed 5 over walk 2
                            ## (Farmer.cs:2694-2710). Default false keeps every
                            ## existing call site compiling unchanged.

  ActionKind* = enum
    actionNone
    actionHoed
    actionWatered
    actionRefilled
    actionPlanted
    actionHarvested
    actionChopped       ## axe cleared a twig/weed from the Paths layer
    actionMined         ## pickaxe broke a small stone
    actionShipped
    actionBlocked
    ## Fishing flow events (fishing_flow.step). The bar itself runs inside
    ## these ticks; hosts map each kind to a cue and the on-screen message.
    actionCast          ## the bobber landed in water
    actionBite          ## a fish is nibbling (800 ms window)
    actionHooked        ## Cross inside the window opened the minigame
    actionFishCaught    ## the minigame was won and the fish collected
    actionFishEscaped   ## the fish got away (minigame lost)

  ActionResult* = object
    kind*: ActionKind
    tileX*: int
    tileY*: int
    items*: seq[ItemStack]
    message*: string

const
  FixedStepSeconds* = 1.0 / 60.0

proc dayUpdateMap*(world: FarmWorld): GameMap =
  ## The Farm map for location DayUpdate work. Falls back to the active map
  ## for host worlds constructed on the Farm map directly.
  if world.farmMap.width > 0: world.farmMap else: world.map

# --- Slot helpers (kept here so extracted modules can call them without
# importing ./world, which would recreate the circular dependency) -----------

proc selectedSlot*(world: FarmWorld): int =
  let index = world.state.farmer.currentToolIndex
  if index >= 0 and index < world.state.farmer.inventory.slots.len:
    index
  else:
    0

proc selectedItem*(world: FarmWorld): Option[ItemStack] =
  let index = world.selectedSlot
  if index >= 0 and index < world.state.farmer.inventory.slots.len:
    world.state.farmer.inventory.slots[index]
  else:
    none(ItemStack)

proc setSelectedSlot*(world: FarmWorld, slot: int) =
  if slot >= 0 and slot < world.state.farmer.inventory.slots.len:
    world.state.farmer.currentToolIndex = slot