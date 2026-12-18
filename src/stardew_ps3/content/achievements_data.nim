## Optional Data/Achievements loader.
##
## achievements.json is the raw dictionary index -> "name^description^secret^
## prerequisite^sortOrder". A missing file leaves an empty definition list and
## the Achievements page simply has no rows.

import std/[json, os, strutils]
import ../sim/achievements

proc parseAchievementDefs*(root: JsonNode): seq[AchievementDef] =
  if root.isNil or root.kind != JObject:
    return
  for key, value in root:
    if value.kind != JString:
      continue
    try:
      result.add parseAchievementDef(parseInt(key.strip), value.getStr)
    except ValueError:
      discard

proc loadAchievementDefs*(path: string): seq[AchievementDef] =
  ## Optional at runtime: a missing file yields no definitions.
  if not fileExists(path):
    return
  let stream = open(path, fmRead)
  defer: stream.close()
  result = parseAchievementDefs(parseJson(stream.readAll()))
