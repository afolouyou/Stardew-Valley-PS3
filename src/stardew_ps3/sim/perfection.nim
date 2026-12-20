## Perfection score and its ingredient percentages.
##
##   Utility.percentGameComplete        Utility.cs:3134-3161
##   Utility.getFarmerItemsShippedPercent           Utility.cs:1110-1134
##   Utility.getMaxedFriendshipPercent              Utility.cs:3004-3031
##   Utility.getCookedRecipesPercent                Utility.cs:3033-3054
##   Utility.getCraftedRecipesPercent               Utility.cs:3056-3072
##   Utility.getFishCaughtPercent                   Utility.cs:3074-3094
##   Utility.GetObeliskTypesBuilt                   Utility.cs:3163-3166
##   Utility.foundAllStardrops / numStardropsFound  Utility.cs:6048-6104
##
## Pure data only: the host gathers the counts from the save/content tables and
## the caller (or a fixture) feeds them here. No render, platform or save code.

import std/[math, sets, strutils]

const
  ## Utility.percentGameComplete clamps golden walnuts at 130
  ## (Utility.cs:3159-3160).
  GoldenWalnutsForPerfection* = 130

type
  StardropSource* = enum
    ## The seven permanent-stamina sources Utility.numStardropsFound reads
    ## (Utility.cs:6065-6104). The enum name is the mail flag it keys off,
    ## except ssMines, which also accepts the level-100 mine chest.
    ssFair      ## CF_Fair
    ssFish      ## CF_Fish
    ssMines     ## CF_Mines or chestConsumedMineLevels[100]
    ssSewer     ## CF_Sewer
    ssMuseum    ## museumComplete
    ssSpouse    ## CF_Spouse
    ssStatue    ## CF_Statue

  PerfectionInputs* = object
    ## Every value is already a fraction/flag, exactly the shape
    ## Utility.percentGameComplete consumes. The host builds it from the save.
    shippedPercent*: float
    obeliskTypesBuilt*: int
    hasGoldClock*: bool
    completedAllMonsterSlayerQuests*: bool
    maxedFriendshipPercent*: float
    farmerLevel*: int
    foundAllStardrops*: bool
    cookedRecipesPercent*: float
    craftedRecipesPercent*: float
    fishCaughtPercent*: float
    goldenWalnutsFound*: int

proc percentGameComplete*(i: PerfectionInputs): float =
  ## Utility.percentGameComplete (Utility.cs:3134-3161). The weights are
  ## 15/4/10/10/11/5/10/10/10/10/5 and the divisor is their sum (100).
  var earned = 0.0
  var available = 0.0
  earned += i.shippedPercent * 15.0
  available += 15.0
  earned += float(min(i.obeliskTypesBuilt, 4))
  available += 4.0
  earned += (if i.hasGoldClock: 10.0 else: 0.0)
  available += 10.0
  earned += (if i.completedAllMonsterSlayerQuests: 10.0 else: 0.0)
  available += 10.0
  earned += i.maxedFriendshipPercent * 11.0
  available += 11.0
  earned += (float(min(i.farmerLevel, 25)) / 25.0) * 5.0
  available += 5.0
  earned += (if i.foundAllStardrops: 10.0 else: 0.0)
  available += 10.0
  earned += i.cookedRecipesPercent * 10.0
  available += 10.0
  earned += i.craftedRecipesPercent * 10.0
  available += 10.0
  earned += i.fishCaughtPercent * 10.0
  available += 10.0
  let walnuts = min(i.goldenWalnutsFound, GoldenWalnutsForPerfection)
  earned += float(walnuts) / float(GoldenWalnutsForPerfection) * 5.0
  available += 5.0
  if available <= 0.0:
    return 0.0
  earned / available

proc obeliskTypesBuilt*(water, earth, desert, island: bool): int =
  ## Utility.GetObeliskTypesBuilt (Utility.cs:3163-3166): one point per type,
  ## capped at four by percentGameComplete.
  ord(water) + ord(earth) + ord(desert) + ord(island)

proc isPotentialBasicShipped*(itemId: string, category: int,
                              objectType: string,
                              excludeFromShippingCollection = false): bool =
  ## Object.isPotentialBasicShipped (Object.cs:5136-5178). Item 433 is always
  ## eligible; Arch/Fish/Minerals/Cooking never are; the excluded categories
  ## are listed verbatim; the final gate is ExcludeFromShippingCollection.
  if itemId == "433":
    return true
  case objectType
  of "Arch", "Fish", "Minerals", "Cooking":
    return false
  else:
    discard
  case category
  of -999, -103, -102, -96, -74, -29, -24, -22, -21, -20, -19, -14, -12,
     -8, -7, -2, 0:
    return false
  else:
    return not excludeFromShippingCollection

proc unqualifiedObjectId*(id: string): string =
  ## The save stores fish/object keys qualified ("(O)145") while
  ## Data/Objects and basicShipped use the local id ("145").
  if id.startsWith("(O)"): id[3 .. ^1] else: id

proc ratioPercent*(got, total: int): float =
  ## Shared shape of the collection percentages: got / total. A zero
  ## denominator stays 0 instead of producing NaN (no data dumped yet).
  if total <= 0:
    return 0.0
  float(got) / float(total)

proc shippedPercent*(shipped: HashSet[string],
                     potential: openArray[string]): float =
  ## Utility.getFarmerItemsShippedPercent (Utility.cs:1110-1134): how many of
  ## the potential basic-shipped items have a <basicShipped> entry.
  if potential.len == 0:
    return 0.0
  var got = 0
  for itemId in potential:
    if itemId in shipped:
      inc got
  ratioPercent(got, potential.len)

proc maxedFriendshipPercent*(maxed, counted: int): float =
  ## Utility.getMaxedFriendshipPercent (Utility.cs:3004-3031): NPCs at
  ## (romanceable ? 8 : 10) hearts over every PerfectionScore/social NPC.
  ratioPercent(maxed, counted)

proc recipePercent*(completed, total: int): float =
  ## getCookedRecipesPercent / getCraftedRecipesPercent (Utility.cs:3033-3072).
  ## getCraftedRecipesPercent divides by the table count minus the Wedding
  ## Ring, so the caller passes that already-adjusted total.
  ratioPercent(completed, total)

proc fishCaughtPercent*(caught, total: int): float =
  ## Utility.getFishCaughtPercent (Utility.cs:3074-3094).
  ratioPercent(caught, total)

proc minesStardrop*(hasCfMines, consumedChest100: bool): bool =
  ## The mines stardrop counts when CF_Mines was received or the level-100
  ## treasure chest was opened (Utility.cs:6080). Kept here so the save
  ## mapping and the perfection read share one rule.
  hasCfMines or consumedChest100

proc numStardropsFound*(sources: set[StardropSource]): int =
  ## Utility.numStardropsFound (Utility.cs:6065-6104): one per source, max 7.
  for source in StardropSource:
    if source in sources:
      inc result

proc foundAllStardrops*(sources: set[StardropSource],
                        gotMaxStamina = false): bool =
  ## Utility.foundAllStardrops (Utility.cs:6048-6063). The gotMaxStamina mail
  ## short-circuits; otherwise all six regular sources plus the statue.
  if gotMaxStamina:
    return true
  ssFair in sources and ssFish in sources and ssMines in sources and
    ssSewer in sources and ssMuseum in sources and ssSpouse in sources and
    ssStatue in sources
