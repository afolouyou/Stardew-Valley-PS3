## Canonical on-screen button hints shared by every UI flow.
##
## Pure strings and enums only: no PS3 ABI, no renderer types, no world state,
## so the host suite can pin the exact wording. Screens should compose their
## footer from this catalog instead of hardcoding "Cross ..." literals. Before
## this module the sleep, shop, crafting, shipping, dialogue and volume footers
## each spelled the same buttons differently; the audit that lists every case
## lives in docs/UX_AUDIT.md.
##
## Button names are the PS3 pad labels the player actually sees. The volume HUD
## used to print the RPCS3 keyboard keys ("X/V") while every other footer used
## pad names; that and the other pending migrations are recorded in
## LegacyScreenHints.

import std/strutils

type
  PadButton* = enum
    padCross, padCircle, padSquare, padTriangle,
    padL1, padR1,
    padUp, padDown, padLeft, padRight,
    padSelect, padL2, padR2, padStart

  HintAction* = enum
    hintInteract       ## Cross interact (talk / door / bed / shop counter)
    hintChoose         ## D-pad select (Yes/No, highlighted row)
    hintConfirm        ## Cross confirm
    hintCancel         ## Circle cancel
    hintBack           ## Circle back
    hintClose          ## Cross/Circle close (informational overlay)
    hintPage           ## L1/R1 page
    hintSwitchTab      ## L1/R1 switch tab (GameMenu)
    hintQuantity       ## Left/Right quantity
    hintSwitchPane     ## L1/R1 switch pane
    hintCraft          ## Cross craft
    hintMove           ## Cross pick up / place an inventory stack
    hintSplit          ## Square move one item
    hintBuy            ## Cross buy
    hintSell           ## Cross sell
    hintAdvance        ## Cross next (dialogue)
    hintCraftShortcut  ## Circle craft (world shortcut)
    hintVolumeChord    ## Select/L2 hold
    hintVolumeDpad     ## D-pad volume
    hintVolumeSfx      ## Cross/Triangle SFX

  HintSpec* = object
    buttons*: set[PadButton]
    verb*: string

  UiFlow* = enum
    flowWorld
    flowSleepPrompt
    flowShippingSummary
    flowShopBuy
    flowShopSell
    flowCrafting
    flowGameMenu
    flowDialogue
    flowVolumeHud
    flowStaminaHud     ## Passive feedback: no input, no hint.

  LegacyScreenHint* = object
    text*: string         ## Literal still hardcoded in a screen.
    replacement*: string  ## Catalog text that should replace it.
    reason*: string

const
  DpadButtons = {padUp, padDown, padLeft, padRight}
  HorizontalButtons = {padLeft, padRight}
  VerticalButtons = {padUp, padDown}

proc buttonLabel*(button: PadButton): string =
  ## Individual pad label. Grouped controls (D-pad, Left/Right, Up/Down) are
  ## collapsed by buttonsLabel instead of printing every direction.
  case button
  of padCross: "Cross"
  of padCircle: "Circle"
  of padSquare: "Square"
  of padTriangle: "Triangle"
  of padL1: "L1"
  of padR1: "R1"
  of padUp: "Up"
  of padDown: "Down"
  of padLeft: "Left"
  of padRight: "Right"
  of padSelect: "Select"
  of padL2: "L2"
  of padR2: "R2"
  of padStart: "Start"

proc buttonsLabel(buttons: set[PadButton]): string =
  ## Collapses the direction family so a hint reads "D-pad select" or
  ## "Left/Right quantity" instead of listing four buttons. Other sets keep
  ## enum order, which is why PadButton lists Cross before Circle and L1
  ## before R1.
  if buttons == DpadButtons:
    return "D-pad"
  if buttons == HorizontalButtons:
    return "Left/Right"
  if buttons == VerticalButtons:
    return "Up/Down"
  var labels: seq[string]
  for button in buttons:
    labels.add buttonLabel(button)
  labels.join("/")

