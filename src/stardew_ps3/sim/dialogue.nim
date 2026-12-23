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
##      separate rainyLines table plus DialogueContext.mailReceived.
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
##   %time        Game1.getTimeOfDayString (12-hour clock, e.g. "6:00 am",
##                Dialogue.cs:1048), same formatter as the HUD clock
##   ${...}$      gender-switch block: male^female split on ^ or ¦
##   $b           dialogue-continuation marker (Dialogue.cs:34-37); '#', not
##                '$b', is the page separator, so $b is removed from display
##   $0..$12      portrait-index mood codes, removed like $h/$s (Dialogue.cs:
##                1510-1562)
## Other commands ($c/$d/$v/$y/$p/$1/$q/$r/$query/${action}) still need their
## engines and stay in the text until those systems land; splitPages omits
## pages that begin with one so raw command text never reaches the box.

import std/[options, sets, strutils, tables]
import ./marriage
import ./model
import ./rng

type
  DialogueRandom* = ref object
    ## Shared random stream for the %adj/%noun/%place/%name tokens. Vanilla
    ## draws them from Game1.random, which is one long-lived generator; a ref
    ## keeps that state shared across the pages decorated in one conversation
    ## even though DialogueContext is passed by value.
    rng*: CompatRandom

  GiftTasteReveal* = object
    ## One %revealtaste token parsed out of a line (Utility.ParseGiftReveals,
    ## Utility.cs:1583-1640): the NPC whose taste is revealed and the item id.
    npc*: string
    itemId*: string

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
    mailReceived*: HashSet[string]
                             ## Game1.MasterPlayer.mailReceived, read by the
                             ## rainy-day exclusion guards (NPC.cs:3868):
                             ## Penny is skipped once pamHouseUpgrade arrived.
    rainy*: bool             ## Game1.isRaining && random.NextBool() gate from
                             ## loadCurrentDialogue (NPC.cs:3868). The caller
                             ## rolls NextBool with the same day-seeded RNG so
                             ## the override stays deterministic across reloads.
    ## --- %token inputs from ReplacePlayerEnteredStrings (Dialogue.cs:1137-
    ## 1166) and checkForSpecialCharacters (Dialogue.cs:1097-1135). Empty
    ## strings leave the token in place instead of inventing content: the
    ## corresponding subsystem (marriage, children, pets) is not in the port.
    favoriteThing*: string   ## %favorite, Farmer.favoriteThing.
    spouseName*: string      ## %spouse, Farmer.spouse display name.
    kid1*, kid2*: string     ## %kid1/%kid2, child display names.
    petName*: string         ## %pet, Farmer.getPetDisplayName().
    samBandName*: string     ## %band, Game1.samBandName (save root).
    elliottBookName*: string ## %book, Game1.elliottBookName (save root).
    random*: Option[DialogueRandom]
      ## Shared stream for %adj/%noun/%place/%name. None leaves those tokens
      ## verbatim (they are random in vanilla and must never be invented).

const
  NeutralKey* = "$neutral"
  ## grantConversationFriendship (NPC.cs:2923) awards 20 points on the first
  ## conversation of the day; changeFriendship clamps the total to
  ## (maxHearts + 1) * 250 - 1 (Farmer.cs:5583). The ordinary-villager value
  ## stays exported for older callers; per-character ceilings come from
  ## marriage.maxFriendshipPoints (Utility.cs:2399-2422).
  FirstTalkPoints* = 20
  ## The Statue of Blessings' fourth blessing doubles the first-talk grant
  ## (NPC.cs:2933-2936: hasBuff("statue_of_blessings_4") -> amount = 60).
  BlessedTalkPoints* = 60
  MaxFriendshipPoints* = VillagerFriendshipCap

proc formatTimeOfDay*(timeOfDay: int): string =
  ## Game1.getTimeOfDayString (Game1.cs:15924-15980), English branch:
  ## 12-hour clock, minutes zero-padded only when time % 100 == 0 is false,
  ## and "am" before 12:00 or after 24:00, "pm" otherwise. The port has no
  ## localized am/pm strings (DayTimeMoneyBox.cs.10370/10371), so English is
  ## the only language and the literals are inlined.
  let hour24 = timeOfDay div 100
  var hour12 = hour24 mod 12
  if hour12 == 0:
    hour12 = 12
  let minutes = timeOfDay mod 100
  let suffix = if timeOfDay < 1200 or timeOfDay >= 2400: "am" else: "pm"
  $hour12 & ":" & (if minutes < 10: "0" & $minutes else: $minutes) & " " & suffix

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

proc stripDisplayCodes*(text: string): string =
  ## Remove the control codes vanilla consumes before rendering: the mood/end
  ## markers (Dialogue.cs:5-28: $h $s $u $l $a $neutral $e), the numeric
  ## portrait indices ($0..$12, Dialogue.cs:1555-1562), the continuation marker
  ## $b (Dialogue.cs:34-37) and the %noturn display directive
  ## (Dialogue.cs:1497-1502). The page separator '#' stays intact for
  ## splitPages; '$b' never splits a page by itself, it only flags the last
  ## page as continued on the next screen. Other $-commands remain deferred.
  result = text
  for code in ["$neutral", "$h", "$s", "$u", "$l", "$a", "$e", "$b",
               "%noturn"]:
    result = result.replace(code, "")
  # Drop any remaining '$' + digits run (portrait index).
  var cleaned = ""
  var i = 0
  while i < result.len:
    if result[i] == '$' and i + 1 < result.len and result[i + 1] in {'0'..'9'}:
      inc i
      while i < result.len and result[i] in {'0'..'9'}:
        inc i
    else:
      cleaned.add result[i]
      inc i
  result = cleaned.strip

