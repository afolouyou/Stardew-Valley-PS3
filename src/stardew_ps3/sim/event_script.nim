## Pure event-script subset for the festival MVP.
##
## Vanilla event scripts are a slash-separated command list whose first three
## entries are not commands at all but the event header: music id, camera
## position and character positions (Event.InitializeEvent, Event.cs:5028-5112).
## The remaining entries are commands dispatched through a name->delegate table
## (Event.tryEventCommand, Event.cs:4232-4252).
##
## This module reproduces exactly the subset the Feast of the Winter Star
## set-up needs -- changeToTemporaryMap, viewport, loadActors,
## globalFadeToClear, playerControl, globalFade/end -- and keeps the rest as
## ecOther so a script with extra commands still parses without inventing
## behaviour. It owns no rendering, no file IO and no host state: the caller
## supplies the already-loaded map layer for loadActors.

import std/[options, strutils]

import ../content/map

type
  EventCommandKind* = enum
    ecChangeToTemporaryMap
    ecViewport
    ecLoadActors
    ecGlobalFadeToClear
    ecPlayerControl
    ecGlobalFade
    ecGlobalFadeViewport
    ecEnd
    ecPlayMusic
    ecStopMusic
    ecPlaySound
    ecMove
    ecMoveTo
    ecWarp
    ecWarpOut
    ecWarpFarmers
    ecSpeed
    ecFaceDirection
    ecPause
    ecPrecisePause
    ecFade
    ecSpeak
    ecSplitSpeak
    ecMessage
    ecQuestion
    ecQuickQuestion
    ecTemporarySprite
    ecTemporaryAnimatedSprite
    ecRemoveTemporarySprites
    ecShowFrame
    ecAnimate
    ecStopAnimation
    ecChangeLocation
    ecHalt
    ecIgnoreCollisions
    ecSetRunning
    ecAddItem
    ecRemoveItem
    ecMoney
    ecMail
    ecAddMail
    ecFriendship
    ecAddQuest
    ecRemoveQuest
    ecPositionOffset
    ecMakeInvisible
    ecMakeVisible
    ecEmote
    ecDoAction
    ecSkip
    ecSkippable
    ecAddObject
    ecRemoveObject
    ecAddProp
    ecAddBigProp
    ecGlow
    ecStopGlowing
    ecShake
    ecAmbientLight
    ecBgColor
    ecFork
    ecSwitchEvent
    ecAddMailReceived
    ecHostMail
    ecMailToday
    ecStopSound
    ecAction
    ecTextAboveHead
    ecItemAboveHead
    ecAddCookingRecipe
    ecAddCraftingRecipe
    ecScreenFlash
    ecJump
    ecAddFloorProp
    ecRemoveTile
    ecChangeMapTile
    ecChangeSprite
    ecChangePortrait
    ecChangeName
    ecAddTemporaryActor
    ecExtendSourceRect
    ecDrawOffset
    ecHideShadow
    ecAnimateHeight
    ecFarmerEat
    ecStopRunning
    ecEyes
    ecShowKissFrame
    ecPlayFramesAhead
    ecWaitForAllStationary
    ecProceedPosition
    ecAdvancedMove
    ecStopAdvancedMoves
    ecBeginSimultaneousCommand
    ecEndSimultaneousCommand
    ecResetVariable
    ecAddWorldState
    ecEventSeen
    ecQuestionAnswered
    ecGainSkill
    ecDump
    ecBroadcastEvent
    ecAddConversationTopic
    ecUnskippable
    ecSetSkipActions
    ecLocationSpecificCommand
    ecAddSpecialOrder
    ecRemoveSpecialOrder
    ecAwardFestivalPrize
    ecCutscene
    ecCave
    ecUpdateMinigame
    ecStartJittering
    ecStopJittering
    ecAddLantern
    ecRustyKey
    ecSwimming
    ecStopSwimming
    ecTutorialMenu
    ecAnimalNaming
    ecCatQuestion
    ecElliottBookTalk
    ecRequestMovieEnd
    ecRestoreStashedItem
    ecAttachCharacterToTempSprite
    ecWaitForTempSprite
    ecSpecificTemporarySprite
    ecTossConcession
    ecPlayPetSound
    ecMineDeath
    ecHospitalDeath
    ecShowItemsLost
    ecOther

  EventCommand* = object
    kind*: EventCommandKind
    raw*: string             ## Command text verbatim, quotes included.
    args*: seq[string]       ## Whitespace-split tokens with quotes stripped.

  FestivalScript* = object
    ## Parsed set-up script. music/camera/characters/options are the positional
    ## header fields (Event.cs:5028-5046); commands starts at the fourth entry
    ## (CurrentCommand = 3, Event.cs:5112).
    music*: string
    camera*: string
    characters*: string
    options*: string
    commands*: seq[EventCommand]

  FestivalActor* = object
    ## One non-empty tile of a map's Set-Up layer. actorIndex is the
    ## FestivalVanillaActorIndex looked up in Data/Characters and direction is
    ## 0=up 1=right 2=down 3=left (Character facing), exactly the split
    ## Event.LoadActors performs (Event.cs:3284-3292).
    actorIndex*: int
    direction*: int
    tileX*, tileY*: int

  FestivalPhase* = enum
    fpInactive
    fpRunning
    fpAwaitingExit
    fpDone

  FestivalEventState* = object
    ## Runtime state of the festival event, presentation-free. The host owns
    ## the map swap and the confirmation dialog; this object only records what
    ## the script asked for and where the player came from so the exit can put
    ## them back.
    phase*: FestivalPhase
    music*: string
    camera*: string
    mapName*: string          ## changeToTemporaryMap argument.
    farmerTileX*, farmerTileY*, farmerFacing*: int
    viewport*: string         ## Raw viewport arguments after the command name.
    viewportFollowsPlayer*: bool
    viewportClamp*: bool
    viewportUnfreeze*: bool
    actors*: seq[FestivalActor]
    playerControl*: bool
    fadeToClear*: bool
    ## Where the player was before the festival, restored by the exit.
    originLocation*: string
    originX*, originY*, originFacing*: int
    ## Faithful exit (Event.exitEvent, Event.cs:4775-4781): the clock jumps to
    ## timeOfDayAfterFade (2200, or 2400 for summer28/fall27) and the player
    ## warps to the Farm farmhouse entry.
    festivalId*: string
    timeOfDayAfterFade*: int
    exitLocation*: string
    exitTileX*, exitTileY*: int
    exitFreezeMs*: int
    commandIndex*: int        ## Next command to run; commands.len when done.

