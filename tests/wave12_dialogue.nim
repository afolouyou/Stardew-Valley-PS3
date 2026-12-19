## Wave 12 dialogue fidelity: the command interpreter and the remaining
## token families.
##
## Every expectation below is traced to the decompilation:
##   Dialogue.cs:588-913    parseDialogueString ($b/$e/$k/$q/$r/$y/$p/$d/$c/
##                          $1/$t/$v/$action/$query)
##   Dialogue.cs:1097-1226  %tokens, gender blocks
##   Dialogue.cs:1509-1562  checkEmotions
##   Dialogue.cs:554-583    getPortraitIndex
##   Utility.cs:1583-1640   ParseGiftReveals
##   GameStateQuery.cs:1529-1614 PLAYER_NPC_RELATIONSHIP

import std/[options, sets, strutils, tables, unittest]
import stardew_ps3/sim/[dialogue, model, rng]
import stardew_ps3/host/dialogue

proc seeded(): CompatRandom =
  initCompatRandom(424242)

suite "wave12 dialogue commands":
  var rng = seeded()

  test "$c chance: hit shows the next page and skips two, miss skips one":
    rng = seeded()
    let hit = interpretDialogue("$c 1.0#Yes#No", DialogueCommandContext(),
                                initTable[string, string](), rng)
    check hit.pages == @["Yes"]
    rng = seeded()
    let miss = interpretDialogue("$c 0.0#Yes#No", DialogueCommandContext(),
                                 initTable[string, string](), rng)
    check miss.pages == @["No"]

  test "$c draws from the passed stream":
    # 0.5 is the only chance vanilla defaults to; the seeded draw decides.
    rng = seeded()
    var expected = seeded()
    let want = expected.nextBool(0.5)
    let got = interpretDialogue("$c 0.5#A#B", DialogueCommandContext(),
                                initTable[string, string](), rng)
    check got.pages == (if want: @["A"] else: @["B"])

  test "$d branches on world state using the original string tail":
    var ctx = DialogueCommandContext(jojaMartAccessible: true)
    var r1 = seeded()
    check interpretDialogue("$d joja#AAA|BBB", ctx,
                            initTable[string, string](), r1).pages == @["AAA"]
    ctx.jojaMartAccessible = false
    var r2 = seeded()
    check interpretDialogue("$d joja#AAA|BBB", ctx,
                            initTable[string, string](), r2).pages == @["BBB"]
    # '#' is the separator when the tail has no '|'.
    var r3 = seeded()
    check interpretDialogue("$d cc#Yes|No",
                            DialogueCommandContext(communityCenterAccessible: true),
                            initTable[string, string](), r3).pages == @["Yes"]

  test "$query takes the true or false branch, unknown condition is false":
    let cond = proc(condition: string): bool = condition == "TEST"
    var ctx = DialogueCommandContext(query: cond)
    var r1 = seeded()
    check interpretDialogue("$query TEST#TRUE|FALSE", ctx,
                            initTable[string, string](), r1).pages == @["TRUE"]
    var r2 = seeded()
    check interpretDialogue("$query OTHER#TRUE|FALSE", ctx,
                            initTable[string, string](), r2).pages == @["FALSE"]
    # No evaluator: unknown, hence the false branch (GameStateQuery returns
    # false for an unsupported key rather than dropping the page).
    var r3 = seeded()
    check interpretDialogue("$query TEST#TRUE|FALSE", DialogueCommandContext(),
                            initTable[string, string](), r3).pages == @["FALSE"]

  test "$p shows the first alternative when answered, the last otherwise":
    var ctx = DialogueCommandContext()
    var r1 = seeded()
    check interpretDialogue("$p 42#First|Second", ctx,
                            initTable[string, string](), r1).pages == @["Second"]
    ctx.answers = toHashSet(["42"])
    var r2 = seeded()
    check interpretDialogue("$p 42#First|Second", ctx,
                            initTable[string, string](), r2).pages == @["First"]

  test "$q splices the speaker branch when answered, else stays interactive":
    let speaker = {"Greeting": "Hi#There"}.toTable
    var ctx = DialogueCommandContext(answers: toHashSet(["7"]))
    var r1 = seeded()
    let answered = interpretDialogue("$q 7/8 Greeting#Hello", ctx, speaker, r1)
    check answered.pages == @["Hi", "There"]
    var r2 = seeded()
    let open = interpretDialogue("$q 7/8 Greeting#Hello",
                                 DialogueCommandContext(), speaker, r2)
    check open.pages == @["Hello"]
    check open.interactive
    # $q only marks continuation when a page already exists.
    check not open.continued

  test "$r carries id, friendship, response key and the next page":
    var r = seeded()
    let script = interpretDialogue("$r id 25 ResponseKey#Reply text",
                                  DialogueCommandContext(),
                                  initTable[string, string](), r)
    check script.responses.len == 1
    let response = script.responses[0]
    check response.key == "id"
    check response.friendship == 25
    check response.text == "ResponseKey"
    check response.nextPage == "Reply text"
    check displayText(response) == "Reply text"
    check seenResponseId(response) == "id"
    check branchFor(response, {"ResponseKey": "Branch"}.toTable) == "Branch"

  test "$y adds the option page and pairs options with replies":
    var r = seeded()
    let script = interpretDialogue("$y 'NPC line_Option A_reply A_Option B_reply B'",
                                  DialogueCommandContext(),
                                  initTable[string, string](), r)
    check script.pages == @["NPC line"]
    check script.responses.len == 2
    check script.responses[0].text == "Option A"
    check script.responses[0].nextPage == "reply A"
    check displayText(script.responses[0]) == "Option A"
    check branchFor(script.responses[0], initTable[string, string]()) == "reply A"
    check script.quickResponses == @["reply A", "reply B"]

  test "$1 mail received skips three pages, absent queues the flag":
    var r1 = seeded()
    let has = interpretDialogue("#$1 Flag#NoMail#$e#WithMail",
                                DialogueCommandContext(mailReceived: toHashSet(["Flag"])),
                                initTable[string, string](), r1)
    check has.pages == @["WithMail"]
    var r2 = seeded()
    let missing = interpretDialogue("#$1 Flag#NoMail#$e#WithMail",
                                   DialogueCommandContext(),
                                   initTable[string, string](), r2)
    # The "Flag}" prefix of vanilla is a display-time side effect, not text.
    check missing.pages == @["NoMail"]
    check missing.mailsToAdd == @["Flag"]

  test "$t queues a timed topic and defaults to four days":
    var r1 = seeded()
    let d = interpretDialogue("$t topic", DialogueCommandContext(),
                              initTable[string, string](), r1)
    check d.timedTopics == @[(topic: "topic", days: 4)]
    var r2 = seeded()
    let e = interpretDialogue("$t topic 9", DialogueCommandContext(),
                              initTable[string, string](), r2)
    check e.timedTopics == @[(topic: "topic", days: 9)]

  test "$v records the event and its flags and stops the script":
    var r = seeded()
    let script = interpretDialogue("$v 123456 false false#Never shown",
                                  DialogueCommandContext(),
                                  initTable[string, string](), r)
    check script.eventId == "123456"
    check not script.eventCheckPreconditions
    check not script.eventCheckSeen
    check script.pages.len == 0
    var r2 = seeded()
    let defaults = interpretDialogue("$v 9", DialogueCommandContext(),
                                     initTable[string, string](), r2)
    check defaults.eventCheckPreconditions
    check defaults.eventCheckSeen

  test "$action is queued in page order":
    var r = seeded()
    let script = interpretDialogue("$action AddItem 72 1#Hi",
                                  DialogueCommandContext(),
                                  initTable[string, string](), r)
    check script.actions == @["AddItem 72 1"]
    check script.pages == @["Hi"]

  test "$b marks continuation without leaking the brace":
    var r = seeded()
    let script = interpretDialogue("One#$b#Two", DialogueCommandContext(),
                                  initTable[string, string](), r)
    check script.pages == @["One", "Two"]
    check script.continued
    for page in script.pages:
      check not page.contains("{")

  test "%noturn sets dontFaceFarmer and leaves the page clean":
    var r = seeded()
    let script = interpretDialogue("Hello%noturn there", DialogueCommandContext(),
                                  initTable[string, string](), r)
    check script.dontFaceFarmer
    check script.pages == @["Hello there"]

  test "$k drops the current and every following page":
    var r = seeded()
    let script = interpretDialogue("One#$k#Two", DialogueCommandContext(),
                                  initTable[string, string](), r)
    check script.pages == @["One"]

  test "'||' rotates by DaysPlayed / 7, not by RNG":
    var r = seeded()
    let script = interpretDialogue("AA||BB||CC",
                                  DialogueCommandContext(daysPlayed: 7),
                                  initTable[string, string](), r)
    check script.pages == @["BB"]

