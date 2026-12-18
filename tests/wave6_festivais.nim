## Wave 6 festival lane: structural Data/Festivals helpers and the per-festival
## day mechanics. Pure host tests, no game assets or PS3 toolchain needed.

import std/[options, os, sets, strutils, tables, unittest]

import stardew_ps3/content/festival_data
import stardew_ps3/sim/[festival_days, rng]

proc row(id: string, structural: Table[string, string]): FestivalDataRow =
  FestivalDataRow(id: id, displayName: id, locationName: "Town",
                  startTime: 900, endTime: 1400, structural: structural,
                  dialogueRows: initTable[string, string]())

suite "festival data: structural script lookup":
  test "year variants cycle like Event.TryGetFestivalDataForYear":
    var rows = initTable[string, string]()
    rows["set-up"] = "y1 script"
    rows["set-up_y2"] = "y2 script"
    rows["set-up_y3"] = "y3 script"
    check valueForYear(rows, "set-up", 1).get == "y1 script"
    check valueForYear(rows, "set-up", 2).get == "y2 script"
    check valueForYear(rows, "set-up", 3).get == "y3 script"
    check valueForYear(rows, "set-up", 4).get == "y1 script"

  test "missing variants fail closed":
    var rows = initTable[string, string]()
    check valueForYear(rows, "set-up", 1).isNone
    check variantCount(rows, "set-up") == 1

  test "temporary map and playerControl come from the selected script":
    var structural = initTable[string, string]()
    structural["set-up"] =
      "fallFest/-1000 -1000/farmer 12 54 1/changeToTemporaryMap Town-EggFestival/" &
      "viewport -1000 -1000/loadActors Set-Up/playerControl eggFestival/end"
    let r = row("spring13", structural)
    check r.temporaryMapForYear(1).get == "Town-EggFestival"
    check r.playerControlForYear(1).get == "eggFestival"
    check r.hasMainEventForYear(1) == false

  test "host actor is the first speaker in mainEvent, then set-up":
    var structural = initTable[string, string]()
    structural["set-up"] = "m/farmer 1 2 3/speak Lewis \"welcome\""
    structural["mainEvent"] = "m/globalFade/speak Abigail \"hunt\""
    let r = row("spring13", structural)
    check r.hostActorForYear(1) == "Abigail"

  test "quoted slashes do not split a command":
    var structural = initTable[string, string]()
    structural["set-up"] = "m/speak Lewis \"a/b\"/changeToTemporaryMap Town-Fair"
    let r = row("fall16", structural)
    check r.temporaryMapForYear(1).get == "Town-Fair"

suite "festival data: the real staged Data/Festivals":
  test "every dumped festival resolves a plan for year 1":
    let path = "build/ps3/run/assets/data/festivals.json"
    if not fileExists(path):
      echo "  [SKIP] missing ", path
    else:
      let dataset = loadFestivalData(path)
      check dataset.order.len == 8
      for id in allFestivalIds(dataset):
        let row = festivalData(dataset, id).get
        let setUp = row.setUpForYear(1).get("")
        let mainEvent = row.mainEventForYear(1).get("")
        check setUp.len > 0
        check row.temporaryMapForYear(1).isSome
        let plan = planFor(row.id, row.displayName, row.locationName,
                           row.startTime, row.endTime, setUp, mainEvent, 1)
        check plan.id == id
        check plan.exitTime == festivalExitTime(id)
      check festivalData(dataset, "spring13").get.playerControlForYear(1).get ==
        "eggFestival"
      check festivalData(dataset, "summer11").get.playerControlForYear(1).get ==
        "luau"
      check festivalData(dataset, "winter25").get.hasMainEventForYear(1) == false

suite "festival days: classification and exit time":
  test "all eight Data/Festivals days resolve to their mechanic":
    check classifyMechanic("spring13", "") == fmEggHunt
    check classifyMechanic("winter8", "") == fmIceFishing
    check classifyMechanic("summer11", "") == fmLuauSoup
    check classifyMechanic("spring24", "") == fmFlowerDance
    check classifyMechanic("fall16", "") == fmGrangeDisplay
    check classifyMechanic("winter25", "") == fmSecretSanta
    check classifyMechanic("summer28", "") == fmJellies
    check classifyMechanic("fall27", "") == fmSpiritEve
    check classifyMechanic("unknown", "") == fmScripted

  test "the armed playerControl sequence wins over the id":
    check classifyMechanic("winter25", "eggHunt") == fmEggHunt
    check classifyMechanic("spring13", "iceFishing") == fmIceFishing

  test "event exit clock: 24:00 for jellies and Spirit's Eve":
    check festivalExitTime("summer28") == 2400
    check festivalExitTime("fall27") == 2400
    check festivalExitTime("spring13") == 2200
    check festivalExitTime("winter25") == 2200

  test "planFor resolves a real Egg Festival set-up":
    let setUp = "fallFest/27 60/farmer 12 54 1/changeToTemporaryMap Town-EggFestival/" &
                "viewport -1000 -1000/loadActors Set-Up/playerControl eggFestival"
    let mainEvent = "pause 500/playMusic none/speak Lewis \"Let the egg hunt begin!\""
    let plan = planFor("spring13", "Egg Festival", "Town", 900, 1400,
                       setUp, mainEvent, 1)
    check plan.mechanic == fmEggHunt
    check plan.hasMainEvent
    check plan.host == "Lewis"
    check plan.exitTime == 2200

