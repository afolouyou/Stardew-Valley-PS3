## Host dialogue layer extracted from ps3_main (etapa 5).
##
## Owns the NPC speech modal: the typed-page state, the daily first-talk
## friendship grant, the festival/rainy/daily line resolution entry point and
## the per-tick typewriter/page routing. The text rules themselves stay in
## sim/dialogue and sim/festival; this module only feeds them the live world
## and stores the display state.
##
## Host code only: it imports sim, ui and the clock module (the in-flight
## dialogue flag and the clock time). The platform text-width/log/pump
## callbacks come from host/services. Sim modules never import this file.

import std/[math, options, sets, strutils, tables]
import ../content/data          # resolveLocalizedText, same resolver as the shop
import ../content/dialogue_data # Data/EngagementDialogue keys and lines
import ../sim/[buffs, calendar, dialogue, festival, gifting, interaction, marriage, model, npc_facade, rng, shop, types, world]
import ../render/dialogue_view
import ../ui/dialogue
import ./[clock, locations, services]

type
  DialogueHooks* = object
    ## Glue that stays in ps3_main: the HUD notice used when a villager has no
    ## authored line. Set once from sdvInit. The select cue goes through the
    ## shared host/services playSfx callback.
    notice*: proc(message: string)
    action*: proc(action: string)
      ## $action runner. The TriggerActionManager registry is not in the port,
      ## so a build without this hook simply records the action in
      ## gDialogueActions instead of pretending to run it.
    playEvent*: proc(eventId: string; checkPreconditions, checkSeen: bool): bool
      ## $v runner. Returns true when the event VM took over the screen; the
      ## dialogue then closes like Game1.PlayEvent + exitCurrentDialogue
      ## (Dialogue.cs:939-960). No hook = record the request and stop.
    portraitAsset*: proc(candidates: seq[string]): string
      ## Returns the first Portraits sheet stem that exists on disk (already
      ## prefixed "Portraits_"), else "". Candidates come from
      ## sim/dialogue.portraitCandidates: `_Beach` before the plain sheet for
      ## island attire, an explicit event suffix alone otherwise. The session
      ## owns the asset root and texture slot; tests without a hook keep the
      ## text-only box.

  DialogueEnv* = object
    ## Live world plus the loaded dialogue/festival tables.
    world*: FarmWorld
    npcHandle*: NpcHandle
    dialogues*: Table[string, Table[string, string]]
    rainyLines*: Table[string, string]
    strings*: Table[string, string]
      ## The dumped Strings assets (ContentData.strings); [LocalizedText ...]
      ## tokens are resolved through this before the line is wrapped.
    festivals*: seq[FestivalInfo]
    engagement*: Table[string, string]
      ## Data/EngagementDialogue, keyed "<Name><variant>" (content/dialogue_data).
    uniqueId*: uint64

const
  DialogueTypingFramesPerChar* = 2 ## ~33 ms per glyph at 60 Hz, close to
                                   ## Menus/DialogueBox.cs characterDelay.
  ## The box geometry lives in render/dialogue_view, which draws it; the
  ## pagination below is derived from the same numbers so wrapping can never
  ## disagree with what fits on screen. The step is the renderer's painted
  ## line advance (SpriteFont1 line spacing), not a separate guess: 34 used to
  ## let a 7-line page paint its last line over the advance hint.
  DialogueLineH* = dialogue_view.DialogueBodyLineH
  ## A paginated page may use at most the lines that fit in the tallest box.
  ## (360 - 56 header - 44 hint) / 42 = 6 lines.
  DialogueMaxLines* =
    (dialogue_view.DialoguePanelMaxH - dialogue_view.DialogueHeaderH -
     dialogue_view.DialogueHintH) div DialogueLineH

