## Wave 11 events/audio lane: event-VM fidelity fixes (warpFarmers arg layout,
## fork flag gating, questionAnswered tracking, quote/escape splitting) and the
## per-monster-family cue mapping.
##
## Pure host tests: no PS3 toolchain, renderer or game assets required.

import std/[options, sets, strutils, tables, unittest]

import stardew_ps3/content/events_data
import stardew_ps3/host/locations
import stardew_ps3/sim/[event_commands, event_script]

proc newVm(script: string): EventVm =
  initEventVm("none/-1000 -1000/farmer 1 1 2/" & script,
              farmerTileX = 1, farmerTileY = 1)

proc farmerTile(vm: EventVm): tuple[x, y: int] =
  let index = vm.findActor("farmer")
  (vm.actors[index].actorTileX, vm.actors[index].actorTileY)

suite "wave11 event argument splitting":
  test "an escaped quote stays inside the quoted argument":
    # ArgUtility.SplitQuoteAware with keepQuotesAndEscapes: false.
    let args = splitArgs("message \"He said \\\"hi\\\" now\"")
    check args.len == 2
    check args[1] == "He said \"hi\" now"

  test "a backslash that is not escaping a quote is kept":
    # Asset paths like Strings\Movies must survive verbatim.
    let args = splitArgs("speak Abigail \"[LocalizedText Strings\\Movies:Title]\"")
    check args.len == 3
    check args[2] == "[LocalizedText Strings\\Movies:Title]"

suite "wave11 warpFarmers":
  test "single player uses the first triplet when the script lists one":
    # Event.cs:622-680: triplets ... offset direction ... default triplet.
    var vm = newVm("warpFarmers 5 6 2 up 10 10 1")
    discard vm.stepEvent(16)
    check vm.farmerTile == (5, 6)
    check vm.errors.len == 0

  test "single player falls back to the default triplet":
    var vm = newVm("warpFarmers up 10 11 3")
    discard vm.stepEvent(16)
    check vm.farmerTile == (10, 11)

  test "an invalid triplet count logs and skips instead of stalling":
    var vm = newVm("warpFarmers 5 6 up 10 10 1/message after")
    let effects = vm.stepEvent(16)
    check vm.errors.len == 1
    check "warpFarmers" in vm.errors[0]
    var line = ""
    for effect in effects:
      if effect.kind == efDialogue:
        line = effect.text
    check line == "after"

  test "an invalid offset direction logs and skips":
    var vm = newVm("warpFarmers 5 6 2 sideways 10 10 1")
    discard vm.stepEvent(16)
    check vm.errors.len == 1

suite "wave11 fork flag gating":
  test "unseeded flags keep the branch (no false skip)":
    var vm = newVm("fork flagKey subKey")
    let effects = vm.stepEvent(16)
    check effects.len == 1
    check effects[0].kind == efScriptRequest
    check effects[0].text == "subKey"
    check vm.requestScriptPending

  test "a seeded mail flag opens the branch":
    var vm = newVm("fork flagKey subKey")
    vm.seedPlayerFlags(["flagKey"])
    let effects = vm.stepEvent(16)
    check effects.len == 1
    check effects[0].kind == efScriptRequest

  test "a seeded missing flag skips to the next command":
    # Event.cs:1811-1830: no mail and no answered question -> CurrentCommand++.
    var vm = newVm("fork flagKey subKey/message after")
    vm.seedPlayerFlags(["otherFlag"])
    let effects = vm.stepEvent(16)
    var asked = false
    var line = ""
    for effect in effects:
      if effect.kind == efScriptRequest: asked = true
      if effect.kind == efDialogue: line = effect.text
    check not asked
    check line == "after"

  test "questionAnswered toggles the set fork reads":
    var vm = newVm("questionAnswered q1/fork q1 subKey")
    vm.seedPlayerFlags([])
    let effects = vm.stepEvent(16)
    check vm.questionsAnswered == @["q1"]
    var asked = false
    for effect in effects:
      if effect.kind == efScriptRequest: asked = true
    check asked
    # questionAnswered q1 false removes it again (Event.cs:3694-3706).
    var vm2 = newVm("questionAnswered q1/questionAnswered q1 false/fork q1 subKey")
    vm2.seedPlayerFlags([])
    let effects2 = vm2.stepEvent(16)
    check vm2.questionsAnswered.len == 0
    var asked2 = false
    for effect in effects2:
      if effect.kind == efScriptRequest: asked2 = true
    check not asked2

  test "addMailReceived false removes the flag":
    var vm = newVm("addMailReceived flagKey/addMailReceived flagKey false/" &
                   "fork flagKey subKey")
    vm.seedPlayerFlags([])
    discard vm.stepEvent(16)
    check "flagKey" notin vm.mailReceived

