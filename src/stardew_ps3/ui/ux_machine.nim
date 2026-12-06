## Pure interaction flow for a processing machine (Furnace, Keg, Preserves
## Jar): what the player sees while facing a machine and what one pad sample
## does. No PS3 ABI, no RSX, no save mutation and no clock: the caller
## (ps3_main, owned by UI A) supplies the machine, the loaded rule set and the
## inventory, then applies the returned action.
##
## The flow owns no machine rule. Every accept/refuse decision comes from the
## typed sim API in sim/machines — checkLoad (:462-493) and checkCollect
## (:525-538) are pure probes — and the outcome is rendered through
## machineUseText, one branch per MachineUseStatus. The phase, the timer text
## and the sprite vocabulary come from ui/machine_ui via machine_adapter, so the
## prompt can never disagree with the sprite.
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
import ../sim/[items, machines]
import ./[machine_adapter, machine_ui, ux_hints]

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
    ## Everything the flow needs from the world for one sample. The machine,
    ## the rules and the inventory are the same values the sim actions later
    ## mutate, so no rule is re-derived here.
    machine*: MachineState        ## heldObject / readyForHarvest / timer
    rules*: MachineRuleSet        ## Data/Machines rows for the probes
    inventory*: Inventory         ## for checkCollect's capacity probe
    held*: Option[ItemStack]      ## item in the active inventory slot
    invalidMessage*: string       ## MachineData.InvalidItemMessage, may be ""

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
    machineUxLoad       ## call loadIntoMachine, then consume `itemCount`
    machineUxCollect    ## call collectMachineOutput; it moves the item
    machineUxDismiss    ## Circle closed the prompt or dropped the session

  MachineUxEvent* = object
    action*: MachineUxAction
    itemName*: string       ## item to load or collect, for text and logs
    itemCount*: int         ## units the load consumes; 0 without an action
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

# --- shared vocabulary -------------------------------------------------------

proc itemLabel(item: ItemStack): string =
  ## Vanilla names an object by its DisplayName; the port falls back to the
  ## qualified id when the data row has no usable label.
  if item.name.len > 0: item.name else: item.qualifiedId

proc displayName(machine: MachineState): string =
  if machine.name.len > 0: machine.name else: "machine"

proc outputLabel(machine: MachineState): string =
  if machine.heldObject.isSome: itemLabel(machine.heldObject.get) else: "output"

proc outputCount(machine: MachineState): int =
  if machine.heldObject.isSome: max(1, machine.heldObject.get.stack) else: 0

proc machinePhase*(ctx: MachineUxContext): MachinePhase =
  ## The phase is machine_ui's, derived by the adapter from the same three
  ## Object fields the sim stores (machine_adapter.machineSnapshotOf).
  machineSnapshotOf(ctx.machine).machinePhase

proc quantityLabel(quantity: int, itemName: string): string =
  if quantity > 1: $quantity & " " & itemName else: itemName

proc machineStatusNotice*(status: MachineUseStatus, requiredCount = 0,
                          itemName = "", invalidMessage = "",
                          machineName = ""): string =
  ## Pure one-status-one-message mapping for the typed sim outcomes
  ## (sim/machines.nim:78-88). This is the single place the port turns a
  ## MachineUseStatus into player-facing text, so ps3_main never grows its own
  ## string table:
  ##   success         -> "" (the caller composes "collect <item>")
  ##   busy            -> "It's still working" (Object.cs:2058-2061)
  ##   wrongItem       -> MachineData.InvalidItemMessage when the caller passes
  ##                      it (Object.cs:2464-2468), else a neutral refusal
  ##   notEnoughItems  -> "Need N <item>" from RequiredCount (Object.cs:2488)
  ##   notReady/empty  -> "" (visual states, not errors; Object.cs:4669-4682)
  ##   inventoryFull   -> "Inventory full" (Object.cs:4629-4633)
  case status
  of machineUseSuccess:
    ""
  of machineUseBusy:
    "It's still working"
  of machineUseWrongItem:
    if invalidMessage.len > 0: invalidMessage
    else: "That can't go in the " &
      (if machineName.len > 0: machineName else: "machine")
  of machineUseNotEnoughItems:
    let count = max(1, requiredCount)
    "Need " & $count &
      (if itemName.len > 0: " " & itemName else: "")
  of machineUseNotReady, machineUseEmpty:
    ""
  of machineUseInventoryFull:
    MachineInventoryFullMessage

