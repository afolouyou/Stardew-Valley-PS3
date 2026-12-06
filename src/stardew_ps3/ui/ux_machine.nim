## Pure interaction flow for a processing machine (Furnace, Keg, Preserves
## Jar): what the player sees while facing a machine and what one pad sample
## does. No PS3 ABI, no RSX, no save mutation and no clock: the caller
## (ps3_main, owned by UI A) supplies the machine snapshot and applies the
## returned action. The machine phase and its presentation vocabulary come from
## ui/machine_ui, so the prompt can never disagree with the sprite.
##
## Vanilla anchors, one per flow decision:
##   * GameLocation.checkAction's object branch owns the action button while
##     facing a machine (GameLocation.cs:7747-7813). With an empty hand it
##     calls Object.checkForAction (:7783); holding an item it probes the
##     drop-in first (:7793), performs it for real (:7795), and only then
##     consumes one item from the active slot (:7806). A machine that shows a
##     message sets `ignoreItemConsumptionThisFrame`, which makes the press
##     count as handled even though nothing was consumed (:7800-7803).
##   * Object.performObjectDropInAction refuses a load while an output is held
##     (:2058-2061), refuses a probe on a machine that is still processing
##     (:2062-2065), and otherwise defers to PlaceInMachine (:2066-2074).
##   * Object.PlaceInMachine validates requirements and output rules and shows
##     the data-driven InvalidCountMessage / InvalidItemMessage (:2422-2510,
##     messages at :2441-2448 and :2452-2469). The output becomes the held
##     object immediately (:2568), so a working machine already knows what it
##     will yield.
##   * Object.CheckForActionOnMachine collects a ready output (:4593-4667). If
##     the inventory cannot take it, the output stays held and a red message is
##     shown (:4626-4634, the StringsFromCSFiles:Crop.cs.588 string). Vanilla's
##     red message lasts 5250 ms (HUDMessage.cs:62-63).
##   * Object.minutesElapsed decrements the timer and flips readyForHarvest at
##     zero (:4936-4981, ready at :4954-4963). Vanilla's only progress signal
##     is the bobbing output bubble (:5605-5635) and the working animation, so
##     it requires no input; the port adds a text ETA because it has no bubble.
##
## Deliberate port deviations, each marked where it applies:
##   * Loading an ingredient asks for confirmation before it is consumed. The
##     pad has no right-click and a mis-press would destroy an ingredient
##     irreversibly; vanilla loads on the single action press
##     (GameLocation.cs:7795-7806).
##   * A press that produced a refusal message is consumed even when vanilla
##     would fall through to the tool, following the
##     `ignoreItemConsumptionThisFrame` precedent (GameLocation.cs:7800-7803).
##   * The confirm prompt only accepts Cross after a sample with Cross
##     released, so a prompt can never open and close in the same frame.

import std/options
import ../sim/items
import ./[machine_ui, ux_hints]

const
  ## The console pad labels come from the shared hint catalog (ui/ux_hints) so
  ## the machine flow cannot drift from the rest of the port: Cross confirms,
  ## Circle backs out.
  MachineConfirmButton* = buttonLabel(padCross)
  MachineCancelButton* = buttonLabel(padCircle)
  MachineConfirmFooter* = hintText([hintConfirm, hintCancel])

  ## Vanilla's red message lifetime, 5250 ms (HUDMessage.cs:62-63), in fixed
  ## 60 Hz ticks.
  MachineNoticeTicks* = 315

  ## Short form of StringsFromCSFiles:Crop.cs.588, the message vanilla shows
  ## when a ready output does not fit (Object.cs:4629-4633). The port ships no
  ## Strings asset, so the English text is authored here.
  MachineInventoryFullMessage* = "Inventory full"

