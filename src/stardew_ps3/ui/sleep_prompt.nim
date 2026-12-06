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
  ## A D-pad press flips the highlighted answer.
  if choice == sleepYes: sleepNo else: sleepYes

proc sleepPromptDelta*(upHeld, downHeld, prevUp, prevDown: bool): int =
  ## Rising-edge D-pad step for the Yes/No prompt. Vanilla's direction poll
  ## checks Up before Down in the same else-if chain (Game1.cs:4995-5007), so
  ## holding both moves once (Up priority) instead of alternating every frame;
  ## the prompt itself is press-driven, not held-state driven.
  let upPressed = upHeld and not prevUp
  let downPressed = downHeld and not prevDown
  if upPressed: -1
  elif downPressed: 1
  else: 0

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
