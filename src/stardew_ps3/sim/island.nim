## Pure Ginger Island progression: Golden Walnuts, parrot perches, the Field
## Office and the small Birdie/Snail/Snail-state helpers.
##
## No host, render or platform imports: the host feeds this module the loaded
## map name and the save's typed state, and the tests drive it directly.
## Vanilla anchors are cited per proc.

import std/[sets, tables]

import ../content/island_data
import ./progression

type
  IslandState* = object
    ## Root-level SaveGame fields (SaveGame.cs:78-80, :165, :214):
    ##   goldenWalnuts / goldenWalnutsFound  -> NetWorldState counters
    ##   collectedNutTracker                -> NetStringHashSet
    ##   limitedNutDrops                    -> SaveablePair<string,int>[]
    ##   foundBuriedNuts                    -> NetStringHashSet
    ## The save layer keeps the original XML nodes and syncs only these
    ## typed values, so unknown root fields survive verbatim.
    goldenWalnuts*: int
    goldenWalnutsFound*: int
    collectedNutTracker*: HashSet[string]
    limitedNutDrops*: Table[string, int]
    foundBuriedNuts*: HashSet[string]

  IslandProgress* = object
    ## MVP runtime state that vanilla keeps on individual island locations
    ## (piecesDonated, plantsRestoredLeft/Right, resort flags). It is not part
    ## of the root SaveGame today, so it is deliberately separate from
    ## IslandState and never affects the save round-trip.
    fossilPiecesDonated*: HashSet[int]
    fieldOfficeRestored*: HashSet[string]   ## "skeleton"/"snake"/"bat"/"frog"
    surveyPurpleFlower*: bool
    surveyPurpleStarfish*: bool
    resortRestored*: bool
    resortOpenToday*: bool
    resortToggleRequested*: bool
    shrinePuzzleSolved*: bool
    bananaShrineDone*: bool

  NutDrop* = object
    dropped*: bool
    amount*: int

  FieldOfficeReward* = object
    granted*: bool
    walnuts*: int
    itemId*: string
    restored*: string

  SurveyKind* = enum
    surveyPurpleFlower, surveyPurpleStarfish

proc initIslandState*(): IslandState =
  result.collectedNutTracker = initHashSet[string]()
  result.limitedNutDrops = initTable[string, int]()
  result.foundBuriedNuts = initHashSet[string]()

proc cloneIslandState*(s: IslandState): IslandState =
  ## Independent copy for the save layer's round-trip baseline. Table/HashSet
  ## assignment can share the backing sequence, and the host mutates these in
  ## place after load (same hazard as the mine table and mail seqs).
  result.goldenWalnuts = s.goldenWalnuts
  result.goldenWalnutsFound = s.goldenWalnutsFound
  result.collectedNutTracker = initHashSet[string]()
  for key in s.collectedNutTracker:
    result.collectedNutTracker.incl key
  result.limitedNutDrops = initTable[string, int]()
  for key, value in s.limitedNutDrops:
    result.limitedNutDrops[key] = value
  result.foundBuriedNuts = initHashSet[string]()
  for key in s.foundBuriedNuts:
    result.foundBuriedNuts.incl key

proc initIslandProgress*(): IslandProgress =
  result.fossilPiecesDonated = initHashSet[int]()
  result.fieldOfficeRestored = initHashSet[string]()

proc addWalnuts*(s: var IslandState, stack = 1): bool =
  ## Farmer.foundWalnut (Farmer.cs:2892-2900): both counters grow together and
  ## stop at TOTAL_WALNUTS (IslandLocation.cs:19).
  if stack <= 0 or s.goldenWalnutsFound >= TotalWalnuts:
    return false
  let amount = min(stack, TotalWalnuts - s.goldenWalnutsFound)
  s.goldenWalnuts += amount
  s.goldenWalnutsFound += amount
  true

proc markCollectedNut*(s: var IslandState, key: string): bool =
  ## FarmerTeam.MarkCollectedNut (FarmerTeam.cs:603-608): insert into the set.
  if key.len == 0 or key in s.collectedNutTracker:
    return false
  s.collectedNutTracker.incl key
  true

