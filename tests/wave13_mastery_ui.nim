## Wave 13 lane MASTERY-UI: the MasteryTrackerMenu pad state machine, the
## Mastery Cave pedestal actions, and Data/Buffs ActionsOnApply through
## sim/trigger_actions. Every rule cites the vanilla source it mirrors.

import std/[sets, tables, unittest]
import stardew_ps3/sim/[buffs, food, items, mastery, model, trigger_actions]
import stardew_ps3/ui/mastery_ui
import stardew_ps3/content/actions

suite "mastery menu state":
  test "the overview pedestal opens on the overview with the first track":
    var menu: MasteryMenuState
    menu.openMasteryMenu()
    check menu.open
    check menu.page == mpOverview
    check menu.track == msFarming

  test "a skill pedestal opens its own track":
    var menu: MasteryMenuState
    menu.openMasteryMenu(4)
    check menu.page == mpTrack
    check menu.track == msCombat
    check masterySkillName(menu.track) == "Combat"

  test "left/right cycles the five tracks and clamps at the ends":
    var menu: MasteryMenuState
    let data = MasteryMenuData()
    menu.openMasteryMenu()
    check menu.handle(MasteryMenuInput(right: true), data) == mmaChanged
    check menu.track == msFishing
    check menu.handle(MasteryMenuInput(left: true), data) == mmaChanged
    check menu.track == msFarming
    # Already at the first track: nothing changes.
    check menu.handle(MasteryMenuInput(left: true), data) == mmaNone
    for _ in 0 ..< 10:
      discard menu.handle(MasteryMenuInput(right: true), data)
    check menu.track == msCombat

  test "Cross in the overview opens the selected track":
    var menu: MasteryMenuState
    let data = MasteryMenuData()
    menu.openMasteryMenu()
    discard menu.handle(MasteryMenuInput(right: true), data)  # fishing
    check menu.handle(MasteryMenuInput(confirm: true), data) == mmaOpenTrack
    check menu.page == mpTrack
    check menu.track == msFishing
    check menu.cursor == 0

  test "Up/Down walks the three reward rows and clamps":
    var menu: MasteryMenuState
    menu.openMasteryMenu(0)
    let data = MasteryMenuData()
    check menu.handle(MasteryMenuInput(down: true), data) == mmaChanged
    check menu.cursor == 1
    discard menu.handle(MasteryMenuInput(down: true), data)
    check menu.cursor == 2
    check menu.handle(MasteryMenuInput(down: true), data) == mmaNone
    check menu.handle(MasteryMenuInput(up: true), data) == mmaChanged
    check menu.cursor == 1
    menu.clampCursor()
    check menu.cursor == 1

  test "Circle closes the panel from either page":
    var menu: MasteryMenuState
    menu.openMasteryMenu(2)
    check menu.handle(MasteryMenuInput(back: true), MasteryMenuData()) == mmaClose
    check not menu.open
    # A closed menu swallows nothing.
    check menu.handle(MasteryMenuInput(confirm: true), MasteryMenuData()) ==
      mmaNone

  test "claiming needs an unspent level and an unclaimed track":
    var stats = initTable[string, int]()
    var data = masteryMenuData(stats)
    check data.available == 0
    check not canClaimTrack(data, msFarming)
    stats[MasteryExpKey] = 10000
    data = masteryMenuData(stats)
    check data.available == 1
    check canClaimTrack(data, msFarming)
    stats[masteryStatKey(msFarming)] = 1
    data = masteryMenuData(stats)
    check not canClaimTrack(data, msFarming)
    check canClaimTrack(data, msMining)
    stats[MasteryLevelsSpentKey] = 1
    data = masteryMenuData(stats)
    check not canClaimTrack(data, msMining)

  test "Cross on a claimable track asks the host to claim":
    var menu: MasteryMenuState
    menu.openMasteryMenu(3)
    var stats = initTable[string, int]()
    stats[MasteryExpKey] = 25000
    check menu.handle(MasteryMenuInput(confirm: true),
                      masteryMenuData(stats)) == mmaClaim
    stats[MasteryLevelsSpentKey] = 2
    check menu.handle(MasteryMenuInput(confirm: true),
                      masteryMenuData(stats)) == mmaNone

  test "the skill name round-trips through the pedestal suffix":
    for skill in MasterySkill:
      check masterySkillFromName(masterySkillName(skill)) == skill

