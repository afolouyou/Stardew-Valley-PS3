## Shared simulation types extracted from sim/world.nim (Wave 0.5 Lane C).
## Every sim module imports this instead of ./world, breaking the circular
## dependency that blocked earlier split attempts. Contains only type and const
## declarations — no procs, no initialization side effects.

import std/options
import ../content/[data, map]
import ./[calendar, collision, crops, items, model, rng]

type
  FarmWorld* = ref object
    map*: GameMap
    state*: GameSave
    content*: ContentData
    rng*: CompatRandom
    notice*: string
    ## Event-handler registries. Nil until first registration, so the common
    ## case costs nothing per tick. Consumers arrive in Waves 1-2.
    tenMinuteHandlers*: seq[proc(world: FarmWorld)]
    dayStartHandlers*: seq[proc(world: FarmWorld)]
    dayEndHandlers*: seq[proc(world: FarmWorld)]
    seasonChangeHandlers*: seq[proc(world: FarmWorld, newSeason: Season)]

  PlayerInput* = object
    up*: bool
    right*: bool
    down*: bool
    left*: bool
    use*: bool              ## Edge-triggered by the caller, not held state.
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
    actionShipped
    actionBlocked

  ActionResult* = object
    kind*: ActionKind
    tileX*: int
    tileY*: int
    items*: seq[ItemStack]
    message*: string

const
  FixedStepSeconds* = 1.0 / 60.0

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