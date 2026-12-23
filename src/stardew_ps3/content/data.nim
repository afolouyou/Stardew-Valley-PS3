## Converted Data/Crops and Data/Objects tables. The conversion is done offline
## by tools/assetdump from the user's own installation; no game data is stored
## in the repository.

import std/[json, options, os, strutils, tables]
import ../sim/calendar
import ../sim/buffs
import ../sim/gift_data
import ../sim/minecart
import ./building_data
import ./equipment_data
import ./[monster_data, weapon_data]

type
  CropData* = object
    seedItemId*: string
    seasons*: set[Season]
    daysInPhase*: seq[int]
    regrowDays*: int
    isRaised*: bool
    isPaddyCrop*: bool
    needsWatering*: bool
    harvestItemId*: string
    harvestMinStack*: int
    harvestMaxStack*: int
    harvestMaxIncreasePerFarmingLevel*: int
    extraHarvestChance*: float64
    harvestMethod*: int
    harvestMinQuality*: int
    harvestMaxQuality*: Option[int]
    texture*: string
    spriteIndex*: int
    tintColors*: seq[string]
    customFields*: Table[string, string]

  FruitDropData* = object
    ## One Data/FruitTrees Fruit entry: the season gate (null = any) and the
    ## item query resolved to its plain item id by assetdump.
    season*: int          ## -1 when the JSON Season is null
    itemId*: string

  FruitTreeData* = object
    ## One Data/FruitTrees row (StardewValley.GameData.FruitTrees.FruitTreeData),
    ## the fields FruitTree.dayUpdate/TryAddFruit read.
    treeId*: string
    seasons*: set[Season]
    fruits*: seq[FruitDropData]
    spriteRow*: int       ## TextureSpriteRow, the fruitTrees sheet row / 5.

  ObjectData* = object
    itemId*: string
    name*: string
    displayName*: string
    kind*: string
    category*: int
    price*: int
    edibility*: int
    texture*: string
    spriteIndex*: int
    isDrink*: bool
    contextTags*: seq[string]
    ## ObjectData.ExcludeFromShippingCollection: excluded from the shipped
    ## collection and from the perfection denominator
    ## (Object.cs:5136-5178).
    excludeFromShippingCollection*: bool
    ## Inline food/drink buffs (Object.cs:5195-5268). Empty when the object is
    ## not edible or the dump predates the Buffs field.
    buffs*: seq[FoodBuffData]

  BigCraftableData* = object
    ## Parsed from Data/BigCraftables (DataLoader.BigCraftables,
    ## DataLoader.cs:96-102). Only the fields the crafting/shipping loops need
    ## are typed; the rest of the JSON is ignored.
    itemId*: string
    name*: string
    displayName*: string
    price*: int
    spriteIndex*: int      ## Data SpriteIndex; feeds <parentSheetIndex> for
                           ## crafted big craftables (Object.cs:872-874).

  QuantityModifier* = object
    modification*: string   ## "Add", "Multiply" or "Set"
    amount*: float64
    condition*: string      ## empty means unconditional

  ShopItemDef* = object
    entryId*: string        ## Data/Shops Id (dedupe key)
    itemId*: string         ## qualified-ish id like "(O)472", or a query token
    queryId*: string        ## non-empty for dynamic queries we do not resolve
    condition*: string      ## GameStateQuery string; empty = always available
    perItemCondition*: string
    price*: int             ## -1 means derive from item sale price
    tradeItemId*: string    ## empty when none
    tradeItemAmount*: int
    availableStock*: int    ## -1 means infinite
    availableStockLimit*: string
    ignoreShopPriceModifiers*: bool
    useObjectDataPrice*: bool
    isRecipe*: bool
    quality*: int           ## -1 default
    minStack*, maxStack*: int
    avoidRepeat*: bool
    applyProfitMargins*: Option[bool]
    priceModifiers*: seq[QuantityModifier]
    actionsOnPurchase*: seq[string]

  ShopDialogueDef* = object
    ## One Owners[].Dialogues entry of Data/Shops (Id, Condition, Dialogue).
    id*: string
    condition*: string
    text*: string

  ShopOwnerDef* = object
    id*: string
    condition*: string
    closedMessage*: string
    # Additive fields: existing readers keep working, the welcome box reads
    # these.
    name*: string
    ## ShopOwnerType as serialized by assetdump (Utility.cs:4177-4222):
    ## 0 NamedNpc, 1 Any, 2 AnyOrNone, 3 None. Kept as the raw int so an
    ## unknown future value degrades to the NamedNpc default.
    ownerType*: int
    ## Portrait asset name, empty for pseudo owners (Any/AnyOrNone/None).
    portrait*: string
    dialogues*: seq[ShopDialogueDef]

  ShopDef* = object
    currency*: int
    applyProfitMargins*: Option[bool]
    priceModifiers*: seq[QuantityModifier]
    owners*: seq[ShopOwnerDef]
    items*: seq[ShopItemDef]

  CraftingRecipeData* = object
    ## Parsed from Data/CraftingRecipes slash-delimited strings
    ## (CraftingRecipe.cs:88-148). Ingredients and outputs are space-separated
    ## (itemId, count) pairs; isBigCraftable selects BigCraftable vs Object output.
    ingredients*: seq[tuple[itemId: string, count: int]]
    outputs*: seq[tuple[itemId: string, count: int]]
    isBigCraftable*: bool
    unlockCondition*: string
    displayName*: string

  ContentData* = object
    crops*: Table[string, CropData]
    objects*: Table[string, ObjectData]
    bigCraftables*: Table[string, BigCraftableData]
    shops*: Table[string, ShopDef]
    ## True once shops is populated. loadContent can defer Data/Shops (10 MB of
    ## parsed tables on the PS3) until the first shop opens; ensureShops fills
    ## it then. Eager callers leave it true from the start.
    shopsLoaded*: bool
    craftingRecipes*: Table[string, CraftingRecipeData]
    ## Data/Buildings blueprints keyed by their asset id ("Coop", "Silo").
    ## Empty when the install predates the dump.
    buildings*: Table[string, BuildingData]
    ## Data/Monsters rows (raw slash strings parsed by sim/monster_data) and
    ## Data/Weapons entries. Empty when the install predates the dump.
    monsters*: Table[string, MonsterData]
    weapons*: Table[string, WeaponData]
    ## Data/Buffs defaults for named food/drink buffs (Buff.cs:160-180).
    buffs*: Table[string, NamedBuffData]
    ## Data/Minecarts networks keyed by id ("Default"). Empty when the dump
    ## predates the table; every minecart then reports an unknown network.
    minecarts*: Table[string, MinecartNetwork]
    ## Data/FruitTrees rows keyed by treeId ("628"...). Empty when the dump
    ## predates the table; a fruit tree then grows but bears no fruit.
    fruitTrees*: Table[string, FruitTreeData]
    ## JSON insertion order of Data/CraftingRecipes. Vanilla's CraftingPage
    ## iterates CraftingRecipe.craftingRecipes.Keys (CraftingPage.cs:113-118),
    ## so the menu wants the asset's own order instead of hash-table order.
    craftingRecipeOrder*: seq[string]
    strings*: Table[string, string]
    ## Data/Mail letter bodies keyed by mail id (DataLoader.cs:336-339).
    ## Optional at runtime: a missing mail.json simply has no letter text.
    mail*: Table[string, string]
    giftTastes*: GiftTable
    ## Data/NPCGiftTastes: per-NPC lists plus Universal_*. Empty when the
    ## install has no gift_tastes.json (every gift is then neutral).
    ## Translated text from the game's Strings assets, keyed the way
    ## [LocalizedText ...] tokens name them (either flat
    ## `Asset\Path:Key` or nested `Asset\Path -> Key`).
    ## Empty when the assetdump did not extract them.

