## Equipment and food-buff content tables. Pure data parsing: no render,
## host or platform imports.
##
## The staged dump carries Data/Hats, Data/Boots and Data/Shirts as JSON, plus
## the inline Buffs array inside Data/Objects. This module turns those into the
## small typed records the simulation needs:
##   * Hats   - Hat.load (Hat.cs:147-185): name/description/hair draw type,
##              hairstyle offset and the "Prismatic" context tag;
##   * Boots  - Boots.reloadData (Boots.cs:86-100): price, defense, immunity and
##              the colour-sheet index from the slash-delimited row;
##   * Shirts - Data/Shirts fields read by Clothing (Shirt.cs constructor);
##   * food buffs - Object.TryCreateBuffsFromData (Object.cs:5195-5268).

import std/[json, os, strutils, tables]
import ../sim/buffs

type
  HatData* = object
    itemId*: string
    name*: string
    description*: string
    ## Hat.hairDrawType (Hat.cs:157-172): 0 = hide the hair, 1 = draw over
    ## it, 2 = "hide" special draw.
    hairDrawType*: int
    ignoreHairstyleOffset*: bool
    isPrismatic*: bool

  BootsData* = object
    itemId*: string
    name*: string
    description*: string
    price*: int
    defenseBonus*: int
    immunityBonus*: int
    colorIndex*: int

  ShirtData* = object
    itemId*: string
    name*: string
    displayName*: string
    price*: int
    spriteIndex*: int
    canBeDyed*: bool
    isPrismatic*: bool
    hasSleeves*: bool

  EquipmentData* = object
    hats*: Table[string, HatData]
    boots*: Table[string, BootsData]
    shirts*: Table[string, ShirtData]
    buffs*: Table[string, NamedBuffData]

proc field(parts: seq[string], index: int, default = ""): string =
  ## ArgUtility.Get's tolerant read: a short row yields the default.
  if index >= 0 and index < parts.len: parts[index] else: default

proc parseIntOr(text: string, default: int): int =
  try: parseInt(text.strip)
  except ValueError: default

proc parseBoolOr(text: string, default: bool): bool =
  case text.strip.toLowerAscii
  of "true", "1": true
  of "false", "0": false
  else: default

proc loadHats*(path: string): Table[string, HatData] =
  ## hats.json is the raw Dictionary<string,string> of Data/Hats, the same
  ## shape the game splits in Hat.load (Hat.cs:155-184).
  result = initTable[string, HatData]()
  if not fileExists(path):
    return
  let root = parseFile(path)
  if root.kind != JObject:
    raise newException(ValueError, "Data/Hats must be an object: " & path)
  for id, node in root:
    if node.kind != JString:
      continue
    let parts = node.getStr.split('/')
    var hat = HatData(
      itemId: id,
      name: field(parts, 0),
      description: field(parts, 1),
      ignoreHairstyleOffset: parseBoolOr(field(parts, 3), false))
    let draw = field(parts, 2)
    if draw == "hide":
      hat.hairDrawType = 2
    elif parseBoolOr(draw, false):
      hat.hairDrawType = 0
    else:
      hat.hairDrawType = 1
    for tag in field(parts, 4).splitWhitespace:
      if tag == "Prismatic":
        hat.isPrismatic = true
    result[id] = hat

proc loadBoots*(path: string): Table[string, BootsData] =
  ## boots.json is the raw Dictionary<string,string> of Data/Boots
  ## (Boots.cs:86-100): Name/Description/Price/Defense/Immunity/ColorIndex.
  result = initTable[string, BootsData]()
  if not fileExists(path):
    return
  let root = parseFile(path)
  if root.kind != JObject:
    raise newException(ValueError, "Data/Boots must be an object: " & path)
  for id, node in root:
    if node.kind != JString:
      continue
    let parts = node.getStr.split('/')
    result[id] = BootsData(
      itemId: id,
      name: field(parts, 0),
      description: field(parts, 1),
      price: parseIntOr(field(parts, 2), 0),
      defenseBonus: parseIntOr(field(parts, 3), 0),
      immunityBonus: parseIntOr(field(parts, 4), 0),
      colorIndex: parseIntOr(field(parts, 5), 0))

proc loadShirts*(path: string): Table[string, ShirtData] =
  ## shirts.json is the typed Data/Shirts graph emitted by assetdump.
  result = initTable[string, ShirtData]()
  if not fileExists(path):
    return
  let root = parseFile(path)
  if root.kind != JObject:
    raise newException(ValueError, "Data/Shirts must be an object: " & path)
  for id, node in root:
    if node.kind != JObject:
      continue
    result[id] = ShirtData(
      itemId: id,
      name: node{"Name"}.getStr(""),
      displayName: node{"DisplayName"}.getStr(""),
      price: node{"Price"}.getInt(0),
      spriteIndex: node{"SpriteIndex"}.getInt(0),
      canBeDyed: node{"CanBeDyed"}.getBool(false),
      isPrismatic: node{"IsPrismatic"}.getBool(false),
      hasSleeves: node{"HasSleeves"}.getBool(false))

