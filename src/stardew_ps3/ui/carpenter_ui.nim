## Pure state for the carpenter, animal purchase and animal query menus.
##
## The host translates pad edges into the small input records below, applies
## the returned events to the save/world, and hands the state to
## render/carpenter_view. Nothing here touches RSX, textures, the map or XML.
##
## Vanilla anchors:
##   CarpenterMenu.cs:167-205, :318-405   blueprint list / OK / demolish / move
##   CarpenterMenu.cs:473-530            ghost placement cursor
##   PurchaseAnimalsMenu.cs:81-802       species list, building placement, naming
##   AnimalQueryMenu.cs:66-612           name, sell and move an animal

import std/[options, strutils]

type
  CarpenterEntryKind* = enum
    cekBlueprint
    cekUpgrade
    cekMove
    cekDemolish

  CarpenterEntry* = object
    ## One row the host resolved from Data/Buildings and the save. `enabled`
    ## is the affordability/validity gate; selecting a disabled row only
    ## shows `detail`.
    kind*: CarpenterEntryKind
    id*: string
    label*: string
    detail*: string
    enabled*: bool

  CarpenterInput* = object
    ## Press edges only.
    up*, down*, left*, right*, confirm*, cancel*: bool

  CarpenterUiEvent* = enum
    cueNone
    cueChanged          ## cursor or ghost moved
    cueClose            ## leave the menu
    cueSelect           ## an entry was confirmed (host resolves it)
    cuePlaceConfirm     ## ghost placement accepted
    cuePlaceCancel      ## ghost placement abandoned

  CarpenterUiState* = object
    open*: bool
    entries*: seq[CarpenterEntry]
    cursor*: int
    ## Ghost placement: the host started it after a blueprint was selected.
    placing*: bool
    placeX*, placeY*: int
    ## Animation phase in fixed-step ticks; the view pulses the ghost from it.
    placeTicks*: int
    message*: string
    messageTicks*: int
    ## Building the action targets (move/demolish/upgrade), -1 for a new build.
    targetBuilding*: int
    ## Blueprint being placed (empty for move/demolish).
    pendingId*: string

  AnimalShopPhase* = enum
    aspChoose     ## species list
    aspPlace      ## pick the Coop/Barn under the cursor
    aspName       ## name the new animal

  AnimalShopEntry* = object
    animalId*: string
    label*: string
    house*: string
    price*: int
    available*: bool
    detail*: string

  AnimalShopEvent* = enum
    aseNone
    aseChanged
    aseClose
    aseNameConfirmed   ## host: adopt the animal into the chosen building
    aseNoRoom

  AnimalShopState* = object
    open*: bool
    entries*: seq[AnimalShopEntry]
    cursor*: int
    phase*: AnimalShopPhase
    chosen*: string        ## Data/FarmAnimals key
    ## Placement targets, kept in step with the save by the host.
    buildingLabels*: seq[string]
    buildingValid*: seq[bool]
    buildingIndex*: int
    name*: string
    nameChoices*: seq[string]
    nameCursor*: int
    message*: string

  AnimalQueryRow* = enum
    aqrRename
    aqrMove
    aqrSell
    aqrBack

  AnimalQueryEvent* = enum
    aqeNone
    aqeChanged
    aqeClose
    aqeRename
    aqeSell
    aqeMove

  AnimalQueryState* = object
    open*: bool
    buildingIndex*: int
    animalIndex*: int
    cursor*: int
    name*: string
    nameChoices*: seq[string]
    nameCursor*: int
    moving*: bool
    moveTarget*: int
    moveLabels*: seq[string]
    moveValid*: seq[bool]
    message*: string

const
  AnimalNameChoices* = [
    "Chicken", "Hen", "Cluck", "Nugget", "Daisy", "Bessie", "Moo", "Clover",
    "Pepper", "Maple", "Wooly", "Oinky", "Quackers", "Dino"
  ]

proc initCarpenterUi*(): CarpenterUiState =
  CarpenterUiState(targetBuilding: -1)

