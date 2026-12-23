## Farm animals (MVP: chickens in a coop), pure simulation.
##
## No renderer, no map, no save: the host owns tiles, sprites and XML. This
## module only carries the animal and coop state and the rules of the daily
## cycle, interaction and produce.
##
## Vanilla anchors:
##   FarmAnimal.cs:77-156    persisted fields (friendship, happiness, fullness,
##                           age, daysOwned, produce, quality, wasPet, ...)
##   FarmAnimal.cs:936-1118  dayUpdate: hunger, hay, growth, friendship and
##                           happiness drain, produce roll
##   FarmAnimal.cs:910-931   GetProduceID: choose from the produce list
##   FarmAnimal.cs:1190-1205 isAdult/isBaby by DaysToMature
##   FarmAnimal.cs:1258-1271 growFully
##   FarmAnimal.cs:693-795   pet(): +15 friendship, happiness, info menu
##   AnimalHouse.cs:186-225  auto-feed and hay in the house objects
##   GameLocation.cs:5072-5076  the day loop calls dayUpdate per animal
##
## The FarmAnimalData values (DaysToMature, DaysToProduce, HappinessDrain,
## produce ids, ...) come from Data/FarmAnimals, which assetdump does not emit
## yet: the caller passes them in, so nothing here invents a constant.

import std/[options, sequtils, strutils]

import ./[profession_effects, rng]

type
  HarvestType* = enum
    ## Data/FarmAnimals HarvestType: Collect keeps the produce on the animal,
    ## DropOvernight leaves it on the floor of the house.
    htCollect
    htDropOvernight

  AnimalKind* = enum
    ## Species the Data/FarmAnimals dump defines. The enum ordinals are not
    ## persisted; the save keeps the vanilla type string.
    akWhiteChicken
    akBrownChicken
    akBlueChicken
    akVoidChicken
    akGoldenChicken
    akDuck
    akRabbit
    akDinosaur
    akWhiteCow
    akBrownCow
    akGoat
    akSheep
    akPig
    akOstrich

  AnimalData* = object
    ## The subset of Data/FarmAnimals the MVP reads.
    daysToMature*: int
    daysToProduce*: int
    happinessDrain*: int
    friendshipForFasterProduce*: int   ## -1 when the species has none
    harvestType*: HarvestType
    produceItemIds*: seq[string]
    deluxeProduceItemIds*: seq[string]
    deluxeProduceMinimumFriendship*: int  ## -1 disables deluxe produce
    ## Data/FarmAnimals DeluxeProduceCareDivisor / DeluxeProduceLuckMultiplier
    ## (FarmAnimal.cs:1033-1037). A negative divisor keeps the pre-wave12
    ## behavior (deluxe chosen whenever the minimum friendship is met).
    deluxeProduceCareDivisor*: float64
    deluxeProduceLuckMultiplier*: float64
    eggItemIds*: seq[string]  ## incubator eggs that hatch into this species
    incubationTime*: int     ## days in the incubator, -1 when it cannot hatch

  AnimalState* = object
    ## One FarmAnimal, persisted in <animals> inside the building's <indoors>.
    kind*: AnimalKind
    id*: int
    name*: string
    tileX*, tileY*: int      ## position inside the house
    age*: int
    daysOwned*: int
    health*: int
    friendship*: int         ## 0..1000, FarmAnimal.cs:104
    happiness*: int          ## 0..255
    fullness*: int           ## 0..255, reset every day
    produceQuality*: int
    daysSinceLastLay*: int
    wasPet*, wasAutoPet*: bool
    allowReproduction*: bool
    ownerId*: int64
    currentProduce*: string  ## "" when there is nothing to collect
    moodMessage*: int        ## 1 happy, 2 neutral, 3 sad, 4 hungry, 6 stuck

  FloorItem* = object
    ## An overnight drop (HarvestType.DropOvernight): the egg on the floor.
    itemId*: string
    quality*: int
    tileX*, tileY*: int

  CoopState* = object
    ## One AnimalHouse interior: its animals, its hay and the dropped produce.
    hay*: int                ## (O)178 in the house objects
    siloHay*: int            ## hay available in the Silo(s) for auto-feed
    autoFeed*: bool          ## the map's AutoFeed property
    animals*: seq[AnimalState]
    floor*: seq[FloorItem]

  DayUpdateResult* = object
    ## What the daily pass changed, for the host log and the tests.
    ateHay*: bool
    grew*: bool
    laidProduce*: bool
    producedItemId*: string
    produceQuality*: int
    ## The animal was outside with the door open and went back inside
    ## (FarmAnimal.cs:949-963): the rest of the daily pass is skipped.
    movedInside*: bool

