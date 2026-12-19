## Wave 4 lane NPC: friendship ceilings, changeFriendship multipliers,
## dialogue tokens/commands, schedule control commands and the NPCController
## waypoint puppet. Host-only; no assets required.

import std/[options, sets, strutils, tables, unittest]
import stardew_ps3/[save_xml]
import stardew_ps3/content/npc as npcdoc
import stardew_ps3/sim/[calendar, dialogue, gifting, items, marriage, model, npc, pathfind, rng]

suite "friendship ceilings (Utility.GetMaximumHeartsForCharacter)":
  test "ordinary villager caps at 10 hearts":
    check maxHeartsForCharacter(false, friendFriendly) == 10
    check maxFriendshipPoints(false, friendFriendly) == 2749

  test "a datable NPC caps at 8 hearts until dating":
    check maxHeartsForCharacter(true, friendFriendly) == 8
    check maxFriendshipPoints(true, friendFriendly) == 2249
    # Dating resets the ceiling to the base 10 hearts (Utility.cs:2415-2418).
    check maxHeartsForCharacter(true, friendDated) == 10
    check maxFriendshipPoints(true, friendDated) == 2749
    check maxHeartsForCharacter(true, friendEngaged) == 10

  test "the spouse goes to 14 hearts":
    check maxHeartsForCharacter(true, friendMarried) == 14
    check maxFriendshipPoints(true, friendMarried) == 3749
    check maxFriendshipPoints(false, friendMarried) == 3749

suite "changeFriendship multipliers":
  test "Book_Friendship multiplies positive amounts by 1.1":
    check changeFriendshipAmount(80, bookFriendship = true) == 88
    check changeFriendshipAmount(20, bookFriendship = true) == 22
    # Vanilla only multiplies positive amounts (Farmer.cs:5565).
    check changeFriendshipAmount(-20, bookFriendship = true) == -20

  test "the spouse multiplies by 0.66 after the book":
    check changeFriendshipAmount(80, spouse = true) == 52
    check changeFriendshipAmount(20, spouse = true) == 13
    # Order matters: (80 * 1.1) * 0.66 = 58, not (80 * 0.66) * 1.1 = 58 too,
    # but the truncation differs on other values, so pin the documented order.
    check changeFriendshipAmount(80, spouse = true, bookFriendship = true) == 58
    check changeFriendshipAmount(-40, spouse = true) == -40

  test "applyFriendshipChange clamps to the character ceiling and zero":
    var datable = FriendshipState(points: 2200)
    check applyFriendshipChange(datable, 80, datable = true) == 2249
    var spouse = FriendshipState(points: 3700, status: friendMarried)
    check applyFriendshipChange(spouse, 80) == 3749
    var low = FriendshipState(points: 10)
    check applyFriendshipChange(low, -40) == 0

suite "conversation and gifts use the real ceiling":
  test "first talk clamps at the datable ceiling":
    let near = FriendshipState(points: 2240)
    let updated = conversationFriendship(near, datable = true)
    check updated.points == 2249
    check updated.talkedToToday

  test "spouse conversation applies the 0.66 multiplier":
    let spouse = FriendshipState(points: 0, status: friendMarried)
    check conversationFriendship(spouse).points == 13

  proc loveTable(): GiftTable =
    result = emptyGiftTable()
    result.npcs["Abigail"] = GiftTastes(loves: @["66"])

  test "gift to a spouse halves and then applies 0.66":
    var friendship = FriendshipState(status: friendMarried)
    let outcome = receiveGift(friendship, loveTable(), "Abigail",
                              initItemStack("Object", "66", 1), spouse = true)
    check outcome.accepted
    # 80 love / 2 (birthday-style spouse halving in receiveGift) = 40,
    # then Farmer.changeFriendship's 0.66 => 26.
    check outcome.points == 26
    check outcome.newPoints == 26

  test "a book multiplies a love gift to 88":
    var friendship = FriendshipState()
    let outcome = receiveGift(friendship, loveTable(), "Abigail",
                              initItemStack("Object", "66", 1),
                              bookFriendship = true)
    check outcome.points == 88

  test "a datable NPC's friendship gift stops at 2249":
    var friendship = FriendshipState(points: 2200)
    discard receiveGift(friendship, loveTable(), "Abigail",
                        initItemStack("Object", "66", 1), datable = true)
    check friendship.points == 2249

