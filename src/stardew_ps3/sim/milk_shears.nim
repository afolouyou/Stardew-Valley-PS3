## Milk Pail and Shears: harvesting an animal's carried produce with the
## species' HarvestTool. Pure simulation over the existing husbandry state.
##
## Vanilla anchors:
##   Utility.cs:7719-7736        GetBestHarvestableFarmAnimal
##   FarmAnimal.cs:1209-1218     CanGetProduceWithTool: Data/FarmAnimals
##                               HarvestTool == tool.Name
##   MilkPail.cs:51-83           beginUsing: animal in the 64x64 tool rect
##   MilkPail.cs:99-140          DoFunction: stamina -4, produce with quality,
##                               stack 2 with an animal cracker, +5 friendship
##                               (cap 1000), farming XP 5
##   Shears.cs:78-117            same for shears; "scissors" snip cue
##   FarmAnimal.cs:886-900       HandleStatsOnProduceCollected
##
## The HarvestTool string and DaysToMature come from Data/FarmAnimals, which
## the caller owns (content/animal_data). Nothing here invents a species rule.

import std/[options, tables]
import ./[animals, model]

const
  MilkPailName* = "Milk Pail"
  ShearsName* = "Shears"
  AnimalToolStaminaCost* = 4   ## MilkPail.cs:103, Shears.cs:84
  FriendshipPerHarvest* = 5    ## MilkPail.cs:121, Shears.cs:106
  FarmingXpPerHarvest* = 5      ## who.gainExperience(0, 5)
  AnimalToolReach* = 1         ## 64x64 px tool rect around the farmer

type
  AnimalToolOutcomeKind* = enum
    atoNothing      ## no animal in reach (the tool still swings)
    atoHarvested
    atoWrongTool
    atoBaby
    atoNoProduce
    atoInventoryFull

  AnimalToolOutcome* = object
    kind*: AnimalToolOutcomeKind
    animalIndex*: int
    itemId*: string
    quality*: int
    stack*: int
    friendshipGain*: int
    xpGain*: int
    staminaCost*: int
    message*: string

proc canGetProduceWithTool*(harvestTool, toolName: string): bool =
  ## FarmAnimal.CanGetProduceWithTool (FarmAnimal.cs:1209-1218).
  harvestTool.len > 0 and harvestTool == toolName

proc isAdultWith*(animal: AnimalState, daysToMature: int): bool =
  ## FarmAnimal.isAdult (FarmAnimal.cs:1190-1198).
  animal.age >= daysToMature

proc bestHarvestableAnimal*(building: BuildingState, tileX, tileY: int,
                            toolName: string,
                            harvestTools: Table[AnimalKind, string],
                            daysToMature: Table[AnimalKind, int]): int =
  ## Utility.GetBestHarvestableFarmAnimal (Utility.cs:7719-7736): the first
  ## in-range animal whose produce this tool can take, else the last in-range
  ## animal (so the tool can report the wrong-tool/baby message).
  result = -1
  for index, animal in building.animals:
    if max(abs(animal.tileX - tileX), abs(animal.tileY - tileY)) >
       AnimalToolReach:
      continue
    if canGetProduceWithTool(harvestTools.getOrDefault(animal.kind), toolName) and
       animal.currentProduce.len > 0 and
       animal.isAdultWith(daysToMature.getOrDefault(animal.kind)):
      return index
    result = index

proc useAnimalTool*(building: var BuildingState, tileX, tileY: int,
                    toolName: string,
                    harvestTools: Table[AnimalKind, string],
                    daysToMature: Table[AnimalKind, int],
                    canAccept: bool,
                    hasAnimalCracker = false): AnimalToolOutcome =
  ## MilkPail.DoFunction / Shears.DoFunction. `canAccept` is the inventory
  ## check for one more produce stack; the caller adds the item on success.
  result.staminaCost = AnimalToolStaminaCost
  result.animalIndex = building.bestHarvestableAnimal(
    tileX, tileY, toolName, harvestTools, daysToMature)
  if result.animalIndex < 0:
    return
  var animal = building.animals[result.animalIndex]
  let harvestTool = harvestTools.getOrDefault(animal.kind)
  if not canGetProduceWithTool(harvestTool, toolName):
    result.kind = atoWrongTool
    result.message = animal.kind.typeName & " cannot be harvested with this tool"
    return
  if not animal.isAdultWith(daysToMature.getOrDefault(animal.kind)):
    result.kind = atoBaby
    result.message = animal.kind.typeName & " is too young"
    return
  if animal.currentProduce.len == 0:
    result.kind = atoNoProduce
    result.message = animal.kind.typeName & " has nothing to collect"
    return
  if not canAccept:
    result.kind = atoInventoryFull
    result.message = "Inventory full"
    return
  result.kind = atoHarvested
  result.itemId = animal.currentProduce
  result.quality = animal.produceQuality
  result.stack = if hasAnimalCracker: 2 else: 1
  result.friendshipGain = FriendshipPerHarvest
  result.xpGain = FarmingXpPerHarvest
  animal.currentProduce = ""
  animal.friendship = min(MaxFriendship,
                          animal.friendship + FriendshipPerHarvest)
  building.animals[result.animalIndex] = animal
