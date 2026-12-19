## Wave 9 lane FAMILIA2: wedding ceremony, spouse room placement, child/pet
## state, the Yes/No farm-event prompt and married dialogue.
##
## Host-only: no PS3 toolchain and no staged assets are required.

import std/[options, strutils, tables, unittest]
import stardew_ps3/sim/[calendar, children, dialogue, event_script, marriage,
                       model, pets, rng, world]
import stardew_ps3/content/[data, map]
import stardew_ps3/render/scene
import stardew_ps3/save_xml
import stardew_ps3/ui/question_ui

suite "wave9 familia: spouse room":
  test "placement follows FarmHouse.GetSpouseRoomCorner":
    # FarmHouse.cs:1976-1988: no map property in the port, so the defaults
    # apply: upgrade 1 -> (29,1), any other non-zero -> (50,20).
    let none0 = spouseRoomPlacement(0)
    check not none0.available
    check none0.spotX == -1000 and none0.spotY == -1000  # FarmHouse.cs:584-590
    let one = spouseRoomPlacement(1)
    check one.available
    check (one.cornerX, one.cornerY) == (29, 1)
    check (one.spotX, one.spotY) == (32, 5)              # corner + (3,4)
    let two = spouseRoomPlacement(2)
    check two.available
    check (two.cornerX, two.cornerY) == (50, 20)
    check (two.spotX, two.spotY) == (53, 24)

suite "wave9 familia: wedding ceremony":
  test "due only on the wedding date with a spouse":
    var state = initGameSave()
    state.date = initGameDate(13, Spring, 1)
    state.farmer.spouse = "Penny"
    state.friendships["Penny"] = FriendshipState(
      status: friendMarried, weddingDate: some(state.date))
    check weddingCeremonyDue(state)
    state.date = initGameDate(14, Spring, 1)
    check not weddingCeremonyDue(state)
    state.farmer.spouse = ""
    state.date = initGameDate(13, Spring, 1)
    check not weddingCeremonyDue(state)
    check weddingCeremonyKey(state) == ""

  test "the ceremony latch is per spouse and day":
    var state = initGameSave()
    state.date = initGameDate(13, Spring, 1)
    state.farmer.spouse = "Penny"
    let day13 = weddingCeremonyKey(state)
    check day13.len > 0
    state.date = initGameDate(14, Spring, 1)
    check weddingCeremonyKey(state) != day13

  test "the reduced ceremony script is a valid event with an end":
    # Header is music/camera/farmer spawn (Event.cs:5026-5115); the VM parses
    # the same shape as a festival script.
    let script = weddingCeremonyScript("Penny")
    let parsed = parseFestivalScript(script)
    check parsed.music == "wedding"
    check parsed.camera == "-1000 -1000"
    check parsed.characters == "farmer 5 10 0"
    var hasLewis, hasSpouse, hasEnd, hasMusic = false
    for command in parsed.commands:
      case command.kind
      of ecWarp:
        if command.args.len > 1 and command.args[1] == "Lewis": hasLewis = true
        if command.args.len > 1 and command.args[1] == "Penny": hasSpouse = true
      of ecPlayMusic: hasMusic = true
      of ecEnd: hasEnd = true
      else: discard
    check hasLewis and hasSpouse and hasMusic and hasEnd

  test "processWeddingDay marries the engaged partner once":
    var state = initGameSave()
    state.date = initGameDate(13, Spring, 1)
    state.friendships["Penny"] = FriendshipState(
      status: friendEngaged, weddingDate: some(state.date))
    check processWeddingDay(state) == some("Penny")
    check state.farmer.spouse == "Penny"
    check state.friendships["Penny"].status == friendMarried
    check processWeddingDay(state).isNone

