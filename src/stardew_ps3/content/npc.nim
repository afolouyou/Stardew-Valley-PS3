## NPC data and schedule parsing for the PS3 port.
##
## Schedules follow the vanilla textual format from
## StardewValley/NPC.cs:5447-5746 (parseMasterScheduleImpl) and
## SplitScheduleCommands at :5747:
##
##   <time> <location> <x> <y> [facing] [behavior|"message"] / ...
##
## - Commands are separated by '/'.
## - Leading 'a' on time means "instantaneous" (teleport without pathfinding).
## - Special first-command forms: GOTO <key>, NOT friendship <npc> <hearts> ..., MAIL <flag>.
## - The last command's position is the NPC's default spawn point when no
##   schedule entry applies yet.
## - Behavior tokens recognized today: "faceDirection", "sleep", or any string
##   matching an AnimationDescriptions key (we only support sleep + face here).
##
## Data lives in hand-authored JSON under assets/data/characters.json because
## tools/assetdump does not yet export Data/Characters.xnb or
## Characters/schedules/*.xnb (no dotnet available in this environment). The
## JSON shape mirrors the vanilla fields the port needs; extend it when the
## pipeline grows.

import std/[json, options, strutils, tables]
import ../sim/calendar

type
  ScheduleEntry* = object
    time*: int            ## In-game minute of day, e.g. 900 = 9:00 AM.
    locationName*: string
    tileX*, tileY*: int
    facing*: int          ## 0=up 1=right 2=down 3=left; default 2.
    behavior*: string     ## Optional end-behavior token ("sleep", etc.).
    message*: string      ## Optional quoted end-message.
    instant*: bool        ## True when the raw time had leading 'a'.

  CharacterData* = object
    name*: string
    displayName*: string
    birthdaySeason*: string
    birthdayDay*: int
    age*: string          ## "adult" | "child" | "teen"
    homeLocation*: string ## DefaultMap equivalent.
    defaultTileX*, defaultTileY*: int
    datable*: bool
    socialAnxieties*: int
    spritePath*: string   ## e.g. "Characters/Pierre"
    portraitPath*: string
    scheduleRaw*: Table[string, string]  ## key -> raw script ("spring","summer","default",...)
    ## Festival placement index (CharacterData.FestivalVanillaActorIndex).
    ## A festival map's Set-Up layer encodes tileIndex = index*4 + facing, so
    ## this maps a tile back to the character (Event.cs:3282-3306). -1 means
    ## the character is never placed by a festival.
    festivalActorIndex*: int
    ## Wave 2 NPC atlas geometry. The assetdump packs each character's full
    ## sheet into two 64px columns of Characters_NPCs_atlas.rgba (128px wide),
    ## 4 directions x 16px cells of 16x32. atlasX/atlasY are the explicit
    ## two-column origin written by the dumper; atlasExplicit is false for
    ## legacy fixtures that only carry atlasRows, which keep the old cumulative
    ## single-column fallback. atlasRows remains the sheet height / 32.
    atlasRows*: int
    atlasExplicit*: bool
    atlasX*: int       ## 64px column in the 256-wide NPC atlas (0/64/128/192)
    atlasY*: int       ## absolute row in the NPC atlas

  ParsedSchedule* = object
    entries*: seq[ScheduleEntry]
    defaultLocation*: string
    defaultX*, defaultY*: int
    defaultFacing*: int

const SupportedScheduleKeys* = [
  "default", "spring", "summer", "fall", "winter",
  "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"
]

proc parseIntSafe(value: string, default: int): int =
  try:
    parseInt(value)
  except ValueError:
    default

proc parseBoolSafe(value: string, default: bool): bool =
  case value.strip.toLowerAscii
  of "true": true
  of "false": false
  else: default

proc splitScheduleCommands*(rawScript: string): seq[string] =
  ## Vanilla NPC.SplitScheduleCommands (NPC.cs:5747): split on '/', drop empty,
  ## trim each piece.
  result = newSeq[string]()
  for piece in rawScript.split('/'):
    let trimmed = piece.strip
    if trimmed.len > 0:
      result.add trimmed

