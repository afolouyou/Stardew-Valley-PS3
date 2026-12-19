## Pure Community Center and Joja-route state.
##
## Bundles are the six Community Center rooms plus the abandoned Joja Mart
## (CommunityCenter.cs:1238-1249). Data/Bundles rows are keyed
## "AreaName/index" and hold seven '/'-separated fields
## (Bundle.cs:15-41); ingredients are space-separated triples
## "itemId stack quality" (Bundle.cs:76-140).
##
## The save splits this state across two places: bundles/bundleRewards live in
## NetWorldState and are serialized through the CommunityCenter location's
## [XmlElement] properties (CommunityCenter.cs:103-107), while
## warehouse/areasComplete/numberOfStarsOnPlaque are location net fields
## (CommunityCenter.cs:42-51, :173). save_xml owns that mapping; this module
## only holds the pure values and rules.

import std/[algorithm, strutils, tables]
import ./[items, progression]

const
  CommunityAreaCount* = 6
  ## JojaMart.JojaMembershipPrice (JojaMart.cs:10).
  JojaMembershipPrice* = 5000
  ## JojaCDMenu.getPriceFromButtonNumber, indexed by button
  ## (JojaCDMenu.cs:166-176): Vault, Boiler Room, Crafts Room, Pantry,
  ## Fish Tank. Total 135000, or 140000 with the membership.
  JojaCdPrices* = [40000, 15000, 25000, 35000, 20000]

type
  BundleIngredient* = object
    ## BundleIngredientDescription: id may be a qualified item id or a
    ## negative category id (Bundle.cs:221-249).
    itemId*: string
    stack*: int
    quality*: int

  BundleDef* = object
    index*: int
    area*: int
    name*: string
    reward*: string
    ingredients*: seq[BundleIngredient]
    color*: int
    slots*: int
    sprite*: string
    displayName*: string

  CommunityCenterState* = object
    ## Typed view of the CC location's saved bundle state.
    bundles*: Table[int, seq[bool]]
    bundleRewards*: Table[int, bool]
    areasComplete*: array[CommunityAreaCount, bool]
    stars*: int
    warehouse*: bool

  BundleDeposit* = object
    accepted*: bool
    ingredientIndex*: int
    consumed*: int
    bundleCompleted*: bool
    areaCompleted*: bool
    areaRewardMail*: string
    reward*: string
    ## Money-bundle purchase (Vault) only: the charged price, or the reason
    ## the purchase was refused.
    price*: int
    noMoney*: bool

  JojaPurchase* = object
    ok*: bool
    noMoney*: bool
    alreadyOwned*: bool
    price*: int
    removeQuestId*: string

  CommunityCenterMap* = enum
    ## The three staged map variants (CommunityCenter.updateMap /
    ## TransferDataFromSavedLocation, CommunityCenter.cs:508-529).
    ccmRuins
    ccmRefurbished
    ccmJoja

const
  ## getNotePosition (CommunityCenter.cs:234-245), indexed by area. Area 6
  ## (Abandoned Joja Mart) has no note in the Community Center map.
  JunimoNotePositions*: array[7, tuple[x, y: int]] =
    [(14, 5), (14, 23), (40, 10), (63, 14), (55, 6), (46, 11), (0, 0)]
  ## getAreaBounds (CommunityCenter.cs:646-660), areas 0..5.
  CommunityAreaBounds*: array[CommunityAreaCount,
                              tuple[x, y, w, h: int]] =
    [(0, 0, 22, 11), (0, 12, 21, 17), (35, 4, 9, 9), (52, 9, 16, 12),
     (45, 0, 15, 9), (22, 13, 28, 9)]

proc areaName*(area: int): string =
  ## CommunityCenter.getAreaNameFromNumber (CommunityCenter.cs:1238-1249).
  case area
  of 3: "Boiler Room"
  of 5: "Bulletin Board"
  of 1: "Crafts Room"
  of 2: "Fish Tank"
  of 0: "Pantry"
  of 4: "Vault"
  of 6: "Abandoned Joja Mart"
  else: ""

