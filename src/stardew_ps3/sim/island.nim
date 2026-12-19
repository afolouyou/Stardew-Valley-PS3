## Pure Ginger Island progression: Golden Walnuts, parrot perches, the Field
## Office and the small Birdie/Snail/Snail-state helpers.
##
## No host, render or platform imports: the host feeds this module the loaded
## map name and the save's typed state, and the tests drive it directly.
## Vanilla anchors are cited per proc.

import std/[sets, strutils, tables]

import ../content/island_data
import ./[progression, rng]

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
    ## IslandFieldOffice persisted flags (IslandFieldOffice.cs:76-88): the two
    ## plants restored by the surveys and the daily wrong-answer latch.
    plantsRestoredLeft*: bool
    plantsRestoredRight*: bool
    hasFailedSurveyToday*: bool
    ## IslandSouthEast.mermaidPuzzleFinished (IslandSouthEast.cs:77-95).
    mermaidPuzzleFinished*: bool
    ## IslandWestCave1.completed after the Simon sequence (IslandWestCave1.cs).
    crystalPuzzleCompleted*: bool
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
    # IslandFieldOffice.cs:660-670: a wrong answer latches the daily flag.
    progress.hasFailedSurveyToday = true
    return false
  case kind
  of surveyPurpleFlower:
    progress.surveyPurpleFlower = true
    progress.plantsRestoredLeft = true
  of surveyPurpleStarfish:
    progress.surveyPurpleStarfish = true
    progress.plantsRestoredRight = true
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

# ---------------------------------------------------------------------------
# Wave 9: parrot hint categories, the island puzzles and typed progress.
# ---------------------------------------------------------------------------

proc cloneIslandProgress*(p: IslandProgress): IslandProgress =
  ## Independent copy for the save layer's round-trip baseline.
  result = p
  result.fossilPiecesDonated = initHashSet[int]()
  for piece in p.fossilPiecesDonated:
    result.fossilPiecesDonated.incl piece
  result.fieldOfficeRestored = initHashSet[string]()
  for key in p.fieldOfficeRestored:
    result.fieldOfficeRestored.incl key

proc missingKeys(s: IslandState, total: var int,
                 keys: openArray[string]): bool =
  ## IslandHut.MissingTheseNuts (IslandHut.cs:298-309).
  var missing = 0
  for key in keys:
    if not s.hasCollectedNut(key):
      inc missing
  total += missing
  missing > 0

proc missingLimited(s: IslandState, total: var int, key: string,
                    limit = 1): bool =
  ## IslandHut.MissingLimitedNutDrops (IslandHut.cs:283-288).
  let missing = max(0, limit - s.limitedNutDrops.getOrDefault(key, 0))
  total += missing
  missing > 0

type NutHintReport* = object
  hints*: seq[NutHint]
  total*: int

