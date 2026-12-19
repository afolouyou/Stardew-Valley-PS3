## Wave 12 lane NPC-SCHEDULES: faithful schedule key selection, conditional
## Home rows and the remaining gift/spouse rules.
##
## Every expectation cites the decompiled method it mirrors. Host-only: no
## assets, renderer or PS3 toolchain needed.

import std/[options, sets, tables, unittest]
import stardew_ps3/content/npc as npcdoc
import stardew_ps3/sim/[calendar, gifting, items, model, npc, npc_runtime]

proc day(season: Season, dayOfMonth: int, year = 1,
         hearts = 0): npcdoc.ScheduleDayContext =
  npcdoc.ScheduleDayContext(season: season, dayOfMonth: dayOfMonth,
                            year: year, hearts: hearts)

proc character(name: string,
               schedules: Table[string, string] = initTable[string, string](),
               home: seq[npcdoc.NpcHomeEntry] = @[],
               homeLocation = "Town"): npcdoc.CharacterData =
  npcdoc.CharacterData(name: name, homeLocation: homeLocation,
                       scheduleRaw: schedules, home: home, hasArt: true)

suite "wave12 schedules: TryLoadSchedule key order":
  test "season_day wins over day-of-week and season":
    let c = character("Test", schedules = {
      "spring": "900 Town 1 1 2",
      "spring_4": "1000 Town 2 2 2",
      "spring_Mon": "1100 Town 3 3 2",
      "Mon": "1200 Town 4 4 2"}.toTable)
    # Day 4 is Wednesday (day mod 7 = 4), but spring_4 is checked first.
    check npcdoc.selectScheduleKey(c, day(Spring, 4)).get == "spring_4"

  test "day-of-week beats the bare season":
    let c = character("Test", schedules = {
      "spring": "900 Town 1 1 2",
      "Mon": "1200 Town 4 4 2"}.toTable)
    check npcdoc.selectScheduleKey(c, day(Spring, 1)).get == "Mon"

  test "spring fallback is last":
    let c = character("Test", schedules = {
      "spring": "900 Town 1 1 2",
      "fall": "1000 Town 2 2 2"}.toTable)
    check npcdoc.selectScheduleKey(c, day(Winter, 3)).get == "spring"

  test "heart keys step by two, like vanilla's double decrement":
    let c = character("Test", schedules = {
      "spring": "900 Town 1 1 2",
      "5_8": "1000 Town 2 2 2"}.toTable)
    # hearts 9 -> tries 9, 7, 5 ... never 8 (NPC.cs:5800-5810).
    check npcdoc.selectScheduleKey(c, day(Spring, 5, hearts = 9)).get == "spring"
    # hearts 8 -> tries 8 first.
    check npcdoc.selectScheduleKey(c, day(Spring, 5, hearts = 8)).get == "5_8"

  test "bare day key precedes heart day-of-week keys":
    let c = character("Test", schedules = {
      "spring": "900 Town 1 1 2",
      "6": "1000 Town 2 2 2",
      "spring_Mon_10": "1100 Town 3 3 2"}.toTable)
    check npcdoc.selectScheduleKey(c, day(Spring, 6, hearts = 10)).get == "6"

  test "Pam's bus schedule needs the ccVault mail":
    let c = character("Pam", schedules = {
      "spring": "900 Town 1 1 2",
      "bus": "1000 BusStop 2 2 2"}.toTable)
    var mail = initHashSet[string]()
    check npcdoc.selectScheduleKey(c, day(Spring, 1)).get == "spring"
    mail.incl "ccVault"
    var ctx = day(Spring, 1)
    ctx.mailReceived = mail
    check npcdoc.selectScheduleKey(c, ctx).get == "bus"

  test "rain2 only when the caller resolved the random pick":
    let c = character("Test", schedules = {
      "spring": "900 Town 1 1 2",
      "rain": "1000 Town 2 2 2",
      "rain2": "1100 Town 3 3 2"}.toTable)
    var ctx = day(Spring, 1)
    ctx.raining = true
    check npcdoc.selectScheduleKey(c, ctx).get == "rain"
    ctx.preferRain2 = true
    check npcdoc.selectScheduleKey(c, ctx).get == "rain2"

  test "GreenRain is year one only":
    let c = character("Test", schedules = {
      "spring": "900 Town 1 1 2",
      "GreenRain": "1000 Town 2 2 2"}.toTable)
    var ctx = day(Spring, 1, year = 1)
    ctx.greenRain = true
    check npcdoc.selectScheduleKey(c, ctx).get == "GreenRain"
    ctx = day(Spring, 1, year = 2)
    ctx.greenRain = true
    check npcdoc.selectScheduleKey(c, ctx).get == "spring"

  test "married NPCs stop after the marriage keys":
    let c = character("Test", schedules = {
      "spring": "900 Town 1 1 2",
      "marriage_Mon": "1000 FarmHouse 2 2 2"}.toTable)
    var ctx = day(Spring, 1)
    ctx.married = true
    check npcdoc.selectScheduleKey(c, ctx).get == "marriage_Mon"
    # Raining skips marriage_<dow> and clears the schedule instead of falling
    # back to the regular season script (NPC.cs:5910-5925).
    ctx.raining = true
    check npcdoc.selectScheduleKey(c, ctx).isNone

  test "Penny has marriageJob on Tue/Wed/Fri":
    let c = character("Penny", schedules = {
      "spring": "900 Town 1 1 2",
      "marriageJob": "1000 SeedShop 2 2 2",
      "marriage_Tue": "1100 Town 3 3 2"}.toTable)
    var ctx = day(Spring, 2)   # Tue
    ctx.married = true
    check npcdoc.selectScheduleKey(c, ctx).get == "marriageJob"
    ctx = day(Spring, 3)       # Wed
    ctx.married = true
    check npcdoc.selectScheduleKey(c, ctx).get == "marriageJob"

  test "island schedule name wins when supplied":
    let c = character("Test", schedules = {
      "spring": "900 Town 1 1 2",
      "IslandSouth": "1000 IslandSouth 2 2 2"}.toTable)
    var ctx = day(Spring, 1)
    ctx.islandScheduleName = "IslandSouth"
    check npcdoc.selectScheduleKey(c, ctx).get == "IslandSouth"

  test "no key clears the schedule instead of guessing":
    let c = character("Test", schedules = {"winter_15": "900 Town 1 1 2"}.toTable)
    check npcdoc.selectScheduleKey(c, day(Spring, 1)).isNone

  test "parseScheduleForSeason follows the selected key":
    let c = character("Test", schedules = {
      "spring": "900 Town 1 1 2",
      "spring_4": "1000 Town 2 2 2"}.toTable)
    let parsed = npcdoc.parseScheduleForSeason(c, Spring, day(Spring, 4))
    check parsed.entries.len == 1
    check parsed.entries[0].time == 1000
    check parsed.defaultLocation == "Town"

