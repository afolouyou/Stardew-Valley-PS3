## Husbandry inside a Coop/Barn interior: petting, produce, hay, the animal
## door, the incubator and simple wandering. Pure simulation: no renderer, no
## map API and no save XML.
##
## Vanilla anchors:
##   AnimalHouse.cs:53-56      isFull: animalsThatLiveHere.Count >= animalLimit
##   AnimalHouse.cs:64-82      hay on a Trough tile (ActiveObject (O)178)
##   AnimalHouse.cs:108-160    incubator hatch and adoptAnimal
##   AnimalHouse.cs:186-193    DayUpdate: AutoFeed runs feedAllAnimals
##   AnimalHouse.cs:195-225    feedAllAnimals: one hay per trough from a silo
##   FarmAnimal.cs:693-795     pet(): +15 friendship, happiness, info menu
##   FarmAnimal.cs:910-931     GetProduceID
##   FarmAnimal.cs:936-1118    dayUpdate
##   FarmAnimal.cs:1009        per-animal RNG: CreateRandom(myID / 2.0, DaysPlayed)
##   FarmAnimal.cs:1057-1061   Collect harvest: the produce stays on the animal
##   FarmAnimal.cs:1082-1092   DropOvernight: the item lands on the floor

import std/[options, sequtils, tables]

import ./[animals, model, profession_effects, rng]

type
  HusbandryKind* = enum
    hkNothing
    hkPet
    hkPetAsleep
    hkInfo
    hkCollect
    hkFloor
    hkHay
    hkDoor
    hkHatch

  HusbandryOutcome* = object
    ## Flat result for the host: it decides sounds, messages and menus.
    kind*: HusbandryKind
    animalIndex*: int
    itemId*: string
    quality*: int
    friendshipGain*, happinessGain*: int

const
  AnimalReach* = 1
    ## Tiles around the animal's tile a farmer can act from. The vanilla
    ## bounding box is 48x48 px (FarmAnimal.cs GetBoundingBox), roughly one
    ## tile, so this is deliberately forgiving.

proc animalAt*(building: BuildingState, tileX, tileY: int): int =
  ## Nearest animal within AnimalReach, or -1. Exact tile wins.
  result = -1
  var best = AnimalReach + 1
  for i, animal in building.animals:
    let distance = max(abs(animal.tileX - tileX), abs(animal.tileY - tileY))
    if distance < best:
      best = distance
      result = i
  if best > AnimalReach:
    result = -1

proc floorAt*(building: BuildingState, tileX, tileY: int): int =
  ## First overnight drop on this tile, or -1.
  for i, item in building.floor:
    if item.tileX == tileX and item.tileY == tileY:
      return i
  -1

proc petAt*(building: var BuildingState, tileX, tileY, timeOfDay,
            happinessDrain: int,
            professions: Professions = default(Professions)): HusbandryOutcome =
  ## FarmAnimal.pet (FarmAnimal.cs:693-795): pet once, then open the info
  ## menu; after 19:00 the animal is trying to sleep. Coopmaster/Shepherd
  ## add their extra gain for the matching species.
  result.animalIndex = building.animalAt(tileX, tileY)
  if result.animalIndex < 0:
    return
  let pet = building.animals[result.animalIndex].petAnimal(
    timeOfDay, happinessDrain, professions = professions)
  result.friendshipGain = pet.friendshipGain
  result.happinessGain = pet.happinessGain
  if pet.asleep:
    result.kind = hkPetAsleep
  elif pet.petted:
    result.kind = hkPet
  elif pet.openedInfo:
    result.kind = hkInfo

proc collectAt*(building: var BuildingState, tileX, tileY: int): HusbandryOutcome =
  ## Takes the carried produce first (FarmAnimal.cs:1057-1061), else an
  ## overnight drop on the floor.
  result.animalIndex = building.animalAt(tileX, tileY)
  if result.animalIndex >= 0:
    let got = building.animals[result.animalIndex].collectProduce()
    if got.isSome:
      result.kind = hkCollect
      result.itemId = got.get.itemId
      result.quality = got.get.quality
      return
  let floor = building.floorAt(tileX, tileY)
  if floor >= 0:
    let item = building.floor[floor]
    building.floor.delete(floor)
    result.kind = hkFloor
    result.itemId = item.itemId
    result.quality = item.quality

