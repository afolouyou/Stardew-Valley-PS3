## Trigger-action strings. Pure: no render, host or platform imports.
##
## Data/Buffs ActionsOnApply and Data/TriggerActions store the same tiny
## scripting language (`StardewValley.Triggers.TriggerAction` +
## `ActionManager`). The staged dump only needs three verbs, so this module
## parses exactly those and reports everything else as unhandled instead of
## pretending to run it:
##   * `IncrementStat <key> <amount>` - Stats.Increment (the one ActionsOnApply
##     row in buffs.json: statue_of_blessings_3 "IncrementStat blessingOfWaters 3");
##   * `AddMail <recipient> <mailId>` - recipient "Current" is the farmer
##     (Data/TriggerActions rows: "AddMail Current abbySpiritBoard");
##   * `MarkEventSeen <recipient> <eventId>` - Farmer.eventsSeen.
## The recipient token is accepted and resolved to the local farmer, which is
## the only player a single-player port has.

import std/[sets, strutils, tables]
import ./model

type
  TriggerActionKind* = enum
    takIncrementStat
    takAddMail
    takMarkEventSeen
    takUnsupported

  TriggerAction* = object
    kind*: TriggerActionKind
    target*: string   ## stat key, mail id or event id
    value*: int       ## IncrementStat amount
    raw*: string

proc parseTriggerAction*(raw: string): TriggerAction =
  ## Splits one action line. Unknown verbs and malformed rows come back as
  ## takUnsupported with the original text so the caller can log or skip them.
  result = TriggerAction(kind: takUnsupported, raw: raw)
  let parts = raw.splitWhitespace()
  if parts.len == 0:
    return
  case parts[0]
  of "IncrementStat":
    if parts.len < 3:
      return
    try:
      result.value = parseInt(parts[2])
    except ValueError:
      return
    result.kind = takIncrementStat
    result.target = parts[1]
  of "AddMail":
    # AddMail <recipient> <mailId>; "Current" is the local farmer.
    if parts.len < 3:
      return
    result.kind = takAddMail
    result.target = parts[2]
  of "MarkEventSeen":
    if parts.len < 3:
      return
    result.kind = takMarkEventSeen
    result.target = parts[2]
  else:
    discard

proc applyTriggerAction*(action: TriggerAction,
                         farmer: var FarmerState): bool =
  ## Runs one parsed action against the farmer. Returns false for unsupported
  ## verbs so the host can stop silently dropping them.
  case action.kind
  of takIncrementStat:
    farmer.playerStats[action.target] =
      farmer.playerStats.getOrDefault(action.target, 0) + action.value
    true
  of takAddMail:
    if action.target notin farmer.mail.received:
      farmer.mail.received.add action.target
    true
  of takMarkEventSeen:
    farmer.eventsSeen.incl action.target
    true
  of takUnsupported:
    false

proc applyTriggerActions*(actions: openArray[string],
                          farmer: var FarmerState): seq[string] =
  ## Applies every line and returns the raw text of the ones this module does
  ## not understand, in order.
  for raw in actions:
    let action = parseTriggerAction(raw)
    if not applyTriggerAction(action, farmer):
      result.add raw
