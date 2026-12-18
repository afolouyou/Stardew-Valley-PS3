## Optional Data/SpecialOrders loader.
##
## Data/SpecialOrders is a Dictionary<string, SpecialOrderData>
## (DataLoader.cs, dumped by assetdump to data/special_orders.json). The file
## is optional: an install without it simply offers an empty board, exactly
## like the other content tables. The parser accepts both the vanilla
## PascalCase field names and the snake_case form older dumps used.

import std/[json, os, strutils, tables]
import ../sim/special_orders

proc str(node: JsonNode, key: string, default = ""): string =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return default
  let value = node[key]
  if value.kind == JString: value.getStr
  elif value.kind == JNull: default
  else: $value

proc intVal(node: JsonNode, key: string, default = 0): int =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return default
  let value = node[key]
  case value.kind
  of JInt: value.getInt
  of JString:
    try: parseInt(value.getStr.strip)
    except ValueError: default
  else: default

proc boolVal(node: JsonNode, key: string, default = false): bool =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return default
  let value = node[key]
  case value.kind
  of JBool: value.getBool
  of JString: value.getStr.toLowerAscii == "true"
  else: default

proc parseObjective(node: JsonNode): OrderObjectiveDef =
  result.typeName = str(node, "Type")
  result.kind = parseObjectiveKind(result.typeName)
  result.text = str(node, "Text")
  result.requiredCount = intVal(node, "RequiredCount", 1)
  let data = if node.kind == JObject and node.hasKey("Data"): node["Data"]
             else: newJNull()
  result.acceptedContextTags = str(data, "AcceptedContextTags")
  result.dropBox = str(data, "DropBox")
  result.dropBoxLocation = str(data, "DropBoxGameLocation")
  result.minimumCapacity = intVal(data, "MinimumCapacity", -1)
  let indicator = str(data, "DropBoxIndicatorLocation")
  if indicator.len > 0:
    let parts = indicator.splitWhitespace
    if parts.len >= 2:
      try:
        result.dropBoxX = parseInt(parts[0])
        result.dropBoxY = parseInt(parts[1])
      except ValueError:
        discard

proc parseReward(node: JsonNode): OrderRewardDef =
  result.typeName = str(node, "Type")
  result.kind = parseRewardKind(result.typeName)
  let data = if node.kind == JObject and node.hasKey("Data"): node["Data"]
             else: newJNull()
  result.amount = intVal(data, "Amount")
  result.multiplier = max(1, intVal(data, "Multiplier", 1))
  result.mailReceived = str(data, "MailReceived")
  result.itemId = str(data, "Item")
  result.itemCount = max(1, intVal(data, "ItemCount", 1))

proc parseSpecialOrder*(key: string, node: JsonNode): SpecialOrderDef =
  result.key = key
  result.name = str(node, "Name")
  result.requester = str(node, "Requester")
  result.text = str(node, "Text")
  result.duration = intVal(node, "Duration", 0)
  result.repeatable = boolVal(node, "Repeatable")
  result.requiredTags = str(node, "RequiredTags")
  result.condition = str(node, "Condition")
  result.orderType = str(node, "OrderType")
  result.specialRule = str(node, "SpecialRule")
  if node.kind == JObject and node.hasKey("Objectives"):
    for entry in node["Objectives"]:
      if entry.kind == JObject:
        result.objectives.add parseObjective(entry)
  if node.kind == JObject and node.hasKey("Rewards"):
    for entry in node["Rewards"]:
      if entry.kind == JObject:
        result.rewards.add parseReward(entry)

proc parseSpecialOrderTable*(root: JsonNode): Table[string, SpecialOrderDef] =
  result = initTable[string, SpecialOrderDef]()
  if root.isNil or root.kind != JObject:
    return
  for key, node in root:
    if node.kind == JObject:
      result[key] = parseSpecialOrder(key, node)

proc loadSpecialOrders*(path: string): Table[string, SpecialOrderDef] =
  ## Optional at runtime: a missing file yields an empty table.
  result = initTable[string, SpecialOrderDef]()
  if not fileExists(path):
    return
  let stream = open(path, fmRead)
  defer: stream.close()
  result = parseSpecialOrderTable(parseJson(stream.readAll()))