proc applyGenderBlocks(raw: string, female: bool): string =
  ## Dialogue.applyGenderSwitchBlocks (Dialogue.cs:1199-1226) walks EVERY
  ## ${male^female}$ block, not just the first, restarting after the chosen
  ## text so a replacement can never be re-scanned. Split on '¦' when present
  ## (alternate token), otherwise on '^'. A malformed block ends the pass with
  ## the text unchanged so a bad asset dump does not crash the sim.
  result = raw
  var startIndex = 0
  while true:
    let start = result.find("${", startIndex)
    if start < 0:
      return
    let endIdx = result.find("}$", start)
    if endIdx < 0:
      return
    let inner = result[start + 2 ..< endIdx]
    var sep = inner.find("\u00A6")  # '¦' as a string literal; Nim forbids \u in char literals
    if sep < 0:
      sep = inner.find('^')
    if sep < 0:
      startIndex = endIdx + 2
      continue
    let chosen = if female: inner[sep + 1 ..^ 1] else: inner[0 ..< sep]
    result = result[0 ..< start] & chosen & result[endIdx + 2 ..^ 1]
    startIndex = start + chosen.len

proc applyBareGenderToken(raw: string, female: bool): string =
  ## The residual bare '¦' split of applyGenderSwitch(..., altTokenOnly:
  ## true) (Dialogue.cs:1174-1182): dialogue calls it with altTokenOnly, so a
  ## bare '^' is left alone but a bare '¦' still selects male/female text.
  let sep = raw.find("\u00A6")
  if sep < 0:
    return raw
  if female: raw[sep + 1 .. ^1] else: raw[0 ..< sep]

# --- random word tables (Dialogue.cs:141-184, English branch) ---------------
#
# Dialogue.loadRandomDialogueTables replaces these arrays with localized
# Strings entries at runtime; the port has only the English dump, so the
# English literals are reproduced here. %adj/%noun/%place/%name are drawn from
# Game1.random, never from the day-seeded dialogue stream.

const
  RandomAdjectives* = ["Purple", "Gooey", "Chalky", "Green", "Plush", "Chunky",
                       "Gigantic", "Greasy", "Gloomy", "Practical", "Lanky",
                       "Dopey", "Crusty", "Fantastic", "Rubbery", "Silly",
                       "Courageous", "Reasonable", "Lonely", "Bitter"]
  RandomNouns* = ["Dragon", "Buffet", "Biscuit", "Robot", "Planet", "Pepper",
                  "Tomb", "Hyena", "Lip", "Quail", "Cheese", "Disaster",
                  "Raincoat", "Shoe", "Castle", "Elf", "Pump", "Chip", "Wig",
                  "Mermaid", "Drumstick", "Puppet", "Submarine"]
  RandomPlaces* = ["Castle Village", "Basket Town", "Pine Mesa City",
                   "Point Drake", "Minister Valley", "Grampleton",
                   "Zuzu City", "a small island off the coast", "Fort Josa",
                   "Chestervale", "Fern Islands", "Tanker Grove"]

proc replaceBadRandomName*(name: string): string

