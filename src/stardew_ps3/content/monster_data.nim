## Data/Monsters loader. The asset table is optional at runtime: without
## monsters.json the mine spawns nothing and combat stays inert, exactly like a
## missing content asset in vanilla.

import std/[json, os, tables]
import ../sim/monster_data
export monster_data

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
