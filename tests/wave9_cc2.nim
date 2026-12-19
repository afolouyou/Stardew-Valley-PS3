## Wave 9 lane CC2: bundle reward strings, missed rewards, area-6 note gate,
## the area restore cutscene, Joja completion and Morris's dialogue branches.
##
## Every expectation cites the decompiled rule it mirrors; the rows are the
## same inline Data/Bundles shape used by wave7_ccjoja.

import std/[tables, unittest]
import stardew_ps3/sim/[community_center, progression]

proc bundleRows(): Table[int, BundleDef] =
  var definitions = initTable[int, BundleDef]()
  definitions[0] = parseBundle(
    "Pantry/0", "Spring Crops/O 465 20/24 1 0 188 1 0 190 1 0 192 1 0/0///Spring Crops")
  definitions[1] = parseBundle(
    "Pantry/1", "Summer Crops/O 621 1/256 1 0 260 1 0/3///Summer Crops")
  definitions[23] = parseBundle("Vault/23", "2,500g/O 220 3/-1 2500 2500/4///2,500g")
  definitions[36] = parseBundle(
    "Abandoned Joja Mart/36",
    "The Missing//348 1 1 807 1 0 74 1 0 454 5 2 795 1 2 445 1 0/1/5//The Missing")
  definitions

suite "bundle reward strings":
  test "the legacy prefixes map to the port item types":
    # Utility.getItemFromStandardTextDescription (Utility.cs:3661-3830).
    let objectReward = parseBundleReward("O 465 20")
    check objectReward.parsed
    check objectReward.itemType == "Object"
    check objectReward.itemId == "465"
    check objectReward.stack == 20
    check parseBundleReward("BO 9 1").itemType == "BigCraftable"
    check parseBundleReward("W 1 1").itemType == "MeleeWeapon"
    # A ring prefix still creates an Object (IL_026b).
    check parseBundleReward("R 520 1").itemType == "Object"
    check parseBundleReward("H 0 1").itemType == "Hat"
    check parseBundleReward("B 503 1").itemType == "Boots"
    check parseBundleReward("F 1300 1").itemType == "Furniture"

  test "blueprint prefixes carry the recipe flag":
    let objectRecipe = parseBundleReward("BL 5 1")
    check objectRecipe.parsed
    check objectRecipe.itemType == "Object"
    check objectRecipe.isRecipe
    let bigRecipe = parseBundleReward("BBL 12 1")
    check bigRecipe.itemType == "BigCraftable"
    check bigRecipe.isRecipe

  test "clothing ids split shirt from pants at 1000":
    check parseBundleReward("C 1000 1").itemType == "Shirt"
    check parseBundleReward("C 999 1").itemType == "Pants"

  test "malformed or unknown rows are rejected":
    check not parseBundleReward("").parsed
    check not parseBundleReward("O 465").parsed
    check not parseBundleReward("Z 1 1").parsed

suite "pending and missed bundle rewards":
  test "pending rewards are listed per area":
    let definitions = bundleRows()
    var state = initCommunityCenter()
    state.bundleRewards[0] = true
    state.bundleRewards[1] = true
    state.bundleRewards[23] = true
    check pendingBundleRewards(state, definitions, 0) == @[0, 1]
    check pendingBundleRewards(state, definitions, 2).len == 0
    check pendingBundleRewards(state, definitions, 4) == @[23]

  test "a completed area feeds its ungrabbed rewards to the chest":
    # CommunityCenter.checkForMissedRewards (CommunityCenter.cs:572-603).
    let definitions = bundleRows()
    var state = initCommunityCenter()
    state.bundleRewards[0] = true
    state.bundleRewards[23] = true
    check missedBundleRewards(state, definitions).len == 0
    state.areasComplete[0] = true
    check missedBundleRewards(state, definitions) == @[0]
    state.areasComplete[4] = true
    check missedBundleRewards(state, definitions) == @[0, 23]
    # Grabbing the reward clears the pending flag and the chest entry.
    discard collectBundleReward(state, definitions, 0)
    check missedBundleRewards(state, definitions) == @[23]

suite "area 6 Junimo note":
  test "the abandoned Joja Mart note waits for event 191393":
    # CommunityCenter.shouldNoteAppearInArea (CommunityCenter.cs:500-505).
    let definitions = bundleRows()
    var state = initCommunityCenter()
    state.initBundleState(definitions)
    check not state.shouldNoteAppearInArea(definitions, 6)
    check state.shouldNoteAppearInArea(definitions, 6, ["191393"])
    # A completed bundle removes the note regardless of the event.
    state.bundles[36] = @[true]
    check not state.shouldNoteAppearInArea(definitions, 6, ["191393"])

