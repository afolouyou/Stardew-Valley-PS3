## Wave 5 UI-POLISH lane: layout budgets for the carpenter/cooking overlays and
## the nine GameMenu pages, at 720p (100%) and 1080p (150% UI scale).
##
## The checks are geometric, not pixel goldens: every emitted quad must stay
## inside the panel it belongs to, the price/status columns must not cross the
## panel border, and each screen must stay far below the 8192 command FIFO.
## Fixture fonts (same shape as tests/command_budget.nim) make the measured
## text layout independent of the extracted UiFont.

import std/[options, tables, unittest]

import bones_rhi
import text

import stardew_ps3/content/[data, map]
import stardew_ps3/render/[carpenter_view, cooking_view, font, menu_box,
                           menu_view, pages_menu, slots, texture]
import stardew_ps3/sim/[items, model]
import stardew_ps3/ui/[game_menu, layout, menu_data, pages_animals,
                      pages_common, pages_map, pages_options, ui_scale]

type
  Rect = object
    x, y, w, h: int

proc fixtureFont(atlasY: int): RhiFont =
  result = RhiFont(atlasSlot: FontSlot, atlasWidth: 128, atlasHeight: 400,
                   atlasY: atlasY, lineHeight: 12, ascent: 10)
  for cp in 32 .. 126:
    result.glyphs.add RhiGlyph(
      codepoint: int32(cp),
      x: int32(((cp - 32) mod 16) * 8), y: int32(((cp - 32) div 16) * 10),
      w: 8, h: 10, xOffset: 0, yOffset: 2, xAdvance: 8)

proc installFixtureFonts() =
  let atlas = texture.Texture(width: 128, height: 400,
                              rgba: newSeq[uint8](128 * 400 * 4))
  installFont(fontSmall, fixtureFont(atlasY = 272), atlas)
  installFont(fontSprite, fixtureFont(atlasY = 0), atlas)

proc isText(c: RhiCmd): bool =
  rhiKind(c.kind) == RhiKindTexturedQuadAlpha and rhiCmdSlot(c.kind) == FontSlot

proc within(c: RhiCmd, r: Rect, shadow = 0): bool =
  int(c.x) >= r.x - shadow and int(c.y) >= r.y - shadow and
    int(c.x) + int(c.w) <= r.x + r.w + shadow and
    int(c.y) + int(c.h) <= r.y + r.h + shadow

proc minTextX(cmds: seq[RhiCmd]): int =
  result = high(int)
  for c in cmds:
    if c.isText:
      result = min(result, int(c.x))

proc textBounds(cmds: seq[RhiCmd]): Rect =
  result = Rect(x: high(int), y: high(int))
  var right = 0
  var bottom = 0
  for c in cmds:
    if not c.isText:
      continue
    result.x = min(result.x, int(c.x))
    result.y = min(result.y, int(c.y))
    right = max(right, int(c.x) + int(c.w))
    bottom = max(bottom, int(c.y) + int(c.h))
  result.w = right - result.x
  result.h = bottom - result.y

proc drawPanel(view: CarpenterPanelView, buffer: var seq[RhiCmd]): seq[RhiCmd] =
  let count = int(drawCarpenterPanel(addr buffer[0], 0, cint(buffer.len), view))
  buffer[0 ..< count]

proc longCarpenterView(rows = 14): CarpenterPanelView =
  result = CarpenterPanelView(
    screenWidth: 1280, screenHeight: 720, title: "Carpenter's Shop",
    moneyText: "123456789g", cursor: 12, scroll: 6,
    menuTiles: MenuBoxAtlas(slot: MenuChromeSlot, width: 512, height: 512),
    message: "Not enough wood for that blueprint, come back later.",
    footer: "D-pad move  X place  O cancel")
  for i in 0 ..< rows:
    result.rows.add CarpenterRowView(
      label: "Deluxe Barn upgrade number " & $i,
      detail: "125000g  owner: Robin the carpenter",
      enabled: i mod 3 != 0)
  result.detailLines = @[
    "Deluxe Barn  (upgrade of Big Barn)",
    "Needs 550 wood, 300 stone and 125000g",
    "Placing at 12,7",
    "There is a building in the way."]

