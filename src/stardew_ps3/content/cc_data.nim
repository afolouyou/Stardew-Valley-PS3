## Optional Data/Bundles loader.
##
## Data/Bundles is Dictionary<string,string> (DataLoader.cs:126-131), dumped by
## assetdump to data/bundles.json. Optional like every other content dump: a
## missing file leaves the Community Center with no bundle definitions.

import std/[json, os, tables]
import ../sim/community_center

proc parseBundleData*(root: JsonNode): Table[string, string] =
  ## Raw "AreaName/index" -> slash string rows, before Bundle.cs parsing.
  result = initTable[string, string]()
  if root.isNil or root.kind != JObject:
    return
  for key, node in root:
    if node.kind == JString:
      result[key] = node.getStr

proc loadBundleData*(path: string): Table[string, string] =
  result = initTable[string, string]()
  if not fileExists(path):
    return
  let stream = open(path, fmRead)
  defer: stream.close()
  result = parseBundleData(parseJson(stream.readAll()))

proc loadBundles*(path: string): Table[int, BundleDef] =
  ## Convenience: load and parse in one step.
  parseBundles(loadBundleData(path))
