## Wave 11 lane NPC-FIX: full 1.6 character roster.
##
## Covers the assetdump fields the runtime now relies on (Home rows, cell size,
## the explicit atlas-missing marker) and the spawn fallback that puts
## schedule-less NPCs on their real vanilla home tile (Krobus in the Sewer,
## Dwarf in the Mine, ...). Host-only; no assets and no renderer needed.

import std/[json, options, tables, unittest]
import stardew_ps3/content/npc as npcdoc
import stardew_ps3/sim/[calendar, npc, npc_runtime]

suite "wave11 npc: character data fields":
  const roster = """[
    {"name":"Krobus","displayName":"Krobus","homeLocation":"Other",
     "cellWidth":16,"cellHeight":24,
     "home":[{"location":"Sewer","tileX":31,"tileY":17,"direction":"down","condition":""}],
     "spritePath":"Characters/Krobus","portraitPath":"Portraits/Krobus",
     "atlasX":128,"atlasY":1280,"atlasRows":6,"schedules":{}},
    {"name":"Wizard","displayName":"Wizard","homeLocation":"Other",
     "cellWidth":16,"cellHeight":32,
     "home":[{"location":"WizardHouse","tileX":3,"tileY":17,"direction":"left","condition":"PLAYER_HAS_MAIL x"},
             {"location":"WizardHouse","tileX":4,"tileY":18,"direction":"down","condition":""}],
     "spritePath":"Characters/Wizard","portraitPath":"Portraits/Wizard",
     "atlasX":64,"atlasY":2624,"atlasRows":6,"schedules":{}},
    {"name":"Ghost","displayName":"Ghost","homeLocation":"Other",
     "home":[{"location":"Town","tileX":1,"tileY":1,"direction":"up","condition":""}],
     "spritePath":"Characters/Ghost","portraitPath":"Portraits/Ghost",
     "atlasX":-1,"atlasY":-1,"atlasRows":1,"schedules":{}},
    {"name":"Marnie","displayName":"Marnie","homeLocation":"Town",
     "home":[{"location":"AnimalShop","tileX":12,"tileY":14,"direction":"down","condition":""}],
     "spritePath":"Characters/Marnie","portraitPath":"Portraits/Marnie",
     "atlasX":0,"atlasY":0,"atlasRows":9,
     "schedules":{"spring":"830 AnimalShop 17 5 0/2100 AnimalShop 12 5 3 marnie_sleep"}}
  ]"""

  test "home rows, cell size and atlas-missing marker are parsed":
    let chars = loadCharactersJson(parseJson(roster))
    check chars.len == 4
    check chars[0].cellWidth == 16
    check chars[0].cellHeight == 24
    check chars[0].home.len == 1
    check chars[0].home[0].location == "Sewer"
    check chars[0].home[0].tileX == 31
    check chars[0].home[0].direction == 2   # down
    check chars[0].hasArt
    check not chars[2].hasArt               # explicit -1 from the dumper
    check chars[2].atlasExplicit == false
    check chars[1].home[1].direction == 2

  test "defaultHome skips conditional rows":
    let chars = loadCharactersJson(parseJson(roster))
    let wizard = chars[1].defaultHome
    check wizard.isSome
    check wizard.get.location == "WizardHouse"
    check wizard.get.tileX == 4
    check wizard.get.condition.len == 0

  test "direction names mirror Utility.TryParseDirection":
    check npcdoc.parseNpcDirection("up") == 0
    check npcdoc.parseNpcDirection("right") == 1
    check npcdoc.parseNpcDirection("down") == 2
    check npcdoc.parseNpcDirection("left") == 3
    check npcdoc.parseNpcDirection("nonsense") == 0