proc drawCooking(view: CookingMenuView, buffer: var seq[RhiCmd]): seq[RhiCmd] =
  let count = int(drawCookingMenu(addr buffer[0], 0, cint(buffer.len), view))
  buffer[0 ..< count]

proc sampleCooking(): CookingMenuView =
  result = CookingMenuView(
    screenWidth: 1280, screenHeight: 720, title: "Cooking  (12 recipes)",
    cursor: 3, scroll: 2,
    detailTitle: "Ingredients: Pumpkin Soup",
    heldLabel: "Pumpkin Soup x1", notice: "You used the last seasoning.",
    footer: "DPad select   Cross cook   Square put away   L1/R1 fridge   Circle close")
  for i in 0 ..< 20:
    result.rows.add CookingRowView(label: "A very long recipe name " & $i,
                                   known: i mod 4 != 0, ready: i mod 2 == 0,
                                   count: i mod 3 + 1)
  for i in 0 ..< 12:
    result.detailLines.add CookingLineView(label: "Ingredient " & $i,
                                          owned: i mod 3, count: 2)

proc sampleData(): MenuData =
  result.playerName = "Alex"
  result.farmName = "Test Farm"
  result.money = 12345
  result.dateText = "Summer 8, Year 1"
  result.locationName = "Farm"
  result.luck = 0.05
  result.skills = @[
    SkillInfo(name: "Farming", level: 5, xp: -1, tracked: true),
    SkillInfo(name: "Fishing", level: 3, xp: 120, tracked: true),
    SkillInfo(name: "Foraging", tracked: false),
    SkillInfo(name: "Mining", tracked: false),
    SkillInfo(name: "Combat", level: 2, xp: 40, tracked: true)]
  for i in 0 ..< 14:
    result.social.add SocialEntry(name: "Villager With A Long Name " & $i,
                                 points: 250 * i, hearts: min(10, i),
                                 status: "Friendly", giftsThisWeek: i mod 3,
                                 talkedToToday: i mod 2 == 0)
  for i in 0 ..< 18:
    result.animals.add AnimalEntry(name: "Animal " & $i, species: "White Chicken",
                                  building: "Coop", friendship: 100 * i,
                                  happiness: 180, age: i,
                                  produceReady: i mod 4 == 0)
  result.powers = @[
    PowerEntry(name: "Rusty Key", mailId: "HasRustyKey", owned: true),
    PowerEntry(name: "Skull Key", mailId: "HasSkullKey", owned: false),
    PowerEntry(name: "Special Charm", mailId: "HasSpecialCharm", owned: true)]
  for i in 0 ..< 14:
    result.mapExits.add "Location number " & $i
  result.collections.fish = @[
    CollectionEntry(name: "Pufferfish", detail: "2 caught, max 12 cm", got: true),
    CollectionEntry(name: "Anchovy", detail: "1 caught, max 4 cm", got: true)]
  for i in 0 ..< 12:
    result.collections.crafting.add CollectionEntry(
      name: "Recipe " & $i, detail: if i mod 2 == 0: "Learned" else: "Not learned",
      got: i mod 2 == 0)

proc menuRect(screenW, screenH: int, tab: GameMenuTab): layout.Rect =
  layout.gameMenuRectFor(screenW, screenH,
    if tab == gmMap: layout.MapTabExtraWidth else: 0)

proc drawPage(tab: GameMenuTab, data: MenuData, screenW, screenH: int,
              buffer: var seq[RhiCmd]): seq[RhiCmd] =
  ## Content page only: the shell's full-screen backdrop deliberately covers
  ## the area outside the menu rect, so containment is asserted on the page.
  if tab == gmInventory:
    return @[]
  let menu = menuRect(screenW, screenH, tab)
  let count = int(drawMenuPages(addr buffer[0], 0, cint(buffer.len), tab,
                               MenuPages(), data, initMenuOptions(), menu, 3))
  buffer[0 ..< count]