const
  DirectionNames* = ["up", "right", "down", "left"]

proc splitQuoteAware*(raw: string, separator = '/'): seq[string] =
  ## ArgUtility.SplitQuoteAware(raw, '/', RemoveEmptyEntries | TrimEntries,
  ## keepQuotesAndEscapes: true) as used by Event.ParseCommands
  ## (Event.cs:11728-11733). Quotes stay in the returned text; escaped quotes
  ## inside a quoted run do not close it.
  result = @[]
  var current = ""
  var quoted = false
  var escaped = false
  for ch in raw:
    if escaped:
      current.add ch
      escaped = false
    elif quoted and ch == '\\':
      current.add ch
      escaped = true
    elif ch == '"':
      quoted = not quoted
      current.add ch
    elif ch == separator and not quoted:
      let piece = current.strip
      if piece.len > 0:
        result.add piece
      current = ""
    else:
      current.add ch
  let tail = current.strip
  if tail.len > 0:
    result.add tail

proc splitArgs*(raw: string): seq[string] =
  ## ArgUtility.SplitQuoteAware on spaces with quotes stripped from each token.
  ## Enough for the MVP commands, whose arguments are bare words; a quoted
  ## argument keeps its inner spaces.
  result = @[]
  var current = ""
  var quoted = false
  var hasToken = false
  var i = 0
  while i < raw.len:
    let ch = raw[i]
    # ArgUtility.SplitQuoteAware (keepQuotesAndEscapes: false): a backslash
    # only escapes a following quote, and that quote then neither closes the
    # run nor survives as a backslash. Every other backslash stays verbatim
    # (asset paths like Strings\Movies).
    if ch == '\\' and i + 1 < raw.len and raw[i + 1] == '"':
      current.add '"'
      hasToken = true
      inc i, 2
      continue
    if ch == '"':
      quoted = not quoted
      hasToken = true
    elif ch in {' ', '\t'} and not quoted:
      if hasToken:
        result.add current
        current = ""
        hasToken = false
    else:
      current.add ch
      hasToken = true
    inc i
  if hasToken:
    result.add current