suite "wave11 npc: spawn fallback to Home":
  const spawnRoster = """[
    {"name":"Krobus","homeLocation":"Other",
     "home":[{"location":"Sewer","tileX":31,"tileY":17,"direction":"down","condition":""}],
     "spritePath":"Characters/Krobus","atlasX":0,"atlasY":0,"atlasRows":6,"schedules":{}},
    {"name":"Dwarf","homeLocation":"Other",
     "home":[{"location":"Mine","tileX":43,"tileY":6,"direction":"down","condition":""}],
     "spritePath":"Characters/Dwarf","atlasX":64,"atlasY":416,"atlasRows":5,"schedules":{}},
    {"name":"Marnie","homeLocation":"Town",
     "home":[{"location":"AnimalShop","tileX":12,"tileY":14,"direction":"down","condition":""}],
     "spritePath":"Characters/Marnie","atlasX":128,"atlasY":0,"atlasRows":9,
     "schedules":{"spring":"830 AnimalShop 17 5 0/2100 AnimalShop 12 5 3 marnie_sleep"}},
    {"name":"Ghost","homeLocation":"Other",
     "home":[{"location":"Town","tileX":1,"tileY":1,"direction":"up","condition":""}],
     "spritePath":"Characters/Ghost","atlasX":-1,"atlasY":-1,"atlasRows":1,"schedules":{}},
    {"name":"NoHome","homeLocation":"Other","schedules":{}}
  ]"""

  test "schedule-less NPCs spawn on their home tile":
    let chars = loadCharactersJson(parseJson(spawnRoster))
    var runtime = newNpcRuntime()
    runtime.spawnCharacters(chars, Spring)
    check runtime.npcByName("Krobus") == 0
    check runtime.npcByName("Dwarf") == 1
    check runtime.npcCountInLocation("Sewer") == 1
    check runtime.npcCountInLocation("Mine") == 1
    let krobus = runtime.npcAt(runtime.npcByName("Krobus"))
    check krobus.isSome
    check krobus.get.standingTileX == 31
    check krobus.get.standingTileY == 17

  test "a season schedule still wins over Home":
    let chars = loadCharactersJson(parseJson(spawnRoster))
    var runtime = newNpcRuntime()
    runtime.spawnCharacters(chars, Spring)
    # Marnie's spring script starts at the AnimalShop counter, not her home.
    check runtime.npcCountInLocation("MarnieBarn") == 1
    let marnie = runtime.npcAt(runtime.npcByName("Marnie"))
    check marnie.isSome
    check marnie.get.standingTileX == 17
    check marnie.get.standingTileY == 5

  test "characters without art or Home never enter the registry":
    let chars = loadCharactersJson(parseJson(spawnRoster))
    var runtime = newNpcRuntime()
    runtime.spawnCharacters(chars, Spring)
    check runtime.npcByName("Ghost") == -1
    check runtime.npcByName("NoHome") == -1
    check runtime.npcCount == 3

  test "a finished schedule still occupies and answers its tile":
    let chars = loadCharactersJson(parseJson(spawnRoster))
    var runtime = newNpcRuntime()
    runtime.spawnCharacters(chars, Spring)
    let passable = proc(tx, ty: int): bool = true
    runtime.updateAll(passable, 1200)
    # Krobus has a single Home entry; after the tick the schedule is finished
    # but he must stay blockable / talkable for the ShadowShop hook.
    check runtime.npcAtTile("Sewer", 31, 17) == 0
    check runtime.npcBlocksTile("Sewer", 31, 17)

  test "home map names go through the location aliases":
    let chars = loadCharactersJson(parseJson(spawnRoster))
    var runtime = newNpcRuntime()
    runtime.spawnCharacters(chars, Winter)  # Marnie has no winter row -> Home
    check runtime.npcCountInLocation("MarnieBarn") == 1

suite "wave11 npc: talk-opened shops":
  test "the Dwarf shop needs the Dwarvish Translation Guide":
    check npcdoc.npcTalkShopId("Dwarf", "Mine", true) == "Dwarf"
    check npcdoc.npcTalkShopId("Dwarf", "Mine", false) == ""
    # Krobus has no language gate.
    check npcdoc.npcTalkShopId("Krobus", "Sewer", false) == "ShadowShop"

suite "wave11 npc: Marnie animal counter":
  test "only Marnie in the shop maps opens the animal page":
    check npcdoc.npcTalkOpensAnimalPage("Marnie", "MarnieBarn")
    check npcdoc.npcTalkOpensAnimalPage("Marnie", "AnimalShop")
    check not npcdoc.npcTalkOpensAnimalPage("Marnie", "Town")
    check not npcdoc.npcTalkOpensAnimalPage("Shane", "MarnieBarn")

suite "wave11 npc: atlas index safety":
  const atlasRoster = """[
    {"name":"A","spritePath":"Characters/A","atlasX":0,"atlasY":0,"atlasRows":4},
    {"name":"B","spritePath":"Characters/B","atlasX":64,"atlasY":128,"atlasRows":7}
  ]"""

  test "explicit origins are returned and out-of-range is safe":
    let chars = loadCharactersJson(parseJson(atlasRoster))
    check atlasOrigin(chars, 0) == (0, 0)
    check atlasOrigin(chars, 1) == (64, 128)
    check atlasOrigin(chars, -1) == (0, 0)
    check atlasOrigin(chars, 2) == (0, 0)

  test "legacy rows keep the cumulative fallback":
    let legacy = loadCharactersJson(parseJson("""[
      {"name":"A","atlasRows":4},
      {"name":"B","atlasRows":7}
    ]"""))
    check not legacy[1].atlasExplicit
    check atlasOrigin(legacy, 1) == (0, 128)