proc randomName*(rng: var CompatRandom): string =
  ## Dialogue.randomName, English branch (Dialogue.cs:1414-1460): a syllable
  ## assembly followed by the "bad name" filter. Only the English tables are
  ## ported (the port ships English); the exact draw order matches vanilla so a
  ## given .NET seed produces the same name.
  const onsets = ["B", "Br", "J", "F", "S", "M", "C", "Ch", "L", "P", "K", "W",
                  "G", "Z", "Tr", "T", "Gr", "Fr", "Pr", "N", "Sn", "R", "Sh",
                  "St"]
  const middles = ["ll", "tch", "l", "m", "n", "p", "r", "s", "t", "c", "rt",
                   "ts"]
  const vowels = ["a", "e", "i", "o", "u"]
  const endings = ["ie", "o", "a", "ers", "ley"]
  const vowelEndsA = ["nie", "bell", "bo", "boo", "bella", "s"]
  const vowelEndsE = ["ll", "llo", "", "o"]
  const vowelEndsI = ["ck", "e", "bo", "ba", "lo", "la", "to", "ta", "no", "na",
                     "ni", "a", "o", "zor", "que", "ca", "co", "mi"]
  const vowelEndsO = ["nie", "ze", "dy", "da", "o", "ver", "la", "lo", "s",
                     "ny", "mo", "ra"]
  const vowelEndsU = ["rt", "mo", "", "s"]
  const finalEndsA = ["nny", "sper", "trina", "bo", "-bell", "boo", "lbert",
                      "sko", "sh", "ck", "ishe", "rk"]
  const finalEndsE = ["lla", "llo", "rnard", "cardo", "ffe", "ppo", "ppa",
                      "tch", "x"]
  const finalEndsI = ["llard", "lly", "lbo", "cky", "card", "ne", "nnie",
                      "lbert", "nono", "nano", "nana", "ana", "nsy", "msy",
                      "skers", "rdo", "rda", "sh"]
  const finalEndsO = ["nie", "zzy", "do", "na", "la", "la", "ver", "ng", "ngus",
                      "ny", "-mo", "llo", "ze", "ra", "ma", "cco", "z"]
  const finalEndsU = ["ssie", "bbie", "ffy", "bba", "rt", "s", "mby", "mbo",
                      "mbus", "ngus", "cky"]
  proc vowelEnds(c: char): seq[string] =
    case c
    of 'a': @vowelEndsA
    of 'e': @vowelEndsE
    of 'i': @vowelEndsI
    of 'o': @vowelEndsO
    of 'u': @vowelEndsU
    else: @[]
  proc finalEnds(c: char): seq[string] =
    case c
    of 'a': @finalEndsA
    of 'e': @finalEndsE
    of 'i': @finalEndsI
    of 'o': @finalEndsO
    of 'u': @finalEndsU
    else: @[]
  var target = int(rng.nextInt(3'i32, 6'i32))
  var text = onsets[int(rng.nextInt(int32(onsets.len - 1)))]
  var n = 1
  while n < target - 1:
    text.add(if n mod 2 != 0: rng.choose(vowels) else: rng.choose(middles))
    if text.len >= target:
      break
    inc n
  let last = $text[^1]
  if rng.nextBool() and last notin vowels:
    text.add rng.choose(endings)
  elif last in vowels:
    if rng.nextDouble() < 0.8:
      let ends = if text.len > 3: finalEnds(last[0]) else: vowelEnds(last[0])
      if ends.len > 0:
        text.add rng.choose(ends)
  else:
    text.add rng.choose(vowels)
  # Two vowels separated by one consonant get an orthographic fix-up.
  var j = text.len - 1
  while j > 2:
    if $text[j] in vowels and $text[j - 2] in vowels:
      case text[j - 1]
      of 'c': text = text[0 ..< j] & "k" & text[j .. ^1]; dec j
      of 'r': text = text[0 ..< j - 1] & "k" & text[j .. ^1]; dec j
      of 'l': text = text[0 ..< j - 1] & "n" & text[j .. ^1]; dec j
      else: discard
    dec j
  if text.len <= 3 and rng.nextDouble() < 0.1:
    text = if rng.nextBool(): text & text else: text & "-" & text
  if text.len <= 2 and text[^1] == 'e':
    text.add rng.choose(['m', 'p', 'b'])
  replaceBadRandomName(text)

proc replaceBadRandomName*(name: string): string =
  ## Dialogue.ReplaceBadRandomName (Dialogue.cs:1462-1516). The English
  ## substring denylist returns one of two fixed replacements; the exact-match
  ## switch maps the named cases. The random replacement in vanilla draws from
  ## Game1.random, but the port has no rng parameter here, so the first fixed
  ## option ("Bobo") is returned deterministically.
  let text = name.toLowerAscii
  for bad in ["bitch", "cock", "cum", "fuck", "goock", "gook", "kike", "nigg",
              "pusie", "puss", "puta", "rape", "sex", "shart", "shit", "taboo",
              "trann", "willy"]:
    if text.contains(bad):
      return "Bobo"
  case text
  of "boner", "boners": "Boneo"
  of "bussie": "Busu"
  of "cucka", "cucke", "cucko", "cucky", "cuckas", "cuckie", "cuckos",
     "cuckers": "Cubbie"
  of "grope", "gropers": "Gropello"
  of "natsi": "Natsia"
  of "packi", "packie": "Packina"
  of "penos", "penus": "Penono"
  of "rapie": "Rapimi"
  of "trapi", "trani", "tranie", "trapie", "trananie": "Tranello"
  else: name

proc parseGiftReveals*(text: string): tuple[text: string, reveals: seq[GiftTasteReveal]] =
  ## Utility.ParseGiftReveals (Utility.cs:1583-1640), English-only. Handles the
  ## explicit `%revealtaste:NPC:itemId` form and the compact
  ## `%revealtasteNPC123` form, removing the token from the displayed text and
  ## reporting each reveal. Vanilla applies them through
  ## Farmer.revealGiftTaste; the port has no revealed-taste set in the save
  ## model yet, so the caller receives the pairs and decides.
  result.text = text
  result.reveals = @[]
  var str = text
  while true:
    let num = str.find("%revealtaste")
    if num < 0:
      break
    let num2 = num + "%revealtaste".len
    var endIdx = num2 - 1
    var i = num2
    while i < str.len:
      let c = str[i]
      if c.isSpaceAscii or c in {'#', '%', '$', '{', '^', '*'}:
        break
      endIdx = i
      inc i
    let token = str[num .. endIdx]
    let parts = token.split(':')
    if parts.len == 3 and parts[0] == "%revealtaste":
      result.reveals.add GiftTasteReveal(npc: parts[1].strip,
                                        itemId: parts[2].strip)
      str = str[0 ..< num] & str[num + token.len .. ^1]
      continue
    # Compact form: %revealtaste<NPC name><digits item id>.
    var j = num + 1
    if j >= str.len:
      j = str.len - 1
    while j < str.len and str[j] notin {'0'..'9'}:
      inc j
    let npc = str[num2 ..< j]
    let itemStart = j
    while j < str.len and str[j] in {'0'..'9'}:
      inc j
    let itemId = str[itemStart ..< j]
    str = str[0 ..< num] & str[j .. ^1]
    if npc.len > 0 or itemId.len > 0:
      result.reveals.add GiftTasteReveal(npc: npc.strip, itemId: itemId)
  result.text = str