type
  MachineUxContext* = object
    ## Everything the flow needs from the world for one sample.
    name*: string                 ## display name, e.g. "Keg"
    snapshot*: MachineSnapshot    ## heldObject / readyForHarvest / timer
    outputName*: string           ## held object's name, while processing/ready
    held*: Option[ItemStack]      ## item in the active inventory slot
    acceptsHeld*: bool            ## machine probe accepted `held`
    invalidMessage*: string       ## MachineData.InvalidItemMessage, may be ""
    canStoreOutput*: bool         ## inventory has room for the ready output
    requiredCount*: int           ## items the rule consumes; 0 means one
    outputCount*: int             ## held output stack; 0 means one

  MachineUxInput* = object
    ## Edge-triggered pad sample. `confirm` is Cross, `cancel` is Circle.
    confirm*: bool
    cancel*: bool

  MachineUxMode* = enum
    ## What the interaction shell should draw.
    machineUxPassive    ## progress or refusal text only, no Cross action
    machineUxPrompt     ## contextual Cross affordance
    machineUxConfirm    ## load confirmation waiting for Cross or Circle

  MachineUxAction* = enum
    ## What the caller must do after the sample.
    machineUxNothing    ## nothing to do; the caller may fall through
    machineUxLoad       ## consume `itemCount` of `itemName`, start the machine
    machineUxCollect    ## add `itemCount` of `itemName` to the inventory
    machineUxDismiss    ## Circle closed the prompt or dropped the session

  MachineUxEvent* = object
    action*: MachineUxAction
    itemName*: string       ## item to load or collect
    itemCount*: int         ## units to consume or add; 0 without an action
    prompt*: string         ## what to draw after this sample
    notice*: string         ## refusal text, "" when none
    consumed*: bool         ## the press was handled; do not fall through

  MachineUxState* = object
    ## Per-machine interaction session. The caller creates it when the machine
    ## becomes the facing target and drops it when focus leaves. Runtime only:
    ## nothing here is saved.
    mode*: MachineUxMode
    pendingId*: string      ## qualified item id captured by the confirm prompt
    pendingName*: string
    pendingCount*: int      ## units captured by the confirm prompt; >= 1
    notice*: string
    noticeTicks*: int
    armed*: bool            ## a freshly opened confirm ignores the same press

proc itemLabel(item: ItemStack): string =
  ## Vanilla names an object by its DisplayName; the port falls back to the
  ## qualified id when the data row has no usable label.
  if item.name.len > 0: item.name else: item.qualifiedId

proc displayName(ctx: MachineUxContext): string =
  if ctx.name.len > 0: ctx.name else: "machine"

proc loadQuantity(ctx: MachineUxContext): int =
  ## MachineOutputTriggerRule.RequiredCount: the furnace eats five ore per job,
  ## so the prompt and the action must carry the count, not just the item
  ## (Object.cs:2488-2491).
  max(1, ctx.requiredCount)

proc collectQuantity(ctx: MachineUxContext): int =
  max(1, ctx.outputCount)

proc quantityLabel(quantity: int, itemName: string): string =
  if quantity > 1: $quantity & " " & itemName else: itemName

proc basePrompt(ctx: MachineUxContext): string =
  ## Vanilla's own affordances, as text: the ready bubble
  ## (Object.cs:5605-5635), the working output plus its remaining time, and the
  ## load affordance that only exists when the held item probes as accepted
  ## (GameLocation.cs:7789-7795). An empty machine with no accepted item shows
  ## nothing, because CheckForActionOnMachine returns false without an
  ## InteractMethod (Object.cs:4669-4682).
  let phase = ctx.snapshot.machinePhase
  case phase
  of machineProcessing:
    let output =
      if ctx.outputName.len > 0: ctx.outputName else: "processing"
    let minutes = ctx.snapshot.minutesUntilReady
    if minutes > 0:
      result = displayName(ctx) & ": " & output & "  " &
        formatMinutesRemaining(minutes) & " left"
    else:
      # Timer unset or parked until the new day (Object.cs:4954-4961): no ETA.
      result = displayName(ctx) & ": " & output
  of machineReady:
    let output =
      if ctx.outputName.len > 0: ctx.outputName else: "output"
    result = MachineConfirmButton & ": collect " &
      quantityLabel(collectQuantity(ctx), output)
  of machineEmpty:
    if ctx.held.isSome and ctx.acceptsHeld:
      result = MachineConfirmButton & ": load " &
        quantityLabel(loadQuantity(ctx), itemLabel(ctx.held.get))