proc commandKind(name: string): EventCommandKind =
  case name.toLowerAscii
  of "changetotemporarymap": ecChangeToTemporaryMap
  of "viewport": ecViewport
  of "loadactors": ecLoadActors
  of "globalfadetoclear": ecGlobalFadeToClear
  of "playercontrol": ecPlayerControl
  of "globalfade": ecGlobalFade
  of "globalfadeviewport": ecGlobalFadeViewport
  of "end": ecEnd
  of "playmusic": ecPlayMusic
  of "stopmusic": ecStopMusic
  of "playsound": ecPlaySound
  of "move": ecMove
  of "moveto": ecMoveTo
  of "warp": ecWarp
  of "warpout": ecWarpOut
  of "warpfarmers": ecWarpFarmers
  of "speed": ecSpeed
  of "facedirection": ecFaceDirection
  of "pause": ecPause
  of "precisepause": ecPrecisePause
  of "fade": ecFade
  of "speak": ecSpeak
  of "splitspeak": ecSplitSpeak
  of "message": ecMessage
  of "question": ecQuestion
  of "quickquestion": ecQuickQuestion
  of "temporarysprite": ecTemporarySprite
  of "temporaryanimatedsprite": ecTemporaryAnimatedSprite
  of "removetemporarysprites": ecRemoveTemporarySprites
  of "showframe": ecShowFrame
  of "animate": ecAnimate
  of "stopanimation": ecStopAnimation
  of "changelocation": ecChangeLocation
  of "halt": ecHalt
  of "ignorecollisions": ecIgnoreCollisions
  of "setrunning": ecSetRunning
  of "additem": ecAddItem
  of "removeitem": ecRemoveItem
  of "money": ecMoney
  of "mail": ecMail
  of "addmail": ecAddMail
  of "friendship": ecFriendship
  of "addquest": ecAddQuest
  of "removequest": ecRemoveQuest
  of "positionoffset": ecPositionOffset
  of "makeinvisible": ecMakeInvisible
  of "makevisible": ecMakeVisible
  of "emote": ecEmote
  of "doaction": ecDoAction
  of "skip": ecSkip
  of "skippable": ecSkippable
  of "addobject": ecAddObject
  of "removeobject": ecRemoveObject
  of "addprop": ecAddProp
  of "addbigprop": ecAddBigProp
  of "glow": ecGlow
  of "stopglowing": ecStopGlowing
  of "shake": ecShake
  of "ambientlight": ecAmbientLight
  of "bgcolor": ecBgColor
  of "fork": ecFork
  of "switchevent": ecSwitchEvent
  of "addmailreceived": ecAddMailReceived
  of "hostmail": ecHostMail
  of "mailtoday": ecMailToday
  of "stopsound": ecStopSound
  of "action": ecAction
  of "textabovehead": ecTextAboveHead
  of "itemabovehead": ecItemAboveHead
  of "addcookingrecipe": ecAddCookingRecipe
  of "addcraftingrecipe": ecAddCraftingRecipe
  of "screenflash": ecScreenFlash
  of "jump": ecJump
  of "addfloorprop": ecAddFloorProp
  of "removetile": ecRemoveTile
  of "changemaptile": ecChangeMapTile
  of "changesprite": ecChangeSprite
  of "changeportrait": ecChangePortrait
  of "changename": ecChangeName
  of "addtemporaryactor": ecAddTemporaryActor
  of "extendsourcerect": ecExtendSourceRect
  of "drawoffset": ecDrawOffset
  of "hideshadow": ecHideShadow
  of "animateheight": ecAnimateHeight
  of "farmereat": ecFarmerEat
  of "stoprunning": ecStopRunning
  of "eyes": ecEyes
  of "showkissframe": ecShowKissFrame
  of "playframesahead": ecPlayFramesAhead
  of "waitforallstationary": ecWaitForAllStationary
  of "proceedposition": ecProceedPosition
  of "advancedmove": ecAdvancedMove
  of "stopadvancedmoves": ecStopAdvancedMoves
  of "beginsimultaneouscommand": ecBeginSimultaneousCommand
  of "endsimultaneouscommand": ecEndSimultaneousCommand
  of "resetvariable": ecResetVariable
  of "addworldstate": ecAddWorldState
  of "eventseen": ecEventSeen
  of "questionanswered": ecQuestionAnswered
  of "gainskill": ecGainSkill
  of "dump": ecDump
  of "broadcastevent": ecBroadcastEvent
  of "addconversationtopic": ecAddConversationTopic
  of "unskippable": ecUnskippable
  of "setskipactions": ecSetSkipActions
  of "locationspecificcommand": ecLocationSpecificCommand
  of "addspecialorder": ecAddSpecialOrder
  of "removespecialorder": ecRemoveSpecialOrder
  of "awardfestivalprize": ecAwardFestivalPrize
  of "cutscene": ecCutscene
  of "cave": ecCave
  of "updateminigame": ecUpdateMinigame
  of "startjittering": ecStartJittering
  of "stopjittering": ecStopJittering
  of "addlantern": ecAddLantern
  of "rustykey": ecRustyKey
  of "swimming": ecSwimming
  of "stopswimming": ecStopSwimming
  of "tutorialmenu": ecTutorialMenu
  of "animalnaming": ecAnimalNaming
  of "catquestion": ecCatQuestion
  of "elliottbooktalk": ecElliottBookTalk
  of "requestmovieend": ecRequestMovieEnd
  of "restorestasheditem": ecRestoreStashedItem
  of "attachcharactertotempsprite": ecAttachCharacterToTempSprite
  of "waitfortempsprite": ecWaitForTempSprite
  of "specifictemporarysprite": ecSpecificTemporarySprite
  of "tossconcession": ecTossConcession
  of "playpetsound": ecPlayPetSound
  of "minedeath": ecMineDeath
  of "hospitaldeath": ecHospitalDeath
  of "showitemslost": ecShowItemsLost
  else: ecOther

