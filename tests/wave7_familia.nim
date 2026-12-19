## Wave 7 lane FAMILIA: marriage day, children and the farm pet.
##
## Host-only checks. The save round-trip fixture carries <spouse>, the
## FarmHouse crib and one Child + one Pet character, so the byte-preserving
## contract and the typed mutations are both exercised.

import std/[options, strutils, tables, unittest]
import stardew_ps3/[save_xml]
import stardew_ps3/sim/[calendar, children, dialogue, marriage, model, pets, rng]

const familyFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>2</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><spouse>Abigail</spouse><items><Item xsi:nil="true" /><Item xsi:nil="true" /></items><friendshipData><item><key><string>Abigail</string></key><value><Friendship><Points>2500</Points><GiftsThisWeek>0</GiftsThisWeek><GiftsToday>0</GiftsToday><TalkedToToday>false</TalkedToToday><ProposalRejected>false</ProposalRejected><Status>Married</Status><Proposer>0</Proposer><RoommateMarriage>false</RoommateMarriage></Friendship></value></item></friendshipData></player><locations><GameLocation xsi:type="FarmHouse"><name>FarmHouse</name><cribStyle>1</cribStyle><characters><NPC xsi:type="Child"><name>Kiddo</name><age>1</age><gender>Female</gender><daysOld>14</daysOld><idOfParent>7</idOfParent><darkSkinned>false</darkSkinned><customChildField note="keep">preserved</customChildField><Position><X>100</X><Y>200</Y></Position></NPC><NPC xsi:type="Pet"><name>Miso</name><petType>Cat</petType><whichBreed>0</whichBreed><friendshipTowardFarmer>100</friendshipTowardFarmer><FacingDirection>2</FacingDirection><Position><X>320</X><Y>640</Y></Position></NPC></characters></GameLocation></locations></SaveGame>"""

suite "wave7 familia":
  test "child age stages follow Child.cs thresholds":
    check stageFor(0) == csNewborn
    check stageFor(12) == csNewborn
    check stageFor(13) == csBaby
    check stageFor(26) == csBaby
    check stageFor(27) == csCrawler
    check stageFor(54) == csCrawler
    check stageFor(55) == csToddler
    check stageAge(csToddler) == ChildToddler
    check isInCrib(31, 13)
    check not isInCrib(20, 13)

  test "children age one day and report stage milestones":
    var kids = @[ChildState(name: "A", daysOld: 12, ageStage: ChildNewborn),
                 ChildState(name: "B", daysOld: 54, ageStage: ChildCrawler)]
    let grown = dayUpdate(kids)
    check kids[0].daysOld == 13
    check kids[0].ageStage == ChildBaby
    check kids[1].daysOld == 55
    check kids[1].ageStage == ChildToddler
    check grown == @[0, 1]

  test "second child gender is the opposite of the first":
    var rng = initCompatRandom(1)
    let first = genderForBirth(@[], rng)
    check genderForBirth(@[ChildState(isMale: first)], rng) == (not first)

  test "birth is scheduled 14 days ahead and clears on delivery":
    var state = initGameSave()
    state.date = initGameDate(3, Spring, 2)
    state.farmer.spouse = "Abigail"
    state.farmer.cribStyle = 1
    state.farmer.houseUpgradeLevel = 2
    state.friendships["Abigail"] = FriendshipState(
      status: friendMarried, weddingDate: some(initGameDate(20, Spring, 1)),
      points: 2500)
    check canAskForChild(state, 10)
    scheduleBirth(state, state.date)
    check state.friendships["Abigail"].nextBirthingDate.get.day == 17
    # The date is 14 days ahead, so it is not due on the same day.
    check not birthDue(state)
    state.date = initGameDate(17, Spring, 2)
    check birthDue(state)
    var rng = initCompatRandom(2)
    check birthChild(state, rng, "Bea")
    check state.farmer.children.len == 1
    check state.farmer.children[0].name == "Bea"
    check state.farmer.children[0].ageStage == ChildNewborn
    check state.friendships["Abigail"].nextBirthingDate.isNone

  test "marriage day completes the engagement and records the spouse":
    var state = initGameSave()
    state.date = initGameDate(5, Spring, 1)
    state.friendships["Penny"] = FriendshipState(
      status: friendEngaged, points: 2500,
      weddingDate: some(initGameDate(5, Spring, 1)))
    let married = processWeddingDay(state)
    check married == some("Penny")
    check state.farmer.spouse == "Penny"
    check state.friendships["Penny"].status == friendMarried
    check state.friendships["Penny"].weddingDate == some(state.date)
    check processWeddingDay(state).isNone

  test "married_* dialogue key wins and tokens substitute":
    var lines = initTable[string, string]()
    lines["married_Abigail"] = "Hi %spouse, %kid1 and %pet"
    lines["spring_Mon"] = "plain"
    let ctx = DialogueContext(playerName: "Lin", farmName: "Sunny",
                              spouseName: "Abigail", kid1: "Bea",
                              petName: "Miso", season: "spring", year: 1,
                              hearts: 10)
    let line = resolveLine(lines, ctx, 5)
    check line == some("Hi Abigail, Bea and Miso")

  test "pet adoption, friendship and wander are deterministic":
    var pet: Option[PetState]
    check canAdoptPet(2, false, false)
    check not canAdoptPet(1, false, false)
    check adoptPet(pet, PetTypeCat, "0", "Miso", 5, 5)
    check not adoptPet(pet, PetTypeDog, "0", "Rex", 6, 6)
    check pet.get.friendship == 0
    var petState = pet.get
    check petState.dayUpdate(bowlWatered = true) == PetWateredGain
    check petState.friendship == PetWateredGain
    petState.friendship = 100
    check petState.dayUpdate(bowlWatered = false) == -PetDryLoss
    pet = some(petState)
    var rng = initCompatRandom(3)
    var moved = false
    for _ in 0 ..< 20:
      moved = moved or wander(petState, rng,
                              proc(tx, ty: int): bool = true,
                              0, 10, 0, 10)
    check moved

  test "family save round-trips byte-for-byte":
    let save = loadSaveXml(familyFixture)
    check save.state.farmer.spouse == "Abigail"
    check save.state.farmer.cribStyle == 1
    check save.state.farmer.children.len == 1
    check save.state.farmer.children[0].name == "Kiddo"
    check save.state.farmer.children[0].daysOld == 14
    check save.state.farmer.pet.isSome
    check save.state.farmer.pet.get.petType == "Cat"
    check save.state.farmer.pet.get.friendship == 100
    check save.toXml() == familyFixture

  test "family mutations edit only their own fields":
    let save = loadSaveXml(familyFixture)
    save.state.farmer.spouse = "Penny"
    save.state.farmer.children[0].daysOld = 27
    save.state.farmer.children[0].ageStage = ChildCrawler
    var pet = save.state.farmer.pet.get
    pet.friendship = 130
    save.state.farmer.pet = some(pet)
    save.state.farmer.children.add ChildState(
      name: "Bo", daysOld: 0, ageStage: ChildNewborn, isMale: true,
      positionX: 1024, positionY: 232)
    let written = save.toXml()
    check "<spouse>Penny</spouse>" in written
    check "<daysOld>27</daysOld>" in written
    check "<age>2</age>" in written
    check "<friendshipTowardFarmer>130</friendshipTowardFarmer>" in written
    check "<name>Bo</name>" in written
    # Unknown child fields are preserved.
    check "<customChildField note=\"keep\">preserved</customChildField>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.spouse == "Penny"
    check reloaded.state.farmer.children.len == 2
    check reloaded.state.farmer.pet.get.friendship == 130