suite "daily dialogue tokens":
  proc ctx(): DialogueContext =
    DialogueContext(
      playerName: "Fisher", farmName: "Sunrise", favoriteThing: "Rain",
      spouseName: "Penny", kid1: "Will", kid2: "Rose", petName: "Miso",
      female: false, timeOfDay: 900, locationName: "Town", season: "spring",
      year: 3, samBandName: "The Alfalfas", elliottBookName: "Planet Yazzo")

  test "%time renders the vanilla 12-hour clock, not a bucket":
    check formatTimeOfDay(900) == "9:00 am"
    check formatTimeOfDay(1130) == "11:30 am"
    check formatTimeOfDay(1200) == "12:00 pm"
    check formatTimeOfDay(1305) == "1:05 pm"
    check formatTimeOfDay(2400) == "12:00 am"

  test "player, farm, favorite, spouse, kids, pet, band and book":
    let line = decorateLine(
      "@ of %farm loves %favorite. %spouse watches %kid1 and %kid2 with %pet, " &
      "listening to %band and reading %book in %season of year %year.", ctx())
    check line ==
      "Fisher of Sunrise loves Rain. Penny watches Will and Rose with Miso, " &
      "listening to The Alfalfas and reading Planet Yazzo in Spring of year 3."

  test "%firstnameletter takes the first half of the name":
    check decorateLine("%firstnameletter", ctx()) == "Fis"

  test "%fork disappears and %time substitutes":
    check decorateLine("Hi%fork at %time", ctx()) == "Hi at 9:00 am"

  test "every gendered block is applied, not just the first":
    var female = ctx()
    female.female = true
    check decorateLine("${he^she}$ and ${his^her}$", female) == "she and her"
    check decorateLine("${he^she}$ and ${his^her}$", ctx()) == "he and his"

  test "unknown tokens stay visible instead of vanishing":
    check decorateLine("%adj %noun", ctx()) == "%adj %noun"

