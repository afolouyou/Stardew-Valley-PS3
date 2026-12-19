## Structural Data/Festivals loader with vanilla's year-variant resolution.
##
## sim/festival.nim already reads the calendar fields and per-NPC dialogue rows
## from festivals.json. This module adds the structural script fields the event
## engine needs (set-up, mainEvent, afterEggHunt, afterIceFishing,
## secretSanta) and the _yN selection rule Event.TryGetFestivalDataForYear
## applies (Event.cs:4417-4443).
##
## Content module only: std/json plus the same optional-file contract as
## festival.nim (fileExists from oscommon so the PS3 cross-build never sees
## posix_fadvise).

import std/[json, options, strutils, tables]
from std/private/oscommon import fileExists

type
  FestivalDataRow* = object
    ## One Data/Festivals/<id> row flattened from the assetdump.
    id*: string
    displayName*: string
    locationName*: string
    startTime*, endTime*: int
    ## Structural script keys exactly as dumped ("set-up", "mainEvent",
    ## "afterEggHunt", ...) including their _yN variants.
    structural*: Table[string, string]
    dialogueRows*: Table[string, string]

  FestivalDataset* = object
    rows*: Table[string, FestivalDataRow]
    order*: seq[string]

proc loadFestivalData*(path: string): FestivalDataset =
  ## festivals.json is optional at runtime: absent output leaves an empty
  ## dataset and every lookup returns none, matching an install without
  ## Data/Festivals. The dump shape is the array emitted by assetdump.
  result = FestivalDataset(rows: initTable[string, FestivalDataRow](),
                           order: @[])
  if not fileExists(path):
    return
  let stream = open(path, fmRead)
  defer: stream.close()
  let root = parseJson(stream.readAll())
  if root.kind != JArray:
    raise newException(ValueError, "festivals must be an array: " & path)
  for node in root:
    if node.kind != JObject:
      continue
    var row = FestivalDataRow(
      id: node{"id"}.getStr(""),
      displayName: node{"displayName"}.getStr(""),
      locationName: node{"locationName"}.getStr(""),
      startTime: node{"startTime"}.getInt(0),
      endTime: node{"endTime"}.getInt(0),
      structural: initTable[string, string](),
      dialogueRows: initTable[string, string]())
    if row.id.len == 0:
      continue
    if node.hasKey("structural") and node["structural"].kind == JObject:
      for key, value in node["structural"]:
        if value.kind == JString:
          row.structural[key] = value.getStr
    if node.hasKey("dialogueRows") and node["dialogueRows"].kind == JObject:
      for key, value in node["dialogueRows"]:
        if value.kind == JString:
          row.dialogueRows[key] = value.getStr
    result.rows[row.id] = row
    result.order.add row.id

proc festivalData*(dataset: FestivalDataset, id: string): Option[FestivalDataRow] =
  if dataset.rows.hasKey(id):
    some(dataset.rows[id])
  else:
    none(FestivalDataRow)

proc variantCount*(rows: Table[string, string], key: string): int =
  ## Event.TryGetFestivalDataForYear walks the contiguous _y{n} chain upward
  ## to learn how many variants exist (Event.cs:4425-4430).
  result = 1
  if rows.len == 0:
    return
  while rows.hasKey(key & "_y" & $(result + 1)):
    inc result

proc valueForYear*(rows: Table[string, string], key: string,
                   year: int): Option[string] =
  ## Event.TryGetFestivalDataForYear (Event.cs:4417-4443): pick by modular
  ## cycling so anniversaries alternate instead of locking onto the newest.
  let num = variantCount(rows, key)
  var num2 = year mod num
  if num2 == 0:
    num2 = num
  let actualKey = if num2 > 1: key & "_y" & $num2 else: key
  if rows.hasKey(actualKey):
    some(rows[actualKey])
  else:
    none(string)

proc scriptForYear*(row: FestivalDataRow, key: string,
                    year: int): Option[string] =
  valueForYear(row.structural, key, year)

proc setUpForYear*(row: FestivalDataRow, year: int): Option[string] =
  scriptForYear(row, "set-up", year)

proc mainEventForYear*(row: FestivalDataRow, year: int): Option[string] =
  scriptForYear(row, "mainEvent", year)

proc afterEggHuntForYear*(row: FestivalDataRow, year: int): Option[string] =
  scriptForYear(row, "afterEggHunt", year)

proc afterIceFishingForYear*(row: FestivalDataRow, year: int): Option[string] =
  scriptForYear(row, "afterIceFishing", year)

proc secretSantaForYear*(row: FestivalDataRow, year: int): Option[string] =
  scriptForYear(row, "secretSanta", year)

