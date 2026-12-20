## Grandpa's shrine evaluation.
##
##   Utility.getGrandpaScore                     Utility.cs:6113-6196
##   Utility.getGrandpaCandlesFromScore          Utility.cs:6198-6213
##   Farm.GetGrandpaShrinePosition              Farm.cs:1512-1524
##   Farm.checkAction (shrine branch)           Farm.cs:948-1001
##   Event.GrandpaCandles                       Event.cs:3210-3221
##   Event.GrandpaEvaluation / Evaluation2      Event.cs:3224-3268
##
## Pure scoring and position parsing only. The host owns the shrine
## interaction, the letter view and the save fields.

import std/[sets, strutils]

const
  ## Default when the farm map has no GrandpaShrineLocation property
  ## (Farm.cs:1518-1520).
  DefaultGrandpaShrineX* = 8
  DefaultGrandpaShrineY* = 7
  ## Maximum raw score: five money steps + the 1M double point, then the
  ## eleven one-point checks (Utility.cs:6113-6196).
  MaxGrandpaScore* = 21

type
  GrandpaInputs* = object
    ## Everything Utility.getGrandpaScore reads, gathered by the host.
    totalMoneyEarned*: int64
    achievements*: HashSet[int]
    hasSkullKey*: bool
    ## Game1.isLocationAccessible("CommunityCenter"): eventsSeen has 191393
    ## (Game1.cs:12353-12372).
    communityCenterAccessible*: bool
    ## Farmer.hasCompletedCommunityCenter (Farmer.cs:7249-7257).
    completedCommunityCenter*: bool
    marriedOrRoommates*: bool
    homeUpgradeLevel*: int
    hasRustyKey*: bool
    ## Utility.getNumberOfFriendsWithinThisRange(who, 1975, 999999).
    friendsAt1975Plus*: int
    ## Farmer.Level (Farmer.cs:1597).
    farmerLevel*: int
    petLoveMessage*: bool

proc grandpaScore*(i: GrandpaInputs): int =
  ## Utility.getGrandpaScore (Utility.cs:6113-6196), in vanilla's order.
  if i.totalMoneyEarned >= 50_000: inc result
  if i.totalMoneyEarned >= 100_000: inc result
  if i.totalMoneyEarned >= 200_000: inc result
  if i.totalMoneyEarned >= 300_000: inc result
  if i.totalMoneyEarned >= 500_000: inc result
  if i.totalMoneyEarned >= 1_000_000: result += 2
  if 5 in i.achievements: inc result
  if i.hasSkullKey: inc result
  if i.communityCenterAccessible or i.completedCommunityCenter: inc result
  if i.communityCenterAccessible: result += 2
  if i.marriedOrRoommates and i.homeUpgradeLevel >= 2: inc result
  if i.hasRustyKey: inc result
  if 26 in i.achievements: inc result
  if 34 in i.achievements: inc result
  if i.friendsAt1975Plus >= 5: inc result
  if i.friendsAt1975Plus >= 10: inc result
  if i.farmerLevel >= 15: inc result
  if i.farmerLevel >= 25: inc result
  if i.petLoveMessage: inc result

proc grandpaCandlesFromScore*(score: int): int =
  ## Utility.getGrandpaCandlesFromScore (Utility.cs:6198-6213).
  if score >= 12: 4
  elif score >= 8: 3
  elif score >= 4: 2
  else: 1

proc parseGrandpaShrinePosition*(raw: string):
    tuple[x, y: int] =
  ## Farm.GetGrandpaShrinePosition (Farm.cs:1512-1524): the map property is
  ## "x y"; a missing or unparsable value falls back to (8, 7).
  result = (x: DefaultGrandpaShrineX, y: DefaultGrandpaShrineY)
  let parts = raw.splitWhitespace()
  if parts.len < 2:
    return
  try:
    result = (x: parseInt(parts[0]), y: parseInt(parts[1]))
  except ValueError:
    discard

proc isGrandpaShrineTile*(tileX, tileY, shrineX, shrineY: int): bool =
  ## The Farm.checkAction range (Farm.cs:953-954): one tile either side of
  ## the shrine on its own row.
  tileX >= shrineX - 1 and tileX <= shrineX + 1 and tileY == shrineY
