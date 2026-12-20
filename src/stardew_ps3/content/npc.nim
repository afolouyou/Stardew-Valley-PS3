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
## Data comes from tools/assetdump (Data/Characters, Characters/schedules/*,
## Characters/Dialogue/*), written as assets/data/characters.json. The JSON
## shape mirrors the vanilla fields the port needs: identity/birthday/age,
## Home rows (default map/tile/direction), animation cell size, schedules and
## the packed atlas origin. Extend it when the pipeline grows.

import std/[json, options, os, sets, strutils, tables]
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

  NpcHomeEntry* = object
    ## One row of CharacterData.Home (NPC.ReadNpcHomeData, NPC.cs:851-866).
    ## Vanilla picks the first row whose Condition passes; the runtime keeps the
    ## condition text so it can at least honour unconditional rows.
    location*: string
    tileX*, tileY*: int
    direction*: int      ## 0=up 1=right 2=down 3=left.
    condition*: string

  CharacterData* = object
    name*: string
    displayName*: string
    birthdaySeason*: string
    birthdayDay*: int
    age*: string          ## "adult" | "child" | "teen"
    homeLocation*: string ## HomeRegion (fallback when Home has no row).
    defaultTileX*, defaultTileY*: int
    ## Animation cell size from Data/Characters Size. The renderer always
    ## samples a 16x32 cell, so the atlas packer pads shorter cells (Krobus and
    ## Dwarf are 16x24) instead of dropping the character.
    cellWidth*, cellHeight*: int
    home*: seq[NpcHomeEntry]  ## Real default map/tile/direction per character.
    datable*: bool
    ## CharacterData.CanBeRomanced: the 8-heart cap in the perfection friendship
    ## check (Utility.cs:3013-3021).
    canBeRomanced*: bool
    ## CharacterData.CanSocialize is a game-state query; only an immutably
    ## false value excludes the NPC from perfection (Utility.cs:3016). The dump
    ## may omit it, which means "social".
    canSocialize*: bool
    ## CharacterData.PerfectionScore: counted in maxedFriendshipPercent.
    perfectionScore*: bool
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
    ## False when the dumper explicitly wrote atlasX/atlasY = -1 (sheet missing
    ## or unusable). Legacy fixtures without those fields stay true and keep the
    ## cumulative fallback. The runtime must not spawn an NPC without art.
    hasArt*: bool

  ParsedSchedule* = object
    entries*: seq[ScheduleEntry]
    defaultLocation*: string
    defaultX*, defaultY*: int
    defaultFacing*: int
    ## ``GOTO no_schedule`` sets NPC.followSchedule = false and returns no
    ## parsed path (NPC.cs:5487-5500), so the entity must stop instead of
    ## falling back to an earlier entry.
    noSchedule*: bool

  ScheduleContext* = object
    ## Inputs parseMasterScheduleImpl reads from the world (NPC.cs:5471-5628).
    ## Defaults keep the pre-context behavior for fixtures without them.
    seasonKey*: string            ## Game1.currentSeason ("spring"...).
    mailReceived*: HashSet[string] ## Game1.MasterPlayer.mailReceived.
    friendshipHearts*: Table[string, int] ## per NPC heart level for NOT.
    married*: bool                ## NPC.isMarried() for the bed target.
    characterName*: string        ## NPC name, for the <name>_sleep behavior.
    defaultMap*: string           ## NPC.defaultMap.
    defaultX*, defaultY*: int      ## NPC.defaultPosition / 64.

  ScheduleDayContext* = object
    ## Inputs of NPC.TryLoadSchedule's key search (NPC.cs:5754-5920). One
    ## value describes one NPC's day, so per-NPC fields (hearts, married) are
    ## set by the caller that knows which character is being resolved.
    season*: Season
    dayOfMonth*: int              ## Game1.dayOfMonth, 1..28.
    year*: int                    ## Game1.year (GreenRain is year 1 only).
    hearts*: int                  ## this NPC's heart level (points / 250).
    mailReceived*: HashSet[string] ## Game1.MasterPlayer.mailReceived.
    raining*: bool                ## currentLocation.IsRainingHere().
    greenRain*: bool              ## Game1.isGreenRain.
    married*: bool                ## NPC.isMarried() (spouse schedule keys).
    islandScheduleName*: string   ## NPC.islandScheduleName when on the island.
    preferRain2*: bool            ## the Game1.random.NextBool() pick between
                                  ## "rain2" and "rain" (deterministic here).
    targetLocation*: string       ## the location Home conditions resolve for
                                  ## (ReadNpcHomeData's currentLocation).