suite "wave9 familia: children and pets":
  test "the question schedules a birth 14 days out":
    var state = initGameSave()
    state.date = initGameDate(5, Spring, 1)
    state.farmer.spouse = "Penny"
    check answerChildQuestion(state, accepted = true, state.date)
    let friendship = state.friendships["Penny"]
    check friendship.nextBirthingDate.isSome
    check daysUntilBirthing(friendship.nextBirthingDate, state.date) == 14
    var untouched = initGameSave()
    check not answerChildQuestion(untouched, accepted = false,
                                  initGameDate(5, Spring, 1))

  test "the question text has pregnancy and adoption forms":
    check childQuestionText("Penny", adoption = false).contains("child")
    check childQuestionText("Penny", adoption = true).contains("adopt")
    check childQuestionText("", adoption = false).contains("your spouse")

  test "child sprite keys follow Child.reloadSprite":
    # Child.cs:107-131: Baby until stage 2, then Toddler[_girl][_dark].
    check childSpriteKey(ChildState(ageStage: ChildNewborn, isMale: true)) ==
      "Baby"
    check childSpriteKey(ChildState(ageStage: ChildBaby,
                                    darkSkinned: true)) == "Baby_dark"
    check childSpriteKey(ChildState(ageStage: ChildCrawler, isMale: true)) ==
      "Toddler"
    check childSpriteKey(ChildState(ageStage: ChildToddler,
                                    isMale: false)) == "Toddler_girl"

  test "only crawlers walk, and only into passable bounds":
    var baby = ChildState(ageStage: ChildNewborn, positionX: 320,
                          positionY: 320)
    var rng = initCompatRandom(1)
    check not wanderChild(baby, rng, proc(tx, ty: int): bool = true,
                          0, 10, 0, 10)
    check baby.positionX == 320
    var crawler = ChildState(ageStage: ChildCrawler, positionX: 2 * 64,
                             positionY: 2 * 64)
    discard wanderChild(crawler, rng, proc(tx, ty: int): bool = false,
                        0, 10, 0, 10)
    check crawler.positionX == 2 * 64 and crawler.positionY == 2 * 64
    for _ in 0 ..< 40:
      discard wanderChild(crawler, rng, proc(tx, ty: int): bool = true,
                          2, 3, 2, 3)
      check int(crawler.positionX / 64.0) in 2 .. 3
      check int(crawler.positionY / 64.0) in 2 .. 3

  test "the pet wanders inside the room":
    var pet = PetState(petType: PetTypeCat, tileX: 2, tileY: 2)
    var rng = initCompatRandom(7)
    for _ in 0 ..< 40:
      discard pets.wander(pet, rng, proc(tx, ty: int): bool = true,
                          1, 3, 1, 3)
      check pet.tileX in 1 .. 3
      check pet.tileY in 1 .. 3

suite "wave9 familia: Yes/No prompt":
  test "the first option is Yes and the D-pad toggles":
    var prompt = openQuestion(qkChildBirth, "Have a child?")
    check prompt.choice == qcYes
    check questionNavDelta(false, false, false, false) == 0
    check questionNavDelta(true, false, false, false) == -1
    check questionNavDelta(true, true, false, false) == -1
    prompt.choice = toggleQuestionChoice(prompt.choice)
    check prompt.choice == qcNo
    prompt.choice = toggleQuestionChoice(prompt.choice)
    check prompt.choice == qcYes

  test "Cross confirms the highlighted answer and Circle cancels":
    let prompt = openQuestion(qkChildBirth, "Have a child?")
    check questionAction(prompt, confirm = false, cancel = false) == qaNone
    check questionAction(prompt, confirm = true, cancel = false) == qaAccept
    check questionAction(prompt, confirm = false, cancel = true) == qaDecline
    # Circle wins over a same-frame Cross, like the bed prompt.
    check questionAction(prompt, confirm = true, cancel = true) == qaDecline
    var noPrompt = prompt
    noPrompt.choice = qcNo
    check questionAction(noPrompt, confirm = true, cancel = false) ==
      qaDecline
    var closed = prompt
    closed.open = false
    check questionAction(closed, confirm = true, cancel = false) == qaNone