var
  ## Modal DialogueBox state. Vanilla types text one character per ~30 ms and
  ## advances pages on Cross (Menus/DialogueBox.cs characterDelay /
  ## numberOfCharactersDisplayed); the port approximates with a frame-counted
  ## reveal driven off the same 60 Hz fixed step so typing is
  ## framerate-independent. The resolved line lives here until the box closes.
  gDialogueCharsShown* = 0
  gDialogueTypingTicks* = 0
  ## The decorated line split into '#' pages (Dialogue.cs:597), then wrapped and
  ## subdivided so no page overflows the box. Each page is a list of pre-wrapped
  ## lines; gDialoguePageLines is the page being revealed and gDialoguePageChars
  ## its flat length (each newline counts as one character). tickDialogueInput
  ## advances gDialoguePageIndex on Cross until the last page dismisses the box.
  gDialoguePages*: seq[seq[string]] = @[]
  gDialoguePageIndex* = 0
  gDialoguePageLines*: seq[string] = @[]
  gDialoguePageChars* = 0
  ## Interpreted script for the open conversation ($q/$r/$y pages). Empty
  ## while a plain openDialogueLine (gift reaction, notice) is displayed.
  gDialogueScript*: DialogueScript = DialogueScript()
  ## Highlighted answer in gDialogueScript.responses.
  gDialogueResponseIndex* = 0
  ## True once the text pages are exhausted and the answer list owns the box.
  gDialogueResponding* = false
  ## Farmer.DialogueQuestionsAnswered stand-in for the $q/$p/$r flow. The real
  ## set is a NetStringHashSet on the Farmer (Farmer.cs:218), but the save lane
  ## has not typed it yet, so this runtime set mirrors it for the session and
  ## is documented as not persisted.
  gDialogueAnswers*: HashSet[string]
  ## Speaker's Characters/Dialogue sheet for the open script ($q/$r lookups).
  gDialogueSpeakerLines*: Table[string, string]
  ## Context captured at open time so a $r/$y branch re-decorates with the
  ## same player/season/time tokens as the opening line.
  gDialogueCtx*: DialogueContext
  ## $t topics queued by the script (activeDialogueEvents stand-in) and the
  ## $v event id, which stops the script because the event engine is a
  ## separate lane.
  gDialogueTimedTopics*: seq[tuple[topic: string, days: int]]
  gDialogueEventId* = ""
  gDialogueEventCheckPreconditions* = true
  gDialogueEventCheckSeen* = true
  ## $action arguments of the open script, kept even when no hook runs them.
  gDialogueActions*: seq[string] = @[]
  ## $1 flags whose "not received" branch is on screen; vanilla adds them to
  ## Farmer.mailReceived while preparing the page (Dialogue.cs:947-960).
  gDialogueMailsAdded*: seq[string] = @[]
  ## Emotion of the page being typed, from Dialogue.checkEmotions
  ## (Dialogue.cs:1509-1562), and its portrait index
  ## (Dialogue.getPortraitIndex, Dialogue.cs:554-583). The box has no portrait
  ## atlas for the 48 villagers yet (only Portraits_Pierre is staged), so the
  ## renderer does not draw a face; the state is exposed for when it can.
  gDialogueEmotion* = ""
  gDialoguePortraitIndex* = 0
  ## Portraits sheet stem bound for this conversation ("" = text-only box).
  ## The session resolves it against the staged assets and uploads the sheet;
  ## the wrapping width reserves the portrait column only when this is set.
  gDialoguePortraitAsset* = ""
  ## Speaker context for the portrait/emotion rules captured at talk time:
  ## island attire (resort) selects the `_Beach` sheet and, together with a
  ## divorced friendship, turns $u into neutral (Dialogue.cs:916-922).
  gDialogueIslandAttire* = false
  gDialogueSpeakerDivorced* = false
  ## Event `changePortrait` suffix (e.g. "Winter"), "" when none. The event VM
  ## is a separate lane; the resolver already honours it (Event.cs:2666-2689).
  gDialoguePortraitOverride* = ""
  ## Speaker speaks Dwarvish and the player lacks the translation guide:
  ## convert each page like Dialogue.prepareCurrentDialogueForDisplay
  ## (Dialogue.cs:1049-1053).
  gDialogueDwarvish* = false
  ## Emotion per paginated page, parallel to gDialoguePages.
  gDialoguePageEmotions*: seq[string] = @[]
  ## $b continuation marker of the current page (isCurrentStringContinuedOnNextScreen).
  gDialogueContinued* = false
  ## %noturn: the speaker should keep facing away (dontFaceFarmer). Exposed for
  ## the NPC turn logic; the host does not move NPC facing during dialogue yet.
  gDialogueDontFaceFarmer* = false
  ## Day index of the last spouse kiss. NPC.hasBeenKissedToday is a NetBool
  ## serialized with the NPC (NPC.cs:323, AddField at :905), but the port's save
  ## has no per-NPC state, so the latch lives for the session and expires when
  ## daysPlayed moves on. Persisting it needs an NPC block in save_xml, which
  ## this lane does not own.
  gKissedSpouseDay* = -1
  dialogueEnv*: DialogueEnv
  dialogueHooks*: DialogueHooks

proc dialogueMeasure(s: string): int =
  ## Font width for dialogue text at scale 2, injected into
  ## ui/dialogue.wrapText so the pure wrapper stays free of the ps3_rsx2d_ui
  ## ABI. A plain proc (no captures) so passing it does not allocate a closure
  ## per frame.
  hostTextWidth(s, 2)

proc emitSfx(sfx: Sfx) =
  if sfx != sfxNone:
    hostPlaySfx(ord(sfx))

proc notify(message: string) =
  if not dialogueHooks.notice.isNil:
    dialogueHooks.notice(message)

proc speakerEmotion(emotion: string): string =
  ## Apply prepareDialogueForDisplay's divorced/island-attire rule
  ## (Dialogue.cs:916-922) to one parsed emotion code.
  portraitEmotion(emotion, gDialogueIslandAttire, gDialogueSpeakerDivorced)

proc openDialogueLine*(line: string): bool =
  ## Populate the modal from a decorated display line. [LocalizedText ...]
  ## tokens resolve first (TokenParser.cs:126-156, the same resolver the shop
  ## uses), so wrapping and the typewriter count the visible text, not the
  ## token; a missing key keeps the token, like the shop's fallback. The line
  ## is split into
  ## '#' pages (Dialogue.cs:597), then each page is wrapped and subdivided so
  ## it fits the box; a long page becomes several Cross-advanced pages instead
  ## of overflowing. Returns false when there is nothing to show, letting the
  ## caller fall back to the HUD notice rather than opening an empty box.
  # A gift reaction or notice is a plain line: drop any interpreted script so
  # stale answers cannot reappear under it.
  gDialogueScript = DialogueScript()
  gDialogueResponding = false
  gDialogueResponseIndex = 0
  gDialogueContinued = false
  gDialoguePageEmotions = @[]
  gDialoguePages = @[]
  for page in splitPages(resolveLocalizedText(line, dialogueEnv.strings)):
    let parsed = takeEmotion(page)
    let emotion = (text: parsed.text, emotion: speakerEmotion(parsed.emotion))
    let shown = if gDialogueDwarvish: convertToDwarvish(emotion.text)
                else: emotion.text
    for chunk in paginatePages(@[shown],
                               dialogue_view.dialogueInnerWidth(
                                 gDialoguePortraitAsset.len > 0),
                               DialogueMaxLines, dialogueMeasure):
      gDialoguePages.add chunk
      gDialoguePageEmotions.add emotion.emotion
  gDialoguePageIndex = 0
  gDialogueCharsShown = 0
  gDialogueTypingTicks = 0
  if gDialoguePages.len == 0:
    gDialoguePageLines = @[]
    gDialoguePageChars = 0
    return false
  gDialoguePageLines = gDialoguePages[0]
  gDialoguePageChars = pageLength(gDialoguePageLines)
  gDialogueEmotion = gDialoguePageEmotions[0]
  gDialoguePortraitIndex = portraitIndex(gDialogueEmotion)
  true

