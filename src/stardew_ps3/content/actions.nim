## Parsing for the vanilla Action property stored on Buildings map tiles.
## This remains pure so action syntax and locked-door timing can be tested on
## the host without importing the PS3 entry point.

import std/[strutils]

type
  MapActionKind* = enum
    mapActionNone
    mapActionWarp
    mapActionLockedDoorWarp
    mapActionOpenShop
    mapActionMailbox
    mapActionUnsupported

  MapAction* = object
    kind*: MapActionKind
    name*: string
    targetName*: string   ## warp destination or shop stock hint (e.g. "General")
    targetX*, targetY*: int
    openTime*, closeTime*: int
    npcName*: string
    minFriendship*: int

proc parseIntAt(parts: seq[string], index: int, value: var int): bool =
  if index >= parts.len:
    return false
  try:
    value = parseInt(parts[index])
    true
  except ValueError:
    false

proc parseMapAction*(value: string): MapAction =
  let parts = value.splitWhitespace
  if parts.len == 0:
    return MapAction(kind: mapActionNone)

  result.name = parts[0]
  case result.name
  of "Warp":
    if parts.len < 4 or
       not parseIntAt(parts, 1, result.targetX) or
       not parseIntAt(parts, 2, result.targetY):
      return MapAction(kind: mapActionUnsupported, name: result.name)
    result.kind = mapActionWarp
    result.targetName = parts[3]
  of "LockedDoorWarp":
    if parts.len < 6 or
       not parseIntAt(parts, 1, result.targetX) or
       not parseIntAt(parts, 2, result.targetY) or
       not parseIntAt(parts, 4, result.openTime) or
       not parseIntAt(parts, 5, result.closeTime):
      return MapAction(kind: mapActionUnsupported, name: result.name)
    result.kind = mapActionLockedDoorWarp
    result.targetName = parts[3]
    if parts.len > 6:
      result.npcName = parts[6]
    if parts.len > 7 and not parseIntAt(parts, 7, result.minFriendship):
      return MapAction(kind: mapActionUnsupported, name: result.name)
  of "Buy":
    # GameLocation.performAction treats the second word as a stock hint
    # ("General", "Bookseller", "QiCoins", ...). The shop id itself is chosen
    # by the owning location at runtime, so keep the hint verbatim.
    result.kind = mapActionOpenShop
    if parts.len > 1:
      result.targetName = parts[1]
  of "Mailbox":
    # Buildings.Action on the farm's mailbox (Buildings.json Default_Mailbox).
    # GameLocation.mailbox opens the next queued letter (GameLocation.cs:10570).
    result.kind = mapActionMailbox
  else:
    result.kind = mapActionUnsupported

proc parseTouchAction*(value: string): MapAction =
  ## TouchAction.Warp is not the same layout as Buildings.Action.Warp:
  ## GameLocation.performTouchAction expects "Warp <location> <x> <y>".
  ## Keep the parsers separate so a map action can never silently warp to an
  ## argument interpreted in the wrong position.
  let parts = value.splitWhitespace
  if parts.len == 0:
    return MapAction(kind: mapActionNone)
  result.name = parts[0]
  if result.name != "Warp" or parts.len < 4 or
     not parseIntAt(parts, 2, result.targetX) or
     not parseIntAt(parts, 3, result.targetY):
    return MapAction(kind: mapActionUnsupported, name: result.name)
  result.kind = mapActionWarp
  result.targetName = parts[1]

proc isOpen*(action: MapAction, timeOfDay: int): bool =
  ## GameLocation.lockedDoorWarp uses open <= time < close (unless other
  ## systems such as the Town Key, festivals, weather or friendship override
  ## it; those systems are outside this MVP action layer).
  action.kind != mapActionLockedDoorWarp or
    (timeOfDay >= action.openTime and timeOfDay < action.closeTime)

proc clockLabel*(timeOfDay: int): string =
  let hour24 = timeOfDay div 100
  let minute = timeOfDay mod 100
  let hour12 = if hour24 mod 12 == 0: 12 else: hour24 mod 12
  let suffix = if hour24 < 12: "am" else: "pm"
  $hour12 & ":" & (if minute < 10: "0" else: "") & $minute & suffix
