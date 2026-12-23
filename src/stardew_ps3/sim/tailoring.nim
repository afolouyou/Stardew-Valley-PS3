## Tailoring and dyeing rules: the sewing machine's recipe lookup, clothing
## dyeing and the six-pot dye bench. Pure: no render, host or platform imports.
##
## Vanilla anchors:
##   TailoringMenu.IsValidCraft        TailoringMenu.cs:790-812
##   TailoringMenu.CraftItem           TailoringMenu.cs:824-873
##   TailoringMenu.GetRecipeForItems   TailoringMenu.cs:756-769
##   TailoringMenu.GetDyeColor         TailoringMenu.cs:701-716
##   TailoringMenu.DyeItems            TailoringMenu.cs:718-750
##   TailoringMenu.ConvertLegacyItemId TailoringMenu.cs:877-896
##   Clothing.Dye                      Clothing.cs:197-204
##   Utility.MoveTowards               Utility.cs:2570-2577
##   ItemContextTagManager.GetColorFromTags  ItemContextTagManager.cs:393-477
##   DyeMenu.validPotColors            DyeMenu.cs:34-42
##   Boots.applyStats                  Boots.cs:98-113
##
## The colour a pot dyes is chosen by the player in CharacterCustomization in
## vanilla; the basic port menu applies the average of the six pot colours and
## documents that as the deviation.

import std/[math, options, strutils]
import ./items

type
  RgbColor* = object
    r*, g*, b*, a*: int

  TailorRecipe* = object
    ## One Data/TailoringRecipes row as TailoringMenu reads it.
    firstItemTags*: seq[string]
    secondItemTags*: seq[string]
    craftedItemId*: string
    craftedItemIds*: seq[string]
    craftedItemIdFeminine*: string

  TailorResultKind* = enum
    trkNone, trkDye, trkMergeBoots, trkItem

  TailorResult* = object
    kind*: TailorResultKind
    item*: Option[ItemStack]
    message*: string

const
  ClothesColorTag* = "clothesColor:"
  PrismaticTag* = "color_prismatic"
    ## TailoringMenu.cs:802, :837.
  WhiteColor* = RgbColor(r: 255, g: 255, b: 255, a: 255)
  DyePotGroups*: array[6, seq[string]] = [
    @["color_red", "color_salmon", "color_dark_red", "color_pink"],
    @["color_orange", "color_dark_orange", "color_dark_brown", "color_brown",
      "color_copper"],
    @["color_yellow", "color_dark_yellow", "color_gold", "color_sand"],
    @["color_green", "color_dark_green", "color_lime", "color_yellow_green",
      "color_jade"],
    @["color_blue", "color_dark_blue", "color_dark_cyan", "color_light_cyan",
      "color_cyan", "color_aquamarine"],
    @["color_purple", "color_dark_purple", "color_dark_pink",
      "color_pale_violet_red", "color_poppyseed", "color_iridium"]]

proc hasTag*(item: ItemStack, tag: string): bool =
  ## Item.HasContextTag for the tags ItemStack carries.
  tag in item.contextTags