proc areaFromName*(name: string): int =
  ## CommunityCenter.getAreaNumberFromName (CommunityCenter.cs:205-231).
  for area in 0 .. 6:
    if areaName(area) == name:
      return area
  -1

proc areaRewardMail*(area: int): string =
  ## CommunityCenter.doAreaCompleteReward (CommunityCenter.cs:721-751).
  ## The Bulletin Board also queues its thank-you letter.
  case area
  of 3: "ccBoilerRoom"
  of 0: "ccPantry"
  of 2: "ccFishTank"
  of 4: "ccVault"
  of 5: "ccBulletin"
  of 1: "ccCraftsRoom"
  else: ""

proc parseBundle*(key, value: string): BundleDef =
  ## One Data/Bundles row. The key is "AreaName/index"
  ## (CommunityCenter.cs:198-201); the value has seven fields
  ## (Bundle.cs:37-41, :76-140).
  let keyParts = key.split('/')
  if keyParts.len >= 2:
    result.area = areaFromName(keyParts[0])
    try:
      result.index = parseInt(keyParts[1])
    except ValueError:
      result.index = -1
  let fields = value.split('/')
  template field(index: int, default = ""): string =
    (if index < fields.len: fields[index] else: default)
  result.name = field(0)
  result.reward = field(1)
  result.color = 0
  try:
    result.color = parseInt(field(3, "0"))
  except ValueError:
    discard
  result.sprite = field(5)
  result.displayName = field(6)
  let rawIngredients = field(2).splitWhitespace()
  var i = 0
  while i + 2 < rawIngredients.len:
    var ingredient = BundleIngredient(itemId: rawIngredients[i], stack: 1)
    try:
      ingredient.stack = parseInt(rawIngredients[i + 1])
      ingredient.quality = parseInt(rawIngredients[i + 2])
    except ValueError:
      ingredient.stack = 1
    result.ingredients.add ingredient
    i += 3
  result.slots = result.ingredients.len
  try:
    if field(4).len > 0:
      result.slots = parseInt(field(4))
  except ValueError:
    discard

proc parseBundles*(rows: Table[string, string]): Table[int, BundleDef] =
  ## Parses every Data/Bundles row, keyed by bundle index.
  result = initTable[int, BundleDef]()
  for key, value in rows:
    let bundle = parseBundle(key, value)
    if bundle.index >= 0:
      result[bundle.index] = bundle

proc initCommunityCenter*(): CommunityCenterState =
  result.bundles = initTable[int, seq[bool]]()
  result.bundleRewards = initTable[int, bool]()

proc cloneCommunityCenter*(state: CommunityCenterState): CommunityCenterState =
  ## Deep copy for SaveDocument.initialState: Table/seq assignment shares the
  ## backing store, so in-place donation would corrupt the round-trip baseline.
  result.areasComplete = state.areasComplete
  result.stars = state.stars
  result.warehouse = state.warehouse
  result.bundles = initTable[int, seq[bool]]()
  for index, slots in state.bundles:
    var copy = newSeq[bool](slots.len)
    for i, slot in slots:
      copy[i] = slot
    result.bundles[index] = copy
  result.bundleRewards = initTable[int, bool]()
  for index, pending in state.bundleRewards:
    result.bundleRewards[index] = pending

proc initBundleState*(state: var CommunityCenterState,
                      definitions: Table[int, BundleDef]) =
  ## Creates one false slot per ingredient for every definition, keeping any
  ## saved true values already loaded.
  for index, definition in definitions:
    var slots = state.bundles.getOrDefault(index)
    if slots.len == 0:
      slots = newSeq[bool](definition.ingredients.len)
    state.bundles[index] = slots

proc bundleComplete*(state: CommunityCenterState, index: int): bool =
  ## CommunityCenter.numberOfCompleteBundles: a bundle is complete only when
  ## every bool in its array is true (CommunityCenter.cs:292-309).
  let slots = state.bundles.getOrDefault(index)
  if slots.len == 0:
    return false
  for slot in slots:
    if not slot:
      return false
  true