suite "wave5 carpenter layout":
  setup:
    installFixtureFonts()

  test "a long price/owner column stays inside the parchment panel":
    var buffer = newSeq[RhiCmd](4096)
    let view = longCarpenterView()
    let cmds = drawPanel(view, buffer)
    let panel = Rect(x: (1280 - uiPx(PanelW)) div 2,
                     y: (720 - uiPx(PanelH)) div 2,
                     w: uiPx(PanelW), h: uiPx(PanelH))
    check cmds.len > 0
    check cmds.len < 2048
    for c in cmds:
      check c.within(panel, shadow = MenuBoxShadowOffset)
    # Text never crosses the panel's inner right edge (the old fixed column
    # did exactly that).
    for c in cmds:
      if c.isText:
        check int(c.x) + int(c.w) <= panel.x + panel.w

  test "the list scrollbar appears only while the list scrolls":
    var short = newSeq[RhiCmd](4096)
    var long = newSeq[RhiCmd](4096)
    let shortCount = drawPanel(longCarpenterView(rows = 4), short).len
    let longCount = drawPanel(longCarpenterView(rows = 14), long).len
    # Same text would be needed for an exact delta, so pin the difference the
    # scrollbar adds structurally: two extra fill quads.
    var shortFills = 0
    var longFills = 0
    for c in short:
      if rhiKind(c.kind) == RhiKindFillRect: inc shortFills
    for c in long:
      if rhiKind(c.kind) == RhiKindFillRect: inc longFills
    check longCount > shortCount
    check longFills >= shortFills + 2

  test "150% scale keeps the panel on screen and the text inside it":
    setUiScale(3, 2)
    defer: setUiScale(1, 1)
    var buffer = newSeq[RhiCmd](4096)
    var view = longCarpenterView()
    view.screenWidth = 1920
    view.screenHeight = 1080
    let cmds = drawPanel(view, buffer)
    let panel = Rect(x: (1920 - uiPx(PanelW)) div 2,
                     y: (1080 - uiPx(PanelH)) div 2,
                     w: uiPx(PanelW), h: uiPx(PanelH))
    check cmds.len > 0
    check cmds.len < 2048
    for c in cmds:
      check c.within(panel, shadow = MenuBoxShadowOffset)
    # The title is the first text and starts at the panel's 24 px inset, not
    # at a double-scaled origin.
    check minTextX(cmds) < panel.x + uiPx(24) + 10

suite "wave5 cooking layout":
  setup:
    installFixtureFonts()

  test "detail lines are clipped above the held/notice/footer block":
    for (w, h) in [(1280, 720), (1920, 1080)]:
      if h >= 1080: setUiScale(3, 2) else: setUiScale(1, 1)
      var buffer = newSeq[RhiCmd](4096)
      var view = sampleCooking()
      view.screenWidth = w
      view.screenHeight = h
      let cmds = drawCooking(view, buffer)
      let panel = Rect(x: (w - uiPx(CraftPanelW)) div 2,
                       y: (h - uiPx(CraftPanelH)) div 2,
                       w: uiPx(CraftPanelW), h: uiPx(CraftPanelH))
      check cmds.len > 0
      check cmds.len < 2048
      for c in cmds:
        check c.within(panel)
      for c in cmds:
        if c.isText:
          check int(c.x) + int(c.w) <= panel.x + panel.w
          # Nothing is drawn in the reserved gap between the detail block and
          # the held line.
          let top = int(c.y) - panel.y
          check not (top >= uiPx(HeldTop - 6) and top < uiPx(HeldTop))
    setUiScale(1, 1)

  test "row status columns never cross the right border":
    var buffer = newSeq[RhiCmd](4096)
    let cmds = drawCooking(sampleCooking(), buffer)
    let panelX = (1280 - uiPx(CraftPanelW)) div 2
    for c in cmds:
      if c.isText:
        check int(c.x) + int(c.w) <= panelX + uiPx(CraftPanelW)