proc parseEventCommand*(raw: string): EventCommand =
  let args = splitArgs(raw)
  result = EventCommand(raw: raw, args: args)
  if args.len == 0:
    result.kind = ecOther
  else:
    result.kind = commandKind(args[0])

proc parseFestivalScript*(raw: string): FestivalScript =
  ## Mirrors Event.InitializeEvent: the first three entries are header fields
  ## and a fourth entry is the optional options token (Event.cs:5028-5046).
  ## Fewer than three entries leaves the header empty rather than raising, so a
  ## malformed festival row disables itself instead of crashing the host.
  let parts = splitQuoteAware(raw)
  if parts.len >= 1:
    result.music = parts[0]
  if parts.len >= 2:
    result.camera = parts[1]
  if parts.len >= 3:
    result.characters = parts[2]
  # The optional fourth header field is a peek, not a consumed entry:
  # CurrentCommand still starts at 3 (Event.cs:5112), so the same text is also
  # the first command. Only a recognized option token is recorded here.
  if parts.len >= 4 and parts[3] == "ignoreEventTileOffset":
    result.options = parts[3]
  result.commands = @[]
  if parts.len > 3:
    for i in 3 ..< parts.len:
      result.commands.add parseEventCommand(parts[i])

proc parseActorLayer*(layer: MapLayer): seq[FestivalActor] =
  ## Event.LoadActors' tile scan (Event.cs:3273-3306): tileIndex / 4 is the
  ## FestivalVanillaActorIndex and tileIndex % 4 the facing direction. Empty
  ## tiles are skipped. The layer is data only and is never drawn.
  result = @[]
  for y in 0 ..< layer.height:
    for x in 0 ..< layer.width:
      let tile = decodeTile(layer.tileCode(x, y))
      if not tile.present:
        continue
      result.add FestivalActor(
        actorIndex: tile.index div 4,
        direction: tile.index mod 4,
        tileX: x, tileY: y)

proc actorLayer*(map: GameMap, layerId: string): Option[MapLayer] =
  let index = map.findLayer(layerId)
  if index < 0:
    return none(MapLayer)
  some(map.layers[index])

proc parseCharactersHeader*(characters: string):
    Option[tuple[tileX, tileY, facing: int]] =
  ## setUpCharacters reads groups of four tokens "actorName tileX tileY
  ## direction" and positions the farmer group like any other
  ## (Event.cs:5832-5880). Only the farmer's group matters to this MVP; other
  ## names are ignored here because they are placed by loadActors instead.
  let tokens = splitArgs(characters)
  var i = 0
  while i + 3 < tokens.len:
    if tokens[i] == "farmer":
      try:
        return some((tileX: parseInt(tokens[i + 1]),
                     tileY: parseInt(tokens[i + 2]),
                     facing: parseInt(tokens[i + 3])))
      except ValueError:
        return none(tuple[tileX, tileY, facing: int])
    i += 4
  none(tuple[tileX, tileY, facing: int])

