## Pure profession effects over a plain profession set.
##
## Farmer.professions is a set of ids (Farmer.cs:229) and every vanilla check
## is `professions.Contains(id)`. This module owns the ids and the effect
## formulas, taking only `HashSet[int]` so modules that cannot import
## sim/professions (model, animals, crops, shipping, mine_loot - all imported
## by model.nim itself) can still read them without an import cycle.
##
## sim/professions.nim wraps these helpers for callers that hold a
## FarmerState. The reference is the 1.6.15 decompilation:
##   Farmer.cs:8196-8382          profession ids per skill
##   Object.cs:7261-7318          sale-price multipliers
##   GameLocation.cs:4711-4740    combat damage/crit
##   MeleeWeapon.cs:1052-1114     Acrobat cooldowns
##   GameLocation.cs:14865-15095 stone drops
##   MineShaft.cs:3670-3697      Excavator/Geologist/Prospector
##   TerrainFeatures/HoeDirt.cs:626-643, :744  Agriculturist/Gatherer
##   TerrainFeatures/Tree.cs:528-571           Forester/Lumberjack
##   FarmAnimal.cs:772, :1012, :1035           Coopmaster/Shepherd
##   Crop.cs:511, GameLocation.cs:7855, :7973  Botanist/Gatherer

import std/[sets, strutils]
import ./items

type
  Professions* = HashSet[int]
    ## The ids from Farmer.professions. `default(Professions)` is empty and
    ## works with `contains`, so callers without a save can pass nothing.

const
  # Farming (skill 0).
  PrRancher* = 0
  PrTiller* = 1
  PrCoopmaster* = 2
  PrShepherd* = 3
  PrArtisan* = 4
  PrAgriculturist* = 5
  # Fishing (skill 1).
  PrFisher* = 6
  PrTrapper* = 7
  PrAngler* = 8
  PrPirate* = 9
  PrMariner* = 10
  PrLuremaster* = 11
  # Foraging (skill 2).
  PrForester* = 12
  PrGatherer* = 13
  PrLumberjack* = 14
  PrTapper* = 15
  PrBotanist* = 16
  PrTracker* = 17
  # Mining (skill 3).
  PrMiner* = 18
  PrGeologist* = 19
  PrBlacksmith* = 20
  PrProspector* = 21
  PrExcavator* = 22
  PrGemologist* = 23
  # Combat (skill 4).
  PrFighter* = 24
  PrScout* = 25
  PrBrute* = 26
  PrDefender* = 27
  PrAcrobat* = 28
  PrDesperado* = 29

proc has*(professions: Professions, id: int): bool =
  ## Farmer.professions.Contains(id).
  professions.contains(id)

# --- Sale price -----------------------------------------------------------

proc saleMultiplier*(professions: Professions, category: int,
                     isAnimalProduct = false, isAnimalGoodName = false,
                     isSpawnedObject = false, isBar = false,
                     isSmokedFish = false): float64 =
  ## Object.getPriceAfterMultipliers for one farmer (Object.cs:7261-7318).
  ## In single player the vanilla Math.Max over farmers collapses to the one
  ## farmer's product, so the multipliers are simply multiplicative.
  ##
  ## `isAnimalProduct` is vanilla's `flag` (egg/milk/wool style categories
  ## already covered by -5/-6/-18) and `isAnimalGoodName` the name check for
  ## mayonnaise/cheese/cloth/wool.
  result = 1.0
  if professions.has(PrRancher) and
     (isAnimalProduct or isAnimalGoodName or
      category == -5 or category == -6 or category == -18):
    result *= 1.2
  if professions.has(PrTiller) and
     (category == -75 or category == -80 or
      (category == -79 and not isSpawnedObject)):
    result *= 1.1
  if professions.has(PrArtisan) and category == -26:
    result *= 1.4
  if professions.has(PrFisher) and (category == -4 or isSmokedFish):
    result *= (if professions.has(PrAngler): 1.5 else: 1.25)
  if professions.has(PrTapper) and category == -27:
    result *= 1.25
  if professions.has(PrBlacksmith) and isBar:
    result *= 1.5
  if professions.has(PrGemologist) and (category == -2 or category == -12):
    result *= 1.3

proc saleMultiplier*(professions: Professions, item: ItemStack): float64 =
  ## The Object-shape flags for saleMultiplier, read off one ItemStack. `isBar`
  ## keeps the port's Object representation: a Crafting object whose name ends
  ## in "bar" (Object.IsBar checks the object type in vanilla).
  professions.saleMultiplier(
    item.category,
    isAnimalProduct = item.category == -5 or item.category == -6 or
                      item.category == -18,
    isAnimalGoodName = item.name.toLowerAscii.contains("mayonnaise") or
                       item.name.toLowerAscii.contains("cheese") or
                       item.name.toLowerAscii.contains("cloth") or
                       item.name.toLowerAscii.contains("wool"),
    isSpawnedObject = false,
    isBar = item.objType == "Crafting" and
           item.name.toLowerAscii.endsWith("bar"),
    isSmokedFish = item.preserve == "SmokedFish")