suite "dialogue command interpreter":
  proc run(raw: string, ctx: DialogueCommandContext,
           lines: Table[string, string] = initTable[string, string](),
           seed: int = 1): DialogueScript =
    var random = initCompatRandom(int32(seed))
    interpretDialogue(raw, ctx, lines, random)

  test "$c shows the next page on a hit and skips it on a miss":
    let script = run("$c 1.0#Shown#After", DialogueCommandContext())
    check script.pages == @["Shown"]
    let miss = run("$c 0.0#Hidden#Next", DialogueCommandContext())
    check miss.pages == @["Next"]

  test "$d kent branches on the year":
    check run("$d kent#YearTwo#YearOne", DialogueCommandContext(year: 2)).pages ==
      @["YearTwo"]
    check run("$d kent#YearTwo#YearOne", DialogueCommandContext(year: 1)).pages ==
      @["YearOne"]

  test "$d joja/cc/bus read the supplied flags":
    check run("$d joja#Open#Closed",
              DialogueCommandContext(jojaMartAccessible: true)).pages == @["Open"]
    check run("$d cc#Done#Todo",
              DialogueCommandContext(communityCenterAccessible: false)).pages ==
      @["Todo"]
    check run("$d bus#Riding#Walking",
              DialogueCommandContext(hasCcVaultMail: true)).pages == @["Riding"]

  test "$y splits the line and its quick responses":
    let script = run("$y 'Hello there_yes_Great!_no_Maybe later'",
                     DialogueCommandContext())
    check script.pages == @["Hello there"]
    check script.interactive
    check script.responses.len == 2
    check script.responses[0].key == "quickResponse1"
    check script.responses[0].hotkey == -1
    check script.responses[0].text == "yes"
    check script.responses[0].nextPage == "Great!"
    check script.responses[1].key == "quickResponse3"
    check script.quickResponses == @["Great!", "Maybe later"]

  test "$r registers a response and consumes its reply page":
    let script = run("$r Key 2 Pick me#Reply text", DialogueCommandContext())
    check script.responses.len == 1
    check script.responses[0].key == "Key"
    check script.responses[0].hotkey == 2
    check script.responses[0].text == "Pick"
    check script.responses[0].nextPage == "Reply text"
    check script.pages.len == 0

  test "$p picks the first alternative when a listed answer exists":
    var answers = initHashSet[string]()
    answers.incl "a"
    # The alternatives live on the page AFTER $p, split by '|'
    # (Dialogue.cs:1060-1076).
    let hit = run("$p a b#First|Fallback", DialogueCommandContext(answers: answers))
    check hit.pages == @["First"]
    let miss = run("$p a b#First|Fallback", DialogueCommandContext())
    check miss.pages == @["Fallback"]

  test "$q jumps into the speaker sheet when the answer was seen":
    var answers = initHashSet[string]()
    answers.incl "k"
    let lines = {"other": "Jumped#Page two"}.toTable
    let script = run("$q k/null#Before#$q k other", DialogueCommandContext(answers: answers),
                     lines)
    # Wave 12: the "{" vanilla appends is a continuation marker stripped before
    # display (Dialogue.cs:830-839, :1497-1502); the script now carries it as
    # script.continued instead of leaking the brace into the page text.
    check script.pages == @["Before", "Jumped", "Page two"]
    check script.continued
    let unseen = run("$q k other", DialogueCommandContext(), lines)
    check unseen.interactive
    check unseen.pages.len == 0

  test "$1 follows mail, $b joins pages and $k truncates":
    var mail = initHashSet[string]()
    mail.incl "flag"
    # $1 skips three pages when the mail is present and shows the fourth
    # (Dialogue.cs:672-692); otherwise it prefixes the next page with the flag.
    let withMail = run("$1 flag#A#B#C", DialogueCommandContext(mailReceived: mail))
    check withMail.pages == @["C"]
    let without = run("$1 flag#A#B#C", DialogueCommandContext())
    # Wave 12: vanilla prefixes "flag}" only so display-time code can add the
    # mail and strip it (Dialogue.cs:947-960). The port records the flag and
    # shows the clean page.
    check without.pages == @["A"]
    check without.mailsToAdd == @["flag"]
    let continued = run("One#$b#Two", DialogueCommandContext())
    check continued.pages == @["One", "Two"]
    check continued.continued
    check run("One#$k#Two", DialogueCommandContext()).pages == @["One"]

  test "$t queues a timed topic with the vanilla default of 4 days":
    let script = run("$t topic#$t other 7", DialogueCommandContext())
    check script.timedTopics == @[(topic: "topic", days: 4),
                                  (topic: "other", days: 7)]

  test "$v records the event id and stops":
    let script = run("Before#$v 12345#$v 678#After", DialogueCommandContext())
    check script.pages == @["Before"]
    check script.eventId == "12345"