proc hasCollectedNut*(s: IslandState, key: string): bool =
  key in s.collectedNutTracker

proc requestLimitedNutDrops*(s: var IslandState, key: string,
                             limit: int, rewardAmount = 1): NutDrop =
  ## FarmerTeam.RequestLimitedNutDrops/OnRequestNutDrop
  ## (FarmerTeam.cs:853-887): the pool drops at most `limit` nuts and each
  ## request takes min(limit - dropped, rewardAmount).
  if key.len == 0 or limit <= 0 or rewardAmount <= 0:
    return
  let dropped = s.limitedNutDrops.getOrDefault(key, 0)
  if dropped >= limit:
    return
  let amount = min(limit - dropped, rewardAmount)
  s.limitedNutDrops[key] = dropped + amount
  result = NutDrop(dropped: true, amount: amount)

proc qiDoorFoundCount*(s: IslandState): int =
  ## IslandWest.IsQiWalnutRoomDoorUnlocked (IslandWest.cs:385-389): the door
  ## ignores one walnut (the one the player starts with).
  max(0, s.goldenWalnutsFound - 1)

proc qiDoorUnlocked*(s: IslandState): bool =
  s.qiDoorFoundCount >= QiDoorWalnuts

proc perchPurchased*(s: IslandState, mail: MailState,
                     index: int): bool =
  ## A perch is done once its mail flag was received/queued. The Golden
  ## Parrot has no flag: it exists only while fewer than 130 nuts were found
  ## (IslandNorth.cs:272-281).
  if index < 0 or index >= ParrotPerches.len:
    return false
  let perch = ParrotPerches[index]
  if perch.cost < 0:
    return s.goldenWalnutsFound >= TotalWalnuts
  perch.mailFlag in mail.received or perch.mailFlag in mail.forTomorrow

proc claimGoldenParrot*(s: var IslandState): bool =
  ## ParrotUpgradePerch golden-parrot branch (ParrotUpgradePerch.cs:714-716):
  ## set the found counter to 130 and add the missing nuts to the wallet.
  if s.goldenWalnutsFound >= TotalWalnuts:
    return false
  let missing = TotalWalnuts - s.goldenWalnutsFound
  s.goldenWalnutsFound = TotalWalnuts
  s.goldenWalnuts += missing
  true

proc buyPerch*(s: var IslandState, mail: var MailState,
               index: int): bool =
  ## ParrotUpgradePerch purchase (ParrotUpgradePerch.cs:627-637, :801-807):
  ## require the wallet, subtract the price, queue the upgrade mail.
  if index < 0 or index >= ParrotPerches.len:
    return false
  let perch = ParrotPerches[index]
  if perchPurchased(s, mail, index):
    return false
  if perch.cost < 0:
    return claimGoldenParrot(s)
  if s.goldenWalnuts < perch.cost:
    return false
  s.goldenWalnuts -= perch.cost
  discard mail.addMailForTomorrow(perch.mailFlag)
  true

proc perchCost*(index: int): int =
  if index < 0 or index >= ParrotPerches.len: -2 else: ParrotPerches[index].cost

proc allDonated(progress: IslandProgress, low, high: int): bool =
  for i in low .. high:
    if i notin progress.fossilPiecesDonated:
      return false
  true

