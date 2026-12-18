## Data/Machines loading. The typed parser and the rule model live in
## sim/machines so the simulation stays file-free and deterministic; this
## module only owns the JSON I/O, mirroring the optional-asset contract of
## content/data.nim (a missing dump simply yields no machine recipes, like an
## install without shops.json).
##
## It is a separate module instead of part of content/data.nim because
## sim/items already imports content/data (ObjectData); adding an import of
## sim/machines to content/data would close the cycle
## data -> machines -> items -> data.

import std/[json, os]

import ../sim/machines

proc loadMachineRuleSet*(path: string,
                         kinds: openArray[string]): MachineRuleSet =
  ## Read the assetdump Data/Machines JSON and parse the selected rows (all
  ## rows when `kinds` is empty). Missing file returns an empty ruleset (an
  ## install without the dump has no machine recipes); malformed JSON raises
  ## like the other content loaders. fileExists guards first because
  ## syncio.open raises IOError on an absent path.
  result = MachineRuleSet()
  if not fileExists(path):
    return
  let stream = open(path, fmRead)
  defer: stream.close()
  result = parseMachineRuleSet(parseJson(stream.readAll()), kinds)

proc loadMachineRuleSet*(path: string): MachineRuleSet =
  ## Every machine row in the dump.
  loadMachineRuleSet(path, [])
