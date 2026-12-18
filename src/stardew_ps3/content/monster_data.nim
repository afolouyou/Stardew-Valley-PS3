## Data/Monsters loader plus the packed monster-atlas index.
##
## The asset table is optional at runtime: without monsters.json the mine
## spawns nothing and combat stays inert, exactly like a missing content asset
## in vanilla. monster_atlas.json is likewise optional; without it the mine
## keeps its debug silhouettes instead of failing.

import std/[json, os, tables]
import ../sim/monster_data
export monster_data

type
  MonsterAtlasSprite* = object
    ## One packed sheet rect: four 16-wide frame columns starting at x/y.
    ## `h` is the trimmed sheet height; the frame height comes from
    ## sim/monster_sprite.monsterFrameHeight.
    x*, y*, w*, h*: int

  MonsterAtlas* = object
    texture*: string
    width*, height*: int
    sprites*: Table[string, MonsterAtlasSprite]

proc loadMonsterTable*(path: string): Table[string, MonsterData] =
  ## monsters.json is the raw Dictionary<string,string> emitted by assetdump;
  ## each value goes through the shared sim parser (Monster.cs:424-464).
  result = initTable[string, MonsterData]()
  if not fileExists(path):
    return
  let root = parseFile(path)
  if root.kind != JObject:
    raise newException(ValueError, "Data/Monsters must be an object: " & path)
  for key, node in root:
    if node.kind == JString:
      result[key] = parseMonsterData(node.getStr)

proc parseMonsterAtlas*(text: string): MonsterAtlas =
  ## Parses the atlas index written next to the packed RGBA sheet. Keys are
  ## vanilla texture names ("Characters/Monsters/Bat"), the same spelling
  ## Data/Monsters display names resolve through the monster constructors.
  result.sprites = initTable[string, MonsterAtlasSprite]()
  let root = parseJson(text)
  if root.kind != JObject:
    raise newException(ValueError, "monster atlas must be an object")
  if root.hasKey("texture") and root["texture"].kind == JString:
    result.texture = root["texture"].getStr
  if root.hasKey("width") and root["width"].kind == JInt:
    result.width = int(root["width"].getInt)
  if root.hasKey("height") and root["height"].kind == JInt:
    result.height = int(root["height"].getInt)
  if root.hasKey("sprites") and root["sprites"].kind == JObject:
    for key, node in root["sprites"]:
      if node.kind != JObject:
        continue
      var sprite: MonsterAtlasSprite
      if node.hasKey("x") and node["x"].kind == JInt:
        sprite.x = int(node["x"].getInt)
      if node.hasKey("y") and node["y"].kind == JInt:
        sprite.y = int(node["y"].getInt)
      if node.hasKey("w") and node["w"].kind == JInt:
        sprite.w = int(node["w"].getInt)
      if node.hasKey("h") and node["h"].kind == JInt:
        sprite.h = int(node["h"].getInt)
      result.sprites[key] = sprite

proc loadMonsterAtlas*(path: string): MonsterAtlas =
  ## Missing file returns an empty atlas (zero sprites), not an error.
  result.sprites = initTable[string, MonsterAtlasSprite]()
  if not fileExists(path):
    return
  parseMonsterAtlas(readFile(path))
