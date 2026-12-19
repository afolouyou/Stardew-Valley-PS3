## The farm pet: typed state, adoption gate and a simple wander AI.
##
## Pure simulation module: no render, platform, content or save_xml imports.
## The pet is an NPC character in the FarmHouse in vanilla; the save layer
## types its <characters> entry into model.PetState.
##
## Vanilla references (1.6.15 decompilation):
##   Pet.cs:21-25          type ids "Cat" and "Dog".
##   Pet.cs:30-73          petId, petType, whichBreed, friendshipTowardFarmer
##                         (0..1000).
##   Pet.cs:431-497        dayUpdate: watered bowl +6, dry bowl -10 (floor 0),
##                         a pet with no bowl loses 10/day.
##   GameLocation.cs:11063 Marnie's adoption option appears in year 2+ with no
##                         pet, or once Marnie's adoption mail is set.
##   GameLocation.cs:12344 "Marnie_Adopt" opens the PetAdoption shop.
##   Farmer.cs:5965-6022   getPet/hasPet scan location characters.
##   Pet.cs:249-300        breed data comes from Data/Pets.
##
## Movement here is deliberately simpler than Pet.cs's push/follow/sleep AI:
## it is a bounded one-tile wander driven by a caller-supplied passability
## predicate, enough for a visible pet in the house without pretending to
## reproduce the full pathfinding.

import std/[options]
import ./[model, rng]

const
  PetTypeCat* = "Cat"
  PetTypeDog* = "Dog"
  ## Pet.cs:72-73 friendship range.
  PetMaxFriendship* = 1000
  ## Pet.cs:465-473 bowl/day deltas.
  PetWateredGain* = 6
  PetDryLoss* = 10
  ## GameLocation.cs:11063.
  PetAdoptionMinYear* = 2

proc hasPet*(pet: Option[PetState]): bool =
  pet.isSome

proc dayUpdate*(pet: var PetState, bowlWatered: bool, hasBowl = true): int =
  ## Pet.dayUpdate friendship change (Pet.cs:455-475), clamped to 0..1000.
  ## Returns the delta actually applied.
  let before = pet.friendship
  if not hasBowl:
    pet.friendship = max(0, pet.friendship - PetDryLoss)
  elif bowlWatered:
    pet.friendship = min(PetMaxFriendship, pet.friendship + PetWateredGain)
  else:
    pet.friendship = max(0, pet.friendship - PetDryLoss)
  pet.friendship - before

proc canAdoptPet*(year: int, alreadyHasPet: bool, marnieMail: bool): bool =
  ## GameLocation.cs:11063: year 2+ and no pet, or Marnie already wrote.
  (year >= PetAdoptionMinYear and not alreadyHasPet) or marnieMail

proc adoptPet*(pet: var Option[PetState], petType, breed, name: string,
               tileX, tileY: int): bool =
  ## Create the pet the adoption shop would place in the FarmHouse. Refuses a
  ## second pet and an unknown type, mirroring the shop's one-pet rule.
  if pet.isSome:
    return false
  if petType != PetTypeCat and petType != PetTypeDog:
    return false
  pet = some(PetState(name: name, petType: petType, breed: breed,
                      friendship: 0, tileX: tileX, tileY: tileY, facing: 2))
  true

proc wander*(pet: var PetState, rng: var CompatRandom,
             passable: proc(tx, ty: int): bool,
             minX, maxX, minY, maxY: int): bool =
  ## One bounded wander step: pick a direction, move one tile when the target
  ## is inside the room and passable. Returns true when the pet moved.
  const dx = [0, 1, 0, -1]   # up, right, down, left
  const dy = [-1, 0, 1, 0]
  let dir = int(rng.nextInt(4))
  pet.facing = dir
  let nx = pet.tileX + dx[dir]
  let ny = pet.tileY + dy[dir]
  if nx < minX or nx > maxX or ny < minY or ny > maxY:
    return false
  if not passable(nx, ny):
    return false
  pet.tileX = nx
  pet.tileY = ny
  true
