## Adapter from the machine simulation (sim/machines) to the drawing layer
## (ui/machine_ui).
##
## Kept in its own file so ui/machine_ui stays free of item stacks and the sim
## stays free of presentation types; the direction is UI -> sim, never the
## reverse. The mapping is field-for-field on the three Object fields vanilla
## keeps a machine's whole runtime state in: `heldObject` (Object.cs:403-404),
## `readyForHarvest` (:391-392) and `minutesUntilReady` (:414-415, property
## :770-780).

import std/options
import ../sim/machines
import ./machine_ui

proc machineSnapshotOf*(state: MachineState): MachineSnapshot =
  ## Presentation snapshot of one placed machine. `heldObject.isSome` is the
  ## same presence test vanilla uses to decide a machine is occupied
  ## (Object.cs:4943, :2634-2637); the other two fields pass through
  ## unchanged, so a held object parked at timer 0 with `readyForHarvest`
  ## false stays `machineProcessing` (Object.cs:4954-4961).
  MachineSnapshot(
    hasHeldObject: state.heldObject.isSome,
    readyForHarvest: state.readyForHarvest,
    minutesUntilReady: state.minutesUntilReady)
