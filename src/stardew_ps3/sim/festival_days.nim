## Per-festival day mechanics: what each of the eight Data/Festivals days
## actually does once the Set-Up script hands control back.
##
## sim/festival.nim owns the calendar gates (is it a festival day, is the
## window open) and sim/event_commands runs the scripts. This module is the
## seam between them: it classifies a festival from its real Data/Festivals
## rows and reproduces the small, fully deterministic scoring rules the event
## engine would otherwise implement inline with Game1 state. Every rule cites
## the decompiled method it mirrors and takes plain data, so it is testable on
## the host without a map, a clock or a renderer.
##
## Pure simulation module: imports only std containers and ./rng.

import std/[sets, strutils]

import ./rng

type
  FestivalMechanic* = enum
    ## The interactive core a festival resolves to. fmScripted means the day
    ## is carried entirely by the event scripts (cutscenes, jellies, maze).
    fmScripted
    fmEggHunt          ## spring13: playerControl eggHunt
    fmIceFishing       ## winter8: playerControl iceFishing
    fmLuauSoup         ## summer11: ingredient pot + governor taste
    fmFlowerDance      ## spring24: dance-ask friendship check
    fmGrangeDisplay    ## fall16: nine-slot display judged by Lewis
    fmSecretSanta      ## winter25: gift exchange
    fmJellies          ## summer28: candle-boat cutscene
    fmSpiritEve        ## fall27: maze / prize chest

  FestivalDayPlan* = object
    ## One festival day resolved from its Data/Festivals row.
    id*: string
    displayName*: string
    locationName*: string
    startTime*, endTime*: int
    mechanic*: FestivalMechanic
    ## True when the row carries a mainEvent variant for this year: the
    ## host can hand the script to the VM after Set-Up.
    hasMainEvent*: bool
    ## NPC the mainEvent speaks through first ("" when it never speaks).
    host*: string
    ## Event.exitEvent's clock jump for this festival (Event.cs:4775-4781).
    exitTime*: int

  GrangeEntry* = object
    ## One of the nine Fair display slots (Event.judgeGrange,
    ## Event.cs:11911-11989). sellPrice is Object.sellToStorePrice(-1) as the
    ## caller resolves it from ObjectInformation; quality is 0..4.
    present*: bool
    quality*: int
    sellPrice*: int
    category*: int
    mayorShorts*: bool

  SoupIngredient* = object
    ## One item thrown into the Luau pot (Event.governorTaste,
    ## Event.cs:13394-13445). edibility is Object.edibility, price is
    ## Object.price, quality 0..4.
    quality*: int
    price*: int
    edibility*: int
    mayorShorts*: bool

  SoupVerdict* = object
    ## tier is the switchEvent governorReaction<tier> index: 6 = purple
    ## shorts, 5 = neutral, 4 best, 0 worst. friendshipDelta is the sum of
    ## the Town-wide friendship changes the taste applied.
    tier*: int
    friendshipDelta*: int

  DanceAnswer* = enum
    ## Event.answerDialogueQuestion "danceAsk" branches
    ## (Event.cs:12105-12158).
    daAccept
    daAcceptSpouse
    daDecline
    daHasPartner
    daMarried

const
  ## Event.cs:11913: judgeGrange starts at 14 before any item is scored.
  GrangeBaseScore = 14
  ## Event.cs:11985: at most six distinct category groups, five points each.
  GrangeMaxCategoryBonus = 30
  ## Event.cs:11987: every empty slot costs two points off the ideal nine.
  GrangeIdealSlots = 9
  ## Event.cs:13446-13449: multiplayer needs at least one ingredient per
  ## player; single player always satisfies it.
  SoupNeutralTier = 5
  ## Event.cs:13452: the egg-hunt winner threshold for one player.
  EggHuntWinScoreOnePlayer = 9
  ## Event.cs:13534: ice-fishing winner threshold.
  IceFishingWinScore = 5

proc festivalExitTime*(id: string): int =
  ## Event.exitEvent (Event.cs:4775-4781): Moonlight Jellies and Spirit's Eve
  ## fade out at 24:00, every other festival at 22:00.
  if id == "summer28" or id == "fall27": 2400 else: 2200