proc parseTail(command: string, consumedTokens: int): tuple[behavior, message: string] =
  ## Extract the optional behavior token and/or quoted end-message from the
  ## raw schedule line after `consumedTokens` whitespace-delimited fields
  ## (time/location/x/y[/facing]). Mirrors vanilla's handling where the quoted
  ## portion is taken from the ORIGINAL line via Substring(indexOf("\"")) so
  ## internal spaces survive (NPC.cs:5679-5685). Implementation avoids fragile
  ## byte-position arithmetic: it walks the line token-by-token up to
  ## consumedTokens, then treats the remainder as the tail.
  result.behavior = ""
  result.message = ""
  # Walk to the start of the tail by skipping `consumedTokens` runs of
  # non-whitespace separated by whitespace.
  var pos = 0
  var seen = 0
  while seen < consumedTokens:
    while pos < command.len and command[pos] in {' ', '\t'}:
      inc pos
    if pos >= command.len:
      break
    while pos < command.len and not (command[pos] in {' ', '\t'}):
      inc pos
    inc seen
  # Skip inter-token whitespace before the tail.
  while pos < command.len and command[pos] in {' ', '\t'}:
    inc pos
  if pos >= command.len:
    return
  let tail = command.substr(pos)
  # Find the first double-quote in the tail. Anything strictly before it is
  # the behavior token (may be empty); anything between the first and last
  # quote is the message verbatim.
  #
  # NOTE: strutils.substr(s, start, last) uses INCLUSIVE bounds, so
  # substr(0, 0) returns one character rather than an empty slice. All
  # slicing below therefore goes through explicit index arithmetic to avoid
  # that off-by-one class of bug entirely.
  let openIdx = tail.find('"')
  if openIdx < 0:
    result.behavior = tail.strip
    return
  if openIdx > 0:
    let beforeQuote = tail[0 ..< openIdx].strip
    if beforeQuote.len > 0:
      result.behavior = beforeQuote
  # Slice past the opening quote without relying on substr's inclusive end.
  let afterOpenStart = openIdx + 1
  if afterOpenStart >= tail.len:
    return
  let afterOpen = tail[afterOpenStart ..< tail.len]
  let closeRel = afterOpen.find('"')
  if closeRel >= 0:
    result.message = afterOpen[0 ..< closeRel]
  else:
    result.message = afterOpen

proc parseOneEntry*(command: string): Option[ScheduleEntry] =
  ## Parse one '/'-delimited command into a ScheduleEntry. Returns none for
  ## redirect/control commands (GOTO, NOT, MAIL) which callers handle before
  ## reaching here, and for malformed lines.
  let parts = command.splitWhitespace
  if parts.len < 4:
    return none(ScheduleEntry)
  var index = 0
  var timeToken = parts[index]
  var instant = false
  if timeToken.len > 0 and timeToken[0] == 'a':
    instant = true
    timeToken = timeToken.substr(1)
  let timeValue = parseIntSafe(timeToken, -1)
  if timeValue < 0:
    return none(ScheduleEntry)
  inc index
  # Some vanilla scripts omit x/y for bed-only entries; we require them here
  # because the port does not implement the married-fallback branch yet.
  let locationName = parts[index]
  inc index
  let tileX = parseIntSafe(parts[index], -1)
  inc index
  if tileX < 0:
    return none(ScheduleEntry)
  let tileY = parseIntSafe(parts[index], -1)
  inc index
  if tileY < 0:
    return none(ScheduleEntry)
  # Count how many leading tokens we've definitively consumed so far: time,
  # location, x, y = 4. An optional fifth numeric token in [0..3] is facing.
  var consumed = 4
  var facing = 2
  if index < parts.len:
    let maybeFacing = parseIntSafe(parts[index], -1)
    if maybeFacing >= 0 and maybeFacing <= 3:
      facing = maybeFacing
      inc index
      inc consumed
  let tailResult = parseTail(command, consumed)
  some(ScheduleEntry(
    time: timeValue,
    locationName: locationName,
    tileX: tileX,
    tileY: tileY,
    facing: facing,
    behavior: tailResult.behavior,
    message: tailResult.message,
    instant: instant))