proc areaComplete*(state: CommunityCenterState, area: int): bool =
  ## Uses the saved area flags; areasComplete is the authority
  ## (CommunityCenter.cs:48, :846-858).
  if area < 0 or area >= CommunityAreaCount:
    return false
  state.areasComplete[area]

proc bundleAreaComplete*(state: CommunityCenterState,
                         definitions: Table[int, BundleDef],
                         area: int): bool =
  var found = false
  for index, definition in definitions:
    if definition.area != area:
      continue
    found = true
    if not state.bundleComplete(index):
      return false
  found

proc recomputeStars*(state: var CommunityCenterState) =
  ## CommunityCenter.resetSharedState recounts the plaque from areasComplete
  ## (CommunityCenter.cs:550-557).
  var stars = 0
  for complete in state.areasComplete:
    if complete:
      inc stars
  state.stars = stars

proc canAccept*(definition: BundleDef, ingredientIndex: int,
                item: ItemStack, completed: bool): bool =
  ## Bundle.IsValidItemForThisIngredientDescription +
  ## canAcceptThisItem's stack test (Bundle.cs:221-278).
  if completed or ingredientIndex < 0 or
     ingredientIndex >= definition.ingredients.len:
    return false
  let ingredient = definition.ingredients[ingredientIndex]
  # The Vault's "-1" rows are money, not an item (JunimoNoteMenu.cs:516-523
  # charges them through the purchase button); no held item ever matches.
  if ingredient.itemId == "-1":
    return false
  if ingredient.quality > item.quality:
    return false
  if ingredient.stack > item.stack:
    return false
  itemIdMatches(ingredient.itemId, item.itemId, item.category)

proc firstAcceptableIngredient*(definition: BundleDef,
                                item: ItemStack): int =
  for index in 0 ..< definition.ingredients.len:
    if definition.canAccept(index, item, false):
      return index
  -1

proc deposit*(state: var CommunityCenterState, definitions: Table[int, BundleDef],
              bundleIndex: int, item: var ItemStack): BundleDeposit =
  ## Bundle.tryToDepositThisItem (Bundle.cs:280-347) plus the completion
  ## branch of JunimoNoteMenu.checkIfBundleIsComplete
  ## (JunimoNoteMenu.cs:1078-1117).
  if not definitions.hasKey(bundleIndex):
    return
  let definition = definitions[bundleIndex]
  var slots = state.bundles.getOrDefault(bundleIndex)
  if slots.len == 0:
    slots = newSeq[bool](definition.ingredients.len)
  for index, ingredient in definition.ingredients:
    if index < slots.len and slots[index]:
      continue
    if not definition.canAccept(index, item, index < slots.len and slots[index]):
      continue
    result.accepted = true
    result.ingredientIndex = index
    result.consumed = min(ingredient.stack, item.stack)
    item.stack -= result.consumed
    if index < slots.len:
      slots[index] = true
    state.bundles[bundleIndex] = slots
    if state.bundleComplete(bundleIndex):
      result.bundleCompleted = true
      result.reward = definition.reward
      state.bundleRewards[bundleIndex] = true
      if state.bundleAreaComplete(definitions, definition.area):
        # areasComplete only has the six Community Center rooms; area 6 (the
        # Abandoned Joja Mart) is handled by its own cutscene
        # (JunimoNoteMenu.cs:1108-1117), so never index past the array.
        if definition.area >= 0 and definition.area < CommunityAreaCount:
          state.areasComplete[definition.area] = true
          result.areaCompleted = true
          result.areaRewardMail = areaRewardMail(definition.area)
          state.recomputeStars()
    return

proc collectBundleReward*(state: var CommunityCenterState,
                          definitions: Table[int, BundleDef],
                          bundleIndex: int): string =
  ## JunimoNoteMenu.rewardGrabbed (JunimoNoteMenu.cs:1122-1126): taking the
  ## reward clears the pending flag and hands the reward string to the menu.
  if not state.bundleRewards.getOrDefault(bundleIndex):
    return ""
  state.bundleRewards[bundleIndex] = false
  definitions.getOrDefault(bundleIndex).reward