suite "wave12 schedules: conditional Home rows":
  proc homeRows(): seq[npcdoc.NpcHomeEntry] =
    @[
      npcdoc.NpcHomeEntry(location: "LeoTreeHouse", tileX: 5, tileY: 4,
                          direction: 2,
                          condition: "PLAYER_HAS_MAIL Host leoMoved"),
      npcdoc.NpcHomeEntry(location: "IslandHut", tileX: 5, tileY: 6,
                          direction: 2, condition: "")
    ]

  test "PLAYER_HAS_MAIL picks the first row when the flag is set":
    let c = character("Leo", home = homeRows())
    var mail = initHashSet[string]()
    let without = c.defaultHome(npcdoc.HomeContext(
      date: initGameDate(1, Spring, 1), mailReceived: mail))
    check without.get.location == "IslandHut"
    mail.incl "leoMoved"
    let withMail = c.defaultHome(npcdoc.HomeContext(
      date: initGameDate(1, Spring, 1), mailReceived: mail))
    check withMail.get.location == "LeoTreeHouse"

  test "an unsupported clause falls through to the next row":
    let c = character("Mister Qi", home = @[
      npcdoc.NpcHomeEntry(location: "QiNutRoom", tileX: 7, tileY: 4,
                          direction: 0,
                          condition: "HAS_TARGET_LOCATION, LOCATION_NAME Target QiNutRoom"),
      npcdoc.NpcHomeEntry(location: "Club", tileX: 8, tileY: 4,
                          direction: 0, condition: "")
    ])
    # Without a target location the conditional row is false, so the
    # unconditional Club row wins (the documented fallback).
    check c.defaultHome().get.location == "Club"
    # With the target supplied both clauses hold and QiNutRoom wins.
    let withTarget = c.defaultHome(npcdoc.HomeContext(
      date: initGameDate(1, Spring, 1), targetLocation: "QiNutRoom"))
    check withTarget.get.location == "QiNutRoom"

  test "unsupported conditions are false, not guessed true":
    check not npcdoc.homeConditionMatches("TOTALLY_UNKNOWN x",
                                          npcdoc.HomeContext())
    check npcdoc.homeConditionMatches("!TOTALLY_UNKNOWN x",
                                      npcdoc.HomeContext())
    check npcdoc.homeConditionMatches("", npcdoc.HomeContext())