suite "wave9 familia: married dialogue":
  test "the spouses' active event keys come first":
    check marriedDialogueKeys("Penny") == @["married_Penny", "married"]
    check marriedDialogueKeys("Penny", twice = true) ==
      @["married_Penny", "married_twice"]
    check marriedDialogueKeys("") == @["married"]

  test "resolveLine prefers married_Penny over the daily ladder":
    let sheet = toTable({
      "married_Penny": "Good morning, love.$h",
      "married": "Married life is good.",
      "Mon": "A normal Monday."
    })
    let ctx = DialogueContext(playerName: "Lin", spouseName: "Penny",
                              daysPlayed: 8)
    check resolveLine(sheet, ctx, dayOfMonth = 1).get == "Good morning, love."

  test "%spouse, %kid1, %kid2 and %pet are substituted":
    let ctx = DialogueContext(playerName: "Lin", spouseName: "Penny",
                              kid1: "Will", kid2: "Rose", petName: "Miso")
    let line = decorateLine("%spouse, %kid1 and %kid2 are playing with %pet.",
                            ctx)
    check line == "Penny, Will and Rose are playing with Miso."

suite "wave9 familia: save round-trip":
  const noDateFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><friendshipData><item><key><string>Penny</string></key><value><Friendship><Points>100</Points><GiftsThisWeek>0</GiftsThisWeek><GiftsToday>0</GiftsToday><TalkedToToday>false</TalkedToToday><ProposalRejected>false</ProposalRejected><Status>Married</Status><Proposer>0</Proposer><RoommateMarriage>false</RoommateMarriage></Friendship></value></item></friendshipData></player><locations /></SaveGame>"""

  test "an untouched save still round-trips byte-for-byte":
    let save = loadSaveXml(noDateFixture)
    check save.toXml() == noDateFixture

  test "a newly scheduled birth writes a NextBirthingDate node":
    var save = loadSaveXml(noDateFixture)
    save.state.friendships["Penny"].nextBirthingDate =
      some(GameDate(day: 19, season: Spring, year: 1))
    let xml = save.toXml()
    check xml.contains("<NextBirthingDate><Year>1</Year><Season>spring</Season><DayOfMonth>19</DayOfMonth></NextBirthingDate>")
    check xml.contains("<Status>Married</Status>")

  test "a new engagement date is persisted too":
    var save = loadSaveXml(noDateFixture)
    save.state.friendships["Penny"].weddingDate =
      some(GameDate(day: 3, season: Summer, year: 2))
    let xml = save.toXml()
    check xml.contains("<WeddingDate><Year>2</Year><Season>summer</Season><DayOfMonth>3</DayOfMonth></WeddingDate>")

suite "wave9 familia: render fallback":
  const flatMap = """{
    "format": "sdv-map-1", "width": 4, "height": 4,
    "tileWidth": 64, "tileHeight": 64, "properties": {},
    "tileSheets": [{"id": "sheet", "image": "test", "sheetWidth": 1,
      "sheetHeight": 1, "tileWidth": 16, "tileHeight": 16, "tileCount": 2,
      "tileProperties": {}}],
    "layers": [{"id": "Back", "width": 4, "height": 4, "properties": {},
      "tiles": [0,0,0,0, 0,0,0,0, 0,0,0,0, 0,0,0,0]}]
  }"""

  test "children and pets are drawn as silhouettes when their art is absent":
    var world = newFarmWorld(loadMapFromString(flatMap), initGameSave(),
                             ContentData(), 1)
    world.state.farmer.positionX = 64
    world.state.farmer.positionY = 64
    var view = FarmView()
    view.buildFarmScene(
      world, 1280, 720, showFarmFeatures = false, showBuildings = false,
      showFurniture = false,
      children = @[ChildDrawInfo(tileX: 1, tileY: 1, color: 0xFF112233'u32)],
      pets = @[PetDrawInfo(tileX: 2, tileY: 2, color: 0xFF445566'u32)],
      showHud = false)
    var fills: seq[SceneQuad] = @[]
    for quad in view.quads:
      if quad.kind == quadFill:
        fills.add quad
    # One child = body + head, one pet = body + head.
    check fills.len == 4
    check fills[0].color == 0xFF112233'u32
    check fills[1].color == 0xFFF3D2B0'u32
    check fills[2].color == 0xFF445566'u32