proc classifyMechanic*(id, playerControlSequence: string): FestivalMechanic =
  ## The playerControl sequence the script arms wins over the id: vanilla's
  ## sequences are the named minigames (Event.cs:11464-11630), so a festival
  ## that runs "eggHunt" is an egg hunt even if its id is new.
  case playerControlSequence
  of "eggHunt": return fmEggHunt
  of "iceFishing": return fmIceFishing
  else: discard
  case id
  of "spring13": fmEggHunt
  of "winter8": fmIceFishing
  of "summer11": fmLuauSoup
  of "spring24": fmFlowerDance
  of "fall16": fmGrangeDisplay
  of "winter25": fmSecretSanta
  of "summer28": fmJellies
  of "fall27": fmSpiritEve
  else: fmScripted

proc hostFromScript(script: string): string =
  ## First "speak <Name>" in a festival script. Lewis opens every ceremony,
  ## so this resolves the actor the host interaction should target.
  let parts = script.split('/')
  for part in parts:
    let tokens = part.splitWhitespace()
    if tokens.len >= 2 and tokens[0] == "speak":
      return tokens[1]
  ""

proc planFor*(id, displayName, locationName: string, startTime, endTime: int,
              setUp, mainEvent: string, year: int): FestivalDayPlan =
  ## Resolve one day. setUp/mainEvent are the year-selected variants (the
  ## caller uses content/festival_data.valueForYear), so the plan describes
  ## exactly what this year's scripts contain.
  var sequence = ""
  for part in setUp.split('/'):
    let tokens = part.splitWhitespace()
    if tokens.len >= 2 and tokens[0] == "playerControl":
      sequence = tokens[1]
      break
  result = FestivalDayPlan(
    id: id,
    displayName: displayName,
    locationName: locationName,
    startTime: startTime,
    endTime: endTime,
    mechanic: classifyMechanic(id, sequence),
    hasMainEvent: mainEvent.len > 0,
    host: hostFromScript(mainEvent),
    exitTime: festivalExitTime(id))
  if result.host.len == 0:
    result.host = hostFromScript(setUp)
  discard year

# --- Stardew Valley Fair ------------------------------------------------

proc grangeCategoryGroup(category: int): int =
  ## Event.judgeGrange's category switch (Event.cs:11936-11975). Returns the
  ## dictionary key used for the five-point diversity bonus, or 0 when the
  ## category contributes no group.
  case category
  of -75: -75
  of -79: -79
  of -18, -14, -6, -5: -5
  of -12, -2: -12
  of -4: -4
  of -81, -80, -27: -81
  of -7: -7
  of -26: -26
  else: 0

proc judgeGrange*(entries: openArray[GrangeEntry]): int =
  ## Event.judgeGrange (Event.cs:11911-11989) verbatim. Purple shorts
  ## short-circuit to -666 after the loop, exactly like vanilla.
  var score = GrangeBaseScore
  var groups = initHashSet[int]()
  var emptySlots = 0
  var shorts = false
  for entry in entries:
    if entry.present:
      if entry.mayorShorts:
        shorts = true
      score += entry.quality + 1
      let price = entry.sellPrice
      if price >= 20:
        inc score
      if price >= 90:
        inc score
      if price >= 200:
        inc score
      if price >= 300 and entry.quality < 2:
        inc score
      if price >= 400 and entry.quality < 1:
        inc score
      let group = grangeCategoryGroup(entry.category)
      if group != 0:
        groups.incl group
    else:
      inc emptySlots
  score += min(GrangeMaxCategoryBonus, groups.len * 5)
  score += GrangeIdealSlots - 2 * emptySlots
  if shorts: -666 else: score

proc grangePlayerIndex*(score: int): int =
  ## Event.interpretGrangeResults (Event.cs:12006-12027): the player is
  ## inserted in the standings at 0/1/2 by score or appended last. 0 means
  ## the player beat Pierre.
  if score >= 90: 0
  elif score >= 75: 1
  elif score >= 60: 2
  else: 3

