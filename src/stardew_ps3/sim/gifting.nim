## Gift giving for the friendship MVP: taste, points, limits and item use.
##
## Pure presentation-free sim: no renderer, no save layer, no NPC front-end.
## The caller owns the dialogue reaction and the persistence.
##
## Vanilla references:
##   NPC.cs:2383-2397     1 gift per day, 2 per week, except spouse/child,
##                        birthday (weekly) and Stardrop Tea (both)
##   NPC.cs:4899-4975     receiveGift: quality multiplier, x8 birthday,
##                        /2 spouse, points per taste, limit counters
##   NPC.cs:1390-1417     getGiftTasteForThisItem: Stardrop Tea, universal
##                        lists by category, then per-NPC item/category
##   Farmer.cs:5581-5595  changeFriendship clamps to [0, (hearts+1)*250-1]
##   DataLoader.cs:395-405  Data/NPCGiftTastes is a Dictionary<npc, string>
##
## The taste table here is FIXED: assetdump does not emit
## Data/NPCGiftTastes yet (task #1 of the friendship plan). When it does,
## replace `fixtureTastes` with the loaded table; the lookup and the point
## rules do not change.

import std/options

import ./model
import ./items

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

  GiftTastes* = object
    ## One NPC's taste lists. Tokens are item ids ("66") or category numbers
    ## ("-5"), exactly like the slash-separated groups of Data/NPCGiftTastes
    ## (order love/like/dislike/hate/neutral, DataLoader.cs:399-405).
    loves*, likes*, dislikes*, hates*: seq[string]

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
  ## changeFriendship clamps to (maxHearts + 1) * 250 - 1 for ordinary
  ## villagers (Farmer.cs:5589). Private to avoid clashing with
  ## dialogue.MaxFriendshipPoints, which is the same 2749.
  FriendshipCap = 2749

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

proc containsToken(list: openArray[string], itemId: string,
                   category: int): bool =
  ## A token matches the item id ("66") or the category ("-5"), like
  ## ArgUtility.SplitBySpace(...).Contains(value) in NPC.cs:1398-1417.
  let cat = $category
  itemId in list or cat in list

proc tasteFor*(tastes: GiftTastes, itemId: string, category: int,
               stardropTea = false): GiftTaste =
  ## getGiftTasteForThisItem (NPC.cs:1393-1417): Stardrop Tea first, then the
  ## NPC's own lists (love, like, dislike, hate), then neutral. The port has no
  ## context-tag universal table yet (out of the MVP), so `tastes` carries only
  ## the per-NPC lists.
  if stardropTea:
    return gtStardropTea
  if containsToken(tastes.loves, itemId, category):
    gtLove
  elif containsToken(tastes.likes, itemId, category):
    gtLike
  elif containsToken(tastes.dislikes, itemId, category):
    gtDislike
  elif containsToken(tastes.hates, itemId, category):
    gtHate
  else:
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

proc receiveGift*(friendship: var FriendshipState, tastes: GiftTastes,
                  itemId: string, category = 0, quality = 0,
                  birthday = false, stardropTea = false,
                  spouse = false): GiftOutcome =
  ## Applies one gift to a friendship entry: taste, limits, points clamped to
  ## [0, MaxFriendshipPoints] and the daily/weekly counters. The item is not
  ## touched here (see giveGift); `stardropTea` gifts do not count against the
  ## limits (NPC.cs:4926-4931 with updateGiftLimitInfo = false).
  result.taste = tasteFor(tastes, itemId, category, stardropTea)
  result.refusal = canReceiveGift(friendship, birthday, stardropTea, spouse)
  if result.refusal != grNone:
    result.newPoints = friendship.points
    return
  result.accepted = true
  result.points = giftPoints(result.taste, quality, birthday, spouse)
  friendship.points =
    max(0, min(friendship.points + result.points, FriendshipCap))
  result.newPoints = friendship.points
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
               slot: int, tastes: GiftTastes, quality = -1,
               birthday = false, stardropTea = false,
               spouse = false): GiftOutcome =
  ## The whole action for one inventory slot: a gift that the NPC accepts is
  ## consumed by one unit; a refused one leaves the inventory untouched.
  ## `quality` < 0 uses the item's own quality field.
  if slot < 0 or slot >= inventory.slots.len or inventory.slots[slot].isNone:
    return
  let item = inventory.slots[slot].get
  let effectiveQuality = if quality >= 0: quality else: item.quality
  result = receiveGift(friendship, tastes, item.itemId, item.category,
                       effectiveQuality, birthday, stardropTea, spouse)
  if result.accepted:
    result.consumed = consumeOne(inventory, slot)

# --- fixed taste table (stand-in for Data/NPCGiftTastes) -------------------

const
  ## Fixture table until assetdump emits Data/NPCGiftTastes (friendship plan
  ## task #1). Tokens are item ids or category numbers; the values only pin the
  ## LOOKUP rules in the host tests, they are not a fidelity claim.
  FixtureTastes* = [
    ("Abigail", GiftTastes(loves: @["66", "276"], likes: @["24", "-5"],
                           dislikes: @["80"], hates: @["283"])),
    ("Lewis", GiftTastes(loves: @["72"], likes: @["24"],
                         dislikes: @["168"], hates: @["169"]))]

proc fixtureTastesFor*(npcName: string): GiftTastes =
  ## The fixture entry for `npcName`, or empty lists (everything neutral).
  for (name, tastes) in FixtureTastes:
    if name == npcName:
      return tastes
  GiftTastes()