proc colorFromTags*(tags: openArray[string]): Option[RgbColor] =
  ## ItemContextTagManager.GetColorFromTags (ItemContextTagManager.cs:393-477).
  ## The table stops at the same named colours; an unknown color_* tag yields
  ## none, exactly like the switch falling through.
  for tag in tags:
    if not tag.toLowerAscii.startsWith("color_"):
      continue
    case tag.toLowerAscii
    of "color_black": return some(RgbColor(r: 45, g: 45, b: 45, a: 255))
    of "color_gray": return some(RgbColor(r: 128, g: 128, b: 128, a: 255))
    of "color_white": return some(RgbColor(r: 255, g: 255, b: 255, a: 255))
    of "color_pink": return some(RgbColor(r: 255, g: 163, b: 186, a: 255))
    of "color_red": return some(RgbColor(r: 220, g: 0, b: 0, a: 255))
    of "color_orange": return some(RgbColor(r: 255, g: 128, b: 0, a: 255))
    of "color_yellow": return some(RgbColor(r: 255, g: 230, b: 0, a: 255))
    of "color_green": return some(RgbColor(r: 10, g: 143, b: 0, a: 255))
    of "color_blue": return some(RgbColor(r: 46, g: 85, b: 183, a: 255))
    of "color_purple": return some(RgbColor(r: 115, g: 41, b: 181, a: 255))
    of "color_brown": return some(RgbColor(r: 130, g: 73, b: 37, a: 255))
    of "color_light_cyan": return some(RgbColor(r: 180, g: 255, b: 255, a: 255))
    of "color_cyan": return some(RgbColor(r: 0, g: 255, b: 255, a: 255))
    of "color_aquamarine": return some(RgbColor(r: 127, g: 255, b: 212, a: 255))
    of "color_sea_green": return some(RgbColor(r: 46, g: 139, b: 87, a: 255))
    of "color_lime": return some(RgbColor(r: 0, g: 255, b: 0, a: 255))
    of "color_yellow_green": return some(RgbColor(r: 173, g: 255, b: 47, a: 255))
    of "color_pale_violet_red":
      return some(RgbColor(r: 219, g: 112, b: 147, a: 255))
    of "color_salmon": return some(RgbColor(r: 255, g: 85, b: 95, a: 255))
    of "color_jade": return some(RgbColor(r: 130, g: 158, b: 93, a: 255))
    of "color_sand": return some(RgbColor(r: 255, g: 222, b: 173, a: 255))
    of "color_poppyseed": return some(RgbColor(r: 82, g: 47, b: 153, a: 255))
    of "color_dark_red": return some(RgbColor(r: 139, g: 0, b: 0, a: 255))
    of "color_dark_orange": return some(RgbColor(r: 255, g: 140, b: 0, a: 255))
    of "color_dark_yellow": return some(RgbColor(r: 184, g: 134, b: 11, a: 255))
    of "color_dark_green": return some(RgbColor(r: 0, g: 100, b: 0, a: 255))
    of "color_dark_blue": return some(RgbColor(r: 0, g: 0, b: 139, a: 255))
    of "color_dark_purple": return some(RgbColor(r: 148, g: 0, b: 211, a: 255))
    of "color_dark_pink": return some(RgbColor(r: 255, g: 20, b: 147, a: 255))
    of "color_dark_cyan": return some(RgbColor(r: 0, g: 139, b: 139, a: 255))
    of "color_dark_gray": return some(RgbColor(r: 169, g: 169, b: 169, a: 255))
    of "color_dark_brown": return some(RgbColor(r: 139, g: 69, b: 19, a: 255))
    of "color_gold": return some(RgbColor(r: 255, g: 215, b: 0, a: 255))
    of "color_copper": return some(RgbColor(r: 179, g: 85, b: 0, a: 255))
    of "color_iron": return some(RgbColor(r: 197, g: 213, b: 224, a: 255))
    of "color_iridium": return some(RgbColor(r: 105, g: 15, b: 255, a: 255))
    else: discard
  none(RgbColor)


proc dyePotSwatch*(index: int): uint32 =
  ## ARGB preview of one DyeMenu pot family: the first colour of
  ## DyePotGroups[index] (the same table the pot line names). 0 = no swatch.
  if index < 0 or index >= DyePotGroups.len:
    return 0
  let color = colorFromTags(@[DyePotGroups[index][0]])
  if color.isNone:
    return 0
  let c = color.get
  0xFF000000'u32 or (uint32(c.r) shl 16) or (uint32(c.g) shl 8) or
    uint32(c.b)

proc dyeColor*(item: ItemStack): Option[RgbColor] =
  ## TailoringMenu.GetDyeColor (TailoringMenu.cs:701-716): a prismatic shard is
  ## white, a ColoredObject keeps its stored colour, everything else reads the
  ## context tags. ItemStack carries no ColoredObject colour field, so a
  ## coloured object is represented by its color_* tag like any other item.
  if item.itemId == "74":
    return some(WhiteColor)
  colorFromTags(item.contextTags)

