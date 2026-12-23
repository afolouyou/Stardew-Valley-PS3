## Pure event-command virtual machine.
##
## Vanilla events are a slash-separated command list executed one command at a
## time by Event.Update -> UpdateBeforeNextCommand -> CheckForNextCommand
## (Event.cs:4990-5325). Most commands either advance CurrentCommand at once,
## start an asynchronous animation/movement and advance when it finishes, or
## block on a dialogue question. This module reproduces that state machine
## without touching Game1, the viewport or any renderer: every side effect the
## host cares about is emitted as an EventEffect it can drain.
##
## Faithful anchors:
## - header fields and CurrentCommand starting at 3: Event.InitializeEvent
##   (Event.cs:5026-5115);
## - move/warp actor semantics: DefaultCommands.Move/Warp (Event.cs:54-130,
##   566-620);
## - update loop and continueAfterMove: Event.UpdateBeforeNextCommand
##   (Event.cs:5118-5298);
## - fade commands: GlobalFade/GlobalFadeToClear/Fade (Event.cs:1905-1946,
##   2519-2540);
## - viewport: DefaultCommands.Viewport (Event.cs:3508-3611);
## - playerControl: setUpPlayerControlSequence (Event.cs:11464-11630);
## - festival timer/score: Event.festivalUpdate (Event.cs:11100-11216);
## - festival exit: Event.exitEvent (Event.cs:4744-4867).
##
## Pure simulation module: imports only std and ./event_script.

import std/[options, sets, strutils, tables]

import ./event_script
import ./dialogue
import ./rng
import ./cutscenes/[marucomet, greentea]

type
  ActorKind* = enum
    akFarmer
    akNpc
    akProp

  EventActor* = object
    ## One actor the script can address. Positions are kept in pixels like
    ## Character.position, with tile as the floor division by 64.
    name*: string
    kind*: ActorKind
    px*, py*: float32
    facing*: int
    speed*: int
    visible*: bool
    hasTarget*: bool
    targetX*, targetY*: int
    frame*: int
    animated*: bool
    sprite*: string            ## changeSprite / addTemporaryActor sprite id.
    portrait*: string          ## changePortrait portrait id.
    displayName*: string       ## changeName override.
    shadowHidden*: bool        ## hideShadow.
    height*: float32           ## animateHeight offset in pixels.
    drawOffsetX*, drawOffsetY*: int
    sourceRectW*, sourceRectH*: int

  EventEffectKind* = enum
    efNone
    efChangeMap           ## changeToTemporaryMap: host swaps the map.
    efWarp                ## warp: an actor was placed on a tile.
    efMusic               ## playMusic: text is the track id.
    efStopMusic
    efSound               ## playSound: text is the cue id.
    efFade                ## fade level changed (0 clear .. 1 black).
    efGlobalFade
    efGlobalFadeToClear
    efGlobalFadeViewport
    efViewport            ## viewport: x/y tile, clamp/unfreeze flags.
    efDialogue            ## message/speak: text is the line to show.
    efQuestion            ## question/quickQuestion: text + choices.
    efTemporarySprite
    efRemoveTemporarySprites
    efPlayerControl
    efEnd
    efFestivalSequenceEnd ## egg hunt / ice fishing timer expired.
    efSetRunning
    efAddItem            ## addItem: text is the item id, durationMs the count.
    efRemoveItem         ## removeItem: same encoding.
    efMoney              ## money: durationMs is the signed amount.
    efFriendship         ## friendship: text is the NPC, durationMs the points.
    efMail               ## mail/addMail: text is the mail flag.
    efQuest              ## addQuest/removeQuest: text id, flipped = remove.
    efMakeInvisible      ## makeInvisible: x/y/w(flipped)/h(durationMs) tiles.
    efMakeVisible
    efEmote              ## emote: text actor, durationMs emote id.
    efDoAction           ## doAction: x/y tile the player acted on.
    efWarpOut            ## end warpOut: host returns the farmer home.
    efPositionOffset     ## positionOffset: text actor, x/y pixel delta.
    efSkip               ## skip/skippable marker reached.
    efStopSound          ## stopSound: text is the cue id.
    efTextAboveHead      ## textAboveHead: text actor, choices[0] the line.
    efItemAboveHead      ## itemAboveHead: text item id, durationMs quality.
    efAction             ## action: text is the raw action string.
    efAddObject          ## addObject: text item id, x/y tile.
    efRemoveObject       ## removeObject: x/y tile.
    efAddProp            ## addProp/addBigProp/addFloorProp: text sprite.
    efRemoveTile         ## removeTile: x/y tile.
    efChangeMapTile      ## changeMapTile: text layer, x/y, durationMs index.
    efGlow, efStopGlowing
    efShake              ## shake: durationMs.
    efAmbientLight       ## ambientLight: text is the colour name.
    efBgColor            ## bgColor: text is the colour name.
    efScreenFlash
    efJump               ## jump: text actor.
    efMailReceived       ## addMailReceived: text id, flipped = remove.
    efHostMail           ## hostMail: text id.
    efMailToday          ## mailToday: text id.
    efWorldState         ## addWorldState: text id.
    efEventSeen          ## eventSeen: text id.
    efQuestionAnswered   ## questionAnswered: text id.
    efGainSkill          ## gainSkill: text skill, durationMs amount.
    efAddCookingRecipe   ## addCookingRecipe: text recipe id.
    efAddCraftingRecipe  ## addCraftingRecipe: text recipe id.
    efScriptRequest      ## fork/switchEvent: text key, flipped = switch.
    efStartEvent         ## $v in a dialogue: text is the event id to start.
    efChangeLocation     ## changeLocation: text location name.
    efSpecialOrder       ## add/removeSpecialOrder: text id, flipped = remove.
    efAwardFestivalPrize ## awardFestivalPrize: text prize id.
    efCutscene           ## cutscene: text raw argument.
    efCave               ## cave: text raw argument.
    efUpdateMinigame     ## updateMinigame: text minigame key.
    efStartJittering
    efStopJittering
    efAddLantern         ## addLantern: text id.
    efRustyKey
    efSwimming
    efStopSwimming
    efTutorialMenu
    efAnimalNaming
    efCatQuestion
    efElliottBookTalk
    efRequestMovieEnd
    efRestoreStashedItem
    efAttachCharacterToTempSprite
    efWaitForTempSprite
    efSpecificTemporarySprite
    efTossConcession
    efPlayPetSound
    efMineDeath
    efHospitalDeath
    efShowItemsLost
    efBeginSimultaneous
    efEndSimultaneous
    efResetVariable      ## resetVariable: text name.
    efBroadcastEvent     ## broadcastEvent: text id.
    efAddConversationTopic ## addConversationTopic: text topic.
    efDump               ## dump: text payload (debug only).
    efChangeName         ## changeName: text actor, choices[0] new name.
    efChangeSprite       ## changeSprite: text actor, choices[0] sprite.
    efChangePortrait     ## changePortrait: text actor, choices[0] portrait.
    efExtendSourceRect   ## extendSourceRect: text actor, x/y width/height.
    efDrawOffset         ## drawOffset: text actor, x/y pixel offset.
    efHideShadow         ## hideShadow: text actor, flipped = hide.
    efAnimateHeight      ## animateHeight: text actor, durationMs target.
    efFarmerEat          ## farmerEat: text item id.
    efStopRunning
    efEyes               ## eyes: text actor, durationMs eye id.
    efShowKissFrame      ## showKissFrame: text actor.
    efPlayFramesAhead    ## playFramesAhead: text actor, durationMs frames.

  EventTempSprite* = object
    ## One entry of GameLocation.TemporarySprites spawned by temporarySprite,
    ## temporaryAnimatedSprite or specificTemporarySprite (Event.cs:1180-1296).
    ## The host draws it; the VM only ages it so a script that never removes it
    ## still expires. Field names follow TemporaryAnimatedSprite.cs.
    spriteId*: string          ## specificTemporarySprite key, or "" for a scripted sprite.
    id*: int                   ## TemporaryAnimatedSprite.id, for removeSprite lookups.
    x*, y*: int                ## tile position.
    pixelX*, pixelY*: int       ## extra pixel offset added to the tile position.
    row*: int                  ## row in the animation sheet (row-sprite form).
    length*: int               ## animationLength: frames in one loop.
    intervalMs*: int           ## animation interval.
    flipped*: bool
    layerDepth*: float32
    remainingMs*: int          ## <= 0 means "until removeTemporarySprites".
    totalLoops*: int           ## totalNumberOfLoops (0 = play forever).
    elapsedMs*: int            ## timer, carries the fraction of the current frame.
    pingPong*: bool
    pingPongMotion*: int       ## +1 forward, -1 backward while ping-ponging.
    motionX*, motionY*: float32 ## per 16 ms tick, like TemporaryAnimatedSprite.motion.
    scale*: float32
    alpha*: float32
    alphaFade*: float32         ## subtracted per update tick (TemporaryAnimatedSprite.cs:1745).
    sourceX*, sourceY*, sourceW*, sourceH*: int
                               ## explicit source rect (long form / specific sprites).
    textureName*: string       ## sheet name; the default row sheet is TileSheets/animations.
    drawAboveAlwaysFront*: bool
    delayMs*: int              ## delayBeforeAnimationStart: frozen until it runs out.
    tint*: uint32              ## Color tint, 0x00RRGGBB (white when unset).

  EventEffect* = object
    kind*: EventEffectKind
    text*: string
    choices*: seq[string]
    x*, y*, facing*: int
    durationMs*: int
    fadeSpeed*: float32
    flipped*: bool
    layerDepth*: float32
    clampViewport*: bool
    unfreezeViewport*: bool
    fadeViewport*: bool

  EventPhase* = enum
    epRunning
    epWaitingMove
    epWaitingFade
    epWaitingPause
    epWaitingSpeak
    epWaitingDialogue
    epWaitingQuestion
    epWaitingScript
    epWaitingLocation
    epWaitingCustom   ## `cutscene marucomet` / `cutscene greenTea` running.
    epWaitingStationary
    epPlayerControl
    epAwaitingEnd
    epDone

  EventVm* = object
    commands*: seq[EventCommand]
    commandIndex*: int
    phase*: EventPhase
    actors*: seq[EventActor]
    ## Actors painted by the map's Set-Up layer, consumed by loadActors
    ## (Event.LoadActors, Event.cs:3264-3306).
    actorLayer*: seq[EventActor]
    continueAfterMove*: bool
    waitMs*: int
    speakWaitMs*: int
    pendingDialogue*: Option[EventEffect]
    fadeLevel*: float32
    fadeTarget*: float32
    fadeSpeed*: float32
    ## `viewport move` speed in pixels per 16 ms tick and its remaining time
    ## (Event.cs:3510-3521: viewportTarget = Vector3(dx, dy, duration)).
    viewportSpeedX*, viewportSpeedY*: int
    viewportDurationMs*: int
    viewportX*, viewportY*: int
    ## Viewport rectangle in pixels, computed by the vanilla centring/clamping
    ## rule when the host supplied the map and screen sizes (Event.cs:3550-3580).
    viewportPixelX*, viewportPixelY*: int
    viewportWidth*, viewportHeight*: int
    mapPixelWidth*, mapPixelHeight*: int
    viewportFollowsPlayer*: bool
    viewportClamp*: bool
    viewportFrozen*: bool
    playerControl*: bool
    playerControlSequence*: string
    ## Event.farmerAddedSpeed (Event.cs:3880), set by `speed farmer <n>` and
    ## read by Farmer.getMovementSpeed while an event runs (Farmer.cs:8084).
    farmerAddedSpeed*: int
    dialogueUp*: bool
    questionUp*: bool
    simultaneous*: bool
    rotateLocation: bool
    mapName*: string
    music*: string
    isFestival*: bool
    festivalId*: string
    festivalTimerMs*: int
    festivalScore*: int
    timeOfDayAfterFade*: int
    exitLocation*: string
    exitTileX*, exitTileY*: int
    exitFreezeMs*: int
    skipped*: bool
    ## The Data/Events id this VM is running, and whether Event.exitEvent
    ## should add it to Farmer.eventsSeen (Event.cs:3929-3931, :4746-4754).
    ## The eventSeen command (Event.cs:3684-3689) can clear the flag.
    eventId*: string
    markEventSeen*: bool
    ## Event.specialEventVariable1, toggled by answering a "forkN" question
    ## (Event.answerDialogue, Event.cs:12810-12817).
    specialEventVariable1*: bool
    mailReceived*: seq[string]
    ## Ids toggled by the questionAnswered command (Event.cs:3694-3706). The
    ## fork command consults this together with mailReceived, exactly like
    ## Game1.player.dialogueQuestionsAnswered (Event.cs:1811-1827).
    questionsAnswered*: seq[string]
    ## True once the host has seeded mailReceived/questionsAnswered from the
    ## save. Until then fork cannot tell "absent" from "unknown", so it keeps
    ## the vanilla branch instead of skipping a script that should run.
    playerFlagsKnown*: bool
    worldStates*: seq[string]
    conversationTopics*: seq[string]
    ## Advanced move controller (Event.setUpAdvancedMove, Event.cs:13300):
    ## the actor walks absolute waypoints in order, optionally looping.
    advancedActor*: string
    advancedWaypoints*: seq[tuple[x, y: int]]
    advancedIndex*: int
    advancedLoop*: bool
    ## `end <behavior>` argument (Event.endBehaviors, Event.cs:4480+). The host
    ## decides what bed/newDay/warpOut mean; dialogue behaviors are handled in
    ## the VM so the final line is still shown before the event exits.
    endBehavior*: string
    endAfterDialogue*: bool
    ## `end dialogueWarpOut` still has to warp after the final line closes
    ## (Event.cs:4578-4602). closeDialogue cannot push an effect (the next
    ## stepEvent clears the buffer), so it raises this flag and stepEvent emits
    ## the warp once.
    pendingEndWarp*: bool
    ## Presentation state of the non-blocking event commands. The host reads it
    ## every frame to draw actors' bubbles, temporary sprites and screen shake;
    ## stepEvent ages it exactly like Character/GameLocation update.
    tempSprites*: seq[EventTempSprite]
    textAboveHeadActor*, textAboveHeadText*: string
    textAboveHeadMs*: int
    shakeActor*: string
    shakeMs*: int
    emoteActor*: string
    emoteId*: int
    emoteMs*: int
    jumpActor*: string
    jumpMs*: int
    ## Speak/message text that carried interactive dialogue commands ($q/$r/$y).
    ## The VM shows the responses through the normal question overlay and
    ## splices the chosen branch back as a message when answered.
    dialoguePending*: bool
    dialogueBranches*: seq[string]
    errors*: seq[string]
    effects*: seq[EventEffect]
    ## `cutscene <id>` custom scripts (Event.cs:1955-2010). While one runs the
    ## VM waits in epWaitingCustom and steps it until it reports finished,
    ## exactly like Event.currentCustomEventScript / Game1.currentMinigame.
    customName*: string
    maruComet*: MaruCometState
    greenTea*: GreenTeaState
    customRng*: CompatRandom
    ## Event `changePortrait` handoff (Event.cs:2666-2689): the latest suffix
    ## ("" when the command reset the actor's appearance) and its actor. The
    ## host maps a non-empty suffix onto DialogueBox's
    ## gDialoguePortraitOverride without the sim touching host globals.
    portraitOverride*: string
    portraitOverrideActor*: string