const
  MaxFriendship* = 1000      ## friendshipTowardFarmer cap (FarmAnimal.cs:748)
  MaxHappiness* = 255
  FullnessFed* = 255         ## after eating hay (FarmAnimal.cs:988)

proc isAdult*(animal: AnimalState, data: AnimalData): bool =
  ## FarmAnimal.cs:1190-1198.
  animal.age >= data.daysToMature

proc isBaby*(animal: AnimalState, data: AnimalData): bool =
  ## FarmAnimal.cs:1200-1205.
  animal.age < data.daysToMature

proc isCoopSpecies*(kind: AnimalKind): bool =
  ## Species that live in a Coop. Data/FarmAnimals assigns the coop profession
  ## (Coopmaster, 2) to them and the barn one (Shepherd, 3) to the rest
  ## (FarmAnimal.cs:772, :1012, :1035).
  case kind
  of akWhiteChicken, akBrownChicken, akBlueChicken, akVoidChicken,
     akGoldenChicken, akDuck, akRabbit, akDinosaur:
    true
  else:
    false

proc growFully*(animal: var AnimalState, data: AnimalData,
                rng: var CompatRandom) =
  ## FarmAnimal.cs:1258-1271: matures, resets the lay counter and may produce
  ## on maturity.
  if animal.age <= data.daysToMature:
    animal.age = data.daysToMature
    animal.daysSinceLastLay = 99
    if data.produceItemIds.len > 0:
      animal.currentProduce = rng.choose(data.produceItemIds)

proc chooseProduce(rng: var CompatRandom, ids: seq[string]): string =
  ## GetProduceID (FarmAnimal.cs:910-931): random choice of the eligible list.
  ## The per-entry MinimumFriendship/conditions are not modelled yet; callers
  ## pass only the lists that apply.
  if ids.len == 0: "" else: rng.choose(ids)

proc addFloorDrop*(coop: var CoopState, itemId: string, quality,
                   tileX, tileY: int): (int, int) =
  ## Utility.spawnObjectAround (FarmAnimal.cs:1088) walks outward from the
  ## animal tile to a placeable tile. Without the map here, at least keep the
  ## vanilla tile-keyed invariant: never drop on a tile that already holds a
  ## floor item. The animal's own tile wins when it is free; otherwise the
  ## nearest free tile in a Chebyshev ring (radius 1..2) is used. Returns the
  ## tile the drop landed on.
  result = (tileX, tileY)
  var occupied = false
  for existing in coop.floor:
    if existing.tileX == tileX and existing.tileY == tileY:
      occupied = true
      break
  if occupied:
    block search:
      for radius in 1 .. 2:
        for dy in -radius .. radius:
          for dx in -radius .. radius:
            if max(abs(dx), abs(dy)) != radius:
              continue
            let nx = tileX + dx
            let ny = tileY + dy
            if nx < 0 or ny < 0:
              continue
            var taken = false
            for existing in coop.floor:
              if existing.tileX == nx and existing.tileY == ny:
                taken = true
                break
            if not taken:
              result = (nx, ny)
              break search
  coop.floor.add FloorItem(itemId: itemId, quality: quality,
                           tileX: result[0], tileY: result[1])