proc jsonInt(node: JsonNode, key: string, default = 0): int =
  if node.isNil or not node.hasKey(key):
    return default
  let value = node[key]
  case value.kind
  of JInt: value.getInt
  of JFloat: int(value.getFloat)
  of JString:
    try: parseInt(value.getStr)
    except ValueError: default
  else: default

proc jsonFloat(node: JsonNode, key: string, default = 0.0): float64 =
  if node.isNil or not node.hasKey(key):
    return default
  let value = node[key]
  case value.kind
  of JFloat: value.getFloat
  of JInt: float64(value.getInt)
  of JString:
    try: parseFloat(value.getStr)
    except ValueError: default
  else: default

proc jsonBool(node: JsonNode, key: string, default = false): bool =
  if node.isNil or not node.hasKey(key):
    return default
  let value = node[key]
  case value.kind
  of JBool: value.getBool
  of JString: value.getStr.toLowerAscii == "true"
  else: default

proc jsonString(node: JsonNode, key: string): string =
  if node.isNil or not node.hasKey(key) or node[key].kind != JString:
    return ""
  node[key].getStr

proc jsonStringSet(node: JsonNode, key: string): Table[string, string] =
  result = initTable[string, string]()
  if node.isNil or not node.hasKey(key) or node[key].kind != JObject:
    return
  for k, value in node[key]:
    if value.kind == JString:
      result[k] = value.getStr
    else:
      result[k] = $value