const
  PixelsPerTile* = 64
  DefaultFadeSpeed* = 0.007'f32
  FarmHouseEntryX* = 64
  FarmHouseEntryY* = 15
  FestivalExitFreezeMs* = 1500
  EggHuntDurationMs* = 52000
  IceFishingDurationMs* = 120000
  TextAboveHeadDurationMs* = 3000   ## NPC.showTextAboveHead default duration
  EmoteDurationMs* = 1080           ## Character.updateEmote: 4*250 ms in + out.
  JumpDurationMs* = 400

type
  EndBehaviorKind* = enum
    ebNone
    ebBed
    ebNewDay
    ebInvisible
    ebInvisibleWarpOut
    ebWarpOut
    ebDialogueWarpOut
    ebDialogue
    ebPosition
    ebBeginGame
    ebCredits
    ebWedding
    ebQiSummitCheat
    ebIslandDepart
    ebTunnelDepart
    ebMaru1
    ebLeo
    ebOther

  EndBehavior* = object
    ## Parsed `end <behavior> ...` argument (Event.endBehaviors,
    ## Event.cs:4480-4742). The VM applies the parts it can see; the host
    ## performs the world changes (bed warp, day advance, invisibility).
    kind*: EndBehaviorKind
    npc*: string
    dialogue*: string
    x*, y*: int

# --- actor helpers -----------------------------------------------------------

proc findActor*(vm: EventVm, name: string): int =
  for i, actor in vm.actors:
    if actor.name == name:
      return i
  -1

proc ensureActor(vm: var EventVm, name: string, kind = akNpc): int =
  result = vm.findActor(name)
  if result >= 0:
    return
  vm.actors.add EventActor(name: name, kind: kind, facing: 2,
                           speed: 2, visible: true)
  result = vm.actors.high

proc tileOf(pixels: float32): int =
  int(pixels) div PixelsPerTile

proc setActorTile(actor: var EventActor, tx, ty: int) =
  actor.px = float32(tx * PixelsPerTile)
  actor.py = float32(ty * PixelsPerTile)
  actor.hasTarget = false

proc actorTileX*(actor: EventActor): int = tileOf(actor.px)
proc actorTileY*(actor: EventActor): int = tileOf(actor.py)

proc isFarmerActorId(name: string): bool =
  ## Event.IsFarmerActorId matches the "farmer" group plus "otherFarmers"
  ## (Event.cs:11990-12030). Multiplayer farmer numbers are accepted too.
  name == "farmer" or name == "otherFarmers" or
    (name.startsWith("farmer") and name.len > 6 and
     name[6 .. ^1].allCharsInSet({'0' .. '9'}))

# --- effects -----------------------------------------------------------------

proc pushEffect(vm: var EventVm, effect: EventEffect) =
  vm.effects.add effect

proc drainEffects*(vm: var EventVm): seq[EventEffect] =
  ## Take the effects accumulated so far and clear the buffer.
  result = vm.effects
  vm.effects = @[]

# --- parsing helpers ---------------------------------------------------------

proc parseIntOr(text: string, fallback: int): int =
  try:
    parseInt(text)
  except ValueError:
    fallback

proc argInt(args: seq[string], index: int, fallback: int): int =
  if index < args.len: parseIntOr(args[index], fallback) else: fallback

proc argStr(args: seq[string], index: int): string =
  if index < args.len: args[index] else: ""

proc parseFloatOr(text: string, fallback: float): float =
  try:
    parseFloat(text)
  except ValueError:
    fallback

proc remainderAfter(args: seq[string], start: int): string =
  if start >= args.len:
    return ""
  args[start .. ^1].join(" ")

proc actorIndex(vm: EventVm, name: string): int =
  ## Actor lookup with the vanilla aliases: a "spouse..." name reaches the
  ## spouse actor and any farmer actor id reaches the local farmer
  ## (Event.getActorByName / IsFarmerActorId, Event.cs:11990-12030).
  result = vm.findActor(name)
  if result < 0 and name.contains("spouse"):
    result = vm.findActor("spouse")
  if result < 0 and isFarmerActorId(name):
    result = vm.findActor("farmer")

proc boolArg(args: seq[string], index: int, fallback: bool): bool =
  if index >= args.len:
    return fallback
  case args[index].toLowerAscii
  of "true", "1", "yes": true
  of "false", "0", "no": false
  else: fallback

proc clampInt(value, low, high: int): int =
  if high < low:
    return low
  max(low, min(high, value))

proc parseEndBehavior*(command: EventCommand): EndBehavior =
  ## Event.endBehaviors switch (Event.cs:4486-4740). Only the behavior name and
  ## the arguments it reads are kept; the VM/host decide what to do with them.
  if command.args.len < 2:
    return EndBehavior(kind: ebNone)
  let behavior = command.args[1].toLowerAscii
  result = EndBehavior(kind: ebOther)
  case behavior
  of "bed": result.kind = ebBed
  of "newday": result.kind = ebNewDay
  of "invisible":
    result.kind = ebInvisible
    result.npc = argStr(command.args, 2)
  of "invisiblewarpout":
    result.kind = ebInvisibleWarpOut
    result.npc = argStr(command.args, 2)
  of "warpout": result.kind = ebWarpOut
  of "dialoguewarpout":
    result.kind = ebDialogueWarpOut
    result.npc = argStr(command.args, 2)
    result.dialogue = argStr(command.args, 3)
  of "dialogue":
    result.kind = ebDialogue
    result.npc = argStr(command.args, 2)
    result.dialogue = argStr(command.args, 3)
  of "position":
    result.kind = ebPosition
    result.x = argInt(command.args, 2, 0)
    result.y = argInt(command.args, 3, 0)
  of "begingame": result.kind = ebBeginGame
  of "credits": result.kind = ebCredits
  of "wedding": result.kind = ebWedding
  of "qisummitcheat": result.kind = ebQiSummitCheat
  of "islanddepart": result.kind = ebIslandDepart
  of "tunnelldepart", "tunneldepart": result.kind = ebTunnelDepart
  of "maru1": result.kind = ebMaru1
  of "leo": result.kind = ebLeo
  else: result.kind = ebOther

proc hasActiveOverlay*(vm: EventVm): bool =
  ## True while anything the host draws outside the dialogue box is alive.
  vm.textAboveHeadMs > 0 or vm.shakeMs > 0 or vm.emoteMs > 0 or
    vm.jumpMs > 0 or vm.tempSprites.len > 0

proc shakeOffset*(vm: EventVm): tuple[x, y: int] =
  ## Vanilla shakes the drawn NPC by a random +/-1 px while NPC.shakeTimer
  ## runs (NPC.cs:5078, 5084). A deterministic alternating offset keeps the
  ## port reproducible.
  if vm.shakeMs <= 0:
    return (0, 0)
  let phase = (vm.shakeMs div 50) mod 4
  case phase
  of 0: (2, 0)
  of 1: (0, 2)
  of 2: (-2, 0)
  else: (0, -2)

proc sceneShakeOffset*(vm: EventVm): tuple[x, y: int] =
  ## Same deterministic shake, exposed for the whole scene pass. The vanilla
  ## `shake` command only nudges the named NPC, but the port has no per-actor
  ## sprite hook in the world draw, so the host applies this to the world quads
  ## (documented deviation) to keep the effect visible and reproducible.
  vm.shakeOffset()

proc tempSpriteFrame*(sprite: EventTempSprite): int =
  ## Current frame of a TemporaryAnimatedSprite from its elapsed time
  ## (TemporaryAnimatedSprite.cs:1860-1910). The vanilla timer advances one
  ## frame per update when `timer > interval`; using elapsed time instead makes
  ## the frame independent of the fixed-step size. Ping-pong bounces over
  ## `2*(length-1)` steps, otherwise it wraps every `length`.
  if sprite.length <= 1:
    return 0
  let step = if sprite.intervalMs > 0: sprite.elapsedMs div sprite.intervalMs
             else: 0
  if sprite.pingPong:
    let cycle = 2 * (sprite.length - 1)
    let m = step mod cycle
    if m < sprite.length: m else: cycle - m
  else:
    step mod sprite.length

proc tempSpriteSourceRect*(sprite: EventTempSprite,
                           cellW = 64, cellH = 64): tuple[x, y, w, h: int] =
  ## Source cell for the sprite. Specific/static sprites carry an explicit
  ## rectangle; row sprites walk horizontally in the animation sheet
  ## (TemporaryAnimatedSprite.cs:1868-1869 advances sourceRect.X by the cell
  ## width, not Y).
  if sprite.sourceW > 0 and sprite.sourceH > 0:
    return (sprite.sourceX + tempSpriteFrame(sprite) * sprite.sourceW,
            sprite.sourceY, sprite.sourceW, sprite.sourceH)
  (tempSpriteFrame(sprite) * cellW, sprite.row * cellH, cellW, cellH)

proc advanceTempSprite*(sprite: var EventTempSprite, dtMs: int): bool =
  ## One update tick of a TemporaryAnimatedSprite (TemporaryAnimatedSprite.cs:
  ## 1683-1910). Returns false once it unloads (faded out or scaled away).
  ## Lifetime (`remainingMs`) is aged separately by ageOverlay, which keeps the
  ## "0 = until removeTemporarySprites" contract. Motion is applied per 16 ms
  ## so it does not depend on the step size.
  if dtMs <= 0:
    return true
  var effectiveDt = dtMs
  if sprite.delayMs > 0:
    ## delayBeforeAnimationStart freezes the sprite, and the step that
    ## crosses it carries the remainder into the animation timer
    ## (TemporaryAnimatedSprite.cs:1709-1720).
    if dtMs <= sprite.delayMs:
      sprite.delayMs -= dtMs
      return true
    effectiveDt = dtMs - sprite.delayMs
    sprite.delayMs = 0
  sprite.elapsedMs += effectiveDt
  let ticks = float32(effectiveDt) / 16.0'f32
  if sprite.alphaFade != 0:
    ## alpha -= alphaFade per update: positive fades out, negative fades in
    ## (TemporaryAnimatedSprite.cs:1745).
    sprite.alpha = max(0.0'f32, min(1.0'f32,
                      sprite.alpha - sprite.alphaFade * ticks))
  if sprite.motionX != 0 or sprite.motionY != 0:
    sprite.pixelX += int(sprite.motionX * ticks)
    sprite.pixelY += int(sprite.motionY * ticks)
  sprite.alpha > 0 and sprite.scale > 0