proc hintSpec*(action: HintAction): HintSpec =
  ## One authoritative button set and verb per action. A case (instead of an
  ## array indexed by the enum) makes the compiler reject a missing action.
  case action
  of hintInteract: HintSpec(buttons: {padCross}, verb: "interact")
  of hintChoose: HintSpec(buttons: DpadButtons, verb: "select")
  of hintConfirm: HintSpec(buttons: {padCross}, verb: "confirm")
  of hintCancel: HintSpec(buttons: {padCircle}, verb: "cancel")
  of hintBack: HintSpec(buttons: {padCircle}, verb: "back")
  of hintClose: HintSpec(buttons: {padCross, padCircle}, verb: "close")
  of hintPage: HintSpec(buttons: {padL1, padR1}, verb: "page")
  of hintSwitchTab: HintSpec(buttons: {padL1, padR1}, verb: "tab")
  of hintQuantity: HintSpec(buttons: HorizontalButtons, verb: "quantity")
  of hintSwitchPane: HintSpec(buttons: {padL1, padR1}, verb: "switch pane")
  of hintCraft: HintSpec(buttons: {padCross}, verb: "craft")
  of hintMove: HintSpec(buttons: {padCross}, verb: "move")
  of hintSplit: HintSpec(buttons: {padSquare}, verb: "split")
  of hintBuy: HintSpec(buttons: {padCross}, verb: "buy")
  of hintSell: HintSpec(buttons: {padCross}, verb: "sell")
  of hintAdvance: HintSpec(buttons: {padCross}, verb: "next")
  of hintCraftShortcut: HintSpec(buttons: {padCircle}, verb: "craft")
  of hintVolumeChord: HintSpec(buttons: {padSelect, padL2}, verb: "hold")
  of hintVolumeDpad: HintSpec(buttons: DpadButtons, verb: "volume")
  of hintVolumeSfx: HintSpec(buttons: {padCross, padTriangle}, verb: "SFX")

proc hintText*(action: HintAction): string =
  ## Canonical one-action hint, e.g. "Cross confirm" or "L1/R1 page".
  let spec = hintSpec(action)
  buttonsLabel(spec.buttons) & " " & spec.verb

proc hintText*(actions: openArray[HintAction]): string =
  ## Canonical footer: actions rendered in order and separated by three
  ## spaces, matching the existing panel footers.
  var parts: seq[string]
  for action in actions:
    parts.add hintText(action)
  parts.join("   ")

proc flowHintActions*(flow: UiFlow): seq[HintAction] =
  ## Every control a flow accepts, in the order the footer should show it.
  ## Only the order is a policy here; the wording comes from hintText.
  case flow
  of flowWorld: @[hintInteract, hintCraftShortcut]
  of flowSleepPrompt: @[hintChoose, hintConfirm, hintCancel]
  of flowShippingSummary: @[hintPage, hintClose]
  of flowShopBuy: @[hintBuy, hintQuantity, hintSwitchPane, hintBack]
  of flowShopSell: @[hintSell, hintQuantity, hintSwitchPane, hintBack]
  of flowCrafting: @[hintCraft, hintPage, hintBack]
  of flowGameMenu: @[hintMove, hintSplit, hintSwitchTab, hintBack]
  of flowDialogue: @[hintAdvance]
  of flowVolumeHud: @[hintVolumeChord, hintVolumeDpad, hintVolumeSfx]
  of flowStaminaHud: @[]

proc flowHintText*(flow: UiFlow): string =
  ## Full footer for a flow, e.g. "Cross buy   Left/Right quantity ...".
  hintText(flowHintActions(flow))

proc pageHintApplies*(pageCount: int): bool =
  ## L1/R1 only earns footer space when there is more than one page. The
  ## shipping report always prints it today even with a single page.
  pageCount > 1

proc canonicalHintTexts*(): seq[string] =
  ## Every canonical rendering, per action and per flow. Tests use it to prove
  ## that a screen literal is either already canonical or tracked as legacy.
  for action in HintAction:
    result.add hintText(action)
  for flow in UiFlow:
    let text = flowHintText(flow)
    if text.len > 0:
      result.add text

const LegacyScreenHints* = [
  LegacyScreenHint(
    text: "Cross confirm   Circle cancel",
    replacement: "D-pad select   Cross confirm   Circle cancel",
    reason: "sleep prompt never advertises the D-pad toggle"),
  LegacyScreenHint(
    text: "Cross confirm   L1/R1 switch pane   Circle back",
    replacement: "Cross buy   Left/Right quantity   L1/R1 switch pane   Circle back",
    reason: "shop footer calls the purchase 'confirm' and omits quantity"),
  LegacyScreenHint(
    text: "Cross >>",
    replacement: "Cross next",
    reason: "dialogue uses a chevron instead of a verb and only shows it after typing"),
  LegacyScreenHint(
    text: "Select/L2 + arrows, X/V",
    replacement: "Select/L2 hold   D-pad volume   Cross/Triangle SFX",
    reason: "volume HUD prints RPCS3 keyboard keys instead of pad buttons"),
]

proc legacyHintTexts*(): seq[string] =
  ## Literals still hardcoded in screens, from LegacyScreenHints.
  for legacy in LegacyScreenHints:
    result.add legacy.text