proc closeDialogue*() =
  ## Drop every modal field. Shared by the response flow, the typewriter path
  ## and the debug hard-close so they reset identically.
  gDialoguePageLines = @[]
  gDialoguePageChars = 0
  gDialogueCharsShown = 0
  gDialogueTypingTicks = 0
  gDialoguePages = @[]
  gDialoguePageIndex = 0
  gDialogueScript = DialogueScript()
  gDialogueResponseIndex = 0
  gDialogueResponding = false
  gDialoguePageEmotions = @[]
  gDialogueEmotion = ""
  gDialoguePortraitIndex = 0
  gDialoguePortraitAsset = ""
  gDialogueIslandAttire = false
  gDialogueSpeakerDivorced = false
  gDialoguePortraitOverride = ""
  gDialogueDwarvish = false
  gDialogueContinued = false
  gDialogueDontFaceFarmer = false
  gDialogueNpcIndex = -1

proc dialogueResponseLabels*(): seq[string] =
  ## Display labels of the open script's answers, for render/dialogue_view.
  ## `$r` shows the page after the command, `$y` shows the option word
  ## (Dialogue.cs:745, :800).
  for response in gDialogueScript.responses:
    result.add displayText(response)

proc loadDialoguePages(pageTexts: seq[string]) =
  ## Decorate (gender/tokens/control codes), localise and paginate the pages
  ## produced by interpretDialogue. Empty pages are dropped so the box never
  ## opens on a blank screen.
  var decorated: seq[string] = @[]
  var emotions: seq[string] = @[]
  for page in pageTexts:
    let parsed = takeEmotion(page)
    let emotion = (text: parsed.text, emotion: speakerEmotion(parsed.emotion))
    var text = resolveLocalizedText(decorateLine(emotion.text, gDialogueCtx),
                                   dialogueEnv.strings)
    if gDialogueDwarvish:
      text = convertToDwarvish(text)
    if text.strip.len > 0:
      decorated.add text
      emotions.add emotion.emotion
  # Paginate each page on its own so the emotion sequence stays aligned with
  # the screen pages a long line is split into.
  gDialoguePages = @[]
  gDialoguePageEmotions = @[]
  for idx, page in decorated:
    for chunk in paginatePages(@[page],
                               dialogue_view.dialogueInnerWidth(
                                 gDialoguePortraitAsset.len > 0),
                               DialogueMaxLines, dialogueMeasure):
      gDialoguePages.add chunk
      gDialoguePageEmotions.add emotions[idx]
  gDialoguePageIndex = 0
  gDialogueCharsShown = 0
  gDialogueTypingTicks = 0
  if gDialoguePages.len > 0:
    gDialoguePageLines = gDialoguePages[0]
    gDialoguePageChars = pageLength(gDialoguePageLines)
    gDialogueEmotion = gDialoguePageEmotions[0]
    gDialoguePortraitIndex = portraitIndex(gDialogueEmotion)
  else:
    gDialoguePageLines = @[]
    gDialoguePageChars = 0
    gDialogueEmotion = ""
    gDialoguePortraitIndex = 0

proc matchesRelationship*(friendship: FriendshipState,
                          types: seq[string]): bool =
  ## GameStateQuery.PLAYER_NPC_RELATIONSHIP's IsMatch (GameStateQuery.cs:
  ## 1561-1614). Types are OR-ed; roommate and married are exclusive.
  for kind in types:
    case kind
    of "friendly":
      if friendship.status == friendFriendly: return true
    of "roommate":
      if friendship.status == friendMarried and friendship.roommateMarriage:
        return true
    of "dating":
      if friendship.status == friendDated: return true
    of "engaged":
      if friendship.status == friendEngaged: return true
    of "married":
      if friendship.status == friendMarried and
         not friendship.roommateMarriage:
        return true
    of "divorced":
      if friendship.status == friendDivorced and
         not friendship.roommateMarriage:
        return true
    else:
      discard
  false

proc relationshipQuery(world: FarmWorld, npcName: string,
                       types: seq[string]): bool =
  ## PLAYER_NPC_RELATIONSHIP <player> <npc> <type>+ for the current player.
  if npcName.cmpIgnoreCase("any") == 0:
    for friendship in world.state.friendships.values:
      if matchesRelationship(friendship, types):
        return true
    return false
  if world.state.friendships.hasKey(npcName):
    return matchesRelationship(world.state.friendships[npcName], types)
  false