proc openCarpenterUi*(state: var CarpenterUiState, entries: seq[CarpenterEntry],
                      tileX, tileY: int) =
  state = initCarpenterUi()
  state.open = true
  state.entries = entries
  state.cursor = 0
  state.placeX = tileX
  state.placeY = tileY

proc setCarpenterEntries*(state: var CarpenterUiState, entries: seq[CarpenterEntry]) =
  state.entries = entries
  if state.cursor >= state.entries.len:
    state.cursor = max(0, state.entries.len - 1)

proc selectedEntry*(state: CarpenterUiState): Option[CarpenterEntry] =
  if state.cursor < 0 or state.cursor >= state.entries.len:
    return none(CarpenterEntry)
  some(state.entries[state.cursor])

proc setMessage*(state: var CarpenterUiState, message: string) =
  state.message = message
  state.messageTicks = 180

proc beginPlacement*(state: var CarpenterUiState, id: string,
                     tileX, tileY: int, targetBuilding = -1) =
  state.placing = true
  state.pendingId = id
  state.placeX = tileX
  state.placeY = tileY
  state.placeTicks = 0
  state.targetBuilding = targetBuilding

proc cancelPlacement*(state: var CarpenterUiState) =
  state.placing = false
  state.targetBuilding = -1
  state.pendingId = ""

proc tickCarpenterUi*(state: var CarpenterUiState) =
  ## Fixed-step animation/notice tick. The host calls it every simulation step.
  if state.messageTicks > 0:
    dec state.messageTicks
    if state.messageTicks == 0:
      state.message = ""
  if state.placing:
    inc state.placeTicks

proc handleCarpenterInput*(state: var CarpenterUiState,
                           input: CarpenterInput): CarpenterUiEvent =
  ## One tick of carpenter input. In placement mode the D-pad moves the ghost
  ## one tile and Cross/Circle confirm or cancel; otherwise the list navigates.
  if not state.open:
    return cueNone
  if state.placing:
    if input.up:
      dec state.placeY
      return cueChanged
    if input.down:
      inc state.placeY
      return cueChanged
    if input.left:
      dec state.placeX
      return cueChanged
    if input.right:
      inc state.placeX
      return cueChanged
    if input.confirm:
      return cuePlaceConfirm
    if input.cancel:
      state.cancelPlacement()
      return cuePlaceCancel
    return cueNone
  if input.up:
    state.cursor = max(0, state.cursor - 1)
    return cueChanged
  if input.down:
    state.cursor = min(max(0, state.entries.len - 1), state.cursor + 1)
    return cueChanged
  if input.confirm:
    return cueSelect
  if input.cancel:
    state.open = false
    return cueClose
  cueNone

# --- animal purchase -------------------------------------------------------

proc initAnimalShop*(): AnimalShopState =
  AnimalShopState(buildingIndex: 0)

proc openAnimalShop*(state: var AnimalShopState, entries: seq[AnimalShopEntry],
                     buildingLabels: seq[string], buildingValid: seq[bool]) =
  state = initAnimalShop()
  state.open = true
  state.entries = entries
  state.buildingLabels = buildingLabels
  state.buildingValid = buildingValid
  state.phase = aspChoose

proc setAnimalShopBuildings*(state: var AnimalShopState,
                             labels: seq[string], valid: seq[bool]) =
  state.buildingLabels = labels
  state.buildingValid = valid
  if state.buildingIndex >= labels.len:
    state.buildingIndex = max(0, labels.len - 1)

proc chosenEntry*(state: AnimalShopState): Option[AnimalShopEntry] =
  if state.cursor < 0 or state.cursor >= state.entries.len:
    return none(AnimalShopEntry)
  some(state.entries[state.cursor])

proc confirmAnimalPlacement*(state: var AnimalShopState): AnimalShopEvent =
  ## Called by the host when the placement cursor is confirmed. Moves to the
  ## naming step only when the target building can take the animal.
  if state.buildingIndex < 0 or state.buildingIndex >= state.buildingValid.len or
     not state.buildingValid[state.buildingIndex]:
    state.message = "That building has no room for this animal."
    return aseNoRoom
  state.phase = aspName
  state.nameChoices = @AnimalNameChoices
  state.nameCursor = 0
  state.name = state.nameChoices[0]
  aseChanged

