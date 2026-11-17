## Daily dialogue resolution for the Wave 2 social core.
## Pure simulation module: no render, no platform, no content loading. The
## runtime feeds it a per-NPC Dictionary[string,string] (the shape vanilla
## loads from Characters/Dialogue/<Name> as Dictionary<string,string>, see
## NPC.cs:438-472) plus today's context, and gets back one display line with
## codes stripped and substitutions applied.
##
## Vanilla selection order in loadCurrentDialogue (NPC.cs:3608):
##   1. Special contexts (green rain, festival, birthday, wedding) - deferred.
##   2. Rainy-day override from Characters/Dialogue/rainy:<Name>, gated on
##      Game1.isRaining && random.NextBool() inside valley context, with
##      exclusion guards for Krobus-on-Friday, Penny-with-pamHouseUpgrade and
##      Emily-in-fall-day-15 (NPC.cs:3868-3880). Implemented here via the
##      separate rainyLines table; the two mail-gated guards stay deferred
##      because mailReceived does not exist in the port yet, and the seam is
##      documented at each skip site rather than silently omitted.
##   3. Season-prefixed pass then bare pass through tryToRetrieveDialogue's
##      ladder (NPC.cs:3881-3884, 4012-4075): <dayOfMonth>[_<year>|_*] ->
##      <shortDay><tier>[_<year]> -> <shortDay>, year clamped to 2.
##   4. Movement-triggered seam (checkForNewCurrentDialogue, NPC.cs:3938-3950):
##      coordinate -> location_dayShort -> heart-tier suffixes -> bare location.
##   5. Fallback "$neutral" (Dialogue.cs:11).
##
## Raw-string grammar handled here (Dialogue.cs:12-110 constants):
##   ||           multiple candidate lines; pick one by the weekly index
##                DaysPlayed / 7 % count (Dialogue.cs:589-593), not by RNG
##   $h/$s/$u/$l/$a/$neutral/$e mood/end markers - stripped from display text
##   %@ / @       player name substitution
##   %farm        farm name substitution
##   %time        morning (<1200) / afternoon (1200..1700) / evening (>1700)
##   ${...}$      gender-switch block: male^female split on ^ or ¦
## Anything else ($b/$c/$d/$v/$y/$p/$1/$q/$r/$query/${action}) is left intact
## but not interpreted yet; the renderer shows raw tokens until those systems
## land, which matches how vanilla degrades unknown keys.

import std/[options, strutils, tables]
import ./model
import ./rng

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
    npcName*: string         ## Internal character name ("Lewis", "Pierre").
                             ## Only consulted when rainy = true; empty or
                             ## absent rows fall through to the ladder exactly
                             ## like a null TryGetDialogue return (NPC.cs:3875).
    rainy*: bool             ## Game1.isRaining && random.NextBool() gate from
                             ## loadCurrentDialogue (NPC.cs:3868). The caller
                             ## rolls NextBool with the same day-seeded RNG so
                             ## the override stays deterministic across reloads.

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

proc pickCandidate(candidates: seq[string], daysPlayed: uint32): string =
  ## Vanilla splits multi-line values on "||" inside parseDialogueString and
  ## picks deterministically: array[Game1.stats.DaysPlayed / 7 % array.Length]
  ## (Dialogue.cs:591-593) - a weekly rotation, NOT a random draw. Empty
  ## candidates collapse to "" so the caller can decide whether to fall
  ## through to $neutral.
  if candidates.len == 0:
    return ""
  if candidates.len == 1:
    return candidates[0].strip
  candidates[int(daysPlayed div 7) mod candidates.len].strip