proc conditionEnv(world: FarmWorld): ShopConditionEnv =
  ## The shop GameStateQuery subset fed from the live save, so dialogue
  ## conditions (SEASON, DAY_OF_MONTH, PLAYER_HAS_MAIL, PLAYER_STAT, ...) read
  ## the same state a shop would.
  result = defaultConditionEnv(world.state.date)
  result.daysPlayed = int(world.state.daysPlayed)
  for mail in world.state.farmer.mail.received:
    result.receivedMail[mail] = true
  for recipe in world.state.farmer.knownRecipes:
    result.knownRecipes[recipe] = true
  result.achievements = world.state.farmer.achievements
  result.hasAllAchievements = world.state.farmer.hasAllAchievements
  result.playerStats = world.state.farmer.playerStats
  for friendship in world.state.friendships.values:
    result.maxHeartsWithAnyDateableNpc =
      max(result.maxHeartsWithAnyDateableNpc, friendship.points div 250)

proc dialogueQuery(world: FarmWorld, condition: string): bool =
  ## $query evaluator: the shop subset plus PLAYER_NPC_RELATIONSHIP, which the
  ## shop evaluator does not know. Commas are AND groups; a leading '!' negates
  ## exactly one clause (GameStateQuery.CheckConditions).
  let env = conditionEnv(world)
  for group in condition.split(','):
    let parts = group.strip.splitWhitespace
    if parts.len == 0:
      continue
    var negated = false
    var index = 0
    if parts[index].startsWith("!"):
      negated = true
      inc index
    if index < parts.len and parts[index].toUpperAscii == "PLAYER_NPC_RELATIONSHIP":
      let npcName = if index + 1 < parts.len: parts[index + 1] else: ""
      var types: seq[string] = @[]
      for k in index + 2 ..< parts.len:
        types.add parts[k].toLowerAscii
      var matched = relationshipQuery(world, npcName, types)
      if negated: matched = not matched
      if not matched: return false
    else:
      if not checkConditions(env, group):
        return false
  true

proc startDialogue*(raw: string): bool =
  ## Interpret one raw dialogue string ($q/$r/$y/$d/$c/$p/$1/$t/$v commands,
  ## Dialogue.parseDialogueString, Dialogue.cs:588-913) and load its text
  ## pages. The speaker sheet was captured by the caller in
  ## gDialogueSpeakerLines; gDialogueCtx drives token substitution. Returns
  ## false when the script produced neither text nor answers.
  var rng = createDaySaveRandom(
    gDialogueCtx.daysPlayed, gDialogueCtx.uniqueIDForThisGame,
    float64(gDialogueCtx.daysPlayed) * 77.0,
    2.0 + float64(gDialogueCtx.tileX) * 77.0,
    float64(gDialogueCtx.tileY) * 777.0)
  var commandCtx = DialogueCommandContext(
    answers: gDialogueAnswers,
    daysPlayed: gDialogueCtx.daysPlayed,
    year: gDialogueCtx.year)
  for mail in dialogueEnv.world.state.farmer.mail.received:
    commandCtx.mailReceived.incl mail
  # $query reads the live world through the shop subset plus the relationship
  # clause; the closure is short-lived (one dialogue parse).
  commandCtx.query = proc(condition: string): bool =
    dialogueQuery(dialogueEnv.world, condition)
  gDialogueScript = interpretDialogue(raw, commandCtx,
                                     gDialogueSpeakerLines, rng)
  gDialogueTimedTopics = gDialogueScript.timedTopics
  gDialogueEventId = gDialogueScript.eventId
  gDialogueEventCheckPreconditions = gDialogueScript.eventCheckPreconditions
  gDialogueEventCheckSeen = gDialogueScript.eventCheckSeen
  gDialogueActions = gDialogueScript.actions
  gDialogueContinued = gDialogueScript.continued
  gDialogueDontFaceFarmer = gDialogueScript.dontFaceFarmer
  gDialogueResponseIndex = 0
  gDialogueResponding = false
  # $action side effects, in page order, when a host registry is wired.
  if not dialogueHooks.action.isNil:
    for action in gDialogueActions:
      dialogueHooks.action(action)
  # $1's not-received branch queues the mail flag (Dialogue.cs:947-960).
  gDialogueMailsAdded = gDialogueScript.mailsToAdd
  for mail in gDialogueMailsAdded:
    if mail notin dialogueEnv.world.state.farmer.mail.received:
      dialogueEnv.world.state.farmer.mail.received.add mail
  # $v hands control to the event VM when the host can start one; otherwise
  # the request stays in gDialogueEventId for the caller.
  if gDialogueEventId.len > 0 and not dialogueHooks.playEvent.isNil:
    if dialogueHooks.playEvent(gDialogueEventId,
                               gDialogueEventCheckPreconditions,
                               gDialogueEventCheckSeen):
      closeDialogue()
      return false
  loadDialoguePages(gDialogueScript.pages)
  if gDialoguePages.len == 0 and gDialogueScript.responses.len > 0:
    gDialogueResponding = true
  gDialoguePages.len > 0 or gDialogueResponding

