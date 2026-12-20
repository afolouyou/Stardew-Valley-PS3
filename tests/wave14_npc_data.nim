## Wave 14 lane NPC-DATA: Data/Characters perfection inputs, the extended
## Home game-state query subset and passive-festival schedule keys.
##
## Every expectation cites the decompiled method it mirrors. Host-only: no
## assets, renderer or PS3 toolchain needed.

import std/[json, options, sets, tables, unittest]
import stardew_ps3/content/npc as npcdoc
import stardew_ps3/sim/calendar

proc day(season: Season, dayOfMonth: int, year = 1,
         hearts = 0): npcdoc.ScheduleDayContext =
  npcdoc.ScheduleDayContext(season: season, dayOfMonth: dayOfMonth,
                            year: year, hearts: hearts)

proc character(name: string,
               schedules: Table[string, string] = initTable[string, string](),
               home: seq[npcdoc.NpcHomeEntry] = @[]): npcdoc.CharacterData =
  npcdoc.CharacterData(name: name, homeLocation: "Town",
                       scheduleRaw: schedules, home: home, hasArt: true)

proc homeCtx(season = Spring, dayOfMonth = 1, year = 1): npcdoc.HomeContext =
  npcdoc.HomeContext(date: GameDate(day: dayOfMonth, season: season, year: year))

suite "wave14 npc data: perfection fields":
  test "the dump's 1.6 fields load verbatim":
    # Utility.getMaxedFriendshipPercent reads PerfectionScore, CanSocialize and
    # CanBeRomanced (Utility.cs:3004-3031).
    let root = parseJson("""[
      {"name":"Romance","datable":true,"canBeRomanced":true,
       "canSocialize":"","perfectionScore":true},
      {"name":"Monster","datable":false,"canBeRomanced":false,
       "canSocialize":"FALSE","perfectionScore":false},
      {"name":"Sandy","datable":false,"canBeRomanced":false,
       "canSocialize":"PLAYER_HAS_SEEN_EVENT Any 67","perfectionScore":true}]""")
    let roster = npcdoc.loadCharactersJson(root)
    check roster[0].canBeRomanced
    check roster[0].canSocialize      # null/empty query is social
    check roster[0].perfectionScore
    check not roster[1].canBeRomanced
    check not roster[1].canSocialize  # immutably false literal
    check not roster[1].perfectionScore
    check roster[2].canSocialize      # a real query is not immutably false
    check roster[2].perfectionScore

  test "an older dump keeps the vanilla defaults":
    let roster = npcdoc.loadCharactersJson(
      parseJson("""[{"name":"Penny","datable":true}]"""))
    check roster[0].canBeRomanced
    check roster[0].canSocialize
    check roster[0].perfectionScore