proc takeEmotion*(text: string): tuple[text: string, emotion: string] =
  ## Dialogue.checkEmotions (Dialogue.cs:1509-1562): the mood markers win in
  ## the fixed order $h, $s, $u, $l, $a; otherwise the first '$' followed by
  ## digits is the portrait index. Returns the line with that one code removed.
  result = (text: text, emotion: "")
  if text.find('$') < 0:
    return
  for code in ["$h", "$s", "$u", "$l", "$a"]:
    if text.contains(code):
      result.emotion = code
      result.text = text.replace(code, "")
      return
  let num = text.find('$')
  var digits = 0
  var i = num + 1
  while i < text.len and text[i] in {'0'..'9'}:
    inc digits
    inc i
  if digits > 0:
    result.emotion = text[num ..< num + digits + 1]
    result.text = text.replace(result.emotion, "")

proc portraitIndex*(emotion: string): int =
  ## Dialogue.getPortraitIndex (Dialogue.cs:554-583): the named moods map to
  ## fixed portrait indices and "$<n>" parses as n. Unknown values fall back to
  ## the neutral portrait.
  case emotion
  of "$neutral": 0
  of "$h": 1
  of "$s": 2
  of "$u": 3
  of "$l": 4
  of "$a": 5
  else:
    if emotion.len > 1 and emotion[0] == '$':
      try: parseInt(emotion[1 .. ^1])
      except ValueError: 0
    else:
      0

proc portraitCell*(index, texW, texH: int): tuple[x, y: int] =
  ## Source cell of one 64x64 portrait in a Portraits sheet. Game1.
  ## getSourceRectForStandardTileSheet lays a sheet out row-major with
  ## `texture.Width / 64` columns (Game1.cs:15897-15905), and DialogueBox
  ## falls back to cell (0,0) when the index is outside the texture
  ## (DialogueBox.cs:697-701). texH is only consulted for that bounds check.
  result = (x: 0, y: 0)
  if texW < 64 or texH < 64:
    return
  let columns = texW div 64
  let rows = texH div 64
  if columns <= 0 or rows <= 0 or index < 0 or index >= columns * rows:
    return
  result = (x: (index mod columns) * 64, y: (index div columns) * 64)

proc portraitCandidates*(internalName: string; islandAttire = false;
                         overrideSuffix = ""): seq[string] =
  ## Portraits sheet stems to try for one speaker, best match first.
  ## NPC.ChooseAppearance loads "Portraits/" + getTextureName()
  ## (NPC.cs:1013-1040): when wearing island attire it first tries the
  ## `_Beach` sheet and falls back to the plain one. A `_Winter` (or any other)
  ## suffix is not seasonal: it comes from the event command
  ## `changePortrait <actor> <suffix>`, which sets portraitOverridden and loads
  ## that exact sheet (Event.cs:2666-2689), so an explicit override wins and
  ## has no fallback in vanilla. The caller passes the suffix only when the
  ## event VM actually requested it.
  if internalName.len == 0:
    return @[]
  if overrideSuffix.len > 0:
    return @[internalName & "_" & overrideSuffix]
  if islandAttire:
    return @[internalName & "_Beach", internalName]
  @[internalName]

proc portraitEmotion*(emotion: string; islandAttire, divorced: bool): string =
  ## Dialogue.prepareDialogueForDisplay (Dialogue.cs:916-922): a divorced NPC
  ## seen in island attire replaces the upset portrait ($u) with neutral.
  if islandAttire and divorced and emotion == "$u":
    "$neutral"
  else:
    emotion

proc convertToDwarvish*(str: string): string =
  ## Dialogue.convertToDwarvish, English branch (Dialogue.cs:1662-1795). The
  ## Chinese branch (:1667-1695) is not ported: the port ships English only.
  ## Every mapped character is replaced, unknown letters/digits shift by +2,
  ## punctuation and whitespace are kept, and the final "nhu" -> "doo" fix-up
  ## is applied to the whole result.
  result = ""
  for c in str:
    case c
    of 'a': result.add 'o'
    of 'e': result.add 'u'
    of 'i': result.add "e"
    of 'o': result.add 'a'
    of 'u': result.add "i"
    of 'y': result.add "ol"
    of 'z': result.add 'b'
    of 'A': result.add 'O'
    of 'E': result.add 'U'
    of 'I': result.add "E"
    of 'O': result.add 'A'
    of 'U': result.add "I"
    of 'Y': result.add "Ol"
    of 'Z': result.add 'B'
    of '1': result.add 'M'
    of '5': result.add 'X'
    of '9': result.add 'V'
    of '0': result.add 'Q'
    of 'g': result.add 'l'
    of 'c': result.add 't'
    of 't': result.add 'n'
    of 'd': result.add 'p'
    of ' ', '!', '"', '\'', ',', '.', '?', 'h', 'm', 's':
      result.add c
    of '\n', 'n', 'p':
      discard
    else:
      if c.isAlphaNumeric:
        result.add char(int(c) + 2)
  result = result.replace("nhu", "doo")