proc machineUxPrompt*(state: MachineUxState, ctx: MachineUxContext): string =
  ## The single line to draw for the current state and world snapshot.
  ## Priority: confirmation modal, then a live refusal notice, then the
  ## contextual affordance. The notice is a HUD toast in vanilla and never
  ## blocks play, so it only hides the base line while it lasts
  ## (HUDMessage.cs:62-63).
  if state.mode == machineUxConfirm:
    return "Load " & quantityLabel(state.pendingCount, state.pendingName) &
      " into " & displayName(ctx) & "?   " & MachineConfirmFooter
  if state.notice.len > 0 and state.noticeTicks > 0:
    return state.notice
  basePrompt(ctx)

proc machineUxBlocksTime*(state: MachineUxState): bool =
  ## The load confirmation is a modal question, so the clock and the NPCs pause
  ## while it is open — the same treatment Game1.shouldTimePass gives the bed
  ## QuestionDialogue (GameLocation.cs:3786) and every other port modal.
  ## Progress text, refusal notices and the ready affordance never block time.
  state.mode == machineUxConfirm

proc actionable(ctx: MachineUxContext): bool =
  ## Whether the snapshot offers a Cross action at all. Mirrors where vanilla
  ## would do something on the action press: collect a ready output
  ## (Object.cs:4596-4633) or load an accepted item (GameLocation.cs:7789-7795).
  if ctx.snapshot.machinePhase == machineReady:
    return true
  result = ctx.snapshot.machinePhase == machineEmpty and ctx.held.isSome and
    ctx.acceptsHeld

proc machineUxBegin*(state: var MachineUxState) =
  ## Start a session on a newly focused machine. No prompt has been opened yet,
  ## so there is nothing to arm.
  state = MachineUxState(mode: machineUxPassive, armed: true)

proc machineUxDismiss*(state: var MachineUxState) =
  ## Drop the session: focus left the machine or Circle closed the prompt.
  state = MachineUxState()

proc refreshMode(state: var MachineUxState, ctx: MachineUxContext) =
  ## The shell is passive (plain text) whenever no Cross action exists, and a
  ## prompt only when one does. A confirm prompt is never downgraded here.
  if state.mode == machineUxConfirm:
    return
  if state.noticeTicks > 0:
    state.mode = machineUxPassive
  elif actionable(ctx):
    state.mode = machineUxPrompt
  else:
    state.mode = machineUxPassive

proc clearNotice(state: var MachineUxState) =
  state.notice = ""
  state.noticeTicks = 0

proc raiseNotice(state: var MachineUxState, message: string) =
  state.notice = message
  state.noticeTicks = MachineNoticeTicks
  state.mode = machineUxPassive

proc clearPending(state: var MachineUxState) =
  state.pendingId = ""
  state.pendingName = ""
  state.pendingCount = 0

proc cancelConfirm(state: var MachineUxState) =
  state.mode = machineUxPrompt
  state.clearPending()