suite "schedule control commands":
  proc scripts(): Table[string, string] =
    {
      "spring": "900 Town 5 5 2/winter_GOTO",
      "summer": "GOTO fall",
      "fall": "1000 Town 6 6 2",
      "winter": "1100 Town 7 7 2"
    }.toTable

  test "GOTO season uses the current season and falls back to spring":
    let summer = parseScheduleScript("summer", "GOTO season", scripts(),
                                     ScheduleContext(seasonKey: "summer"))
    check summer.entries.len == 1
    check summer.entries[0].time == 1000   # summer -> fall
    # No "monsoon" key at all: the first-command branch falls back to spring.
    let unknown = parseScheduleScript("x", "GOTO season", scripts(),
                                      ScheduleContext(seasonKey: "monsoon"))
    check unknown.entries.len == 1
    check unknown.entries[0].time == 900

  test "GOTO no_schedule stops the NPC":
    # Vanilla checks no_schedule in the post-NOT/MAIL GOTO branch
    # (NPC.cs:5542-5562); a leading GOTO falls back to spring first.
    let parsed = parseScheduleScript("x", "NOT friendship Abigail 1/GOTO no_schedule",
                                     scripts(), ScheduleContext(seasonKey: "spring"))
    check parsed.noSchedule
    check parsed.entries.len == 0

  test "MAIL skips the MAIL/GOTO pair only when the flag is set":
    let all = {"spring": "900 Town 5 5 2",
               "special": "1200 Town 8 8 2"}.toTable
    const raw = "MAIL flag/GOTO special/1300 Town 9 9 2"
    var mail = initHashSet[string]()
    let without = parseScheduleScript("x", raw, all, ScheduleContext(mailReceived: mail))
    # Flag absent: MAIL is skipped, the GOTO runs.
    check without.entries.len == 1
    check without.entries[0].time == 1200
    mail.incl "flag"
    let withFlag = parseScheduleScript("x", raw, all, ScheduleContext(mailReceived: mail))
    # Flag present: MAIL and the GOTO are skipped, the literal entry remains.
    check withFlag.entries.len == 1
    check withFlag.entries[0].time == 1300

  test "NOT friendship below the threshold keeps the schedule":
    let all = {"spring": "900 Town 5 5 2"}.toTable
    const raw = "NOT friendship Abigail 4/1000 Town 6 6 2"
    var hearts = initTable[string, int]()
    hearts["Abigail"] = 2
    let low = parseScheduleScript("x", raw, all, ScheduleContext(friendshipHearts: hearts))
    check low.entries.len == 1
    check low.entries[0].time == 1000
    hearts["Abigail"] = 6
    let high = parseScheduleScript("x", raw, all, ScheduleContext(friendshipHearts: hearts))
    check high.entries.len == 1
    check high.entries[0].time == 900   # redirected to spring

  test "bed targets the BusStop when married and default/spring otherwise":
    let all = {"default": "900 Town 3 4 1/2100 Town 5 6 2"}.toTable
    let married = parseScheduleScript("x", "2200 bed", all,
                                      ScheduleContext(married: true))
    check married.entries.len == 1
    check married.entries[0].locationName == "BusStop"
    check (married.entries[0].tileX, married.entries[0].tileY) == (9, 23)
    check married.entries[0].facing == 3
    check married.entries[0].behavior == "sleep"
    let single = parseScheduleScript("x", "2200 bed", all,
                                     ScheduleContext(married: false))
    check single.entries.len == 1
    check single.entries[0].locationName == "Town"
    check (single.entries[0].tileX, single.entries[0].tileY) == (5, 6)
    # No default/spring script: the NPC's defaultMap/Position wins.
    let fallback = parseScheduleScript("x", "2200 bed", initTable[string, string](),
      ScheduleContext(defaultMap: "FarmHouse", defaultX: 4, defaultY: 8))
    check fallback.entries.len == 1
    check fallback.entries[0].locationName == "FarmHouse"
    check (fallback.entries[0].tileX, fallback.entries[0].tileY) == (4, 8)

suite "NPCController waypoint puppet":
  proc entity(): NpcEntity =
    result = newNpcEntity(CharacterData(name: "Actor"), ParsedSchedule())
    result.snapToTile(10, 10)

  test "walks one tile per waypoint at two pixels per frame":
    let npc = entity()
    let controller = newNpcWaypointController(npc, @[Point(x: 1, y: 0)])
    check controller.targetX == float32(10 * 64 + 64)
    var frames = 0
    while not controller.update(16):
      inc frames
      check frames < 64
    check (npc.standingTileX, npc.standingTileY) == (11, 10)
    check controller.finished

  test "a diagonal waypoint pauses instead of moving":
    let npc = entity()
    let controller = newNpcWaypointController(npc, @[Point(x: 1, y: 1)])
    check controller.pauseTime == 1
    check npc.facing == 1 mod 4
    # The pause is CurrentPathY milliseconds (NPCController.cs:92-97), so a
    # 16 ms tick expires it immediately: the puppet never moves and the path
    # (one waypoint) ends. That is vanilla's exact behavior, odd as it looks.
    check controller.update(16)
    check controller.finished
    check (npc.standingTileX, npc.standingTileY) == (10, 10)

  test "loop restarts the path and destroyAtNextTurn ends it":
    let npc = entity()
    let controller = newNpcWaypointController(npc, @[Point(x: 1, y: 0)], loop = true)
    for _ in 0 ..< 40:
      discard controller.update(16)
    check not controller.finished
    check controller.pathIndex == 0
    let oneShot = newNpcWaypointController(entity(), @[Point(x: 1, y: 0)])
    oneShot.destroyAtNextCrossroad()
    for _ in 0 ..< 40:
      discard oneShot.update(16)
    check oneShot.finished