proc splitScript(raw: string): seq[string] =
  ## Quote-aware slash split, same rule as Event.SplitPreconditions: a '/'
  ## inside a quoted dialogue run is text, not a command separator. Kept local
  ## so this content module never imports the sim event parser.
  var current = ""
  var quoted = false
  for ch in raw:
    if ch == '"':
      quoted = not quoted
      current.add ch
    elif ch == '/' and not quoted:
      result.add current
      current = ""
    else:
      current.add ch
  result.add current

proc scriptCommand*(script: string, name: string): Option[string] =
  ## First command in a festival script whose verb matches name, e.g.
  ## "changeToTemporaryMap" or "playerControl". Returns the whole command text.
  for part in splitScript(script):
    let tokens = part.splitWhitespace()
    if tokens.len > 0 and tokens[0] == name:
      return some(part.strip)
  none(string)

proc temporaryMapForYear*(row: FestivalDataRow, year: int): Option[string] =
  ## The temporary map the Set-Up script swaps in (changeToTemporaryMap
  ## Town-Christmas). The host falls back to the festival location's map when
  ## this map was not staged.
  let script = row.setUpForYear(year)
  if script.isNone:
    return none(string)
  let command = scriptCommand(script.get, "changeToTemporaryMap")
  if command.isNone:
    return none(string)
  let tokens = command.get.splitWhitespace()
  if tokens.len > 1: some(tokens[1]) else: none(string)

proc playerControlForYear*(row: FestivalDataRow, year: int): Option[string] =
  ## The playerControl sequence the Set-Up script arms (eggFestival,
  ## flowerFestival, luau, jellies, ...). sim/festival_days uses it to classify
  ## the day's mechanic.
  let script = row.setUpForYear(year)
  if script.isNone:
    return none(string)
  let command = scriptCommand(script.get, "playerControl")
  if command.isNone:
    return none(string)
  let tokens = command.get.splitWhitespace()
  if tokens.len > 1: some(tokens[1]) else: none(string)

proc hasMainEventForYear*(row: FestivalDataRow, year: int): bool =
  row.mainEventForYear(year).isSome

proc hostActorForYear*(row: FestivalDataRow, year: int): string =
  ## First actor a festival script speaks through. Lewis opens every
  ## ceremony, so this is the NPC the host interaction should target.
  for key in ["mainEvent", "set-up"]:
    let script = row.scriptForYear(key, year)
    if script.isNone:
      continue
    for part in splitScript(script.get):
      let tokens = part.splitWhitespace()
      if tokens.len >= 2 and tokens[0] == "speak":
        return tokens[1]
  ""

proc festivalShopId*(festivalId: string): string =
  ## Legacy festival shop ids. Event.checkAction's "Shop shop" branch rewrites
  ## the literal id "shop" to the festival's Pierre (or traveling merchant)
  ## Data/Shops row (Event.cs:12391-12415). The switch keys there are
  ## "festival_<id>", while this port stores the bare id.
  case festivalId
  of "spring13": "Festival_EggFestival_Pierre"
  of "spring24": "Festival_FlowerDance_Pierre"
  of "summer11": "Festival_Luau_Pierre"
  of "summer28": "Festival_DanceOfTheMoonlightJellies_Pierre"
  of "winter8": "Festival_FestivalOfIce_TravelingMerchant"
  of "winter25": "Festival_FeastOfTheWinterStar_Pierre"
  of "fall27": "Festival_SpiritsEve_Pierre"
  else: ""

proc festivalShopForAction*(action: string, festivalId: string): string =
  ## Resolve a festival map's Shop/OpenShop tile action to a Data/Shops id
  ## (Event.cs:12378-12431). Most festival maps already name the row
  ## (Shop Festival_Luau_Pierre); the Town maps carry the legacy literal
  ## "Shop shop", which only the active festival id can resolve. Returns ""
  ## for any other action so callers keep the generic tile behaviour.
  let tokens = action.splitWhitespace()
  if tokens.len < 2 or tokens[0].toLowerAscii notin ["shop", "openshop"]:
    return ""
  result = tokens[1]
  if result == "shop":
    # The switch in Event.cs only overwrites the literal when the festival has
    # a case; otherwise "shop" survives and the shop lookup misses.
    let mapped = festivalShopId(festivalId)
    if mapped.len > 0:
      result = mapped

proc allFestivalIds*(dataset: FestivalDataset): seq[string] =
  ## Insertion order of the dump, useful for debug menus.
  dataset.order

proc endsAtMidnight*(row: FestivalDataRow): bool =
  ## Event.exitEvent (Event.cs:4775-4781): Moonlight Jellies (summer28) and
  ## Spirit's Eve (fall27) fade out at 24:00 instead of 22:00.
  row.id == "summer28" or row.id == "fall27"

proc timeOfDayAfterFade*(row: FestivalDataRow): int =
  if row.endsAtMidnight: 2400 else: 2200
