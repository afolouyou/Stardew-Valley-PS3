## Exhaustion and pass-out thresholds (Game1.cs:6452-6461).
##
## Vanilla collapses the farmer at 2:00 am or when stamina reaches -15, and the
## timer/sleep checks are presentation-side. The sim only needs the pure
## predicate and the stamina floor so both the world loop and host tests agree.

const
  ExhaustionFloor* = -15
    ## Farmer.stamina is allowed to drop below zero; -15 is the collapse
    ## threshold and the lowest value the port stores.
  PassOutTime* = 2600
    ## Game1.timeOfDay >= 2600 (2:00 am) collapses the farmer.

proc passOutDue*(stamina, timeOfDay: int): bool =
  ## Game1.cs:6452: `timeOfDay >= 2600 || player.stamina <= -15f`. Callers add
  ## the remaining vanilla gates (can move, no menu/event, freezePause <= 0).
  timeOfDay >= PassOutTime or stamina <= ExhaustionFloor

proc spendStamina*(stamina: var int, cost: int) =
  ## Apply a tool cost without clamping at zero. Vanilla lets stamina reach the
  ## -15 collapse threshold; clamping at 0 here would hide the trigger.
  stamina = max(ExhaustionFloor, stamina - cost)