suite "friendship save fields round-trip":
  const fixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><friendshipData><item><key><string>Penny</string></key><value><Friendship><Points>100</Points><GiftsThisWeek>0</GiftsThisWeek><GiftsToday>0</GiftsToday><TalkedToToday>false</TalkedToToday><ProposalRejected>false</ProposalRejected><Status>Dating</Status><Proposer>0</Proposer><RoommateMarriage>false</RoommateMarriage><custom note="keep">preserved</custom></Friendship></value></item></friendshipData></player><locations /></SaveGame>"""

  test "the scalar marriage fields load into the typed state":
    let save = loadSaveXml(fixture)
    let penny = save.state.friendships["Penny"]
    check penny.status == friendDated
    check penny.proposalRejected == false
    check penny.proposer == 0
    check penny.roommateMarriage == false

  test "changing one field edits only that node and keeps the rest":
    var save = loadSaveXml(fixture)
    save.state.friendships["Penny"].proposalRejected = true
    save.state.friendships["Penny"].proposer = 123'i64
    save.state.friendships["Penny"].roommateMarriage = true
    let xml = save.toXml()
    check xml.contains("<ProposalRejected>true</ProposalRejected>")
    check xml.contains("<Proposer>123</Proposer>")
    check xml.contains("<RoommateMarriage>true</RoommateMarriage>")
    check xml.contains("<custom note=\"keep\">preserved</custom>")

  test "an untouched save still round-trips byte-for-byte":
    let save = loadSaveXml(fixture)
    check save.toXml() == fixture

suite "friendship WorldDate fields":
  const dateFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><friendshipData><item><key><string>Penny</string></key><value><Friendship><Points>100</Points><GiftsThisWeek>0</GiftsThisWeek><GiftsToday>0</GiftsToday><TalkedToToday>false</TalkedToToday><ProposalRejected>false</ProposalRejected><Status>Married</Status><WeddingDate><Year>1</Year><Season>spring</Season><DayOfMonth>5</DayOfMonth></WeddingDate><Proposer>0</Proposer><RoommateMarriage>false</RoommateMarriage></Friendship></value></item></friendshipData></player><locations /></SaveGame>"""

  test "WeddingDate parses and derives DaysMarried/Countdown":
    let save = loadSaveXml(dateFixture)
    let penny = save.state.friendships["Penny"]
    check penny.weddingDate.isSome
    check penny.weddingDate.get == GameDate(day: 5, season: Spring, year: 1)
    let today = GameDate(day: 10, season: Spring, year: 1)
    check daysMarried(penny.weddingDate, today) == 5
    check countdownToWedding(penny.weddingDate, today) == 0
    let before = GameDate(day: 1, season: Spring, year: 1)
    check daysMarried(penny.weddingDate, before) == 0
    check countdownToWedding(penny.weddingDate, before) == 4
    check daysUntilBirthing(none(GameDate), today) == -1

  test "editing a WeddingDate touches only its children":
    var save = loadSaveXml(dateFixture)
    save.state.friendships["Penny"].weddingDate =
      some(GameDate(day: 20, season: Summer, year: 2))
    let xml = save.toXml()
    check xml.contains("<WeddingDate><Year>2</Year><Season>summer</Season><DayOfMonth>20</DayOfMonth></WeddingDate>")
    check xml.contains("<Status>Married</Status>")

  test "an untouched date save round-trips byte-for-byte":
    let save = loadSaveXml(dateFixture)
    check save.toXml() == dateFixture