proc resolveLine*(dialogues: Table[string, string], ctx: DialogueContext,
                  dayOfMonth: int,
                  rainyLines: Table[string, string] = initTable[string, string]()
                 ): Option[string] =
  ## Pick today's display line for one NPC. Returns none only when the
  ## dictionary has neither a contextual nor a $neutral entry, letting the
  ## caller fall back to its own greeting notice. rainyLines is the flat
  ## Characters/Dialogue/rainy payload keyed by NPC name; it defaults to empty
  ## so every existing call site (host tests included) keeps compiling without
  ## threading a second table through unchanged code paths.
  # Note: the empty-dictionary guard lives AFTER the rainy override below,
  # because loadCurrentDialogue consults Characters/Dialogue/rainy
  # independently of whether the per-NPC sheet has any usable key (NPC.cs:
  # 3868). A villager with no regular rows still speaks in the rain when
  # rainy:<Name> exists, so short-circuiting on len==0 first would silence
  # them permanently on wet mornings.
  # Day-seeded RNG mirroring Utility.CreateDaySaveRandom(DaysPlayed*77,
  # 2f + defaultPosition.X*77f, defaultPosition.Y*777f) from
  # loadCurrentDialogue (NPC.cs:3616); CreateDaySaveRandom wraps
  # CreateRandom(DaysPlayed, uniqueIDForThisGame/2, seedA, seedB, seedC)
  # (Utility.cs:1161-1164), which createDaySaveRandom reproduces. The float
  # seeds pass through CompatRandom's float64 inputs unchanged.
  var rng = createDaySaveRandom(ctx.daysPlayed, ctx.uniqueIDForThisGame,
                                float64(ctx.daysPlayed) * 77.0,
                                2.0 + float64(ctx.tileX) * 77.0,
                                float64(ctx.tileY) * 777.0)
  # First draw of the stream: the friends-and-family gate NextDouble() < 0.025
  # (NPC.cs:3635-3636). The branch itself needs CharacterData.FriendsAndFamily,
  # which the port does not dump yet, so it can never fire - but vanilla always
  # burns this NextDouble before the rainy roll, and keeping it preserves the
  # draw order (and therefore the rainy roll's outcome) against the PC.
  discard rng.nextDouble()

  # Post-processing shared by every branch that returns early (the rainy
  # override below) or falls out of the ladder at the bottom: gender block
  # first so the chosen half participates in token substitution, then %tokens,
  # then strip mood codes last so $neutral inside a candidate survives
  # selection.
  proc finish(raw: string): string =
    let gendered = applyGenderBlock(raw, ctx.female)
    let substituted = substituteTokens(gendered, ctx.playerName,
                                       ctx.farmName,
                                       timeBucket(ctx.timeOfDay))
    stripCodes(substituted)

  # Each lookup may hold a "||" candidate list chosen by the day-seeded RNG.
  proc tryKey(key: string): Option[string] =
    if not dialogues.hasKey(key):
      return none(string)
    let raw = dialogues[key]
    let parts = raw.split("||")
    let picked = pickCandidate(parts, ctx.daysPlayed)
    if picked.len == 0:
      return none(string)
    some(picked)

  # Rainy-day override (NPC.cs:3868-3880): fires before the season/bare ladder
  # when Game1.isRaining && random.NextBool() inside valley context. Exclusion
  # guards implemented here:
  #   - Krobus on Friday (pure calendar math, NPC.cs:3868 condition)
  # Deferred guards (mailReceived does not exist in the port yet):
  #   - Penny with pamHouseUpgrade mail flag
  #   - Emily in Fall day 15
  # When the override hits, we look up ctx.npcName in rainyLines (the flat
  # Dictionary<string,string> keyed by character name); a missing row falls
  # through to the regular ladder exactly like vanilla's null TryGetDialogue
  # return (NPC.cs:3875).
  if ctx.rainy and rng.nextBool():
    # Krobus-on-Friday exclusion (NPC.cs:3868).
    let fridayExcluded = ctx.npcName == "Krobus" and
                         shortDayName(dayOfMonth) == "Fri"
    # Penny-pamHouseUpgrade and Emily-fall-15 guards deferred: the port has
    # no mailReceived set, so these conditions cannot be evaluated. When that
    # system lands, add them here alongside the krobus check.
    if not fridayExcluded and ctx.npcName.len > 0 and
       rainyLines.hasKey(ctx.npcName):
      let parts = rainyLines[ctx.npcName].split("||")
      let picked = pickCandidate(parts, ctx.daysPlayed)
      if picked.len > 0:
        return some(finish(picked))

  # Empty-dictionary guard, positioned after the rainy override on purpose:
  # with no regular rows AND no rain line there is nothing to say, so callers
  # fall back to their own notice (pre-modal showActionNotice behavior).
  if dialogues.len == 0:
    return none(string)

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

  # Shared post-processing: gender block first so the chosen half participates
  # in token substitution, then %tokens, then strip mood codes last so $neutral
  # inside a candidate survives selection.
  some(finish(found.get))