proc nutHintReport*(s: IslandState, mail: MailState,
                    seenJournalNote = false,
                    goldenCoconutCracked = false): NutHintReport =
  ## IslandHut.ShowNutHint (IslandHut.cs:61-280), translated in order. The
  ## returned total is the `running_total` the vanilla method returns (the
  ## parrot squawk counter), which is deliberately not the same as the sum of
  ## the displayed hints: some nuts are only counted, never listed.
  var rt = 0
  var rt2 = 0
  if missingKeys(s, rt2, HintVolcanoLavaKeys):
    result.hints.add NutHint(category: nhVolcanoLava)
  let bridge = mail.hasOrWillReceiveMail("Island_UpgradeBridge")
  var rt3 = 0
  if missingKeys(s, rt3, HintBuriedArchKeys) and bridge:
    result.hints.add NutHint(category: nhBuriedArch)
  discard missingKeys(s, rt2, HintNorthHiddenKeys)
  var archListed = false
  if missingKeys(s, rt, HintArchPlantKeys):
    archListed = true
  if missingKeys(s, rt, ["IslandCenterSkeletonRestored"]):
    rt += 5
    archListed = true
  if missingKeys(s, rt, ["IslandSnakeRestored"]):
    rt += 2
    archListed = true
  if archListed and mail.hasOrWillReceiveMail("islandNorthCaveOpened"):
    result.hints.add NutHint(category: nhArch)
  if missingKeys(s, rt3, HintNorthBuriedKeys):
    result.hints.add NutHint(category: nhNorthBuried, count: rt3)
  rt2 += rt3
  if rt2 > 0:
    result.hints.add NutHint(category: nhNorthHidden, count: rt2)
  rt += rt2
  if missingKeys(s, rt, ["TreeNut"]):
    result.hints.add NutHint(category: nhHutTree)
  let turtle = mail.hasOrWillReceiveMail("Island_Turtle")
  var rt4 = 0
  if missingKeys(s, rt4, ["IslandWestCavePuzzle"]):
    rt4 += 2
  discard missingKeys(s, rt4, ["SandDuggy"])
  if missingLimited(s, rt4, "TigerSlimeNut") and turtle:
    result.hints.add NutHint(category: nhTigerSlime)
  var rt5 = 0
  if missingKeys(s, rt5, HintWestBuriedKeys):
    result.hints.add NutHint(category: nhWestBuried, count: rt5)
  rt4 += rt5
  var rt6 = 0
  if missingLimited(s, rt6, "MusselStone", MusselStoneNutLimit) and turtle:
    result.hints.add NutHint(category: nhMusselStone, count: rt6)
  rt += rt6
  let house = mail.hasOrWillReceiveMail("Island_UpgradeHouse")
  var rt7 = 0
  if missingLimited(s, rt7, "IslandFarming", IslandFarmingNutLimit) and house:
    result.hints.add NutHint(category: nhIslandFarming, count: rt7)
  discard missingKeys(s, rt4, HintWestHiddenKeys)
  rt += rt7
  rt += rt4
  if rt4 > 0 and turtle:
    result.hints.add NutHint(category: nhWestHidden, count: rt4)
  var rt8 = 0
  if missingLimited(s, rt8, "IslandFishing", IslandFishingNutLimit):
    result.hints.add NutHint(category: nhIslandFishing, count: rt8)
  rt += rt8
  var rt9 = 0
  discard missingLimited(s, rt9, "VolcanoNormalChest")
  discard missingLimited(s, rt9, "VolcanoRareChest")
  if rt9 > 0:
    result.hints.add NutHint(category: nhVolcanoTreasure, count: rt9)
  rt += rt9
  var rt10 = 0
  if missingLimited(s, rt10, "VolcanoBarrel", VolcanoBarrelNutLimit):
    result.hints.add NutHint(category: nhVolcanoBarrel, count: rt10)
  rt += rt10
  var rt11 = 0
  if missingLimited(s, rt11, "VolcanoMining", VolcanoMiningNutLimit):
    result.hints.add NutHint(category: nhVolcanoMining, count: rt11)
  rt += rt11
  var rt12 = 0
  if missingLimited(s, rt12, "VolcanoMonsterDrop", VolcanoMonsterNutLimit):
    result.hints.add NutHint(category: nhVolcanoMonsters, count: rt12)
  rt += rt12
  var rt13 = 0
  discard missingLimited(s, rt13, "Island_N_BuriedTreasureNut")
  discard missingLimited(s, rt13, "Island_W_BuriedTreasureNut")
  discard missingLimited(s, rt13, "Island_W_BuriedTreasureNut2")
  if missingKeys(s, rt13, ["Mermaid"]):
    rt13 += 4
  discard missingKeys(s, rt13, ["TreeNutShot"])
  if rt13 > 0 and seenJournalNote:
    result.hints.add NutHint(category: nhJournal, count: rt13)
  rt += rt13
  let resort = mail.hasOrWillReceiveMail("Island_Resort")
  var rt14 = 0
  if missingKeys(s, rt14, HintSouthEastBuriedKeys) and resort:
    result.hints.add NutHint(category: nhSouthEastBuried, count: rt14)
  rt += rt14
  if missingKeys(s, rt, ["StardropPool"]) and resort:
    result.hints.add NutHint(category: nhStardropPool)
  if missingKeys(s, rt, HintCalderaKeys):
    result.hints.add NutHint(category: nhCaldera)
  discard missingKeys(s, rt, ["Bush_CaptainRoom_2_4"])
  if missingKeys(s, rt, ["BananaShrine"]):
    rt += 2
  discard missingKeys(s, rt, ["Bush_IslandEast_17_37"])
  discard missingLimited(s, rt, DartsDropKey, DartsNutLimit)
  var rt15 = 0
  if missingKeys(s, rt15, HintGourmandKeys):
    if mail.hasOrWillReceiveMail("talkedToGourmand"):
      result.hints.add NutHint(category: nhGourmand)
    rt15 *= 5
  rt += rt15
  if missingKeys(s, rt, ["IslandShrinePuzzle"]):
    rt += 4
    result.hints.add NutHint(category: nhIslandShrine)
  discard missingKeys(s, rt, ["Bush_IslandShrine_23_34"])
  if not goldenCoconutCracked:
    rt += 1
    result.hints.add NutHint(category: nhGoldenCoconut)
  if not mail.hasOrWillReceiveMail("gotBirdieReward"):
    rt += 5
  result.total = rt