suite "wave12 schedules: runtime uses the day context":
  proc roster(): seq[npcdoc.CharacterData] =
    @[character("Walker", schedules = {
        "Mon": "900 Town 5 5 2",
        "spring": "900 Town 7 7 2",
        "2_8": "1000 Town 6 6 2"}.toTable,
        home = @[npcdoc.NpcHomeEntry(location: "Town", tileX: 1, tileY: 2,
                                     direction: 2, condition: "")])]

  test "day of week selects the schedule":
    var runtime = newNpcRuntime()
    runtime.spawnCharacters(roster(), Spring)
    # Day 1 is Monday.
    check runtime.npcCountInLocation("Town") == 1
    let npc = runtime.npcAt(runtime.npcByName("Walker"))
    check npc.get.standingTileX == 5

  test "hearts feed the date_hearts key":
    var runtime = newNpcRuntime()
    runtime.heartsByNpc["Walker"] = 8
    runtime.dayContext.dayOfMonth = 2   # Tuesday: only spring_8 applies
    runtime.spawnCharacters(roster(), Spring)
    let npc = runtime.npcAt(runtime.npcByName("Walker"))
    check (npc.get.standingTileX, npc.get.standingTileY) == (6, 6)

  test "marriedNpcs gate the marriage keys per character":
    var runtime = newNpcRuntime()
    runtime.dayContext.dayOfMonth = 1
    runtime.marriedNpcs.incl "Walker"
    runtime.spawnCharacters(roster(), Spring)
    # married: no marriage_* key exists and the regular schedule must NOT be
    # used, so the NPC falls back to Home.
    let npc = runtime.npcAt(runtime.npcByName("Walker"))
    check (npc.get.standingTileX, npc.get.standingTileY) == (1, 2)

suite "wave12 schedules: instant 'a' timing":
  proc entity(script: string): NpcEntity =
    let c = character("Walker", schedules = {"spring": script}.toTable)
    newNpcEntity(c, npcdoc.parseScheduleForSeason(c, Spring, day(Spring, 1)))

  proc passable(tx, ty: int): bool = true

  test "a time-0 command leaves the clamp anchor at 610":
    # NPC.cs:5695-5724: `val` starts at 610 and a num5 == 0 command `continue`s
    # before `val = num5`. The following 'a600' entry is 10 tiles away, so its
    # adjusted departure is 600 - 10 = 590, clamped back up to 610.
    let npc = entity("0 Town 1 1 2/a600 Town 11 1 2")
    npc.updateNpc(passable, 600)
    check npc.standingTileX == 1   # 610 has not arrived yet
    npc.updateNpc(passable, 610)
    check npc.standingTileX == 11   # 'a' entries teleport

  test "an instant entry departs by the walking time":
    # 10 tiles -> 32*10 = 320; 320/420 rounds to 1 -> 10 minutes earlier.
    let npc = entity("0 Town 1 1 2/a900 Town 11 1 2")
    npc.updateNpc(passable, 880)
    check npc.standingTileX == 1
    npc.updateNpc(passable, 890)
    check npc.standingTileX == 11

