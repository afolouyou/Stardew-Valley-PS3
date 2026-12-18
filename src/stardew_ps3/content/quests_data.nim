## Optional Data/Quests loader.
##
## Data/Quests is Dictionary<string,string> (DataLoader.cs:452-456), dumped by
## assetdump to data/quests.json. The file is optional: an install that has not
## dumped it simply has an empty definition table, exactly like the other
## content tables in content/data.nim.

import std/[json, os, tables]
import ../sim/[progression, quests]

proc parseQuestDefinitions*(root: JsonNode): Table[string, QuestDefinition] =
  ## Splits every slash-delimited row into a QuestDefinition
  ## (Quest.GetRawQuestFields, Quest.cs:268-280).
  result = initTable[string, QuestDefinition]()
  if root.isNil or root.kind != JObject:
    return
  for id, node in root:
    if node.kind == JString:
      result[id] = parseQuestDefinition(id, node.getStr)

proc loadQuestDefinitions*(path: string): Table[string, QuestDefinition] =
  ## Optional at runtime: a missing quests.json yields no definitions.
  result = initTable[string, QuestDefinition]()
  if not fileExists(path):
    return
  let stream = open(path, fmRead)
  defer: stream.close()
  result = parseQuestDefinitions(parseJson(stream.readAll()))