proc intArray(node: JsonNode, key: string): seq[int] =
  if node.isNil or not node.hasKey(key) or node[key].kind != JArray:
    return @[]
  for value in node[key]:
    if value.kind == JInt:
      result.add value.getInt

proc stringArray(node: JsonNode, key: string): seq[string] =
  if node.isNil or not node.hasKey(key) or node[key].kind != JArray:
    return @[]
  for value in node[key]:
    if value.kind == JString:
      result.add value.getStr

proc parseCrop(seedItemId: string, node: JsonNode): CropData =
  result.seedItemId = seedItemId
  for value in intArray(node, "Seasons"):
    if value in 0 .. 3:
      result.seasons.incl Season(value)
  result.daysInPhase = intArray(node, "DaysInPhase")
  result.regrowDays = jsonInt(node, "RegrowDays", -1)
  result.isRaised = jsonBool(node, "IsRaised")
  result.isPaddyCrop = jsonBool(node, "IsPaddyCrop")
  result.needsWatering = jsonBool(node, "NeedsWatering", true)
  result.harvestItemId = jsonString(node, "HarvestItemId")
  result.harvestMinStack = jsonInt(node, "HarvestMinStack", 1)
  result.harvestMaxStack = jsonInt(node, "HarvestMaxStack", 1)
  result.harvestMaxIncreasePerFarmingLevel =
    jsonInt(node, "HarvestMaxIncreasePerFarmingLevel")
  result.extraHarvestChance = jsonFloat(node, "ExtraHarvestChance")
  result.harvestMethod = jsonInt(node, "HarvestMethod")
  result.harvestMinQuality = jsonInt(node, "HarvestMinQuality")
  if node.hasKey("HarvestMaxQuality") and node["HarvestMaxQuality"].kind == JInt:
    result.harvestMaxQuality = some(node["HarvestMaxQuality"].getInt)
  result.texture = jsonString(node, "Texture")
  result.spriteIndex = jsonInt(node, "SpriteIndex")
  result.tintColors = stringArray(node, "TintColors")
  result.customFields = jsonStringSet(node, "CustomFields")

proc parseObject(itemId: string, node: JsonNode): ObjectData =
  result.itemId = itemId
  result.name = jsonString(node, "Name")
  result.displayName = jsonString(node, "DisplayName")
  result.kind = jsonString(node, "Type")
  result.category = jsonInt(node, "Category")
  result.price = jsonInt(node, "Price")
  result.edibility = jsonInt(node, "Edibility", -300)
  result.texture = jsonString(node, "Texture")
  result.spriteIndex = jsonInt(node, "SpriteIndex")
  result.isDrink = jsonBool(node, "IsDrink")
  result.contextTags = stringArray(node, "ContextTags")
  result.excludeFromShippingCollection =
    jsonBool(node, "ExcludeFromShippingCollection")
  result.buffs = parseFoodBuffs(node{"Buffs"})

proc jsonOptBool(node: JsonNode, key: string): Option[bool] =
  ## Data/Shops stores ApplyProfitMargins as either null or a real bool. A
  ## missing/null field means "inherit from the shop", so it stays none.
  if node.isNil or not node.hasKey(key):
    return none(bool)
  let value = node[key]
  case value.kind
  of JBool: some(value.getBool)
  of JNull: none(bool)
  else: none(bool)

proc jsonStringOrNull(node: JsonNode, key: string): string =
  ## Condition/trade-id fields are absent or JSON null when unset; both map to
  ## the empty string consumed by the shop model.
  if node.isNil or not node.hasKey(key):
    return ""
  let value = node[key]
  case value.kind
  of JString: value.getStr
  of JNull: ""
  else: ""

