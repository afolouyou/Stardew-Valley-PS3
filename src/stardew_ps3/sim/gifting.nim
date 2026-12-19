## Gift giving for the friendship MVP: taste, points, limits and item use.
##
## Pure presentation-free sim: no renderer, no save layer, no NPC front-end,
## no file IO. The caller owns the dialogue reaction and the persistence; the
## taste table comes from content/data (Data/NPCGiftTastes dump).
##
## Vanilla references:
##   NPC.cs:2383-2397     1 gift per day, 2 per week, except spouse/child,
##                        birthday (weekly) and Stardrop Tea (both)
##   NPC.cs:4899-4975     receiveGift: quality multiplier, x8 birthday,
##                        /2 spouse, points per taste, limit counters
##   NPC.cs:1393-1510     getGiftTasteForThisItem: Stardrop Tea, the NPC's
##                        own lists, Universal_* by category/tag, then the
##                        edibility/price fallbacks
##   Farmer.cs:5581-5595  changeFriendship clamps to [0, (hearts+1)*250-1]
##   DataLoader.cs:395-405  Data/NPCGiftTastes is a Dictionary<npc, string>

import std/[options, sets]

import ./gift_data
import ./marriage
import ./model
import ./items
import ./calendar

export gift_data

type
  GiftTaste* = enum
    ## The vanilla taste codes of getGiftTasteForThisItem (NPC.cs:1403+):
    ## love 0, like 2, dislike 4, hate 6, neutral 8, and Stardrop Tea 7.
    gtLove = 0
    gtLike = 2
    gtDislike = 4
    gtHate = 6
    gtStardropTea = 7
    gtNeutral = 8

  GiftRefusal* = enum
    ## Why a gift was not taken. grNone means it was.
    grNone
    grDailyLimit
    grWeeklyLimit
    grDivorced

  GiftOutcome* = object
    accepted*: bool
    taste*: GiftTaste
    points*: int          ## signed change before the max clamp
    newPoints*: int       ## friendship points after the clamp
    refusal*: GiftRefusal
    consumed*: bool       ## one unit was removed from the inventory

const
  ## changeFriendship clamps to (maxHearts + 1) * 250 - 1 (Farmer.cs:5583);
  ## the per-character ceiling now comes from marriage.maxFriendshipPoints
  ## (Utility.cs:2399-2422), this stays as the ordinary-villager default.
  FriendshipCap = VillagerFriendshipCap

  ## receiveGift point table (NPC.cs:4948-4974).
  GiftLovePoints* = 80
  GiftLikePoints* = 45
  GiftNeutralPoints* = 20
  GiftDislikePoints* = -20
  GiftHatePoints* = -40
  StardropTeaPoints* = 250
  StardropTeaCap* = 750
  BirthdayMultiplier* = 8

proc qualityFactor(quality: int): tuple[num, den: int] =
  ## Object.Quality multiplier (NPC.cs:4903-4913): 1 silver x1.1, 2 gold
  ## x1.25, 4 iridium x1.5, anything else x1.
  case quality
  of 1: (num: 11, den: 10)
  of 2: (num: 5, den: 4)
  of 4: (num: 3, den: 2)
  else: (num: 1, den: 1)

proc giftPoints*(taste: GiftTaste, quality = 0, birthday = false,
                 spouse = false): int =
  ## Points one gift awards, in vanilla's integer-truncating arithmetic:
  ## the x8 birthday multiplier applies to every taste, the spouse halves it,
  ## and the quality multiplier only to love/like (NPC.cs:4903-4974).
  var multNum = if birthday: BirthdayMultiplier else: 1
  var multDen = 1
  if spouse:
    multDen = 2
  let q = qualityFactor(quality)
  case taste
  of gtStardropTea:
    min(StardropTeaCap, StardropTeaPoints * multNum div multDen)
  of gtLove:
    GiftLovePoints * multNum * q.num div (multDen * q.den)
  of gtLike:
    GiftLikePoints * multNum * q.num div (multDen * q.den)
  of gtNeutral:
    GiftNeutralPoints * multNum div multDen
  of gtDislike:
    GiftDislikePoints * multNum div multDen
  of gtHate:
    GiftHatePoints * multNum div multDen