suite "area restore cutscene":
  test "the phases follow the decompiled timers":
    # CommunityCenter.cs:858-870, :889-1032.
    var restore = startRestoreArea(3)
    check restore.active
    check restore.area == 3
    check restore.phase == rpPause
    check restore.timerMs == RestorePauseMs
    var events = updateRestoreArea(restore, RestorePauseMs)
    check rePlayerJump in events
    check restore.phase == rpJunimoAppear
    check restore.timerMs == RestoreJunimoMs
    events = updateRestoreArea(restore, RestoreJunimoMs)
    check restore.phase == rpGlow
    var elapsed = 0
    var loaded = false
    while not loaded and elapsed < 20000:
      events = updateRestoreArea(restore, 16)
      elapsed += 16
      if reAreaLoaded in events:
        loaded = true
    check loaded
    # ~3.3 s glow fill plus the 5.2 s hold.
    check elapsed > 8000
    check elapsed < 9500
    events = updateRestoreArea(restore, RestoreAfterMs)
    check reFinished in events
    check not restore.active
    check restore.phase == rpDone

  test "an inactive state produces no events":
    var restore: RestoreAreaState
    check updateRestoreArea(restore, 16).len == 0
    check not restore.active

suite "Joja completion":
  test "packages complete from the cc flags":
    var mail = MailState()
    check jojaPurchasedCount(mail) == 0
    mail.received.add "ccVault"
    mail.received.add "ccPantry"
    check jojaPurchasedCount(mail) == 2
    check not jojaDevelopmentComplete(mail)
    for flag in ["ccBoilerRoom", "ccCraftsRoom", "ccFishTank"]:
      mail.received.add flag
    check jojaPurchasedCount(mail) == 5
    check jojaDevelopmentComplete(mail)

  test "the movie theater needs membership and 500000g":
    # JojaMart.buyMovieTheater (JojaMart.cs:120-140).
    var mail = MailState()
    var money = 600000'i64
    let notMember = buyMovieTheater(mail, money)
    check not notMember.ok
    check money == 600000
    mail.received.add "JojaMember"
    let bought = buyMovieTheater(mail, money)
    check bought.ok
    check bought.price == JojaMovieTheaterPrice
    check money == 100000
    check mail.forTomorrow.contains("ccMovieTheater%&NL&%")
    check mail.forTomorrow.contains("ccMovieTheaterJoja%&NL&%")
    let again = buyMovieTheater(mail, money)
    check again.alreadyOwned
    check money == 100000

suite "Morris dialogue branches":
  test "the first visit greets, the second offers membership":
    # JojaMart.checkAction (JojaMart.cs:57-128).
    var mail = MailState()
    check morrisAction(mail, [], 10, 1, true, true) == maGreeting
    check mail.received.contains("JojaGreeting")
    check morrisAction(mail, [], 10, 1, true, true) == maFirstGreeting
    check morrisAction(mail, [], 10, 7, true, true) == maWeekendGreeting
    check morrisAction(mail, ["611439"], 10, 1, true, true) == maSignUp
    mail.received.add "ccIsComplete"
    check morrisAction(mail, ["611439"], 10, 1, true, true) ==
      maCommunityCenterComplete

  test "a queued membership and non-master players are handled":
    var mail = MailState()
    mail.forTomorrow.add "JojaMember%&NL&%"
    check morrisAction(mail, [], 10, 1, true, true) == maComeBackLater
    var other = MailState()
    other.received.add "JojaGreeting"
    check morrisAction(other, [], 10, 1, true, false) == maSecondPlayer
    check morrisAction(other, [], -1, 1, true, true) == maFirstGreeting

  test "members see the CD form, the theater offer and processing":
    var mail = MailState()
    mail.received.add "JojaMember"
    check morrisAction(mail, [], 10, 1, true, true) == maViewCd
    check morrisAction(mail, ["502261"], 10, 1, true, true) == maBuyMovieTheater
    mail.forTomorrow.add "jojaVault%&NL&%"
    check morrisAction(mail, [], 10, 1, true, true) == maStillProcessing
    mail.forTomorrow.setLen(0)
    mail.forTomorrow.add "ccMovieTheater%&NL&%"
    check morrisAction(mail, ["502261"], 10, 1, true, true) == maNoMoreCd