proc handleAnimalShopInput*(state: var AnimalShopState,
                            input: CarpenterInput): AnimalShopEvent =
  if not state.open:
    return aseNone
  case state.phase
  of aspChoose:
    if input.up:
      state.cursor = max(0, state.cursor - 1)
      return aseChanged
    if input.down:
      state.cursor = min(max(0, state.entries.len - 1), state.cursor + 1)
      return aseChanged
    if input.confirm:
      let entry = state.chosenEntry()
      if entry.isNone or not entry.get.available:
        state.message = "You can't buy that animal yet."
        return aseChanged
      state.chosen = entry.get.animalId
      state.phase = aspPlace
      return aseChanged
    if input.cancel:
      state.open = false
      return aseClose
  of aspPlace:
    if input.up or input.left:
      state.buildingIndex = max(0, state.buildingIndex - 1)
      return aseChanged
    if input.down or input.right:
      state.buildingIndex = min(max(0, state.buildingLabels.len - 1),
                                state.buildingIndex + 1)
      return aseChanged
    if input.confirm:
      return state.confirmAnimalPlacement()
    if input.cancel:
      state.phase = aspChoose
      return aseChanged
  of aspName:
    if input.left:
      state.nameCursor = max(0, state.nameCursor - 1)
      state.name = state.nameChoices[state.nameCursor]
      return aseChanged
    if input.right:
      state.nameCursor = min(state.nameChoices.len - 1, state.nameCursor + 1)
      state.name = state.nameChoices[state.nameCursor]
      return aseChanged
    if input.confirm:
      if state.name.strip.len == 0:
        state.name = state.nameChoices[0]
      state.open = false
      return aseNameConfirmed
    if input.cancel:
      state.phase = aspPlace
      return aseChanged
  aseNone

# --- animal query ----------------------------------------------------------

proc openAnimalQuery*(state: var AnimalQueryState, buildingIndex, animalIndex: int,
                      currentName: string) =
  state = AnimalQueryState(open: true, buildingIndex: buildingIndex,
                           animalIndex: animalIndex, name: currentName,
                           nameChoices: @AnimalNameChoices, moveTarget: 0)
  for i, choice in state.nameChoices:
    if choice == currentName:
      state.nameCursor = i

proc handleAnimalQueryInput*(state: var AnimalQueryState,
                             input: CarpenterInput): AnimalQueryEvent =
  ## Rows are Rename, Move, Sell, Back (AnimalQueryMenu.cs layout).
  if not state.open:
    return aqeNone
  if input.cancel:
    state.open = false
    return aqeClose
  if input.up:
    state.cursor = max(0, state.cursor - 1)
    return aqeChanged
  if input.down:
    state.cursor = min(ord(high(AnimalQueryRow)), state.cursor + 1)
    return aqeChanged
  case AnimalQueryRow(state.cursor)
  of aqrRename:
    if input.left:
      state.nameCursor = max(0, state.nameCursor - 1)
      state.name = state.nameChoices[state.nameCursor]
      return aqeChanged
    if input.right:
      state.nameCursor = min(state.nameChoices.len - 1, state.nameCursor + 1)
      state.name = state.nameChoices[state.nameCursor]
      return aqeChanged
    if input.confirm:
      return aqeRename
  of aqrMove:
    if input.left:
      state.moveTarget = max(0, state.moveTarget - 1)
      return aqeChanged
    if input.right:
      state.moveTarget = min(max(0, state.moveLabels.len - 1),
                              state.moveTarget + 1)
      return aqeChanged
    if input.confirm:
      return aqeMove
  of aqrSell:
    if input.confirm:
      return aqeSell
  of aqrBack:
    if input.confirm:
      state.open = false
      return aqeClose
  aqeNone
