## Pure Yes/No question state for farm events and spouse requests.
##
## Vanilla routes these through GameLocation.createQuestionDialogue with a
## Yes/No response pair, e.g. the pregnancy/adoption question
## (QuestionEvent.cs:31-49) or Marnie's pet adoption (GameLocation.cs:12344).
## Keeping the state here lets the host tests pin the routing without the PS3
## ABI, and the renderer only has to draw the two labels.

type
  QuestionKind* = enum
    qkChildBirth       ## QuestionEvent(1), pregnancy branch.
    qkChildAdoption    ## QuestionEvent(1), adoption branch.
    qkSpousePermission ## A spouse asking before spending money or changing the house.
    qkPetAdoption      ## Marnie's pet adoption question.
    qkShopConfirm      ## A vanilla shop/tile Yes/No prompt (Submarine, painter,
                       ## club seller, warper, gift giver). The pending action
                       ## lives on the host session, not in the prompt.

  QuestionChoice* = enum
    qcYes = "Yes"
    qcNo = "No"

  QuestionAction* = enum
    qaNone
    qaAccept
    qaDecline

  QuestionPrompt* = object
    ## One open Yes/No prompt. title is the already-localized question line.
    open*: bool
    kind*: QuestionKind
    title*: string
    choice*: QuestionChoice

proc openQuestion*(kind: QuestionKind, title: string): QuestionPrompt =
  ## createQuestionDialogue highlights the first response (Yes).
  QuestionPrompt(open: true, kind: kind, title: title, choice: qcYes)

proc toggleQuestionChoice*(choice: QuestionChoice): QuestionChoice =
  if choice == qcYes: qcNo else: qcYes

proc questionNavDelta*(upHeld, downHeld, prevUp, prevDown: bool): int =
  ## Rising-edge D-pad step, Up checked before Down like the sleep prompt
  ## (Game1.cs:4995-5007). The prompt is press-driven, not held-state driven.
  let upPressed = upHeld and not prevUp
  let downPressed = downHeld and not prevDown
  if upPressed: -1
  elif downPressed: 1
  else: 0

proc questionAction*(prompt: QuestionPrompt, confirm, cancel: bool):
    QuestionAction =
  ## One input sample. Cancel (Circle) wins over a same-frame Cross, matching
  ## the sleep prompt's routing. A closed prompt consumes nothing.
  if not prompt.open:
    return qaNone
  if cancel:
    return qaDecline
  if not confirm:
    return qaNone
  if prompt.choice == qcYes: qaAccept else: qaDecline

proc questionLabels*(prompt: QuestionPrompt): tuple[yes, no: string] =
  ## Display labels in response order; the selected one is drawn highlighted.
  (yes: $qcYes, no: $qcNo)