proc substituteTokens(raw: string, ctx: DialogueContext): string =
  ## ReplacePlayerEnteredStrings + the deterministic half of
  ## checkForSpecialCharacters (Dialogue.cs:1097-1166). Tokens whose
  ## subsystem is absent stay verbatim rather than rendering invented text;
  ## the random name/word tables (%adj/%noun/%place/%name) are deferred
  ## because they draw from Game1.random, not the day-seeded stream.
  result = raw
  result = result.replace("@", ctx.playerName)
  result = result.replace("%firstnameletter",
                          ctx.playerName[0 ..< max(0, ctx.playerName.len div 2)])
  if ctx.spouseName.len > 0:
    result = result.replace("%spouse", ctx.spouseName)
  result = result.replace("%farm", ctx.farmName)
  result = result.replace("%favorite", ctx.favoriteThing)
  if ctx.kid1.len > 0:
    result = result.replace("%kid1", ctx.kid1)
  if ctx.kid2.len > 0:
    result = result.replace("%kid2", ctx.kid2)
  if ctx.petName.len > 0:
    result = result.replace("%pet", ctx.petName)
  if ctx.samBandName.len > 0:
    result = result.replace("%band", ctx.samBandName)
  if ctx.elliottBookName.len > 0:
    result = result.replace("%book", ctx.elliottBookName)
  result = result.replace("%year", $ctx.year)
  if ctx.season.len > 0:
    let seasonDisplay =
      if ctx.season.len > 1: ctx.season[0].toUpperAscii & ctx.season[1 .. ^1]
      else: $ctx.season[0].toUpperAscii
    result = result.replace("%season", seasonDisplay)
  # checkForSpecialCharacters (Dialogue.cs:1141-1149) draws these from
  # Game1.random. Without a random stream the tokens stay verbatim rather than
  # inventing words; with one, the shared ref advances across pages.
  if ctx.random.isSome:
    let stream = ctx.random.get
    if result.contains("%adj"):
      result = result.replace("%adj", stream.rng.choose(RandomAdjectives).toLowerAscii)
    if result.contains("%noun"):
      result = result.replace("%noun", stream.rng.choose(RandomNouns).toLowerAscii)
    if result.contains("%place"):
      result = result.replace("%place", stream.rng.choose(RandomPlaces))
    if result.contains("%name"):
      result = result.replace("%name", randomName(stream.rng))
  result = result.replace("%time", formatTimeOfDay(ctx.timeOfDay))
  # %fork is an event flag, not text (Dialogue.cs:1127-1134).
  result = result.replace("%fork", "")
  # %revealtaste is consumed by Utility.ParseGiftReveals before display
  # (Utility.cs:1583); the host collects the reveal pairs separately.
  let parsed = parseGiftReveals(result)
  result = parsed.text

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

proc decorateLine*(raw: string, ctx: DialogueContext): string =
  ## Turn one raw dialogue page/line into display text: choose the gendered
  ## half first so the chosen words participate in token substitution
  ## (Dialogue.cs:1197-1210), then expand %/@ tokens, then strip the control
  ## codes last so $neutral inside a candidate survives selection. Shared by
  ## the daily resolver and the festival rows so both render alike.
  let gendered = applyBareGenderToken(applyGenderBlocks(raw, ctx.female),
                                     ctx.female)
  let substituted = substituteTokens(gendered, ctx)
  stripDisplayCodes(substituted)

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

  # %adj/%noun/%place/%name need a random stream. Prefer the shared one the
  # caller supplied (Game1.random's stand-in across a conversation); otherwise
  # borrow this resolver's day-seeded stream so a daily line is still
  # deterministic across reloads.
  var localCtx = ctx
  if localCtx.random.isNone:
    localCtx.random = some(DialogueRandom(rng: rng))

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
  # when Game1.isRaining && random.NextBool() inside valley context, with the
  # vanilla exclusion guards:
  #   - Krobus on Friday
  #   - Penny once pamHouseUpgrade mail arrived
  #   - Emily in Fall on day 15
  # The NextBool draw happens BEFORE the guards in vanilla, so it is consumed
  # even when a guard excludes the NPC (keeping later draws aligned).
  # When the override hits, we look up ctx.npcName in rainyLines (the flat
  # Dictionary<string,string> keyed by character name); a missing row falls
  # through to the regular ladder exactly like vanilla's null TryGetDialogue
  # return (NPC.cs:3875).
  if ctx.rainy and rng.nextBool():
    let fridayExcluded = ctx.npcName == "Krobus" and
                         shortDayName(dayOfMonth) == "Fri"
    let pennyExcluded = ctx.npcName == "Penny" and
                        "pamHouseUpgrade" in ctx.mailReceived
    let emilyExcluded = ctx.npcName == "Emily" and
                        ctx.season == "fall" and dayOfMonth == 15
    if not fridayExcluded and not pennyExcluded and not emilyExcluded and
       ctx.npcName.len > 0 and rainyLines.hasKey(ctx.npcName):
      let parts = rainyLines[ctx.npcName].split("||")
      let picked = pickCandidate(parts, ctx.daysPlayed)
      if picked.len > 0:
        return some(decorateLine(picked, localCtx))

  # Empty-dictionary guard, positioned after the rainy override on purpose:
  # with no regular rows AND no rain line there is nothing to say, so callers
  # fall back to their own notice (pre-modal showActionNotice behavior).
  if dialogues.len == 0:
    return none(string)

  # Active dialogue events for a married player (Game1.cs:7961-7979): the
  # spouse's sheet is consulted with "married_<spouse>" first, then the generic
  # "married"/"married_twice" rows. tryKey returns none for absent rows, so an
  # unmarried context (spouseName == "") and ordinary villagers are unchanged.
  if ctx.spouseName.len > 0:
    for key in marriedDialogueKeys(ctx.spouseName):
      let marriedLine = tryKey(key)
      if marriedLine.isSome:
        return some(decorateLine(marriedLine.get, localCtx))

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
    # NPC.cs:3939-3947 descends 10, 8, 6, 4, 2 (the same even tiers as the
    # day ladder), it does not climb. A location_<tier> row therefore only
    # answers at or above its heart threshold.
    var tier = 10
    while found.isNone and tier >= 2:
      if ctx.hearts >= tier:
        found = tryKey(ctx.locationName & "_" & $tier)
      dec tier, 2
  if found.isNone:
    found = tryKey(ctx.locationName)
  if found.isNone:
    found = tryKey(NeutralKey)
  if found.isNone:
    return none(string)

  # Shared post-processing: gender block first so the chosen half participates
  # in token substitution, then %tokens, then strip mood codes last so $neutral
  # inside a candidate survives selection.
  some(decorateLine(found.get, localCtx))

