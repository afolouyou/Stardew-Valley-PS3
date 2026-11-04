## Daily dialogue resolution for the Wave 2 social core.
## Pure simulation module: no render, no platform, no content loading. The
## runtime feeds it a per-NPC Dictionary[string,string] (the shape vanilla
## loads from Characters/Dialogue/<Name> as Dictionary<string,string>, see
## NPC.cs:438-472) plus today's context, and gets back one display line with
## codes stripped and substitutions applied.
##
## Vanilla selection order in loadCurrentDialogue (NPC.cs:3608):
##   1. Special contexts (green rain, festival, birthday, wedding) - deferred.
##   2. Rainy-day override from Characters/Dialogue/rainy:<Name> - deferred
##      until weather lands (Wave 3); we accept an optional rainyDict but
##      ignore it when nil so the call site stays uniform.
##   3. Location+coordinate key "<Location>_<x>_<y>", then "<Location>_<dayShort>",
##      then heart-tier suffixes (_2/_3...) while hearts >= 2, then plain
##      "<Location>" (NPC.cs:3920-3950).
##   4. Fallback "$neutral" (Dialogue.cs:11).
## The port implements step 3 + 4 today; steps 1-2 are stubs returning none so
## the seam is explicit rather than implicit.
##
## Raw-string grammar handled here (Dialogue.cs:12-110 constants):
##   ||           multiple candidate lines; pick one by day-seeded RNG
##   $h/$s/$u/$l/$a/$neutral/$e mood/end markers - stripped from display text
##   %@ / @       player name substitution
##   %farm        farm name substitution
##   %time        morning (<1200) / afternoon (1200..1700) / evening (>1700)
##   ${...}$      gender-switch block: male^female split on ^ or ¦
## Anything else ($b/$c/$d/$v/$y/$p/$1/$q/$r/$query/${action}) is left intact
## but not interpreted yet; the renderer shows raw tokens until those systems
## land, which matches how vanilla degrades unknown keys.

import std/[options, random, strutils, tables]
import ./model

type
  DialogueContext* = object
    ## Everything the resolver needs to pick and decorate a line. Kept small
    ## and value-typed so callers never reach into GameSave directly.
    playerName*: string
    farmName*: string
    female*: bool
    timeOfDay*: int          ## 600..2600, same units as GameClock.timeOfDay
    locationName*: string    ## "Town", "SeedShop", ...
    tileX*, tileY*: int      ## NPC standing tile at conversation start
    hearts*: int             ## points / 250, clamped 0..10 by caller
    daysPlayed*: uint32      ## seed component matching Utility.CreateDaySaveRandom
    uniqueIDForThisGame*: uint64
    season*: string          ## lowercase key form ("spring"/"summer"/"fall"/
                             ## "winter") matching Utility.getSeasonKey
                             ## (Utility.cs:1676-1686); empty disables the
                             ## season-prefixed pass.
    year*: int               ## Game1.year, clamped to 2 inside tryLadder so a
                             ## year-3 save reuses year-2 lines verbatim.

const
  NeutralKey* = "$neutral"
  MorningThreshold = 1200
  AfternoonThreshold = 1700

proc timeBucket(timeOfDay: int): string =
  ## Mirrors Game1.getTimeOfDayName's three-way split used by %time
  ## substitution (Utility.cs getTimeOfDayName region). Values match the
  ## literal strings vanilla injects into dialogue text.
  if timeOfDay < MorningThreshold: "morning"
  elif timeOfDay < AfternoonThreshold: "afternoon"
  else: "evening"

proc shortDayName(dayOfMonth: int): string =
  ## Utility/Game1.shortDayNameFromDayOfSeason indexes by day % 7 with 0 => Sun
  ## (Game1.cs:10401-10413), so day 28 is Sunday, not Saturday. The previous
  ## (day-1) mod 7 off-by-one shifted every weekday one slot early and made
  ## bare-day keys like Lewis's "Mon" miss on real saves. Table order follows
  ## the switch arms exactly; out-of-range days fall through to "" which never
  ## matches any key, mirroring vanilla's _ => "" arm.
  const names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
  let idx = dayOfMonth mod 7
  if idx < 0 or idx >= names.len:
    return ""
  names[idx]

proc stripCodes(text: string): string =
  ## Remove the mood/end markers that vanilla consumes internally before
  ## rendering (Dialogue.cs:5-17: $h $s $u $l $a $neutral $e). We leave other
  ## $-prefixed commands untouched because the renderer does not interpret
  ## them yet; stripping them would hide data from later waves.
  result = text
  for code in ["$h", "$s", "$u", "$l", "$a", "$neutral", "$e"]:
    result = result.replace(code, "")
  result = result.strip

proc applyGenderBlock(raw: string, female: bool): string =
  ## Dialogue.cs:48-51 marks a gendered block as ${male^female}$. Split on ^
  ## or the alternate separator '¦' (Dialogue.cs:70-72) and return the half
  ## matching the farmer's gender. A malformed block falls through unchanged
  ## so debugging a bad asset dump does not crash the sim.
  let start = raw.find("${")
  if start < 0:
    return raw
  let endIdx = raw.find("}$", start)
  if endIdx < 0:
    return raw
  let inner = raw[start + 2 ..< endIdx]
  var sep = inner.find('^')
  if sep < 0:
    sep = inner.find("\u00A6")  # '¦' U+00A6 as a string literal; Nim forbids \u in char literals
  if sep < 0:
    return raw
  let chosen = if female: inner[sep + 1 ..^ 1] else: inner[0 ..< sep]
  raw[0 ..< start] & chosen & raw[endIdx + 2 ..^ 1]

