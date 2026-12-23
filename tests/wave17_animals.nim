## Wave 17 lane ANIMALS-PAGE: the GameMenu Animals page.
##
## Vanilla reference: AnimalPage.cs (list of owned animals, five slots per
## page, portrait + name + hearts). The port reads the typed <animals> view and
## draws portraits from the staged Animals atlas.

import std/[json, options, tables, unittest]
import bones_rhi
import stardew_ps3/save_xml
import stardew_ps3/content/[animal_atlas, data, map]
import stardew_ps3/ui/[game_menu, layout, menu_data, pages_animals,
                      pages_common, pages_options]
import stardew_ps3/render/pages_menu

const animalsFixture = """<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>100</money></player><locations><GameLocation xsi:type="Farm"><name>Farm</name><buildings><Building><id>coop-1</id><buildingType>Coop</buildingType><tileX>10</tileX><tileY>5</tileY><tilesWide>6</tilesWide><tilesHigh>3</tilesHigh><humanDoor><X>2</X><Y>2</Y></humanDoor><indoors><GameLocation xsi:type="AnimalHouse"><name>Coop</name><animals><item><key><long>42</long></key><value><FarmAnimal><currentProduce>176</currentProduce><friendshipTowardFarmer>120</friendshipTowardFarmer><age>5</age><daysOwned>9</daysOwned><happiness>180</happiness><wasAutoPet>false</wasAutoPet><wasPet>true</wasPet><name>Clucky</name><type>White Chicken</type><myID>42</myID><moodMessage>1</moodMessage></FarmAnimal></value></item><item><key><long>43</long></key><value><FarmAnimal><currentProduce></currentProduce><friendshipTowardFarmer>700</friendshipTowardFarmer><age>20</age><daysOwned>20</daysOwned><happiness>90</happiness><wasAutoPet>true</wasAutoPet><wasPet>false</wasPet><name>Henrietta</name><type>White Chicken</type><myID>43</myID><moodMessage>3</moodMessage></FarmAnimal></value></item></animals></GameLocation></indoors></Building><Building><id>barn-1</id><buildingType>Barn</buildingType><tileX>20</tileX><tileY>5</tileY><tilesWide>7</tilesWide><tilesHigh>4</tilesHigh><humanDoor><X>2</X><Y>2</Y></humanDoor><indoors><GameLocation xsi:type="AnimalHouse"><name>Barn</name><animals><item><key><long>77</long></key><value><FarmAnimal><currentProduce></currentProduce><friendshipTowardFarmer>500</friendshipTowardFarmer><age>30</age><daysOwned>30</daysOwned><happiness>220</happiness><wasAutoPet>false</wasAutoPet><wasPet>false</wasPet><name>Bessie</name><type>Brown Cow</type><myID>77</myID><moodMessage>2</moodMessage></FarmAnimal></value></item></animals></GameLocation></indoors></Building></buildings></GameLocation></locations></SaveGame>"""

const atlasJson = """{
  "texture": "Animals_atlas", "width": 256, "height": 3792,
  "sprites": {
    "Animals/White Chicken": {"x": 64, "y": 100, "w": 64, "h": 112},
    "Animals/Brown Cow": {"x": 128, "y": 300, "w": 128, "h": 160},
    "Animals/Ostrich": {"x": 10, "y": 200, "w": 128, "h": 160}
  }
}"""

proc sampleAtlas(): AnimalAtlasData =
  parseAnimalAtlas(parseJson(atlasJson))

proc sampleData(): MenuData =
  let save = loadSaveXml(animalsFixture)
  buildMenuData(save.state, ContentData(), GameMap(), "Spring 1, Year 1")

suite "wave17 animals page: atlas lookup":
  test "adult sheet is keyed by the vanilla texture name":
    let atlas = sampleAtlas()
    check atlas.width == 256
    check atlas.height == 3792
    check atlas.spriteFor("White Chicken").w == 64
    check atlas.spriteFor("Brown Cow").x == 128

  test "a missing baby sheet falls back to the adult art":
    let atlas = sampleAtlas()
    check atlas.spriteFor("White Chicken", baby = true).y == 100

  test "portrait slice matches AnimalPage.cs:79-93":
    let atlas = sampleAtlas()
    # Chicken frames are 16x16 (64/4): y = 16*2 - 28 = 4.
    let chicken = portraitSource(atlas, "White Chicken")
    check chicken.x == 64
    check chicken.y == 104
    check chicken.w == 16
    check chicken.h == 28
    # Cow frames are 32x32 (128/4): y = 32*2 - 28 = 36.
    let cow = portraitSource(atlas, "Brown Cow")
    check cow.y == 336
    check cow.w == 32
    # Ostrich uses -32 instead of -28.
    let ostrich = portraitSource(atlas, "Ostrich")
    check ostrich.y == 232
    check ostrich.w == 32

  test "an empty atlas draws no portrait":
    let empty = AnimalAtlasData()
    let rect = portraitSource(empty, "White Chicken")
    check rect.w == 0
    check rect.h == 0

