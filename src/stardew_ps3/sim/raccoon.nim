## Forest raccoon stump rules, kept pure.
##
## Forest.performAction (Forest.cs:878-900) reacts to the Buildings Action
## "FixRaccoonStump":
##   * the master player must have mail "raccoonTreeFallen";
##   * with 100 (O)709 in the inventory vanilla asks a Yes/No question
##     (Forest.cs:884-888);
##   * otherwise it shows the hint, adds quest 134 and the once-only
##     "checkedRaccoonStump" mail (Forest.cs:890-896);
##   * answering Yes reduces 100 (O)709, clears quest 134
##     (Forest.cs:900-909) and fixStump flips stumpFixed, applies the
##     Forest_RaccoonHouse map override and queues "raccoonMovedIn" for
##     tomorrow (Forest.cs:239-259, :911-928).

const
  RaccoonSeedItemId* = "709"   ## (O)709, the item the stump asks for.
  RaccoonSeedCost* = 100
  RaccoonStumpQuestId* = "134"
  RaccoonTreeFallenMail* = "raccoonTreeFallen"
  RaccoonMovedInMail* = "raccoonMovedIn"
  RaccoonCheckedStumpMail* = "checkedRaccoonStump"
  RaccoonStumpWorldState* = "forestStumpFixed"

type
  RaccoonStumpAction* = enum
    rsaUnavailable  ## raccoonTreeFallen is not set
    rsaHint         ## not enough seeds: show the hint / quest
    rsaCanFix       ## enough seeds: vanilla asks Yes/No
    rsaAlreadyFixed ## the stump is already repaired

proc raccoonStumpFixed*(mail: openArray[string],
                        worldStates: openArray[string] = []): bool =
  ## stumpFixed is a Forest NetBool; the world-state id is written by
  ## fixStump. The port keeps the mail as the cheap persisted signal and also
  ## accepts the world-state id when a save carries it.
  for flag in mail:
    if flag == RaccoonMovedInMail:
      return true
  for flag in worldStates:
    if flag == RaccoonStumpWorldState:
      return true
  false

proc raccoonTreeFallen*(mail: openArray[string]): bool =
  for flag in mail:
    if flag == RaccoonTreeFallenMail:
      return true
  false

proc raccoonStumpAction*(mail: openArray[string], seedCount: int,
                         worldStates: openArray[string] = []):
    RaccoonStumpAction =
  ## One FixRaccoonStump press. The host owns the item removal and the
  ## question dialogue; this is the branch order Forest.cs uses.
  if raccoonStumpFixed(mail, worldStates):
    return rsaAlreadyFixed
  if not raccoonTreeFallen(mail):
    return rsaUnavailable
  if seedCount >= RaccoonSeedCost:
    return rsaCanFix
  rsaHint

proc shouldAddStumpQuest*(mail: openArray[string]): bool =
  ## The hint branch adds quest 134 only once (checkedRaccoonStump).
  for flag in mail:
    if flag == RaccoonCheckedStumpMail:
      return false
  true