proc machineUseText*(status: MachineUseStatus, machine: MachineState,
                     invalidMessage = "", itemName = "",
                     requiredCount = 0): string =
  ## Convenience for the flow, which already holds the machine state: same
  ## mapping as machineStatusNotice, with the machine name filled in for the
  ## neutral wrong-item refusal.
  machineStatusNotice(status, requiredCount = requiredCount,
                      itemName = itemName, invalidMessage = invalidMessage,
                      machineName = displayName(machine))

proc loadProbe(ctx: MachineUxContext): MachineLoadResult =
  ## Non-mutating probe of the held item, or a busy result when there is none
  ## to probe. checkLoad is the sim's performObjectDropInAction probe
  ## (sim/machines.nim:462-493, Object.cs:2003-2075).
  if ctx.held.isNone:
    return MachineLoadResult(status: machineUseWrongItem)
  checkLoad(ctx.machine, ctx.held.get, ctx.rules)

proc collectProbe(ctx: MachineUxContext): MachineUseStatus =
  ## Non-mutating probe of the collect action, including inventory capacity
  ## (sim/machines.nim:525-538, Object.cs:4626-4633).
  checkCollect(ctx.machine, ctx.inventory)

proc loadAffordance(ctx: MachineUxContext): bool =
  ## Cross is only offered after the probe accepts the held item
  ## (GameLocation.cs:7789-7795). A tool or any non-Object item is not offered
  ## because vanilla would fall through to the tool path, not to the machine.
  if ctx.held.isNone or ctx.held.get.itemType != "Object":
    return false
  loadProbe(ctx).status == machineUseSuccess

proc actionable(ctx: MachineUxContext): bool =
  ## Whether the snapshot offers a Cross action at all: a ready output that
  ## fits, or an accepted drop.
  case ctx.machinePhase
  of machineReady:
    collectProbe(ctx) == machineUseSuccess
  of machineEmpty:
    loadAffordance(ctx)
  of machineProcessing:
    false

proc basePrompt(ctx: MachineUxContext): string =
  ## Vanilla's own affordances, as text: the ready bubble
  ## (Object.cs:5605-5635), the working output plus its remaining time, and the
  ## load affordance that only exists when the probe accepts the held item
  ## (GameLocation.cs:7789-7795). An empty machine with no accepted item shows
  ## nothing, because CheckForActionOnMachine returns false without an
  ## InteractMethod (Object.cs:4669-4682).
  case ctx.machinePhase
  of machineProcessing:
    let name = displayName(ctx.machine)
    let minutes = ctx.machine.minutesUntilReady
    if minutes > 0:
      result = name & ": " & outputLabel(ctx.machine) & "  " &
        formatMinutesRemaining(minutes) & " left"
    else:
      # Timer unset or parked until the new day (Object.cs:4954-4961): no ETA.
      result = name & ": " & outputLabel(ctx.machine)
  of machineReady:
    let status = collectProbe(ctx)
    if status == machineUseSuccess:
      result = MachineConfirmButton & ": collect " &
        quantityLabel(outputCount(ctx.machine), outputLabel(ctx.machine))
    else:
      # The probe refuses: no Cross, and the reason is the line itself.
      result = machineUseText(status, ctx.machine)
  of machineEmpty:
    if ctx.held.isSome and ctx.held.get.itemType == "Object":
      let probe = loadProbe(ctx)
      if probe.status == machineUseSuccess:
        result = MachineConfirmButton & ": load " &
          quantityLabel(max(1, probe.requiredCount),
                        itemLabel(ctx.held.get))

proc machineUxPrompt*(state: MachineUxState, ctx: MachineUxContext): string =
  ## The single line to draw for the current state and world snapshot.
  ## Priority: confirmation modal, then a live refusal notice, then the
  ## contextual affordance. The notice is a HUD toast in vanilla and never
  ## blocks play, so it only hides the base line while it lasts
  ## (HUDMessage.cs:62-63).
  if state.mode == machineUxConfirm:
    return "Load " & quantityLabel(state.pendingCount, state.pendingName) &
      " into " & displayName(ctx.machine) & "?   " & MachineConfirmFooter
  if state.notice.len > 0 and state.noticeTicks > 0:
    return state.notice
  basePrompt(ctx)