proc splitPages*(text: string): seq[string] =
  ## Split a resolved display line on '#' into the pages the DialogueBox shows
  ## one at a time (Dialogue.parseDialogueString, Dialogue.cs:597 Split('#')). A
  ## page of fewer than two characters is dropped (Dialogue.cs:601-603), which
  ## also discards the empty segment "#$b#" leaves between its separators once
  ## stripDisplayCodes has removed the continuation marker. Pages that begin
  ## with '$' are command pages ($c/$d/$k/$p/$q/$r/$query/$y), never text;
  ## vanilla executes their side effects instead of displaying them. Their
  ## engines are deferred here, so the command page is omitted rather than
  ## leaked as raw text; following text pages still render.
  result = @[]
  for page in text.split('#'):
    let trimmed = page.strip
    if trimmed.len >= 2 and trimmed[0] != '$':
      result.add trimmed

proc conversationFriendship*(current: FriendshipState, datable = false,
                             spouse = false,
                             bookFriendship = false,
                             blessed = false,
                             divorced = false): FriendshipState =
  ## grantConversationFriendship (NPC.cs:2923-2937): award FirstTalkPoints and
  ## set TalkedToToday on the first conversation of the day. The Statue of
  ## Blessings' fourth blessing raises the grant to 60 (:2933-2936), and a
  ## divorced NPC still marks the talk but receives no points (:2930). The
  ## grant goes through Farmer.changeFriendship (Farmer.cs:5565-5595), so the
  ## Book_Friendship and spouse multipliers apply and the total clamps to
  ## Utility.GetMaximumHeartsForCharacter (Utility.cs:2399-2422). A later
  ## conversation the same day returns the state unchanged.
  if current.talkedToToday:
    return current
  result = current
  if not divorced:
    # A Married entry is the spouse even when the caller does not pass the flag.
    discard applyFriendshipChange(result,
                                  if blessed: BlessedTalkPoints
                                  else: FirstTalkPoints,
                                  datable,
                                  spouse or isMarried(current.status),
                                  bookFriendship)
  result.talkedToToday = true

# --- dialogue command interpreter -------------------------------------------
#
# Dialogue.parseDialogueString (Dialogue.cs:609-913) is a small interpreter
# over the '#'-separated page array: some commands splice other pages in,
# some branch on world state, some collect responses. splitPages above stays
# as the display-only filter for callers that cannot ask the player anything;
# interpretDialogue is the stateful version for the DialogueBox flow.

type
  DialogueResponse* = object
    ## One selectable answer. $r supplies key/hotkey/text and the next page;
    ## $y supplies "quickResponseN", hotkey -1, the shown text and the reply
    ## line as nextPage (Dialogue.cs:694-721, :1024-1053).
    key*: string
    hotkey*: int
    text*: string
    nextPage*: string
    friendship*: int
      ## $r's second argument, handed to Farmer.changeFriendship when chosen
      ## (Dialogue.cs:1620).

  QueryFn* = proc(condition: string): bool {.closure.}
    ## GameStateQuery.CheckConditions stand-in for $query. The host wires the
    ## real subset (sim/shop) plus its own relationship clauses; sim stays
    ## free of content tables.

  DialogueCommandContext* = object
    ## World state the command interpreter may read.
    answers*: HashSet[string]  ## Farmer.DialogueQuestionsAnswered ($q/$p).
    mailReceived*: HashSet[string] ## Farmer.mailReceived ($1).
    jojaMartAccessible*: bool  ## $d joja (Game1.isLocationAccessible).
    communityCenterAccessible*: bool ## $d cc/communitycenter.
    hasCcVaultMail*: bool      ## $d bus (mailReceived contains ccVault).
    year*: int                 ## $d kent (Game1.year >= 2).
    daysPlayed*: uint32        ## seed for the "||" candidate rotation.
    query*: QueryFn            ## $query evaluator; nil means "unknown = false".

  DialogueScript* = object
    pages*: seq[string]        ## Text pages, still carrying commands' raw text
                               ## decoration (callers run decorateLine).
    responses*: seq[DialogueResponse]
    quickResponses*: seq[string] ## $y reply lines, parallel to responses.
    interactive*: bool        ## $q/$r/$y set isLastDialogueInteractive.
    timedTopics*: seq[tuple[topic: string, days: int]] ## $t side effects.
    eventId*: string          ## $v target; "" when none. The event engine is
                               ## not in the port, so the script stops there.
    eventCheckPreconditions*: bool ## $v's third argument (default true).
    eventCheckSeen*: bool     ## $v's fourth argument (default true).
    actions*: seq[string]     ## $action arguments, in page order. The host
                               ## runs them when the dialogue is displayed.
    mailsToAdd*: seq[string]   ## $1 flags whose "not received" branch was
                               ## shown; vanilla adds them at display time.
    fork*: bool               ## %fork was present.
    continued*: bool          ## $b: the last page continues on the next box.
    dontFaceFarmer*: bool     ## %noturn: the speaker keeps its facing
                               ## (Dialogue.cs:1498-1502).

