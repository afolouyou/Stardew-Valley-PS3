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

import std/json
import ../sim/machines

proc loadMachineRuleSet*(path: string,
                         kinds: set[MachineKind] = {machineFurnace,
                                                    machineKeg}): MachineRuleSet =
  ## Read the assetdump Data/Machines JSON and parse it. Missing file returns
  ## an empty ruleset; malformed JSON raises like the other content loaders.
  ## `kinds` defaults to the machines this slice implements; the Preserves Jar
  ## stays out until the tag/preserve pipeline lands.
  result = MachineRuleSet()
  let stream = open(path, fmRead)
  if stream.isNil:
    return
  defer: stream.close()
  result = parseMachineRuleSet(parseJson(stream.readAll()), kinds)