proc chooseDialogueResponse*(): bool =
  ## Commit the highlighted answer. `$r` records its seen-response id and
  ## continues into speaker.Dialogue[responseKey] (Dialogue.cs:1621-1635);
  ## `$y` shows the paired quick reply (Dialogue.cs:802). Returns false when
  ## the box closed (no branch text).
  if not gDialogueResponding or gDialogueScript.responses.len == 0:
    return false
  let response = gDialogueScript.responses[gDialogueResponseIndex]
  let id = seenResponseId(response)
  if id.len > 0:
    gDialogueAnswers.incl id
  # $r's second argument is a friendship delta applied on choice
  # (Dialogue.chooseResponse, Dialogue.cs:1620). It goes through the same
  # changeFriendship clamp as a conversation.
  if response.friendship != 0 and gDialogueNpcIndex >= 0:
    let internalName = npcInternalName(dialogueEnv.npcHandle, gDialogueNpcIndex)
    if internalName.len > 0:
      var friendship = dialogueEnv.world.state.friendships.getOrDefault(internalName)
      let datable = npcDatable(dialogueEnv.npcHandle, gDialogueNpcIndex)
      let bookFriendship =
        dialogueEnv.world.state.farmer.playerStats.getOrDefault("Book_Friendship", 0) != 0
      discard applyFriendshipChange(friendship, response.friendship, datable,
                                    marriage.isMarried(friendship.status),
                                    bookFriendship)
      dialogueEnv.world.state.friendships[internalName] = friendship
  let branch = branchFor(response, gDialogueSpeakerLines)
  if branch.len == 0:
    closeDialogue()
    return false
  if not startDialogue(branch):
    closeDialogue()
    return false
  true

proc armPortrait(internalName: string) =
  ## Resolve the Portraits sheet for this speaker through the session hook.
  ## Empty when the asset is not staged, which keeps the text-only layout.
  let candidates = portraitCandidates(internalName, gDialogueIslandAttire,
                                      gDialoguePortraitOverride)
  gDialoguePortraitAsset =
    if dialogueHooks.portraitAsset.isNil or candidates.len == 0: ""
    else: dialogueHooks.portraitAsset(candidates)

proc armSpeakerContext(world: FarmWorld, internalName: string) =
  ## Capture the portrait-affecting speaker state for this conversation.
  ## Island attire is the resort map: vanilla flips shouldWearIslandAttire in
  ## the resort's change_beach end-of-route behaviour (NPC.cs:3375-3385,
  ## IslandSouth.cs:794-819), and the port has no schedule-driven attire yet,
  ## so the resort is the faithful place where beach portraits apply.
  ## Divorce comes from the friendship status (Friendship.IsDivorced). The
  ## event-driven `_Winter` override stays empty until the event VM feeds it.
  gDialogueIslandAttire = gLocation == locationIslandResort
  gDialogueSpeakerDivorced =
    world.state.friendships.getOrDefault(internalName).status == friendDivorced
  gDialoguePortraitOverride = ""

proc armDwarvish(world: FarmWorld, internalName: string) =
  ## NPC.SpeaksDwarvish + Farmer.canUnderstandDwarves (NPC.cs:4887-4895,
  ## Farmer.cs:1318-1328). Data/Characters' Language field is not in the dump,
  ## so the one Dwarvish speaker the game ships, Dwarf, is named explicitly;
  ## the translation guide is the real mail flag.
  gDialogueDwarvish = internalName == "Dwarf" and
    "HasDwarvishTranslationGuide" notin world.state.farmer.mail.received