proc placeHayAt*(building: var BuildingState, onTrough, holdingHay: bool):
    HusbandryOutcome =
  ## AnimalHouse.checkAction (AnimalHouse.cs:64-82): hay goes on an empty
  ## Trough tile. Trough emptiness is the caller's hay count for that tile;
  ## the port models the house total, so a trough is "empty" while the house
  ## has fewer hay than its animal limit.
  if onTrough and holdingHay and building.hay < max(1, building.animals.len):
    inc building.hay
    result.kind = hkHay

proc toggleAnimalDoor*(building: var BuildingState): HusbandryOutcome =
  ## Building.animalDoorOpen is the pasture gate. The port animates neither
  ## the slide nor the outdoor exit; toggling persists the open flag.
  building.animalDoorOpen = not building.animalDoorOpen
  building.animalDoorOpenAmount = if building.animalDoorOpen: 1.0 else: 0.0
  result.kind = hkDoor

proc hatchIncubator*(building: var BuildingState, newId: int,
                     ownerId: int64): HusbandryOutcome =
  ## AnimalHouse.addNewHatchedAnimal (AnimalHouse.cs:108-160): a ready egg
  ## becomes a baby when the house has room. The caller resolves the species
  ## from Data/FarmAnimals and stores it in incubatorEgg.
  if building.incubatorEgg.len == 0 or building.incubatorDays < 0:
    return
  if building.maxOccupants > 0 and
     building.animals.len >= building.maxOccupants:
    return
  let kind = animalKindFor(building.incubatorEgg)
  if kind.isNone:
    return
  building.animals.add AnimalState(
    kind: kind.get, id: newId, ownerId: ownerId,
    tileX: max(0, building.tileX), tileY: max(0, building.tileY))
  building.incubatorEgg = ""
  building.incubatorDays = 0
  result.kind = hkHatch
  result.animalIndex = building.animals.len - 1

proc eggSpecies*(data: Table[string, AnimalData], eggItemId: string):
    Option[AnimalKind] =
  ## FarmAnimal.GetAnimalDataFromEgg: the species whose EggItemIds contains
  ## the incubator item.
  for kind in AnimalKind:
    if data.hasKey(kind.typeName) and
       data[kind.typeName].eggItemIds.contains(eggItemId):
      return some(kind)
  none(AnimalKind)

proc advanceIncubator*(building: var BuildingState,
                       data: Table[string, AnimalData], newId: int,
                       ownerId: int64): HusbandryOutcome =
  ## One day in the incubator (AnimalHouse.cs:108-160): the egg's IncubationTime
  ## counts down and a ready egg hatches into a baby of the matching species.
  if building.incubatorEgg.len == 0:
    return
  let species = eggSpecies(data, building.incubatorEgg)
  if species.isNone:
    return
  let row = data.getOrDefault(species.get.typeName)
  inc building.incubatorDays
  if row.incubationTime >= 0 and building.incubatorDays >= row.incubationTime:
    # The egg's species is already stored in incubatorEgg as a type name by
    # the caller; hatchIncubator resolves it back.
    building.incubatorEgg = species.get.typeName
    result = hatchIncubator(building, newId, ownerId)

proc feedAllAnimals*(building: var BuildingState, siloHay: var int): int =
  ## AnimalHouse.feedAllAnimals (AnimalHouse.cs:195-225): top the troughs up
  ## to animalLimit from any silo, one hay per animal slot.
  let limit = if building.maxOccupants > 0: building.maxOccupants
              else: building.animals.len
  while building.hay < limit and siloHay > 0:
    dec siloHay
    inc building.hay
    inc result