const SupportedScheduleKeys* = [
  "default", "spring", "summer", "fall", "winter",
  "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"
]

## Vanilla map names that the port registers under a different LocationDef
## name. Schedules are authored against the original map names
## (Characters/schedules/<Name>), so an NPC sent to "AnimalShop" would never
## draw on the port's "MarnieBarn" map without this translation.
##
## The Community Center is special: one vanilla map name covers three port
## rows (Ruins/Refurbished/Joja), chosen at runtime by
## CommunityCenter.updateMap, so canonicalNpcLocation takes the live variant.
const NpcLocationAliasPairs* = [
  ("AnimalShop", "MarnieBarn"),   # MarnieBarn is the port row for AnimalShop.
  ("Sunroom", "SeedShop"),        # Caroline's sunroom opens off Pierre's house
                                   # (GameLocation.cs:2233 Warp_Sunroom_Door).
]

proc canonicalNpcLocation*(name: string,
                           communityCenter = "CommunityCenter_Ruins"): string =
  ## Translate a schedule map name into the port's registered location name.
  ## Unknown names pass through unchanged: the NPC runtime then keeps them in
  ## the schedule's own map (and stays invisible if that map is not ported),
  ## exactly like an unregistered vanilla location.
  if name == "CommunityCenter":
    return communityCenter
  for (vanilla, port) in NpcLocationAliasPairs:
    if name == vanilla:
      return port
  name

proc applyLocationAliases*(schedule: var ParsedSchedule,
                           communityCenter = "CommunityCenter_Ruins") =
  ## Rewrite every entry (and the trailing default spawn) to the port's map
  ## names. Applied by the runtime after parsing, never by the parser itself,
  ## so raw schedule inspection keeps the vanilla spelling.
  for entry in schedule.entries.mitems:
    entry.locationName = canonicalNpcLocation(entry.locationName, communityCenter)
  schedule.defaultLocation =
    canonicalNpcLocation(schedule.defaultLocation, communityCenter)

proc npcTalkShopId*(npcName, locationName: string,
                    canUnderstandDwarves = true): string =
  ## Shops that open from talking to the NPC instead of a counter action.
  ## NPC.checkAction handles exactly two: Krobus in the Sewer opens ShadowShop
  ## and the Dwarf in the Mine opens Dwarf; both return before any dialogue
  ## (NPC.cs:2848-2858). The Dwarf branch also requires
  ## who.canUnderstandDwarves (Farmer.cs:1320: HasDwarvishTranslationGuide),
  ## otherwise the talk stays a normal (unintelligible) conversation.
  ## Anywhere else the talk path is normal.
  if npcName == "Krobus" and locationName == "Sewer":
    return "ShadowShop"
  if npcName == "Dwarf" and locationName == "Mine" and canUnderstandDwarves:
    return "Dwarf"
  ""

proc npcTalkOpensAnimalPage*(npcName, locationName: string): bool =
  ## Marnie's animal counter. Vanilla opens it from the AnimalShop map's
  ## counter tile ("AnimalShop" Action -> GameLocation.animalShop,
  ## GameLocation.cs:9890-9893, :11040), but the port maps the AnimalShop
  ## schedule/location name onto MarnieBarn, whose map has no counter tile.
  ## Talking to Marnie from the counter side is then the only reachable path.
  npcName == "Marnie" and
    (locationName == "MarnieBarn" or locationName == "AnimalShop")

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

proc parseNpcDirection*(value: string): int =
  ## Utility.TryParseDirection as used by NPC.ReadNpcHomeData (NPC.cs:859):
  ## up/right/down/left -> 0..3, anything unrecognized -> 0 (up).
  case value.strip.toLowerAscii
  of "up": 0
  of "right": 1
  of "down": 2
  of "left": 3
  else: 0

proc shortDayName*(dayOfMonth: int): string =
  ## Game1.shortDayNameFromDayOfSeason (Game1.cs:10401-10414) over
  ## WorldDate.GetDayOfWeekFor (WorldDate.cs:237-239): day mod 7 with .NET's
  ## Sunday = 0 order.
  const Names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
  if dayOfMonth < 0:
    return ""
  Names[dayOfMonth mod 7]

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

