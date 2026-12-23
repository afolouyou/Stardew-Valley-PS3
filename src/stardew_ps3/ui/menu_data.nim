## Host-independent gathering of the GameMenu page data from real save state.
##
## Pure over sim/content: it reads the typed GameSave view and the loaded
## ContentData, never the DOM, the renderer or the platform. The host calls it
## once per menu frame and hands the result to both the input handler and the
## renderer.

import std/[algorithm, options, sets, strutils, tables]
import ../sim/[achievements, animals, calendar, cooking, fishing, gifting, items, model, professions]
import ../content/[data, cooking_data, map, warps]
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
  typeName(kind)

proc buildSkills(save: GameSave): seq[SkillInfo] =
  ## SkillsPage.cs:152-197 draws six bars: the five XP skills plus luck
  ## (luck has no XP, only professions/rings/buffs, Farmer.cs:1615).
  result = @[
    SkillInfo(name: "Farming", level: save.farmer.farmingLevel,
              xp: save.farmer.farmingXp, tracked: true, kind: 0),
    SkillInfo(name: "Fishing", level: save.farmer.fishingLevel,
              xp: save.farmer.fishingExperience, tracked: true, kind: 3),
    SkillInfo(name: "Foraging", level: save.farmer.foragingLevel,
              xp: save.farmer.foragingXp, tracked: true, kind: 2),
    SkillInfo(name: "Mining", level: save.farmer.miningLevel,
              xp: save.farmer.miningXp, tracked: true, kind: 1),
    SkillInfo(name: "Combat", level: save.farmer.combatLevel,
              xp: save.farmer.combatXp, tracked: true, kind: 4),
    SkillInfo(name: "Luck", level: save.farmer.luckLevel,
              xp: -1, tracked: true, kind: 5)]

type
  GiftLogCategoryDef = tuple[key, name: string, categories: seq[int]]

const
  ## ProfileMenu.itemCategories (ProfileMenu.cs:133-145), same order. An empty
  ## `categories` list marks the two special tabs: liked gifts filters by
  ## taste, misc takes everything no other tab claimed.
  GiftLogCategories: array[10, GiftLogCategoryDef] = [
    (key: "Profile_Gift_Category_LikedGifts", name: "Liked Gifts", categories: @[]),
    (key: "Profile_Gift_Category_FruitsAndVegetables", name: "Fruits & Vegetables", categories: @[-75, -79]),
    (key: "Profile_Gift_Category_AnimalProduce", name: "Animal Produce", categories: @[-6, -5, -14, -18]),
    (key: "Profile_Gift_Category_ArtisanItems", name: "Artisan Items", categories: @[-26]),
    (key: "Profile_Gift_Category_CookedItems", name: "Cooked Items", categories: @[-7]),
    (key: "Profile_Gift_Category_ForagedItems", name: "Foraged Items", categories: @[-80, -81, -23, -17]),
    (key: "Profile_Gift_Category_Fish", name: "Fish", categories: @[-4]),
    (key: "Profile_Gift_Category_Ingredients", name: "Ingredients", categories: @[-27, -25]),
    (key: "Profile_Gift_Category_MineralsAndGems", name: "Minerals & Gems", categories: @[-15, -12, -2]),
    (key: "Profile_Gift_Category_Misc", name: "Misc", categories: @[])]

proc tasteLabel(taste: GiftTaste): string =
  case taste
  of gtLove, gtStardropTea: "Loved"
  of gtLike: "Liked"
  of gtNeutral: "Neutral"
  of gtDislike: "Disliked"
  of gtHate: "Hated"

