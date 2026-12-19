## Children of the farmer: pregnancy/adoption eligibility, birth and aging.
##
## Pure simulation module: no render, platform, content or save_xml imports.
## The save layer types the FarmHouse <characters> entries into
## model.ChildState; this module owns the vanilla rules that advance them.
##
## Vanilla references (1.6.15 decompilation):
##   Child.cs:322-336       dayUpdate: daysOld += 1; age 1 at 13, 2 at 27,
##                          3 at 55 days.
##   Child.cs:15-25         newborn=0, baby=1, crawler=2, toddler=3.
##   Child.cs:348-356       a crawler/toddler walks to a random open house tile.
##   Child.cs:382-395       isInCrib: tile (30..32, 13..14).
##   NPC.cs:6335-6355       checkToSeeIfCanGetPregnant: crib, upgrade >= 2,
##                          no pending birth, 10 hearts, 7 days married, and
##                          the first child older than 2 before a second.
##   Utility.cs:4745-4780   pickPersonalFarmEvent: 5% question chance when the
##                          spouse can get pregnant, +14 days to the birth date.
##   FarmerTeam.cs:1450-1456  NextBirthingDate = today + 14 on acceptance.
##   BirthingEvent.cs:24-30, :110-160  first child's gender is random, the
##                          second is the opposite; dark skin chance is
##                          0.5 per dark-skinned parent; birth clears
##                          NextBirthingDate.
##   NPC.cs:6306-6320       isAdoptionSpouse: same-gender couple (or the
##                          SpouseAdopts data query) adopts instead of giving
##                          birth.

import std/[options, strutils, tables]
import ./[calendar, marriage, model, rng]

const
  ## Child.cs:15-25.
  ChildNewborn* = 0
  ChildBaby* = 1
  ChildCrawler* = 2
  ChildToddler* = 3

  ## Child.cs:322-336 age thresholds in daysOld.
  BabyDays* = 13
  CrawlerDays* = 27
  ToddlerDays* = 55

  ## FarmerTeam.cs:1453: birth date is two weeks after the question.
  DaysUntilBirth* = 14

  ## FarmHouse tile rectangle where a newborn sleeps (Child.cs:382-395).
  CribMinX* = 30
  CribMaxX* = 32
  CribMinY* = 13
  CribMaxY* = 14

  ## Utility.pickPersonalFarmEvent question chance (Utility.cs:4770).
  ChildQuestionChance* = 0.05
  ## Max children (NPC.cs:6345-6351, two-child cap).
  MaxChildren* = 2

type
  ChildStage* = enum
    csNewborn = "newborn"
    csBaby = "baby"
    csCrawler = "crawler"
    csToddler = "toddler"

proc stageFor*(daysOld: int): ChildStage =
  ## Child.ageUpdate thresholds (Child.cs:322-336).
  if daysOld >= ToddlerDays:
    csToddler
  elif daysOld >= CrawlerDays:
    csCrawler
  elif daysOld >= BabyDays:
    csBaby
  else:
    csNewborn

proc stageAge*(stage: ChildStage): int =
  ## NPC.Age value stored in the save for a stage (Child.cs:15-25).
  case stage
  of csNewborn: ChildNewborn
  of csBaby: ChildBaby
  of csCrawler: ChildCrawler
  of csToddler: ChildToddler

proc isInCrib*(tileX, tileY: int): bool =
  ## Child.isInCrib (Child.cs:382-395).
  tileX >= CribMinX and tileX <= CribMaxX and
    tileY >= CribMinY and tileY <= CribMaxY

proc dayUpdate*(children: var seq[ChildState]): seq[int] =
  ## Advance every child one day (Child.cs:322-336). Returns the indices whose
  ## age stage increased so the caller can play the milestone notice.
  result = @[]
  for i, child in children.mpairs:
    let before = child.ageStage
    inc child.daysOld
    child.ageStage = stageAge(stageFor(child.daysOld))
    if child.ageStage > before:
      result.add i

proc genderForBirth*(children: openArray[ChildState],
                     rng: var CompatRandom): bool =
  ## BirthingEvent.setUp (BirthingEvent.cs:24-30): the first child's gender is
  ## a coin flip, the second is the opposite of the first. Returns isMale.
  if children.len == 0:
    return rng.nextBool()
  children[0].isMale == false

proc darkSkinChance*(farmerDark, spouseDark: bool): float64 =
  ## BirthingEvent.tickUpdate (BirthingEvent.cs:110-116): 0.5 per parent with
  ## dark skin, then one NextBool(chance) draw.
  0.5 * float64(ord(farmerDark) + ord(spouseDark))

proc canAskForChild*(state: GameSave, spouseHearts: int): bool =
  ## NPC.canGetPregnant (NPC.cs:6335-6355) for a loaded save. A pending birth
  ## date blocks the question, exactly like DaysUntilBirthing < 0 failing the
  ## vanilla gate.
  let friendship = state.friendships.getOrDefault(state.farmer.spouse)
  let pending = friendship.nextBirthingDate.isSome
  var ages: seq[int]
  for child in state.farmer.children:
    ages.add child.ageStage
  marriage.canHaveChild(daysMarried(friendship.weddingDate, state.date),
                        spouseHearts, state.farmer.houseUpgradeLevel,
                        state.farmer.cribStyle, ages, pending)