proc dayUpdate*(animal: var AnimalState, data: AnimalData,
                coop: var CoopState, rng: var CompatRandom,
                festivalDay = false,
                professions: Professions = default(Professions),
                animalDoorOpen = false, isHome = true,
                timeOfDay = 600, dailyLuck = 0.0): DayUpdateResult =
  ## FarmAnimal.dayUpdate (FarmAnimal.cs:936-1118).
  ##
  ## `rng` is the vanilla per-animal stream:
  ## `Utility.CreateRandom(myID / 2.0, DaysPlayed)` (:1009) - the caller builds
  ## it with sim/rng.createRandom(float(animal.id) / 2.0, float(daysPlayed)).
  ##
  ## `isHome`/`animalDoorOpen` are the FarmAnimal.cs:948-968 door branch: an
  ## animal outside with the door open walks back in and skips the rest of the
  ## pass; outside with the door closed is "stuck" (moodMessage 6) and loses
  ## half its happiness; inside with the door closed rests and gains
  ## happiness. A housed animal is `isHome = true`.
  ##
  ## Deferred with the rest of the expansion: the auto-collector (:1073-1081),
  ## the animal-cracker double stack and the random drop tile
  ## (`Utility.spawnObjectAround`, :1088): an overnight item is placed on the
  ## animal's own tile. GetProduceID's per-entry conditions (:910-931) are not
  ## modelled yet; callers pass only the lists that apply.
  if animal.daysOwned < 0:
    animal.daysOwned = animal.age
  let drain = data.happinessDrain
  let isCoop = isCoopSpecies(animal.kind)
  let professionBoost = professions.animalProduceProfession(isCoop)
  var faster = if data.friendshipForFasterProduce >= 0 and
                  animal.friendship >= data.friendshipForFasterProduce: 1
               else: 0
  if professionBoost:
    inc faster                     # FarmAnimal.cs:1012-1015
  animal.health = 3
  var stuck = false
  if not isHome:
    # FarmAnimal.cs:949-963: outside. Door open -> re-enter the house and stop
    # here (a late return halves happiness); door closed -> stuck.
    if animalDoorOpen:
      if timeOfDay > 1800:
        animal.happiness = animal.happiness div 2
      result.movedInside = true
      return
    animal.moodMessage = 6
    stuck = true
    animal.happiness = animal.happiness div 2
  elif not animalDoorOpen:
    # FarmAnimal.cs:964-966: home with the door closed rests.
    animal.happiness = min(MaxHappiness, animal.happiness + drain * 2)
  inc animal.daysSinceLastLay
  if not animal.wasPet and not animal.wasAutoPet:
    # Neglect: friendship - (10 - friendship/200), happiness - 50
    # (FarmAnimal.cs:971-975).
    animal.friendship = max(0, animal.friendship - (10 - animal.friendship div 200))
    animal.happiness = max(0, animal.happiness - 50)
  animal.wasPet = false
  animal.wasAutoPet = false
  inc animal.daysOwned
  # Eat hay from the house objects when hungry (:979-992). Auto-feed pulls one
  # hay from the silo when the trough is empty (AnimalHouse.cs:195-225); the
  # house-level fill happens before the animal pass in sim/husbandry.
  if coop.hay <= 0 and coop.autoFeed and coop.siloHay > 0:
    dec coop.siloHay
    coop.hay = 1
  if animal.fullness < 200 and coop.hay > 0:
    dec coop.hay
    animal.fullness = FullnessFed
    result.ateHay = true
  # Growth: enough fullness or luck (:994-1005).
  if animal.fullness > 200 or
     rng.nextDouble() < float(animal.fullness - 30) / 170.0:
    if animal.age == data.daysToMature - 1:
      animal.growFully(data, rng)
    else:
      inc animal.age
    animal.happiness = min(MaxHappiness, animal.happiness + drain * 2)
    result.grew = true
  if animal.fullness < 200:
    # Hunger: happiness - 100, friendship - 20 (:1006-1010).
    animal.happiness = max(0, animal.happiness - 100)
    animal.friendship = max(0, animal.friendship - 20)
  let canProduce = animal.daysSinceLastLay >= data.daysToProduce - faster and
                   rng.nextDouble() < float(animal.fullness) / 200.0 and
                   rng.nextDouble() < float(animal.happiness) / 70.0
  var produced = ""
  if canProduce and not animal.isBaby(data):
    produced = chooseProduce(rng, data.produceItemIds)
    if rng.nextDouble() < float(animal.happiness) / 150.0:
      let base = if animal.happiness > 200: float(animal.happiness) * 1.5
                 elif animal.happiness <= 100: float(animal.happiness - 100)
                 else: 0.0
      let deluxe = chooseProduce(rng, data.deluxeProduceItemIds)
      if data.deluxeProduceMinimumFriendship >= 0 and deluxe.len > 0 and
         animal.friendship >= data.deluxeProduceMinimumFriendship:
        # FarmAnimal.cs:1033-1037: the deluxe roll is
        # (friendship + care bonus) / DeluxeProduceCareDivisor + luck * multiplier.
        # A missing divisor (<= 0) keeps the pre-wave12 unconditional choice.
        if data.deluxeProduceCareDivisor <= 0.0 or
           rng.nextDouble() < (float(animal.friendship) + base) /
                                data.deluxeProduceCareDivisor +
                              dailyLuck * data.deluxeProduceLuckMultiplier:
          produced = deluxe
      animal.daysSinceLastLay = 0
      # Quality from friendship and happiness (FarmAnimal.cs:1040-1054).
      let score = float(animal.friendship) / 1000.0 -
                  (1.0 - float(animal.happiness) / 225.0) +
                  (if professionBoost: 0.33 else: 0.0)  # FarmAnimal.cs:1035-1038
      if score >= 0.95 and rng.nextDouble() < score / 2.0:
        animal.produceQuality = 4
      elif rng.nextDouble() < score / 2.0:
        animal.produceQuality = 2
      elif rng.nextDouble() < score:
        animal.produceQuality = 1
      else:
        animal.produceQuality = 0
  if data.harvestType != htDropOvernight and canProduce:
    animal.currentProduce = produced
    produced = ""
  if produced.len > 0:
    discard coop.addFloorDrop(produced, animal.produceQuality,
                              animal.tileX, animal.tileY)
  result.laidProduce = produced.len > 0 or
                       (data.harvestType != htDropOvernight and canProduce)
  result.producedItemId = produced
  result.produceQuality = animal.produceQuality
  # Mood message (:1095-1110): a stuck animal keeps 6.
  if not stuck:
    if animal.fullness < 30:
      animal.moodMessage = 4
    elif animal.happiness < 30:
      animal.moodMessage = 3
    elif animal.happiness < 200:
      animal.moodMessage = 2
    else:
      animal.moodMessage = 1
  animal.fullness = 0
  if festivalDay:
    animal.fullness = 250

