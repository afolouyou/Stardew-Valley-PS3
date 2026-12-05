## Pure Yes/No state for the bed sleep confirmation. Kept out of ps3_main so
## the host tests can pin the routing without the PS3 ABI. The prompt itself is
## vanilla's QuestionDialogue on the FarmHouse bed action
## (GameLocation.cs:3786); Sleep_Yes is the only branch that reaches
## startSleep (GameLocation.cs:12380).

type
  SleepChoice* = enum
    sleepYes = "Yes"
    sleepNo = "No"

  SleepConfirmAction* = enum
    sleepConfirmNone
    sleepConfirmCancel
    sleepConfirmSleep

proc toggleSleepChoice*(choice: SleepChoice): SleepChoice =
  ## D-pad flips the highlighted answer.
  if choice == sleepYes: sleepNo else: sleepYes

proc sleepConfirmAction*(choice: SleepChoice, confirm, cancel: bool):
    SleepConfirmAction =
  ## What one fixed-step input sample does to the prompt. Cancel (Circle or the
  ## debug Triangle) wins over a same-frame Cross. Confirming Yes returns
  ## sleepConfirmSleep, which the caller maps onto the existing gWorld.sleep
  ## path; confirming No dismisses without advancing the day.
  if cancel:
    return sleepConfirmCancel
  if not confirm:
    return sleepConfirmNone
  if choice == sleepYes: sleepConfirmSleep else: sleepConfirmCancel
