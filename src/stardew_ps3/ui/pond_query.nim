## PondQueryMenu state, kept pure so the host tests can pin the routing
## without the PS3 ABI.
##
## Anchor: StardewValley.Menus/PondQueryMenu.cs. The vanilla menu shows the
## pond's fish, population, needs and output, with OK / empty-pond / netting
## buttons and a Yes/No confirmation before emptying
## (PondQueryMenu.cs:28-44, :139-220).

import ../sim/fish_pond

type
  PondQueryAction* = enum
    pqaNone
    pqaClose
    pqaEmpty
    pqaCancelEmpty
    pqaCycleNetting

  PondQueryModel* = object
    ## One open pond menu. pondIndex points into the farm's building list.
    open*: bool
    pondIndex*: int
    selected*: int
    confirmingEmpty*: bool
    nettingStyle*: int
    age*: float

const
  PondOk* = 0
  PondEmpty* = 1
  PondNetting* = 2
  PondYes* = 0
  PondNo* = 1

proc openPondQuery*(pondIndex, nettingStyle: int): PondQueryModel =
  PondQueryModel(open: true, pondIndex: pondIndex, selected: PondOk,
                 nettingStyle: nettingStyle)

proc pondQueryOptionCount*(model: PondQueryModel): int =
  if model.confirmingEmpty: 2 else: 3

proc pondQueryOptions*(model: PondQueryModel): seq[string] =
  ## Button labels in draw order (PondQueryMenu.cs:40-66).
  if model.confirmingEmpty:
    @["Yes", "No"]
  else:
    @["OK", "Empty Pond", "Change Netting"]

proc pondQueryMove*(model: var PondQueryModel, delta: int) =
  if not model.open or delta == 0:
    return
  let count = model.pondQueryOptionCount
  model.selected = ((model.selected + delta) mod count + count) mod count

proc requestEmptyPond*(model: var PondQueryModel) =
  ## The empty button opens the confirmation instead of acting at once
  ## (PondQueryMenu.cs:139-176).
  model.confirmingEmpty = true
  model.selected = PondNo

proc pondQueryActivate*(model: var PondQueryModel, confirm, cancel: bool):
    PondQueryAction =
  ## One input sample. Cancel closes the confirmation first, then the menu.
  if not model.open:
    return pqaNone
  if cancel:
    if model.confirmingEmpty:
      model.confirmingEmpty = false
      model.selected = PondEmpty
      return pqaCancelEmpty
    model.open = false
    return pqaClose
  if not confirm:
    return pqaNone
  if model.confirmingEmpty:
    if model.selected == PondYes:
      model.confirmingEmpty = false
      model.open = false
      return pqaEmpty
    model.confirmingEmpty = false
    model.selected = PondEmpty
    return pqaCancelEmpty
  case model.selected
  of PondOk:
    model.open = false
    pqaClose
  of PondEmpty:
    model.requestEmptyPond()
    pqaNone
  of PondNetting:
    model.nettingStyle = (model.nettingStyle + 1) mod NumberOfNettingStyleTypes
    pqaCycleNetting
  else:
    pqaNone

proc pondStatusLines*(state: PondState, data: PondData,
                      fishName = "", fishPrice = 0): seq[string] =
  ## What PondQueryMenu prints: species, population/cap, output, needs
  ## (PondQueryMenu.cs:88-138).
  let name = if fishName.len > 0: fishName else: state.fishType
  if state.fishCount <= 0 or name.len == 0:
    result.add "The pond is empty."
  else:
    result.add name & "  " & $state.fishCount & "/" & $state.maxOccupants
    if state.outputItemId.len > 0:
      result.add "Ready: " & state.outputItemId &
        (if state.outputItemCount > 1: " x" & $state.outputItemCount else: "")
    if state.neededItemId.len > 0:
      result.add "Needed: " & state.neededItemId & " x" &
        $max(1, state.neededItemCount)
    let spawnTime = data.effectiveSpawnTime(fishPrice)
    if state.daysSinceSpawn < spawnTime:
      result.add "Growing: " & $state.daysSinceSpawn & "/" &
        $spawnTime & " days"
