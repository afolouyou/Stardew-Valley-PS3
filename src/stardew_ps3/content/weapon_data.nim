## Data/Weapons loader. The asset table is optional at runtime: without
## weapons.json a MeleeWeapon inventory item has no stats and cannot hit.

import std/[json, os, tables]
import ../sim/weapon_data
export weapon_data

proc jsonInt(node: JsonNode, key: string, default = 0): int =
  if node.isNil or not node.hasKey(key): default
  elif node[key].kind == JInt: int(node[key].getInt)
  else: default

proc jsonFloat(node: JsonNode, key: string, default = 0.0): float64 =
  if node.isNil or not node.hasKey(key): default
  elif node[key].kind == JFloat: node[key].getFloat
  elif node[key].kind == JInt: float64(node[key].getInt)
  else: default

proc jsonBool(node: JsonNode, key: string, default = false): bool =
  if node.isNil or not node.hasKey(key): default
  elif node[key].kind == JBool: node[key].getBool
  else: default

proc jsonString(node: JsonNode, key: string): string =
  if node.isNil or not node.hasKey(key) or node[key].kind != JString: ""
  else: node[key].getStr

proc loadWeaponTable*(path: string): Table[string, WeaponData] =
  ## weapons.json is the typed Data/Weapons graph emitted by assetdump
  ## (WeaponDataDefinition.cs:32-75). Keys are the numeric weapon ids.
  result = initTable[string, WeaponData]()
  if not fileExists(path):
    return
  let root = parseFile(path)
  if root.kind != JObject:
    raise newException(ValueError, "Data/Weapons must be an object: " & path)
  for key, node in root:
    if node.kind != JObject:
      continue
    var weapon = WeaponData(
      itemId: key,
      name: jsonString(node, "Name"),
      minDamage: jsonInt(node, "MinDamage"),
      maxDamage: jsonInt(node, "MaxDamage"),
      knockback: jsonFloat(node, "Knockback"),
      speed: jsonInt(node, "Speed"),
      precision: jsonInt(node, "Precision"),
      defense: jsonInt(node, "Defense"),
      kind: normalizeWeaponType(jsonInt(node, "Type")),
      areaOfEffect: jsonInt(node, "AreaOfEffect"),
      critChance: jsonFloat(node, "CritChance"),
      critMultiplier: jsonFloat(node, "CritMultiplier", 3.0),
      canBeLostOnDeath: jsonBool(node, "CanBeLostOnDeath", true),
      spriteIndex: jsonInt(node, "SpriteIndex"),
      texture: jsonString(node, "Texture"))
    result[key] = weapon