type RedirectTarget = object
  key*: string

proc resolveRedirect*(commands: seq[string]): Option[RedirectTarget] =
  ## Detect a leading GOTO <season-or-key> control command. Returns the target
  ## key when found so callers can recurse into another schedule bucket, mirroring
  ## parseMasterScheduleImpl's early-exit branches (NPC.cs:5473-5551).
  if commands.len == 0:
    return none(RedirectTarget)
  let first = commands[0]
  if first.startsWith("GOTO "):
    let target = first.substr(5).strip
    if target.len > 0:
      return some(RedirectTarget(key: target))
  none(RedirectTarget)

proc parseScheduleScript*(scriptKey: string,
                          rawScript: string,
                          allScripts: Table[string, string]): ParsedSchedule =
  ## Parse one schedule script, following GOTO redirects up to a small depth to
  ## avoid infinite loops (vanilla tracks visited keys; we cap iterations).
  var currentKey = scriptKey
  var remaining = 8
  var visited = initTable[string, bool]()
  while remaining > 0:
    if visited.hasKey(currentKey):
      break
    visited[currentKey] = true
    dec remaining
    let raw = if allScripts.hasKey(currentKey): allScripts[currentKey] else: rawScript
    let commands = splitScheduleCommands(raw)
    if commands.len == 0:
      break
    let redirect = resolveRedirect(commands)
    if redirect.isSome:
      currentKey = redirect.get.key
      continue
    # Normal path: collect entries from every non-control command.
    for cmd in commands:
      let parsed = parseOneEntry(cmd)
      if parsed.isSome:
        result.entries.add parsed.get
    # Last valid entry defines the default spawn position, matching vanilla's
    # trailing text5/num2/num3 bookkeeping (NPC.cs:5545-5548, :5695-5700).
    if result.entries.len > 0:
      let last = result.entries[^1]
      result.defaultLocation = last.locationName
      result.defaultX = last.tileX
      result.defaultY = last.tileY
      result.defaultFacing = last.facing
    break

proc loadCharacterData*(node: JsonNode): CharacterData =
  result.name = node{"name"}.getStr("")
  result.displayName = node{"displayName"}.getStr(result.name)
  result.birthdaySeason = node{"birthdaySeason"}.getStr("spring")
  result.birthdayDay = node{"birthdayDay"}.getInt(1)
  result.age = node{"age"}.getStr("adult")
  result.homeLocation = node{"homeLocation"}.getStr("Town")
  result.defaultTileX = node{"defaultTileX"}.getInt(0)
  result.defaultTileY = node{"defaultTileY"}.getInt(0)
  # In vanilla Data/Characters and our fixture, booleans are real JSON bools,
  # not strings. getStr() on a JBool falls through to the default, so read
  # getBool() directly; fall back to parseBoolSafe only when the node is a
  # quoted string (legacy/hand-edited fixtures).
  let datableNode = node{"datable"}
  if not datableNode.isNil and datableNode.kind == JBool:
    result.datable = datableNode.getBool(false)
  else:
    result.datable = parseBoolSafe(datableNode.getStr("false"), false)
  result.socialAnxieties = node{"socialAnxieties"}.getInt(0)
  result.spritePath = node{"spritePath"}.getStr("Characters/" & result.name)
  result.portraitPath = node{"portraitPath"}.getStr("Portraits/" & result.name)
  # Wave 2 atlas geometry: number of 32px rows this character occupies in
  # Characters_NPCs_atlas.rgba. Defaults to 1 so every existing fixture (and
  # the pre-atlas single-row assumption) keeps working unchanged.
  result.festivalActorIndex = node{"festivalActorIndex"}.getInt(-1)
  result.atlasRows = max(1, node{"atlasRows"}.getInt(1))
  # Two-column atlas origins. Both must be present and non-negative; skipped
  # sheets are written as -1 by the dumper and fall back to the legacy
  # cumulative layout, as do fixtures that predate explicit offsets.
  let hasAtlasX = node.hasKey("atlasX")
  let hasAtlasY = node.hasKey("atlasY")
  let explicitX = node{"atlasX"}.getInt(-1)
  let explicitY = node{"atlasY"}.getInt(-1)
  result.atlasExplicit = hasAtlasX and hasAtlasY and
                         explicitX >= 0 and explicitY >= 0
  result.atlasX = if result.atlasExplicit: explicitX else: -1
  result.atlasY = if result.atlasExplicit: explicitY else: -1
  result.scheduleRaw = initTable[string, string]()
  let sched = node{"schedules"}
  if not sched.isNil and sched.kind == JObject:
    for key, value in sched:
      if value.kind == JString:
        result.scheduleRaw[key] = value.getStr

