## Wave 5 lane NPC2: courtship (bouquet/pendant/wedding), children eligibility,
## heart-event state and the $q/$r/$y dialogue-response flow.
## Host-only; no assets and no renderer needed.

import std/[options, sets, tables, unittest]
import stardew_ps3/sim/[calendar, dialogue, marriage, model, rng]
import stardew_ps3/ui/dialogue as dialogueui

suite "courtship: bouquet":
  test "not datable and already-married NPCs refuse first":
    check bouquetOutcome(FriendshipState(points: 2500), datable = false) ==
      boNotDatable
    check bouquetOutcome(FriendshipState(points: 2500), datable = true,
                         npcMarried = true) == boNpcAlreadyMarried

  test "heart thresholds follow NPC.cs:2137/2146":
    check bouquetOutcome(FriendshipState(points: 999), datable = true) ==
      boVeryLowHearts
    check bouquetOutcome(FriendshipState(points: 1000), datable = true) ==
      boLowHearts
    check bouquetOutcome(FriendshipState(points: 1999), datable = true) ==
      boLowHearts
    check bouquetOutcome(FriendshipState(points: 2000), datable = true) ==
      boAccepted

  test "a divorced NPC refuses the bouquet":
    check bouquetOutcome(FriendshipState(points: 2500,
                                         status: friendDivorced),
                         datable = true) == boDivorced

  test "acceptance dates the NPC and grants +25":
    var friendship = FriendshipState(points: 2000)
    check giveBouquet(friendship, datable = true) == boAccepted
    check friendship.status == friendDated
    check friendship.points == 2025

  test "a second bouquet is refused once dating":
    var friendship = FriendshipState(points: 2100, status: friendDated)
    check giveBouquet(friendship, datable = true) == boAlreadyDating
    check friendship.points == 2100

suite "courtship: pendant and wedding":
  test "the pendant needs 1500 points before anything else":
    check pendantOutcome(FriendshipState(points: 1499), datable = true) ==
      poUnder8Hearts

  test "under 10 hearts is refused, then penalised harder":
    var friendship = FriendshipState(points: 2000, status: friendDated)
    check proposeMarriage(friendship, datable = true,
                          today = initGameDate(1, Spring, 1)) ==
      poUnder10Hearts
    check friendship.proposalRejected
    check friendship.points == 1980          # -20 (NPC.cs:2268-2280)
    check proposeMarriage(friendship, datable = true,
                          today = initGameDate(1, Spring, 1)) ==
      poUnder10HeartsAgain
    check friendship.points == 1930          # -50 on the retry (:2275)

  test "the house upgrade gate comes before engagement":
    var friendship = FriendshipState(points: 2500, status: friendDated)
    check proposeMarriage(friendship, datable = true,
                          today = initGameDate(1, Spring, 1),
                          houseUpgradeLevel = 0) == poNeedHouseUpgrade
    check friendship.status == friendDated

  test "engagement sets Engaged and a wedding three days ahead":
    var friendship = FriendshipState(points: 2500, status: friendDated)
    let today = initGameDate(10, Spring, 1)
    check proposeMarriage(friendship, datable = true, today = today,
                          houseUpgradeLevel = 1) == poEngaged
    check friendship.status == friendEngaged
    check friendship.weddingDate == some(initGameDate(13, Spring, 1))

  test "the wedding-day search skips forbidden days":
    # 13 and 14 are blocked, so the date lands on 15.
    let blocked = proc(day: int, season: Season): bool =
      not (season == Spring and day in {13, 14})
    check nextWeddingDate(initGameDate(10, Spring, 1), blocked) ==
      initGameDate(15, Spring, 1)

  test "weddingToday and completeWedding move Engaged -> Married":
    var friendship = FriendshipState(points: 2500, status: friendEngaged,
                                     weddingDate: some(initGameDate(13, Spring, 1)))
    let today = initGameDate(13, Spring, 1)
    check weddingToday(friendship, today)
    check not weddingToday(friendship, initGameDate(12, Spring, 1))
    completeWedding(friendship)
    check friendship.status == friendMarried
    # The date stays as the historical record (Friendship.cs:18-20).
    check friendship.weddingDate.isSome

  test "an already-attached player or NPC is refused":
    var friendship = FriendshipState(points: 2500, status: friendDated)
    check proposeMarriage(friendship, datable = true,
                          today = initGameDate(1, Spring, 1),
                          playerEngagedOrMarried = true) ==
      poPlayerWithSomeoneElse
    check proposeMarriage(friendship, datable = true,
                          today = initGameDate(1, Spring, 1),
                          npcMarriedOrEngaged = true) == poNpcWithSomeoneElse

  test "spouseName finds the Married friendship entry":
    var table = initTable[string, FriendshipState]()
    table["Abigail"] = FriendshipState(status: friendDated)
    table["Penny"] = FriendshipState(status: friendMarried)
    check spouseName(table) == "Penny"
    check spouseName(initTable[string, FriendshipState]()) == ""