# --- Luau ---------------------------------------------------------------

proc soupVerdict*(ingredients: openArray[SoupIngredient],
                  players = 1): SoupVerdict =
  ## Event.governorTaste (Event.cs:13394-13454). The pot's reaction is the
  ## worst tier among the ingredients, except that mayor's shorts force the
  ## purple-shorts reaction. Friendship deltas match each branch.
  var tier = SoupNeutralTier
  var delta = 0
  for item in ingredients:
    var itemTier = SoupNeutralTier
    var itemDelta = 0
    if item.mayorShorts:
      tier = 6
      break
    if (item.quality >= 2 and item.price >= 160) or
       (item.quality == 1 and item.price >= 300 and item.edibility > 10):
      itemTier = 4
      itemDelta = 120
    elif item.edibility >= 20 or item.price >= 100 or
         (item.price >= 70 and item.quality >= 1):
      itemTier = 3
      itemDelta = 60
    elif (item.price > 20 and item.edibility >= 10) or
         (item.price >= 40 and item.edibility >= 5):
      itemTier = 2
    elif item.edibility >= 0:
      itemTier = 1
      itemDelta = -50
    if item.edibility > -300 and item.edibility < 0:
      itemTier = 0
      itemDelta = -100
    if itemTier < tier:
      tier = itemTier
    delta += itemDelta
  # Less than one ingredient per player: the governor tastes an empty pot.
  if tier != 6 and ingredients.len < players:
    tier = SoupNeutralTier
  SoupVerdict(tier: tier, friendshipDelta: delta)

# --- Flower Dance -------------------------------------------------------

proc flowerDanceAnswer*(friendship: int, married, hasPartner,
                        isSpouse: bool): DanceAnswer =
  ## Event.answerDialogueQuestion "danceAsk" (Event.cs:12105-12158). A spouse
  ## always accepts; otherwise 1000 friendship points (four hearts), an
  ## unmarried NPC and a free dance slot are required.
  if isSpouse:
    daAcceptSpouse
  elif not hasPartner and friendship >= 1000 and not married:
    daAccept
  elif hasPartner:
    daHasPartner
  else:
    daDecline

# --- contests ----------------------------------------------------------

proc eggHuntThreshold*(players: int): int =
  ## Event.eggHuntWinner (Event.cs:13452-13460). Multiplayer lowers the bar.
  case players
  of 1: 9
  of 2: 6
  of 3: 5
  else: 4

proc eggHuntWon*(score: int, players = 1): bool =
  score >= eggHuntThreshold(players)

proc iceFishingWon*(score: int): bool =
  ## Event.iceFishingWinner (Event.cs:13534-13540).
  score >= IceFishingWinScore

# --- Feast of the Winter Star ------------------------------------------

proc pickWinterStarParticipant*(participants: seq[string],
                                rng: var CompatRandom,
                                ignore: HashSet[string] = initHashSet[string]()): string =
  ## Utility.GetRandomWinterStarParticipant -> GetRandomNpc
  ## (Utility.cs:6011-6047). The eligible list is filtered first, then
  ## `random.Next(list.Count)` draws one entry; an ineligible draw is removed
  ## and retried, but this port only passes eligible names, so the first draw
  ## always lands. Callers must supply the list in Data/Characters order.
  var pool: seq[string] = @[]
  for name in participants:
    if name notin ignore:
      pool.add name
  while pool.len > 0:
    let index = int(rng.nextInt(int32(pool.len)))
    return pool[index]
  ""

proc winterStarPair*(participants: seq[string], rng: var CompatRandom): tuple[recipient, santa: string] =
  ## Event sequence "christmas" (Event.cs:11637-11641): the recipient is drawn
  ## first, then the giver from the same RNG stream excluding the recipient.
  result.recipient = pickWinterStarParticipant(participants, rng)
  var ignore = initHashSet[string]()
  if result.recipient.len > 0:
    ignore.incl result.recipient
  result.santa = pickWinterStarParticipant(participants, rng, ignore)
  if result.santa.len == 0:
    result.santa = result.recipient