proc shopKey(node: JsonNode, pascal: string, snake: string): string =
  ## Data/Shops is serialized by tools/assetdump with System.Text.Json's
  ## default PascalCase property names (Items, ItemId, Condition, Price),
  ## while the hand-written fixtures and the original parser used snake_case.
  ## Accept both spellings; the real assetdump key wins when a node carries
  ## both.
  if not node.isNil and node.kind == JObject and node.hasKey(pascal):
    return pascal
  snake

proc parseQuantityModifiers(node: JsonNode, key: string): seq[QuantityModifier] =
  result = @[]
  if node.isNil or not node.hasKey(key) or node[key].kind != JArray:
    return
  for entry in node[key]:
    if entry.kind != JObject:
      continue
    result.add QuantityModifier(
      modification: jsonString(entry, shopKey(entry, "Modification", "modification")),
      amount: jsonFloat(entry, shopKey(entry, "Amount", "amount")),
      condition: jsonStringOrNull(entry, shopKey(entry, "Condition", "condition"))
    )

proc parseShopItem(node: JsonNode): ShopItemDef =
  result.entryId = jsonString(node, shopKey(node, "Id", "entry_id"))
  result.itemId = jsonString(node, shopKey(node, "ItemId", "item_id"))
  result.queryId = jsonStringOrNull(node, shopKey(node, "QueryId", "query_id"))
  result.condition = jsonStringOrNull(node, shopKey(node, "Condition", "condition"))
  result.perItemCondition =
    jsonStringOrNull(node, shopKey(node, "PerItemCondition", "per_item_condition"))
  result.price = jsonInt(node, shopKey(node, "Price", "price"), -1)
  result.tradeItemId =
    jsonStringOrNull(node, shopKey(node, "TradeItemId", "trade_item_id"))
  result.tradeItemAmount =
    jsonInt(node, shopKey(node, "TradeItemAmount", "trade_item_amount"), 1)
  result.availableStock =
    jsonInt(node, shopKey(node, "AvailableStock", "available_stock"), -1)
  # AvailableStockLimit is a LimitedStockMode enum: assetdump writes it as the
  # numeric value (0 Global, 1 Player, 2 None) while hand-written fixtures use
  # the enum name. Accept both and normalize to the name.
  let limitKey = shopKey(node, "AvailableStockLimit", "available_stock_limit")
  if not node.isNil and node.hasKey(limitKey):
    case node[limitKey].kind
    of JString: result.availableStockLimit = node[limitKey].getStr
    of JInt:
      result.availableStockLimit = case node[limitKey].getInt
        of 1: "Player"
        of 2: "None"
        else: "Global"
    else: discard
  result.ignoreShopPriceModifiers =
    jsonBool(node, shopKey(node, "IgnoreShopPriceModifiers",
                           "ignore_shop_price_modifiers"))
  result.useObjectDataPrice =
    jsonBool(node, shopKey(node, "UseObjectDataPrice", "use_object_data_price"))
  result.isRecipe = jsonBool(node, shopKey(node, "IsRecipe", "is_recipe"))
  result.quality = jsonInt(node, shopKey(node, "Quality", "quality"), -1)
  result.minStack = jsonInt(node, shopKey(node, "MinStack", "min_stack"), -1)
  result.maxStack = jsonInt(node, shopKey(node, "MaxStack", "max_stack"), -1)
  result.avoidRepeat = jsonBool(node, shopKey(node, "AvoidRepeat", "avoid_repeat"))
  result.applyProfitMargins =
    jsonOptBool(node, shopKey(node, "ApplyProfitMargins", "apply_profit_margins"))
  result.priceModifiers =
    parseQuantityModifiers(node, shopKey(node, "PriceModifiers", "price_modifiers"))
  result.actionsOnPurchase =
    stringArray(node, shopKey(node, "ActionsOnPurchase", "actions_on_purchase"))

proc parseShopDialogue(node: JsonNode): ShopDialogueDef =
  result.id = jsonString(node, shopKey(node, "Id", "id"))
  result.condition = jsonStringOrNull(node, shopKey(node, "Condition", "condition"))
  result.text = jsonString(node, shopKey(node, "Dialogue", "dialogue"))

