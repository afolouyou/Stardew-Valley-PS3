## Wave 6 lane PROGRESSAO3: special orders, TV listings and achievements.
## Inline fixtures only (no game assets, no session, no renderer).

import std/[json, options, sets, strutils, tables, unittest]
import stardew_ps3/save_xml
import stardew_ps3/content/[achievements_data, special_orders_data, tv_data]
import stardew_ps3/sim/[achievements, special_orders, tv]
import stardew_ps3/ui/quest_log

const ordersJson = """
{"Gus": {
  "Name": "Giant Omelet", "Requester": "Gus", "Duration": 1,
  "Repeatable": false, "RequiredTags": "", "Condition": "",
  "OrderType": "", "SpecialRule": "", "Text": "Bring eggs",
  "Objectives": [
    {"Type": "Collect", "Text": "Collect eggs", "RequiredCount": "24",
     "Data": {"AcceptedContextTags": "egg_item"}},
    {"Type": "Donate", "Text": "Donate eggs", "RequiredCount": "24",
     "Data": {"DropBox": "GusFridge", "DropBoxGameLocation": "Saloon",
              "DropBoxIndicatorLocation": "18 15",
              "AcceptedContextTags": "egg_item"}}
  ],
  "Rewards": [
    {"Type": "Money", "Data": {"Amount": "3000"}},
    {"Type": "Mail", "Data": {"MailReceived": "gusOmelet"}}
  ]
},
"Pam": {
  "Name": "Pam's Juice", "Requester": "Pam", "Duration": 0,
  "RequiredTags": "season_spring", "OrderType": "",
  "Objectives": [
    {"Type": "Collect", "Text": "Juice", "RequiredCount": "12",
     "Data": {"AcceptedContextTags": "juice_item"}}
  ],
  "Rewards": [{"Type": "Friendship", "Data": {}}]
}}
"""

const tvJson = """
{"CookingChannel": {"1": "Stir Fry/Stir Fry is healthy.", "32": "Omelet/Beat the eggs."},
 "TipChannel": {"0": "Check the TV every morning.", "7": "Water your crops."}}
"""

const achievementsJson = """
{"0": "Greenhorn (15k)^Earn 15,000g^true^-1^18",
 "1": "Cowpoke (50k)^Earn 50,000g^true^0^21",
 "6": "A New Friend^Reach a 5-heart friend level.^true^-1^14",
 "44": "Perfection^Reach the summit.^true^-1^2"}
"""

const saveFixture = """
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Prog</name><money>1000</money><items><Item xsi:nil="true" /></items></player><specialOrders /></SaveGame>
"""

proc orderTable(): Table[string, SpecialOrderDef] =
  parseSpecialOrderTable(parseJson(ordersJson))

proc achievementDefs(): seq[AchievementDef] =
  parseAchievementDefs(parseJson(achievementsJson))