proc buildGiftLog*(save: GameSave, content: ContentData,
                   npcName: string): seq[GiftLogCategory] =
  ## ProfileMenu's gift log (ProfileMenu.cs:193-250, :299-355). Vanilla walks
  ## every object type definition but only keeps items whose taste the player
  ## has revealed; hasGiftTasteBeenRevealed is exactly a giftedItems entry
  ## (Farmer.cs:3176-3200), so the revealed item ids are that dictionary's
  ## keys. Each item lands in every matching category tab; Misc only takes
  ## what no other tab claimed. Items are sorted by name for a stable page.
  result = @[]
  if not save.farmer.giftedItems.hasKey(npcName):
    return
  for def in GiftLogCategories:
    result.add GiftLogCategory(key: def.key, name: def.name)
  var itemIds: seq[string] = @[]
  for itemId in save.farmer.giftedItems[npcName].keys:
    if content.objects.hasKey(itemId):
      itemIds.add itemId
  itemIds.sort()
  for itemId in itemIds:
    let row = content.objects[itemId]
    var item = initItemStack("Object", itemId, 1)
    item.applyObjectData(row)
    let taste = tasteFor(content.giftTastes, npcName, item,
                         tags = row.contextTags)
    var claimed = false
    for index, def in GiftLogCategories:
      var matches = false
      if def.key == "Profile_Gift_Category_LikedGifts":
        matches = taste in {gtLove, gtLike}
      elif def.categories.len > 0:
        matches = row.category in def.categories
      if matches:
        claimed = true
        result[index].items.add GiftLogItem(
          itemId: itemId, name: objectName(content, itemId),
          taste: tasteLabel(taste))
    if not claimed:
      for index, def in GiftLogCategories:
        if def.key == "Profile_Gift_Category_Misc":
          result[index].items.add GiftLogItem(
            itemId: itemId, name: objectName(content, itemId),
            taste: tasteLabel(taste))
          break

proc buildSocial(save: GameSave, content: ContentData = ContentData(),
                 birthdayFor: proc(name: string): string = nil): seq[SocialEntry] =
  ## One row per <friendshipData> entry. The birthday lives in
  ## Data/Characters, not the save, so the host passes a lookup; without one
  ## the field stays empty instead of being guessed.
  for name, friendship in save.friendships.pairs:
    let lastGift =
      if friendship.lastGiftDate.isSome:
        let d = friendship.lastGiftDate.get
        seasonName(d.season) & " " & $d.day & ", Year " & $d.year
      else: ""
    result.add SocialEntry(
      name: name,
      points: friendship.points,
      hearts: heartsForPoints(friendship.points),
      status: statusName(friendship.status),
      giftsThisWeek: friendship.giftsThisWeek,
      giftsToday: friendship.giftsToday,
      talkedToToday: friendship.talkedToToday,
      birthday: (if birthdayFor.isNil: "" else: birthdayFor(name)),
      lastGift: lastGift,
      giftLog: buildGiftLog(save, content, name))
  result.sort(proc(a, b: SocialEntry): int = cmp(a.name, b.name))

proc buildAnimals(save: GameSave): seq[AnimalEntry] =
  ## One entry per FarmAnimal, kept in building order so the page can group by
  ## <buildingIndex>. Inside a building the rows follow AnimalPage.FindAnimals
  ## (AnimalPage.cs:188-190): base type, type, friendship descending.
  for buildingIndex, building in save.buildings:
    var rows: seq[AnimalEntry]
    for animal in building.animals:
      rows.add AnimalEntry(
        name: animal.name,
        species: speciesName(animal.kind),
        building: building.buildingType,
        buildingIndex: buildingIndex,
        id: animal.id,
        friendship: animal.friendship,
        happiness: animal.happiness,
        age: animal.age,
        daysOwned: animal.daysOwned,
        wasPet: animal.wasPet,
        wasAutoPet: animal.wasAutoPet,
        mood: animal.moodMessage,
        produce: animal.currentProduce,
        produceReady: animal.currentProduce.len > 0)
    rows.sort(proc(a, b: AnimalEntry): int =
      result = cmp(a.species, b.species)
      if result == 0:
        result = cmp(b.friendship, a.friendship))
    result.add rows

proc buildPowers(save: GameSave): seq[PowerEntry] =
  for power in PowerMails:
    result.add PowerEntry(name: power.name, mailId: power.mail,
                          owned: save.hasMail(power.mail))

proc localId(qualifiedId: string): string =
  ## "(O)145" -> "145"; already-local ids pass through.
  if qualifiedId.len > 3 and qualifiedId[0] == '(' and qualifiedId[2] == ')':
    qualifiedId[3 .. ^1]
  else:
    qualifiedId

proc mailTitle(body: string): string =
  ## Data/Mail rows end with a "[#]Title" segment (Mail.cs / LetterViewerMenu).
  let marker = body.rfind("[#]")
  if marker >= 0:
    body[marker + 3 .. ^1].strip
  else:
    ""

