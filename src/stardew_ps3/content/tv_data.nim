## Optional Data/TV loader.
##
## Data/TV is two dictionaries, CookingChannel and TipChannel, keyed by day
## number (DataLoader.Tv_CookingChannel / Tv_TipChannel). assetdump writes them
## to data/tv.json. A missing file leaves both tables empty and the TV page
## simply shows the weather/fortune programs.

import std/[json, os, tables]
import ../sim/tv

proc stringTable(node: JsonNode): Table[string, string] =
  result = initTable[string, string]()
  if node.isNil or node.kind != JObject:
    return
  for key, value in node:
    if value.kind == JString:
      result[key] = value.getStr

proc parseTvData*(root: JsonNode): TvData =
  if root.isNil or root.kind != JObject:
    return
  if root.hasKey("CookingChannel"):
    result.cooking = stringTable(root["CookingChannel"])
  if root.hasKey("TipChannel"):
    result.tips = stringTable(root["TipChannel"])

proc loadTvData*(path: string): TvData =
  ## Optional at runtime: a missing tv.json yields empty tables.
  if not fileExists(path):
    return
  let stream = open(path, fmRead)
  defer: stream.close()
  result = parseTvData(parseJson(stream.readAll()))