suite "wave6 special orders":
  test "the JSON parser keeps objectives and rewards":
    let orders = orderTable()
    check orders.len == 2
    let gus = orders["Gus"]
    check gus.name == "Giant Omelet"
    check gus.requester == "Gus"
    check gus.duration == 1
    check gus.objectives.len == 2
    check gus.objectives[0].kind == ookCollect
    check gus.objectives[0].requiredCount == 24
    check gus.objectives[1].kind == ookDonate
    check gus.objectives[1].dropBox == "GusFridge"
    check gus.objectives[1].dropBoxLocation == "Saloon"
    check gus.objectives[1].dropBoxX == 18
    check gus.objectives[1].dropBoxY == 15
    check gus.rewards.len == 2
    check gus.rewards[0].kind == orkMoney
    check gus.rewards[1].kind == orkMail

  test "accepting seeds due date, money and mail":
    let order = initActiveOrder(orderTable()["Gus"], 10)
    check order.dueDate == 24          # TwoWeeks = 14 days
    check order.status == osInProgress
    check order.rewardMoney == 3000
    check order.rewardMail == @["gusOmelet"]
    check order.objectives[0].maxCount == 24

  test "collect and donate objectives advance from the held item":
    var order = initActiveOrder(orderTable()["Gus"], 10)
    check order.progress(ookCollect, @["egg_item"], 10) == 1
    check order.objectives[0].current == 10
    # Wrong tag advances nothing.
    check order.progress(ookCollect, @["item_bug_meat"], 5) == 0
    let donated = order.donateHeld(@["egg_item"], 30)
    check donated.accepted
    check donated.message == "Donated 24 to Saloon"
    check order.objectives[1].current == 24
    check not donated.completed          # collect is still at 10
    discard order.progress(ookCollect, @["egg_item"], 100)
    check order.objectives[0].current == 24
    check order.status == osComplete

  test "negative context tags exclude an item":
    check contextTagMatches("!forage_item, category_vegetable",
                            @["category_vegetable"])
    check not contextTagMatches("!forage_item, category_vegetable",
                                @["category_vegetable", "forage_item"])

  test "expiry fails an incomplete order and leaves a complete one":
    var late = initActiveOrder(orderTable()["Gus"], 0)
    check late.expireIfLate(100)
    check late.status == osFailed
    var done = initActiveOrder(orderTable()["Gus"], 0)
    done.status = osComplete
    check not done.expireIfLate(100)

  test "the board filters taken, off-season and Qi orders":
    let orders = orderTable()
    let defs = @[orders["Gus"], orders["Pam"]]
    let active = @[initActiveOrder(orders["Gus"], 0)]
    let spring = availableOrders(defs, 0, active, "spring")
    check spring.len == 1              # Gus is taken, Pam is in season
    check spring[0].key == "Pam"
    let winter = availableOrders(defs, 0, @[], "winter")
    check winter.len == 1              # Pam is spring-only
    check winter[0].key == "Gus"

suite "wave6 TV":
  test "cooking and tip keys follow the 224-day cycle":
    check cookingKey(0) == "32"
    check cookingKey(1) == "0"     # 1 div 7 = 0 -> no entry, falls back
    check cookingKey(7) == "1"
    check cookingKey(224) == "32"
    check tipKey(0) == "0"
    check tipKey(224) == "0"
    check tipKey(7) == "7"

  test "the JSON parser splits the two channels":
    let data = parseTvData(parseJson(tvJson))
    check data.cooking.len == 2
    check data.tips.len == 2
    check data.tips["0"] == "Check the TV every morning."

  test "Sunday airs the cooking show and Monday the tip show":
    check tvcCooking in channelsFor(6, 0)
    check tvcTip in channelsFor(0, 0)
    check tvcTip in channelsFor(3, 0)
    check tvcCooking notin channelsFor(2, 3)   # Wednesday needs a week played
    check tvcCooking in channelsFor(2, 8)
    check tvcFishing notin channelsFor(0, 0)
    check tvcFishing in channelsFor(0, 0, hasPamChannel = true)

  test "a cooking program exposes the recipe and the known flag":
    let data = parseTvData(parseJson(tvJson))
    let first = cookingProgram(data, 0, [])
    check first.isSome
    check first.get.recipeName == "Omelet"
    check first.get.text == "Beat the eggs."
    check not first.get.knownRecipe
    let known = cookingProgram(data, 0, ["Omelet"])
    check known.get.knownRecipe
    let tip = tipProgram(data, 7)
    check tip.isSome
    check tip.get.text == "Water your crops."