proc buildCollections(save: GameSave, content: ContentData,
                      fishTable: FishTable, cooking: CookingData,
                      achievementDefs: seq[AchievementDef]): CollectionsData =
  ## Fish: every Data/Fish row, marked with the saved <fishCaught> entries.
  var fishIds: seq[string]
  for itemId in fishTable.keys:
    fishIds.add itemId
  fishIds.sort(proc(a, b: string): int = cmp(fishTable[a].name, fishTable[b].name))
  for itemId in fishIds:
    let fish = fishTable[itemId]
    var caught = 0
    var maxSize = 0
    for entry in save.farmer.fishCaught:
      if localId(entry.itemId) == itemId:
        caught += entry.count
        maxSize = max(maxSize, entry.maxSize)
    result.fish.add CollectionEntry(
      name: (if fish.name.len > 0: fish.name else: itemId),
      detail: (if caught > 0: $caught & " caught, max " & $maxSize & " cm"
               else: "Not caught yet"),
      got: caught > 0)
  if fishTable.len == 0:
    # No Data/Fish staged: keep the old caught-only list instead of showing an
    # empty tab.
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
    let known = save.farmer.knownRecipes.contains(recipe)
    result.crafting.add CollectionEntry(
      name: recipe,
      detail: (if known: "Learned" else: "Not learned"),
      got: known,
      itemId: (if content.craftingRecipes.hasKey(recipe) and
                  content.craftingRecipes[recipe].outputs.len > 0:
                 content.craftingRecipes[recipe].outputs[0].itemId
               else: ""))

  var cookingNames: seq[string]
  for name in cooking.recipes.keys:
    cookingNames.add name
  cookingNames.sort()
  for name in cookingNames:
    let known = save.farmer.knownCookingRecipes.contains(name)
    let recipe = cooking.recipes[name]
    result.cooking.add CollectionEntry(
      name: name,
      detail: (if known: "Known" else: "Not learned") & "  (" &
              $recipe.ingredients.len & " ingredients)",
      got: known,
      itemId: (if recipe.outputs.len > 0: recipe.outputs[0].itemId else: ""))

  var achievements = achievementDefs
  achievements.sort(proc(a, b: AchievementDef): int =
    result = cmp(a.sortOrder, b.sortOrder)
    if result == 0: result = cmp(a.index, b.index))
  for def in achievements:
    let earned = def.index in save.farmer.achievements
    result.achievements.add CollectionEntry(
      name: (if earned or not def.secret: def.name else: "???"),
      detail: (if earned: def.description else: "Locked"),
      got: earned)
  # Defs missing from the dump still list the indices the save carries.
  if achievementDefs.len == 0:
    var ids: seq[int]
    for id in save.farmer.achievements:
      ids.add id
    ids.sort()
    for id in ids:
      result.achievements.add CollectionEntry(name: "Achievement " & $id,
                                              detail: "Earned", got: true)

  for mail in save.farmer.mail.received:
    let body = if content.mail.hasKey(mail): content.mail[mail] else: ""
    let title = mailTitle(body)
    result.letters.add CollectionEntry(
      name: (if title.len > 0: title else: mail),
      detail: mail & (if body.len > 0: "  (" & $body.len & " chars)" else: ""),
      got: true)


proc buildMapExits(map: GameMap): seq[string] =
  ## Distinct warp destinations of the loaded location, in map order.
  for warp in parseWarps(map):
    if warp.targetName.len > 0 and warp.targetName notin result:
      result.add warp.targetName

proc buildMenuData*(save: GameSave, content: ContentData, map: GameMap,
                    dateText: string,
                    fishTable: FishTable = default(FishTable),
                    cooking: CookingData = CookingData(),
                    achievementDefs: seq[AchievementDef] = @[],
                    birthdayFor: proc(name: string): string = nil): MenuData =
  ## One snapshot for the pages. Everything comes from the typed save view or
  ## the loaded map; missing systems stay empty instead of being guessed.
  result.playerName = save.farmer.name
  result.farmName = save.farmer.farmName
  result.money = save.farmer.money
  # Farmer.totalMoneyEarned is a stats counter in 1.6 (Farmer.cs: totalMoneyEarned
  # reads stats); the save layer keeps it in playerStats.
  result.totalEarnings =
    int64(save.farmer.playerStats.getOrDefault("totalMoneyEarned", 0))
  result.dateText = dateText
  result.locationName = map.name
  result.skills = buildSkills(save)
  result.luck = effectiveDailyLuck(save)
  result.luckLevel = save.farmer.luckLevel
  result.professions = professionNames(save.farmer)
  for id in save.farmer.professions:
    result.professionIds.add id
  result.professionIds.sort()
  result.social = buildSocial(save, content, birthdayFor)
  result.animals = buildAnimals(save)
  result.powers = buildPowers(save)
  result.collections = buildCollections(save, content, fishTable, cooking,
                                        achievementDefs)
  result.mapExits = buildMapExits(map)