proc substituteTokens(raw, playerName, farmName, timeBucketStr: string): string =
  ## Apply the subset of %tokens vanilla supports today (@, %farm, %time).
  ## Unknown tokens pass through verbatim so they remain visible during
  ## development instead of silently disappearing.
  result = raw
  result = result.replace("%@", playerName)
  result = result.replace("@", playerName)
  result = result.replace("%farm", farmName)
  result = result.replace("%time", timeBucketStr)

proc pickCandidate(candidates: seq[string], rng: var Rand): string =
  ## Vanilla splits multi-line values on "||" (Dialogue.cs:28) and chooses
  ## one via the day-seeded Random. Empty candidates collapse to "" so the
  ## caller can decide whether to fall through to $neutral.
  if candidates.len == 0:
    return ""
  if candidates.len == 1:
    return candidates[0].strip
  candidates[rng.rand(candidates.len - 1)].strip

proc resolveLine*(dialogues: Table[string, string], ctx: DialogueContext,
                  dayOfMonth: int): Option[string] =
  ## Pick today's display line for one NPC. Returns none only when the
  ## dictionary has neither a contextual nor a $neutral entry, letting the
  ## caller fall back to its own greeting notice.
  if dialogues.len == 0:
    return none(string)
  # Day-seeded RNG mirroring Utility.CreateDaySaveRandom(DaysPlayed*77,
  # 2f + defaultPosition.X*77f, defaultPosition.Y*777f) from
  # loadCurrentDialogue (NPC.cs:3613). The port approximates the float seeds
  # with integer mixes because CompatRandom takes int32; determinism across
  # reloads still holds given identical inputs.
  var rng = initRand(
    int(ctx.daysPlayed * 77'u32) xor
    (ctx.tileX * 77) xor
    (ctx.tileY * 777) xor
    int(ctx.uniqueIDForThisGame and 0xFFFF_FFFF'u64))

  # Each lookup may hold a "||" candidate list chosen by the day-seeded RNG.
  proc tryKey(key: string): Option[string] =
    if not dialogues.hasKey(key):
      return none(string)
    let raw = dialogues[key]
    let parts = raw.split("||")
    let picked = pickCandidate(parts, rng)
    if picked.len == 0:
      return none(string)
    some(picked)

  # Vanilla's daily greeting runs tryToRetrieveDialogue twice from
  # loadCurrentDialogue (NPC.cs:3881-3884): once with preface =
  # Game1.currentSeason + "_", then again with preface = "". Inside each pass
  # the ladder climbs in strict order (NPC.cs:4038-4075), year clamped to 2
  # so a year-3 save reuses year-2 lines verbatim:
  #   <pre><dayOfMonth>          only when year == 1
  #   <pre><dayOfMonth>_<year>
  #   <pre><dayOfMonth>_*
  #   for tier in 10,8,6,4,2 descending while hearts >= tier:
  #     <pre><shortDay><tier>_<year> ?? <pre><shortDay><tier>
  #   <pre><shortDay>, promoted to <pre><shortDay>_<year> when present
  # Real Characters/Dialogue/<Name> payloads key off these forms (Lewis carries
  # Mon/Tue/Tue2/fall_Mon/Town_57_40); $neutral exists in zero dumped NPCs.
  proc tryLadder(preface: string): Option[string] =
    let yr = min(max(ctx.year, 1), 2)
    if yr == 1:
      let d = tryKey(preface & $dayOfMonth)
      if d.isSome:
        return d
    let dy = tryKey(preface & $dayOfMonth & "_" & $yr)
    if dy.isSome:
      return dy
    let dstar = tryKey(preface & $dayOfMonth & "_*")
    if dstar.isSome:
      return dstar
    let short = shortDayName(dayOfMonth)
    if short.len > 0:
      var tier = 10
      while tier >= 2:
        if ctx.hearts >= tier:
          # Vanilla pairs these two lookups with ?? inside one expression
          # (NPC.cs:4061); expand to explicit unwrapping because Nim has no
          # null-coalescing operator.
          let tYear = tryKey(preface & short & $tier & "_" & $yr)
          if tYear.isSome:
            return tYear
          let tPlain = tryKey(preface & short & $tier)
          if tPlain.isSome:
            return tPlain
        dec tier, 2
      let base = tryKey(preface & short)
      if base.isSome:
        let promoted = tryKey(preface & short & "_" & $yr)
        return if promoted.isSome: promoted else: base
    none(string)

  var found = if ctx.season.len > 0: tryLadder(ctx.season & "_") else: none(string)
  if found.isNone:
    found = tryLadder("")
  # Movement-triggered seam (checkForNewCurrentDialogue, NPC.cs:3938-3950):
  # coordinate -> location_dayShort -> heart-tier suffixes -> bare location.
  # Deferred contexts never reach here on real dumps, but hand-authored
  # placeholders and future event overlays still route through it.
  if found.isNone:
    found = tryKey(ctx.locationName & "_" & $ctx.tileX & "_" & $ctx.tileY)
  if found.isNone:
    found = tryKey(ctx.locationName & "_" & shortDayName(dayOfMonth))
  if found.isNone:
    var tier = 2
    while found.isNone and ctx.hearts >= tier:
      found = tryKey(ctx.locationName & "_" & $tier)
      inc tier
  if found.isNone:
    found = tryKey(ctx.locationName)
  if found.isNone:
    found = tryKey(NeutralKey)
  if found.isNone:
    return none(string)

  # Post-processing pipeline shared by every branch: gender block first (so
  # the chosen half participates in token substitution), then %tokens, then
  # strip mood codes last so $neutral inside a candidate survives selection.
  let gendered = applyGenderBlock(found.get, ctx.female)
  let substituted = substituteTokens(gendered, ctx.playerName,
                                     ctx.farmName, timeBucket(ctx.timeOfDay))
  some(stripCodes(substituted))