type
  PetResult* = object
    ## Outcome of interacting with an animal, empty-handed.
    petted*: bool
    openedInfo*: bool
    asleep*: bool          ## after 19:00 the animal refuses to be petted
    friendshipGain*, happinessGain*: int

proc petAnimal*(animal: var AnimalState, timeOfDay: int,
                happinessDrain: int, autoPet = false,
                professions: Professions = default(Professions)): PetResult =
  ## FarmAnimal.pet (FarmAnimal.cs:693-795), without the emote/sound/XP.
  ## Past 19:00 a manual pet is refused with the "trying to sleep" line
  ## (:703-707); a second interaction opens the animal info menu (:770-773).
  if not autoPet and timeOfDay >= 1900:
    result.asleep = true
    return
  if autoPet and animal.wasAutoPet:
    return
  if not animal.wasPet:
    if not autoPet:
      animal.wasPet = true
    let gain = if animal.wasAutoPet: 7
               elif autoPet: 8
               else: 15
    animal.friendship = min(MaxFriendship, animal.friendship + gain)
    let happyGain = max(5, 30 + happinessDrain)
    animal.happiness = min(MaxHappiness, animal.happiness + happyGain)
    # Coopmaster/Shepherd extra pet gain (FarmAnimal.cs:770-776): +15
    # friendship and another happiness chunk for the matching species.
    let isCoop = isCoopSpecies(animal.kind)
    let professionBoost = not autoPet and
      ((isCoop and professions.has(PrCoopmaster)) or
       (not isCoop and professions.has(PrShepherd)))
    if professionBoost:
      animal.friendship = min(MaxFriendship, animal.friendship + 15)
      animal.happiness = min(MaxHappiness, animal.happiness + happyGain)
    if autoPet:
      animal.wasAutoPet = true
    result.petted = true
    result.friendshipGain = gain + (if professionBoost: 15 else: 0)
    result.happinessGain = happyGain * (if professionBoost: 2 else: 1)
  elif not autoPet:
    result.openedInfo = true