proc internalNameFor*(character: CharacterData): string =
  ## Stable key for Data/Characters-keyed data: schedules, dialogue sheets,
  ## friendship entries and festival/rainy rows all use this internal name
  ## ("Penny"), never the localized display label.
  character.name

proc displayNameFor*(character: CharacterData): string =
  ## Safe UI label. Data/Characters carries a localized token such as
  ## "[LocalizedText Strings\NPCNames:Penny]"; that must never leak into the
  ## HUD or the dialogue header. Resolve the token's plain suffix (the NPC
  ## name), else preserve a plain displayName, else fall back to the internal
  ## name so no caller can display a raw token.
  if character.displayName.len == 0:
    return character.name
  if character.displayName.startsWith("[LocalizedText"):
    let colon = character.displayName.rfind(':')
    if colon >= 0:
      var label = character.displayName[colon + 1 .. ^1]
      if label.endsWith("]"):
        label.setLen(label.len - 1)
      label = label.strip
      if label.len > 0:
        return label
    return character.name
  character.displayName

proc hasExplicitAtlas*(character: CharacterData): bool =
  ## True when the dumper wrote a two-column origin for this character.
  ## Legacy fixtures/atlases only carry atlasRows and use the cumulative
  ## single-column fallback.
  character.atlasExplicit

proc atlasOrigin*(characters: openArray[CharacterData],
                  index: int): tuple[x, y: int] =
  ## Atlas origin for spawn index `index`. Explicit atlasX/atlasY from the
  ## repacked two-column atlas win; a legacy roster with only atlasRows keeps
  ## the old single-column layout (x=0, y=sum(rows before) * 32).
  if index < 0 or index >= characters.len:
    return (0, 0)
  let character = characters[index]
  if character.hasExplicitAtlas:
    return (character.atlasX, character.atlasY)
  var y = 0
  for i in 0 ..< index:
    y += max(1, characters[i].atlasRows) * 32
  (0, y)

proc loadCharactersJson*(root: JsonNode): seq[CharacterData] =
  if root.isNil or root.kind != JArray:
    return
  for node in root:
    if node.kind == JObject:
      result.add loadCharacterData(node)

proc parseScheduleForSeason*(character: CharacterData,
                             season: Season): ParsedSchedule =
  ## Pick the season-specific script when present, falling back to "default"
  ## then "spring", exactly like getMasterScheduleEntry + TryLoadSchedule
  ## (NPC.cs:6013-6030, :5754-5800).
  let seasonKey = season.seasonName.toLowerAscii
  var startKey = seasonKey
  if not character.scheduleRaw.hasKey(startKey):
    if character.scheduleRaw.hasKey("default"):
      startKey = "default"
    elif character.scheduleRaw.hasKey("spring"):
      startKey = "spring"
    else:
      return
  let raw = character.scheduleRaw[startKey]
  parseScheduleScript(startKey, raw, character.scheduleRaw)