proc applyFestivalCommand*(state: var FestivalEventState, command: EventCommand,
                           actorLayer: Option[MapLayer]) =
  ## Apply one MVP command. Commands outside the subset are recorded as no-ops
  ## (they already parsed as ecOther), except music which only needs its id.
  case command.kind
  of ecChangeToTemporaryMap:
    if command.args.len > 1:
      state.mapName = command.args[1]
  of ecViewport:
    if command.args.len > 1:
      state.viewport = command.args[1 .. ^1].join(" ")
      for arg in command.args[1 .. ^1]:
        case arg
        of "player": state.viewportFollowsPlayer = true
        of "clamp": state.viewportClamp = true
        of "unfreeze": state.viewportUnfreeze = true
        else: discard
  of ecLoadActors:
    if actorLayer.isSome:
      state.actors = parseActorLayer(actorLayer.get)
    else:
      state.actors = @[]
  of ecGlobalFadeToClear:
    state.fadeToClear = true
  of ecPlayerControl:
    state.playerControl = true
    state.phase = fpRunning
  of ecPlayMusic:
    if command.args.len > 1:
      state.music = command.args[1 .. ^1].join(" ")
  of ecGlobalFade:
    state.phase = fpDone
  of ecEnd:
    state.phase = fpDone
    ## Event.exitEvent (Event.cs:4775-4781): festivals fade out at 22:00
    ## (24:00 for summer28/fall27) and warp to the Farm farmhouse entry
    ## (Farm.GetMainFarmHouseEntry, Farm.cs:1527-1543).
    state.timeOfDayAfterFade =
      if state.festivalId == "summer28" or state.festivalId == "fall27": 2400
      else: 2200
    state.exitLocation = "Farm"
    state.exitTileX = 64
    state.exitTileY = 15
    state.exitFreezeMs = 1500
  else:
    discard

proc initFestivalEvent*(script: FestivalScript,
                        originLocation: string,
                        originX, originY, originFacing: int,
                        actorLayer: Option[MapLayer],
                        festivalId = ""): FestivalEventState =
  ## Build the running state from a parsed set-up script. The header supplies
  ## music, camera and the farmer's tile/facing; commands run in order until
  ## playerControl hands control back (Event.cs:5112-5115).
  result = FestivalEventState(
    phase: fpInactive,
    music: script.music,
    camera: script.camera,
    originLocation: originLocation,
    originX: originX,
    originY: originY,
    originFacing: originFacing,
    festivalId: festivalId,
    farmerFacing: 2)
  let farmer = parseCharactersHeader(script.characters)
  if farmer.isSome:
    result.farmerTileX = farmer.get.tileX
    result.farmerTileY = farmer.get.tileY
    result.farmerFacing = farmer.get.facing
  result.commandIndex = 0
  for command in script.commands:
    result.applyFestivalCommand(command, actorLayer)
    inc result.commandIndex
    if result.playerControl:
      break
  if result.phase == fpInactive and result.playerControl:
    result.phase = fpRunning

proc festivalRunning*(state: FestivalEventState): bool =
  state.phase == fpRunning

proc festivalActive*(state: FestivalEventState): bool =
  ## Still inside the festival map: playing or waiting on the exit prompt.
  ## Time stays frozen in both (Game1.isFestival, Game1.cs:9277-9282).
  state.phase in {fpRunning, fpAwaitingExit}

proc requestFestivalExit*(state: var FestivalEventState): bool =
  ## The out-of-bounds collision path (Event.checkForCollision,
  ## Event.cs:12750-12753) asks for the end-festival confirmation.
  if state.phase != fpRunning:
    return false
  state.phase = fpAwaitingExit
  true

proc answerFestivalExit*(state: var FestivalEventState, confirm: bool): bool =
  ## Returns true when the caller must restore the origin (the "Yes" of the
  ## ConfirmationDialog created in TryStartEndFestivalDialogue,
  ## Event.cs:12793-12804). "No" resumes the festival.
  if state.phase != fpAwaitingExit:
    return false
  if confirm:
    state.phase = fpDone
    true
  else:
    state.phase = fpRunning
    false

proc festivalExitAtEdge*(tileX, tileY, mapWidth, mapHeight,
                         deltaX, deltaY: int): bool =
  ## True when the player stands on the border and pushes outward, which is how
  ## the port reaches vanilla's IsOutOfBounds check without letting collision
  ## accept an off-map tile (Event.cs:12750-12753).
  if tileX <= 0 and deltaX < 0: return true
  if tileY <= 0 and deltaY < 0: return true
  if tileX >= mapWidth - 1 and deltaX > 0: return true
  if tileY >= mapHeight - 1 and deltaY > 0: return true
  false