const attributeNames* = [
  "CombatLevel", "FarmingLevel", "FishingLevel", "MiningLevel", "LuckLevel",
  "ForagingLevel", "MaxStamina", "MagneticRadius", "Speed", "Defense",
  "Attack", "Immunity", "AttackMultiplier", "KnockbackMultiplier",
  "WeaponSpeedMultiplier", "CriticalChanceMultiplier",
  "CriticalPowerMultiplier", "WeaponPrecisionMultiplier"]

proc jsonNumber(node: JsonNode, key: string): float32 =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return 0'f32
  let value = node[key]
  case value.kind
  of JInt: float32(value.getInt)
  of JFloat: float32(value.getFloat)
  of JString:
    try: float32(parseFloat(value.getStr))
    except ValueError: 0'f32
  else: 0'f32

proc attributesFromJson*(node: JsonNode): BuffAttributes =
  ## BuffAttributesData deserialized from Data/Objects (BuffAttributes.cs
  ## fields, all NetFloat with a 0f default).
  if node.isNil or node.kind != JObject:
    return BuffAttributes()
  result.combatLevel = jsonNumber(node, "CombatLevel")
  result.farmingLevel = jsonNumber(node, "FarmingLevel")
  result.fishingLevel = jsonNumber(node, "FishingLevel")
  result.miningLevel = jsonNumber(node, "MiningLevel")
  result.luckLevel = jsonNumber(node, "LuckLevel")
  result.foragingLevel = jsonNumber(node, "ForagingLevel")
  result.maxStamina = jsonNumber(node, "MaxStamina")
  result.magneticRadius = jsonNumber(node, "MagneticRadius")
  result.speed = jsonNumber(node, "Speed")
  result.defense = jsonNumber(node, "Defense")
  result.attack = jsonNumber(node, "Attack")
  result.immunity = jsonNumber(node, "Immunity")
  result.attackMultiplier = jsonNumber(node, "AttackMultiplier")
  result.knockbackMultiplier = jsonNumber(node, "KnockbackMultiplier")
  result.weaponSpeedMultiplier = jsonNumber(node, "WeaponSpeedMultiplier")
  result.criticalChanceMultiplier = jsonNumber(node, "CriticalChanceMultiplier")
  result.criticalPowerMultiplier = jsonNumber(node, "CriticalPowerMultiplier")
  result.weaponPrecisionMultiplier = jsonNumber(node, "WeaponPrecisionMultiplier")

proc parseBuffs*(root: JsonNode): Table[string, NamedBuffData] =
  ## The decoded Data/Buffs graph, split from the file read so tests can use
  ## inline JSON without a staged asset.
  result = initTable[string, NamedBuffData]()
  if root.isNil or root.kind != JObject:
    return
  for id, node in root:
    if node.kind != JObject:
      continue
    var row = NamedBuffData(
      id: id,
      displayName: node{"DisplayName"}.getStr(""),
      description: node{"Description"}.getStr(""),
      isDebuff: node{"IsDebuff"}.getBool(false),
      glowColor: node{"GlowColor"}.getStr(""),
      durationMs: node{"Duration"}.getInt(0),
      maxDurationMs: node{"MaxDuration"}.getInt(-1),
      iconSheetIndex: node{"IconSpriteIndex"}.getInt(-1),
      effects: attributesFromJson(node{"Effects"}))
    let actions = node{"ActionsOnApply"}
    if not actions.isNil and actions.kind == JArray:
      for action in actions:
        if action.kind == JString:
          row.actionsOnApply.add action.getStr
    result[id] = row

proc loadBuffs*(path: string): Table[string, NamedBuffData] =
  ## buffs.json is the raw Dictionary<string, BuffData> of Data/Buffs, the
  ## defaults the Buff constructor reads in Buff.cs:160-180. A missing file
  ## leaves an empty table like the other optional loaders.
  if not fileExists(path):
    return initTable[string, NamedBuffData]()
  let root = parseFile(path)
  if root.kind != JObject:
    raise newException(ValueError, "Data/Buffs must be an object: " & path)
  parseBuffs(root)

proc loadEquipmentData*(dataDirectory: string): EquipmentData =
  ## Loads the four optional tables next to the other Data dumps. Missing
  ## files leave an empty table, exactly like the other optional loaders.
  EquipmentData(
    hats: loadHats(dataDirectory & "/hats.json"),
    boots: loadBoots(dataDirectory & "/boots.json"),
    shirts: loadShirts(dataDirectory & "/shirts.json"),
    buffs: loadBuffs(dataDirectory & "/buffs.json"))

proc parseFoodBuffs*(node: JsonNode): seq[FoodBuffData] =
  ## Parses one ObjectData.Buffs array (Object.cs:5195-5268). A null array is
  ## the common case and yields an empty sequence.
  result = @[]
  if node.isNil or node.kind != JArray:
    return
  for entry in node:
    if entry.kind != JObject:
      continue
    result.add FoodBuffData(
      id: entry{"Id"}.getStr(""),
      buffId: entry{"BuffId"}.getStr(""),
      durationMinutes: entry{"Duration"}.getInt(0),
      isDebuff: entry{"IsDebuff"}.getBool(false),
      glowColor: entry{"GlowColor"}.getStr(""),
      iconSheetIndex: entry{"IconSpriteIndex"}.getInt(-1),
      attributes: attributesFromJson(entry{"CustomAttributes"}))