suite "wave17 animals page: grouped rows":
  test "rows stay grouped by building, not by type name":
    let data = sampleData()
    check data.animals.len == 3
    check data.animals[0].buildingIndex == 0
    check data.animals[1].buildingIndex == 0
    check data.animals[2].buildingIndex == 1
    check data.animals[0].building == "Coop"
    check data.animals[2].building == "Barn"

  test "within a building rows sort by species then friendship desc":
    let data = sampleData()
    # Same species, the 700-point chicken comes first (AnimalPage.cs:188-190).
    check data.animals[0].id == 43
    check data.animals[1].id == 42

  test "save fields feed the row: age, ownership, pet state, produce, mood":
    let data = sampleData()
    let clucky = data.animals[1]
    check clucky.name == "Clucky"
    check clucky.age == 5
    check clucky.daysOwned == 9
    check clucky.wasPet
    check clucky.produce == "176"
    check clucky.produceReady
    check clucky.mood == 1
    check moodText(clucky.mood) == "Happy"
    check petStatus(clucky) == "Petted"
    check petStatus(data.animals[0]) == "Auto-petted"

  test "friendship maps to ten hearts and five heart icons":
    check friendshipHearts(AnimalEntry(friendship: 120)) == 1
    check friendshipHearts(AnimalEntry(friendship: 700)) == 7
    check friendshipHearts(AnimalEntry(friendship: 1000)) == 10
    # AnimalPage.cs:542-552: five icons, half at every 100-point boundary.
    check heartIcons(120) == (full: 0, half: 1)
    check heartIcons(500) == (full: 2, half: 1)
    check heartIcons(1000) == (full: 5, half: 0)

suite "wave17 animals page: navigation":
  test "up/down move one animal and clamp at the ends":
    let data = sampleData()
    var state: AnimalsPageState
    check state.handleAnimals(GameMenuInput(down: true), data)
    check state.nav.cursor == 1
    check state.handleAnimals(GameMenuInput(down: true), data)
    check state.nav.cursor == 2
    check state.handleAnimals(GameMenuInput(down: true), data) == false
    check state.nav.cursor == 2
    check state.handleAnimals(GameMenuInput(up: true), data)
    check state.nav.cursor == 1

  test "left/right jump between buildings and clamp":
    let data = sampleData()
    var state: AnimalsPageState
    check state.handleAnimals(GameMenuInput(right: true), data)
    check state.nav.cursor == 2
    check state.handleAnimals(GameMenuInput(right: true), data) == false
    check state.nav.cursor == 2
    check state.handleAnimals(GameMenuInput(left: true), data)
    check state.nav.cursor == 0

  test "cross toggles the detail card":
    let data = sampleData()
    var state: AnimalsPageState
    check not state.detail
    check state.handleAnimals(GameMenuInput(confirm: true), data)
    check state.detail
    check state.handleAnimals(GameMenuInput(confirm: true), data)
    check not state.detail

  test "an empty save keeps the page inert":
    var state: AnimalsPageState
    check not state.handleAnimals(GameMenuInput(down: true), MenuData())
    check state.focusedAnimal(MenuData()) == -1

suite "wave17 animals page: rendering":
  proc atlasView(): AnimalAtlas =
    AnimalAtlas(slot: 13, width: 256, height: 3792,
                sprites: sampleAtlas().sprites)

  proc render(screenW, screenH: int, detail: bool): seq[RhiCmd] =
    var buffer = newSeq[RhiCmd](RhiMaxCommands)
    var pages = MenuPages()
    pages.animals.detail = detail
    let menu = layout.gameMenuRectFor(screenW, screenH, 0)
    let count = int(drawMenuPages(addr buffer[0], 0, cint(buffer.len),
                                  gmAnimals, pages, sampleData(),
                                  initMenuOptions(), menu, 0,
                                  animalAtlas = atlasView()))
    buffer[0 ..< count]

  proc animalQuads(cmds: seq[RhiCmd]): int =
    for cmd in cmds:
      if rhiKind(cmd.kind) == RhiKindTexturedQuadAlpha and
         rhiCmdSlot(cmd.kind) == 13:
        inc result

  test "the list draws portraits from the Animals atlas at 720p and 1080p":
    let hd = render(1280, 720, detail = false)
    let full = render(1920, 1080, detail = false)
    check hd.len > 0
    check full.len > 0
    check animalQuads(hd) == 3
    check animalQuads(full) == 3
    # Well under the 8192 command budget.
    check hd.len < 2048
    check full.len < 2048

  test "the detail card draws the big portrait and stays within the budget":
    let cmds = render(1280, 720, detail = true)
    check animalQuads(cmds) == 1
    check cmds.len < 2048

  test "an unbound atlas keeps the text rows instead of faking sprites":
    var buffer = newSeq[RhiCmd](RhiMaxCommands)
    let menu = layout.gameMenuRectFor(1280, 720, 0)
    let count = int(drawMenuPages(addr buffer[0], 0, cint(buffer.len),
                                  gmAnimals, MenuPages(), sampleData(),
                                  initMenuOptions(), menu, 0))
    check count > 0
    var quads = 0
    for i in 0 ..< count:
      if rhiKind(buffer[i].kind) == RhiKindTexturedQuadAlpha and
         rhiCmdSlot(buffer[i].kind) == 13:
        inc quads
    check quads == 0