proc jojaMember*(mail: MailState): bool =
  ## Joja membership is a mail flag queued with no letter
  ## (JojaMart.cs:44-48).
  mail.hasOrWillReceiveMail("JojaMember")

proc signUpForJoja*(state: var CommunityCenterState, mail: var MailState,
                    money: var int64): JojaPurchase =
  ## JojaMart.answerDialogue "JojaSignUp_Yes" (JojaMart.cs:40-53): pay 5000,
  ## queue JojaMember with no letter and remove quest 26.
  result.price = JojaMembershipPrice
  if jojaMember(mail):
    result.alreadyOwned = true
    return
  if money < JojaMembershipPrice:
    result.noMoney = true
    return
  money -= JojaMembershipPrice
  discard mail.addMailForTomorrow("JojaMember", noLetter = true)
  state.warehouse = true
  result.ok = true
  result.removeQuestId = "26"

proc jojaCdMails*(button: int): (string, string) =
  ## JojaCDMenu checkbox order (JojaCDMenu.cs:112-140).
  case button
  of 0: ("jojaVault", "ccVault")
  of 1: ("jojaBoilerRoom", "ccBoilerRoom")
  of 2: ("jojaCraftsRoom", "ccCraftsRoom")
  of 3: ("jojaPantry", "ccPantry")
  of 4: ("jojaFishTank", "ccFishTank")
  else: ("", "")

proc jojaCdOwned*(mail: MailState, button: int): bool =
  ## The menu's checkbox becomes "complete" for the session; after a reload
  ## the queued jojaX mail is what records the purchase
  ## (JojaCDMenu.cs:112-140).
  let (jojaMail, ccMail) = jojaCdMails(button)
  jojaMail.len > 0 and
    (mail.hasOrWillReceiveMail(jojaMail) or mail.hasOrWillReceiveMail(ccMail))

proc buyJojaCd*(state: var CommunityCenterState, mail: var MailState,
                money: var int64, button: int): JojaPurchase =
  ## JojaCDMenu.receiveLeftClick's purchase branch
  ## (JojaCDMenu.cs:100-140): require membership, charge the button price and
  ## queue both the jojaX and ccX no-letter mails.
  if button < 0 or button >= JojaCdPrices.len:
    return
  result.price = JojaCdPrices[button]
  if not jojaMember(mail):
    result.noMoney = true
    return
  if jojaCdOwned(mail, button):
    result.alreadyOwned = true
    return
  if money < result.price:
    result.noMoney = true
    return
  money -= result.price
  let (jojaMail, ccMail) = jojaCdMails(button)
  discard mail.addMailForTomorrow(jojaMail, noLetter = true)
  discard mail.addMailForTomorrow(ccMail, noLetter = true)
  state.warehouse = true
  result.ok = true

proc hasCompletedCommunityCenter*(mail: MailState): bool =
  ## Farmer.hasCompletedCommunityCenter (Farmer.cs:7249-7256): the five area
  ## flags plus ccBulletin already received.
  for flag in ["ccPantry", "ccCraftsRoom", "ccFishTank", "ccBoilerRoom",
               "ccVault", "ccBulletin"]:
    if flag notin mail.received:
      return false
  true

proc communityCenterProgress*(mail: MailState): int =
  ## Number of the six area flags queued or received, for the UI.
  for flag in ["ccPantry", "ccCraftsRoom", "ccFishTank", "ccBoilerRoom",
               "ccVault", "ccBulletin"]:
    if mail.hasOrWillReceiveMail(flag):
      inc result

# --- map variants, areas and Junimo notes --------------------------------

proc areAllAreasComplete*(state: CommunityCenterState): bool =
  ## CommunityCenter.areAllAreasComplete (CommunityCenter.cs:1084-1096).
  for complete in state.areasComplete:
    if not complete:
      return false
  true

proc completeBundles*(state: CommunityCenterState): int =
  ## CommunityCenter.numberOfCompleteBundles (CommunityCenter.cs:292-309).
  for index in state.bundles.keys:
    if state.bundleComplete(index):
      inc result