proc displayText*(response: DialogueResponse): string =
  ## Label drawn for one selectable answer.
  ## - `$r <id> <friendship> <responseKey>`: the NPC-facing branch lives in
  ##   speaker.Dialogue[responseKey]; the TEXT shown is the page right after
  ##   the command, stored in nextPage (Dialogue.cs:745, :1635).
  ## - `$y`: the option word itself is `text` and the paired reply is
  ##   nextPage (Dialogue.cs:800-802).
  if response.hotkey >= 0 and response.nextPage.len > 0:
    response.nextPage
  else:
    response.text

proc branchFor*(response: DialogueResponse,
                speakerLines: Table[string, string]): string =
  ## Raw dialogue to parse after the player picks `response`.
  ## - `$r`: Dialogue.chooseResponse parses speaker.Dialogue[responseKey]
  ##   (Dialogue.cs:1635); the third `$r` argument is kept in `text`
  ##   (Dialogue.cs:745), so that is the lookup key.
  ## - `$y`: the quick reply (Dialogue.cs:802), already in nextPage.
  ## A missing speaker key yields "" so the caller closes the box instead of
  ## showing an empty page.
  if response.hotkey >= 0:
    speakerLines.getOrDefault(response.text)
  else:
    response.nextPage

proc seenResponseId*(response: DialogueResponse): string =
  ## `$r`'s first argument is the id recorded by Farmer.addSeenResponse
  ## (Dialogue.cs:1621, Farmer.cs:9106); `$y` responses have no id
  ## (Dialogue.cs:800 passes null).
  if response.hotkey >= 0: response.key else: ""

