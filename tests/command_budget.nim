## Command-budget gate for the real scenes: title at rest, HUD, GameMenu and
## the crafting overlay. The PS3 renders with a fixed 8192-command FIFO
## (RhiMaxCommands) and an overflow is only detectable as a visual glitch, so
## every scene asserts its spend and prints the headroom:
##
##   submitted == drawn + dropped      (the stream accounted for every command)
##   submitted <= RhiMaxCommands
##   dropped == 0
##
## Runs against bones_rhi's headless backend (-d:bonesRhiNull), no GPU:
##
##   nim c -r --hints:off --warnings:off -d:bonesRhiNull --path:src \
##     --path:../bones_rhi/src --nimcache:/tmp/opencode/nimcache-budget \
##     -o:/tmp/opencode/budget tests/command_budget.nim
##
## A scene over the ceiling is a content bug: do not raise the bound here,
## report which scene and how much it spent.

import std/[options, unittest]

import bones_rhi
import text

import stardew_ps3/render/[craft_view, font, hud_view, menu_view, texture,
                           title_view]
import stardew_ps3/sim/items
import stardew_ps3/ui/[game_menu, hud, ux_hints]

const
  ScreenW = 1280
  ScreenH = 720
  CursorsSlot = 9
  ObjectsSlot = 7
  TitleButtonsSlot = 12
  CloudsSlot = 13

# --- fixtures (same shapes as tests/rhi_golden.nim) -------------------------

proc fixtureFont(atlasY: int): RhiFont =
  ## Every printable ASCII codepoint in an 8x10 cell with an 8 px advance, so
  ## the measured counts depend on layout, not on the extracted font data.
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

proc titleAtRest(): TitleView =
  TitleView(
    screenWidth: ScreenW, screenHeight: ScreenH, selected: 0,
    titleButtons: TitleAtlas(slot: TitleButtonsSlot, width: 400, height: 655),
    clouds: TitleAtlas(slot: CloudsSlot, width: 512, height: 1002),
    cursors: TitleAtlas(slot: CursorsSlot, width: 704, height: 2256),
    viewportY: -1000, logoSwipe: 1.0, buttonsDX: 1.0, ready: true,
    whiteAlpha: 0, cloudPhaseMs: 5000)

proc hudState(timePassing = true): HudViewState =
  HudViewState(
    screenWidth: ScreenW, screenHeight: ScreenH,
    cursorsSlot: CursorsSlot, cursorsTexW: 704, cursorsTexH: 2256,
    timeOfDay: 600, day: 1, season: 0, money: 500,
    stamina: 270, maxStamina: 270, raining: false,
    timePassing: timePassing, machinePrompt: "", machineNoticeTicks: 0,
    volumeHudTicks: 0)

proc menuView(): GameMenuView =
  var inv = initInventory(36)
  inv.slots[0] = some(initItemStack("Object", "24", stack = 3))
  GameMenuView(
    open: true, screenWidth: ScreenW, screenHeight: ScreenH,
    tab: gmInventory, selected: 0, notice: "", noticeTicks: 0,
    inventory: inv, held: none(ItemStack),
    objects: MenuIconTex(slot: ObjectsSlot, width: 384, height: 624))

proc craftView(): CraftMenuView =
  ## A mid-list crafting page: more recipes than the seven visible rows, the
  ## cursor scrolled into the window and a highlighted recipe with three
  ## ingredient lines (two short, one satisfied).
  const RecipeNames = ["Torch", "Chest", "Wood Fence", "Stone Fence",
                       "Sprinkler", "Furnace", "Scarecrow", "Staircase",
                       "Tapper", "Keg", "Preserves Jar", "Crab Pot"]
  result = CraftMenuView(
    screenWidth: ScreenW, screenHeight: ScreenH,
    title: "Crafting  (" & $RecipeNames.len & " recipes)",
    cursor: 5, scroll: 3,
    detailTitle: "Ingredients: Furnace",
    footer: flowHintText(flowCrafting))
  for i, name in RecipeNames:
    result.rows.add CraftRowView(label: name, ready: i mod 3 == 0)
  result.detailLines = @[
    CraftIngredientView(label: "Copper Ore", owned: 12, count: 20),
    CraftIngredientView(label: "Stone", owned: 25, count: 25),
    CraftIngredientView(label: "Coal", owned: 1, count: 1)]

# --- measurement -----------------------------------------------------------

proc measure(scene: string, draw: proc(buffer: ptr RhiCmd,
                                      maxCommands: cint): cint) =
  ## One scene per fresh backend so rhiStats() describes exactly this draw.
  discard rhiInit(ScreenW, ScreenH, nil, 0)
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  let count = int(draw(addr buffer[0], cint(buffer.len)))
  checkpoint(scene)
  check count > 0
  check count <= RhiMaxCommands
  check rhiDraw(addr buffer[0], count) == count
  let stats = rhiStats()
  check stats.submitted == int32(count)
  check stats.submitted == stats.drawn + stats.dropped
  check stats.dropped == 0
  echo scene, ": submitted ", stats.submitted, ", drawn ", stats.drawn,
    ", dropped ", stats.dropped, ", headroom ",
    RhiMaxCommands - int(stats.submitted), " of ", RhiMaxCommands

proc drawTitleScene(buffer: ptr RhiCmd, maxCommands: cint): cint =
  drawTitle(buffer, 0, maxCommands, titleAtRest())

proc drawHudScene(buffer: ptr RhiCmd, maxCommands: cint): cint =
  var cache = HudClockCache()
  drawHud(buffer, 0, maxCommands, hudState(), cache)

proc drawMenuScene(buffer: ptr RhiCmd, maxCommands: cint): cint =
  drawGameMenu(buffer, 0, maxCommands, menuView())

proc drawCraftScene(buffer: ptr RhiCmd, maxCommands: cint): cint =
  drawCraftMenu(buffer, 0, maxCommands, craftView())

installFixtureFonts()

suite "command budget of the real scenes":
  test "title at rest fits the FIFO with headroom":
    measure("title at rest", drawTitleScene)

  test "HUD fits the FIFO with headroom":
    measure("hud", drawHudScene)

  test "GameMenu inventory fits the FIFO with headroom":
    measure("game menu", drawMenuScene)

  test "crafting overlay fits the FIFO with headroom":
    measure("crafting", drawCraftScene)

  test "a cramped budget truncates instead of overflowing":
    ## The views honour maxCommands: asking for fewer commands must never
    ## return more than the caller's buffer allows.
    discard rhiInit(ScreenW, ScreenH, nil, 0)
    var small = newSeq[RhiCmd](64)
    let count = int(drawCraftMenu(addr small[0], 0, cint(small.len),
                                 craftView()))
    check count == small.len