proc communityCenterMap*(state: CommunityCenterState,
                         mail: MailState): CommunityCenterMap =
  ## The map variant vanilla selects: Joja membership forces the warehouse
  ## (CommunityCenter.updateMap, CommunityCenter.cs:508-514), a fully restored
  ## center uses the refurbished map (resetSharedState / TransferDataFromSaved-
  ## Location, CommunityCenter.cs:521-529), and otherwise the ruined map.
  if jojaMember(mail):
    ccmJoja
  elif state.areAllAreasComplete:
    ccmRefurbished
  else:
    ccmRuins

proc notePosition*(area: int): tuple[x, y: int] =
  ## CommunityCenter.getNotePosition (CommunityCenter.cs:234-245).
  if area < 0 or area >= JunimoNotePositions.len:
    return (0, 0)
  JunimoNotePositions[area]

proc areaBounds*(area: int): tuple[x, y, w, h: int] =
  ## CommunityCenter.getAreaBounds (CommunityCenter.cs:646-660).
  if area < 0 or area >= CommunityAreaCount:
    return (0, 0, 0, 0)
  CommunityAreaBounds[area]

proc areaFromTile*(x, y: int): int =
  ## CommunityCenter.getAreaNumberFromLocation (CommunityCenter.cs:634-644):
  ## the first area whose bounds contain the tile, else -1.
  for area in 0 ..< CommunityAreaCount:
    let bounds = areaBounds(area)
    if x >= bounds.x and x < bounds.x + bounds.w and
       y >= bounds.y and y < bounds.y + bounds.h:
      return area
  -1

proc seenEvent(eventsSeen: openArray[string], id: string): bool =
  for seen in eventsSeen:
    if seen == id:
      return true
  false

proc shouldNoteAppearInArea*(state: CommunityCenterState,
                             definitions: Table[int, BundleDef],
                             area: int,
                             eventsSeen: openArray[string]): bool =
  ## CommunityCenter.shouldNoteAppearInArea (CommunityCenter.cs:444-509): a
  ## note appears when at least one slot in every bundle of the area is still
  ## missing, gated by how many bundles are complete overall. The port checks
  ## whole bundles (bundleComplete) instead of vanilla's value.Length/3 quirk,
  ## which assumes the save's bool array is three times the ingredient count.
  ## Area 6 (Abandoned Joja Mart) is gated on event 191393 having been seen
  ## (CommunityCenter.cs:500-505).
  if area < 0 or area > 6:
    return false
  var missing = false
  for index, definition in definitions:
    if definition.area != area:
      continue
    if not state.bundleComplete(index):
      missing = true
      break
  if not missing:
    return false
  let complete = state.completeBundles
  case area
  of 1: true
  of 0, 2: complete > 0
  of 3: complete > 1
  of 5: complete > 2
  of 4: complete > 3
  of 6: seenEvent(eventsSeen, "191393")
  else: false

proc shouldNoteAppearInArea*(state: CommunityCenterState,
                             definitions: Table[int, BundleDef],
                             area: int): bool =
  ## Legacy call without an event log: area 6 stays hidden, the other areas
  ## are unchanged.
  state.shouldNoteAppearInArea(definitions, area, [])

proc isMoneyBundle*(definition: BundleDef): bool =
  ## Vault bundles encode money as a "-1" ingredient whose stack is the price
  ## (JunimoNoteMenu.cs:516-523 reads ingredients.Last().stack).
  definition.ingredients.len > 0 and definition.ingredients[0].itemId == "-1"

proc bundlePrice*(definition: BundleDef): int =
  ## The gold price of a money bundle; 0 for ordinary bundles.
  if not definition.isMoneyBundle:
    return 0
  definition.ingredients[^1].stack