suite "wave5 game menu pages":
  setup:
    installFixtureFonts()

  test "every tab stays inside the shell and the frame budget":
    let data = sampleData()
    for tab in GameMenuTab:
      if tab == gmInventory: continue
      var buffer = newSeq[RhiCmd](RhiMaxCommands)
      let cmds = drawPage(tab, data, 1280, 720, buffer)
      let menu = menuRect(1280, 720, tab)
      let shell = Rect(x: menu.x, y: menu.y, w: menu.w, h: menu.h)
      check cmds.len > 0
      check cmds.len < 6000
      for c in cmds:
        check c.within(shell, shadow = MenuBoxShadowOffset)

  test "150% scale keeps every page inside the shell":
    setUiScale(3, 2)
    defer: setUiScale(1, 1)
    let data = sampleData()
    for tab in GameMenuTab:
      if tab == gmInventory: continue
      var buffer = newSeq[RhiCmd](RhiMaxCommands)
      let cmds = drawPage(tab, data, 1920, 1080, buffer)
      let menu = menuRect(1920, 1080, tab)
      let shell = Rect(x: menu.x, y: menu.y, w: menu.w, h: menu.h)
      check cmds.len > 0
      check cmds.len < 6000
      for c in cmds:
        check c.within(shell, shadow = MenuBoxShadowOffset)

  test "the Powers grid starts at the page origin at 150%":
    setUiScale(3, 2)
    defer: setUiScale(1, 1)
    var buffer = newSeq[RhiCmd](RhiMaxCommands)
    let cmds = drawPage(gmPowers, sampleData(), 1920, 1080, buffer)
    let menu = menuRect(1920, 1080, gmPowers)
    # PageLeft is 32 UI px inside the shell; the first cell's fill must be at
    # the mapped page origin, not at the raw UI coordinate.
    var found = false
    for c in cmds:
      if rhiKind(c.kind) == RhiKindBlendRect and int(c.x) == menu.x + uiPx(32):
        found = true
        break
    check found

  test "the shell title is drawn at the menu origin, not double-scaled":
    setUiScale(3, 2)
    defer: setUiScale(1, 1)
    var buffer = newSeq[RhiCmd](RhiMaxCommands)
    var inv = initInventory(36)
    let view = GameMenuView(
      open: true, screenWidth: 1920, screenHeight: 1080, tab: gmInventory,
      selected: 0, inventory: inv, held: none(ItemStack), pages: MenuPages(),
      options: initMenuOptions(), cursors: MenuIconTex(slot: 9, width: 704,
                                                      height: 2256))
    let count = int(drawGameMenu(addr buffer[0], 0, cint(buffer.len), view))
    let cmds = buffer[0 ..< count]
    let menu = menuRect(1920, 1080, gmInventory)
    check minTextX(cmds) >= menu.x
    check minTextX(cmds) < menu.x + uiPx(32) + 10

  test "the page list handlers keep the cursor inside the drawn window":
    let data = sampleData()
    # Map: 14 exits, 7 fit on the page.
    var mapState: MapPageState
    for _ in 0 ..< 13:
      discard handleMap(mapState, GameMenuInput(down: true), data)
    check mapState.nav.cursor == 13
    check mapState.nav.scroll + 7 > mapState.nav.cursor
    # Animals: 18 entries, 9 fit.
    var animalState: AnimalsPageState
    for _ in 0 ..< 17:
      discard handleAnimals(animalState, GameMenuInput(down: true), data)
    check animalState.nav.cursor == 17
    check animalState.nav.scroll + 9 > animalState.nav.cursor

  test "Options renders all widgets and keeps the focused detail":
    var buffer = newSeq[RhiCmd](RhiMaxCommands)
    var options = initMenuOptions()
    options.cursor = 2
    let menu = menuRect(1280, 720, gmOptions)
    let count = int(drawMenuPages(addr buffer[0], 0, cint(buffer.len),
                                 gmOptions, MenuPages(), MenuData(), options,
                                 menu, 0))
    check count > 0
    check count < 2048
    # Sliders are continuous (track + fill + knob), not one quad per unit:
    # three volume sliders must not emit a hundred segments each.
    var fills = 0
    for i in 0 ..< count:
      if rhiKind(buffer[i].kind) == RhiKindFillRect: inc fills
    check fills < 30
