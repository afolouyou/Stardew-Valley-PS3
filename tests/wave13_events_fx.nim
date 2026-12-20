## Wave 13 events lane: event presentation effects, `end` behaviors and
## dialogue commands inside speak/message.
##
## Fixtures are real event scripts copied verbatim from the staged
## data/events.json (each test names the location and event key). Pure host
## tests: no PS3 toolchain, renderer or game assets required.

import std/[options, sets, strutils, tables, unittest]

import stardew_ps3/sim/[event_commands, event_script]

proc newVm(script: string): EventVm =
  initEventVm("none/-1000 -1000/farmer 1 1 2/" & script,
              farmerTileX = 1, farmerTileY = 1)

proc newVmWith(actor: string, script: string): EventVm =
  initEventVm("none/-1000 -1000/farmer 1 1 2 " & actor & " 3 3 2/" & script,
              farmerTileX = 1, farmerTileY = 1)

type DriveLog = object
  effects: seq[EventEffect]
  steps: int

proc drive(vm: var EventVm, maxSteps = 3000, dt = 1000): DriveLog =
  ## Drive the VM like Event.Update: dismiss dialogues, answer questions,
  ## decline forks, release playerControl.
  var guard = 0
  while vm.phase notin {epAwaitingEnd, epDone} and guard < maxSteps:
    inc guard
    for effect in vm.stepEvent(dt):
      result.effects.add effect
      case effect.kind
      of efDialogue:
        if vm.phase == epWaitingDialogue:
          vm.closeDialogue()
      of efQuestion:
        vm.answerQuestion(0)
      of efScriptRequest:
        vm.declineScriptRequest()
      else:
        discard
    if vm.phase == epPlayerControl:
      vm.endPlayerControl()
  result.steps = guard

proc kinds(log: DriveLog): seq[EventEffectKind] =
  for effect in log.effects:
    result.add effect.kind