proc purchaseBundle*(state: var CommunityCenterState,
                     definitions: Table[int, BundleDef],
                     bundleIndex: int, money: var int64): BundleDeposit =
  ## The Vault's purchase button (JunimoNoteMenu.cs:516-560): charge the
  ## bundle price, mark every slot, queue the bundle reward and complete the
  ## area when it was the last one.
  if not definitions.hasKey(bundleIndex):
    return
  let definition = definitions[bundleIndex]
  result.ingredientIndex = -1
  if not definition.isMoneyBundle or state.bundleComplete(bundleIndex):
    return
  result.price = definition.bundlePrice
  if money < result.price:
    result.noMoney = true
    return
  money -= result.price
  result.accepted = true
  result.consumed = result.price
  var slots = state.bundles.getOrDefault(bundleIndex)
  if slots.len == 0:
    slots = newSeq[bool](definition.ingredients.len)
  for i in 0 ..< slots.len:
    slots[i] = true
  state.bundles[bundleIndex] = slots
  result.bundleCompleted = true
  result.reward = definition.reward
  state.bundleRewards[bundleIndex] = true
  if state.bundleAreaComplete(definitions, definition.area):
    if definition.area >= 0 and definition.area < CommunityAreaCount:
      state.areasComplete[definition.area] = true
      result.areaCompleted = true
      result.areaRewardMail = areaRewardMail(definition.area)
      state.recomputeStars()

proc grantAreaCompleteReward*(mail: var MailState, area: int): seq[string] =
  ## CommunityCenter.doAreaCompleteReward (CommunityCenter.cs:721-751): queue
  ## the area flag in its no-letter form plus the Bulletin Board's thank-you
  ## letter. Returns the names actually queued.
  let flag = areaRewardMail(area)
  if flag.len > 0 and mail.addMailForTomorrow(flag, noLetter = true):
    result.add flag
  if area == 5 and mail.addMailForTomorrow("ccBulletinThankYou"):
    result.add "ccBulletinThankYou"


# --- bundle reward strings ------------------------------------------------

type
  BundleReward* = object
    ## One Data/Bundles reward field ("O 465 20") decoded like
    ## Utility.getItemFromStandardTextDescription (Utility.cs:3646-3830).
    ## itemType is the port's ItemStack.itemType, not the vanilla prefix.
    parsed*: bool
    prefix*: string
    itemType*: string
    itemId*: string
    stack*: int
    isRecipe*: bool

proc parseBundleReward*(reward: string): BundleReward =
  ## Utility.getItemFromStandardTextDescription (Utility.cs:3646-3653 splits
  ## on spaces; :3661-3830 maps the legacy type prefix). The reward string is
  ## the second field of a Data/Bundles row (Bundle.cs:37-41).
  let parts = reward.splitWhitespace()
  if parts.len < 3:
    return
  result.prefix = parts[0]
  result.itemId = parts[1]
  result.stack = 1
  try:
    result.stack = parseInt(parts[2])
  except ValueError:
    return
  case result.prefix
  of "O", "R", "Object":
    # IL_026b: both the Object and Ring prefixes create "(O)".
    result.itemType = "Object"
  of "BO", "BigObject":
    result.itemType = "BigCraftable"            # IL_0284
  of "W", "Weapon":
    result.itemType = "MeleeWeapon"             # IL_02b6
  of "H", "Hat":
    result.itemType = "Hat"                     # IL_02ec
  of "B", "Boot":
    result.itemType = "Boots"                   # IL_029d
  of "F", "Furniture":
    result.itemType = "Furniture"               # IL_0252
  of "BL", "Blueprint":
    result.itemType = "Object"                  # IL_02cf
    result.isRecipe = true
  of "BBL", "BBl", "BigBlueprint":
    result.itemType = "BigCraftable"            # IL_0302
    result.isRecipe = true
  of "C":
    # Utility.cs:3707-3710: id >= 1000 is a shirt "(S)", else pants "(P)".
    var id = 0
    try:
      id = parseInt(result.itemId)
    except ValueError:
      discard
    result.itemType = if id >= 1000: "Shirt" else: "Pants"
  else:
    return
  result.parsed = true

proc pendingBundleRewards*(state: CommunityCenterState,
                           definitions: Table[int, BundleDef],
                           area: int): seq[int] =
  ## JunimoNoteMenu.GetBundleRewards (JunimoNoteMenu.cs:1028-1045): every
  ## bundle of the area whose reward was completed but not grabbed yet.
  ## Sorted so the UI order never depends on hash-table iteration.
  for index, definition in definitions:
    if definition.area == area and state.bundleRewards.getOrDefault(index):
      result.add index
  result.sort()