proc parseShopOwner(node: JsonNode): ShopOwnerDef =
  result.id = jsonString(node, shopKey(node, "Id", "id"))
  result.condition = jsonStringOrNull(node, shopKey(node, "Condition", "condition"))
  result.closedMessage =
    jsonStringOrNull(node, shopKey(node, "ClosedMessage", "closed_message"))
  result.name = jsonString(node, shopKey(node, "Name", "name"))
  result.ownerType = jsonInt(node, shopKey(node, "Type", "type"))
  result.portrait = jsonString(node, shopKey(node, "Portrait", "portrait"))
  let dialoguesKey = shopKey(node, "Dialogues", "dialogues")
  if node.hasKey(dialoguesKey) and node[dialoguesKey].kind == JArray:
    for entry in node[dialoguesKey]:
      if entry.kind == JObject:
        result.dialogues.add parseShopDialogue(entry)

proc parseShop*(node: JsonNode): ShopDef =
  result.currency = jsonInt(node, shopKey(node, "Currency", "currency"))
  result.applyProfitMargins =
    jsonOptBool(node, shopKey(node, "ApplyProfitMargins", "apply_profit_margins"))
  result.priceModifiers =
    parseQuantityModifiers(node, shopKey(node, "PriceModifiers", "price_modifiers"))
  let ownersKey = shopKey(node, "Owners", "owners")
  if node.hasKey(ownersKey) and node[ownersKey].kind == JArray:
    for entry in node[ownersKey]:
      if entry.kind == JObject:
        result.owners.add parseShopOwner(entry)
  let itemsKey = shopKey(node, "Items", "items")
  if node.hasKey(itemsKey) and node[itemsKey].kind == JArray:
    for entry in node[itemsKey]:
      if entry.kind == JObject:
        result.items.add parseShopItem(entry)

proc loadShops*(path: string): Table[string, ShopDef] =
  ## shops.json is optional at runtime: an install without it simply has no
  ## data-driven shops, exactly like a shop whose Data/Shops row is missing.
  result = initTable[string, ShopDef]()
  let stream = open(path, fmRead)
  if stream.isNil:
    return
  defer: stream.close()
  let root = parseJson(stream.readAll())
  if root.kind != JObject:
    raise newException(ValueError, "Data/Shops must be an object: " & path)
  for key, node in root:
    if node.kind == JObject:
      result[key] = parseShop(node)

proc parseGiftTastes(node: JsonNode): GiftTastes =
  ## One entry: an object of love/like/dislike/hate/neutral -> token list.
  if node.kind != JObject:
    return
  proc tokens(key: string): seq[string] =
    if node.hasKey(key) and node[key].kind == JArray:
      for value in node[key]:
        if value.kind == JString:
          result.add value.getStr
  GiftTastes(loves: tokens("love"), likes: tokens("like"),
             dislikes: tokens("dislike"), hates: tokens("hate"),
             neutral: tokens("neutral"))

proc mergeUniversal(dst: var GiftTastes, src: GiftTastes) =
  dst.loves.add src.loves
  dst.likes.add src.likes
  dst.dislikes.add src.dislikes
  dst.hates.add src.hates
  dst.neutral.add src.neutral

proc loadMinecarts*(path: string): Table[string, MinecartNetwork] =
  ## Data/Minecarts is optional at runtime: a missing dump leaves every
  ## network unknown, exactly like an install without the asset.
  result = initTable[string, MinecartNetwork]()
  var stream: File
  try:
    stream = open(path, fmRead)
  except IOError:
    return
  defer: stream.close()
  result = parseMinecartNetworks(parseJson(stream.readAll()))

proc loadGiftTastes*(path: string): GiftTable =
  ## gift_tastes.json is optional at runtime: an install without it simply has
  ## no taste data, exactly like a missing Data/NPCGiftTastes row. Entries are
  ## keyed by NPC name; the five Universal_* keys are merged into one set that
  ## applies to every NPC (NPC.cs:1393-1445).
  result = emptyGiftTable()
  let stream = open(path, fmRead)
  if stream.isNil:
    return
  defer: stream.close()
  let root = parseJson(stream.readAll())
  if root.kind != JObject:
    raise newException(ValueError, "Data/NPCGiftTastes must be an object: " & path)
  for key, node in root:
    if key.startsWith("Universal_"):
      result.universal.mergeUniversal(parseGiftTastes(node))
    else:
      result.npcs[key] = parseGiftTastes(node)

