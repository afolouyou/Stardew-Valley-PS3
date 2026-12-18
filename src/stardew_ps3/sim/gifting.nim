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

import std/options

import ./gift_data
import ./marriage
import ./model
import ./items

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

proc canReceiveGift*(friendship: FriendshipState, birthday = false,
                     stardropTea = false,
                     spouseOrChild = false): GiftRefusal =
  ## NPC.cs:2383-2397: at most two gifts a week unless the receiver is the
  ## spouse/a child, it is their birthday or the item is Stardrop Tea; at
  ## most one a day unless Stardrop Tea.
  if friendship.giftsThisWeek >= 2 and
     not (spouseOrChild or birthday or stardropTea):
    return grWeeklyLimit
  if friendship.giftsToday >= 1 and not stardropTea:
    return grDailyLimit
  grNone

proc receiveGift*(friendship: var FriendshipState, table: GiftTable,
                  npcName: string, item: ItemStack, quality = -1,
                  birthday = false, stardropTea = false,
                  spouse = false, datable = false,
                  bookFriendship = false): GiftOutcome =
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
  result.taste = tasteFor(table, npcName, item, stardropTea)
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
               bookFriendship = false): GiftOutcome =
  ## The whole action for one inventory slot: a gift that the NPC accepts is
  ## consumed by one unit; a refused one leaves the inventory untouched.
  ## `quality` < 0 uses the item's own quality field.
  if slot < 0 or slot >= inventory.slots.len or inventory.slots[slot].isNone:
    return
  let item = inventory.slots[slot].get
  result = receiveGift(friendship, table, npcName, item, quality,
                       birthday, stardropTea, spouse, datable, bookFriendship)
  if result.accepted:
    result.consumed = consumeOne(inventory, slot)