suite "festival days: Stardew Valley Fair grange":
  test "an empty display scores the base plus the ideal-slot bonus":
    check judgeGrange([]) == 23

  test "nine empty slots lose two points each":
    var slots: array[9, GrangeEntry]
    check judgeGrange(slots) == 5

  test "quality, sell price and category diversity add up":
    # The vanilla display is always padded to nine slots, so eight are empty.
    var entries: array[9, GrangeEntry]
    entries[0] = GrangeEntry(present: true, quality: 2, sellPrice: 400,
                             category: -4)
    # 14 base + 3 quality + 3 price tiers + 5 diversity + (9 - 16) empty
    check judgeGrange(entries) == 18

  test "mayor's shorts force the -666 result":
    let entries = @[GrangeEntry(present: true, quality: 0, sellPrice: 20,
                                category: -4, mayorShorts: true)]
    check judgeGrange(entries) == -666

  test "placement mirrors interpretGrangeResults":
    check grangePlayerIndex(90) == 0
    check grangePlayerIndex(89) == 1
    check grangePlayerIndex(75) == 1
    check grangePlayerIndex(74) == 2
    check grangePlayerIndex(60) == 2
    check grangePlayerIndex(59) == 3
    check grangePlayerIndex(-666) == 3

suite "festival days: Luau soup":
  test "an empty pot is neutral":
    let verdict = soupVerdict([])
    check verdict.tier == 5
    check verdict.friendshipDelta == 0

  test "a high quality ingredient earns the best reaction":
    let verdict = soupVerdict([SoupIngredient(quality: 2, price: 160,
                                             edibility: 20)])
    check verdict.tier == 4
    check verdict.friendshipDelta == 120

  test "a good ingredient earns the middle reaction":
    let verdict = soupVerdict([SoupIngredient(quality: 0, price: 100,
                                             edibility: 5)])
    check verdict.tier == 3
    check verdict.friendshipDelta == 60

  test "inedible ingredients poison the pot":
    let verdict = soupVerdict([SoupIngredient(quality: 0, price: 5,
                                             edibility: -100)])
    check verdict.tier == 0
    check verdict.friendshipDelta == -100

  test "mayor's shorts short-circuit to the purple reaction":
    let verdict = soupVerdict([SoupIngredient(quality: 4, price: 999,
                                             edibility: 99, mayorShorts: true),
                              SoupIngredient(quality: 0, price: 1,
                                             edibility: -200)])
    check verdict.tier == 6

  test "the worst ingredient wins and deltas accumulate":
    let verdict = soupVerdict([SoupIngredient(quality: 2, price: 160,
                                             edibility: 20),
                              SoupIngredient(quality: 0, price: 5,
                                             edibility: 0)])
    check verdict.tier == 1
    check verdict.friendshipDelta == 70

  test "multiplayer with fewer ingredients than players is neutral":
    let verdict = soupVerdict([SoupIngredient(quality: 2, price: 160,
                                             edibility: 20)], players = 2)
    check verdict.tier == 5

suite "festival days: Flower Dance ask":
  test "a spouse always accepts":
    check flowerDanceAnswer(0, married = true, hasPartner = true,
                            isSpouse = true) == daAcceptSpouse

  test "four hearts, unmarried and free accepts":
    check flowerDanceAnswer(1000, married = false, hasPartner = false,
                            isSpouse = false) == daAccept

  test "below four hearts declines":
    check flowerDanceAnswer(999, married = false, hasPartner = false,
                            isSpouse = false) == daDecline

  test "a taken partner refuses":
    check flowerDanceAnswer(2000, married = false, hasPartner = true,
                            isSpouse = false) == daHasPartner

  test "a married NPC declines":
    check flowerDanceAnswer(2000, married = true, hasPartner = false,
                            isSpouse = false) == daDecline

suite "festival days: contests":
  test "egg hunt thresholds match the player count":
    check eggHuntThreshold(1) == 9
    check eggHuntThreshold(2) == 6
    check eggHuntThreshold(3) == 5
    check eggHuntThreshold(4) == 4
    check eggHuntWon(9)
    check not eggHuntWon(8)
    check eggHuntWon(6, players = 2)

  test "ice fishing needs five":
    check iceFishingWon(5)
    check not iceFishingWon(4)

suite "festival days: Winter Star secret santa":
  test "recipient and giver differ and the draw is deterministic":
    var a = initCompatRandom(1234)
    var b = initCompatRandom(1234)
    let participants = @["Abigail", "Alex", "Caroline", "Demetrius", "Elliott"]
    let pairA = winterStarPair(participants, a)
    let pairB = winterStarPair(participants, b)
    check pairA == pairB
    check pairA.recipient == pairB.recipient
    check pairA.santa != pairA.recipient

  test "a single participant is their own santa":
    var rng = initCompatRandom(7)
    let pair = winterStarPair(@["Lewis"], rng)
    check pair.recipient == "Lewis"
    check pair.santa == "Lewis"