proc missedBundleRewards*(state: CommunityCenterState,
                          definitions: Table[int, BundleDef]): seq[int] =
  ## CommunityCenter.checkForMissedRewards (CommunityCenter.cs:572-603): when
  ## an area was marked complete while its bundle rewards were still pending,
  ## those rewards go to the missed-rewards chest. The vanilla hash set only
  ## avoids re-adding the same area; GetBundleRewards always returns the same
  ## pending list, so the flat result is every pending bundle of a complete
  ## area. Sorted for determinism.
  for index, definition in definitions:
    if not state.bundleRewards.getOrDefault(index):
      continue
    if definition.area >= 0 and definition.area < CommunityAreaCount and
       state.areasComplete[definition.area]:
      result.add index
  result.sort()

# --- Joja completion and Morris ------------------------------------------

const
  ## JojaMart.buyMovieTheater (JojaMart.cs:120-140).
  JojaMovieTheaterPrice* = 500000

proc jojaAreaFlag*(button: int): string =
  ## The ccX flag JojaCDMenu's checkbox checks (JojaCDMenu.cs:53-72).
  jojaCdMails(button)[1]

proc jojaCdComplete*(mail: MailState, button: int): bool =
  ## JojaCDMenu marks a checkbox "complete" from the ccX mail
  ## (JojaCDMenu.cs:53-72), which is also what the JojaMart restore reads.
  let flag = jojaAreaFlag(button)
  flag.len > 0 and mail.hasOrWillReceiveMail(flag)

proc jojaPurchasedCount*(mail: MailState): int =
  for button in 0 ..< JojaCdPrices.len:
    if jojaCdComplete(mail, button):
      inc result

proc jojaDevelopmentComplete*(mail: MailState): bool =
  ## All five Community Development packages bought (the Joja route's
  ## equivalent of every CC area flag).
  jojaPurchasedCount(mail) == JojaCdPrices.len

proc buyMovieTheater*(mail: var MailState, money: var int64): JojaPurchase =
  ## JojaMart.buyMovieTheater (JojaMart.cs:120-140): members pay 500000 and
  ## queue ccMovieTheater + ccMovieTheaterJoja with no letter.
  result.price = JojaMovieTheaterPrice
  if not jojaMember(mail):
    return
  if mail.hasOrWillReceiveMail("ccMovieTheater"):
    result.alreadyOwned = true
    return
  if money < result.price:
    result.noMoney = true
    return
  money -= result.price
  discard mail.addMailForTomorrow("ccMovieTheater", noLetter = true)
  discard mail.addMailForTomorrow("ccMovieTheaterJoja", noLetter = true)
  result.ok = true

type
  MorrisAction* = enum
    ## JojaMart.checkAction's dialogue branches (JojaMart.cs:57-176).
    maNone
    maGreeting
    maWeekendGreeting
    maFirstGreeting
    maSignUp
    maComeBackLater
    maViewCd
    maBuyMovieTheater
    maStillProcessing
    maNoMoreCd
    maCommunityCenterComplete
    maSecondPlayer

proc morrisAction*(mail: var MailState, eventsSeen: openArray[string],
                   daysPlayed, dayOfMonth: int,
                   isMale, isMasterGame: bool): MorrisAction =
  ## The JoinJoja tile's dialogue selection. Mutates mail only where vanilla
  ## does: the first visit records "JojaGreeting" (JojaMart.cs:70-74).
  let weekend = dayOfMonth mod 7 == 0 or dayOfMonth mod 7 == 6
  if mail.forTomorrow.contains("JojaMember" & NoLetterSuffix):
    return maComeBackLater
  if not mail.received.contains("JojaMember"):
    if not mail.received.contains("JojaGreeting"):
      mail.received.add "JojaGreeting"
      return maGreeting
    if daysPlayed < 0:
      return if weekend: maWeekendGreeting else: maFirstGreeting
    if not isMasterGame:
      return maSecondPlayer
    if not seenEvent(eventsSeen, "611439"):
      return if weekend: maWeekendGreeting else: maFirstGreeting
    if mail.received.contains("ccIsComplete"):
      return maCommunityCenterComplete
    return maSignUp
  # Member branch (JojaMart.cs:129-175).
  if seenEvent(eventsSeen, "502261") and not mail.hasOrWillReceiveMail("ccMovieTheater"):
    return maBuyMovieTheater
  for flag in ["jojaFishTank", "jojaPantry", "jojaCraftsRoom", "jojaBoilerRoom",
               "jojaVault"]:
    if mail.forTomorrow.contains(flag & NoLetterSuffix):
      return maStillProcessing
  if seenEvent(eventsSeen, "502261"):
    return maNoMoreCd
  maViewCd