proc dyeStrength*(item: ItemStack): float =
  ## TailoringMenu.DyeItems (TailoringMenu.cs:729-737).
  if item.hasTag("dye_strong"): 1.0
  elif item.hasTag("dye_medium"): 0.5
  else: 0.25

proc moveTowards*(value, target, delta: float): float =
  ## Utility.MoveTowards (Utility.cs:2570-2577).
  if abs(target - value) <= delta: target
  else: value + (if target > value: delta else: -delta)

proc toByte(value: float): int =
  ## XNA's Color(float,...) constructor truncates the 0..1 channel.
  int(clamp(value, 0.0, 1.0) * 255.0)

proc dyeTowards*(current, dye: RgbColor, strength: float): RgbColor =
  ## Clothing.Dye (Clothing.cs:197-204) over Utility.MoveTowards.
  RgbColor(
    r: toByte(moveTowards(float(current.r) / 255.0, float(dye.r) / 255.0, strength)),
    g: toByte(moveTowards(float(current.g) / 255.0, float(dye.g) / 255.0, strength)),
    b: toByte(moveTowards(float(current.b) / 255.0, float(dye.b) / 255.0, strength)),
    a: toByte(moveTowards(float(current.a) / 255.0, float(dye.a) / 255.0, strength)))

proc clothesColor*(item: ItemStack): RgbColor =
  ## The `clothesColor:r,g,b,a` tag, defaulting to Clothing's white
  ## (Clothing.cs:50-51).
  for tag in item.contextTags:
    if tag.startsWith(ClothesColorTag):
      let parts = tag[ClothesColorTag.len .. ^1].split(',')
      if parts.len == 4:
        try:
          return RgbColor(r: parseInt(parts[0]), g: parseInt(parts[1]),
                          b: parseInt(parts[2]), a: parseInt(parts[3]))
        except ValueError:
          discard
  WhiteColor

proc setClothesColor*(item: var ItemStack, color: RgbColor) =
  var tags: seq[string]
  for tag in item.contextTags:
    if not tag.startsWith(ClothesColorTag):
      tags.add tag
  tags.add ClothesColorTag & $color.r & "," & $color.g & "," & $color.b & "," &
           $color.a
  item.contextTags = tags

proc isClothing*(item: ItemStack): bool =
  item.itemType in ["Shirt", "Pants", "Clothing"]

proc dyeItems*(clothing: var ItemStack, dye: ItemStack,
               strengthOverride = -1.0): bool =
  ## TailoringMenu.DyeItems (TailoringMenu.cs:718-750). A prismatic shard dyes
  ## white and marks the clothing prismatic.
  if not clothing.isClothing:
    return false
  if dye.itemId == "74":
    clothing.setClothesColor(WhiteColor)
    if PrismaticTag notin clothing.contextTags:
      clothing.contextTags.add PrismaticTag
    return true
  let color = dyeColor(dye)
  if color.isNone:
    return false
  let strength = if strengthOverride >= 0: strengthOverride
                 else: dyeStrength(dye)
  clothing.setClothesColor(dyeTowards(clothesColor(clothing), color.get, strength))
  true

proc requiredTagsMatch*(item: ItemStack, required: openArray[string]): bool =
  ## TailoringMenu.HasRequiredTags (TailoringMenu.cs:774-788): every required
  ## tag must be present, and an empty requirement never matches.
  if required.len == 0:
    return false
  for tag in required:
    if not item.hasTag(tag):
      return false
  true

proc recipeForItems*(recipes: openArray[TailorRecipe],
                     left, right: ItemStack): Option[TailorRecipe] =
  ## TailoringMenu.GetRecipeForItems (TailoringMenu.cs:756-769).
  for recipe in recipes:
    if requiredTagsMatch(left, recipe.firstItemTags) and
       requiredTagsMatch(right, recipe.secondItemTags):
      return some(recipe)
  none(TailorRecipe)

proc canDye*(clothing: ItemStack): bool =
  ## The dyeable half of Clothing, approximated by type: Data/Shirts and
  ## Data/Pants `CanBeDyed` live in content/equipment_data, so the host checks
  ## that flag before offering the action.
  clothing.isClothing