proc bedEntry(command: string, ctx: ScheduleContext,
              scriptTable: Table[string, string]): Option[ScheduleEntry] =
  ## `bed` target of parseMasterScheduleImpl (NPC.cs:5510-5586): a married NPC
  ## goes to the BusStop bed tile (9,23,facing 3); anyone else inherits the last
  ## command of "default" (or "spring"), then the NPC's defaultMap/Position.
  let parts = command.splitWhitespace
  if parts.len < 2 or parts[1] != "bed":
    return none(ScheduleEntry)
  var timeToken = parts[0]
  var instant = false
  if timeToken.len > 0 and timeToken[0] == 'a':
    instant = true
    timeToken = timeToken.substr(1)
  let timeValue = parseIntSafe(timeToken, -1)
  if timeValue < 0:
    return none(ScheduleEntry)
  var entry = ScheduleEntry(time: timeValue, facing: 2, instant: instant,
                            behavior: "sleep")
  if ctx.married:
    entry.locationName = "BusStop"
    entry.tileX = 9
    entry.tileY = 23
    entry.facing = 3
    return some(entry)
  var source = ""
  if scriptTable.hasKey("default"):
    source = scriptTable["default"]
  elif scriptTable.hasKey("spring"):
    source = scriptTable["spring"]
  if source.len > 0:
    let lastCommands = splitScheduleCommands(source)
    if lastCommands.len > 0:
      let tail = lastCommands[^1].splitWhitespace
      if tail.len >= 4:
        entry.locationName = tail[1]
        entry.tileX = parseIntSafe(tail[2], 0)
        entry.tileY = parseIntSafe(tail[3], 0)
        if tail.len >= 5:
          let facing = parseIntSafe(tail[4], -1)
          if facing in 0..3:
            entry.facing = facing
        return some(entry)
  if ctx.defaultMap.len > 0:
    entry.locationName = ctx.defaultMap
    entry.tileX = ctx.defaultX
    entry.tileY = ctx.defaultY
    return some(entry)
  none(ScheduleEntry)