# --- area restoration cutscene -------------------------------------------

type
  RestorePhase* = enum
    ## CommunityCenter's restoreAreaPhase (CommunityCenter.cs:87-99).
    rpIdle
    rpPause
    rpJunimoAppear
    rpGlow
    rpAfter
    rpDone

  RestoreEventKind* = enum
    rePlayerJump     ## phase 0 ends: farmer faces down, jumps, jitters
    reAreaLoaded     ## phase 2 ends: loadArea(index) applies the tiles
    reFinished       ## phase 3 ends: controls can return

  RestoreAreaState* = object
    ## The timing half of CommunityCenter.doRestoreAreaCutscene/Update-
    ## WhenCurrentLocation (CommunityCenter.cs:858-870, :889-1032). Sprites,
    ## sounds and the Junimo dance are presentation and stay out of the sim.
    active*: bool
    area*: int
    phase*: RestorePhase
    timerMs*: int
    glowAlpha*: float32
    messageAlpha*: float32

const
  ## Timers read from CommunityCenter.cs:863, :902, :930, :958, :968.
  RestorePauseMs* = 1000
  RestoreJunimoMs* = 3000
  RestoreGlowHoldMs* = 5200
  RestoreAfterMs* = 2000
  ## Game1.screenGlowOnce(Color.White, hold: true, 0.005f, 1f) and the
  ## messageAlpha step (CommunityCenter.cs:936, :953): per 1/60 s tick.
  RestoreGlowSpeed* = 0.005
  RestoreMessageSpeed* = 0.008

proc startRestoreArea*(area: int): RestoreAreaState =
  ## CommunityCenter.doRestoreAreaCutscene (CommunityCenter.cs:858-870).
  RestoreAreaState(active: true, area: area, phase: rpPause,
                   timerMs: RestorePauseMs)

proc updateRestoreArea*(state: var RestoreAreaState,
                        dtMs: int): seq[RestoreEventKind] =
  ## One frame of the restore cutscene. Timers are the decompiled values; the
  ## glow fill uses the vanilla per-tick speeds at the port's fixed step.
  if not state.active:
    return
  let ticks = float32(dtMs) / (1000.0'f32 / 60.0'f32)
  case state.phase
  of rpIdle, rpDone:
    return
  of rpPause:
    state.timerMs -= dtMs
    if state.timerMs <= 0:
      state.timerMs = RestoreJunimoMs
      state.phase = rpJunimoAppear
      result.add rePlayerJump
  of rpJunimoAppear:
    state.timerMs -= dtMs
    if state.timerMs <= 0:
      state.timerMs = 999999
      state.phase = rpGlow
      state.glowAlpha = 0
  of rpGlow:
    state.glowAlpha = min(1.0'f32, state.glowAlpha +
      RestoreGlowSpeed * ticks)
    if state.glowAlpha >= 1.0'f32:
      state.messageAlpha = min(1.0'f32, state.messageAlpha +
        RestoreMessageSpeed * ticks)
      if state.timerMs > RestoreGlowHoldMs:
        state.timerMs = RestoreGlowHoldMs
    state.timerMs -= dtMs
    if state.timerMs <= 0:
      state.timerMs = RestoreAfterMs
      state.messageAlpha = 0
      state.phase = rpAfter
      result.add reAreaLoaded
  of rpAfter:
    state.timerMs -= dtMs
    if state.timerMs <= 0:
      state.active = false
      state.phase = rpDone
      result.add reFinished