proc loadStrings*(path: string): Table[string, string] =
  ## Optional string table. Each [LocalizedText Asset\Path:Key] token in the
  ## data is resolved by loading the string asset `Asset\Path` (a
  ## Dictionary<string, string>) and looking up `Key`
  ## (TokenParser.cs:126-156), so the dump keeps that shape: either flat
  ## `Asset\Path:Key` entries or nested `Asset\Path -> Key`. A missing file
  ## yields an empty table and every token falls back to itself.
  result = initTable[string, string]()
  var stream: File
  try:
    stream = open(path, fmRead)
  except IOError:
    # open(fmRead) raises IOError when the file is absent; it never returns
    # nil. The table is optional, so a missing dump just leaves it empty.
    return
  defer: stream.close()
  let root = parseJson(stream.readAll())
  if root.kind != JObject:
    raise newException(ValueError, "Strings must be an object: " & path)
  for key, node in root:
    case node.kind
    of JString:
      result[key] = node.getStr
    of JObject:
      for innerKey, inner in node:
        if inner.kind == JString:
          result[key & ":" & innerKey] = inner.getStr
    else:
      discard

proc localizedString*(strings: Table[string, string],
                       key: string): Option[string] =
  ## One string by its token key; flat keys win, then the nested asset form.
  if strings.hasKey(key):
    return some(strings[key])
  let colon = key.find(':')
  if colon > 0:
    let asset = key[0 ..< colon]
    let inner = key[colon + 1 .. ^1]
    let flat = asset & ":" & inner
    if strings.hasKey(flat):
      return some(strings[flat])
  none(string)

proc resolveLocalizedText*(text: string,
                           strings: Table[string, string]): string =
  ## Replaces every [LocalizedText Asset\Path:Key ...args] token with its
  ## translated text, substituting {0}, {1}... with the args that follow the
  ## key (TokenParser.cs:126-156). A key missing from the table keeps the
  ## token verbatim, the same fallback the NPC display names use.
  result = ""
  var i = 0
  while i < text.len:
    let start = text.find("[LocalizedText ", i)
    if start < 0:
      result.add text[i .. ^1]
      break
    result.add text[i ..< start]
    let close = text.find(']', start)
    if close < 0:
      result.add text[start .. ^1]
      break
    let token = text[start .. close]
    let parts = text[start + 1 ..< close].splitWhitespace()
    var replacement = token
    if parts.len >= 2:
      let found = localizedString(strings, parts[1])
      if found.isSome:
        replacement = found.get
        for a in 2 ..< parts.len:
          replacement = replacement.replace("{" & $(a - 2) & "}", parts[a])
    result.add replacement
    i = close + 1

proc loadCrops*(path: string): Table[string, CropData] =
  let root = parseFile(path)
  if root.kind != JObject:
    raise newException(ValueError, "Data/Crops must be an object: " & path)
  result = initTable[string, CropData]()
  for key, node in root:
    result[key] = parseCrop(key, node)

proc loadObjects*(path: string): Table[string, ObjectData] =
  let root = parseFile(path)
  if root.kind != JObject:
    raise newException(ValueError, "Data/Objects must be an object: " & path)
  result = initTable[string, ObjectData]()
  for key, node in root:
    result[key] = parseObject(key, node)

proc parseBigCraftable(itemId: string, node: JsonNode): BigCraftableData =
  result.itemId = itemId
  result.name = jsonString(node, "Name")
  result.displayName = jsonString(node, "DisplayName")
  result.price = jsonInt(node, "Price")
  result.spriteIndex = jsonInt(node, "SpriteIndex")

proc loadBigCraftables*(path: string): Table[string, BigCraftableData] =
  ## big_craftables.json is optional at runtime, exactly like the recipe dump:
  ## an older asset staging without it falls back to raw item ids for crafted
  ## big craftables instead of refusing to boot.
  result = initTable[string, BigCraftableData]()
  let stream = open(path, fmRead)
  if stream.isNil:
    return
  defer: stream.close()
  let root = parseJson(stream.readAll())
  if root.kind != JObject:
    raise newException(ValueError, "big craftables must be an object: " & path)
  for key, node in root:
    if node.kind == JObject:
      result[key] = parseBigCraftable(key, node)

