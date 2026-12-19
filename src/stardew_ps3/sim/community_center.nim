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

import std/[strutils, tables]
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

proc shouldNoteAppearInArea*(state: CommunityCenterState,
                             definitions: Table[int, BundleDef],
                             area: int): bool =
  ## CommunityCenter.shouldNoteAppearInArea (CommunityCenter.cs:448-506): a
  ## note appears when at least one slot in every bundle of the area is still
  ## missing, gated by how many bundles are complete overall. The port checks
  ## whole bundles (bundleComplete) instead of vanilla's value.Length/3 quirk,
  ## which assumes the save's bool array is three times the ingredient count.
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
  else: false   # area 6 needs event 191393, which the port does not run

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