suite "wave11 monster cues":
  test "slime family uses the slime pair":
    check monsterHitSfx("Green Slime") == sfxSlimeHit
    check monsterDeathSfx("Frost Jelly") == sfxSlimeDead
    check monsterDeathSfx("Sludge") == sfxSlimeDead

  test "skeleton, shadow, serpent, magma and golem families":
    check monsterHitSfx("Skeleton") == sfxSkeletonHit
    check monsterDeathSfx("Skeleton") == sfxSkeletonDie
    check monsterHitSfx("Shadow Brute") == sfxShadowHit
    check monsterDeathSfx("Shadow Shaman") == sfxShadowDie
    check monsterHitSfx("Serpent") == sfxSerpentHit
    check monsterDeathSfx("Serpent") == sfxSerpentDie
    check monsterHitSfx("Magma Sprite") == sfxMagmaHit
    check monsterDeathSfx("Magma Crab") == sfxMagmaDie
    check monsterHitSfx("Stone Golem") == sfxRockGolemHit
    check monsterDeathSfx("Stone Golem") == sfxRockGolemDie

  test "unknown monsters keep the generic pair":
    check monsterHitSfx("Bat") == sfxHitEnemy
    check monsterDeathSfx("Bat") == sfxMonsterDead
    check monsterHitSfx("") == sfxHitEnemy

suite "wave11 event preconditions":
  test "HostOrLocalMail ignores mailForTomorrow":
    # Preconditions.cs:101-112 only checks host/local mailReceived; the
    # "for tomorrow" mailbox queue is unrelated.
    var ctx = EventContext(mailReceived: ["today"].toHashSet,
                           mailForTomorrow: ["tomorrow"].toHashSet)
    var rollIndex = 0
    check evaluatePrecondition(parseEventPrecondition("*n today"), ctx, [], rollIndex)
    check not evaluatePrecondition(parseEventPrecondition("*n tomorrow"), ctx,
                                   [], rollIndex)

  test "NotHostOrLocalMail is the exact negation":
    var ctx = EventContext(mailReceived: ["today"].toHashSet)
    var rollIndex = 0
    check not evaluatePrecondition(parseEventPrecondition("*l today"), ctx,
                                   [], rollIndex)
    check evaluatePrecondition(parseEventPrecondition("*l other"), ctx,
                               [], rollIndex)

  test "NpcVisibleHere requires the NPC to be present and visible":
    # Preconditions.cs:489-503 checks location.characters and !IsInvisible.
    var ctx = EventContext(npcsHere: ["Abigail"].toHashSet,
                           npcsVisible: ["Abigail"].toHashSet)
    var rollIndex = 0
    check evaluatePrecondition(parseEventPrecondition("p Abigail"), ctx, [], rollIndex)
    ctx.npcsVisible = initHashSet[string]()
    check not evaluatePrecondition(parseEventPrecondition("p Abigail"), ctx,
                                   [], rollIndex)
    ctx.npcsVisible = ["Abigail"].toHashSet
    ctx.npcsHere = initHashSet[string]()
    check not evaluatePrecondition(parseEventPrecondition("p Abigail"), ctx,
                                   [], rollIndex)