proc parseScheduleScript*(scriptKey: string,
                          rawScript: string,
                          allScripts: Table[string, string],
                          ctx = ScheduleContext()): ParsedSchedule =
  ## Parse one schedule script, following GOTO redirects up to a small depth to
  ## avoid infinite loops (vanilla tracks visited keys; we cap iterations).
  ## The control commands of parseMasterScheduleImpl (NPC.cs:5471-5628) are
  ## interpreted here: GOTO (season fallback to spring, no_schedule), NOT
  ## friendship, MAIL, and the `bed` target.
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
    var index = 0
    # First command: GOTO (NPC.cs:5473-5507).
    if commands[0].contains("GOTO"):
      let target = commands[0].splitWhitespace
      var key = if target.len >= 2: target[1] else: "spring"
      if key.toLowerAscii == "season":
        key = ctx.seasonKey
        if not allScripts.hasKey(key):
          key = "spring"
      if allScripts.hasKey(key):
        currentKey = key
        continue
      currentKey = "spring"
      if not allScripts.hasKey(currentKey):
        break
      continue
    # NOT friendship (NPC.cs:5509-5533): a met threshold sends the NPC to
    # its spring schedule; otherwise the NOT command is skipped by num++.
    if commands[0].contains("NOT"):
      let parts = commands[0].splitWhitespace
      if parts.len >= 2 and parts[1].toLowerAscii == "friendship":
        var met = false
        var k = 2
        while k + 1 < parts.len:
          let hearts = parseIntSafe(parts[k + 1], -1)
          if hearts >= 0 and ctx.friendshipHearts.getOrDefault(parts[k], 0) >= hearts:
            met = true
            break
          inc k, 2
        if met:
          currentKey = "spring"
          continue
        index = 1
    elif commands[0].contains("MAIL"):
      # MAIL (NPC.cs:5534-5541): skip the MAIL command, or MAIL + the next
      # command when the flag is already set (the usual MAIL/GOTO pair).
      let parts = commands[0].splitWhitespace
      if parts.len >= 2:
        index = if parts[1] in ctx.mailReceived: 2 else: 1
    # GOTO at the (possibly shifted) position (NPC.cs:5542-5562).
    if index < commands.len and commands[index].contains("GOTO"):
      let parts = commands[index].splitWhitespace
      if parts.len >= 2:
        var key = parts[1]
        if key.toLowerAscii == "no_schedule":
          result.noSchedule = true
          return
        if key.toLowerAscii == "season":
          key = ctx.seasonKey
        if not allScripts.hasKey(key):
          key = "spring"
        currentKey = key
        if allScripts.hasKey(currentKey):
          continue
        break
    # Normal path: collect entries from every command at/after index.
    for j in index ..< commands.len:
      let cmd = commands[j]
      let bed = bedEntry(cmd, ctx, allScripts)
      if bed.isSome:
        result.entries.add bed.get
        continue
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
  result.cellWidth = node{"cellWidth"}.getInt(16)
  result.cellHeight = node{"cellHeight"}.getInt(32)
  let homeNode = node{"home"}
  if not homeNode.isNil and homeNode.kind == JArray:
    for row in homeNode:
      if row.kind != JObject:
        continue
      let loc = row{"location"}.getStr("")
      if loc.len == 0:
        continue
      result.home.add NpcHomeEntry(
        location: loc,
        tileX: row{"tileX"}.getInt(0),
        tileY: row{"tileY"}.getInt(0),
        direction: parseNpcDirection(row{"direction"}.getStr("")),
        condition: row{"condition"}.getStr(""))
  # In vanilla Data/Characters and our fixture, booleans are real JSON bools,
  # not strings. getStr() on a JBool falls through to the default, so read
  # getBool() directly; fall back to parseBoolSafe only when the node is a
  # quoted string (legacy/hand-edited fixtures).
  let datableNode = node{"datable"}
  if not datableNode.isNil and datableNode.kind == JBool:
    result.datable = datableNode.getBool(false)
  else:
    result.datable = parseBoolSafe(datableNode.getStr("false"), false)
  # Perfection fields (Utility.cs:3004-3031). A dump that predates them omits
  # the keys and gets the vanilla defaults: romanceable follows datable,
  # social and counted are true.
  result.canBeRomanced =
    if node.hasKey("canBeRomanced"): node{"canBeRomanced"}.getBool(result.datable)
    else: result.datable
  let socialNode = node{"canSocialize"}
  if socialNode.isNil:
    result.canSocialize = true
  elif socialNode.kind == JBool:
    result.canSocialize = socialNode.getBool(true)
  else:
    # A game-state query: only an immutably false literal excludes the NPC.
    let raw = socialNode.getStr("").strip.toLowerAscii
    result.canSocialize = raw notin ["false", "f"]
  result.perfectionScore = node{"perfectionScore"}.getBool(true)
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
  # An explicit -1 is the dumper's "no usable sheet" marker (missing texture or
  # unexpected width); a legacy fixture simply omits both fields.
  result.hasArt = not (hasAtlasX and hasAtlasY and
                       (explicitX < 0 or explicitY < 0))
  result.atlasX = if result.atlasExplicit: explicitX else: -1
  result.atlasY = if result.atlasExplicit: explicitY else: -1
  result.scheduleRaw = initTable[string, string]()
  let sched = node{"schedules"}
  if not sched.isNil and sched.kind == JObject:
    for key, value in sched:
      if value.kind == JString:
        result.scheduleRaw[key] = value.getStr

type
  HomeContext* = object
    ## World state a CharacterData.Home row condition can read
    ## (NPC.ReadNpcHomeData -> GameStateQuery.CheckConditions, NPC.cs:854-861).
    date*: GameDate
    mailReceived*: HashSet[string]
    ## Context location for LOCATION_NAME / HAS_TARGET_LOCATION. Empty means
    ## "not known", so those clauses evaluate false.
    targetLocation*: string