suite "wave14 npc data: Home game-state queries":
  test "date clauses":
    let ctx = homeCtx(Summer, 10, 2)
    check npcdoc.homeConditionMatches("SEASON summer", ctx)
    check not npcdoc.homeConditionMatches("SEASON spring", ctx)
    check npcdoc.homeConditionMatches("SEASON_DAY summer 10", ctx)
    check not npcdoc.homeConditionMatches("SEASON_DAY summer 11", ctx)
    check npcdoc.homeConditionMatches("DAY_OF_MONTH 10", ctx)
    check npcdoc.homeConditionMatches("DAY_OF_MONTH even", ctx)
    check not npcdoc.homeConditionMatches("DAY_OF_MONTH odd", ctx)
    check npcdoc.homeConditionMatches("YEAR 1 3", ctx)
    check not npcdoc.homeConditionMatches("YEAR 3", ctx)
    # Day 10 is Thursday (Game1.shortDayNameFromDayOfSeason).
    check npcdoc.homeConditionMatches("DAY_OF_WEEK Wed", ctx)
    check not npcdoc.homeConditionMatches("DAY_OF_WEEK Mon", ctx)
    check npcdoc.homeConditionMatches("TIME 900 1500",
      npcdoc.HomeContext(date: ctx.date, timeOfDay: 1200))
    check not npcdoc.homeConditionMatches("TIME 900 1500",
      npcdoc.HomeContext(date: ctx.date, timeOfDay: 1600))

  test "DATE_RANGE compares total days":
    # WorldDate.GetDaysPlayed (WorldDate.cs:262-265): year 2 summer 10 is
    # (2-1)*4+1)*28 + 9 = 149.
    let ctx = homeCtx(Summer, 10, 2)
    check npcdoc.homeConditionMatches("DATE_RANGE Summer 1 2 Summer 28 2", ctx)
    check not npcdoc.homeConditionMatches("DATE_RANGE Spring 1 3", ctx)
    check npcdoc.homeConditionMatches("DATE_RANGE Spring 1 1", ctx)

  test "DAYS_PLAYED compares the save counter":
    let ctx = npcdoc.HomeContext(date: homeCtx().date, daysPlayed: 12)
    check npcdoc.homeConditionMatches("DAYS_PLAYED 10", ctx)
    check npcdoc.homeConditionMatches("DAYS_PLAYED 10 12", ctx)
    check not npcdoc.homeConditionMatches("DAYS_PLAYED 13", ctx)

  test "mail honours the 1.6 type argument":
    var mail = initHashSet[string]()
    mail.incl "leoMoved"
    let ctx = npcdoc.HomeContext(date: homeCtx().date, mailReceived: mail)
    check npcdoc.homeConditionMatches("PLAYER_HAS_MAIL Host leoMoved", ctx)
    check npcdoc.homeConditionMatches("PLAYER_HAS_MAIL Host leoMoved Received", ctx)
    check npcdoc.homeConditionMatches("PLAYER_HAS_MAIL Host leoMoved Any", ctx)
    # Mailbox/tomorrow queues are not modelled: fail closed, never guess.
    check not npcdoc.homeConditionMatches("PLAYER_HAS_MAIL Host leoMoved Mailbox", ctx)
    check not npcdoc.homeConditionMatches("PLAYER_HAS_MAIL Host otherFlag", ctx)

  test "friendship points and hearts":
    var points = initTable[string, int]()
    points["Abigail"] = 2000   # 8 hearts
    let ctx = npcdoc.HomeContext(date: homeCtx().date,
                                 friendshipPoints: points)
    check npcdoc.homeConditionMatches("PLAYER_FRIENDSHIP_POINTS Host Abigail 2000", ctx)
    check not npcdoc.homeConditionMatches("PLAYER_FRIENDSHIP_POINTS Host Abigail 2001", ctx)
    check npcdoc.homeConditionMatches("PLAYER_HEARTS Host Abigail 8", ctx)
    check not npcdoc.homeConditionMatches("PLAYER_HEARTS Host Abigail 9", ctx)
    # Any scans every friendship entry.
    check npcdoc.homeConditionMatches("PLAYER_HEARTS Host Any 8 8", ctx)

  test "met NPCs, events and event id":
    var met = initHashSet[string]()
    met.incl "Penny"
    var seen = initHashSet[string]()
    seen.incl "10"
    let ctx = npcdoc.HomeContext(date: homeCtx().date, metNpcs: met,
                                 eventsSeen: seen, currentEventId: "10")
    check npcdoc.homeConditionMatches("PLAYER_HAS_MET Host Penny", ctx)
    check not npcdoc.homeConditionMatches("PLAYER_HAS_MET Host Abigail", ctx)
    check npcdoc.homeConditionMatches("PLAYER_HAS_SEEN_EVENT Host 10", ctx)
    check not npcdoc.homeConditionMatches("PLAYER_HAS_SEEN_EVENT Host 11", ctx)
    check npcdoc.homeConditionMatches("IS_EVENT 10", ctx)
    check not npcdoc.homeConditionMatches("IS_EVENT 11", ctx)

  test "location clauses":
    var accessible = initHashSet[string]()
    accessible.incl "Desert"
    let ctx = npcdoc.HomeContext(
      date: homeCtx(Fall, 3).date, targetLocation: "Town",
      locationAccessible: accessible, locationContext: "Default",
      locationIndoors: some(false), weather: "Rain",
      playerLocationName: "Town", playerLocationContext: "Default")
    check npcdoc.homeConditionMatches("LOCATION_NAME Target Town", ctx)
    check not npcdoc.homeConditionMatches("LOCATION_NAME Target Farm", ctx)
    check npcdoc.homeConditionMatches("HAS_TARGET_LOCATION", ctx)
    check npcdoc.homeConditionMatches("LOCATION_ACCESSIBLE Desert", ctx)
    check not npcdoc.homeConditionMatches("LOCATION_ACCESSIBLE Volcano", ctx)
    check npcdoc.homeConditionMatches("LOCATION_ACCESSIBLE Target", ctx)
    check npcdoc.homeConditionMatches("LOCATION_CONTEXT Target Default", ctx)
    check npcdoc.homeConditionMatches("LOCATION_IS_OUTDOORS Here", ctx)
    check not npcdoc.homeConditionMatches("LOCATION_IS_INDOORS Here", ctx)
    check npcdoc.homeConditionMatches("LOCATION_SEASON Here fall", ctx)
    check npcdoc.homeConditionMatches("WEATHER Here Rain", ctx)
    check npcdoc.homeConditionMatches("PLAYER_LOCATION_NAME Host Town", ctx)
    check npcdoc.homeConditionMatches("PLAYER_LOCATION_CONTEXT Host Default", ctx)

  test "an unknown location state is false, not guessed":
    let ctx = homeCtx()
    check not npcdoc.homeConditionMatches("LOCATION_IS_INDOORS Here", ctx)
    check not npcdoc.homeConditionMatches("LOCATION_IS_OUTDOORS Here", ctx)
    check not npcdoc.homeConditionMatches("LOCATION_ACCESSIBLE Desert", ctx)

  test "world state fields":
    var state = initTable[string, string]()
    state["visits"] = "3"
    state["flag"] = "true"
    state["name"] = "Farm"
    let ctx = npcdoc.HomeContext(date: homeCtx().date, worldState: state)
    check npcdoc.homeConditionMatches("WORLD_STATE_FIELD visits 2 4", ctx)
    check not npcdoc.homeConditionMatches("WORLD_STATE_FIELD visits 4", ctx)
    check npcdoc.homeConditionMatches("WORLD_STATE_FIELD flag true", ctx)
    check npcdoc.homeConditionMatches("WORLD_STATE_FIELD name farm", ctx)
    check not npcdoc.homeConditionMatches("WORLD_STATE_FIELD missing value", ctx)
    check npcdoc.homeConditionMatches("WORLD_STATE_FIELD missing null", ctx)

  test "negation and AND keep vanilla's short-circuit":
    let ctx = homeCtx(Spring, 4)
    check npcdoc.homeConditionMatches("!SEASON winter", ctx)
    check npcdoc.homeConditionMatches("SEASON spring, DAY_OF_WEEK Thu", ctx)
    check not npcdoc.homeConditionMatches("SEASON spring, DAY_OF_WEEK Mon", ctx)
    check not npcdoc.homeConditionMatches("!SEASON spring", ctx)
    check npcdoc.homeConditionMatches("!TOTALLY_UNKNOWN x", ctx)