suite "mastery cave map actions":
  test "the centre pedestal parses as its own action":
    check parseMapAction("MasteryCave_Pedestal").kind == mapActionMasteryPedestal

  test "each skill pedestal keeps its suffix":
    for name in ["Farming", "Fishing", "Foraging", "Mining", "Combat"]:
      let action = parseMapAction("MasteryCave_" & name)
      check action.kind == mapActionMasteryTrack
      check action.targetName == name

suite "trigger actions":
  test "IncrementStat parses and updates the stats table":
    let action = parseTriggerAction("IncrementStat blessingOfWaters 3")
    check action.kind == takIncrementStat
    check action.target == "blessingOfWaters"
    check action.value == 3
    var farmer = initGameSave().farmer
    check applyTriggerAction(action, farmer)
    check farmer.playerStats["blessingOfWaters"] == 3
    check applyTriggerAction(action, farmer)
    check farmer.playerStats["blessingOfWaters"] == 6

  test "AddMail resolves Current to the farmer and is idempotent":
    let action = parseTriggerAction("AddMail Current abbySpiritBoard")
    check action.kind == takAddMail
    check action.target == "abbySpiritBoard"
    var farmer = initGameSave().farmer
    check applyTriggerAction(action, farmer)
    check "abbySpiritBoard" in farmer.mail.received
    check applyTriggerAction(action, farmer)
    var count = 0
    for entry in farmer.mail.received:
      if entry == "abbySpiritBoard": inc count
    check count == 1

  test "MarkEventSeen records the event id":
    let action = parseTriggerAction("MarkEventSeen Current 2111194")
    check action.kind == takMarkEventSeen
    var farmer = initGameSave().farmer
    check applyTriggerAction(action, farmer)
    check "2111194" in farmer.eventsSeen

  test "unknown and malformed lines are reported, not applied":
    var farmer = initGameSave().farmer
    let leftovers = applyTriggerActions(
      ["IncrementStat blessingOfWaters 1", "DoTheThing 12",
       "IncrementStat onlyKey"], farmer)
    check leftovers == @["DoTheThing 12", "IncrementStat onlyKey"]
    check farmer.playerStats["blessingOfWaters"] == 1
    check parseTriggerAction("DoTheThing 12").kind == takUnsupported
    check parseTriggerAction("").kind == takUnsupported

suite "buffs ActionsOnApply":
  test "a named buff carries its actions into the meal result":
    var named = initTable[string, NamedBuffData]()
    named["statue"] = NamedBuffData(
      id: "statue", displayName: "Blessing of Waters",
      durationMs: 60000, iconSheetIndex: 3,
      actionsOnApply: @["IncrementStat blessingOfWaters 3"])
    var farmer = initGameSave().farmer
    var item = initItemStack("Object", "346", 1)
    item.edibility = 20
    let inline = FoodBuffData(id: "Blessing", buffId: "statue",
                              durationMinutes: 0)
    let outcome = eatFood(item, farmer, @[inline], isDrink = true,
                          namedBuffs = named)
    check outcome.status == eatOk
    check outcome.appliedActions == @["IncrementStat blessingOfWaters 3"]
    check farmer.buffs.applied[0].actionsOnApply ==
      @["IncrementStat blessingOfWaters 3"]
    let leftovers = applyTriggerActions(outcome.appliedActions, farmer)
    check leftovers.len == 0
    check farmer.playerStats["blessingOfWaters"] == 3

  test "an inline food buff without a named row carries no actions":
    var farmer = initGameSave().farmer
    var item = initItemStack("Object", "216", 1)
    item.edibility = 20
    let inline = FoodBuffData(id: "Food", durationMinutes: 10,
                              attributes: BuffAttributes(luckLevel: 1))
    let outcome = eatFood(item, farmer, @[inline])
    check outcome.appliedActions.len == 0
    check farmer.buffs.applied[0].actionsOnApply.len == 0