proc homeConditionMatches*(condition: string, ctx: HomeContext): bool =
  ## The small GameStateQuery subset Home rows use in the shipped data.
  ## Comma-separated queries are AND-ed (GameStateQuery.CheckConditionsImpl,
  ## GameStateQuery.cs:2213-2255). Supported clauses: PLAYER_HAS_MAIL,
  ## SEASON, DAY_OF_MONTH, DAY_OF_WEEK, YEAR, LOCATION_NAME and
  ## HAS_TARGET_LOCATION, each optionally negated with '!'. Any other clause
  ## (or a malformed one) is false, so a conditional row falls through to the
  ## next row instead of being guessed true.
  if condition.strip.len == 0 or condition.strip.toUpperAscii == "TRUE":
    return true
  if condition.strip.toUpperAscii == "FALSE":
    return false
  for group in condition.split(','):
    let parts = group.splitWhitespace
    if parts.len == 0:
      continue
    var negated = false
    var key = parts[0]
    if key.startsWith("!"):
      negated = true
      key = key[1 .. ^1]
    var matched = false
    case key.toUpperAscii
    of "PLAYER_HAS_MAIL":
      # PLAYER_HAS_MAIL [Host|Current] <flag>
      var start = 1
      if start < parts.len and parts[start].toLowerAscii in ["host", "current"]:
        inc start
      if start < parts.len:
        matched = parts[start .. ^1].join(" ") in ctx.mailReceived
    of "SEASON":
      for i in 1 ..< parts.len:
        matched = matched or
          parts[i].toLowerAscii == seasonName(ctx.date.season).toLowerAscii
    of "DAY_OF_MONTH":
      for i in 1 ..< parts.len:
        let raw = parts[i].toLowerAscii
        if raw == "even":
          matched = matched or ctx.date.day mod 2 == 0
        elif raw == "odd":
          matched = matched or ctx.date.day mod 2 == 1
        else:
          matched = matched or parseIntSafe(raw, -1) == ctx.date.day
    of "DAY_OF_WEEK":
      let today = shortDayName(ctx.date.day)
      for i in 1 ..< parts.len:
        matched = matched or parts[i].toLowerAscii == today.toLowerAscii
    of "YEAR":
      matched = parts.len > 1 and parseIntSafe(parts[1], -1) == ctx.date.year
    of "LOCATION_NAME":
      # LOCATION_NAME [Target] <name>: the shipped Home row uses the Target
      # selector, which refers to the location being resolved.
      var start = 1
      if start < parts.len and parts[start].toLowerAscii in ["target", "here"]:
        inc start
      if start < parts.len and ctx.targetLocation.len > 0:
        matched = parts[start .. ^1].join(" ") == ctx.targetLocation
    of "HAS_TARGET_LOCATION":
      matched = ctx.targetLocation.len > 0
    else:
      matched = false
    if matched == negated:
      return false
  true

proc defaultHome*(character: CharacterData,
                  ctx: HomeContext = HomeContext()): Option[NpcHomeEntry] =
  ## First CharacterData.Home row whose Condition passes, mirroring
  ## NPC.ReadNpcHomeData (NPC.cs:851-866): a null/empty condition is always
  ## true and rows are tried in data order. Conditions are evaluated by the
  ## documented subset in homeConditionMatches; an unsupported clause is
  ## false, so the row is skipped and a later unconditional row wins (the
  ## honest fallback rather than guessing). None means vanilla's built-in
  ## Town (29,67) fallback, which the runtime replaces with HomeRegion.
  for row in character.home:
    if row.condition.len == 0 or homeConditionMatches(row.condition, ctx):
      return some(row)
  none(NpcHomeEntry)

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

proc loadCharactersFile*(path: string): seq[CharacterData] =
  ## Load data/characters.json from disk. Callers that need the roster outside
  ## the NPC runtime (perfection) can use this instead of duplicating the JSON
  ## parse; a missing file is an empty roster, matching the runtime fallback.
  if not fileExists(path):
    return @[]
  result = loadCharactersJson(parseFile(path))

proc hasSchedule*(character: CharacterData, key: string): bool =
  ## Schedule-table lookup that tolerates a default (nil) Table in fixtures.
  character.scheduleRaw.len > 0 and character.scheduleRaw.hasKey(key)