proc loadDialogues*(path: string): Table[string, Table[string, string]] =
  ## dialogues.json is optional at runtime: an install without it keeps the
  ## hand-authored placeholders booted by ps3_main.nim, exactly like a missing
  ## Characters/Dialogue/<Name> XNB leaves vanilla's NPC on its $neutral row.
  ## Shape is the nested Dictionary<string, Dictionary<string, string>> emitted
  ## by tools/assetdump for Characters/Dialogue/<Name> payloads (NPC.cs:438-472);
  ## inner keys are location_dayShort / location_x_y / $neutral forms whose raw
  ## markers (|| candidates, %tokens, $h/$u mood codes, ${male^female}$ blocks)
  ## stay untouched because sim/dialogue.resolveLine strips them at display time.
  result = initTable[string, Table[string, string]]()
  let stream = open(path, fmRead)
  if stream.isNil:
    return
  defer: stream.close()
  let root = parseJson(stream.readAll())
  if root.kind != JObject:
    raise newException(ValueError, "dialogues must be an object: " & path)
  for npcName, npcNode in root:
    if npcNode.kind != JObject:
      continue
    var lines = initTable[string, string]()
    for key, value in npcNode:
      if value.kind == JString:
        lines[key] = value.getStr
    if lines.len > 0:
      result[npcName] = lines

proc loadRainyDialogue*(path: string): Table[string, string] =
  ## rainy.json is optional at runtime: an install without it simply never
  ## triggers the rain override, exactly like a missing Characters/Dialogue/
  ## rainy XNB leaves vanilla's NPC on its regular ladder (NPC.cs:3874-3879
  ## treats a null return as "fall through"). Shape is the flat
  ## Dictionary<string,string> keyed by NPC name emitted by tools/assetdump;
  ## values keep their raw $h#$e# markers because sim/dialogue.resolveLine
  ## strips them at display time.
  result = initTable[string, string]()
  let stream = open(path, fmRead)
  if stream.isNil:
    return
  defer: stream.close()
  let root = parseJson(stream.readAll())
  if root.kind != JObject:
    raise newException(ValueError, "rainy dialogue must be an object: " & path)
  for npcName, value in root:
    if value.kind == JString:
      result[npcName] = value.getStr

proc parseCraftingRecipe*(raw: string): CraftingRecipeData =
  ## Parses the slash-delimited recipe string from Data/CraftingRecipes
  ## (CraftingRecipe.cs:88-148). Format:
  ##   {ingredients} / {unused} / {outputs} / {isBigCraftable} / {unlockConditions} / {displayName}
  ## Ingredients and outputs are space-separated (itemId, count) pairs.
  let fields = raw.split('/')
  # Field 0: ingredients as "id count id count ...". A trailing id with no
  # count means 1 (ArgUtility.GetInt(array, i + 1, 1), CraftingRecipe.cs:124-127).
  if fields.len > 0:
    let parts = fields[0].strip().splitWhitespace()
    var i = 0
    while i < parts.len:
      let itemId = parts[i]
      var count = 1
      if i + 1 < parts.len:
        try:
          count = parseInt(parts[i + 1])
        except ValueError:
          count = 1
      result.ingredients.add (itemId, count)
      i += 2
  # Field 2: outputs, same paired format with implicit count 1
  # (CraftingRecipe.cs:129-133).
  if fields.len > 2:
    let parts = fields[2].strip().splitWhitespace()
    var i = 0
    while i < parts.len:
      let itemId = parts[i]
      var count = 1
      if i + 1 < parts.len:
        try:
          count = parseInt(parts[i + 1])
        except ValueError:
          count = 1
      result.outputs.add (itemId, count)
      i += 2
  # Field 3: isBigCraftable
  if fields.len > 3:
    result.isBigCraftable = fields[3].strip().toLowerAscii == "true"
  # Field 4: unlock conditions
  if fields.len > 4:
    result.unlockCondition = fields[4].strip()
    if result.unlockCondition == "null":
      result.unlockCondition = ""
  # Field 5: display name override
  if fields.len > 5:
    result.displayName = fields[5].strip()
    if result.displayName == "null":
      result.displayName = ""

proc loadMail*(path: string): Table[string, string] =
  ## Data/Mail is Dictionary<string,string> (DataLoader.cs:336-339), emitted
  ## by assetdump as a JSON object. Optional like every other dump table.
  result = initTable[string, string]()
  if not fileExists(path):
    return
  let stream = open(path, fmRead)
  defer: stream.close()
  let root = parseJson(stream.readAll())
  if root.kind != JObject:
    raise newException(ValueError, "Data/Mail must be an object: " & path)
  for key, node in root:
    if node.kind == JString:
      result[key] = node.getStr