proc matchesToken(list: openArray[string], itemId: string, category: int,
                  tags: openArray[string]): bool =
  ## A token matches the item id ("66"), the numeric category ("-5") or one of
  ## the item's context tags ("book_item"), like CheckTaste /
  ## CheckTasteContextTags in NPC.cs:1393-1510.
  let cat = $category
  if itemId in list or cat in list:
    return true
  for tag in tags:
    if tag in list:
      return true
  false

proc tasteFor*(table: GiftTable, npcName: string, item: ItemStack,
               stardropTea = false,
               tags: openArray[string] = []): GiftTaste =
  ## getGiftTasteForThisItem (NPC.cs:1393-1510), MVP subset:
  ##   1. Stardrop Tea is always taste 7.
  ##   2. The NPC's own lists win over the universal ones: vanilla RETURNS
  ##      from the specific block, so a specific neutral beats a universal
  ##      love. Order love, hate, like, dislike, neutral (:1512-1538).
  ##   3. Universal_* lists by category or tag: love, hate, like, dislike,
  ##      then neutral (:1398-1445).
  ##   4. Still neutral: a negative-edibility item is hated and anything
  ##      cheaper than 20g is disliked (:1475-1486).
  ## Deferred: the Arch override, dwarfish/egg rules and per-item dialogue
  ## overrides; the port has no context-tag registry, so callers pass `tags`.
  if stardropTea:
    return gtStardropTea
  let specific = table.tastesFor(npcName)
  if matchesToken(specific.loves, item.itemId, item.category, tags):
    return gtLove
  if matchesToken(specific.hates, item.itemId, item.category, tags):
    return gtHate
  if matchesToken(specific.likes, item.itemId, item.category, tags):
    return gtLike
  if matchesToken(specific.dislikes, item.itemId, item.category, tags):
    return gtDislike
  if matchesToken(specific.neutral, item.itemId, item.category, tags):
    return gtNeutral
  let universal = table.universal
  var neutralMatched = false
  if matchesToken(universal.loves, item.itemId, item.category, tags):
    return gtLove
  if matchesToken(universal.hates, item.itemId, item.category, tags):
    return gtHate
  if matchesToken(universal.likes, item.itemId, item.category, tags):
    return gtLike
  if matchesToken(universal.dislikes, item.itemId, item.category, tags):
    return gtDislike
  if matchesToken(universal.neutral, item.itemId, item.category, tags):
    neutralMatched = true
  if not neutralMatched:
    if item.edibility != -300 and item.edibility < 0:
      return gtHate
    if item.price < 20:
      return gtDislike
  gtNeutral

proc qualifiedItemId*(item: ItemStack): string =
  ## Item.QualifiedItemId for the two giftable namespaces. Objects and big
  ## craftables are both "(O)" in 1.6 (Object.QualifiedItemId); other types
  ## keep the object prefix because only objects are gifted anyway.
  "(O)" & item.itemId

proc giftTasteTags*(taste: GiftTaste): seq[string] =
  ## The taste tags NPC.TryGetDialogueByGiftTaste probes, in order
  ## (NPC.cs:3975-3991): a specific tag first, then its positive/negative
  ## fallback.
  case taste
  of gtLove, gtStardropTea: @["Loved", "Positive"]
  of gtLike: @["Liked", "Positive"]
  of gtDislike: @["Disliked", "Negative"]
  of gtHate: @["Hated", "Negative"]
  of gtNeutral: @["Neutral", "Positive"]

