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

import std/[math, options, strutils, tables]
import ../content/data          # resolveLocalizedText, same resolver as the shop
import ../sim/[calendar, dialogue, festival, gifting, interaction, marriage, npc_facade, types, world]
import ../render/dialogue_view
import ../ui/dialogue
import ./[clock, locations, services]

type
  DialogueHooks* = object
    ## Glue that stays in ps3_main: the HUD notice used when a villager has no
    ## authored line. Set once from sdvInit. The select cue goes through the
    ## shared host/services playSfx callback.
    notice*: proc(message: string)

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
    uniqueId*: uint64

const
  DialogueTypingFramesPerChar* = 2 ## ~33 ms per glyph at 60 Hz, close to
                                   ## Menus/DialogueBox.cs characterDelay.
  ## The box geometry lives in render/dialogue_view, which draws it; the
  ## pagination below is derived from the same numbers so wrapping can never
  ## disagree with what fits on screen.
  DialogueLineH* = 34
  DialogueInnerW* = dialogue_view.DialoguePanelW - dialogue_view.DialoguePadX * 2
  ## A paginated page may use at most the lines that fit in the tallest box.
  ## (360 - 40 header - 44 hint) / 34 = 8 lines.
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
  let display = resolveLocalizedText(line, dialogueEnv.strings)
  gDialoguePages = paginatePages(splitPages(display), DialogueInnerW,
                                 DialogueMaxLines, dialogueMeasure)
  gDialoguePageIndex = 0
  gDialogueCharsShown = 0
  gDialogueTypingTicks = 0
  if gDialoguePages.len == 0:
    gDialoguePageLines = @[]
    gDialoguePageChars = 0
    return false
  gDialoguePageLines = gDialoguePages[0]
  gDialoguePageChars = pageLength(gDialoguePageLines)
  true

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
  # Birthday comes from Data/Characters (birthdaySeason/birthdayDay) compared
  # with the world date; the season strings are lowercase in the data.
  let birthday = npcBirthday(dialogueEnv.npcHandle, index)
  let isBirthday = birthday.day > 0 and
    birthday.season == seasonName(world.state.date.season).toLowerAscii and
    birthday.day == world.state.date.day
  let result = interaction.giftToNpc(world, internalName, birthday = isBirthday,
                                    datable = npcDatable(dialogueEnv.npcHandle,
                                                         index))
  if not result.attempted or result.reaction.len == 0:
    return false
  emitSfx(sfxSelect)
  openDialogueLine(result.reaction)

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
  emitSfx(sfxSelect)
  # Table[string, T] stores values, so getOrDefault returns an immutable
  # snapshot. conversationFriendship returns a fresh state (granted or not) and
  # we assign it back once, covering both the lazy-create path (Game1.cs:7349-7351)
  # and the point-grant update.
  let old = world.state.friendships.getOrDefault(internalName)
  # Farmer.changeFriendship inputs (Farmer.cs:5565-5595): the datable flag
  # lowers the ceiling to 8 hearts, a Married entry is the spouse (x0.66),
  # and Book_Friendship is a player stat (x1.1).
  let datable = npcDatable(dialogueEnv.npcHandle, index)
  let spouse = marriage.isMarried(old.status)
  let bookFriendship =
    world.state.farmer.playerStats.getOrDefault("Book_Friendship", 0) != 0
  let updated = conversationFriendship(old, datable, spouse, bookFriendship)
  world.state.friendships[internalName] = updated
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
    # same day-seeded RNG, so only isRaining needs threading here; internalName
    # lets it look up this villager in the flat rainy table and apply the
    # Krobus-on-Friday exclusion.
    npcName: internalName,
    rainy: world.state.isRaining,
    uniqueIDForThisGame: dialogueEnv.uniqueId)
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
  if festivalLine.isSome:
    if openDialogueLine(decorateLine(festivalLine.get, ctx)):
      gDialogueNpcIndex = index
    else:
      notify("Spoke with " & displayName)
    return
  # Resolve today's line through sim/dialogue so the modal shows real text
  # instead of a bare greeting notice. Falls back to the notice when the table
  # has no entry for this NPC or resolveLine returns none, preserving the
  # pre-modal behavior for NPCs whose dialogue has not been authored yet.
  let resolved = resolveLine(dialogueEnv.dialogues.getOrDefault(internalName),
                             ctx, world.state.date.day,
                             dialogueEnv.rainyLines)
  if resolved.isSome and openDialogueLine(resolved.get):
    gDialogueNpcIndex = index
  else:
    notify("Spoke with " & displayName)

proc tickDialogueInput*(use: bool) =
  ## Drives the typewriter reveal, page advance and dismissal. Called from
  ## tick() whenever gDialogueNpcIndex >= 0; owns the pad exclusively while a
  ## conversation is open so movement/tool-use never leak through underneath.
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
      emitSfx(sfxSelect)
    else:
      # Last page: dismiss and reset so the next talk re-resolves a fresh line.
      gDialoguePageLines = @[]
      gDialoguePageChars = 0
      gDialogueCharsShown = 0
      gDialogueTypingTicks = 0
      gDialoguePages = @[]
      gDialoguePageIndex = 0
      gDialogueNpcIndex = -1
      emitSfx(sfxSelect)