suite "wave12 dialogue tokens":
  test "%adj/%noun/%place come from the shared stream and advance it":
    let stream = DialogueRandom(rng: initCompatRandom(99))
    let ctx = DialogueContext(random: some(stream))
    let first = decorateLine("%adj %noun from %place", ctx)
    let second = decorateLine("%adj %noun from %place", ctx)
    check not first.contains('%')
    check first != second  # the ref stream advanced between pages
    check first.splitWhitespace()[0][0].isLowerAscii
    # Same seed, same sequence.
    let again = DialogueRandom(rng: initCompatRandom(99))
    let ctx2 = DialogueContext(random: some(again))
    check decorateLine("%adj %noun from %place", ctx2) == first

  test "random tokens stay verbatim without a stream":
    let ctx = DialogueContext()
    check decorateLine("%adj %noun %place", ctx) == "%adj %noun %place"

  test "%name is generated deterministically and never leaks":
    let stream = DialogueRandom(rng: initCompatRandom(2024))
    let ctx = DialogueContext(random: some(stream))
    let a = decorateLine("%name", ctx)
    let b = decorateLine("%name", ctx)
    check a.len > 0
    check not a.contains('%')
    check a != b or a.len >= 2
    let again = DialogueRandom(rng: initCompatRandom(2024))
    check decorateLine("%name", DialogueContext(random: some(again))) == a

  test "%revealtaste: explicit and compact forms are parsed and removed":
    let explicit = parseGiftReveals("I like it.%revealtaste:Emily:207 Done")
    check explicit.text == "I like it. Done"
    check explicit.reveals.len == 1
    check explicit.reveals[0].npc == "Emily"
    check explicit.reveals[0].itemId == "207"
    let compact = parseGiftReveals("Tasty.%revealtasteLewis258")
    check compact.text == "Tasty."
    check compact.reveals[0].npc == "Lewis"
    check compact.reveals[0].itemId == "258"
    let ctx = DialogueContext()
    check decorateLine("A%revealtaste:Emily:207 B", ctx) == "A B"

  test "emotion extraction follows checkEmotions' fixed order":
    let happy = takeEmotion("Hello$h there")
    check happy.text == "Hello there"
    check happy.emotion == "$h"
    # $h wins over a later numeric index.
    let both = takeEmotion("Hi$h$12")
    check both.emotion == "$h"
    let numeric = takeEmotion("Hi$12")
    check numeric.text == "Hi"
    check numeric.emotion == "$12"
    let none = takeEmotion("Plain text")
    check none.emotion == ""

  test "portrait index maps moods and numeric indices":
    check portraitIndex("$neutral") == 0
    check portraitIndex("$h") == 1
    check portraitIndex("$s") == 2
    check portraitIndex("$u") == 3
    check portraitIndex("$l") == 4
    check portraitIndex("$a") == 5
    check portraitIndex("$12") == 12
    check portraitIndex("bogus") == 0