proc machineUxStep*(state: var MachineUxState, ctx: MachineUxContext,
                    input: MachineUxInput): MachineUxEvent =
  ## One fixed-step sample of the machine interaction. `consumed` mirrors
  ## GameLocation.checkAction's return: when true the caller must not reuse the
  ## same press for tool use or another menu; when false it may, exactly like
  ## tryToCheckAt falling through to the tool (Game1.cs:11502-11523).
  ##
  ## Rules, in the order they apply:
  ##   1. Circle always wins in a sample with Cross and cancels the confirm
  ##      prompt before anything can load.
  ##   2. A confirm prompt opened by a press ignores Cross until a sample with
  ##      Cross released, so it can never open and close in one frame.
  ##   3. Confirm + Cross revalidates the deferred input: the machine must
  ##      still be empty, the same item with at least the required count must
  ##      still be in hand, and the probe must still accept it. Vanilla checks
  ##      and consumes in the same frame (GameLocation.cs:7789-7806); the
  ##      deferral forces a recheck. The consumed count is
  ##      MachineOutputTriggerRule.RequiredCount (Object.cs:2488-2491).
  ##   4. Ready + Cross collects only when the inventory has room; otherwise
  ##      the output stays and the "Inventory full" notice is shown
  ##      (Object.cs:4626-4634).
  ##   5. Processing + Cross does nothing and is not consumed, matching
  ##      CheckForActionOnMachine returning false (Object.cs:4669-4682).
  ##   6. Empty + no held item does nothing and is not consumed. Empty + a
  ##      rejected item shows the machine's InvalidItemMessage when the data
  ##      has one (Object.cs:2452-2469) and is consumed; without a message the
  ##      press is left alone.
  if state.noticeTicks > 0:
    dec state.noticeTicks
    if state.noticeTicks <= 0:
      state.notice = ""
  state.refreshMode(ctx)

  if not input.confirm:
    state.armed = true

  if state.mode == machineUxConfirm:
    if input.cancel:
      state.cancelConfirm()
      result.action = machineUxDismiss
      result.consumed = true
    elif input.confirm and state.armed:
      if ctx.snapshot.machinePhase != machineEmpty:
        state.cancelConfirm()  # machine changed under the prompt
      elif ctx.held.isNone or ctx.held.get.qualifiedId != state.pendingId:
        # The ingredient left the inventory while the prompt was open.
        let name = state.pendingName
        state.cancelConfirm()
        state.raiseNotice("No " & name & " left")
      elif ctx.held.get.stack < state.pendingCount:
        # Part of the stack was consumed elsewhere after the question opened.
        let message =
          if ctx.invalidMessage.len > 0: ctx.invalidMessage
          else: "Need " & $state.pendingCount & " " & state.pendingName
        state.cancelConfirm()
        state.raiseNotice(message)
      elif not ctx.acceptsHeld:
        let message =
          if ctx.invalidMessage.len > 0: ctx.invalidMessage
          else: state.pendingName & " can't go in " & displayName(ctx)
        state.cancelConfirm()
        state.raiseNotice(message)
      else:
        result.action = machineUxLoad
        result.itemName = state.pendingName
        result.itemCount = state.pendingCount
        state.clearNotice()
        state.cancelConfirm()
    # Any press while the modal is open stays inside it.
    if input.confirm or input.cancel:
      result.consumed = true
    if result.action != machineUxLoad:
      # Cancelling or a failed recheck leaves the shell sized for the machine
      # that is actually there now, not for the question that just closed.
      state.refreshMode(ctx)
    if result.action == machineUxLoad:
      # The snapshot is pre-action: let the next frame describe the machine
      # that now holds the ingredient.
      result.prompt = ""
    else:
      result.prompt = machineUxPrompt(state, ctx)
    result.notice = if state.noticeTicks > 0: state.notice else: ""
    return result

  if input.cancel:
    if state.notice.len > 0:
      state.clearNotice()
    result.action = machineUxDismiss
    result.consumed = true
    result.prompt = machineUxPrompt(state, ctx)
    return result

  if input.confirm:
    case ctx.snapshot.machinePhase
    of machineReady:
      if ctx.canStoreOutput:
        result.action = machineUxCollect
        result.itemName = ctx.outputName
        result.itemCount = collectQuantity(ctx)
        result.consumed = true
        state.clearNotice()
      else:
        state.raiseNotice(MachineInventoryFullMessage)
        result.consumed = true
    of machineProcessing:
      discard  # vanilla falls through to the tool here
    of machineEmpty:
      if ctx.held.isSome and ctx.acceptsHeld:
        state.mode = machineUxConfirm
        state.pendingId = ctx.held.get.qualifiedId
        state.pendingName = itemLabel(ctx.held.get)
        state.pendingCount = loadQuantity(ctx)
        state.armed = false
        result.consumed = true
      elif ctx.held.isSome and ctx.invalidMessage.len > 0:
        state.raiseNotice(ctx.invalidMessage)
        result.consumed = true
      else:
        discard  # empty hand or tool: vanilla returns false to the tool path

  if result.action != machineUxLoad and result.action != machineUxCollect:
    result.prompt = machineUxPrompt(state, ctx)
  result.notice = if state.noticeTicks > 0: state.notice else: ""