proc loadCraftingRecipes*(path: string,
                          order: var seq[string]): Table[string, CraftingRecipeData] =
  ## crafting_recipes.json is optional at runtime: an install without it has no
  ## craftable items. Shape is Dictionary<string,string> emitted by assetdump;
  ## values are slash-delimited strings parsed by parseCraftingRecipe. `order`
  ## receives the JSON insertion order for menu display.
  result = initTable[string, CraftingRecipeData]()
  let stream = open(path, fmRead)
  if stream.isNil:
    return
  defer: stream.close()
  let root = parseJson(stream.readAll())
  if root.kind != JObject:
    raise newException(ValueError, "crafting recipes must be an object: " & path)
  for key, node in root:
    if node.kind == JString:
      result[key] = parseCraftingRecipe(node.getStr)
      order.add(key)

proc ensureShops*(content: var ContentData, dataDirectory: string) =
  ## Populate Data/Shops on first use. The shop tables are the largest single
  ## content allocation, and nothing outside a shop menu reads them, so the
  ## PS3 boot defers them; every other caller still gets them eagerly from
  ## loadContent.
  if content.shopsLoaded:
    return
  content.shops = loadShops(dataDirectory & "/shops.json")
  content.shopsLoaded = true

proc loadFruitTrees*(path: string): Table[string, FruitTreeData] =
  ## Parse fruit_trees.json (Data/FruitTrees). Seasons is an array of Season
  ## ints; each Fruit entry carries a nullable Season and an ItemId query that
  ## assetdump already reduced to "(O)id".
  result = initTable[string, FruitTreeData]()
  if not fileExists(path):
    return
  let root = parseFile(path)
  if root.kind != JObject:
    return
  for treeId, node in root:
    var row = FruitTreeData(treeId: treeId)
    for value in intArray(node, "Seasons"):
      if value in 0 .. 3:
        row.seasons.incl Season(value)
    row.spriteRow = jsonInt(node, "TextureSpriteRow", 0)
    if node.hasKey("Fruit") and node["Fruit"].kind == JArray:
      for fruit in node["Fruit"]:
        var drop = FruitDropData(season: -1)
        if fruit.hasKey("Season") and fruit["Season"].kind == JInt:
          drop.season = fruit["Season"].getInt
        drop.itemId = jsonString(fruit, "ItemId")
        if drop.itemId.startsWith("(O)"):
          drop.itemId = drop.itemId[3 .. ^1]
        if drop.itemId.len > 0:
          row.fruits.add drop
    result[treeId] = row

proc loadContent*(dataDirectory: string, lazyShops = false): ContentData =
  result.crops = loadCrops(dataDirectory & "/crops.json")
  result.objects = loadObjects(dataDirectory & "/objects.json")
  result.bigCraftables = loadBigCraftables(dataDirectory & "/big_craftables.json")
  if lazyShops:
    result.shops = initTable[string, ShopDef]()
    result.shopsLoaded = false
  else:
    result.shops = loadShops(dataDirectory & "/shops.json")
    result.shopsLoaded = true
  result.strings = loadStrings(dataDirectory & "/strings.json")
  result.mail = loadMail(dataDirectory & "/mail.json")
  result.craftingRecipes = loadCraftingRecipes(dataDirectory & "/crafting_recipes.json",
                                               result.craftingRecipeOrder)
  result.giftTastes = loadGiftTastes(dataDirectory & "/gift_tastes.json")
  if fileExists(dataDirectory & "/buildings.json"):
    result.buildings = loadBuildingData(dataDirectory & "/buildings.json")
  result.monsters = loadMonsterTable(dataDirectory & "/monsters.json")
  result.weapons = loadWeaponTable(dataDirectory & "/weapons.json")
  result.buffs = loadBuffs(dataDirectory & "/buffs.json")
  result.minecarts = loadMinecarts(dataDirectory & "/minecarts.json")
  result.fruitTrees = loadFruitTrees(dataDirectory & "/fruit_trees.json")

proc cropForSeed*(content: ContentData, seedItemId: string): Option[CropData] =
  if content.crops.hasKey(seedItemId):
    some(content.crops[seedItemId])
  else:
    none(CropData)

proc objectById*(content: ContentData, itemId: string): Option[ObjectData] =
  if content.objects.hasKey(itemId):
    some(content.objects[itemId])
  else:
    none(ObjectData)

proc isSeed*(content: ContentData, itemId: string): bool =
  content.crops.hasKey(itemId)
