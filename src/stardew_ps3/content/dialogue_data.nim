## Data/EngagementDialogue loader.
##
## Vanilla stores the engaged-spouse lines in one flat
## Dictionary<string,string> keyed "<NPC name><variant>", where variant is 0/1
## for ordinary marriages and "Roommate0" for a roommate engagement
## (NPC.cs:1658-1660, :1681, :3845-3854). The dump keeps the dictionary
## verbatim as JSON, so this module only parses and selects; the dialogue box
## itself stays in host/dialogue.

import std/[json, strutils, tables]

type
  EngagementDialogue* = Table[string, string]

proc parseEngagementDialogue*(raw: string): EngagementDialogue =
  ## Parse the dumped JSON object. Non-string values are skipped instead of
  ## being stringified, so a malformed dump degrades to "no line" rather than
  ## showing JSON syntax in the dialogue box.
  result = initTable[string, string]()
  if raw.strip.len == 0:
    return
  var root: JsonNode
  try:
    root = parseJson(raw)
  except JsonParsingError:
    return
  if root.kind != JObject:
    return
  for key, value in root.pairs:
    if value.kind == JString:
      result[key] = value.getStr

proc loadEngagementDialogue*(path: string): EngagementDialogue =
  ## Optional dump artifact: an absent or unreadable file is an empty table,
  ## exactly like a missing Data/EngagementDialogue asset.
  result = initTable[string, string]()
  var text = ""
  try:
    text = readFile(path)
  except IOError, OSError:
    return
  result = parseEngagementDialogue(text)

proc engagementKey*(npcName: string, variant: int,
                    roommate = false): string =
  ## Key shape used by NPC.cs: "Roommate0" for a roommate proposal
  ## (NPC.cs:1658), otherwise the bare name plus the 0/1 variant
  ## (NPC.cs:1681, :3848).
  if roommate:
    return npcName & "Roommate0"
  npcName & $variant

proc engagementLine*(lines: EngagementDialogue, npcName: string,
                     variant: int, roommate = false): string =
  ## The line for this NPC/variant, or "" when the dump has no row (the caller
  ## then falls back to its normal reaction text).
  lines.getOrDefault(engagementKey(npcName, variant, roommate))