proc selectScheduleKey*(character: CharacterData,
                        ctx: ScheduleDayContext): Option[string] =
  ## NPC.TryLoadSchedule's key search (NPC.cs:5754-5920), in vanilla order.
  ## Each candidate counts only when the schedule file has that key, exactly
  ## like hasMasterScheduleEntry + TryLoadSchedule. Deferred: passive-festival
  ## keys (no festival data in the sim layer), the island schedule unless the
  ## caller supplies islandScheduleName, and the random "rain2" pick (ctx
  ## decides it). A married NPC deliberately stops after the marriage keys:
  ## vanilla calls ClearSchedule instead of falling through to the regular
  ## season script.
  let season = seasonName(ctx.season).toLowerAscii
  let day = ctx.dayOfMonth
  let dow = shortDayName(day)
  if ctx.greenRain and ctx.year == 1 and character.hasSchedule("GreenRain"):
    return some("GreenRain")
  if ctx.islandScheduleName.len > 0 and
     character.hasSchedule(ctx.islandScheduleName):
    return some(ctx.islandScheduleName)
  if ctx.married:
    let dateKey = "marriage_" & season & "_" & $day
    if character.hasSchedule(dateKey):
      return some(dateKey)
    let marriageJob =
      case character.name
      of "Penny": dow in ["Tue", "Wed", "Fri"]
      of "Maru", "Harvey": dow in ["Tue", "Thu"]
      else: false
    if marriageJob and character.hasSchedule("marriageJob"):
      return some("marriageJob")
    if not ctx.raining and character.hasSchedule("marriage_" & dow):
      return some("marriage_" & dow)
    return none(string)
  if character.hasSchedule(season & "_" & $day):
    return some(season & "_" & $day)
  # Vanilla's `for (int i = hearts; i > 0; i--) { ...; i--; }` skips every
  # other heart level: 10, 8, 6, ...
  var hearts = ctx.hearts
  while hearts > 0:
    if character.hasSchedule($day & "_" & $hearts):
      return some($day & "_" & $hearts)
    hearts -= 2
  if character.hasSchedule($day):
    return some($day)
  if character.name == "Pam" and "ccVault" in ctx.mailReceived and
     character.hasSchedule("bus"):
    return some("bus")
  if ctx.raining:
    if ctx.preferRain2 and character.hasSchedule("rain2"):
      return some("rain2")
    if character.hasSchedule("rain"):
      return some("rain")
  hearts = ctx.hearts
  while hearts > 0:
    let key = season & "_" & dow & "_" & $hearts
    if character.hasSchedule(key):
      return some(key)
    hearts -= 2
  if character.hasSchedule(season & "_" & dow):
    return some(season & "_" & dow)
  hearts = ctx.hearts
  while hearts > 0:
    let key = dow & "_" & $hearts
    if character.hasSchedule(key):
      return some(key)
    hearts -= 2
  if character.hasSchedule(dow):
    return some(dow)
  if character.hasSchedule(season):
    return some(season)
  if character.hasSchedule("spring_" & dow):
    return some("spring_" & dow)
  if character.hasSchedule("spring"):
    return some("spring")
  none(string)

proc parseScheduleForSeason*(character: CharacterData,
                             season: Season,
                             day: ScheduleDayContext = ScheduleDayContext(),
                             ctx: ScheduleContext = ScheduleContext()): ParsedSchedule =
  ## Resolve today's schedule key with selectScheduleKey (TryLoadSchedule,
  ## NPC.cs:5754-5920) and parse it. `day` carries the date/hearts/mail/weather
  ## inputs of the key search; `ctx` carries the parse-time controls (NOT
  ## friendship table, bed marriage flag, ...). Defaults describe a fresh save
  ## on day 1 with no mail or hearts, which reproduces the old season ->
  ## spring fallback for the common case.
  var dayCtx = day
  dayCtx.season = season
  if dayCtx.dayOfMonth <= 0:
    dayCtx.dayOfMonth = 1
  if dayCtx.year <= 0:
    dayCtx.year = 1
  let keyOpt = character.selectScheduleKey(dayCtx)
  if keyOpt.isNone:
    # Vanilla ClearSchedule: followSchedule = false and no path entries. The
    # runtime still has CharacterData.Home to place the NPC.
    return
  let startKey = keyOpt.get
  let raw = character.scheduleRaw[startKey]
  # A `bed` target with no default/spring script falls back to the NPC's real
  # home (NPC.ReadNpcHomeData), not the coarse HomeRegion.
  let home = character.defaultHome(HomeContext(
    date: GameDate(day: dayCtx.dayOfMonth, season: season, year: dayCtx.year),
    mailReceived: dayCtx.mailReceived,
    targetLocation: dayCtx.targetLocation))
  var parseCtx = ctx
  parseCtx.seasonKey = seasonName(season).toLowerAscii
  parseCtx.characterName = character.name
  parseCtx.mailReceived = dayCtx.mailReceived
  parseCtx.married = dayCtx.married
  parseCtx.defaultMap =
    if home.isSome: home.get.location
    else: character.homeLocation
  parseCtx.defaultX =
    if home.isSome: home.get.tileX
    else: character.defaultTileX
  parseCtx.defaultY =
    if home.isSome: home.get.tileY
    else: character.defaultTileY
  parseScheduleScript(startKey, raw, character.scheduleRaw, parseCtx)