proc missingNutTotal*(s: IslandState, mail: MailState,
                      seenJournalNote = false,
                      goldenCoconutCracked = false): int =
  s.nutHintReport(mail, seenJournalNote, goldenCoconutCracked).total

proc nutHintText*(hint: NutHint): string =
  ## Short English notice text for one hint category.
  case hint.category
  of nhVolcanoLava: "The volcano's lava hides golden walnuts."
  of nhBuriedArch: "Something is buried by the island arch."
  of nhArch: "The field office's fossils may still pay walnuts."
  of nhNorthBuried: "Buried walnuts remain in the north: " & $hint.count
  of nhNorthHidden: "Hidden walnuts remain in the north: " & $hint.count
  of nhHutTree: "Shake the trees around the hut."
  of nhTigerSlime: "Tiger slimes still carry walnuts."
  of nhWestBuried: "Buried walnuts remain in the west: " & $hint.count
  of nhMusselStone: "Mussel rocks still hold walnuts: " & $hint.count
  of nhIslandFarming: "Island crops still hold walnuts: " & $hint.count
  of nhWestHidden: "Hidden walnuts remain in the west: " & $hint.count
  of nhIslandFishing: "Island fishing can still yield walnuts: " & $hint.count
  of nhVolcanoTreasure: "Volcano chests may hold walnuts: " & $hint.count
  of nhVolcanoBarrel: "Volcano barrels may hold walnuts: " & $hint.count
  of nhVolcanoMining: "Volcano rocks may hold walnuts: " & $hint.count
  of nhVolcanoMonsters: "Volcano monsters may drop walnuts: " & $hint.count
  of nhJournal: "A journal mentions more walnuts: " & $hint.count
  of nhSouthEastBuried: "Buried walnuts remain in the south-east: " & $hint.count
  of nhStardropPool: "The stardrop pool may hide a walnut."
  of nhCaldera: "The caldera's bushes may hide walnuts."
  of nhGourmand: "The Gourmand trades walnuts for island crops."
  of nhIslandShrine: "The gem-bird shrine is still unsolved."
  of nhGoldenCoconut: "A golden coconut has not been cracked yet."

proc parrotHintText*(s: IslandState, mail: MailState,
                     seenJournalNote = false,
                     goldenCoconutCracked = false): string =
  ## One compact line for the HUD, built from the hint categories.
  let report = s.nutHintReport(mail, seenJournalNote, goldenCoconutCracked)
  if report.hints.len == 0:
    return "The parrot has nothing left to squawk about."
  var parts: seq[string]
  for hint in report.hints:
    parts.add nutHintText(hint)
  parts.join(" ")

proc pickNutHint*(hints: seq[NutHint], uniqueIDForThisGame: uint64,
                  totalDays: int): int =
  ## The per-day pick from IslandHut.ShowNutHint: returns an index into hints,
  ## or -1 when the list is empty. Utility.CreateRandom(uniqueID, TotalDays*642)
  ## (IslandHut.cs:264-269).
  if hints.len == 0:
    return -1
  var rng = createRandom(float64(uniqueIDForThisGame),
                         float64(totalDays) * 642.0)
  rng.nextInt(int32(hints.len))

# ---------------------------------------------------------------------------
# Gem-bird shrine
# ---------------------------------------------------------------------------

proc gemBirdTypeForLocation*(location: string, uniqueIDForThisGame: uint64):
    GemBirdType =
  ## IslandGemBird.GetBirdTypeForLocation (IslandGemBird.cs:125-138): shuffle
  ## the five bird types with CreateRandom(uniqueID) and take the location's
  ## index; unknown locations fall back to Aquamarine.
  var index = -1
  for i, name in GemBirdLocations:
    if name == location:
      index = i
      break
  if index < 0:
    return gemAquamarine
  var rng = createRandom(float64(uniqueIDForThisGame))
  var birds = @[gemEmerald, gemAquamarine, gemRuby, gemAmethyst, gemTopaz]
  rng.shuffle(birds)
  birds[index]

proc gemBirdItemIndex*(bird: GemBirdType): string =
  ## IslandGemBird.GetItemIndex (IslandGemBird.cs:112-123).
  GemBirdItemIndex[bird]

proc shrinePedestalItem*(location: string,
                         uniqueIDForThisGame: uint64): string =
  gemBirdItemIndex(gemBirdTypeForLocation(location, uniqueIDForThisGame))

# ---------------------------------------------------------------------------
# Mermaid flute puzzle
# ---------------------------------------------------------------------------

type
  MermaidPuzzle* = object
    ## IslandSouthEast.OnFlutePlayed state (IslandSouthEast.cs:319-381).
    songIndex*: int
    lastPlayedNote*: int