suite "wave12 gifts: remaining NPC rules":
  proc apple(): ItemStack =
    ItemStack(itemType: "Object", itemId: "613", name: "Apple", stack: 1,
              price: 100, edibility: 10)

  proc tableWithApple(): GiftTable =
    var t = emptyGiftTable()
    t.npcs["Abigail"] = GiftTastes(loves: @["613"])
    t

  test "a divorced NPC refuses after the weekly check":
    var friendship = FriendshipState(status: friendDivorced)
    check canReceiveGift(friendship) == grDivorced
    friendship.giftsThisWeek = 2
    check canReceiveGift(friendship) == grWeeklyLimit
    friendship.giftsThisWeek = 0
    var inventory = Inventory(slots: @[some(apple())])
    let outcome = giveGift(friendship, inventory, 0, tableWithApple(),
                           "Abigail")
    check not outcome.accepted
    check outcome.refusal == grDivorced
    check inventory.slots[0].isSome
    check refusalDialogueKey(grDivorced) == "RejectGift_Divorced"

  test "the accepted gift stamps LastGiftDate":
    var friendship = FriendshipState()
    var inventory = Inventory(slots: @[some(apple())])
    let today = initGameDate(5, Fall, 2)
    let outcome = giveGift(friendship, inventory, 0, tableWithApple(),
                           "Abigail", today = some(today))
    check outcome.accepted
    check friendship.lastGiftDate == some(today)
    check friendship.giftsToday == 1
    check friendship.giftsThisWeek == 1

  test "Stardrop Tea does not count or stamp":
    var friendship = FriendshipState()
    var inventory = Inventory(slots: @[some(apple())])
    discard giveGift(friendship, inventory, 0, tableWithApple(), "Abigail",
                     stardropTea = true,
                     today = some(initGameDate(5, Fall, 2)))
    check friendship.giftsToday == 0
    check friendship.lastGiftDate.isNone

  test "reaction keys follow GetGiftReaction's order":
    let keys = giftReactionKeys(gtLove, "(O)613",
                                tags = ["category_fruit", "food_apple"])
    check keys == @[
      "AcceptGift_(O)613",
      "AcceptGift_Loved_category_fruit", "AcceptGift_Positive_category_fruit",
      "AcceptGift_Loved_food_apple", "AcceptGift_Positive_food_apple",
      "AcceptGift_category_fruit", "AcceptGift_food_apple",
      "AcceptGift_Loved", "AcceptGift_Positive",
      "AcceptGift"]

  test "birthday reactions use the AcceptBirthdayGift_ prefix":
    let keys = giftReactionKeys(gtHate, "(O)613", birthday = true)
    check keys[0] == "AcceptBirthdayGift_(O)613"
    check keys[^1] == "AcceptBirthdayGift"
    check "AcceptBirthdayGift_Hated" in keys

  test "spouse stardrop, kiss and already-kissed":
    var mail = initHashSet[string]()
    var friendship = FriendshipState(points: 3125, status: friendMarried)
    check spouseInteraction(friendship, mail, sleptInBed = true,
                            kissedToday = false) == siStardrop
    mail.incl SpouseStardropMail
    check spouseInteraction(friendship, mail, sleptInBed = true,
                            kissedToday = false) == siKiss
    check spouseInteraction(friendship, mail, sleptInBed = true,
                            kissedToday = true) == siKissAlready
    # No kiss without sleeping in bed.
    check spouseInteraction(friendship, mail, sleptInBed = false,
                            kissedToday = false) == siNone

  test "spouseCheckAction grants the stardrop once, then the kiss":
    var friendship = FriendshipState(points: 3125, status: friendMarried)
    var inventory = Inventory(slots: @[none(ItemStack)])
    var mail = @["other"]
    let first = spouseCheckAction(friendship, inventory, mail,
                                  sleptInBed = true, kissedToday = false,
                                  datable = true)
    check first == siStardrop
    check SpouseStardropMail in mail
    check inventory.count(ItemStack(itemType: "Object",
                                    itemId: SpouseStardropItemId)) == 1
    # The mail latch makes the next talk a kiss instead.
    let second = spouseCheckAction(friendship, inventory, mail,
                                   sleptInBed = true, kissedToday = false,
                                   datable = true)
    check second == siKiss
    check friendship.points == 3135

  test "a kiss gives ten points through the heart clamp":
    var friendship = FriendshipState(points: 3000, status: friendMarried)
    let after = applyKiss(friendship, datable = true)
    check after == 3010
    check friendship.points == 3010