proc giftReactionKeys*(taste: GiftTaste, itemId: string,
                       tags: openArray[string] = [],
                       birthday = false): seq[string] =
  ## Candidate dialogue keys of NPC.GetGiftReaction (NPC.cs:4993-5059), in
  ## vanilla lookup order: the exact item id, then per context tag each taste
  ## tag, then each context tag alone, then each taste tag, then the generic
  ## key. The caller returns the first key present in the NPC's dialogue
  ## sheet; no key means the taste-string fallback line.
  let prefix = if birthday: "AcceptBirthdayGift_" else: "AcceptGift_"
  result.add prefix & itemId
  let tasteTags = giftTasteTags(taste)
  for tag in tags:
    for tasteTag in tasteTags:
      result.add prefix & tasteTag & "_" & tag
  for tag in tags:
    result.add prefix & tag
  for tasteTag in tasteTags:
    result.add prefix & tasteTag
  result.add (if birthday: "AcceptBirthdayGift" else: "AcceptGift")

proc canReceiveGift*(friendship: FriendshipState, birthday = false,
                     stardropTea = false,
                     spouseOrChild = false): GiftRefusal =
  ## NPC.cs:2383-2397: at most two gifts a week unless the receiver is the
  ## spouse/a child, it is their birthday or the item is Stardrop Tea; at
  ## most one a day unless Stardrop Tea. A divorced NPC refuses after the
  ## weekly check and before the daily one (NPC.cs:2390-2396).
  if friendship.giftsThisWeek >= 2 and
     not (spouseOrChild or birthday or stardropTea):
    return grWeeklyLimit
  if friendship.status == friendDivorced:
    return grDivorced
  if friendship.giftsToday >= 1 and not stardropTea:
    return grDailyLimit
  grNone

proc receiveGift*(friendship: var FriendshipState, table: GiftTable,
                  npcName: string, item: ItemStack, quality = -1,
                  birthday = false, stardropTea = false,
                  spouse = false, datable = false,
                  bookFriendship = false,
                  today: Option[GameDate] = none(GameDate),
                  itemTags: openArray[string] = []): GiftOutcome =
  ## Applies one gift to a friendship entry: taste, limits, points and the
  ## daily/weekly counters. The item is not touched here (see giveGift);
  ## `stardropTea` gifts do not count against the limits (NPC.cs:4926-4931
  ## with updateGiftLimitInfo = false).
  ##
  ## The point grant goes through Farmer.changeFriendship semantics
  ## (Farmer.cs:5565-5595): Book_Friendship x1.1, spouse x0.66, and the clamp
  ## to Utility.GetMaximumHeartsForCharacter(n) - 8/10/14 hearts
  ## (Utility.cs:2399-2422). `spouse` here is the same flag the gift table
  ## already halves; both vanilla multipliers really do stack.
  result.taste = tasteFor(table, npcName, item, stardropTea, itemTags)
  result.refusal = canReceiveGift(friendship, birthday, stardropTea, spouse)
  if result.refusal != grNone:
    result.newPoints = friendship.points
    return
  result.accepted = true
  let effectiveQuality = if quality >= 0: quality else: item.quality
  let raw = giftPoints(result.taste, effectiveQuality, birthday, spouse)
  let scaled = changeFriendshipAmount(raw, spouse, bookFriendship)
  result.points = scaled
  result.newPoints = applyFriendshipChange(friendship, raw, datable, spouse,
                                           bookFriendship)
  if not stardropTea:
    inc friendship.giftsToday
    inc friendship.giftsThisWeek
    # receiveGift stamps LastGiftDate under updateGiftLimitInfo
    # (NPC.cs:4918-4924); the caller passes the current date.
    if today.isSome:
      friendship.lastGiftDate = today

proc refusalDialogueKey*(refusal: GiftRefusal): string =
  ## Dialogue key the host shows for a refused gift. Only the divorce branch
  ## has a dedicated key (NPC.cs:2392: RejectGift_Divorced, with the
  ## Strings\Characters:Divorced_gift fallback).
  if refusal == grDivorced: "RejectGift_Divorced" else: ""

# --- spouse interaction (NPC.checkAction) ----------------------------------
#
# The state-changing part of NPC.checkAction's spouse branch
# (NPC.cs:2560-2645), separated from the kiss animation and event timing.