proc initMermaidPuzzle*(): MermaidPuzzle =
  MermaidPuzzle(songIndex: -1, lastPlayedNote: 0)

proc playMermaidNote*(puzzle: var MermaidPuzzle, progress: var IslandProgress,
                      island: var IslandState, pitch: int): int =
  ## Feeds one flute-block pitch. Returns the walnuts awarded (0 unless the
  ## song just completed). A wrong note resets the song, exactly like vanilla.
  if progress.mermaidPuzzleFinished:
    return 0
  if puzzle.songIndex == -1:
    puzzle.lastPlayedNote = pitch
    puzzle.songIndex = 0
  let delta = pitch - puzzle.lastPlayedNote
  if delta == MermaidSongDeltas[0]:
    puzzle.songIndex = 1
  else:
    case puzzle.songIndex
    of 1:
      if delta == MermaidSongDeltas[1]: inc puzzle.songIndex
      else: puzzle.songIndex = -1
    of 2:
      if delta == MermaidSongDeltas[2]: inc puzzle.songIndex
      else: puzzle.songIndex = -1
    of 3:
      if delta == MermaidSongDeltas[3]:
        puzzle.songIndex = 0
        progress.mermaidPuzzleFinished = true
        discard island.markCollectedNut("Mermaid")
        for _ in 0 ..< MermaidWalnutReward:
          discard island.addWalnuts(1)
        result = MermaidWalnutReward
      else:
        puzzle.songIndex = -1
    else:
      discard
  puzzle.lastPlayedNote = pitch

# ---------------------------------------------------------------------------
# Simon crystal cave
# ---------------------------------------------------------------------------

type
  CrystalResult* = enum
    crystalInvalid, crystalWrong, crystalProgress, crystalRoundDone,
    crystalSolved

  CrystalPuzzle* = object
    ## IslandWestCave1 sequence state (IslandWestCave1.cs:101-124, :276-420).
    sequence*: seq[int]
    entered*: int
    difficulty*: int
    timesFailed*: int
    completed*: bool

proc maxDifficulty*(p: CrystalPuzzle): int =
  if p.timesFailed < CrystalFailuresToEase: CrystalMaxDifficulty
  else: CrystalEasyMaxDifficulty

proc rollSequence(p: var CrystalPuzzle, rng: var CompatRandom) =
  p.sequence = @[]
  p.entered = 0
  for _ in 0 ..< p.difficulty:
    p.sequence.add rng.nextInt(int32(CrystalCount))

proc crystalStart*(p: var CrystalPuzzle, rng: var CompatRandom) =
  ## First round: difficulty 1 (the C# starts at 0 and increments before
  ## rolling, so the first played sequence has one note).
  if p.completed:
    return
  p.difficulty = 1
  p.timesFailed = 0
  p.rollSequence(rng)

proc crystalEnter*(p: var CrystalPuzzle, progress: var IslandProgress,
                   island: var IslandState, rng: var CompatRandom,
                   which: int): CrystalResult =
  ## enterValue (IslandWestCave1.cs:276-420). `which` is 1..5 (the tile's
  ## crystal number). A wrong note resets the entered index but keeps the
  ## sequence; a completed sequence either rolls a harder one or finishes.
  if p.completed or which < 1 or which > CrystalCount or p.sequence.len == 0:
    return crystalInvalid
  if p.sequence[p.entered] != which - 1:
    inc p.timesFailed
    p.entered = 0
    return crystalWrong
  inc p.entered
  if p.entered < p.sequence.len:
    return crystalProgress
  if p.difficulty >= p.maxDifficulty:
    p.completed = true
    progress.crystalPuzzleCompleted = true
    discard island.markCollectedNut("IslandWestCavePuzzle")
    for _ in 0 ..< CrystalWalnutReward:
      discard island.addWalnuts(1)
    return crystalSolved
  inc p.difficulty
  p.rollSequence(rng)
  crystalRoundDone

# ---------------------------------------------------------------------------
# Pirate cave darts
# ---------------------------------------------------------------------------

proc dartsPrizeAvailable*(s: IslandState, startingDarts: int): bool =
  ## Darts.cs:526-533: a prize only on the first win of each dart count.
  let dropped = s.limitedNutDrops.getOrDefault(DartsDropKey, 0)
  (startingDarts == 20 and dropped == 0) or
    (startingDarts == 15 and dropped == 1) or
    (startingDarts == 10 and dropped == 2)

proc winDarts*(s: var IslandState, startingDarts: int): NutDrop =
  ## RequestLimitedNutDrops("Darts", limit 3, reward 1) after a win.
  if not s.dartsPrizeAvailable(startingDarts):
    return
  s.requestLimitedNutDrops(DartsDropKey, DartsNutLimit, 1)