suite "wave6 achievements":
  test "rows parse into name/description/prerequisite/sort":
    let defs = achievementDefs()
    check defs.len == 4
    var greenhorn: AchievementDef
    for def in defs:
      if def.index == 0: greenhorn = def
    check greenhorn.name == "Greenhorn (15k)"
    check greenhorn.secret
    check greenhorn.prerequisite == -1
    check greenhorn.sortOrder == 18

  test "money milestones unlock in prerequisite order":
    let defs = achievementDefs()
    var earned = initHashSet[int]()
    check evaluate(defs, earned, AchievementStats(totalMoneyEarned: 10_000)).len == 0
    let unlocked = evaluate(defs, earned, AchievementStats(totalMoneyEarned: 60_000))
    check 0 in unlocked
    check 1 in unlocked
    for index in unlocked:
      earned.incl index
    # The prerequisite is now satisfied, so a later pass can add nothing new.
    check evaluate(defs, earned, AchievementStats(totalMoneyEarned: 60_000)).len == 0

  test "friendship and unknown conditions":
    let defs = achievementDefs()
    var earned = initHashSet[int]()
    let friend = evaluate(defs, earned, AchievementStats(maxFriendshipHearts: 5))
    check 6 in friend
    # Perfection has no derivable counter, so it stays locked.
    check 44 notin friend

  test "a locked secret row hides its name":
    let defs = achievementDefs()
    let rows = progressList(defs, initHashSet[int]())
    var secretRow: AchievementProgress
    for row in rows:
      if row.index == 0: secretRow = row
    check secretRow.name == "???"
    check secretRow.description == "Secret achievement"
    let unlockedRows = progressList(defs, toHashSet([0]))
    for row in unlockedRows:
      if row.index == 0:
        check row.name == "Greenhorn (15k)"
    check countUnlocked(defs, toHashSet([0, 1])) == 2

suite "wave6 progression panel":
  test "the new pages extend the page strip without moving the old ones":
    check shiftPage(qlpQuests, 1) == qlpCommunity
    check shiftPage(qlpQuests, 2) == qlpJoja
    check shiftPage(qlpQuests, 3) == qlpSpecialOrders
    check shiftPage(qlpQuests, 4) == qlpTv
    check shiftPage(qlpQuests, 5) == qlpAchievements
    check shiftPage(qlpAchievements, 1) == qlpAchievements

  test "row counts and confirm wiring for the new pages":
    var state = QuestLogState()
    state.openQuestLog(qlpTv)
    check state.rowCount(3, 4, 5, 6, 7, 8) == 7
    check state.handle(QuestLogInput(down: true), 3, 4, 5, 6, 7, 8) == qlaChanged
    check state.cursor == 1
    check state.handle(QuestLogInput(confirm: true), 3, 4, 5, 6, 7, 8) == qlaConfirm
    check state.handle(QuestLogInput(back: true), 3, 4, 5, 6, 7, 8) == qlaClose

suite "wave6 special order save sync":
  test "an empty board round-trips byte for byte":
    let save = loadSaveXml(saveFixture)
    check save.state.specialOrders.len == 0
    check save.toXml() == saveFixture

  test "an accepted order gets a typed node that reloads":
    let save = loadSaveXml(saveFixture)
    let def = orderTable()["Gus"]
    var order = initActiveOrder(def, 10)
    discard order.progress(ookCollect, @["egg_item"], 5)
    save.state.specialOrders.add order
    let written = save.toXml()
    check "<SpecialOrder>" in written
    check "<questKey>Gus</questKey>" in written
    check "<currentCount>5</currentCount>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.specialOrders.len == 1
    check reloaded.state.specialOrders[0].key == "Gus"
    check reloaded.state.specialOrders[0].objectives[0].current == 5
    check reloaded.state.specialOrders[0].rewardMoney == 3000
    # Round-trip of the rewritten save is now stable.
    check reloaded.toXml() == written

  test "retiring an order removes exactly its node":
    let save = loadSaveXml(saveFixture)
    save.state.specialOrders.add initActiveOrder(orderTable()["Gus"], 10)
    let written = save.toXml()
    check "<SpecialOrder>" in written
    let reloaded = loadSaveXml(written)
    reloaded.state.specialOrders.setLen(0)
    let cleaned = reloaded.toXml()
    check "<SpecialOrder>" notin cleaned
    check "<specialOrders />" in cleaned