proc professionAwareSellPrice*(professions: Professions, item: ItemStack): int =
  ## Object.sellToStorePrice after getPriceAfterMultipliers. The port's base
  ## price already carries the quality multiplier (items.sellToStorePrice), so
  ## only the profession factor is added here; vanilla truncates the product.
  let base = item.sellToStorePrice()
  if professions.len == 0:
    return base
  int(float64(base) * professions.saleMultiplier(item))

# --- Farming --------------------------------------------------------------

proc agriculturistSpeedBonus*(professions: Professions): float64 =
  ## HoeDirt.applySpeedIncreases adds 0.1 to the phase-day multiplier
  ## (HoeDirt.cs:641-643).
  if professions.has(PrAgriculturist): 0.1 else: 0.0

proc coopmasterHappinessBoost*(professions: Professions, isCoopAnimal: bool): bool =
  ## FarmAnimal.dayUpdate's ProfessionForHappinessBoost (FarmAnimal.cs:772).
  ## Data/FarmAnimals assigns 2 to coop and 3 to barn species.
  isCoopAnimal and professions.has(PrCoopmaster)

proc shepherdHappinessBoost*(professions: Professions, isCoopAnimal: bool): bool =
  ## Barn counterpart of the happiness boost (FarmAnimal.cs:772).
  (not isCoopAnimal) and professions.has(PrShepherd)

proc animalProduceProfession*(professions: Professions,
                              isCoopAnimal: bool): bool =
  ## ProfessionForFasterProduce / ProfessionForQualityBoost
  ## (FarmAnimal.cs:1012, :1035): Coopmaster for coop animals, Shepherd for
  ## barn animals.
  if isCoopAnimal: professions.has(PrCoopmaster)
  else: professions.has(PrShepherd)

# --- Foraging -------------------------------------------------------------

proc foresterWoodMultiplier*(professions: Professions): float64 =
  ## Tree.cs:528, :1456, :1553, :1576: Forester multiplies wood debris by 1.25.
  if professions.has(PrForester): 1.25 else: 1.0

proc hasLumberjack*(professions: Professions): bool =
  ## Extra hardwood from ordinary trees (Tree.cs:543, :568).
  professions.has(PrLumberjack)

proc gathererDoubleChance*(professions: Professions): float64 =
  ## Gatherer's 20% extra forage (GameLocation.cs:7855, HoeDirt.cs:744).
  if professions.has(PrGatherer): 0.2 else: 0.0

proc hasBotanist*(professions: Professions): bool =
  ## Forage is always iridium (GameLocation.cs:7973, Crop.cs:511,
  ## Bush.cs:430, Tree.cs:678, :694).
  professions.has(PrBotanist)

proc hasTracker*(professions: Professions): bool =
  ## Forageables are shown on screen (Game1.cs:14569). The port has no HUD
  ## overlay for it yet; the flag is still the single source of truth.
  professions.has(PrTracker)

# --- Mining ---------------------------------------------------------------

proc extraOrePerNode*(professions: Professions): int =
  ## Miner adds one ore to every ore node (GameLocation.cs:14887).
  if professions.has(PrMiner): 1 else: 0

proc hasGeologist*(professions: Professions): bool =
  ## Gem nodes may drop a second gem and stones may turn into gems
  ## (GameLocation.cs:15040-15080, Pickaxe.cs:164-170).
  professions.has(PrGeologist)

proc hasProspector*(professions: Professions): bool =
  ## Doubles coal from stones (GameLocation.cs:14865) and geode drops
  ## (GameLocation.cs:15095, MineShaft.cs:3697).
  professions.has(PrProspector)

proc hasExcavator*(professions: Professions): bool =
  ## Doubles geode drops from mine stones (MineShaft.cs:3670).
  professions.has(PrExcavator)

proc gemDropCount*(professions: Professions): int =
  ## Geologist's `r.NextBool()` extra gem (GameLocation.cs:15040, :15095).
  ## The RNG draw stays with the caller; this is only the resulting count.
  if professions.has(PrGeologist): 2 else: 1

# --- Combat ---------------------------------------------------------------

proc attackDamageMultiplier*(professions: Professions): float64 =
  ## Fighter ×1.1 then Brute ×1.15, each rounded up in vanilla
  ## (GameLocation.cs:4732-4738).
  result = 1.0
  if professions.has(PrFighter): result *= 1.1
  if professions.has(PrBrute): result *= 1.15

proc critChanceMultiplier*(professions: Professions): float64 =
  ## Scout adds 50% of the weapon crit chance (GameLocation.cs:4711-4714).
  if professions.has(PrScout): 1.5 else: 1.0

proc critDamageMultiplier*(professions: Professions): float64 =
  ## Desperado doubles a critical hit (GameLocation.cs:4740-4743).
  if professions.has(PrDesperado): 2.0 else: 1.0

proc specialCooldownMultiplier*(professions: Professions): float64 =
  ## Acrobat halves weapon special-move cooldowns (MeleeWeapon.cs:1052,
  ## :1097, :1114).
  if professions.has(PrAcrobat): 0.5 else: 1.0

proc maxHealthBonus*(professions: Professions): int =
  ## LevelUpMenu.RevalidateHealth: Fighter +15 and Defender +25
  ## (LevelUpMenu.cs:396-402). Brute grants no health.
  if professions.has(PrFighter): result += 15
  if professions.has(PrDefender): result += 25