suite "heart events and children":
  test "heart levels are points / 250":
    check heartLevel(0) == 0
    check heartLevel(249) == 0
    check heartLevel(250) == 1
    check heartLevel(2500) == 10

  test "only even heart levels newly crossed are reported":
    check heartLevelsCrossed(0, 500) == @[2]
    check heartLevelsCrossed(600, 1400) == @[4]
    check heartLevelsCrossed(1200, 1300) == newSeq[int]()
    check heartLevelsCrossed(0, 2500) == @[2, 4, 6, 8, 10]
    # 10 hearts is the cap; 14-heart spouse content is not a heart event here.
    check heartLevelsCrossed(2400, 3700) == @[10]

  test "children need a crib, upgrade 2, 10 hearts and 7 days":
    check not canHaveChild(7, 10, 2, cribStyle = 0, childrenAges = newSeq[int](),
                           birthingPending = false)
    check not canHaveChild(7, 10, 1, cribStyle = 1, childrenAges = newSeq[int](),
                           birthingPending = false)
    check not canHaveChild(6, 10, 2, cribStyle = 1, childrenAges = newSeq[int](),
                           birthingPending = false)
    check not canHaveChild(7, 9, 2, cribStyle = 1, childrenAges = newSeq[int](),
                           birthingPending = false)
    check not canHaveChild(7, 10, 2, cribStyle = 1, childrenAges = newSeq[int](),
                           birthingPending = true)
    check canHaveChild(7, 10, 2, cribStyle = 1, childrenAges = newSeq[int](),
                       birthingPending = false)

  test "a second child waits for the first to turn 3":
    check not canHaveChild(30, 10, 2, cribStyle = 1, childrenAges = [2],
                           birthingPending = false)
    check canHaveChild(30, 10, 2, cribStyle = 1, childrenAges = [3],
                       birthingPending = false)
    check not canHaveChild(30, 10, 2, cribStyle = 1, childrenAges = [5, 5],
                           birthingPending = false)

suite "dialogue answers ($q/$r/$y)":
  proc lines(): Table[string, string] =
    toTable({"branch_a": "You chose A.$h#See you.",
             "branch_b": "You chose B."})

  test "$r carries id, hotkey, response key and reply page":
    var random = initCompatRandom(1)
    let script = interpretDialogue("$r id_a 2 branch_a#Pick A", DialogueCommandContext(),
                                   lines(), random)
    check script.responses.len == 1
    check script.responses[0].key == "id_a"
    check script.responses[0].hotkey == 2
    check script.responses[0].text == "branch_a"
    check script.responses[0].nextPage == "Pick A"
    # The option label is the reply page; the branch is speaker.Dialogue[key].
    check displayText(script.responses[0]) == "Pick A"
    check branchFor(script.responses[0], lines()) == "You chose A.$h#See you."
    check seenResponseId(script.responses[0]) == "id_a"

  test "$y pairs each option with its reply and has no seen id":
    var random = initCompatRandom(1)
    let script = interpretDialogue("$y 'Question_yes_reply1_no_reply2'",
                                   DialogueCommandContext(), lines(), random)
    check script.responses.len == 2
    check script.responses[0].key == "quickResponse1"
    check displayText(script.responses[0]) == "yes"
    check branchFor(script.responses[0], lines()) == "reply1"
    check seenResponseId(script.responses[0]) == ""
    check script.responses[1].key == "quickResponse3"

  test "$q answers a previously-answered question from the speaker sheet":
    var random = initCompatRandom(1)
    var ctx = DialogueCommandContext(answers: initHashSet[string]())
    ctx.answers.incl "asked"
    let script = interpretDialogue("$q asked branch_a#hello", ctx, lines(),
                                   random)
    # The sheet branch was spliced in and the question is not interactive.
    check script.pages.len > 0
    check not script.interactive

  test "an unanswered $q stays interactive":
    var random = initCompatRandom(1)
    let script = interpretDialogue("$q asked branch_a#hello",
                                   DialogueCommandContext(), lines(), random)
    check script.interactive

  test "selection wraps in both directions":
    check dialogueui.moveSelection(0, 3, -1) == 2
    check dialogueui.moveSelection(2, 3, 1) == 0
    check dialogueui.moveSelection(0, 0, 1) == 0
