## Host-independent gathering of the GameMenu page data from real save state.
##
## Pure over sim/content: it reads the typed GameSave view and the loaded
## ContentData, never the DOM, the renderer or the platform. The host calls it
## once per menu frame and hands the result to both the input handler and the
## renderer.

import std/[algorithm, sets, strutils, tables]
import ../sim/[animals, model]
import ../content/[data, map, warps]
import ./pages_common

const
  ## Special items whose vanilla properties are plain mail flags
  ## (Farmer.cs:1324-1450). Names follow the in-game item names.
  PowerMails* = [
    (name: "Rusty Key", mail: "HasRustyKey"),
    (name: "Skull Key", mail: "HasSkullKey"),
    (name: "Special Charm", mail: "HasSpecialCharm"),
    (name: "Magnifying Glass", mail: "HasMagnifyingGlass"),
    (name: "Dark Talisman", mail: "HasDarkTalisman"),
    (name: "Magic Ink", mail: "HasMagicInk"),
    (name: "Dwarvish Translation Guide", mail: "HasDwarvishTranslationGuide"),
    (name: "Club Card", mail: "HasClubCard"),
    (name: "Town Key", mail: "HasTownKey")]

proc hasMail(save: GameSave, id: string): bool =
  for entry in save.farmer.mail.received:
    if entry == id:
      return true

proc objectName(content: ContentData, qualifiedId: string): string =
  ## Objects are keyed by the local id in Data/Objects ("145"), while save
  ## dictionaries store the qualified form ("(O)145").
  var local = qualifiedId
  if local.len > 3 and local[0] == '(' and local[2] == ')':
    local = local[3 .. ^1]
  if content.objects.hasKey(local):
    let row = content.objects[local]
    if row.displayName.len > 0:
      return row.displayName
    if row.name.len > 0:
      return row.name
  qualifiedId

proc statusName(status: FriendshipStatus): string =
  case status
  of friendFriendly: "Friendly"
  of friendDated: "Dating"
  of friendEngaged: "Engaged"
  of friendMarried: "Married"
  of friendDivorced: "Divorced"

proc speciesName(kind: AnimalKind): string =
  case kind
  of akWhiteChicken: "White Chicken"
  of akBrownChicken: "Brown Chicken"

proc buildSkills(save: GameSave): seq[SkillInfo] =
  result = @[
    SkillInfo(name: "Farming", level: save.farmer.farmingLevel, xp: -1,
              tracked: true),
    SkillInfo(name: "Fishing", level: save.farmer.fishingLevel,
              xp: save.farmer.fishingExperience, tracked: true),
    SkillInfo(name: "Foraging", tracked: false),
    SkillInfo(name: "Mining", tracked: false),
    SkillInfo(name: "Combat", level: save.farmer.combatLevel,
              xp: save.farmer.combatXp, tracked: true)]

proc buildSocial(save: GameSave): seq[SocialEntry] =
  for name, friendship in save.friendships.pairs:
    result.add SocialEntry(
      name: name,
      points: friendship.points,
      hearts: heartsForPoints(friendship.points),
      status: statusName(friendship.status),
      giftsThisWeek: friendship.giftsThisWeek,
      talkedToToday: friendship.talkedToToday)
  result.sort(proc(a, b: SocialEntry): int = cmp(a.name, b.name))

proc buildAnimals(save: GameSave): seq[AnimalEntry] =
  for building in save.buildings:
    for animal in building.animals:
      result.add AnimalEntry(
        name: animal.name,
        species: speciesName(animal.kind),
        building: building.buildingType,
        friendship: animal.friendship,
        happiness: animal.happiness,
        age: animal.age,
        produceReady: animal.currentProduce.len > 0)

proc buildPowers(save: GameSave): seq[PowerEntry] =
  for power in PowerMails:
    result.add PowerEntry(name: power.name, mailId: power.mail,
                          owned: save.hasMail(power.mail))

proc buildCollections(save: GameSave,
                      content: ContentData): CollectionsData =
  for caught in save.farmer.fishCaught:
    result.fish.add CollectionEntry(
      name: content.objectName(caught.itemId),
      detail: $caught.count & " caught, max " & $caught.maxSize & " cm",
      got: true)

  var recipes = content.craftingRecipeOrder
  if recipes.len == 0:
    for name in content.craftingRecipes.keys:
      recipes.add name
  recipes.sort()
  for recipe in recipes:
    result.crafting.add CollectionEntry(
      name: recipe,
      detail: if save.farmer.knownRecipes.contains(recipe): "Learned"
              else: "Not learned",
      got: save.farmer.knownRecipes.contains(recipe))

  var achievements: seq[int]
  for id in save.farmer.achievements:
    achievements.add id
  achievements.sort()
  for id in achievements:
    result.achievements.add CollectionEntry(name: "Achievement " & $id,
                                            detail: "Earned", got: true)

  for mail in save.farmer.mail.received:
    result.letters.add CollectionEntry(name: mail, detail: "Received",
                                       got: true)

proc buildMapExits(map: GameMap): seq[string] =
  ## Distinct warp destinations of the loaded location, in map order.
  for warp in parseWarps(map):
    if warp.targetName.len > 0 and warp.targetName notin result:
      result.add warp.targetName

proc buildMenuData*(save: GameSave, content: ContentData, map: GameMap,
                    dateText: string): MenuData =
  ## One snapshot for the pages. Everything comes from the typed save view or
  ## the loaded map; missing systems stay empty instead of being guessed.
  result.playerName = save.farmer.name
  result.farmName = save.farmer.farmName
  result.money = save.farmer.money
  result.dateText = dateText
  result.locationName = map.name
  result.skills = buildSkills(save)
  result.luck = save.dailyLuck
  result.social = buildSocial(save)
  result.animals = buildAnimals(save)
  result.powers = buildPowers(save)
  result.collections = buildCollections(save, content)
  result.mapExits = buildMapExits(map)