const
  ## Mail flag that latches the one-time spouse stardrop (NPC.cs:2571).
  SpouseStardropMail* = "CF_Spouse"
  ## Friendship points needed for it (NPC.cs:2571).
  SpouseStardropPoints* = 3125
  ## Item the stardrop is delivered as (Object 434, NPC.cs:2574).
  SpouseStardropItemId* = "434"
  ## One kiss a day is worth 10 points (NPC.cs:2628).
  KissFriendshipPoints* = 10

type
  SpouseInteraction* = enum
    ## What talking to the spouse does, in vanilla's order.
    siNone
    siStardrop       # points >= 3125 and the mail flag is not set yet
    siKiss           # slept in bed, > 9 hearts, not kissed today
    siKissAlready    # same, but already kissed today (only an emote)

proc spouseInteraction*(friendship: FriendshipState,
                        mailReceived: HashSet[string],
                        sleptInBed: bool,
                        kissedToday: bool): SpouseInteraction =
  ## NPC.cs:2571-2645 reduced to state changes. The stardrop wins over the
  ## kiss and is granted once (mailReceived.Add returns true only the first
  ## time). A kiss needs the spouse to have slept in bed and more than nine
  ## hearts.
  if friendship.points >= SpouseStardropPoints and
     SpouseStardropMail notin mailReceived:
    return siStardrop
  if sleptInBed and friendship.points div 250 > 9:
    if kissedToday: return siKissAlready
    return siKiss
  siNone

proc applyKiss*(friendship: var FriendshipState, datable = false): int =
  ## The +10 of a first kiss that day (NPC.cs:2628-2633), through
  ## changeFriendship so the heart cap still applies.
  applyFriendshipChange(friendship, KissFriendshipPoints, datable)

proc spouseCheckAction*(friendship: var FriendshipState,
                        inventory: var Inventory,
                        mailReceived: var seq[string],
                        sleptInBed, kissedToday: bool,
                        datable = false): SpouseInteraction =
  ## Apply NPC.checkAction's spouse branch (NPC.cs:2560-2645): the one-time
  ## stardrop latches its mail flag and lands in the inventory, a first kiss
  ## of the day grants its ten points. The caller only runs this for the
  ## farmer's spouse. Returns what happened so the host can show the line.
  var mailSet = initHashSet[string]()
  for flag in mailReceived:
    mailSet.incl flag
  result = spouseInteraction(friendship, mailSet, sleptInBed, kissedToday)
  case result
  of siStardrop:
    mailReceived.add SpouseStardropMail
    # ItemRegistry.Create("(O)434"): the stardrop is a plain Object.
    discard inventory.add(ItemStack(itemType: "Object",
                                    itemId: SpouseStardropItemId,
                                    name: "Stardrop", stack: 1))
  of siKiss:
    discard applyKiss(friendship, datable)
  else:
    discard

proc consumeOne*(inventory: var Inventory, slot: int): bool =
  ## One unit from `slot`, clearing it at zero
  ## (Farmer.reduceActiveItemByOne, NPC.cs:2402).
  if slot < 0 or slot >= inventory.slots.len or inventory.slots[slot].isNone:
    return false
  var item = inventory.slots[slot].get
  dec item.stack
  inventory.slots[slot] =
    if item.stack > 0: some(item) else: none(ItemStack)
  true

proc giveGift*(friendship: var FriendshipState, inventory: var Inventory,
               slot: int, table: GiftTable, npcName: string,
               quality = -1, birthday = false, stardropTea = false,
               spouse = false, datable = false,
               bookFriendship = false,
               today: Option[GameDate] = none(GameDate),
               itemTags: openArray[string] = []): GiftOutcome =
  ## The whole action for one inventory slot: a gift that the NPC accepts is
  ## consumed by one unit; a refused one leaves the inventory untouched.
  ## `quality` < 0 uses the item's own quality field.
  if slot < 0 or slot >= inventory.slots.len or inventory.slots[slot].isNone:
    return
  let item = inventory.slots[slot].get
  result = receiveGift(friendship, table, npcName, item, quality,
                       birthday, stardropTea, spouse, datable, bookFriendship,
                       today, itemTags)
  if result.accepted:
    result.consumed = consumeOne(inventory, slot)