proc donateFossilPiece*(progress: var IslandProgress, island: var IslandState,
                        index: int): FieldOfficeReward =
  ## IslandFieldOffice.donatePiece (IslandFieldOffice.cs:405-458).
  if index < 0 or index >= TotalFossilPieces or
     index in progress.fossilPiecesDonated:
    return
  progress.fossilPiecesDonated.incl index
  var reward: WalnutReward
  var key = ""
  if not ("skeleton" in progress.fieldOfficeRestored) and
     progress.allDonated(0, 5):
    key = "skeleton"
    reward = SkeletonReward
  elif not ("snake" in progress.fieldOfficeRestored) and
       progress.allDonated(6, 8):
    key = "snake"
    reward = SnakeReward
  elif not ("bat" in progress.fieldOfficeRestored) and
       index == 9:
    key = "bat"
    reward = BatReward
  elif not ("frog" in progress.fieldOfficeRestored) and
       index == 10:
    key = "frog"
    reward = FrogReward
  if key.len == 0:
    return
  progress.fieldOfficeRestored.incl key
  result.granted = true
  result.restored = key
  if island.goldenWalnutsFound < TotalWalnuts:
    discard island.addWalnuts(reward.walnuts)
    result.walnuts = reward.walnuts
    result.itemId = reward.itemId
  else:
    # At 130 the bat/frog give their alternate item; skeleton/snake keep the
    # normal item (IslandFieldOffice.cs:411-455).
    result.itemId = reward.maxWalnutItemId
    if result.itemId.len == 0:
      result.itemId = reward.itemId
  discard island.markCollectedNut(
    case key
    of "skeleton": "IslandCenterSkeletonRestored"
    of "snake": "IslandSnakeRestored"
    of "bat": "IslandBatRestored"
    else: "IslandFrogRestored")

proc surveyQuestion*(kind: SurveyKind): SurveyQuestion =
  case kind
  of surveyPurpleFlower: PurpleFlowerSurvey
  of surveyPurpleStarfish: PurpleStarfishSurvey

proc answerSurvey*(progress: var IslandProgress, kind: SurveyKind,
                   answer: int): bool =
  ## The two desk surveys (IslandFieldOffice.cs:632-671). A wrong answer sets
  ## hasFailedSurveyToday in vanilla; that flag is location state and is not
  ## modelled here yet.
  let question = surveyQuestion(kind)
  if answer < question.low or answer > question.high:
    return false
  if answer != question.correct:
    return false
  case kind
  of surveyPurpleFlower: progress.surveyPurpleFlower = true
  of surveyPurpleStarfish: progress.surveyPurpleStarfish = true
  true

proc birdieWalnutReward*(island: var IslandState): NutDrop =
  ## Event.cs:1633: RequestLimitedNutDrops("Birdie", null, 0, 0, 5, 5).
  island.requestLimitedNutDrops("Birdie", 5, 5)

proc resortCanOpen*(progress: IslandProgress): bool =
  progress.resortRestored

proc toggleResort*(progress: var IslandProgress): bool =
  ## ResortSign yes/no (IslandSouth.cs:714-735): the request flips on the next
  ## DayUpdate, not immediately.
  if not progress.resortRestored:
    return false
  progress.resortToggleRequested = not progress.resortToggleRequested
  true

proc applyResortDayChange*(progress: var IslandProgress) =
  ## IslandSouth.DayUpdate toggles resortOpenToday from shouldToggleResort
  ## (IslandSouth.cs:327-366).
  if progress.resortToggleRequested:
    progress.resortOpenToday = not progress.resortOpenToday
    progress.resortToggleRequested = false

proc walnutHint*(s: IslandState): string =
  ## Short parrot summary. The vanilla hint (IslandHut.cs:61-280) counts the
  ## missing walnuts per category; the port only has whole counts so far.
  "Golden walnuts: " & $min(s.goldenWalnutsFound, TotalWalnuts) & "/" &
    $TotalWalnuts & " found, " & $s.goldenWalnuts & " to spend."

proc canSolveShrine*(progress: IslandProgress): bool =
  ## IslandShrine.cs:120-143: the four gem-bird pedestals are the gate.
  not progress.shrinePuzzleSolved

proc solveShrine*(progress: var IslandProgress, island: var IslandState,
                  pedestalsCorrect: int): int =
  ## Reward is 5 walnuts at (24,19) once all four pedestals match
  ## (IslandShrine.cs:120-143).
  if progress.shrinePuzzleSolved or pedestalsCorrect < 4:
    return 0
  progress.shrinePuzzleSolved = true
  if island.addWalnuts(5):
    result = 5

proc completeBananaShrine*(progress: var IslandProgress,
                           island: var IslandState): int =
  ## IslandEast.cs:161-172: 3 walnuts at (16.5,25), once.
  if progress.bananaShrineDone:
    return 0
  progress.bananaShrineDone = true
  if island.addWalnuts(3):
    result = 3