suite "wave13 end behaviors":
  test "parseEndBehavior maps the Event.cs switch":
    check parseEventCommand("end bed").parseEndBehavior.kind == ebBed
    check parseEventCommand("end newDay").parseEndBehavior.kind == ebNewDay
    check parseEventCommand("end warpOut").parseEndBehavior.kind == ebWarpOut
    check parseEventCommand("end invisible Abigail").parseEndBehavior.npc ==
      "Abigail"
    check parseEventCommand("end invisibleWarpOut Abigail").parseEndBehavior.kind ==
      ebInvisibleWarpOut
    let dialogue = parseEventCommand("""end dialogue Emily "No peeking!"""")
    check dialogue.parseEndBehavior.kind == ebDialogue
    check dialogue.parseEndBehavior.npc == "Emily"
    check dialogue.parseEndBehavior.dialogue == "No peeking!"
    let position = parseEventCommand("end position 12 9")
    check position.parseEndBehavior.kind == ebPosition
    check (position.parseEndBehavior.x, position.parseEndBehavior.y) == (12, 9)

  test "end invisible hides the actor and exits (Event.cs:4553-4570)":
    var vm = newVmWith("Abigail", "end invisible Abigail")
    let effects = vm.stepEvent(16)
    let index = vm.findActor("Abigail")
    check index >= 0
    check not vm.actors[index].visible
    check vm.phase == epAwaitingEnd
    var sawInvisible = false
    for effect in effects:
      if effect.kind == efMakeInvisible:
        sawInvisible = true
        check effect.text == "Abigail"
    check sawInvisible

  test "end invisibleWarpOut hides, warps and exits (Event.cs:4531-4551)":
    var vm = newVmWith("Abigail", "end invisibleWarpOut Abigail")
    let effects = vm.stepEvent(16)
    check not vm.actors[vm.findActor("Abigail")].visible
    var sawWarpOut = false
    for effect in effects:
      if effect.kind == efWarpOut:
        sawWarpOut = true
    check sawWarpOut
    check vm.phase == epAwaitingEnd

  test "end newDay reports the overnight behavior (Event.cs:4511-4530)":
    var vm = newVm("end newDay")
    let effects = vm.stepEvent(16)
    check vm.endBehavior == "newDay"
    check vm.phase == epAwaitingEnd
    var text = ""
    for effect in effects:
      if effect.kind == efEnd:
        text = effect.text
    check text.startsWith("newDay")

  test "end bed reports the bed behavior (Event.cs:4508-4510)":
    var vm = newVm("end bed")
    let effects = vm.stepEvent(16)
    var text = ""
    for effect in effects:
      if effect.kind == efEnd:
        text = effect.text
    check text.startsWith("bed")
    check vm.phase == epAwaitingEnd

  test "end dialogueWarpOut shows the line, then warps":
    var vm = newVmWith("Emily", """end dialogueWarpOut Emily "See you!"""")
    let effects = vm.stepEvent(16)
    var line = ""
    for effect in effects:
      if effect.kind == efDialogue:
        line = effect.text
    check line == "See you!"
    check vm.phase == epWaitingDialogue
    vm.closeDialogue()
    check vm.phase == epAwaitingEnd

suite "wave13 event presentation state":
  test "temporarySprite keeps row/length/interval/flipped/layerDepth":
    # Event.cs:1264-1275.
    var vm = newVm("temporarySprite 5 6 2 4 100 true 0.5")
    let effects = vm.stepEvent(16)
    check vm.tempSprites.len == 1
    let sprite = vm.tempSprites[0]
    check (sprite.x, sprite.y) == (5, 6)
    check sprite.row == 2
    check sprite.length == 4
    check sprite.intervalMs == 100
    check sprite.remainingMs == 400
    check sprite.flipped
    check abs(sprite.layerDepth - 0.5'f32) < 0.001'f32
    var sawEffect = false
    for effect in effects:
      if effect.kind == efTemporarySprite:
        sawEffect = true
        check effect.durationMs == 400
    check sawEffect

  test "temporary sprites expire after length * interval":
    var vm = newVm("temporarySprite 5 6 2 4 100/pause 10000")
    discard vm.stepEvent(16)
    discard vm.stepEvent(200)
    check vm.tempSprites.len == 1
    discard vm.stepEvent(250)
    check vm.tempSprites.len == 0

  test "specificTemporarySprite lives until removeTemporarySprites":
    var vm = newVm("specificTemporarySprite abbyAtLake/pause 500/removeTemporarySprites")
    discard vm.stepEvent(16)
    check vm.tempSprites.len == 1
    check vm.tempSprites[0].spriteId == "abbyAtLake"
    discard vm.stepEvent(400)
    check vm.tempSprites.len == 1
    discard vm.stepEvent(200)   # pause ends, removeTemporarySprites runs
    check vm.tempSprites.len == 0

  test "textAboveHead sets a 3000 ms bubble (NPC.cs:1373-1383)":
    var vm = newVmWith("Abigail", "textAboveHead Abigail \"Hi there\"/pause 5000")
    let effects = vm.stepEvent(16)
    check vm.textAboveHeadActor == "Abigail"
    check vm.textAboveHeadText == "Hi there"
    check vm.textAboveHeadMs == 3000
    var saw = false
    for effect in effects:
      if effect.kind == efTextAboveHead:
        saw = true
        check effect.choices[0] == "Hi there"
    check saw
    check vm.hasActiveOverlay()
    discard vm.stepEvent(3000)
    check vm.textAboveHeadMs == 0
    check not vm.hasActiveOverlay()

  test "shake takes actor and duration from args 1/2 (Event.cs:1163-1188)":
    var vm = newVmWith("Haley", "shake Haley 500/pause 5000")
    let effects = vm.stepEvent(16)
    check vm.shakeActor == "Haley"
    check vm.shakeMs == 500
    var duration = 0
    for effect in effects:
      if effect.kind == efShake:
        duration = effect.durationMs
    check duration == 500
    check vm.shakeOffset() != (0, 0)
    discard vm.stepEvent(600)
    check vm.shakeMs == 0
    check vm.shakeOffset() == (0, 0)

  test "shake names a missing actor as an error, not a stall":
    var vm = newVm("shake Nobody 500/message after")
    let effects = vm.stepEvent(16)
    check vm.errors.len == 1
    var line = ""
    for effect in effects:
      if effect.kind == efDialogue:
        line = effect.text
    check line == "after"

  test "emote and jump record time-limited overlay state":
    var vm = newVmWith("Abigail", "emote Abigail 16 true/jump Abigail/pause 5000")
    discard vm.stepEvent(16)
    check vm.emoteActor == "Abigail"
    check vm.emoteId == 16
    check vm.emoteMs > 0
    check vm.jumpActor == "Abigail"
    check vm.jumpMs > 0
    discard vm.stepEvent(2000)
    check vm.emoteMs == 0
    check vm.jumpMs == 0

suite "wave13 dialogue commands inside speak/message":
  test "$1 branches on mail and queues the flag (Dialogue.cs:672-692)":
    ## $1 flag#else page#skipped#page when the flag is set (Dialogue.cs:749-768).
    var vm = newVm("""message "$1 testMail#shown when no mail#skipped#shown when mail"""")
    vm.seedPlayerFlags(@["testMail"])
    let effects = vm.stepEvent(16)
    var line = ""
    for effect in effects:
      if effect.kind == efDialogue:
        line = effect.text
    check line == "shown when mail"

  test "$1 without the flag shows the else page and adds the mail":
    var vm = newVm("""message "$1 absentMail#shown when no mail#skipped#shown when mail"""")
    let effects = vm.stepEvent(16)
    var line = ""
    var added = ""
    for effect in effects:
      if effect.kind == efDialogue:
        line = effect.text
      elif effect.kind == efMail:
        added = effect.text
    check line == "shown when no mail"
    check added == "absentMail"
    check "absentMail" in vm.mailReceived

  test "$y becomes a question and the reply is spliced back":
    var vm = newVm("""message "$y 'Hello_A_ReplyA_B_ReplyB'""")
    let effects = vm.stepEvent(16)
    var choices: seq[string] = @[]
    for effect in effects:
      if effect.kind == efQuestion:
        choices = effect.choices
    check choices == @["A", "B"]
    check vm.phase == epWaitingQuestion
    check vm.dialoguePending
    vm.answerQuestion(1)
    check vm.phase == epRunning
    var line = ""
    for effect in vm.stepEvent(16):
      if effect.kind == efDialogue:
        line = effect.text
    check line == "ReplyB"

  test "$action queues the action string (Dialogue.cs:625-655)":
    var vm = newVm("""message "$action AddCraftingRecipe WoodFence"""")
    let effects = vm.stepEvent(16)
    var action = ""
    for effect in effects:
      if effect.kind == efAction:
        action = effect.text
    check action == "AddCraftingRecipe WoodFence"

  test "$v requests the named event (Dialogue.cs:939-960)":
    var vm = newVm("""message "$v 123 true false"""")
    let effects = vm.stepEvent(16)
    var eventId = ""
    for effect in effects:
      if effect.kind == efStartEvent:
        eventId = effect.text
    check eventId == "123"

suite "wave13 real events end to end":
  test "HaleyHouse 11 (shake/emote/$q/$r/fork) runs to its end":
    ## HaleyHouse "11/f Haley 500/p Haley/p Emily", verbatim from events.json.
    let script = """50s/6 20/farmer -10 -10 0 Haley 5 20 1 Emily 8 20 3/skippable/pause 1000/shake Haley 500/pause 500/speak Haley "Urgghh! I always clean under the cushions! It's YOUR turn this week!$a"/emote Emily 12/speak Emily "You're being childish, Haley. I do the vast majority of work in this house, and you know it.$u"/pause 200/warp farmer 2 24/playSound doorClose/pause 400/faceDirection Haley 2/faceDirection Emily 2/speak Haley "Oh, it's that new ${farm boy^girl from the farm}$.$7"/faceDirection Emily 3/speak Emily "${He^She}$ has a name, you know.$u"/move farmer 0 -1 1/move farmer 3 0 0/faceDirection Emily 2/speak Haley "Hey, I bet you'll understand my point of view here."/emote farmer 8/speak Emily "*sigh*... I'm really sorry to involve you in this, @. Haley is complaining because I asked her to clean under the cushions.$u"/faceDirection Haley 1/speak Haley "$q 45 null#It's only because I cleaned them last week!$a#$r 46 -50 Event_clean2#Stop whining and just clean it!#$r 45 30 Event_clean1#Haley, why not have this be your one weekly job?#$r 46 -30 Event_clean3#Emily, take the high road and do it this time."/fork haleyWontDoIt/stopMusic/faceDirection Haley 3/emote Haley 12/pause 400/faceDirection Haley 1/speak Haley "Alright, you win. I guess this can be my job every week. Then there won't be any reason to argue over it.$u"/faceDirection Haley 2/speak Emily "Thanks, @. That was a great solution.$h"/pause 1000/end"""
    var vm = initEventVm(script, farmerTileX = 6, farmerTileY = 20)
    let log = vm.drive()
    check log.steps < 3000
    check vm.phase == epAwaitingEnd
    check efShake in log.kinds()
    check efEmote in log.kinds()
    check efQuestion in log.kinds()

  test "FishShop 16253595 (textAboveHead/quickQuestion) runs to its end":
    ## FishShop "16253595/j 29/X", verbatim from events.json.
    let script = """distantBanjo/6 6/farmer 5 9 0 Willy -100 -100 2/skippable/move farmer 0 -1 0/pause 1000/warp Willy 4 4/playsound doorClose/pause 100/textAboveHead Willy "Ahoy!"/pause 500/move Willy 1 0 2/speak Willy "Come in... make yourself at home..."/move farmer 0 -1 0/move farmer -1 0 3/pause 1000/animate farmer true true 9999 35/playSound quickSlosh/pause 800/playSound quickSlosh/pause 800/speak Willy "Aye... that's good stuff, there. The fish go crazy for it.#$b#Just... eh... make sure to wash yer hands good after dipping them in those juices...$s"/speak Willy "The aroma has been known to linger for up to seven weeks, ${lad^miss}$..."/stopAnimation farmer/startJittering/jump farmer/positionOffset farmer 4 0/pause 50/positionOffset farmer 4 0/pause 50/positionOffset farmer 4 0/pause 50/positionOffset farmer 4 0/pause 50/positionOffset farmer 4 0/pause 50/positionOffset farmer 4 0/pause 50/positionOffset farmer 4 0/pause 50/positionOffset farmer 4 0/pause 50/stopJittering/pause 1000/speak Willy "So... you been catching a lot o' fish?"/pause 300/stopAnimation farmer/faceDirection farmer 0/pause 500/quickQuestion #Yes#No#It's too difficult...(break)emote Willy 20\speak Willy "Aha! A ${man^lady}$ after me own heart...$h"\pause 500\speak Willy "You can always ${trust a fisherman^count on a lady who fishes}$..."\speak Willy "That's what me ol' Pappy used to say, at least. Haha!$h#$b#Well, keep it goin'... if you can catch every fish in these waters, I've got a special prize waitin' for ye..."(break)emote Willy 28\speak Willy "Not the fishin' type, eh? That's too bad...$s"(break)emote Willy 16\speak Willy "Yes, it's a difficult sport... especially for a beginner.#$b#Have you tried the 'Training Rod'? I sell them right here, at a very low price.#$b#You should try using a 'Training Rod' until you get a little more experienced."/pause 1500/faceDirection Willy 3/emote Willy 28/quickQuestion #What's wrong?#Everything okay?(break)pause 100(break)pause 100/pause 400/speak Willy "Aye... well, business has been tough, lately.$s#$b#It all started about the same time that old community center fell to ruin... me fish just don't sell like they used to...#$b#I've been working double-time just to make ends meet!"/faceDirection Willy 2/pause 300/speak Willy "No time for me own projects...$s#$b#But, if things picked back up around here, I might have the time to show ya somethin'..."/move Willy -1 0 0/playMusic none/speak Willy "Heh heh... yep. She's back there... an 'old friend' that's seen better days...$h"/pause 500/emote farmer 8/pause 1000/playMusic ocean/playSound shwip/faceDirection Willy 1 true/pause 40/faceDirection Willy 2/speak Willy "Some day, ${lad^miss}$... you'll see what I mean."/pause 2000/end"""
    var vm = initEventVm(script, farmerTileX = 5, farmerTileY = 9)
    let log = vm.drive()
    check log.steps < 3000
    check vm.phase == epAwaitingEnd
    check efTextAboveHead in log.kinds()
    check efQuestion in log.kinds()
    var ahoy = false
    for effect in log.effects:
      if effect.kind == efTextAboveHead and effect.choices.len > 0 and
         effect.choices[0] == "Ahoy!":
        ahoy = true
    check ahoy