proc machineUxBlocksTime*(state: MachineUxState): bool =
  ## The load confirmation is a modal question, so the clock and the NPCs pause
  ## while it is open — the same treatment Game1.shouldTimePass gives the bed
  ## QuestionDialogue (GameLocation.cs:3786) and every other port modal.
  ## Progress text, refusal notices and the ready affordance never block time.
  state.mode == machineUxConfirm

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

# --- the flow ----------------------------------------------------------------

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
  ##   3. Confirm + Cross re-probes the deferred input with checkLoad: the
  ##      machine must still be empty, the same item must still be in hand, and
  ##      the status must still be success. Vanilla checks and consumes in the
  ##      same frame (GameLocation.cs:7789-7806); the deferral forces a recheck.
  ##      The consumed count is the probe's requiredCount.
  ##   4. Ready + Cross collects only when checkCollect succeeds; otherwise the
  ##      output stays and the refusal text is shown (Object.cs:4626-4634).
  ##   5. Processing + Cross does nothing and is not consumed, matching
  ##      CheckForActionOnMachine returning false (Object.cs:4669-4682).
  ##   6. Empty + no held item does nothing and is not consumed. Empty + a
  ##      rejected item shows the machine's InvalidItemMessage or a neutral
  ##      refusal and is consumed; a tool is left alone so the tool path runs.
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
      # Re-probe the deferred input instead of trusting the snapshot from the
      # opening frame.
      if ctx.held.isNone or ctx.held.get.qualifiedId != state.pendingId:
        # The ingredient left the inventory while the prompt was open. This is
        # a flow fact, not a machine rule: there is nothing to probe.
        let name = state.pendingName
        state.cancelConfirm()
        state.raiseNotice("No " & name & " left")
      else:
        let probe = checkLoad(ctx.machine, ctx.held.get, ctx.rules)
        if probe.status == machineUseSuccess:
          result.action = machineUxLoad
          result.itemName = state.pendingName
          result.itemCount = state.pendingCount
          state.clearNotice()
          state.cancelConfirm()
        else:
          let name = state.pendingName
          state.cancelConfirm()
          state.raiseNotice(machineUseText(probe.status, ctx.machine,
            invalidMessage = ctx.invalidMessage, itemName = name,
            requiredCount = probe.requiredCount))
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
    case ctx.machinePhase
    of machineReady:
      let status = collectProbe(ctx)
      if status == machineUseSuccess:
        result.action = machineUxCollect
        result.itemName = outputLabel(ctx.machine)
        result.itemCount = outputCount(ctx.machine)
        result.consumed = true
        state.clearNotice()
      elif status == machineUseInventoryFull:
        state.raiseNotice(machineUseText(status, ctx.machine))
        result.consumed = true
      else:
        discard  # stale snapshot: vanilla's CheckForActionOnMachine returns false
    of machineProcessing:
      discard  # vanilla falls through to the tool here
    of machineEmpty:
      if ctx.held.isSome and ctx.held.get.itemType != "Object":
        discard  # a tool never targets the machine; leave the press alone
      elif ctx.held.isSome:
        let probe = loadProbe(ctx)
        if probe.status == machineUseSuccess:
          state.mode = machineUxConfirm
          state.pendingId = ctx.held.get.qualifiedId
          state.pendingName = itemLabel(ctx.held.get)
          state.pendingCount = max(1, probe.requiredCount)
          state.armed = false
          result.consumed = true
        else:
          state.raiseNotice(machineUseText(probe.status, ctx.machine,
            invalidMessage = ctx.invalidMessage,
            itemName = itemLabel(ctx.held.get),
            requiredCount = probe.requiredCount))
          result.consumed = true
      else:
        discard  # empty hand: vanilla returns false to the tool path

  if result.action != machineUxLoad and result.action != machineUxCollect:
    result.prompt = machineUxPrompt(state, ctx)
  result.notice = if state.noticeTicks > 0: state.notice else: ""