suite "wave14 npc data: passive festival schedule keys":
  proc festivalCharacter(): npcdoc.CharacterData =
    character("Test", schedules = {
      "spring": "900 Town 1 1 2",
      "NightMarket": "1000 Town 2 2 2",
      "NightMarket_3": "1100 Town 3 3 2",
      "marriage_NightMarket": "1200 FarmHouse 4 4 2",
      "marriage_NightMarket_3": "1300 FarmHouse 5 5 2"}.toTable)

  test "the festival day key wins over the bare festival key":
    var ctx = day(Winter, 17)
    ctx.passiveFestivals = @[(id: "NightMarket", day: 3)]
    check npcdoc.selectScheduleKey(festivalCharacter(), ctx).get == "NightMarket_3"

  test "the bare festival key is the fallback":
    var ctx = day(Winter, 16)
    ctx.passiveFestivals = @[(id: "NightMarket", day: 2)]
    check npcdoc.selectScheduleKey(festivalCharacter(), ctx).get == "NightMarket"

  test "passive keys come before the season ladder":
    var ctx = day(Spring, 4)
    ctx.passiveFestivals = @[(id: "NightMarket", day: 3)]
    check npcdoc.selectScheduleKey(festivalCharacter(), ctx).get == "NightMarket_3"

  test "a married NPC uses marriage_ festival keys":
    var ctx = day(Winter, 17)
    ctx.married = true
    ctx.passiveFestivals = @[(id: "NightMarket", day: 3)]
    check npcdoc.selectScheduleKey(festivalCharacter(), ctx).get ==
      "marriage_NightMarket_3"

  test "no active passive festival leaves the ladder untouched":
    let ctx = day(Spring, 4)
    check npcdoc.selectScheduleKey(festivalCharacter(), ctx).get == "spring"

suite "wave14 npc data: MAIL GOTO flags":
  test "a world-state id satisfies MAIL like a mail flag":
    # NPC.cs:5534-5541: a set flag advances past the MAIL command AND the next
    # one; an unset flag only skips MAIL, so the GOTO behind it runs.
    let scripts = {
      "spring": "MAIL seenFlag/GOTO summer/900 Town 3 3 2",
      "summer": "1000 Town 4 4 2"}.toTable
    var ctx = npcdoc.ScheduleContext()
    var worldIds = initHashSet[string]()
    worldIds.incl "seenFlag"
    ctx.worldStateIds = worldIds
    let withFlag = npcdoc.parseScheduleScript("spring", scripts["spring"],
                                             scripts, ctx)
    check withFlag.entries.len == 1
    check withFlag.entries[0].time == 900
    let withoutFlag = npcdoc.parseScheduleScript("spring", scripts["spring"],
                                                scripts, npcdoc.ScheduleContext())
    check withoutFlag.entries.len == 1
    check withoutFlag.entries[0].time == 1000

  test "an unset flag keeps the MAIL command and the next line":
    let scripts = {
      "spring": "MAIL unseenFlag/900 Town 3 3 2",
      "summer": "1000 Town 4 4 2"}.toTable
    let parsed = npcdoc.parseScheduleScript("spring", scripts["spring"],
                                           scripts, npcdoc.ScheduleContext())
    check parsed.entries.len == 1
    check parsed.entries[0].time == 900
