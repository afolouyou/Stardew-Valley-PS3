## Wave 13 dialogue/portraits: pure parser, portrait-cell math, Dwarvish
## conversion, EngagementDialogue keys and the host box state.
##
## Anchors (checked against the decompilation):
##   Dialogue.cs:554-583     getPortraitIndex
##   Dialogue.cs:1662-1795   convertToDwarvish (English branch)
##   Game1.cs:15897-15905    getSourceRectForStandardTileSheet
##   DialogueBox.cs:697-701  portrait cell + out-of-bounds fallback
##   NPC.cs:1658-1681        EngagementDialogue keys after a proposal
##   NPC.cs:3845-3854        engaged-spouse talk (0/1 variant)

import std/[tables, unittest]
import stardew_ps3/sim/dialogue
import stardew_ps3/content/dialogue_data
import stardew_ps3/host/dialogue
import stardew_ps3/render/dialogue_view

suite "wave13 portrait cells":
  test "128-wide sheet is two columns of 64x64 cells":
    check portraitCell(0, 128, 320) == (x: 0, y: 0)
    check portraitCell(1, 128, 320) == (x: 64, y: 0)
    check portraitCell(2, 128, 320) == (x: 0, y: 64)
    check portraitCell(5, 128, 320) == (x: 64, y: 128)

  test "index outside the sheet falls back to the neutral cell":
    # DialogueBox.cs:697-701 replaces an out-of-bounds rect with (0,0,64,64).
    check portraitCell(10, 128, 320) == (x: 0, y: 0)
    check portraitCell(-1, 128, 320) == (x: 0, y: 0)
    check portraitCell(0, 32, 32) == (x: 0, y: 0)

  test "portrait index still maps moods to the vanilla cells":
    check portraitIndex("$neutral") == 0
    check portraitIndex("$h") == 1
    check portraitIndex("$s") == 2
    check portraitIndex("$u") == 3
    check portraitIndex("$l") == 4
    check portraitIndex("$a") == 5
    check portraitIndex("$7") == 7
    check portraitIndex("") == 0

suite "wave13 dwarvish conversion":
  test "vowels and case follow Dialogue.cs:1696-1795":
    check convertToDwarvish("Hello farmer!") == "Junna hotmut!"
    check convertToDwarvish("aeiouy") == "oueaiol"
    check convertToDwarvish("AEIOUY") == "OUEAIOl"

  test "digits and punctuation keep the vanilla switch":
    check convertToDwarvish("1590") == "MXVQ"
    check convertToDwarvish("2") == "4"
    check convertToDwarvish("hi, ok?") == "he, am?"
    check convertToDwarvish("\n") == ""

  test "final nhu -> doo fix-up":
    # 'l' -> 'n', 'h' stays, 'e' -> 'u': "lhe" first becomes "nhu".
    check convertToDwarvish("lhe") == "doo"

suite "wave13 engagement dialogue":
  const raw = """{"Maru0":"A","Maru1":"B","KrobusRoommate0":"C","Bad":5}"""

  test "JSON object parses to a flat table and non-strings are skipped":
    let lines = parseEngagementDialogue(raw)
    check lines.len == 3
    check lines["Maru0"] == "A"
    check lines["KrobusRoommate0"] == "C"
    check not lines.hasKey("Bad")

  test "keys match NPC.cs proposal and engaged-spouse lookups":
    check engagementKey("Maru", 0) == "Maru0"
    check engagementKey("Maru", 1) == "Maru1"
    check engagementKey("Krobus", 0, roommate = true) == "KrobusRoommate0"
    let lines = parseEngagementDialogue(raw)
    check engagementLine(lines, "Maru", 1) == "B"
    check engagementLine(lines, "Krobus", 0, roommate = true) == "C"
    check engagementLine(lines, "Leah", 0) == ""

  test "empty or malformed dumps degrade to no lines":
    check parseEngagementDialogue("").len == 0
    check parseEngagementDialogue("[]").len == 0
    check parseEngagementDialogue("not json").len == 0

suite "wave13 host dialogue box":
  test "portrait availability only reserves the column when a sheet exists":
    # DialogueBox.cs:908,928: x + 8 with the portrait area reserved.
    check dialogueInnerWidth(false) == DialoguePanelW - 16
    check dialogueInnerWidth(true) ==
      DialoguePanelW - 16 - (DialoguePortraitSize + DialoguePortraitGap)

  test "Dwarvish conversion applies to the displayed pages":
    dialogueEnv = DialogueEnv()
    dialogueEnv.strings = initTable[string, string]()
    check openDialogueLine("Hello")
    check gDialoguePages == @[@["Hello"]]
    check gDialogueDwarvish == false
    gDialogueDwarvish = true
    check openDialogueLine("Hello")
    check gDialoguePages == @[@["Junna"]]
    # closeDialogue owns the reset so the next conversation starts in Common.
    closeDialogue()
    check gDialogueDwarvish == false
    check gDialoguePortraitAsset == ""