suite "wave12 NPC relationship query":
  ## GameStateQuery.PLAYER_NPC_RELATIONSHIP IsMatch (GameStateQuery.cs:1561-
  ## 1614): types are OR-ed and roommate/married are exclusive.
  test "friendly matches the default status":
    check matchesRelationship(FriendshipState(), @["friendly"])
    check not matchesRelationship(FriendshipState(), @["dating"])

  test "roommate and married are exclusive":
    let spouse = FriendshipState(status: friendMarried)
    check matchesRelationship(spouse, @["married"])
    check not matchesRelationship(spouse, @["roommate"])
    let roommate = FriendshipState(status: friendMarried, roommateMarriage: true)
    check matchesRelationship(roommate, @["roommate"])
    check not matchesRelationship(roommate, @["married"])

  test "dating and engaged are distinct":
    check matchesRelationship(FriendshipState(status: friendDated), @["dating"])
    check not matchesRelationship(FriendshipState(status: friendDated), @["engaged"])
    check matchesRelationship(FriendshipState(status: friendEngaged), @["engaged"])

  test "a list of types is OR-ed":
    let spouse = FriendshipState(status: friendMarried)
    check matchesRelationship(spouse, @["roommate", "married"])
    check not matchesRelationship(spouse, @["roommate", "dating"])