proc isValidCraft*(left, right: ItemStack,
                   recipes: openArray[TailorRecipe]): bool =
  ## TailoringMenu.IsValidCraft (TailoringMenu.cs:790-812).
  if left.itemType == "Boots" and right.itemType == "Boots":
    return true
  if left.canDye:
    if right.hasTag(PrismaticTag) or dyeColor(right).isSome:
      return true
  recipeForItems(recipes, left, right).isSome

proc convertLegacyItemId*(id: string): string =
  ## TailoringMenu.ConvertLegacyItemId (TailoringMenu.cs:877-896).
  try:
    let value = parseInt(id)
    if value < 0: return "(O)" & $(-value)
    if value >= 2000 and value < 3000: return "(H)" & $(value - 2000)
    if value >= 1000: return "(S)" & $value
    return "(P)" & $value
  except ValueError:
    return id

proc itemTypeForId(id: string): string =
  if id.startsWith("(H)"): "Hat"
  elif id.startsWith("(S)"): "Shirt"
  elif id.startsWith("(P)"): "Pants"
  elif id.startsWith("(B)"): "Boots"
  elif id.startsWith("(W)"): "MeleeWeapon"
  elif id.startsWith("(F)"): "Furniture"
  else: "Object"

proc craftItem*(left, right: ItemStack, recipes: openArray[TailorRecipe],
                rngIndex = 0): TailorResult =
  ## TailoringMenu.CraftItem (TailoringMenu.cs:824-873).
  if left.itemType == "Boots" and right.itemType == "Boots":
    # Boots.applyStats copies the applied boots' stats, price and display.
    var merged = left
    merged.defenseBonus = right.defenseBonus
    merged.immunityBonus = right.immunityBonus
    merged.price = right.price
    return TailorResult(kind: trkMergeBoots, item: some(merged))
  if left.canDye:
    if right.hasTag(PrismaticTag):
      var dyed = left
      if PrismaticTag notin dyed.contextTags:
        dyed.contextTags.add PrismaticTag
      return TailorResult(kind: trkDye, item: some(dyed))
    var dyed = left
    if dyeItems(dyed, right):
      return TailorResult(kind: trkDye, item: some(dyed))
  let recipe = recipeForItems(recipes, left, right)
  if recipe.isSome:
    let row = recipe.get
    var id = row.craftedItemId
    if row.craftedItemIds.len > 0:
      id = row.craftedItemIds[max(0, rngIndex) mod row.craftedItemIds.len]
    id = convertLegacyItemId(id)
    var made = initItemStack(itemTypeForId(id),
                             if id.len > 3 and id[0] == '(': id[3 .. ^1] else: id,
                             1)
    if made.isClothing:
      discard dyeItems(made, right, 1.0)
    return TailorResult(kind: trkItem, item: some(made))
  TailorResult(kind: trkNone, message: "That doesn't make anything.")

proc potIndexFor*(item: ItemStack): int =
  ## DyeMenu.GetPotIndex (DyeMenu.cs:302-320): the first pot group whose
  ## colour tags match the item.
  for i, group in DyePotGroups:
    for tag in group:
      if item.hasTag(tag):
        return i
  -1

proc canDyePots*(pots: openArray[Option[ItemStack]]): bool =
  ## DyeMenu.CanDye (DyeMenu.cs:402-412): every pot filled.
  if pots.len != DyePotGroups.len:
    return false
  for pot in pots:
    if pot.isNone:
      return false
  true

proc averagePotColor*(pots: openArray[Option[ItemStack]]): RgbColor =
  ## Port choice: vanilla hands the player to CharacterCustomization to pick a
  ## colour (DyeMenu.cs:386). The basic menu averages the six pot colours
  ## instead, so the consumed items still produce one deterministic result.
  var count = 0
  var sum = RgbColor(a: 255)
  for pot in pots:
    if pot.isNone:
      continue
    let color = dyeColor(pot.get)
    if color.isNone:
      continue
    sum.r += color.get.r
    sum.g += color.get.g
    sum.b += color.get.b
    inc count
  if count == 0:
    return WhiteColor
  RgbColor(r: sum.r div count, g: sum.g div count, b: sum.b div count, a: 255)
