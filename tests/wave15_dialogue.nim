## Wave 15 dialogue/NPC edges:
##   - rainy-day exclusion guards for Penny (pamHouseUpgrade mail) and Emily
##     (Fall 15) next to the existing Krobus-Friday one (NPC.cs:3868);
##   - Home-row condition vocabulary: quoted nested ANY, PLAYER_NPC_RELATIONSHIP,
##     every PLAYER_HAS_MAIL container and IS_FESTIVAL_DAY day offsets
##     (GameStateQuery.cs:253-257, :352-375, :1154-1185, :1531-1630).

import std/[options, sets, tables, unittest]

import stardew_ps3/content/npc
import stardew_ps3/sim/[calendar, dialogue, model]

suite "wave15 rainy dialogue guards":
  ## resolveLine draws NextBool on the day-seeded stream BEFORE the guards, so
  ## a sweep over tile seeds finds mornings where the coin hits; the guards
  ## then decide whether the rainy row may be used.

  let rainyLines = {
    "Penny": "It's cozy inside when it rains.",
    "Emily": "Rainy days are perfect for dreaming."
  }.toTable

  proc ctx(npc: string, season: string, mail: seq[string],
           tileX: int): DialogueContext =
    var received = initHashSet[string]()
    for flag in mail:
      received.incl flag
    DialogueContext(
      playerName: "Lin", farmName: "Sunrise", female: false, timeOfDay: 900,
      locationName: "Town", tileX: tileX, tileY: 40, hearts: 0,
      daysPlayed: 8'u32, uniqueIDForThisGame: 1234567'u64,
      season: season, year: 1, npcName: npc, mailReceived: received,
      rainy: true)

  test "Penny skips the rainy row after pamHouseUpgrade":
    var control = false
    for salt in 0 ..< 96:
      let line = resolveLine(initTable[string, string](),
                             ctx("Penny", "spring", @[], 40 + salt),
                             dayOfMonth = 8, rainyLines)
      if line.isSome:
        control = true
        break
    check control
    for salt in 0 ..< 96:
      let line = resolveLine(initTable[string, string](),
                             ctx("Penny", "spring", @["pamHouseUpgrade"],
                                 40 + salt),
                             dayOfMonth = 8, rainyLines)
      check line.isNone

  test "Emily skips the rainy row on Fall 15 only":
    var control = false
    for salt in 0 ..< 96:
      let line = resolveLine(initTable[string, string](),
                             ctx("Emily", "fall", @[], 40 + salt),
                             dayOfMonth = 14, rainyLines)
      if line.isSome:
        control = true
        break
    check control
    for salt in 0 ..< 96:
      let line = resolveLine(initTable[string, string](),
                             ctx("Emily", "fall", @[], 40 + salt),
                             dayOfMonth = 15, rainyLines)
      check line.isNone

suite "wave15 conversation friendship":
  ## grantConversationFriendship (NPC.cs:2923-2937).

  test "the Statue of Blessings buff raises the first-talk grant to 60":
    let plain = conversationFriendship(FriendshipState(status: friendFriendly))
    let blessed = conversationFriendship(FriendshipState(status: friendFriendly),
                                         blessed = true)
    check plain.points == 20
    check blessed.points == 60

  test "a divorced NPC is marked talked-to without points":
    let divorced = conversationFriendship(
      FriendshipState(status: friendDivorced), divorced = true)
    check divorced.points == 0
    check divorced.talkedToToday

  test "a second talk the same day grants nothing":
    var first = conversationFriendship(FriendshipState(status: friendFriendly))
    let before = first.points
    first = conversationFriendship(first, blessed = true)
    check first.points == before

suite "wave15 home conditions":
  proc baseCtx(): HomeContext =
    HomeContext(
      date: GameDate(day: 13, season: Spring, year: 1),
      mailReceived: toHashSet(["letter1"]),
      mailboxMail: toHashSet(["letter2"]),
      tomorrowMail: toHashSet(["letter3%&NL&%"]),
      friendshipRelationships: {
        "Abigail": toHashSet(["dating"]),
        "Krobus": toHashSet(["roommate"])
      }.toTable,
      festivalKeys: toHashSet(["spring13", "spring24"]))

  test "nested ANY keeps quoted commas inside the nested query":
    let ctx = baseCtx()
    check homeConditionMatches(
      "ANY \"SEASON Winter\" \"SEASON Spring, DAY_OF_MONTH 13\"", ctx)
    check not homeConditionMatches(
      "ANY \"SEASON Winter\" \"SEASON Spring, DAY_OF_MONTH 14\"", ctx)
    check homeConditionMatches("!ANY \"SEASON Winter\" \"SEASON Fall\"", ctx)

  test "PLAYER_NPC_RELATIONSHIP reads the friendship status":
    let ctx = baseCtx()
    check homeConditionMatches("PLAYER_NPC_RELATIONSHIP Host Abigail Dating", ctx)
    check not homeConditionMatches("PLAYER_NPC_RELATIONSHIP Host Abigail Married", ctx)
    check homeConditionMatches("PLAYER_NPC_RELATIONSHIP Host Any roommate", ctx)
    check not homeConditionMatches("PLAYER_NPC_RELATIONSHIP Host Any engaged", ctx)

  test "PLAYER_HAS_MAIL covers received, mailbox and tomorrow":
    let ctx = baseCtx()
    check homeConditionMatches("PLAYER_HAS_MAIL Host letter1", ctx)
    check homeConditionMatches("PLAYER_HAS_MAIL Host letter2 Mailbox", ctx)
    check not homeConditionMatches("PLAYER_HAS_MAIL Host letter2 Received", ctx)
    # The no-letter suffix only counts for the Any type (Farmer.cs:3914-3921).
    check not homeConditionMatches("PLAYER_HAS_MAIL Host letter3 Tomorrow", ctx)
    check homeConditionMatches("PLAYER_HAS_MAIL Host letter3 Any", ctx)

  test "IS_FESTIVAL_DAY honours the day offset":
    let ctx = baseCtx()
    check homeConditionMatches("IS_FESTIVAL_DAY any 0", ctx)
    check homeConditionMatches("IS_FESTIVAL_DAY any 11", ctx)
    check not homeConditionMatches("IS_FESTIVAL_DAY any 12", ctx)
    # A specific location context needs Data/LocationContexts: fail closed.
    check not homeConditionMatches("IS_FESTIVAL_DAY Town 0", ctx)
