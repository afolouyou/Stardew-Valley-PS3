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
    ## OpenShop carries an explicit Data/Shops id plus an optional owner-facing
    ## direction and counter area (GameLocation.cs:9086-9134).
    shopId*: string
    direction*: string
    shopAreaX*, shopAreaY*, shopAreaW*, shopAreaH*: int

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
  # Optional time windows default to "no gate"; LockedDoorWarp and OpenShop
  # overwrite them when the action carries times.
  result.openTime = -1
  result.closeTime = -1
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
  of "OpenShop":
    # OpenShop <shopId> [direction] [openTime] [closeTime] [x y w h]
    # (GameLocation.cs:9086-9134). Missing optional args keep their sentinel.
    result.kind = mapActionOpenShop
    result.openTime = -1
    result.closeTime = -1
    result.shopAreaX = -1
    result.shopAreaY = -1
    result.shopAreaW = -1
    result.shopAreaH = -1
    if parts.len < 2:
      return MapAction(kind: mapActionUnsupported, name: result.name)
    result.shopId = parts[1]
    result.targetName = parts[1]
    if parts.len > 2:
      result.direction = parts[2]
    if parts.len > 3 and not parseIntAt(parts, 3, result.openTime):
      return MapAction(kind: mapActionUnsupported, name: result.name)
    if parts.len > 4 and not parseIntAt(parts, 4, result.closeTime):
      return MapAction(kind: mapActionUnsupported, name: result.name)
    if parts.len > 5:
      if parts.len < 9 or
         not parseIntAt(parts, 5, result.shopAreaX) or
         not parseIntAt(parts, 6, result.shopAreaY) or
         not parseIntAt(parts, 7, result.shopAreaW) or
         not parseIntAt(parts, 8, result.shopAreaH):
        return MapAction(kind: mapActionUnsupported, name: result.name)
  of "Bookseller", "IceCreamStand":
    # Location-owned shop actions: the id is implied by the action name
    # (GameLocation.cs:8751-8768, :9257-9262).
    result.kind = mapActionOpenShop
    result.targetName = result.name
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
  ## LockedDoorWarp uses open <= time < close (GameLocation.lockedDoorWarp).
  ## OpenShop applies the same half-open window only when a time was given
  ## (GameLocation.cs:9105-9109); other action kinds are always open here.
  case action.kind
  of mapActionLockedDoorWarp:
    timeOfDay >= action.openTime and timeOfDay < action.closeTime
  of mapActionOpenShop:
    (action.openTime < 0 or timeOfDay >= action.openTime) and
      (action.closeTime < 0 or timeOfDay < action.closeTime)
  else:
    true

proc clockLabel*(timeOfDay: int): string =
  let hour24 = timeOfDay div 100
  let minute = timeOfDay mod 100
  let hour12 = if hour24 mod 12 == 0: 12 else: hour24 mod 12
  let suffix = if hour24 < 12: "am" else: "pm"
  $hour12 & ":" & (if minute < 10: "0" else: "") & $minute & suffix