proc interpretDialogue*(raw: string, ctx: DialogueCommandContext,
                        speakerLines: Table[string, string],
                        rng: var CompatRandom): DialogueScript =
  ## Walk one raw dialogue string exactly like Dialogue.parseDialogueString
  ## (Dialogue.cs:609-913). `speakerLines` backs $q's jump into
  ## speaker.Dialogue[key]; `rng` backs $c's Game1.random.NextBool(chance).
  ## Commands whose engine is absent ($action, $query) are dropped, never
  ## shown as text; $v records the event id and stops because the port has no
  ## event engine to hand it to.
  if raw.len == 0:
    return
  var master = raw
  let candidates = master.split("||")
  if candidates.len > 1:
    # Dialogue.cs:588-593: the weekly rotation, same rule as resolveLine.
    master = pickCandidate(candidates, ctx.daysPlayed)
  var pages = master.split('#')
  var i = 0
  while i < pages.len:
    var text = pages[i]
    if text.len < 2:
      inc i
      continue
    if text[0] != '$':
      # checkForSpecialDialogueAttributes: %noturn means the speaker does not
      # turn toward the farmer (Dialogue.cs:1498-1502).
      if text.contains("%noturn"):
        result.dontFaceFarmer = true
        text = text.replace("%noturn", "")
      result.pages.add text
      inc i
      continue
    let head = text.splitWhitespace(maxsplit = 1)
    let cmd = head[0]
    # ArgUtility.SplitBySpace(text, 2): the argument string is everything
    # after the command token, internal spaces preserved.
    let args = if text.len > cmd.len: text[cmd.len .. ^1].strip else: ""
    case cmd
    of "$b":
      # Vanilla appends "{" to the previous line, then
      # checkForSpecialDialogueAttributes strips it and sets
      # isCurrentStringContinuedOnNextScreen (Dialogue.cs:830-839, :1497-1502).
      # The port records the flag directly so the marker can never reach the box.
      result.continued = true
    of "$e":
      discard
    of "$k":
      # Drop every page after this one (Dialogue.cs:966-979).
      pages.setLen(i)
    of "$q":
      # $q <answerKey/answerKey> <dialogueKey|null> (Dialogue.cs:700-731).
      # The "{" vanilla appends is the continuation marker; record it as a flag.
      if result.pages.len > 0:
        result.continued = true
      let qargs = args.splitWhitespace
      if qargs.len >= 2:
        let answerKeys = qargs[0].split('/')
        var answered = false
        for key in answerKeys:
          if key in ctx.answers:
            answered = true
            break
        if answered and answerKeys[0] != "-1":
          if qargs[1] != "null" and speakerLines.hasKey(qargs[1]):
            let tail = speakerLines[qargs[1]].split('#')
            var spliced = newSeq[string](i)
            for n in 0 ..< i:
              spliced[n] = pages[n]
            spliced.add tail
            pages = spliced
            dec i
        else:
          result.interactive = true
    of "$r":
      # $r <key> <hotkey> <response text>; the NEXT page is the reply text
      # (Dialogue.cs:733-744).
      let rargs = args.splitWhitespace
      if rargs.len >= 3:
        var response = DialogueResponse(key: rargs[0], hotkey: 0,
                                        text: rargs[2])
        try: response.hotkey = parseInt(rargs[1])
        except ValueError: response.hotkey = -1
        try: response.friendship = parseInt(rargs[1])
        except ValueError: response.friendship = 0
        if i + 1 < pages.len:
          response.nextPage = pages[i + 1]
        result.responses.add response
        result.interactive = true
        inc i
    of "$y":
      # $y 'line_option1_reply1_option2_reply2' (Dialogue.cs:1024-1053).
      let quote = text.find('\'')
      if quote >= 0 and text.len > quote + 1:
        let body = text[quote + 1 .. ^1].strip(chars = {'\''})
        let parts = body.split('_')
        if parts.len > 0:
          result.pages.add parts[0]
        var n = 1
        while n + 1 < parts.len:
          var reply = parts[n + 1]
          if reply.contains("*"):
            reply = reply.replace("**", "<<<<asterisk>>>>")
                         .replace("*", "#$b#")
                         .replace("<<<<asterisk>>>>", "*")
          result.responses.add DialogueResponse(
            key: "quickResponse" & $n, hotkey: -1, text: parts[n],
            nextPage: reply)
          result.quickResponses.add reply
          inc n, 2
        result.interactive = true
    of "$p":
      # $p <answeredKey...>; the next page holds alternatives split by '|'
      # (Dialogue.cs:1055-1078).
      if i + 1 < pages.len:
        let alternatives = pages[i + 1].split('|')
        var answered = false
        for key in args.splitWhitespace:
          if key in ctx.answers:
            answered = true
            break
        if answered:
          pages = alternatives[0].split('#')
          i = -1
        else:
          pages[i + 1] = alternatives[^1]
    of "$d":
      # $d <joja|cc|bus|kent>; the rest of the ORIGINAL string is split into a
      # true/false branch by '|' (or '#' when no '|' exists)
      # (Dialogue.cs:924-954).
      let dargs = args.splitWhitespace
      var flag = false
      if dargs.len > 0:
        case dargs[0].toLowerAscii
        of "joja": flag = ctx.jojaMartAccessible
        of "cc", "communitycenter": flag = ctx.communityCenterAccessible
        of "bus": flag = ctx.hasCcVaultMail
        of "kent": flag = ctx.year >= 2
        else: discard
      let hash = master.find('#')
      if hash >= 0:
        let remainder = master[hash + 1 .. ^1]
        let separator = if remainder.contains('|'): '|' else: '#'
        let branches = remainder.split(separator)
        if branches.len > 1:
          pages = (if flag: branches[0] else: branches[1]).split('#')
          dec i
    of "$c":
      # $c <chance>: on a miss skip the next page, on a hit show it and skip
      # the two after it (Dialogue.cs:956-976).
      let cargs = args.splitWhitespace
      if cargs.len > 0:
        var chance = 0.5
        try: chance = parseFloat(cargs[0])
        except ValueError: chance = 0.5
        if not rng.nextBool(chance):
          inc i
        else:
          if i + 1 < pages.len:
            result.pages.add pages[i + 1]
          inc i, 3
    of "$1":
      # $1 <mailFlag>: three-page branch on mailReceived (Dialogue.cs:672-692).
      let flag = args.splitWhitespace
      if flag.len > 0:
        if flag[0] in ctx.mailReceived:
          inc i, 3
          if i < pages.len:
            result.pages.add pages[i]
        else:
          # Vanilla prefixes the page with "<mail>}" so that, at display
          # time, prepareCurrentDialogueForDisplay adds the mail flag and
          # strips the prefix (Dialogue.cs:947-960). Record the flag instead
          # of leaking "Abigail1}Oh no..." into the text box.
          if i + 1 < pages.len:
            result.pages.add pages[i + 1]
            result.mailsToAdd.add flag[0]
          i = 99999
    of "$t":
      # $t <topicId> [days]: queue an activeDialogueEvent (Dialogue.cs:895-923).
      let targs = args.splitWhitespace
      if targs.len > 0:
        var days = 4
        if targs.len > 1:
          try: days = parseInt(targs[1])
          except ValueError: days = 4
        result.timedTopics.add((topic: targs[0], days: days))
    of "$v":
      # $v <eventId> [checkPreconditions] [checkSeen]: Game1.PlayEvent then
      # exitCurrentDialogue (Dialogue.cs:939-960). The event VM lives in the
      # host, so the script records the request (including the two flags,
      # which default to true) and stops; the host decides whether it can
      # start the event.
      let vargs = args.splitWhitespace
      if vargs.len > 0:
        result.eventId = vargs[0]
        result.eventCheckPreconditions = not (vargs.len > 1 and vargs[1] == "false")
        result.eventCheckSeen = not (vargs.len > 2 and vargs[2] == "false")
      break
    of "$action":
      # TriggerActionManager.TryRunAction (Dialogue.cs:625-655). The action
      # registry is host-side, so the argument is queued in page order and the
      # host runs it when the dialogue is displayed.
      if args.len > 0:
        result.actions.add args
    of "$query":
      # $query <condition>: branch on GameStateQuery.CheckConditions against
      # the tail of the ORIGINAL master string, split into true|false by '|'
      # (Dialogue.cs:657-670). A missing evaluator is the same as an unknown
      # condition: false, which picks the second branch (defaulting to the
      # first when there is only one).
      let hash = master.find('#')
      let tail = if hash >= 0: master[hash + 1 .. ^1] else: ""
      let branches = tail.split('|')
      let truePart = branches[0]
      let falsePart = if branches.len > 1: branches[1] else: truePart
      let matched = if ctx.query.isNil: false else: ctx.query(args)
      pages = (if matched: truePart else: falsePart).split('#')
      i = -1
    else:
      # Unknown command: vanilla marks it non-command and displays it. Keep
      # the historical port behavior of never leaking raw "$..." pages.
      discard
    inc i
  if "%fork" in raw:
    result.fork = true
