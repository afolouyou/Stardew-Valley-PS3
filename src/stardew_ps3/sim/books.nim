## Reading books (Object.readBook, Object.cs:3356-3462).
##
## A book is an ordinary Object whose use action calls readBook. The method has
## four behaviours, checked in this order:
##   1. Skill books (`SkillBook_<n>`) grant 250 XP in skill n and return early
##      (:3381-3396); the last character of the id is the skill index.
##   2. A book already read (its stat counter is non-zero) grants 100 XP from a
##      `book_xp_<skill>` context tag, else 20 XP to all five skills
##      (:3397-3420). The two catalogues are exempt (:3398).
##   3. `Book_QueenOfSauce` learns every Data/TV/CookingChannel recipe
##      (:3441-3458); `PurpleBook` grants 250 XP to all five skills (:3423-3431).
##   4. Any other book increments its stat, shows "LearnedANewPower", records
##      `read_a_book` mail and checks the books-read achievement (:3432-3440).
##
## This module is pure (model + skills + stdlib). The host supplies the cooking
## channel table and displays the returned message.

import std/[sets, strutils, tables]
import ./[items, model, skills]

type
  BookReadKind* = enum
    bookReadIgnored        ## no effect (not a book, or bad skill book id)
    bookReadSkillBook      ## SkillBook_<n>: 250 XP in one skill
    bookReadAlreadyRead    ## re-read: 100 tag XP or 20 XP to every skill
    bookReadPurple         ## PurpleBook: 250 XP to every skill
    bookReadQueenOfSauce   ## cookbook: learn every cooking-channel recipe
    bookReadPower          ## stat++ and "learned a new power"

  XpGrant* = tuple[skill: SkillKind, amount: int]
  LevelUp* = tuple[skill: SkillKind, level: int]

  BookReadResult* = object
    kind*: BookReadKind
    xpGained*: seq[XpGrant]
    levelUps*: seq[LevelUp]
    message*: string
    learnedRecipes*: seq[string]
    statIncremented*: string
    mailAdded*: seq[string]
    achievementCheck*: bool

const
  SkillBookPrefix* = "SkillBook_"
  ## Books you can read again without the already-read branch (:3398).
  ReReadableBooks* = ["Book_PriceCatalogue", "Book_AnimalCatalogue"]
  XpPerSkillBook* = 250
  XpPerTagBook* = 100
  XpPerPurpleSkill* = 250
  XpPerRereadSkill* = 20
  SkillsPerReread* = 5
  ReadABookMail* = "read_a_book"

proc skillFromName*(name: string): SkillKind =
  ## Farmer.getSkillNumberFromName (Farmer.cs:7167-7179) for the five real
  ## skills; "luck" and unknown names map to skLuck (index 5 / -1, no XP).
  case name.toLowerAscii
  of "farming": skFarming
  of "fishing": skFishing
  of "foraging": skForaging
  of "mining": skMining
  of "combat": skCombat
  else: skLuck

proc skillBookIndex(itemId: string): int =
  ## `Convert.ToInt32(base.ItemId.Last())` (:3385); -1 when the suffix is not
  ## a digit so a malformed id is ignored instead of raising.
  if itemId.len == 0 or itemId[^1] notin {'0' .. '9'}:
    return -1
  int(itemId[^1]) - int('0')

proc bookXpTagSkill(tags: seq[string]): SkillKind =
  ## The first `book_xp_<skill>` context tag (:3404-3414).
  for tag in tags:
    if tag.toLowerAscii.startsWith("book_xp_"):
      let parts = tag.split('_')
      if parts.len >= 3:
        return skillFromName(parts[2])
  skLuck

proc grant(farmer: var FarmerState, result: var BookReadResult,
           skill: SkillKind, amount: int) =
  ## Farmer.gainExperience plus the book result bookkeeping.
  if skill == skLuck or amount <= 0:
    return
  let levels = farmer.gainExperience(skill, amount)
  result.xpGained.add (skill: skill, amount: amount)
  for level in levels:
    result.levelUps.add (skill: skill, level: level)

proc addMail(farmer: var FarmerState, result: var BookReadResult,
             mailId: string) =
  if mailId in farmer.mail.received:
    return
  farmer.mail.received.add mailId
  result.mailAdded.add mailId

proc readBook*(farmer: var FarmerState, item: ItemStack,
               cookingChannel: Table[string, string] =
                 initTable[string, string]()): BookReadResult =
  ## The whole Object.readBook (:3356-3462) for one used book.
  let itemId = item.itemId
  # 1. Skill books.
  if itemId.startsWith(SkillBookPrefix):
    let index = skillBookIndex(itemId)
    if index < 0 or index > 4:
      return BookReadResult(kind: bookReadIgnored)
    result.kind = bookReadSkillBook
    let skill = skillFromIndex(index)
    farmer.grant(result, skill, XpPerSkillBook)
    # Vanilla only shows the message when no level-up was queued, or on the
    # multi-level edge case (:3387-3395). The port queues only the 5/10
    # milestones, so it shows the message on the common no-level path.
    if result.levelUps.len == 0:
      result.message = "Your " & skill.skillName.toLowerAscii &
        " skill improved."
    return

  # 2. Already read (catalogues are exempt).
  if farmer.playerStats.getOrDefault(itemId) != 0 and
     itemId notin ReReadableBooks:
    result.kind = bookReadAlreadyRead
    farmer.addMail(result, ReadABookMail)
    let tagSkill = bookXpTagSkill(item.contextTags)
    if tagSkill != skLuck:
      farmer.grant(result, tagSkill, XpPerTagBook)
    else:
      for index in 0 ..< SkillsPerReread:
        farmer.grant(result, skillFromIndex(index), XpPerRereadSkill)
    return

  # 3. Cookbook and the Book of Stars.
  if itemId == "Book_QueenOfSauce":
    result.kind = bookReadQueenOfSauce
    for _, raw in cookingChannel:
      let slash = raw.find('/')
      let recipe = if slash >= 0: raw[0 ..< slash] else: raw
      if recipe.len == 0 or recipe in farmer.knownCookingRecipes:
        continue
      farmer.knownCookingRecipes.incl recipe
      result.learnedRecipes.add recipe
    farmer.playerStats[itemId] = farmer.playerStats.getOrDefault(itemId) + 1
    result.statIncremented = itemId
    result.message = "You learned " & $result.learnedRecipes.len &
      " new cooking recipes!"
    return
  if itemId == "PurpleBook":
    result.kind = bookReadPurple
    for index in 0 .. 4:
      farmer.grant(result, skillFromIndex(index), XpPerPurpleSkill)
    return

  # 4. Power books (and the catalogues, which fall through here every time).
  result.kind = bookReadPower
  farmer.playerStats[itemId] = farmer.playerStats.getOrDefault(itemId) + 1
  result.statIncremented = itemId
  result.message = "You learned a new power!"
  farmer.addMail(result, ReadABookMail)
  result.achievementCheck = true