proc baseTempSprite(): EventTempSprite =
  EventTempSprite(scale: 1.0'f32, alpha: 1.0'f32, pingPongMotion: 1,
                  length: 1, intervalMs: 100, tint: 0xFFFFFF'u32)

proc specificTempSprites*(spriteId: string, args: seq[string];
                          rng: var CompatRandom; eventId = ""):
    seq[EventTempSprite] =
  ## The subset of Event.addSpecificTemporarySprite the port resolves
  ## (Event.cs:6220-10836). Each entry cites the exact vanilla construction.
  ## Unknown ids keep the old behaviour: one raw record held until
  ## removeTemporarySprites, so a script never stalls.
  case spriteId
  of "heart":
    ## Event.cs:10624-10632: Cursors(211,428,7,6), 2000 ms, 1 frame, at
    ## tile*64 + (-16,-16), layerDepth 1, scale 4, drifting up while fading.
    var sprite = baseTempSprite()
    sprite.spriteId = spriteId
    sprite.textureName = "LooseSprites/Cursors"
    sprite.x = argInt(args, 2, 0)
    sprite.y = argInt(args, 3, 0)
    sprite.pixelX = -16
    sprite.pixelY = -16
    sprite.sourceX = 211
    sprite.sourceY = 428
    sprite.sourceW = 7
    sprite.sourceH = 6
    sprite.intervalMs = 2000
    sprite.length = 1
    sprite.layerDepth = 1.0'f32
    sprite.scale = 4.0'f32
    sprite.motionY = -0.5'f32
    sprite.alphaFade = 0.01'f32
    result.add sprite
  of "staticSprite":
    ## Event.cs:9810-9835: staticSprite <texture> <rect x y w h> <tile x y>
    ## [id=999] [layerDepth=1]; one frame held for 999999 ms at scale 4.
    var sprite = baseTempSprite()
    sprite.spriteId = spriteId
    sprite.textureName = argStr(args, 2).replace("\\", "/")
    sprite.sourceX = argInt(args, 3, 0)
    sprite.sourceY = argInt(args, 4, 0)
    sprite.sourceW = argInt(args, 5, 0)
    sprite.sourceH = argInt(args, 6, 0)
    sprite.x = argInt(args, 7, 0)
    sprite.y = argInt(args, 8, 0)
    sprite.id = argInt(args, 9, 999)
    sprite.layerDepth = float32(parseFloatOr(argStr(args, 10), 1.0))
    sprite.intervalMs = 999999
    sprite.scale = 4.0'f32
    result.add sprite
  of "swordswipe":
    ## Event.cs:9584-9593: TileSheets/animations (0,960,128,128), 60 ms,
    ## 4 frames, at tile*64 + (0,-32), layerDepth 1, scale 1.
    var swipe = baseTempSprite()
    swipe.spriteId = spriteId
    swipe.textureName = "TileSheets/animations"
    swipe.x = argInt(args, 2, 0)
    swipe.y = argInt(args, 3, 0)
    swipe.pixelY = -32
    swipe.sourceX = 0
    swipe.sourceY = 960
    swipe.sourceW = 128
    swipe.sourceH = 128
    swipe.intervalMs = 60
    swipe.length = 4
    swipe.layerDepth = 1.0'f32
    swipe.scale = 1.0'f32
    result.add swipe
  of "balloonBirds":
    ## Event.cs:9971-9990: two Cursors (388,1894,24,22) sprites, 100 ms,
    ## 6 frames, 9999 loops, scale 4, motion (-3,0), delayed 1500 ms, at
    ## (48,off+12) and (47,off+13) tiles.
    let offset = argInt(args, 2, 0)
    for pair in [(48, offset + 12), (47, offset + 13)]:
      var bird = baseTempSprite()
      bird.spriteId = spriteId
      bird.textureName = "LooseSprites/Cursors"
      bird.x = pair[0]
      bird.y = pair[1]
      bird.sourceX = 388
      bird.sourceY = 1894
      bird.sourceW = 24
      bird.sourceH = 22
      bird.intervalMs = 100
      bird.length = 6
      bird.totalLoops = 9999
      bird.layerDepth = 1.0'f32
      bird.scale = 4.0'f32
      bird.motionX = -3.0'f32
      bird.delayMs = 1500
      result.add bird
  of "springOnion":
    ## Event.cs:7728-7738: the Cursors onion patch, id 999, which the
    ## curtainOpen/curtainClose ids below animate.
    var onion = baseTempSprite()
    onion.spriteId = spriteId
    onion.textureName = "LooseSprites/Cursors"
    onion.x = 84
    onion.y = 39
    onion.sourceX = 1
    onion.sourceY = 129
    onion.sourceW = 16
    onion.sourceH = 16
    onion.intervalMs = 200
    onion.length = 8
    onion.totalLoops = 999999
    onion.layerDepth = 0.4736'f32
    onion.scale = 4.0'f32
    onion.id = 999
    result.add onion
  of "grandpaNight":
    ## Event.cs:9897-9909: two 639x176 Cursors bands that fade in from
    ## alpha 0.01 (alphaFade -0.002), cyan in front and blue flipped below.
    var front = baseTempSprite()
    front.spriteId = spriteId
    front.textureName = "LooseSprites/Cursors"
    front.x = 0
    front.y = 1
    front.sourceX = 0
    front.sourceY = 1453
    front.sourceW = 639
    front.sourceH = 176
    front.intervalMs = 9999
    front.totalLoops = 999999
    front.layerDepth = 0.9'f32
    front.scale = 4.0'f32
    front.alpha = 0.01'f32
    front.alphaFade = -0.002'f32
    front.tint = 0x00FFFF'u32
    result.add front
    var below = front
    below.y = 12                  # new Vector2(0f, 768f) in pixels
    below.flipped = true
    below.tint = 0x0000FF'u32
    result.add below
  of "maruTelescope":
    ## Event.cs:6590-6620: nine Cursors sparkles at random tiles that rise
    ## after 8 s, plus one shooting star for event 5183338. The port has no
    ## global Game1.random, so the VM's event generator stands in (same
    ## Next(min,max) shape).
    for i in 0 ..< 9:
      var sparkle = baseTempSprite()
      sparkle.spriteId = spriteId
      sparkle.textureName = "LooseSprites/Cursors"
      sparkle.x = int(rng.nextInt(1, 28))
      sparkle.y = int(rng.nextInt(1, 20))
      sparkle.sourceX = 256
      sparkle.sourceY = 1680
      sparkle.sourceW = 16
      sparkle.sourceH = 16
      sparkle.intervalMs = 80
      sparkle.length = 5
      sparkle.layerDepth = 1.0'f32
      sparkle.scale = 4.0'f32
      sparkle.delayMs = 8000 + i * int(rng.nextInt(2000))
      sparkle.motionX = 4.0'f32
      sparkle.motionY = 4.0'f32
      result.add sparkle
    if eventId == "5183338":
      var star = baseTempSprite()
      star.spriteId = spriteId
      star.textureName = "LooseSprites/Cursors"
      star.x = -2
      star.y = 13
      star.sourceX = 206
      star.sourceY = 1827
      star.sourceW = 15
      star.sourceH = 27
      star.intervalMs = 80
      star.length = 4
      star.totalLoops = 999
      star.layerDepth = 1.0'f32
      star.scale = 4.0'f32
      star.delayMs = 7000
      star.motionX = 2.0'f32
      star.motionY = -0.5'f32
      star.alpha = 0.01'f32
      star.alphaFade = -0.005'f32
      result.add star
  else:
    var sprite = baseTempSprite()
    sprite.spriteId = spriteId
    sprite.x = argInt(args, 2, 0)
    sprite.y = argInt(args, 3, 0)
    sprite.remainingMs = 0
    result.add sprite

proc updateViewportPixels(vm: var EventVm, tileX, tileY: int, doClamp: bool) =
  ## Event.DefaultCommands.Viewport's centring and clamping on the real
  ## viewport rectangle (Event.cs:3552-3595): centre on the tile, centre the
  ## whole map when the viewport is wider than it, otherwise clamp to the map
  ## edges. The port has no Game1.viewport here, so the computed pixel origin
  ## is stored for the host.
  if vm.viewportWidth <= 0 or vm.viewportHeight <= 0:
    return
  var px = tileX * PixelsPerTile + 32 - vm.viewportWidth div 2
  var py = tileY * PixelsPerTile + 32 - vm.viewportHeight div 2
  if px > 0 and vm.viewportWidth > vm.mapPixelWidth:
    px = (vm.mapPixelWidth - vm.viewportWidth) div 2
  if py > 0 and vm.viewportHeight > vm.mapPixelHeight:
    py = (vm.mapPixelHeight - vm.viewportHeight) div 2
  if doClamp:
    if vm.mapPixelWidth >= vm.viewportWidth:
      if px + vm.viewportWidth > vm.mapPixelWidth:
        px = vm.mapPixelWidth - vm.viewportWidth
      if px < 0:
        px = 0
    else:
      px = vm.mapPixelWidth div 2 - vm.viewportWidth div 2
    if vm.mapPixelHeight >= vm.viewportHeight:
      if py + vm.viewportHeight > vm.mapPixelHeight:
        py = vm.mapPixelHeight - vm.viewportHeight
    else:
      py = vm.mapPixelHeight div 2 - vm.viewportHeight div 2
    if py < 0:
      py = 0
  vm.viewportPixelX = px
  vm.viewportPixelY = py

proc setViewportBounds*(vm: var EventVm, mapPixelWidth, mapPixelHeight,
                        viewportWidth, viewportHeight: int) =
  ## Give the VM the current map and screen size so `viewport` can compute the
  ## faithful pixel origin. Purely informational: without bounds the command
  ## still records its tile target.
  vm.mapPixelWidth = mapPixelWidth
  vm.mapPixelHeight = mapPixelHeight
  vm.viewportWidth = viewportWidth
  vm.viewportHeight = viewportHeight

proc fadeAlpha*(vm: EventVm): int =
  ## 0 (clear) .. 255 (black), the value the host draws as a full-screen blend.
  clampInt(int(vm.fadeLevel * 255.0'f32 + 0.5'f32), 0, 255)

proc moveActorTo*(vm: var EventVm, name: string, tx, ty, facing: int): bool

proc startNextAdvancedMove(vm: var EventVm): bool =
  ## Launch the queued NPCController waypoint, if any. Returns true when a
  ## move was started (so the caller keeps waiting).
  if vm.advancedActor.len == 0 or vm.advancedWaypoints.len == 0:
    return false
  if vm.advancedIndex >= vm.advancedWaypoints.len:
    if not vm.advancedLoop:
      vm.advancedActor = ""
      return false
    vm.advancedIndex = 0
  let index = vm.findActor(vm.advancedActor)
  if index < 0:
    vm.advancedActor = ""
    return false
  let waypoint = vm.advancedWaypoints[vm.advancedIndex]
  inc vm.advancedIndex
  discard vm.moveActorTo(vm.advancedActor, waypoint.x, waypoint.y,
                         vm.actors[index].facing)
  true

# --- construction ------------------------------------------------------------

proc actorsFromFestivalActors*(actors: seq[FestivalActor]): seq[EventActor] =
  ## Bridge the map's Set-Up entries into VM actors. The vanilla actor name is
  ## resolved from Data/Characters by the host; index-based names keep the VM
  ## independent of that table.
  result = @[]
  for actor in actors:
    result.add EventActor(name: "actor" & $actor.actorIndex,
                          kind: akNpc,
                          px: float32(actor.tileX * PixelsPerTile),
                          py: float32(actor.tileY * PixelsPerTile),
                          facing: actor.direction, speed: 2, visible: true)

proc applyCharacterHeader*(vm: var EventVm, description: string)

proc initEventVm*(rawScript: string,
                  farmerTileX = 0, farmerTileY = 0, farmerFacing = 2,
                  isFestival = false, festivalId = "",
                  actorLayer: seq[EventActor] = @[]): EventVm =
  ## Parse a whole event script and place the player group. CurrentCommand
  ## starts at 3 because entries 0..2 are music/camera/character positions
  ## (Event.cs:5028-5115).
  result = EventVm(
    phase: epRunning,
    commandIndex: 3,
    fadeLevel: 0.0'f32,
    fadeTarget: 0.0'f32,
    fadeSpeed: DefaultFadeSpeed,
    isFestival: isFestival,
    festivalId: festivalId,
    actorLayer: actorLayer,
    markEventSeen: true,
    viewportFrozen: true,
    customRng: initCompatRandom(0))
  let parts = splitQuoteAware(rawScript)
  result.commands = @[]
  for part in parts:
    result.commands.add parseEventCommand(part)
  result.actors.add EventActor(name: "farmer", kind: akFarmer, speed: 2,
                               visible: true, facing: farmerFacing)
  setActorTile(result.actors[0], farmerTileX, farmerTileY)
  # setUpCharacters parses the third header entry (Event.cs:5832-5890).
  if parts.len >= 3:
    result.applyCharacterHeader(parts[2])

proc applyCharacterHeader*(vm: var EventVm, description: string) =
  ## setUpCharacters (Event.cs:5832-5890): groups of
  ## "actorName tileX tileY direction". x == -1 keeps an existing map actor in
  ## place; special names (spouse/cat/dog/pet/golem/Junimo/otherFarmers) are
  ## actors of their own. This VM has no NPC database, so names stay symbolic.
  let tokens = splitArgs(description)
  var i = 0
  while i + 3 < tokens.len:
    let name = tokens[i]
    let tx = parseIntOr(tokens[i + 1], 0)
    let ty = parseIntOr(tokens[i + 2], 0)
    let facing = parseIntOr(tokens[i + 3], 2)
    i += 4
    if name == "farmer":
      let index = vm.findActor("farmer")
      if index >= 0 and tx != -1:
        setActorTile(vm.actors[index], tx, ty)
        vm.actors[index].facing = facing
    elif tx == -1:
      continue
    elif name == "otherFarmers":
      # One actor per connected farmer; the port is single-player, so the
      # local farmer is the only one and no extra actor is created.
      continue
    else:
      let index = vm.ensureActor(name, akNpc)
      setActorTile(vm.actors[index], tx, ty)
      vm.actors[index].facing = facing

proc seedPlayerFlags*(vm: var EventVm, mailReceived: openArray[string],
                      questionsAnswered: openArray[string] = []) =
  ## Give fork the same flag sets vanilla reads off Game1.player
  ## (Event.cs:1811-1827). Hosts call this once per event from the save; a VM
  ## that never got seeded leaves playerFlagsKnown false and fork keeps its
  ## pre-seeding behavior.
  for mail in mailReceived:
    if mail notin vm.mailReceived:
      vm.mailReceived.add mail
  for id in questionsAnswered:
    if id notin vm.questionsAnswered:
      vm.questionsAnswered.add id
  vm.playerFlagsKnown = true

# --- movement ----------------------------------------------------------------

proc stepActors(vm: var EventVm, dtMs: int): bool =
  ## Move every actor toward its target tile. Returns true when all arrived.
  ## Character.MovePosition advances speed pixels per 16 ms tick, so the
  ## budget is speed * dt / 16 (Event.cs:5200-5275).
  var anyTarget = false
  for i in 0 ..< vm.actors.len:
    if not vm.actors[i].hasTarget:
      continue
    anyTarget = true
    var actor = vm.actors[i]
    let targetPx = float32(actor.targetX * PixelsPerTile)
    let targetPy = float32(actor.targetY * PixelsPerTile)
    var budget = float32(actor.speed * dtMs) / 16.0'f32
    if actor.px < targetPx:
      let step = min(budget, targetPx - actor.px)
      actor.px += step
      budget -= step
    elif actor.px > targetPx:
      let step = min(budget, actor.px - targetPx)
      actor.px -= step
      budget -= step
    if actor.py < targetPy:
      let step = min(budget, targetPy - actor.py)
      actor.py += step
      budget -= step
    elif actor.py > targetPy:
      let step = min(budget, actor.py - targetPy)
      actor.py -= step
      budget -= step
    if actor.px == targetPx and actor.py == targetPy:
      actor.hasTarget = false
    vm.actors[i] = actor
  if not anyTarget:
    return true
  for actor in vm.actors:
    if actor.hasTarget:
      return false
  true

proc moveActorTo*(vm: var EventVm, name: string, tx, ty, facing: int): bool =
  let index = vm.findActor(name)
  if index < 0:
    return false
  vm.actors[index].targetX = tx
  vm.actors[index].targetY = ty
  vm.actors[index].facing = facing
  vm.actors[index].hasTarget = true
  true

# --- fade --------------------------------------------------------------------

proc advanceFade(vm: var EventVm, dtMs: int): bool =
  ## Fade speed is per 16 ms frame (Game1.globalFade increments by the same
  ## value each tick). Returns true once the target is reached.
  let step = vm.fadeSpeed * float32(dtMs) / 16.0'f32
  if vm.fadeLevel < vm.fadeTarget:
    vm.fadeLevel = min(vm.fadeTarget, vm.fadeLevel + step)
  elif vm.fadeLevel > vm.fadeTarget:
    vm.fadeLevel = max(vm.fadeTarget, vm.fadeLevel - step)
  vm.fadeLevel == vm.fadeTarget

# --- command execution -------------------------------------------------------

proc hasDialogueCommands(text: string): bool =
  ## Cheap gate so ordinary lines never pay for the dialogue interpreter.
  for marker in ["$q", "$r", "$y", "$1", "$action", "$v", "$t", "$query", "$d", "$p"]:
    if text.contains(marker):
      return true
  false

proc resolveEventDialogue(vm: var EventVm, raw: string):
    tuple[text: string, interactive: bool, choices: seq[string]] =
  ## Run a speak/message payload through Dialogue.parseDialogueString
  ## (sim/dialogue.interpretDialogue, Dialogue.cs:609-913) so $1/$q/$r/$y/$p/$d,
  ## $t, $action and $v behave inside events too. Interactive $q/$r/$y become
  ## the event's normal question overlay; the chosen branch is queued back as a
  ## message by answerQuestion.
  var ctx = DialogueCommandContext()
  for answer in vm.questionsAnswered:
    ctx.answers.incl answer
  for mail in vm.mailReceived:
    ctx.mailReceived.incl mail
  ctx.daysPlayed = uint32(max(0, vm.commandIndex))
  var rng = initCompatRandom(int32(vm.commandIndex + 1))
  let speakerLines = initTable[string, string]()
  let script = interpretDialogue(raw, ctx, speakerLines, rng)
  for topic in script.timedTopics:
    if topic.topic notin vm.conversationTopics:
      vm.conversationTopics.add topic.topic
    vm.pushEffect EventEffect(kind: efAddConversationTopic, text: topic.topic)
  for mail in script.mailsToAdd:
    if mail notin vm.mailReceived:
      vm.mailReceived.add mail
    vm.pushEffect EventEffect(kind: efMail, text: mail)
  for action in script.actions:
    vm.pushEffect EventEffect(kind: efAction, text: action)
  if script.eventId.len > 0:
    vm.pushEffect EventEffect(kind: efStartEvent, text: script.eventId)
  result.text = script.pages.join("#")
  result.interactive = script.interactive and script.responses.len > 0
  if result.interactive:
    vm.dialogueBranches = @[]
    for response in script.responses:
      result.choices.add displayText(response)
      var branch = branchFor(response, speakerLines)
      if branch.len == 0:
        branch = response.nextPage
      vm.dialogueBranches.add branch
    if result.text.len == 0 and result.choices.len > 0:
      result.text = result.choices[0]

proc executeCommand(vm: var EventVm, command: EventCommand): bool =
  ## Run one command. Returns true when the VM should immediately try the next
  ## command, false when it must wait for a later tick or host input.
  case command.kind
  of ecMove:
    let args = command.args
    var continueFlag = none(bool)
    let rem = (args.len - 1) mod 4
    if rem == 1:
      continueFlag = some(args[^1].toLowerAscii == "true")
    elif rem > 1:
      vm.errors.add "move: invalid argument count"
      inc vm.commandIndex
      return true
    var started = false
    var missing = false
    var i = 1
    while i + 3 < args.len:
      let index = vm.findActor(args[i])
      if index < 0:
        # A missing actor is logged and the command skipped, never a stall
        # (Event.DefaultCommands.Move -> EventContext.LogErrorAndSkip,
        # Event.cs:99-106, EventContext.cs:44-47).
        vm.errors.add "move: no actor named '" & args[i] & "'"
        missing = true
        i += 4
        continue
      if vm.moveActorTo(args[i],
                        vm.actors[index].actorTileX + parseIntOr(args[i + 1], 0),
                        vm.actors[index].actorTileY + parseIntOr(args[i + 2], 0),
                        parseIntOr(args[i + 3], 2)):
        started = true
      i += 4
    if continueFlag.isSome:
      if continueFlag.get:
        ## Move advances its own command when the continue flag is true, but
        ## the next command still waits for the walk to finish
        ## (Event.cs:108-130, UpdateBeforeNextCommand Event.cs:5240-5275).
        vm.continueAfterMove = true
        inc vm.commandIndex
        if started:
          vm.phase = epWaitingMove
          return false
        return true
      vm.continueAfterMove = false
      if args.len == 2 and not started:
        inc vm.commandIndex
        return true
    if started:
      vm.phase = epWaitingMove
      return false
    if missing:
      inc vm.commandIndex
      return true
    return false

  of ecMoveTo:
    ## DefaultCommands.MoveTo (Event.cs:130-170): absolute tile target rather
    ## than a relative offset. Same trailing [continue] flag as move.
    let args = command.args
    if args.len < 5:
      inc vm.commandIndex
      return true
    let index = vm.findActor(args[1])
    if index < 0:
      vm.errors.add "moveTo: no actor named '" & args[1] & "'"
      inc vm.commandIndex
      return true
    discard vm.moveActorTo(args[1], parseIntOr(args[2], 0),
                           parseIntOr(args[3], 0), parseIntOr(args[4], 2))
    if args.len > 5 and args[5].toLowerAscii == "true":
      vm.continueAfterMove = true
      inc vm.commandIndex
      return true
    vm.phase = epWaitingMove
    return false

  of ecWarpOut:
    ## DefaultCommands.WarpOut: the farmer is sent to their home entrance.
    ## The host owns the actual location change; the VM only announces it.
    vm.pushEffect EventEffect(kind: efWarpOut, text: "farmer")
    inc vm.commandIndex
    return true

  of ecWarp:
    let args = command.args
    if args.len < 4:
      inc vm.commandIndex
      return true
    let name = args[1]
    let tx = parseIntOr(args[2], 0)
    let ty = parseIntOr(args[3], 0)
    var index = vm.findActor(name)
    if index < 0 and isFarmerActorId(name):
      index = vm.findActor("farmer")
    if index >= 0:
      setActorTile(vm.actors[index], tx, ty)
      vm.pushEffect EventEffect(kind: efWarp, text: name, x: tx, y: ty)
    else:
      vm.errors.add "warp: no actor named '" & name & "'"
    inc vm.commandIndex
    return true

  of ecWarpFarmers:
    ## Zero or more [x y dir] triplets, an offset direction, then the default
    ## triplet (Event.cs:622-680). Single-player has one farmer: player 1 uses
    ## the first triplet when the script lists any, otherwise the default one.
    let args = command.args
    if args.len < 5 or (args.len - 1) mod 3 != 1:
      vm.errors.add "warpFarmers: invalid number of arguments"
      inc vm.commandIndex
      return true
    let defaultStart = args.len - 4    # offset direction index (Event.num2)
    if args[defaultStart] notin ["up", "right", "down", "left"]:
      vm.errors.add "warpFarmers: invalid offset direction '" &
        args[defaultStart] & "'"
      inc vm.commandIndex
      return true
    let farmerIndex = vm.findActor("farmer")
    if farmerIndex >= 0:
      let triplet = if defaultStart >= 4: 1 else: defaultStart + 1
      let tx = parseIntOr(args[triplet], 0)
      let ty = parseIntOr(args[triplet + 1], 0)
      let facing = parseIntOr(args[triplet + 2], 2)
      setActorTile(vm.actors[farmerIndex], tx, ty)
      vm.actors[farmerIndex].facing = facing
      vm.pushEffect EventEffect(kind: efWarp, text: "farmer", x: tx, y: ty,
                                facing: facing)
    inc vm.commandIndex
    return true

  of ecFaceDirection:
    let args = command.args
    if args.len < 3:
      inc vm.commandIndex
      return true
    let name = args[1]
    let facing = parseIntOr(args[2], 2)
    var index = vm.findActor(name)
    if index < 0 and name.contains("spouse"):
      index = vm.findActor("spouse")
    if index < 0 and isFarmerActorId(name):
      index = vm.findActor("farmer")
    if index >= 0:
      vm.actors[index].facing = facing
      vm.actors[index].hasTarget = false
    else:
      # Missing NPC: log and skip (Event.cs:543-560).
      vm.errors.add "faceDirection: no actor named '" & name & "'"
    let continueImmediate = args.len > 3 and args[3].toLowerAscii == "true"
    if continueImmediate or index < 0:
      inc vm.commandIndex
      return true
    vm.waitMs = 500
    vm.phase = epWaitingPause
    return false

  of ecSpeed:
    let args = command.args
    if args.len < 3:
      inc vm.commandIndex
      return true
    let speed = parseIntOr(args[2], 2)
    # Event.Speed (Event.cs:705-724): the current farmer actor also sets
    # farmerAddedSpeed, which getMovementSpeed reads during events.
    if isFarmerActorId(args[1]):
      vm.farmerAddedSpeed = speed
    let index = vm.actorIndex(args[1])
    if index >= 0:
      vm.actors[index].speed = speed
    inc vm.commandIndex
    return true

  of ecPause, ecPrecisePause:
    let ms = if command.args.len > 1: parseIntOr(command.args[1], 0) else: 0
    if ms <= 0:
      inc vm.commandIndex
      return true
    vm.waitMs = ms
    vm.phase = epWaitingPause
    return false

  of ecViewport:
    ## DefaultCommands.Viewport (Event.cs:3508-3611).
    let args = command.args
    if args.len > 1 and args[1] == "move":
      if args.len >= 5:
        vm.viewportSpeedX = parseIntOr(args[2], 0)
        vm.viewportSpeedY = parseIntOr(args[3], 0)
        vm.viewportDurationMs = parseIntOr(args[4], 0)
      inc vm.commandIndex
      return true
    if args.len < 2:
      inc vm.commandIndex
      return true
    var tx = 0
    var ty = 0
    var action = ""
    var shouldFade = false
    var option = ""
    let isNumeric = parseIntOr(args[1], -99999) != -99999
    if not isNumeric:
      let target = args[1]
      if target == "player":
        vm.viewportFollowsPlayer = true
        let farmerIndex = vm.findActor("farmer")
        if farmerIndex >= 0:
          tx = vm.actors[farmerIndex].actorTileX
          ty = vm.actors[farmerIndex].actorTileY
      else:
        let index = vm.findActor(target)
        if index >= 0:
          tx = vm.actors[index].actorTileX
          ty = vm.actors[index].actorTileY
      if args.len > 2: action = args[2]
      let fadeIndex = if action == "clamp": 3 else: 2
      if args.len > fadeIndex: shouldFade = args[fadeIndex].toLowerAscii == "true"
      let optionIndex = if action == "clamp": 4 else: 2
      if args.len > optionIndex and optionIndex != fadeIndex: option = args[optionIndex]
      elif args.len > optionIndex and action != "clamp": option = ""
    else:
      tx = parseIntOr(args[1], 0)
      ty = parseIntOr(args[2], 0)
      if args.len > 3: action = args[3]
      let fadeIndex = if action == "clamp": 4 else: 3
      if args.len > fadeIndex: shouldFade = args[fadeIndex].toLowerAscii == "true"
      let optionIndex = if action == "clamp": 5 else: 4
      if args.len > optionIndex: option = args[optionIndex]
    let clamp = action == "clamp"
    let unfreeze = option == "unfreeze"
    vm.viewportX = tx
    vm.viewportY = ty
    vm.viewportClamp = clamp
    vm.viewportFrozen = not unfreeze
    updateViewportPixels(vm, tx, ty, clamp)
    vm.pushEffect EventEffect(kind: efViewport, x: tx, y: ty,
                              clampViewport: clamp, unfreezeViewport: unfreeze,
                              fadeViewport: shouldFade)
    inc vm.commandIndex
    return true

  of ecGlobalFade, ecGlobalFadeToClear, ecGlobalFadeViewport:
    let speed = if command.args.len > 1:
                  parseFloatOr(command.args[1], float(DefaultFadeSpeed))
                else: float(DefaultFadeSpeed)
    let continueDuring = command.args.len > 2 and
      command.args[2].toLowerAscii == "true"
    vm.fadeSpeed = float32(speed)
    vm.fadeTarget = if command.kind == ecGlobalFadeToClear: 0.0'f32 else: 1.0'f32
    let effectKind = case command.kind
      of ecGlobalFade: efGlobalFade
      of ecGlobalFadeViewport: efGlobalFadeViewport
      else: efGlobalFadeToClear
    vm.pushEffect EventEffect(kind: effectKind, fadeSpeed: float32(speed))
    if continueDuring:
      inc vm.commandIndex
      return true
    vm.phase = epWaitingFade
    return false

  of ecFade:
    let arg = if command.args.len > 1: command.args[1] else: ""
    if arg == "unfade":
      vm.fadeLevel = 0.0'f32
      vm.fadeTarget = 0.0'f32
      inc vm.commandIndex
      return true
    vm.fadeTarget = 1.0'f32
    vm.fadeSpeed = 0.02'f32   # Game1.fadeToBlackAlpha += 0.02 per frame
    vm.pushEffect EventEffect(kind: efFade)
    if vm.fadeLevel >= 0.97'f32:
      inc vm.commandIndex
      return true
    vm.phase = epWaitingFade
    return false

  of ecMessage:
    let text = remainderAfter(command.args, 1)
    if hasDialogueCommands(text):
      let resolved = resolveEventDialogue(vm, text)
      if resolved.interactive:
        vm.pushEffect EventEffect(kind: efQuestion, text: resolved.text,
                                  choices: resolved.choices)
        vm.dialoguePending = true
        vm.questionUp = true
        vm.phase = epWaitingQuestion
        return false
      vm.pushEffect EventEffect(kind: efDialogue, text: resolved.text)
    else:
      vm.pushEffect EventEffect(kind: efDialogue, text: text)
    vm.dialogueUp = true
    vm.phase = epWaitingDialogue
    return false

  of ecSpeak, ecSplitSpeak:
    let text = remainderAfter(command.args, 2)
    if hasDialogueCommands(text):
      let resolved = resolveEventDialogue(vm, text)
      if resolved.interactive:
        vm.pushEffect EventEffect(kind: efQuestion, text: resolved.text,
                                  choices: resolved.choices)
        vm.dialoguePending = true
        vm.questionUp = true
        vm.phase = epWaitingQuestion
        return false
      vm.pendingDialogue = some(EventEffect(kind: efDialogue, text: resolved.text))
    else:
      vm.pendingDialogue = some(EventEffect(kind: efDialogue, text: text))
    vm.speakWaitMs = 500      # Event.DefaultCommands.Speak, Event.cs:2275
    vm.phase = epWaitingSpeak
    return false

  of ecQuestion, ecQuickQuestion:
    var question = ""
    var choices: seq[string] = @[]
    if command.kind == ecQuestion and command.args.len >= 3:
      # args[2] is only the first '#" piece after whitespace splitting: use the
      # raw command text after the dialogue key instead (Event.cs:2950-2968).
      let rawStart = command.raw.find(' ')
      if rawStart >= 0:
        let rest = command.raw[rawStart + 1 .. ^1].strip
        let keyEnd = rest.find(' ')
        let payload = if keyEnd >= 0: rest[keyEnd + 1 .. ^1] else: ""
        let pieces = payload.split('#')
        question = pieces[0].strip(chars = {' ', '"'})
        for i in 1 ..< pieces.len:
          choices.add pieces[i].strip(chars = {' ', '"'})
    else:
      # quickQuestion: question#answer#...#answer(break)logic...
      let rawStart = command.raw.find(' ')
      let payload = if rawStart >= 0: command.raw[rawStart + 1 .. ^1] else: ""
      let first = payload.split("(break)")[0]
      let pieces = first.split('#')
      question = pieces[0].strip(chars = {' ', '"'})
      for i in 1 ..< pieces.len:
        choices.add pieces[i].strip(chars = {' ', '"'})
    vm.pushEffect EventEffect(kind: efQuestion, text: question,
                              choices: choices)
    vm.questionUp = true
    vm.phase = epWaitingQuestion
    return false

  of ecChangeToTemporaryMap:
    if command.args.len > 1:
      vm.mapName = command.args[1]
      vm.pushEffect EventEffect(kind: efChangeMap, text: command.args[1])
    inc vm.commandIndex
    return true

  of ecLoadActors:
    ## Event.LoadActors (Event.cs:3264-3306) adds the map's Set-Up actors to
    ## the ones setUpCharacters already placed; it never drops the farmer
    ## group. Merge by name so a re-run is idempotent.
    for actor in vm.actorLayer:
      if vm.findActor(actor.name) < 0:
        vm.actors.add actor
    if vm.findActor("farmer") < 0:
      vm.actors.add EventActor(name: "farmer", kind: akFarmer, speed: 2,
                               visible: true, facing: 2)
    inc vm.commandIndex
    return true

  of ecPlayMusic:
    vm.music = remainderAfter(command.args, 1)
    vm.pushEffect EventEffect(kind: efMusic, text: vm.music)
    inc vm.commandIndex
    return true

  of ecStopMusic:
    vm.pushEffect EventEffect(kind: efStopMusic)
    inc vm.commandIndex
    return true

  of ecPlaySound:
    vm.pushEffect EventEffect(kind: efSound,
                              text: if command.args.len > 1: command.args[1] else: "")
    inc vm.commandIndex
    return true

  of ecTemporarySprite:
    ## temporarySprite <x> <y> <row> <length> [interval] [flipped]
    ## [layerDepth] (Event.cs:1264-1275): the sheet is the row in the animation
    ## sheet and the sprite lives length * interval milliseconds.
    let args = command.args
    if args.len < 5:
      inc vm.commandIndex
      return true
    let row = parseIntOr(args[3], 0)
    let length = max(1, parseIntOr(args[4], 1))
    let interval = max(1, parseIntOr(if args.len > 5: args[5] else: "300", 300))
    var sprite = baseTempSprite()
    sprite.x = parseIntOr(args[1], 0)
    sprite.y = parseIntOr(args[2], 0)
    sprite.row = row
    sprite.length = length
    sprite.intervalMs = interval
    sprite.flipped = args.len > 6 and args[6].toLowerAscii == "true"
    sprite.layerDepth =
      if args.len > 7: float32(parseFloatOr(args[7], -1.0)) else: -1.0'f32
    sprite.remainingMs = length * interval
    vm.tempSprites.add sprite
    vm.pushEffect EventEffect(
      kind: efTemporarySprite,
      x: sprite.x, y: sprite.y, text: $row,
      durationMs: sprite.remainingMs, flipped: sprite.flipped,
      layerDepth: sprite.layerDepth)
    inc vm.commandIndex
    return true

  of ecTemporaryAnimatedSprite:
    ## temporaryAnimatedSprite <texture> <rect x y w h> <interval> <length>
    ## <loops> <tile x y> <flicker> <flipped> <layerDepth> <alphaFade> <scale>
    ## <scaleChange> <rotation> <rotationChange> [options]
    ## (Event.cs:1180-1256). The port keeps the fields that affect drawing;
    ## flicker/rotation are recorded but not rendered (no rotation support).
    let args = command.args
    if args.len < 19:
      vm.errors.add "temporaryAnimatedSprite: too few arguments"
      inc vm.commandIndex
      return true
    var sprite = baseTempSprite()
    sprite.textureName = args[1].replace("\\", "/")
    sprite.sourceX = parseIntOr(args[2], 0)
    sprite.sourceY = parseIntOr(args[3], 0)
    sprite.sourceW = parseIntOr(args[4], 0)
    sprite.sourceH = parseIntOr(args[5], 0)
    sprite.intervalMs = max(1, parseIntOr(args[6], 100))
    sprite.length = max(1, parseIntOr(args[7], 1))
    sprite.totalLoops = parseIntOr(args[8], 0)
    sprite.x = parseIntOr(args[9], 0)
    sprite.y = parseIntOr(args[10], 0)
    sprite.flipped = boolArg(args, 12, false)
    sprite.layerDepth = float32(parseFloatOr(args[13], -1.0))
    sprite.alphaFade = float32(parseFloatOr(args[14], 0.0))
    sprite.scale = float32(max(1, parseIntOr(args[15], 1))) * 4.0'f32
    ## Vanilla's constructor takes 4*scale for pixel-art sheets
    ## (Event.cs:1194); the field already stores the final draw scale.
    if sprite.totalLoops > 0:
      sprite.remainingMs = sprite.length * sprite.intervalMs * sprite.totalLoops
    var i = 19
    while i < args.len:
      case args[i]
      of "motion":
        sprite.motionX = float32(parseFloatOr(argStr(args, i + 1), 0.0))
        sprite.motionY = float32(parseFloatOr(argStr(args, i + 2), 0.0))
        i += 3
      of "ping_pong":
        sprite.pingPong = true
        inc i
      of "hold_last_frame":
        inc i
      of "color":
        i += 2
      of "acceleration", "acceleration_change":
        i += 3
      else:
        inc i
    vm.tempSprites.add sprite
    vm.pushEffect EventEffect(
      kind: efTemporarySprite,
      x: sprite.x, y: sprite.y, text: sprite.textureName,
      durationMs: sprite.remainingMs, flipped: sprite.flipped,
      layerDepth: sprite.layerDepth)
    inc vm.commandIndex
    return true

  of ecRemoveTemporarySprites:
    vm.tempSprites = @[]
    vm.pushEffect EventEffect(kind: efRemoveTemporarySprites)
    inc vm.commandIndex
    return true

  of ecPlayerControl:
    let sequenceId = if command.args.len > 1: command.args[1] else: ""
    vm.playerControlSequence = sequenceId
    vm.playerControl = true
    vm.pushEffect EventEffect(kind: efPlayerControl, text: sequenceId)
    if sequenceId == "eggHunt":
      vm.festivalTimerMs = EggHuntDurationMs
      vm.festivalScore = 0
      inc vm.commandIndex           # setUpPlayerControlSequence, Event.cs:11614
      return true
    elif sequenceId == "iceFishing":
      # The command stays current while the timer runs, so only arm the timer
      # once; otherwise every tick would restart it and it could never expire.
      if vm.festivalTimerMs <= 0:
        vm.festivalTimerMs = IceFishingDurationMs
        vm.festivalScore = 0
      return false                  # timer runs, player is fishing
    vm.phase = epPlayerControl
    return false

  of ecHalt:
    for i in 0 ..< vm.actors.len:
      vm.actors[i].hasTarget = false
    inc vm.commandIndex
    return true

  of ecSetRunning:
    vm.pushEffect EventEffect(kind: efSetRunning,
                              text: if command.args.len > 1: command.args[1]
                                    else: "true")
    inc vm.commandIndex
    return true

  of ecShowFrame:
    ## showFrame [actor] <frame> [flip] (Event.cs:801-865): with one argument
    ## the frame applies to the farmer, which is how most scripts use it.
    var name = "farmer"
    var frame = 0
    if command.args.len == 2:
      frame = parseIntOr(command.args[1], 0)
    elif command.args.len >= 3:
      name = command.args[1]
      frame = parseIntOr(command.args[2], 0)
    let index = actorIndex(vm, name)
    if index >= 0:
      vm.actors[index].frame = frame
      vm.actors[index].animated = false
    else:
      vm.errors.add "showFrame: no actor named '" & name & "'"
    inc vm.commandIndex
    return true

  of ecAnimate:
    ## animate <actor> <flip> <loop> <frameDuration> <frames...> (Event.cs:900-943).
    if command.args.len >= 2:
      let index = actorIndex(vm, command.args[1])
      if index >= 0:
        vm.actors[index].animated = true
        if command.args.len > 5:
          vm.actors[index].frame = parseIntOr(command.args[5], vm.actors[index].frame)
      else:
        vm.errors.add "animate: no actor named '" & command.args[1] & "'"
    inc vm.commandIndex
    return true

  of ecStopAnimation:
    ## stopAnimation <actor> [endFrame] (Event.cs:945-1005): only the named
    ## actor stops; the old code stopped every actor in the scene.
    if command.args.len >= 2:
      let index = actorIndex(vm, command.args[1])
      if index >= 0:
        vm.actors[index].animated = false
        let endFrame = argInt(command.args, 2, -1)
        if endFrame > -1:
          vm.actors[index].frame = endFrame
      else:
        vm.errors.add "stopAnimation: no actor named '" & command.args[1] & "'"
    inc vm.commandIndex
    return true

  of ecEnd:
    ## EndBehaviors (Event.cs:4480-4742). The VM applies the actor-visible
    ## parts and records the behavior; the host performs the world changes
    ## (bed warp, day advance, invisibility, warp home). Every behavior exits
    ## the event, except `end dialogue` which shows the final line first.
    let parsed = parseEndBehavior(command)
    vm.endBehavior = ""
    if command.args.len > 1:
      vm.endBehavior = command.args[1]
    let rawArgs = remainderAfter(command.args, 1)
    if parsed.kind in {ebInvisible, ebInvisibleWarpOut} and parsed.npc.len > 0:
      let index = actorIndex(vm, parsed.npc)
      if index >= 0:
        vm.actors[index].visible = false
      else:
        vm.errors.add "end " & vm.endBehavior & ": no actor named '" &
          parsed.npc & "'"
      vm.pushEffect EventEffect(kind: efMakeInvisible, text: parsed.npc)
    case parsed.kind
    of ebPosition:
      ## end position <x> <y>: Event.endBehaviors stores
      ## player.positionBeforeEvent (Event.cs:4679-4690); the port moves the
      ## farmer there so the following location load lands on the tile.
      let farmerIndex = vm.findActor("farmer")
      if farmerIndex >= 0:
        setActorTile(vm.actors[farmerIndex], parsed.x, parsed.y)
      vm.pushEffect EventEffect(kind: efWarp, text: "farmer",
                                x: parsed.x, y: parsed.y)
    of ebDialogue, ebDialogueWarpOut:
      ## end dialogue <npc> <text>: the NPC queues the line and the event
      ## exits after it is dismissed (Event.cs:4578-4663). dialogueWarpOut
      ## also warps home once the line closes (pendingEndWarp, Event.cs:
      ## 4606-4620).
      if parsed.kind == ebDialogueWarpOut:
        vm.pendingEndWarp = true
      vm.pushEffect EventEffect(kind: efDialogue, text: parsed.dialogue)
      vm.dialogueUp = true
      vm.endAfterDialogue = true
      vm.phase = epWaitingDialogue
      return false
    else:
      discard
    if parsed.kind in {ebWarpOut, ebInvisibleWarpOut, ebDialogueWarpOut}:
      ## The host performs the real warp; the VM only reports it.
      vm.pushEffect EventEffect(kind: efWarpOut, text: "farmer")
    vm.pushEffect EventEffect(kind: efEnd, text: rawArgs)
    vm.phase = epAwaitingEnd
    if vm.isFestival:
      ## Event.exitEvent (Event.cs:4775-4781): festivals end at 22:00, except
      ## the Moonlight Jellies and Spirit's Eve which end at 24:00, then warp
      ## the player to the farmhouse entry on the Farm.
      vm.timeOfDayAfterFade = 2200
      if vm.festivalId == "summer28" or vm.festivalId == "fall27":
        vm.timeOfDayAfterFade = 2400
      vm.exitLocation = "Farm"
      vm.exitTileX = FarmHouseEntryX
      vm.exitTileY = FarmHouseEntryY
      vm.exitFreezeMs = FestivalExitFreezeMs
    return false

  of ecAddItem, ecRemoveItem:
    ## DefaultCommands.AddItem/RemoveItem: the host owns the inventory.
    vm.pushEffect EventEffect(
      kind: (if command.kind == ecAddItem: efAddItem else: efRemoveItem),
      text: (if command.args.len > 1: command.args[1] else: ""),
      durationMs: (if command.args.len > 2: parseIntOr(command.args[2], 1) else: 1))
    inc vm.commandIndex
    return true

  of ecMoney:
    ## DefaultCommands.Money: positive adds, negative removes.
    vm.pushEffect EventEffect(
      kind: efMoney,
      durationMs: (if command.args.len > 1: parseIntOr(command.args[1], 0) else: 0))
    inc vm.commandIndex
    return true

  of ecFriendship:
    ## DefaultCommands.Friendship <npc> <points>.
    vm.pushEffect EventEffect(
      kind: efFriendship,
      text: (if command.args.len > 1: command.args[1] else: ""),
      durationMs: (if command.args.len > 2: parseIntOr(command.args[2], 0) else: 0))
    inc vm.commandIndex
    return true

  of ecAddQuest, ecRemoveQuest:
    vm.pushEffect EventEffect(
      kind: efQuest,
      text: (if command.args.len > 1: command.args[1] else: ""),
      flipped: command.kind == ecRemoveQuest)
    inc vm.commandIndex
    return true

  of ecPositionOffset:
    ## DefaultCommands.PositionOffset (Event.cs:2913-2945) advances the command
    ## twice: the following command (in practice almost always a pause) is
    ## intentionally skipped. Reproduce the quirk so waits match vanilla.
    if command.args.len >= 4:
      let index = actorIndex(vm, command.args[1])
      if index >= 0:
        let dx = parseIntOr(command.args[2], 0)
        let dy = parseIntOr(command.args[3], 0)
        vm.actors[index].px += float32(dx)
        vm.actors[index].py += float32(dy)
        vm.pushEffect EventEffect(kind: efPositionOffset, text: command.args[1],
                                  x: dx, y: dy)
      else:
        vm.errors.add "positionOffset: no actor named '" & command.args[1] & "'"
    inc vm.commandIndex
    inc vm.commandIndex
    return true

  of ecMakeInvisible, ecMakeVisible:
    ## DefaultCommands.MakeInvisible/MakeVisible <x> <y> <width> <height>:
    ## toggles actors whose tile falls in the rectangle.
    let x = argInt(command.args, 1, 0)
    let y = argInt(command.args, 2, 0)
    let w = argInt(command.args, 3, 1)
    let h = argInt(command.args, 4, 1)
    for i in 0 ..< vm.actors.len:
      let ax = vm.actors[i].actorTileX
      let ay = vm.actors[i].actorTileY
      if ax >= x and ax < x + w and ay >= y and ay < y + h:
        vm.actors[i].visible = command.kind == ecMakeVisible
    vm.pushEffect EventEffect(
      kind: (if command.kind == ecMakeInvisible: efMakeInvisible else: efMakeVisible),
      x: x, y: y, flipped: w > 0, durationMs: h)
    inc vm.commandIndex
    return true

  of ecEmote:
    ## DefaultCommands.Emote (Event.cs:326-356): the emote runs for about a
    ## second (Character.updateEmote: 4 frames in + 4 at 250 ms + fade) and
    ## advances the command when it ends, unless nextCommandImmediate is set.
    let name = if command.args.len > 1: command.args[1] else: ""
    let emoteId = argInt(command.args, 2, 0)
    let immediate = boolArg(command.args, 3, false)
    let index = actorIndex(vm, name)
    if index < 0:
      vm.errors.add "emote: no actor named '" & name & "'"
      inc vm.commandIndex
      return true
    vm.pushEffect EventEffect(kind: efEmote, text: name, durationMs: emoteId)
    vm.emoteActor = vm.actors[index].name
    vm.emoteId = emoteId
    vm.emoteMs = EmoteDurationMs
    if immediate:
      inc vm.commandIndex
      return true
    vm.waitMs = EmoteDurationMs
    vm.phase = epWaitingPause
    return false

  of ecDoAction:
    ## DefaultCommands.DoAction <x> <y>: touches the map action under the tile.
    vm.pushEffect EventEffect(kind: efDoAction,
                              x: argInt(command.args, 1, 0),
                              y: argInt(command.args, 2, 0))
    inc vm.commandIndex
    return true

  of ecSkip:
    ## A real skip would jump to the next marker. Advancing keeps the script
    ## linear and is safe because nothing here waits for input.
    vm.pushEffect EventEffect(kind: efSkip, text: command.args[0])
    inc vm.commandIndex
    return true

  of ecSkippable:
    vm.skipped = false
    inc vm.commandIndex
    return true

  of ecUnskippable:
    vm.skipped = true
    inc vm.commandIndex
    return true

  of ecFork, ecSwitchEvent:
    ## Fork/SwitchEvent replace the whole command list with another script
    ## (Event.cs:1796-1904). The VM cannot read Data/Events or festival data,
    ## so it asks the host for the script and waits: the host calls
    ## supplyScript (found) or declineScriptRequest (missing/invalid).
    if command.kind == ecSwitchEvent:
      let key = if command.args.len > 1: command.args[1] else: ""
      vm.pushEffect EventEffect(kind: efScriptRequest, text: key, flipped: true)
      vm.phase = epWaitingScript
      return false
    ## fork <requiredId> [newKey] or fork <newKey> gated on
    ## specialEventVariable1 (Event.cs:1798-1830).
    if command.args.len <= 2:
      if not vm.specialEventVariable1:
        inc vm.commandIndex
        return true
      let key = if command.args.len > 1: command.args[1] else: ""
      vm.pushEffect EventEffect(kind: efScriptRequest, text: key)
      vm.phase = epWaitingScript
      return false
    let required = command.args[1]
    let newKey = command.args[2]
    ## Fork with a required id only branches when that id was seen as mail or
    ## as an answered question; otherwise vanilla just advances
    ## (Event.cs:1811-1830). playerFlagsKnown guards against skipping on an
    ## incomplete flag set: the host seeds it from the save.
    if required.len > 0 and vm.playerFlagsKnown and
       required notin vm.mailReceived and required notin vm.questionsAnswered:
      inc vm.commandIndex
      return true
    vm.pushEffect EventEffect(kind: efScriptRequest, text: newKey,
                              choices: (if required.len > 0: @[required] else: @[]))
    vm.phase = epWaitingScript
    return false

  of ecChangeLocation:
    ## DefaultCommands.ChangeLocation (Event.cs:998-1011): swap the location,
    ## then advance from the callback. The host performs the swap and confirms.
    if command.args.len < 2:
      inc vm.commandIndex
      return true
    vm.pushEffect EventEffect(kind: efChangeLocation, text: command.args[1])
    vm.phase = epWaitingLocation
    return false

  of ecAddMailReceived:
    ## DefaultCommands.AddMailReceived (Event.cs:2494-2504): toggles a mail
    ## flag; the optional bool defaults to true.
    if command.args.len > 1:
      let add = boolArg(command.args, 2, true)
      if add:
        if command.args[1] notin vm.mailReceived:
          vm.mailReceived.add command.args[1]
      else:
        var at = -1
        for i, mail in vm.mailReceived:
          if mail == command.args[1]:
            at = i
            break
        if at >= 0:
          vm.mailReceived[at] = vm.mailReceived[^1]
          vm.mailReceived.setLen(vm.mailReceived.len - 1)
      vm.pushEffect EventEffect(kind: efMailReceived, text: command.args[1],
                                flipped: not add)
    inc vm.commandIndex
    return true

  of ecMail, ecAddMail, ecHostMail, ecMailToday:
    ## Mail/AddMail (Data/Events mail flag), HostMail (host farmer only) and
    ## MailToday (delivered today) all end up as one host-side mail effect.
    let id = if command.args.len > 1: command.args[1] else: ""
    let kind =
      case command.kind
      of ecHostMail: efHostMail
      of ecMailToday: efMailToday
      else: efMail
    vm.pushEffect EventEffect(kind: kind, text: id)
    inc vm.commandIndex
    return true

  of ecStopSound:
    vm.pushEffect EventEffect(kind: efStopSound,
                              text: (if command.args.len > 1: command.args[1] else: ""),
                              flipped: boolArg(command.args, 2, true))
    inc vm.commandIndex
    return true

  of ecAction:
    vm.pushEffect EventEffect(kind: efAction, text: remainderAfter(command.args, 1))
    inc vm.commandIndex
    return true

  of ecTextAboveHead:
    ## textAboveHead <actor> <text> (Event.cs:782-798): NPC.showTextAboveHead
    ## uses its 3000 ms default and only draws while the actor is visible.
    let name = argStr(command.args, 1)
    let index = actorIndex(vm, name)
    if index < 0:
      vm.errors.add "textAboveHead: no actor named '" & name & "'"
      inc vm.commandIndex
      return true
    vm.textAboveHeadActor = vm.actors[index].name
    vm.textAboveHeadText = argStr(command.args, 2)
    vm.textAboveHeadMs = TextAboveHeadDurationMs
    vm.pushEffect EventEffect(
      kind: efTextAboveHead, text: vm.actors[index].name,
      choices: @[vm.textAboveHeadText])
    inc vm.commandIndex
    return true

  of ecItemAboveHead:
    vm.pushEffect EventEffect(
      kind: efItemAboveHead,
      text: (if command.args.len > 1: command.args[1] else: ""),
      durationMs: argInt(command.args, 2, 0))
    inc vm.commandIndex
    return true

  of ecAddCookingRecipe:
    vm.pushEffect EventEffect(kind: efAddCookingRecipe,
                              text: (if command.args.len > 1: command.args[1] else: ""))
    inc vm.commandIndex
    return true

  of ecAddCraftingRecipe:
    vm.pushEffect EventEffect(kind: efAddCraftingRecipe,
                              text: (if command.args.len > 1: command.args[1] else: ""))
    inc vm.commandIndex
    return true

  of ecJump:
    ## Jump starts the hop and advances immediately (Event.cs:3089-3121); the
    ## animation plays while the following commands run.
    let name = if command.args.len > 1: command.args[1] else: ""
    let index = actorIndex(vm, name)
    if index < 0:
      vm.errors.add "jump: no actor named '" & name & "'"
    else:
      vm.pushEffect EventEffect(kind: efJump, text: name)
      vm.jumpActor = vm.actors[index].name
      vm.jumpMs = JumpDurationMs
    inc vm.commandIndex
    return true

  of ecScreenFlash:
    vm.pushEffect EventEffect(kind: efScreenFlash)
    inc vm.commandIndex
    return true

  of ecShake:
    ## shake <actor> <duration> (Event.cs:1163-1188): NPC.shake runs for the
    ## given milliseconds; a missing actor is logged and skipped.
    let name = argStr(command.args, 1)
    let index = actorIndex(vm, name)
    if index < 0:
      vm.errors.add "shake: no actor named '" & name & "'"
      inc vm.commandIndex
      return true
    vm.shakeActor = vm.actors[index].name
    vm.shakeMs = max(0, argInt(command.args, 2, 0))
    vm.pushEffect EventEffect(kind: efShake, text: vm.shakeActor,
                              durationMs: vm.shakeMs)
    inc vm.commandIndex
    return true

  of ecAmbientLight:
    vm.pushEffect EventEffect(kind: efAmbientLight,
                              text: (if command.args.len > 1: command.args[1] else: ""))
    inc vm.commandIndex
    return true

  of ecBgColor:
    vm.pushEffect EventEffect(kind: efBgColor,
                              text: (if command.args.len > 1: command.args[1] else: ""))
    inc vm.commandIndex
    return true

  of ecGlow, ecStopGlowing:
    vm.pushEffect EventEffect(
      kind: (if command.kind == ecGlow: efGlow else: efStopGlowing),
      text: (if command.args.len > 1: command.args[1] else: ""),
      durationMs: argInt(command.args,
                         (if command.kind == ecGlow: 2 else: 1), 0))
    inc vm.commandIndex
    return true

  of ecAddObject, ecRemoveObject:
    vm.pushEffect EventEffect(
      kind: (if command.kind == ecAddObject: efAddObject else: efRemoveObject),
      x: argInt(command.args, 1, 0), y: argInt(command.args, 2, 0),
      text: (if command.kind == ecAddObject and command.args.len > 3:
               command.args[3] else: ""))
    inc vm.commandIndex
    return true

  of ecAddProp, ecAddBigProp, ecAddFloorProp:
    vm.pushEffect EventEffect(
      kind: efAddProp,
      text: (if command.args.len > 1: command.args[1] else: ""),
      x: argInt(command.args, 2, 0), y: argInt(command.args, 3, 0),
      flipped: command.kind == ecAddFloorProp)
    inc vm.commandIndex
    return true

  of ecRemoveTile:
    vm.pushEffect EventEffect(kind: efRemoveTile,
                              x: argInt(command.args, 1, 0),
                              y: argInt(command.args, 2, 0))
    inc vm.commandIndex
    return true

  of ecChangeMapTile:
    vm.pushEffect EventEffect(
      kind: efChangeMapTile,
      text: (if command.args.len > 1: command.args[1] else: ""),
      x: argInt(command.args, 2, 0), y: argInt(command.args, 3, 0),
      durationMs: argInt(command.args, 4, -1))
    inc vm.commandIndex
    return true

  of ecChangeSprite, ecChangePortrait, ecChangeName:
    let name = if command.args.len > 1: command.args[1] else: ""
    let value = if command.args.len > 2: command.args[2] else: ""
    let index = actorIndex(vm, name)
    if index >= 0:
      case command.kind
      of ecChangeSprite: vm.actors[index].sprite = value
      of ecChangePortrait:
        vm.actors[index].portrait = value
        ## The suffix is what DialogueBox resolves as
        ## Portraits\<name>_<suffix> (host/dialogue.gDialoguePortraitOverride).
        vm.portraitOverride = value
        vm.portraitOverrideActor = name
      else: vm.actors[index].displayName = value
    vm.pushEffect EventEffect(
      kind: (case command.kind
             of ecChangeSprite: efChangeSprite
             of ecChangePortrait: efChangePortrait
             else: efChangeName),
      text: name, choices: @[value])
    inc vm.commandIndex
    return true

  of ecAddTemporaryActor:
    ## addTemporaryActor <name> <sprite> <x> <y> <w> <h> [facing] [breather]
    ## (Event.cs:2828-2883): a prop actor the script can then move.
    if command.args.len >= 7:
      let name = command.args[1]
      let index = vm.ensureActor(name, akProp)
      setActorTile(vm.actors[index], argInt(command.args, 3, 0),
                   argInt(command.args, 4, 0))
      vm.actors[index].sprite = command.args[2]
      vm.actors[index].sourceRectW = argInt(command.args, 5, 16)
      vm.actors[index].sourceRectH = argInt(command.args, 6, 32)
      vm.actors[index].facing = argInt(command.args, 7, 2)
      vm.pushEffect EventEffect(kind: efAddProp, text: name,
                                x: vm.actors[index].actorTileX,
                                y: vm.actors[index].actorTileY)
    inc vm.commandIndex
    return true

  of ecExtendSourceRect:
    let index = actorIndex(vm, if command.args.len > 1: command.args[1] else: "")
    if index >= 0:
      vm.actors[index].sourceRectW = argInt(command.args, 2, 0)
      vm.actors[index].sourceRectH = argInt(command.args, 3, 0)
      vm.pushEffect EventEffect(kind: efExtendSourceRect, text: vm.actors[index].name,
                                x: vm.actors[index].sourceRectW,
                                y: vm.actors[index].sourceRectH)
    inc vm.commandIndex
    return true

  of ecDrawOffset:
    let index = actorIndex(vm, if command.args.len > 1: command.args[1] else: "")
    if index >= 0:
      vm.actors[index].drawOffsetX = argInt(command.args, 2, 0)
      vm.actors[index].drawOffsetY = argInt(command.args, 3, 0)
      vm.pushEffect EventEffect(kind: efDrawOffset, text: vm.actors[index].name,
                                x: vm.actors[index].drawOffsetX,
                                y: vm.actors[index].drawOffsetY)
    inc vm.commandIndex
    return true

  of ecHideShadow:
    let index = actorIndex(vm, if command.args.len > 1: command.args[1] else: "")
    if index >= 0:
      vm.actors[index].shadowHidden = boolArg(command.args, 2, true)
      vm.pushEffect EventEffect(kind: efHideShadow, text: vm.actors[index].name,
                                flipped: vm.actors[index].shadowHidden)
    inc vm.commandIndex
    return true

  of ecAnimateHeight:
    let index = actorIndex(vm, if command.args.len > 1: command.args[1] else: "")
    if index >= 0:
      vm.actors[index].height = float32(argInt(command.args, 2, 0))
      vm.pushEffect EventEffect(kind: efAnimateHeight, text: vm.actors[index].name,
                                durationMs: int(vm.actors[index].height))
    inc vm.commandIndex
    return true

  of ecFarmerEat:
    vm.pushEffect EventEffect(kind: efFarmerEat,
                              text: (if command.args.len > 1: command.args[1] else: ""))
    inc vm.commandIndex
    return true

  of ecStopRunning:
    vm.pushEffect EventEffect(kind: efStopRunning)
    inc vm.commandIndex
    return true

  of ecEyes:
    vm.pushEffect EventEffect(
      kind: efEyes,
      text: (if command.args.len > 1: command.args[1] else: ""),
      durationMs: argInt(command.args, 2, 0))
    inc vm.commandIndex
    return true

  of ecShowKissFrame:
    vm.pushEffect EventEffect(kind: efShowKissFrame,
                              text: (if command.args.len > 1: command.args[1] else: ""))
    inc vm.commandIndex
    return true

  of ecPlayFramesAhead:
    vm.pushEffect EventEffect(kind: efPlayFramesAhead,
                              text: (if command.args.len > 1: command.args[1] else: ""),
                              durationMs: argInt(command.args, 2, 0))
    inc vm.commandIndex
    return true

  of ecWaitForAllStationary:
    for actor in vm.actors:
      if actor.hasTarget:
        vm.phase = epWaitingStationary
        return false
    inc vm.commandIndex
    return true

  of ecProceedPosition:
    ## Snap every walking actor to its target tile immediately.
    for i in 0 ..< vm.actors.len:
      if vm.actors[i].hasTarget:
        setActorTile(vm.actors[i], vm.actors[i].targetX, vm.actors[i].targetY)
    inc vm.commandIndex
    return true

  of ecAdvancedMove:
    ## advancedMove <actor> <loop> <x y> [<x y> ...] (Event.cs:13300-13335):
    ## absolute waypoints walked in order, optionally looping.
    if command.args.len >= 5:
      vm.advancedActor = command.args[1]
      vm.advancedLoop = boolArg(command.args, 2, false)
      vm.advancedWaypoints = @[]
      vm.advancedIndex = 0
      var i = 3
      while i + 1 < command.args.len:
        vm.advancedWaypoints.add (x: parseIntOr(command.args[i], 0),
                                  y: parseIntOr(command.args[i + 1], 0))
        i += 2
      if vm.startNextAdvancedMove():
        vm.phase = epWaitingMove
        return false
    inc vm.commandIndex
    return true

  of ecStopAdvancedMoves:
    vm.advancedActor = ""
    vm.advancedWaypoints = @[]
    for i in 0 ..< vm.actors.len:
      vm.actors[i].hasTarget = false
    inc vm.commandIndex
    return true

  of ecBeginSimultaneousCommand:
    vm.simultaneous = true
    vm.pushEffect EventEffect(kind: efBeginSimultaneous)
    inc vm.commandIndex
    return true

  of ecEndSimultaneousCommand:
    vm.simultaneous = false
    vm.pushEffect EventEffect(kind: efEndSimultaneous)
    inc vm.commandIndex
    return true

  of ecResetVariable:
    vm.pushEffect EventEffect(kind: efResetVariable,
                              text: (if command.args.len > 1: command.args[1] else: ""))
    inc vm.commandIndex
    return true

  of ecAddWorldState:
    if command.args.len > 1:
      vm.worldStates.add command.args[1]
      vm.pushEffect EventEffect(kind: efWorldState, text: command.args[1])
    inc vm.commandIndex
    return true

  of ecEventSeen:
    ## Event.DefaultCommands.EventSeen (Event.cs:3684-3689): toggles the id in
    ## eventsSeen and clears markEventSeen when it names this event, so
    ## exitEvent does not add it back.
    let target = if command.args.len > 1: command.args[1] else: ""
    let seen = if command.args.len > 2: command.args[2].toLowerAscii != "false"
               else: true
    vm.pushEffect EventEffect(kind: efEventSeen, text: target,
                              flipped: not seen)
    if target.len > 0 and target == vm.eventId:
      vm.markEventSeen = false
    inc vm.commandIndex
    return true

  of ecQuestionAnswered:
    ## QuestionAnswered (Event.cs:3694-3706): toggles
    ## Game1.player.dialogueQuestionsAnswered, which fork then consults.
    let id = if command.args.len > 1: command.args[1] else: ""
    let seen = boolArg(command.args, 2, true)
    if id.len > 0:
      var at = -1
      for i, existing in vm.questionsAnswered:
        if existing == id:
          at = i
          break
      if seen:
        if at < 0:
          vm.questionsAnswered.add id
      elif at >= 0:
        # Order is irrelevant to fork membership; swap-remove avoids pulling
        # std/sequtils into the sim module just for delete.
        vm.questionsAnswered[at] = vm.questionsAnswered[^1]
        vm.questionsAnswered.setLen(vm.questionsAnswered.len - 1)
    vm.pushEffect EventEffect(kind: efQuestionAnswered, text: id,
                              flipped: not seen)
    inc vm.commandIndex
    return true

  of ecGainSkill:
    vm.pushEffect EventEffect(kind: efGainSkill,
                              text: (if command.args.len > 1: command.args[1] else: ""),
                              durationMs: argInt(command.args, 2, 1))
    inc vm.commandIndex
    return true

  of ecDump:
    vm.pushEffect EventEffect(kind: efDump, text: remainderAfter(command.args, 1))
    inc vm.commandIndex
    return true

  of ecBroadcastEvent:
    vm.pushEffect EventEffect(kind: efBroadcastEvent,
                              text: (if command.args.len > 1: command.args[1] else: ""))
    inc vm.commandIndex
    return true

  of ecAddConversationTopic:
    if command.args.len > 1:
      vm.conversationTopics.add command.args[1]
      vm.pushEffect EventEffect(kind: efAddConversationTopic, text: command.args[1])
    inc vm.commandIndex
    return true

  of ecAddSpecialOrder, ecRemoveSpecialOrder:
    vm.pushEffect EventEffect(
      kind: efSpecialOrder,
      text: (if command.args.len > 1: command.args[1] else: ""),
      flipped: command.kind == ecRemoveSpecialOrder)
    inc vm.commandIndex
    return true

  of ecAwardFestivalPrize:
    vm.pushEffect EventEffect(kind: efAwardFestivalPrize, text: remainderAfter(command.args, 1))
    inc vm.commandIndex
    return true

  of ecCutscene:
    ## Event.DefaultCommands.Cutscene (Event.cs:1949-2010): known ids start a
    ## custom script or minigame and keep the command current until it reports
    ## done; everything else is only announced to the host.
    let id = remainderAfter(command.args, 1)
    case id.toLowerAscii
    of "marucomet":
      vm.maruComet = initMaruComet()
      vm.customName = "marucomet"
      vm.phase = epWaitingCustom
      return false
    of "greentea":
      vm.greenTea = initGreenTea(vm.customRng)
      vm.customName = "greentea"
      vm.phase = epWaitingCustom
      return false
    else:
      vm.pushEffect EventEffect(kind: efCutscene, text: id)
      inc vm.commandIndex
      return true

  of ecCave:
    vm.pushEffect EventEffect(kind: efCave, text: remainderAfter(command.args, 1))
    inc vm.commandIndex
    return true

  of ecUpdateMinigame:
    vm.pushEffect EventEffect(kind: efUpdateMinigame, text: remainderAfter(command.args, 1))
    inc vm.commandIndex
    return true

  of ecStartJittering:
    vm.pushEffect EventEffect(kind: efStartJittering)
    inc vm.commandIndex
    return true

  of ecStopJittering:
    vm.pushEffect EventEffect(kind: efStopJittering)
    inc vm.commandIndex
    return true

  of ecAddLantern:
    vm.pushEffect EventEffect(kind: efAddLantern, text: remainderAfter(command.args, 1))
    inc vm.commandIndex
    return true

  of ecRustyKey:
    vm.pushEffect EventEffect(kind: efRustyKey)
    inc vm.commandIndex
    return true

  of ecSwimming, ecStopSwimming:
    vm.pushEffect EventEffect(kind: (if command.kind == ecSwimming:
                                       efSwimming else: efStopSwimming))
    inc vm.commandIndex
    return true

  of ecSpecificTemporarySprite:
    ## specificTemporarySprite <spriteId> ... (Event.cs:1289-1296): the id is
    ## resolved by Event.addSpecificTemporarySprite into one or more sprites.
    ## Known ids become drawable records; unknown ids stay as one raw record
    ## held until removeTemporarySprites or the event ends.
    let spriteId = argStr(command.args, 1)
    if spriteId == "removeSprite":
      ## Event.cs:9838-9850: removeTemporarySpritesWithID(args[2]).
      let target = argInt(command.args, 2, -1)
      var kept: seq[EventTempSprite] = @[]
      for sprite in vm.tempSprites:
        if sprite.id != target:
          kept.add sprite
      vm.tempSprites = kept
      inc vm.commandIndex
      return true
    if spriteId == "curtainOpen" or spriteId == "curtainClose":
      ## Event.cs:7737-7742 / :9890-9895: retarget the springOnion sprite
      ## (id 999) and play "shwip"; it is an edit, not a new sprite.
      let targetX = if spriteId == "curtainOpen": 672 else: 644
      for sprite in vm.tempSprites.mitems:
        if sprite.id == 999:
          sprite.sourceX = targetX
      vm.pushEffect EventEffect(kind: efSound, text: "shwip")
      inc vm.commandIndex
      return true
    let resolved = specificTempSprites(spriteId, command.args,
                                       vm.customRng, vm.eventId)
    for sprite in resolved:
      vm.tempSprites.add sprite
    vm.pushEffect EventEffect(kind: efSpecificTemporarySprite,
                              text: remainderAfter(command.args, 1))
    inc vm.commandIndex
    return true

  of ecTutorialMenu, ecAnimalNaming, ecCatQuestion, ecElliottBookTalk,
     ecRequestMovieEnd, ecRestoreStashedItem, ecAttachCharacterToTempSprite,
     ecWaitForTempSprite, ecTossConcession,
     ecPlayPetSound, ecMineDeath, ecHospitalDeath, ecShowItemsLost:
    let kind =
      case command.kind
      of ecTutorialMenu: efTutorialMenu
      of ecAnimalNaming: efAnimalNaming
      of ecCatQuestion: efCatQuestion
      of ecElliottBookTalk: efElliottBookTalk
      of ecRequestMovieEnd: efRequestMovieEnd
      of ecRestoreStashedItem: efRestoreStashedItem
      of ecAttachCharacterToTempSprite: efAttachCharacterToTempSprite
      of ecWaitForTempSprite: efWaitForTempSprite
      of ecTossConcession: efTossConcession
      of ecPlayPetSound: efPlayPetSound
      of ecMineDeath: efMineDeath
      of ecHospitalDeath: efHospitalDeath
      else: efShowItemsLost
    vm.pushEffect EventEffect(kind: kind, text: remainderAfter(command.args, 1))
    inc vm.commandIndex
    return true

  of ecSetSkipActions, ecLocationSpecificCommand, ecIgnoreCollisions:
    ## Bookkeeping / location hooks with no host consumer yet. Advancing keeps
    ## the script linear; the raw text stays in the effect log for debugging.
    vm.pushEffect EventEffect(kind: efDump, text: remainderAfter(command.args, 1))
    inc vm.commandIndex
    return true

  of ecOther:
    ## Unknown names go through LogCommandErrorAndSkip (Event.cs:4240-4248).
    inc vm.commandIndex
    return true

  else:
    inc vm.commandIndex
    return true

# --- main loop ---------------------------------------------------------------

proc ageOverlay(vm: var EventVm, dtMs: int) =
  ## Character/GameLocation update of the presentation-only state: text above
  ## head and emotes count down, shake decays, temporary sprites expire.
  if vm.textAboveHeadMs > 0:
    vm.textAboveHeadMs -= dtMs
    if vm.textAboveHeadMs <= 0:
      vm.textAboveHeadMs = 0
      vm.textAboveHeadActor = ""
      vm.textAboveHeadText = ""
  if vm.emoteMs > 0:
    vm.emoteMs -= dtMs
    if vm.emoteMs <= 0:
      vm.emoteMs = 0
      vm.emoteActor = ""
      vm.emoteId = 0
  if vm.shakeMs > 0:
    vm.shakeMs -= dtMs
    if vm.shakeMs <= 0:
      vm.shakeMs = 0
      vm.shakeActor = ""
  if vm.jumpMs > 0:
    vm.jumpMs -= dtMs
    if vm.jumpMs <= 0:
      vm.jumpMs = 0
      vm.jumpActor = ""
  var kept: seq[EventTempSprite] = @[]
  for i in 0 ..< vm.tempSprites.len:
    var sprite = vm.tempSprites[i]
    if sprite.remainingMs > 0:
      sprite.remainingMs -= dtMs
      if sprite.remainingMs <= 0:
        continue
    if not advanceTempSprite(sprite, dtMs):
      continue
    kept.add sprite
  vm.tempSprites = kept

proc stepEvent*(vm: var EventVm, dtMs = 16): seq[EventEffect] =
  ## One fixed-step update. Returns only the effects produced in this call.
  vm.effects = @[]
  if vm.pendingEndWarp:
    ## `end dialogueWarpOut` after its line closed (Event.cs:4606-4620).
    vm.pendingEndWarp = false
    vm.pushEffect EventEffect(kind: efWarpOut, text: "farmer")
  if vm.phase == epDone:
    return @[]
  vm.ageOverlay(dtMs)

  # viewport move is applied every tick before command dispatch
  # (Event.cs:5136-5200).
  if vm.viewportDurationMs > 0:
    vm.viewportX += vm.viewportSpeedX * dtMs div 16
    vm.viewportY += vm.viewportSpeedY * dtMs div 16
    vm.viewportDurationMs -= dtMs
    if vm.viewportDurationMs < 0:
      vm.viewportDurationMs = 0

  # festivalUpdate runs before the next command while the festival is active
  # (Event.cs:5148-5153, 11100-11216).
  if vm.isFestival and vm.festivalTimerMs > 0:
    vm.festivalTimerMs -= dtMs
    if vm.festivalScore > 9999:
      vm.festivalScore = 9999
    if vm.festivalTimerMs <= 0:
      vm.festivalTimerMs = 0
      let sequenceId = vm.playerControlSequence
      vm.playerControl = false
      vm.playerControlSequence = ""
      if sequenceId == "eggHunt" or sequenceId == "iceFishing":
        vm.pushEffect EventEffect(
          kind: efFestivalSequenceEnd,
          text: (if sequenceId == "eggHunt": "afterEggHunt" else: "afterIceFishing"))
        ## The vanilla code replaces eventCommands with the after* script and
        ## resets currentCommand; advancing here leaves the playerControl
        ## command behind so it cannot restart the timer.
        inc vm.commandIndex

  var guard = 0
  while guard < 10000:
    inc guard
    case vm.phase
    of epWaitingMove:
      if vm.stepActors(dtMs):
        if vm.startNextAdvancedMove():
          vm.phase = epWaitingMove
          break
        elif vm.continueAfterMove:
          vm.continueAfterMove = false
        else:
          inc vm.commandIndex
        vm.phase = epRunning
      else:
        break
    of epWaitingStationary:
      var moving = false
      for actor in vm.actors:
        if actor.hasTarget:
          moving = true
          break
      if moving:
        discard vm.stepActors(dtMs)
        break
      inc vm.commandIndex
      vm.phase = epRunning
    of epWaitingFade:
      if vm.advanceFade(dtMs):
        inc vm.commandIndex
        vm.phase = epRunning
      else:
        break
    of epWaitingPause:
      vm.waitMs -= dtMs
      if vm.waitMs <= 0:
        inc vm.commandIndex
        vm.phase = epRunning
      else:
        break
    of epWaitingSpeak:
      vm.speakWaitMs -= dtMs
      if vm.speakWaitMs <= 0:
        if vm.pendingDialogue.isSome:
          vm.pushEffect(vm.pendingDialogue.get)
          vm.pendingDialogue = none(EventEffect)
        vm.dialogueUp = true
        vm.phase = epWaitingDialogue
      break
    of epWaitingScript, epWaitingLocation:
      break
    of epWaitingCustom:
      ## Drive the `cutscene` custom script. MaruComet ends after its 35 s
      ## show (:151-163); GreenTea ends when its closing phase counts down
      ## (:457-462). Either way the command then advances, like
      ## Event.currentCustomEventScript.update returning true (Event.cs:1968).
      var finished = false
      if vm.customName == "marucomet":
        finished = stepMaruComet(vm.maruComet, dtMs, vm.customRng).finished
      elif vm.customName == "greentea":
        let scriptOut = stepGreenTea(vm.greenTea, dtMs, vm.customRng)
        for sound in scriptOut.sounds:
          vm.pushEffect EventEffect(kind: efSound, text: sound)
        finished = scriptOut.finished
      else:
        finished = true
      if finished:
        vm.customName = ""
        inc vm.commandIndex
        vm.phase = epRunning
      else:
        break
    of epWaitingDialogue, epWaitingQuestion, epPlayerControl, epAwaitingEnd,
       epDone:
      break
    of epRunning:
      if vm.commandIndex >= vm.commands.len:
        ## A festival minigame keeps the event alive after its script runs
        ## out: festivalUpdate swaps in afterEggHunt/afterIceFishing when the
        ## timer expires (Event.cs:11100-11216).
        if vm.isFestival and vm.festivalTimerMs > 0:
          break
        vm.phase = epDone
        break
      let command = vm.commands[vm.commandIndex]
      if command.args.len > 0 and command.args[0].startsWith("--"):
        inc vm.commandIndex       # comment command (Event.cs:5308-5312)
        continue
      if not vm.executeCommand(command):
        ## Inside beginSimultaneousCommand/endSimultaneousCommand vanilla runs
        ## every command in one tick (Event.cs:199-214). Movement and pauses
        ## started there do not block the next command.
        if vm.simultaneous and vm.phase in {epWaitingMove, epWaitingPause,
                                            epWaitingFade}:
          if vm.phase == epWaitingMove:
            vm.continueAfterMove = true
          inc vm.commandIndex
          vm.phase = epRunning
          continue
        break
  result = vm.effects
  vm.effects = @[]

proc closeDialogue*(vm: var EventVm) =
  ## The host closes the dialogue box; Game1 advances the event command at
  ## that point (Game1.cs:11271-11278).
  if vm.phase == epWaitingDialogue:
    vm.dialogueUp = false
    inc vm.commandIndex
    if vm.endAfterDialogue:
      ## `end dialogue`: the final line was dismissed, now exit.
      vm.endAfterDialogue = false
      vm.phase = epAwaitingEnd
    else:
      vm.phase = epRunning

proc answerQuestion*(vm: var EventVm, choice: int) =
  ## Event.answerDialogue (Event.cs:12810-12830) plus the dialogue close that
  ## advances the command. "forkN" questions toggle specialEventVariable1, and
  ## quickQuestion splices the chosen answer's logic commands (separated by
  ## '\' instead of '/') right after the question.
  if vm.phase != epWaitingQuestion:
    return
  if vm.dialoguePending:
    ## A speak/message $q/$r/$y: show the chosen branch as a message, then let
    ## the normal dialogue flow close it.
    let branch = if choice >= 0 and choice < vm.dialogueBranches.len:
                   vm.dialogueBranches[choice]
                 else: ""
    vm.dialoguePending = false
    vm.dialogueBranches = @[]
    vm.questionUp = false
    if branch.len > 0:
      vm.commands.insert(EventCommand(kind: ecMessage, raw: "message " & branch,
                                      args: @["message", branch]),
                         vm.commandIndex + 1)
    inc vm.commandIndex
    vm.phase = epRunning
    return
  let index = vm.commandIndex
  if index < vm.commands.len:
    let command = vm.commands[index]
    if command.kind == ecQuickQuestion:
      let rawStart = command.raw.find(' ')
      let payload = if rawStart >= 0: command.raw[rawStart + 1 .. ^1] else: ""
      let groups = payload.split("(break)")
      if groups.len > 1 + choice:
        var inserted: seq[EventCommand] = @[]
        for piece in groups[1 + choice].split('\\'):
          let text = piece.strip
          if text.len > 0:
            inserted.add parseEventCommand(text)
        if inserted.len > 0:
          var merged: seq[EventCommand] = @[]
          for i in 0 .. index:
            merged.add vm.commands[i]
          for cmd in inserted:
            merged.add cmd
          for i in index + 1 ..< vm.commands.len:
            merged.add vm.commands[i]
          vm.commands = merged
    elif command.kind == ecQuestion and command.args.len > 1 and
         command.args[1].startsWith("fork"):
      let forkNumber = parseIntOr(command.args[1][4 .. ^1], -1)
      if choice == forkNumber:
        vm.specialEventVariable1 = not vm.specialEventVariable1
  vm.questionUp = false
  inc vm.commandIndex
  vm.phase = epRunning

proc supplyScript*(vm: var EventVm, rawScript: string) =
  ## Host answer to a fork/switchEvent request: ReplaceAllCommands parses the
  ## new script and restarts at index 0 (Event.cs:5336-5341). Header entries
  ## re-run as harmless unknown commands, exactly like vanilla.
  let parts = splitQuoteAware(rawScript)
  vm.commands = @[]
  for part in parts:
    vm.commands.add parseEventCommand(part)
  vm.commandIndex = 0
  vm.phase = epRunning

proc declineScriptRequest*(vm: var EventVm, error = "") =
  ## The host could not resolve the requested script: log and skip the command
  ## (LogCommandErrorAndSkip, Event.cs:4240-4248).
  if error.len > 0:
    vm.errors.add error
  inc vm.commandIndex
  vm.phase = epRunning

proc confirmLocationChange*(vm: var EventVm) =
  ## The host finished the location swap; ChangeLocation's callback advances
  ## the command (Event.cs:1004-1009).
  if vm.phase == epWaitingLocation:
    inc vm.commandIndex
    vm.phase = epRunning

proc requestScriptPending*(vm: EventVm): bool =
  vm.phase == epWaitingScript

proc endPlayerControl*(vm: var EventVm, advance = true) =
  ## EndPlayerControlSequence (Event.cs:11451-11458).
  if vm.phase == epPlayerControl or vm.playerControl:
    vm.playerControl = false
    vm.playerControlSequence = ""
    if advance:
      inc vm.commandIndex
    vm.phase = epRunning

proc finishEvent*(vm: var EventVm) =
  ## The host performed the exit warp and fade; the event is over.
  vm.phase = epDone
  vm.playerControl = false
  vm.dialogueUp = false
  vm.questionUp = false

proc isDone*(vm: EventVm): bool = vm.phase == epDone
proc isBlocking*(vm: EventVm): bool =
  ## True while the event still owns input (running or waiting on the player).
  vm.phase notin {epDone, epAwaitingEnd}

# --- festival helpers --------------------------------------------------------

proc festivalTimeAfterFade*(festivalId: string): int =
  ## Event.exitEvent (Event.cs:4775-4781): 24:00 for Moonlight Jellies and
  ## Spirit's Eve, 22:00 otherwise.
  if festivalId == "summer28" or festivalId == "fall27":
    2400
  else:
    2200

proc festivalExitTile*(): tuple[x, y: int] =
  ## Event.exitEvent warps to Farm.GetMainFarmHouseEntry
  ## (Farm.cs:1527-1543; the port's Farm map is 80x65 and the entry is the
  ## porch tile 64,15).
  (FarmHouseEntryX, FarmHouseEntryY)

proc addFestivalScore*(vm: var EventVm, amount: int) =
  ## Game1.player.festivalScore is clamped to 9999 in festivalUpdate
  ## (Event.cs:11213).
  vm.festivalScore = min(9999, vm.festivalScore + amount)