proc isAdoptionSpouse*(sameGender, spouseAdopts: bool): bool =
  ## NPC.isAdoptionSpouse (NPC.cs:6306-6320): the SpouseAdopts data query can
  ## force adoption; otherwise the couple adopts when both are the same gender.
  spouseAdopts or sameGender

proc questionRoll*(state: GameSave, rng: var CompatRandom,
                   inHome: bool, spouseHearts: int): bool =
  ## Utility.pickPersonalFarmEvent (Utility.cs:4745-4780): only at home, only
  ## when the spouse can get pregnant, and only on a 5% NextDouble. The caller
  ## then shows the pregnancy/adoption question dialogue.
  if not inHome or not canAskForChild(state, spouseHearts):
    return false
  rng.nextDouble() < ChildQuestionChance

proc scheduleBirth*(state: var GameSave, today: GameDate) =
  ## FarmerTeam.cs:1450-1456: accepting the baby question sets
  ## NextBirthingDate = today + 14.
  if state.farmer.spouse.len == 0:
    return
  var date = today
  for _ in 0 ..< DaysUntilBirth:
    date.advanceDay()
  var friendship = state.friendships.getOrDefault(state.farmer.spouse)
  friendship.nextBirthingDate = some(date)
  state.friendships[state.farmer.spouse] = friendship

proc birthDue*(state: GameSave): bool =
  ## DaysUntilBirthing <= 0 with a date set (Utility.cs:4748).
  if state.farmer.spouse.len == 0:
    return false
  let friendship = state.friendships.getOrDefault(state.farmer.spouse)
  friendship.nextBirthingDate.isSome and
    daysUntilBirthing(friendship.nextBirthingDate, state.date) <= 0

proc childQuestionText*(spouseName: string, adoption: bool): string =
  ## Prompt shown by QuestionEvent(1) (QuestionEvent.cs:31-49). Vanilla loads
  ## Strings\Events:HaveBabyQuestion(_Adoption); that asset is not staged, so
  ## this is plain port text with the same meaning.
  let who = if spouseName.len > 0: spouseName else: "your spouse"
  if adoption:
    "Would you like to adopt a child with " & who & "?"
  else:
    "Would you like to have a child with " & who & "?"

proc answerChildQuestion*(state: var GameSave, accepted: bool,
                          today: GameDate): bool =
  ## QuestionEvent.answerPregnancyQuestion (QuestionEvent.cs:104-111): Yes
  ## sets NextBirthingDate = today + 14, No changes nothing. Returns whether a
  ## birth was scheduled.
  if not accepted:
    return false
  scheduleBirth(state, today)
  true

proc wanderChild*(child: var ChildState, rng: var CompatRandom,
                  passable: proc(tx, ty: int): bool,
                  minX, maxX, minY, maxY: int): bool =
  ## One bounded step for a crawler/toddler (Child.cs:348-356 walks to a
  ## random open house tile). Newborn/baby stay in the crib.
  if child.ageStage < ChildCrawler:
    return false
  const dx = [0, 1, 0, -1]
  const dy = [-1, 0, 1, 0]
  let dir = int(rng.nextInt(4))
  let nx = int(child.positionX / 64.0) + dx[dir]
  let ny = int(child.positionY / 64.0) + dy[dir]
  if nx < minX or nx > maxX or ny < minY or ny > maxY:
    return false
  if not passable(nx, ny):
    return false
  child.positionX = float32(nx * 64)
  child.positionY = float32(ny * 64)
  true

proc childSpriteKey*(child: ChildState): string =
  ## Texture name Child.reloadSprite picks for this stage
  ## (Child.cs:107-131): Toddler<"_girl">[_dark] once walking, otherwise
  ## Baby[_dark]. The port has no Kids atlas yet, so the host uses this key to
  ## choose a documented fallback and can bind the real sheet later.
  if child.ageStage >= ChildCrawler:
    "Toddler" & (if child.isMale: "" else: "_girl") &
      (if child.darkSkinned: "_dark" else: "")
  else:
    "Baby" & (if child.darkSkinned: "_dark" else: "")

proc birthChild*(state: var GameSave, rng: var CompatRandom,
                 childName: string, farmerDark = false): bool =
  ## BirthingEvent's state change: append the baby to the FarmHouse children,
  ## clear the pending date and return whether one was born. The naming menu and
  ## the morning fade belong to the host; this is the deterministic core.
  if not birthDue(state):
    return false
  let isMale = genderForBirth(state.farmer.children, rng)
  # The spouse's skin tone lives in content/Characters data, not the save; the
  # host can pass it through the farmerDark flag when it has loaded the NPC.
  let dark = rng.nextBool(darkSkinChance(farmerDark, false))
  var name = childName.strip
  if name.len == 0:
    name = if isMale: "Baby" else: "Baby"
  state.farmer.children.add ChildState(
    name: name,
    daysOld: 0,
    ageStage: ChildNewborn,
    isMale: isMale,
    darkSkinned: dark,
    idOfParent: 0,
    positionX: 16.0 * 64.0,
    positionY: 4.0 * 64.0 - 24.0)
  var friendship = state.friendships.getOrDefault(state.farmer.spouse)
  friendship.nextBirthingDate = none(GameDate)
  state.friendships[state.farmer.spouse] = friendship
  true
