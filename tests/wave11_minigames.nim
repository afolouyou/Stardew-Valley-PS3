## Wave 11: minigame/cutscene stabilization. Save persistence for the casino
## wallet and Journey of the Prairie King progress, plus the real GrandpaStory
## strings. No renderer or assets needed.

import std/[options, strutils, unittest]

import stardew_ps3/save_xml
import stardew_ps3/sim/[model, rng]
import stardew_ps3/sim/minigames
import stardew_ps3/sim/cutscenes

const minigameSaveFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><clubCoins>750</clubCoins><maxItems>2</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:nil="true" /><Item xsi:nil="true" /></items><JOTPKProgress><bulletDamage>2</bulletDamage><fireSpeedLevel>1</fireSpeedLevel><ammoLevel>3</ammoLevel><spreadPistol>true</spreadPistol><runSpeedLevel>1</runSpeedLevel><lives>2</lives><coins>145</coins><score>0</score><died>false</died><whichRound>0</whichRound><whichWave>1</whichWave><heldItem>-100</heldItem><world>0</world><waveTimer>42000</waveTimer><monsterChances><Vector2><X>0.016</X><Y>0.42</Y></Vector2></monsterChances><unknownJotpkField attr="keep">preserved</unknownJotpkField></JOTPKProgress></player></SaveGame>"""

proc pkState(): JotpkProgressState =
  JotpkProgressState(
    bulletDamage: 1, fireSpeedLevel: 2, ammoLevel: 3, spreadPistol: true,
    runSpeedLevel: 1, lives: 2, coins: 88, score: 0, died: false,
    whichRound: 0, whichWave: 1, heldItem: -100, world: 0, waveTimer: 51000,
    monsterChances: @[(x: 0.014, y: 0.4)])

suite "wave11 minigame save persistence":
  test "an untouched minigame save round-trips byte-for-byte":
    let save = loadSaveXml(minigameSaveFixture)
    check save.state.farmer.clubCoins == 750
    check save.state.farmer.jotpkProgress.isSome
    let p = save.state.farmer.jotpkProgress.get
    check p.lives == 2
    check p.coins == 145
    check p.spreadPistol
    check p.monsterChances.len == 1
    check p.monsterChances[0].x == 0.016
    check save.toXml() == minigameSaveFixture

  test "wallet and JOTPK edits keep unknown fields":
    var save = loadSaveXml(minigameSaveFixture)
    save.state.farmer.clubCoins = 250
    save.state.farmer.jotpkProgress = some(pkState())
    let written = save.toXml()
    check "<clubCoins>250</clubCoins>" in written
    check "<coins>88</coins>" in written
    check "<waveTimer>51000</waveTimer>" in written
    check "<unknownJotpkField attr=\"keep\">preserved</unknownJotpkField>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.clubCoins == 250
    check reloaded.state.farmer.jotpkProgress.get.coins == 88

  test "a cleared progress writes xsi:nil and reloads as none":
    var save = loadSaveXml(minigameSaveFixture)
    save.state.farmer.jotpkProgress = none(JotpkProgressState)
    let written = save.toXml()
    check "xsi:nil=\"true\"" in written
    check loadSaveXml(written).state.farmer.jotpkProgress.isNone

  test "the minigame session seeds and captures the save state":
    var seed = initCompatRandom(21)
    var session = startMinigame(mgkPrairieKing, seed)
    session.seedFromSave(320, some(pkState()))
    check session.clubCoins == 320
    check session.prairie.coins == 88
    check session.prairie.lives == 2
    check session.prairie.hasSavedProgress
    let captured = session.captureJotpk()
    check captured.isSome
    check captured.get.coins == 88
    check captured.get.fireSpeedLevel == 2
    check session.captureClubCoins() == 320
    # After the final death vanilla clears the NetRef (AbigailGame.cs:2343).
    session.prairie.hasSavedProgress = false
    check session.captureJotpk().isNone

suite "wave11 cutscene strings":
  test "GrandpaStory uses the real letter text":
    let male = initGrandpaCutscene(playerName = "Ana", farmName = "Sol")
    let letter = male.grandpaLetterText()
    check letter.len > 3
    check letter[0] == "Dear Ana,"
    check letter.join(" ").contains("my pride and joy: Sol Farm.")
    check letter.join(" ").contains("Love, Grandpa")

  test "farm name already ending in Farm is not doubled":
    let s = initGrandpaCutscene(playerName = "Ana", farmName = "Sol Farm")
    check s.grandpaLetterText().join(" ").contains("my pride and joy: Sol Farm.")

  test "grandson and granddaughter lines follow Farmer.IsMale":
    let male = initGrandpaCutscene(playerMale = true)
    let female = initGrandpaCutscene(playerMale = false)
    check male.grandpaSpeechLines().len == 8
    check male.grandpaSpeechLines()[0].contains("grandson")
    check female.grandpaSpeechLines()[0].contains("granddaughter")
    check male.grandpaSpeechLines()[^1] == "Now, let Grandpa rest..."

  test "Intro exposes its only drawn string":
    var rng = initCompatRandom(5)
    var intro = initIntroCutscene(rng, 480, 270)
    check intro.introLoadingText() == "Loading..."
    intro.state = IntroDriving
    check intro.introLoadingText() == ""