proc dayUpdate*(building: var BuildingState,
                data: Table[string, AnimalData],
                daysPlayed: int,
                siloHay: var int,
                festivalDay = false,
                professions: Professions = default(Professions)):
    seq[DayUpdateResult] =
  ## Building.dayUpdate -> AnimalHouse.DayUpdate (AnimalHouse.cs:186-225) for
  ## one interior: every animal runs FarmAnimal.dayUpdate with its own
  ## CreateRandom(id/2, DaysPlayed) stream, then AutoFeed refills the troughs.
  var coop = CoopState(hay: building.hay, siloHay: siloHay,
                       autoFeed: building.autoFeed)
  for animal in building.animals.mitems:
    let row = data.getOrDefault(animal.kind.typeName)
    var rng = createRandom(float(animal.id) / 2.0, float(daysPlayed))
    result.add animal.dayUpdate(row, coop, rng, festivalDay,
                                professions,
                                animalDoorOpen = building.animalDoorOpen,
                                isHome = true)
  building.hay = coop.hay
  siloHay = coop.siloHay
  for item in coop.floor:
    building.floor.add item
  if building.autoFeed:
    discard building.feedAllAnimals(siloHay)
  var nextId = 0
  for animal in building.animals:
    nextId = max(nextId, animal.id)
  discard building.advanceIncubator(data, nextId + 1, 0)

proc resetAnimalPosition*(animal: var AnimalState, rng: var CompatRandom,
                           canPlace: proc(tileX, tileY: int): bool,
                           mapWidth, mapHeight: int,
                           attempts = 100): bool =
  ## FarmAnimal.setRandomPosition: pick a random passable tile. The decompiled
  ## setRandomPosition body is not in the read-only dump, so the attempt count
  ## is the port's own bound; success only needs one placeable tile.
  if mapWidth <= 0 or mapHeight <= 0:
    return false
  for _ in 0 ..< attempts:
    let x = int(rng.nextInt(int32(mapWidth)))
    let y = int(rng.nextInt(int32(mapHeight)))
    if canPlace(x, y):
      animal.tileX = x
      animal.tileY = y
      return true
  false

proc resetPositionsOfAllAnimals*(building: var BuildingState,
                                 rng: var CompatRandom,
                                 canPlace: proc(tileX, tileY: int): bool,
                                 mapWidth, mapHeight: int) =
  ## AnimalHouse.resetPositionsOfAllAnimals (AnimalHouse.cs:181-187): called
  ## when the parent building is upgraded and whenever shared state resets.
  for animal in building.animals.mitems:
    discard resetAnimalPosition(animal, rng, canPlace, mapWidth, mapHeight)

proc adoptAnimal*(building: var BuildingState, animal: AnimalState,
                   rng: var CompatRandom,
                   canPlace: proc(tileX, tileY: int): bool,
                   mapWidth, mapHeight: int): bool =
  ## AnimalHouse.adoptAnimal (AnimalHouse.cs:162-179): refuses when
  ## isFull() (:53-56), otherwise adds the animal and gives it a random
  ## position inside the house (setRandomPosition).
  if building.maxOccupants > 0 and
     building.animals.len >= building.maxOccupants:
    return false
  var adopted = animal
  if not resetAnimalPosition(adopted, rng, canPlace, mapWidth, mapHeight):
    adopted.tileX = max(0, building.tileX)
    adopted.tileY = max(0, building.tileY)
  building.animals.add adopted
  true

proc wanderAnimals*(building: var BuildingState, mapWidth, mapHeight: int,
                    passable: proc(tileX, tileY: int): bool {.closure.},
                    rng: var CompatRandom, chance = 0.5): int =
  ## Simple interior movement: one cardinal step per call for each animal
  ## that rolls under `chance` and whose target tile is passable. The port
  ## does not animate a path, it only keeps animals spread out.
  for animal in building.animals.mitems:
    if rng.nextDouble() >= chance:
      continue
    let direction = rng.nextInt(4)
    var nx = animal.tileX
    var ny = animal.tileY
    case direction
    of 0: dec ny
    of 1: inc nx
    of 2: inc ny
    else: dec nx
    if nx < 0 or ny < 0 or nx >= mapWidth or ny >= mapHeight:
      continue
    if passable(nx, ny):
      animal.tileX = nx
      animal.tileY = ny
      inc result