proc engagementVariant(world: FarmWorld): int =
  ## NPC.cs:3848/3854 rolls random.Next(2) on Game1.random. The port has no
  ## global RNG, so the same day-seeded stream the dialogue resolver uses picks
  ## the variant; it is stable across a reload of the same day.
  var rng = createDaySaveRandom(
    uint32(world.state.daysPlayed), dialogueEnv.uniqueId,
    float64(world.state.daysPlayed) * 77.0,
    2.0 + float64(int(world.state.farmer.positionX) div 64) * 77.0,
    float64(int(world.state.farmer.positionY) div 64) * 777.0)
  int(rng.nextInt(1'i32))

proc giveGiftToNpc*(index: int): bool =
  ## Offers the selected inventory item to the villager at spawn index
  ## `index` and opens the reaction box. The caller gives this priority over
  ## the conversation, exactly like NPC.tryToReceiveActiveObject
  ## (NPC.cs:2781-2786). Returns false when there is nothing to give or to
  ## say, so the caller can fall back to talking.
  let world = dialogueEnv.world
  if int(dialogueEnv.npcHandle) == -1:
    return false
  let internalName = npcInternalName(dialogueEnv.npcHandle, index)
  if internalName.len == 0:
    return false
  armSpeakerContext(world, internalName)
  armPortrait(internalName)
  armDwarvish(world, internalName)
  let datable = npcDatable(dialogueEnv.npcHandle, index)
  # Courtship items are NOT gifts: NPC.checkAction branches on the held item
  # before the gift path (bouquet NPC.cs:2080-2160, pendant :2200-2300). The
  # outcome procs in sim/marriage own the state change; this wires them to the
  # selected slot and the reaction box.
  let slot = world.state.farmer.currentToolIndex
  if slot >= 0 and slot < world.state.farmer.inventory.slots.len and
     world.state.farmer.inventory.slots[slot].isSome:
    let itemId = world.state.farmer.inventory.slots[slot].get.itemId
    if itemId == marriage.BouquetItemId or
       itemId == marriage.MermaidPendantItemId:
      var friendship = world.state.friendships.getOrDefault(internalName)
      var reaction = ""
      if itemId == marriage.BouquetItemId:
        let outcome = marriage.giveBouquet(
          friendship, datable, marriage.isMarried(friendship.status))
        if outcome == marriage.boAccepted:
          discard gifting.consumeOne(world.state.farmer.inventory, slot)
          reaction = internalName & " accepted the bouquet."
        else:
          reaction = internalName & " did not accept the bouquet."
      else:
        let playerAttached = world.state.farmer.spouse.len > 0
        let npcAttached = marriage.isDating(friendship.status)
        let outcome = marriage.proposeMarriage(
          friendship, datable, world.state.date,
          playerEngagedOrMarried = playerAttached,
          npcMarriedOrEngaged = npcAttached,
          houseUpgradeLevel = world.state.farmer.houseUpgradeLevel,
          isCurrentPartner = world.state.farmer.spouse == internalName)
        if outcome == marriage.poEngaged:
          discard gifting.consumeOne(world.state.farmer.inventory, slot)
          world.state.farmer.spouse = internalName
          # NPC.cs:1681 pushes Data/EngagementDialogue:<Name>0 right after the
          # engagement, then the Engaged strings line when it exists.
          let engagement = engagementLine(dialogueEnv.engagement,
                                          internalName, 0)
          if engagement.len > 0:
            reaction = engagement
            let engagedMsg =
              dialogueEnv.strings.getOrDefault(internalName & "_Engaged")
            if engagedMsg.len > 0:
              reaction = reaction & "#" & engagedMsg
          else:
            reaction = internalName & " accepted the pendant! The wedding is in " &
              $marriage.countdownToWedding(friendship.weddingDate,
                                           world.state.date) & " days."
        else:
          reaction = internalName & " did not accept the pendant."
      world.state.friendships[internalName] = friendship
      emitSfx(sfxSelect)
      # A reaction is a modal box: without the NPC index the tick loop would
      # never route the pad to it and the line would stay undrawn.
      gDialogueNpcIndex = index
      discard openDialogueLine(reaction)
      return true
  # Birthday comes from Data/Characters (birthdaySeason/birthdayDay) compared
  # with the world date; the season strings are lowercase in the data.
  let birthday = npcBirthday(dialogueEnv.npcHandle, index)
  let isBirthday = birthday.day > 0 and
    birthday.season == seasonName(world.state.date.season).toLowerAscii and
    birthday.day == world.state.date.day
  # The speaker's dialogue sheet resolves GetGiftReaction's keys; context tags
  # come from the gifted item (the dump keeps Data/Objects tags).
  let speakerLines = dialogueEnv.dialogues.getOrDefault(internalName)
  let itemTags =
    if slot >= 0 and slot < world.state.farmer.inventory.slots.len and
       world.state.farmer.inventory.slots[slot].isSome:
      world.state.farmer.inventory.slots[slot].get.contextTags
    else:
      @[]
  let lookup = proc(key: string): string =
    speakerLines.getOrDefault(key)
  let result = interaction.giftToNpc(
    world, internalName, birthday = isBirthday, datable = datable,
    itemTags = itemTags, reactionLookup = lookup)
  if not result.attempted or result.reaction.len == 0:
    return false
  emitSfx(sfxSelect)
  gDialogueNpcIndex = index
  discard openDialogueLine(result.reaction)

proc talkToNpc*(index: int) =
  ## Grant the daily first-talk friendship bonus and open the speech modal for
  ## the villager at spawn index `index`. The grant fires only once per day
  ## (sim/dialogue.conversationFriendship); a later conversation the same day
  ## reopens the dialogue and repeats the line without extra points.
  let world = dialogueEnv.world
  if int(dialogueEnv.npcHandle) == -1:
    return
  # Dialogue/friendship/schedule data is keyed by the internal Data/Characters
  # name ("Penny"). displayName is a localized UI token, so it must never be a
  # lookup key; resolve it separately only for the visible notice/header.
  let internalName = npcInternalName(dialogueEnv.npcHandle, index)
  if internalName.len == 0:
    return
  var displayName = npcName(dialogueEnv.npcHandle, index)
  if displayName.len == 0:
    displayName = internalName
  let datable = npcDatable(dialogueEnv.npcHandle, index)
  armSpeakerContext(world, internalName)
  armPortrait(internalName)
  armDwarvish(world, internalName)
  # Spouse checkAction (NPC.cs:2560-2645): the one-time 3125-point stardrop,
  # then the daily kiss. The port has no NPC.hasBeenKissedToday field in the
  # save, so the kiss latch is per session/day; sleptInBed is the persisted
  # last sleep location (the spouse slept in the farmhouse bed).
  if internalName == world.state.farmer.spouse and internalName.len > 0:
    var spouseFriendship = world.state.friendships.getOrDefault(internalName)
    let kissedToday = gKissedSpouseDay == world.state.daysPlayed
    let sleptInBed = world.state.farmer.lastSleepLocation.len > 0
    let acted = gifting.spouseCheckAction(
      spouseFriendship, world.state.farmer.inventory,
      world.state.farmer.mail.received, sleptInBed, kissedToday, datable)
    world.state.friendships[internalName] = spouseFriendship
    case acted
    of siStardrop:
      let speakerLines = dialogueEnv.dialogues.getOrDefault(internalName)
      let line = speakerLines.getOrDefault("SpouseStardrop")
      emitSfx(sfxSelect)
      gDialogueNpcIndex = index
      discard openDialogueLine(
        if line.len > 0: line
        else: "You received a Stardrop from " & displayName & "!")
      return
    of siKiss:
      gKissedSpouseDay = world.state.daysPlayed
      if not dialogueHooks.notice.isNil:
        dialogueHooks.notice("You kissed " & displayName & ".")
      return
    of siKissAlready:
      if not dialogueHooks.notice.isNil:
        dialogueHooks.notice(displayName & " already got a kiss today.")
      return
    of siNone:
      discard
  emitSfx(sfxSelect)
  # Table[string, T] stores values, so getOrDefault returns an immutable
  # snapshot. conversationFriendship returns a fresh state (granted or not) and
  # we assign it back once, covering both the lazy-create path (Game1.cs:7349-7351)
  # and the point-grant update.
  let old = world.state.friendships.getOrDefault(internalName)
  # Farmer.changeFriendship inputs (Farmer.cs:5565-5595): the datable flag
  # lowers the ceiling to 8 hearts, a Married entry is the spouse (x0.66),
  # and Book_Friendship is a player stat (x1.1).
  let spouse = marriage.isMarried(old.status)
  let bookFriendship =
    world.state.farmer.playerStats.getOrDefault("Book_Friendship", 0) != 0
  # grantConversationFriendship (NPC.cs:2923-2937): the 4th Statue of
  # Blessings buff raises the grant to 60, and a divorced NPC gets none.
  let blessed = world.state.farmer.buffs.hasBuffWithNameContaining(
    "statue_of_blessings_4")
  let updated = conversationFriendship(old, datable, spouse, bookFriendship,
                                       blessed, old.status == friendDivorced)
  world.state.friendships[internalName] = updated
  # Engaged spouse talk (NPC.cs:3845-3854): while engaged, the spouse's
  # EngagementDialogue row replaces the ordinary daily line, with a 0/1
  # variant rolled from the day stream. The Engaged strings line follows when
  # the dump has one (only Krobus_Engaged exists in strings_all.json).
  if internalName == world.state.farmer.spouse and
     updated.status == friendEngaged:
    var line = engagementLine(dialogueEnv.engagement, internalName,
                              engagementVariant(world))
    if line.len > 0:
      let engagedMsg =
        dialogueEnv.strings.getOrDefault(internalName & "_Engaged")
      if engagedMsg.len > 0:
        line = line & "#" & engagedMsg
      gDialogueNpcIndex = index
      if startDialogue(line):
        return
  # Build the display context before choosing the source row: festival rows
  # bypass resolveLine, but still need the same gender/token/code pass
  # (decorateLine) so neither path leaks a raw %token or mood code.
  let ctx = DialogueContext(
    playerName: world.state.farmer.name,
    farmName: world.state.farmer.farmName,
    female: world.state.farmer.female,
    timeOfDay: gClock.timeOfDay,
    locationName: locationName(gLocation),
    tileX: npcTileX(dialogueEnv.npcHandle, index),
    tileY: npcTileY(dialogueEnv.npcHandle, index),
    hearts: clamp(updated.points div 250, 0, 10),
    # Game1.stats.DaysPlayed, read from the save: the counter is 0 on Spring 1
    # (Game1.cs:7796) and CreateDaySaveRandom consumes it as stored
    # (NPC.cs:3613). Re-deriving from the calendar would seed one day ahead.
    daysPlayed: uint32(world.state.daysPlayed),
    # season/year drive the tryToRetrieveDialogue ladder in sim/dialogue
    # (NPC.cs:3881-3884, 4038-4075): the season-prefixed pass runs first,
    # then the bare pass. getSeasonKey stringifies lowercase (Utility.cs:
    # 1676-1686), which is exactly what seasonName returns.
    season: seasonName(world.state.date.season),
    year: world.state.date.year,
    # Rainy override (NPC.cs:3868-3880): the resolver rolls NextBool with the
    # same day-seeded RNG; internalName lets it look up this villager in the
    # flat rainy table and mailReceived feeds the Penny guard (Krobus-Friday
    # and Emily-fall-15 need only the calendar).
    npcName: internalName,
    # Rainy-day exclusion guards read Game1.MasterPlayer.mailReceived
    # (NPC.cs:3868): Penny after pamHouseUpgrade, Emily never on fall 15.
    mailReceived: block:
      var received = initHashSet[string]()
      for mail in world.state.farmer.mail.received:
        received.incl mail
      received,
    rainy: world.state.isRaining,
    # %spouse now comes from the typed Farmer.spouse field (Farmer.cs:802,
    # :1534-1552); children/pet names come from the FarmHouse character state
    # the save layer types (Child.cs, Pet.cs). Empty strings keep the token
    # verbatim instead of inventing content.
    # %spouse wants the display name (Dialogue.cs:1112-1113). The spouse may be
    # off-screen, so fall back to the internal name when no live NPC matches.
    spouseName: block:
      let spouse = dialogueEnv.world.state.farmer.spouse
      let spouseIndex = npcIndexByName(dialogueEnv.npcHandle, spouse)
      if spouse.len > 0 and spouseIndex >= 0:
        let shown = npcName(dialogueEnv.npcHandle, spouseIndex)
        if shown.len > 0: shown else: spouse
      else:
        spouse,
    kid1: (if dialogueEnv.world.state.farmer.children.len > 0:
             dialogueEnv.world.state.farmer.children[0].name else: ""),
    kid2: (if dialogueEnv.world.state.farmer.children.len > 1:
             dialogueEnv.world.state.farmer.children[1].name else: ""),
    petName: (if dialogueEnv.world.state.farmer.pet.isSome:
                dialogueEnv.world.state.farmer.pet.get.name else: ""),
    # %favorite is Farmer.favoriteThing (Dialogue.cs:1143); %band/%book are
    # SaveGame root strings (Dialogue.cs:1149-1152). Typed fields from the save,
    # never re-derived.
    favoriteThing: world.state.farmer.favoriteThing,
    samBandName: world.state.samBandName,
    elliottBookName: world.state.elliottBookName,
    uniqueIDForThisGame: dialogueEnv.uniqueId,
    # %adj/%noun/%place/%name draw from Game1.random in vanilla; this shared
    # stream stands in for it across every page of the conversation.
    random: some(DialogueRandom(rng: createDaySaveRandom(
      uint32(world.state.daysPlayed), dialogueEnv.uniqueId,
      float64(world.state.daysPlayed) * 77.0,
      2.0 + float64(npcTileX(dialogueEnv.npcHandle, index)) * 77.0,
      float64(npcTileY(dialogueEnv.npcHandle, index)) * 777.0))))
  # Wave 3 festival dialogue: when TODAY is an active Town festival day and the
  # dumped payload carries a row for this villager, serve it through the same
  # modal instead of the ordinary daily line. This closes step 1 of
  # loadCurrentDialogue's deferred special-context branch without pretending
  # the event engine exists -- vanilla pulls these rows from Data/Festivals/<id>
  # via TryGetFestivalDialogueForYear(actor.Name [+ _roommate|_spouse]) with a
  # modular year-suffix walk (Event.cs:4401-4443); festivalLineFor reproduces
  # both. Unlike the weather gate, which forecasts TOMORROW (LocationWeather.cs:
  # 158-160), conversation happens during the live festival, so we look up
  # today's date. The friendship grant above still fires exactly like vanilla,
  # which awards points normally on festival days; only the text changes.
  # None-result falls straight through to the daily resolver untouched.
  var festivalLine = none(string)
  let todayFest = festivalOn(dialogueEnv.festivals, world.state.date)
  if todayFest.isSome and locationName(gLocation) == todayFest.get.locationName:
    festivalLine = festivalLineFor(todayFest.get, internalName,
                                   world.state.date.year, false)
  # The response interpreter ($q/$r/$y) needs the speaker sheet and the same
  # context the line was resolved with; capture both before opening.
  gDialogueCtx = ctx
  gDialogueSpeakerLines = dialogueEnv.dialogues.getOrDefault(internalName)
  if festivalLine.isSome:
    if startDialogue(festivalLine.get):
      gDialogueNpcIndex = index
    else:
      notify("Spoke with " & displayName)
    return
  # Resolve today's line through sim/dialogue so the modal shows real text
  # instead of a bare greeting notice. Falls back to the notice when the table
  # has no entry for this NPC or resolveLine returns none, preserving the
  # pre-modal behavior for NPCs whose dialogue has not been authored yet.
  let resolved = resolveLine(gDialogueSpeakerLines, ctx, world.state.date.day,
                             dialogueEnv.rainyLines)
  if resolved.isSome and startDialogue(resolved.get):
    gDialogueNpcIndex = index
  else:
    notify("Spoke with " & displayName)

proc tickDialogueInput*(use: bool, up = false, down = false) =
  ## Drives the typewriter reveal, page advance, answer selection and
  ## dismissal. Called from tick() whenever gDialogueNpcIndex >= 0; owns the
  ## pad exclusively while a conversation is open so movement/tool-use never
  ## leak through underneath.
  if gDialogueResponding:
    # Answer list owns the pad: up/down wrap, Cross commits.
    if up:
      gDialogueResponseIndex = moveSelection(
        gDialogueResponseIndex, gDialogueScript.responses.len, -1)
      emitSfx(sfxFootstep)
    elif down:
      gDialogueResponseIndex = moveSelection(
        gDialogueResponseIndex, gDialogueScript.responses.len, 1)
      emitSfx(sfxFootstep)
    if use:
      emitSfx(sfxSelect)
      discard chooseDialogueResponse()
    return
  inc gDialogueTypingTicks
  if gDialogueTypingTicks >= DialogueTypingFramesPerChar:
    gDialogueTypingTicks = 0
    if gDialogueCharsShown < gDialoguePageChars:
      inc gDialogueCharsShown
  if use:
    if gDialogueCharsShown < gDialoguePageChars:
      # Fast-forward: dump the rest immediately, mirroring vanilla's behaviour
      # where pressing the action button during typing reveals the full page.
      gDialogueCharsShown = gDialoguePageChars
    elif gDialoguePageIndex + 1 < gDialoguePages.len:
      # Advance to the next page, retyping it from the top.
      inc gDialoguePageIndex
      gDialoguePageLines = gDialoguePages[gDialoguePageIndex]
      gDialoguePageChars = pageLength(gDialoguePageLines)
      gDialogueCharsShown = 0
      gDialogueTypingTicks = 0
      if gDialoguePageIndex < gDialoguePageEmotions.len:
        gDialogueEmotion = gDialoguePageEmotions[gDialoguePageIndex]
        gDialoguePortraitIndex = portraitIndex(gDialogueEmotion)
      emitSfx(sfxSelect)
    elif gDialogueScript.responses.len > 0:
      # Last text page done: hand the box to the answer list. The page stays
      # visible above the answers.
      gDialogueResponding = true
      gDialogueResponseIndex = 0
      emitSfx(sfxSelect)
    else:
      # Last page: dismiss and reset so the next talk re-resolves a fresh line.
      closeDialogue()
      emitSfx(sfxSelect)