proc collectProduce*(animal: var AnimalState): Option[FloorItem] =
  ## Takes the produce an animal of HarvestType.Collect carries
  ## (FarmAnimal.cs:1057-1061): the caller adds it to the inventory.
  if animal.currentProduce.len == 0:
    return none(FloorItem)
  result = some(FloorItem(itemId: animal.currentProduce,
                          quality: animal.produceQuality,
                          tileX: animal.tileX, tileY: animal.tileY))
  animal.currentProduce = ""

proc collectFloorItem*(coop: var CoopState, index: int): Option[FloorItem] =
  ## Picks up one overnight drop from the coop floor.
  if index < 0 or index >= coop.floor.len:
    return none(FloorItem)
  result = some(coop.floor[index])
  coop.floor.delete(index)

# --- species names and ownership -------------------------------------------

proc animalKindFor*(typeName: string): Option[AnimalKind] =
  ## Maps a Data/FarmAnimals key (also the save's <type> text) to the enum.
  ## Unknown and modded species stay untyped in the DOM.
  case typeName.strip
  of "White Chicken": some(akWhiteChicken)
  of "Brown Chicken": some(akBrownChicken)
  of "Blue Chicken": some(akBlueChicken)
  of "Void Chicken": some(akVoidChicken)
  of "Golden Chicken": some(akGoldenChicken)
  of "Duck": some(akDuck)
  of "Rabbit": some(akRabbit)
  of "Dinosaur": some(akDinosaur)
  of "White Cow": some(akWhiteCow)
  of "Brown Cow": some(akBrownCow)
  of "Goat": some(akGoat)
  of "Sheep": some(akSheep)
  of "Pig": some(akPig)
  of "Ostrich": some(akOstrich)
  else: none(AnimalKind)

proc typeName*(kind: AnimalKind): string =
  ## Inverse of animalKindFor; the exact Data/FarmAnimals key.
  case kind
  of akWhiteChicken: "White Chicken"
  of akBrownChicken: "Brown Chicken"
  of akBlueChicken: "Blue Chicken"
  of akVoidChicken: "Void Chicken"
  of akGoldenChicken: "Golden Chicken"
  of akDuck: "Duck"
  of akRabbit: "Rabbit"
  of akDinosaur: "Dinosaur"
  of akWhiteCow: "White Cow"
  of akBrownCow: "Brown Cow"
  of akGoat: "Goat"
  of akSheep: "Sheep"
  of akPig: "Pig"
  of akOstrich: "Ostrich"

proc addAnimal*(animals: var seq[AnimalState], animal: AnimalState,
                maxOccupants: int): bool =
  ## AnimalHouse.adoptAnimal capacity gate (AnimalHouse.cs:53,
  ## isFull at :53-56; PurchaseAnimalsMenu.cs:403-427).
  if maxOccupants > 0 and animals.len >= maxOccupants:
    return false
  animals.add animal
  true

proc animalIndex*(animals: seq[AnimalState], id: int): int =
  for i, animal in animals:
    if animal.id == id:
      return i
  -1

proc renameAnimal*(animals: var seq[AnimalState], index: int,
                   name: string): bool =
  ## AnimalQueryMenu name field (AnimalQueryMenu.cs text box).
  if index < 0 or index >= animals.len or name.strip.len == 0:
    return false
  animals[index].name = name.strip
  true

proc sellAnimal*(animals: var seq[AnimalState], index: int,
                 sellPrice: int): Option[AnimalState] =
  ## AnimalQueryMenu "Sell" (AnimalQueryMenu.cs): removes the animal and
  ## returns it so the caller can credit sellPrice.
  if index < 0 or index >= animals.len:
    return none(AnimalState)
  result = some(animals[index])
  animals.delete(index)
  discard sellPrice

proc moveAnimal*(fromHouse, toHouse: var seq[AnimalState], index: int,
                 maxOccupants: int): bool =
  ## AnimalQueryMenu "Move" to another building with room.
  if index < 0 or index >= fromHouse.len:
    return false
  if maxOccupants > 0 and toHouse.len >= maxOccupants:
    return false
  toHouse.add fromHouse[index]
  fromHouse.delete(index)
  true

