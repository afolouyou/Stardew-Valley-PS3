## Lane N (Wave 2) — NPC data and schedule parsing tests.
##
## Validates the textual schedule contract from
## StardewValley/NPC.cs:5447-5746 (parseMasterScheduleImpl) and
## SplitScheduleCommands at :5747 against hand-authored fixtures that mirror
## real vanilla scripts. Run host-only:
##   nim c -r --hints:off --warnings:off --path:src tests/test_npc.nim

import std/[json, options, sequtils, strutils, tables, unittest]
import stardew_ps3/content/npc
import stardew_ps3/sim/calendar

const charactersJson = staticRead("../build/ps3/run/assets/data/characters.json")

suite "npc schedule splitting":
  test "commands split on '/' with empty pieces dropped":
    ## Vanilla SplitScheduleCommands uses SplitAndTrim('/', RemoveEmptyEntries).
    let parts = splitScheduleCommands("610 Town 4 17 / 900 Mountain 38 43 /")
    check parts.len == 2
    check parts[0] == "610 Town 4 17"
    check parts[1] == "900 Mountain 38 43"

  test "leading 'a' marks an instantaneous entry":
    let parsed = parseOneEntry("a900 Town 4 17")
    check parsed.isSome
    check parsed.get.instant
    check parsed.get.time == 900

suite "npc schedule entry parsing":
  test "basic time location x y form":
    let parsed = parseOneEntry("900 Town 43 56")
    check parsed.isSome
    let e = parsed.get
    check e.time == 900
    check e.locationName == "Town"
    check e.tileX == 43
    check e.tileY == 56
    check e.facing == 2          # default down when omitted
    check e.behavior.len == 0
    check not e.instant

  test "explicit facing token is consumed":
    let parsed = parseOneEntry("900 Town 43 56 0")
    check parsed.isSome
    check parsed.get.facing == 0  # up

  test "behavior token after facing":
    let parsed = parseOneEntry("1800 Home 4 17 2 sleep")
    check parsed.isSome
    check parsed.get.facing == 2
    check parsed.get.behavior == "sleep"

  test "quoted end message becomes message, not behavior":
    let parsed = parseOneEntry("900 Town 43 56 1 \"Working at the store\"")
    check parsed.isSome
    check parsed.get.message == "Working at the store"
    check parsed.get.behavior.len == 0

  test "malformed entries return none":
    check parseOneEntry("not-a-time Town 4 17").isNone
    check parseOneEntry("900 Town").isNone

suite "npc GOTO redirect resolution":
  test "GOTO season returns target key":
    let cmds = splitScheduleCommands("GOTO season")
    let r = resolveRedirect(cmds)
    check r.isSome
    check r.get.key == "season"

  test "non-GOTO first command resolves to no redirect":
    let cmds = splitScheduleCommands("610 Town 4 17 / 900 Town 43 56")
    check resolveRedirect(cmds).isNone

suite "npc full script parsing":
  test "multi-entry default script yields ordered entries":
    var scripts = initTable[string, string]()
    scripts["default"] =
      "610 Town 38 19 / 900 Town 38 20 faceDirection / 1200 Town 37 20 / " &
      "1700 Town 38 19 / 1800 Home 38 20 sleep"
    let parsed = parseScheduleScript("default", scripts["default"], scripts)
    check parsed.entries.len == 5
    check parsed.entries[0].time == 610
    check parsed.entries[^1].behavior == "sleep"
    # Last entry defines the default spawn position (vanilla trailing bookkeeping).
    check parsed.defaultLocation == "Home"
    check parsed.defaultX == 38
    check parsed.defaultY == 20

  test "GOTO season follows into the season bucket":
    var scripts = initTable[string, string]()
    scripts["spring"] = "610 Town 4 19 / 900 Mountain 38 43 faceDirection"
    let parsed = parseScheduleScript("spring", "GOTO season", scripts)
    check parsed.entries.len == 2
    check parsed.entries[1].locationName == "Mountain"

  test "redirect loop guard stops recursion":
    var scripts = initTable[string, string]()
    scripts["a"] = "GOTO b"
    scripts["b"] = "GOTO a"
    let parsed = parseScheduleScript("a", "GOTO b", scripts)
    # Neither bucket has real entries; must terminate without hanging.
    check parsed.entries.len == 0

proc byName(chars: seq[CharacterData], wanted: string): CharacterData =
  ## Local lookup helper so the type checker sees a concrete CharacterData
  ## instead of an Option whose payload is inferred late (Nim's findIt returns
  ## Option[T]; chaining .field on it produced 'undeclared field' errors).
  for c in chars:
    if c.name == wanted:
      return c
  raiseAssert("missing character: " & wanted)

suite "npc character data loading":
  test "generated characters carry the identity fields the port uses":
    ## The file below is the real assetdump output, not an inline fixture, so
    ## this pins the pipeline end to end.
    let root = parseJson(charactersJson)
    let chars = loadCharactersJson(root)
    # Wave-11 NPC-FIX exports the full 1.6 roster (48 characters, including
    # visitors and non-Town residents).
    check chars.len == 48
    let pierre = byName(chars, "Pierre")
    # Data/Characters carries "[LocalizedText Strings\NPCNames:Pierre]"; the
    # port resolves it at display time, so that is what the test pins.
    check pierre.displayName.startsWith("[LocalizedText")
    check displayNameFor(pierre) == "Pierre"
    check pierre.homeLocation == "Town"
    # defaultTileX/Y come from the legacy fields and remain 0,0 in the dump;
    # the real home tiles are emitted separately in home[].
    check pierre.defaultTileX == 0
    check pierre.defaultTileY == 0
    check not pierre.datable
    let abigail = byName(chars, "Abigail")
    check abigail.datable
    check abigail.birthdaySeason == "fall"
    check abigail.birthdayDay == 13

  test "season resolution falls back to the spring script":
    ## assetdump writes the vanilla schedule keys as they are: Pierre has
    ## "spring", "rain", "Fri", "GreenRain" and no "default". Winter therefore
    ## resolves through the "spring" fallback (NPC.cs:6013-6030).
    let root = parseJson(charactersJson)
    let chars = loadCharactersJson(root)
    let pierre = byName(chars, "Pierre")
    check pierre.scheduleRaw.hasKey("spring")
    check not pierre.scheduleRaw.hasKey("default")
    let winter = parseScheduleForSeason(pierre, Winter)
    check winter.entries.len > 0
    for entry in winter.entries:
      check entry.locationName == "SeedShop"
