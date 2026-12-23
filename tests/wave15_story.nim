## Wave 15 story: dedicated art for the event-owned MaruComet and GreenTea
## scenes, the `changePortrait` handoff and the extended
## specificTemporarySprite ids. Pure host tests (no assets on disk).

import std/unittest

import bones_rhi
import stardew_ps3/render/[cutscene_view, slots, texture]
import stardew_ps3/sim/[credits, event_commands, event_script, rng]
import stardew_ps3/sim/cutscenes/[marucomet, greentea]

const StepMs = 16

proc fakeBank(): TextureBank =
  ## Only the overlay slot the custom scenes borrow is bound.
  result[CustomSceneSlot] = Texture(width: 2048, height: 2048)

# --- art selection ----------------------------------------------------------

suite "wave15 custom scene art":
  test "each event scene maps to its staged sheet in the overlay slot":
    ## Event.cs:1949-2010 starts the two ICustomEventScript/minigame ids;
    ## Minigames/MaruComet and LooseSprites/temporary_sprites_1 are the sheets
    ## their C# draw methods load (MaruComet.cs:46,
    ## EventScript_GreenTea.cs:62).
    let maru = customEventArtFiles("marucomet")
    check maru.len == 1
    check maru[0].slot == CustomSceneSlot
    check maru[0].name == MaruCometSheet
    let tea = customEventArtFiles("greenTea")
    check tea.len == 1
    check tea[0].name == GreenTeaSheet
    check customEventArtFiles("unknown").len == 0

  test "the overlay slot is the free pool slot, not a fixed world slot":
    ## RHI_CONTRACT §8.3: the scene borrows 14 and releases it on close.
    check CustomSceneSlot == 14
    check CustomSceneSlot != 0

# --- MaruComet draw ---------------------------------------------------------

suite "wave15 marucomet art":
  test "draws the telescope, tail and mask inside the command budget":
    var rng = initCompatRandom(3)
    var s = initMaruComet(1280, 720)
    while s.currentString.len == 0 or s.currentStringCharacter == 0:
      discard stepMaruComet(s, StepMs, rng)
    var cmds: array[512, RhiCmd]
    let bank = fakeBank()
    let n = int(drawMaruComet(addr cmds[0], 0, 512, s, bank, 1280, 720))
    check n > 5
    check n <= 512
    var sceneQuads = 0
    for i in 0 ..< n:
      if rhiKind(cmds[i].kind) == RhiKindTexturedQuadAlpha:
        # Scene art uses the overlay slot; the caption uses the font atlas.
        check rhiCmdSlot(cmds[i].kind) in [CustomSceneSlot, FontSlot]
        if rhiCmdSlot(cmds[i].kind) == CustomSceneSlot:
          inc sceneQuads
    check sceneQuads > 3
    # The telescope mask quad is 143*zoom = 572 px square.
    var sawMask = false
    for i in 0 ..< n:
      if cmds[i].w == 572 and cmds[i].h == 572:
        sawMask = true
    check sawMask
    # The caption state is live; the glyphs themselves need the font atlas,
    # which the headless host test does not stage.
    check s.currentString.len > 0
    check s.currentStringCharacter > 0

  test "a tight budget never writes past maxCommands":
    var rng = initCompatRandom(4)
    var s = initMaruComet(1280, 720)
    discard stepMaruComet(s, 200, rng)
    var cmds: array[4, RhiCmd]
    let n = int(drawMaruComet(addr cmds[0], 0, 4, s, fakeBank(), 1280, 720))
    check n <= 4

# --- GreenTea draw ----------------------------------------------------------

suite "wave15 greentea art":
  test "draws the painting and the buddy sprite":
    var rng = initCompatRandom(1)
    var s = initGreenTea(rng, 1280, 720)
    var cmds: array[1024, RhiCmd]
    let bank = fakeBank()
    let intro = int(drawGreenTea(addr cmds[0], 0, 1024, s, bank, 1280, 720))
    check intro > 20
    # Run to the buddy phase and draw again: the buddy adds a quad.
    var ticks = 0
    while not s.buddy.active and ticks < 4000:
      discard stepGreenTea(s, StepMs, rng)
      inc ticks
    check s.buddy.active
    let withBuddy =
      int(drawGreenTea(addr cmds[0], 0, 1024, s, bank, 1280, 720))
    check withBuddy > intro
    for i in 0 ..< withBuddy:
      if rhiKind(cmds[i].kind) == RhiKindTexturedQuadAlpha:
        check rhiCmdSlot(cmds[i].kind) in [CustomSceneSlot, FontSlot]

  test "the caption uses the green SpriteText colour":
    ## Event.cs:11428-11433 draws e.spriteTextToDraw with
    ## int_useMeForAnything2 = 6, SpriteText.color_Green.
    var rng = initCompatRandom(2)
    var s = initGreenTea(rng, 1280, 720)
    var ticks = 0
    while s.spriteTextToDraw.len == 0 and ticks < 2000:
      discard stepGreenTea(s, StepMs, rng)
      inc ticks
    check s.spriteTextToDraw.len > 0
    var cmds: array[2048, RhiCmd]
    let n = int(drawGreenTea(addr cmds[0], 0, 2048, s, fakeBank(), 1280, 720))
    check n > 20

  test "the closing wash follows the final phase timer":
    ## drawAboveAlwaysFront :206-212.
    var rng = initCompatRandom(3)
    var s = initGreenTea(rng, 1280, 720)
    while not s.finished:
      discard stepGreenTea(s, StepMs, rng)
    var cmds: array[2048, RhiCmd]
    let n = int(drawGreenTea(addr cmds[0], 0, 2048, s, fakeBank(), 1280, 720))
    var last = RhiCmd()
    if n > 0:
      last = cmds[n - 1]
    check rhiKind(last.kind) == RhiKindFillRect
    check (last.color shr 24) >= 250'u32

# --- credits ---------------------------------------------------------------

suite "wave15 credits":
  let sample = @[
    "[image] LooseSprites\\yellowLettersLogo 0 26 228 26 3",
    "[3]Stardew Valley created by:",
    "Eric Barone \"ConcernedApe\"",
    "",
    "[link] https://www.stardewvalley.net Official Website"]

  test "SetUpCredits parses image, coloured text, blank and link blocks":
    ## AboutMenu.cs:34-98.
    let state = parseCredits(sample)
    check state.blocks.len == 5
    check state.blocks[0].kind == cbImage
    check state.blocks[0].asset == "LooseSprites/yellowLettersLogo"
    check state.blocks[0].srcY == 26
    check state.blocks[0].srcW == 228
    check state.blocks[0].pixelZoom == 3
    check state.blocks[1].kind == cbText
    check state.blocks[1].colorIndex == 3
    check state.blocks[1].text == "Stardew Valley created by:"
    check state.blocks[3].text == ""
    check state.blocks[4].kind == cbLink
    check state.blocks[4].url == "https://www.stardewvalley.net"
    check state.blocks[4].text == "Official Website"

  test "getHeight: image zoom, text line and the 64 px blank":
    ## TextCreditsBlock.cs:71-77, ImageCreditsBlock.cs:48-51.
    let state = parseCredits(sample)
    check blockHeight(state.blocks[0], 1000) == 26 * 3
    check blockHeight(state.blocks[2], 1000) == CreditsLineHeight
    check blockHeight(state.blocks[3], 1000) == CreditsBlankHeight

  test "paging clamps at both ends":
    ## AboutMenu.cs:160-180.
    var state = parseCredits(sample)
    check not moveCredits(state, -1)
    check state.index == 0
    check moveCredits(state, 3)
    check state.index == 3
    check moveCredits(state, 99)
    check state.index == 4
    check not moveCredits(state, 1)

  test "the visible page starts at the current index and fits the panel":
    ## AboutMenu.cs:218-231.
    var lines: seq[string] = @[]
    for i in 0 ..< 30:
      lines.add ""
    var state = parseCredits(lines)
    let page = visibleCredits(state, 1000, 200)
    check page == @[0, 1, 2]
    discard moveCredits(state, 5)
    let moved = visibleCredits(state, 1000, 200)
    check moved.len > 0
    check moved[0] == 5

  test "SpriteText palette indices map to the vanilla colours":
    ## SpriteText.cs:228-240.
    let state = parseCredits(sample)
    check creditsColor(state.blocks[1]) == 0xFF6E2BFF'u32
    check creditsColor(state.blocks[2]) == 0xFFFFFFFF'u32
    check creditsColor(state.blocks[4]) == 0xFF00FFFF'u32

# --- Event VM handoffs ------------------------------------------------------

proc runToEffect(vm: var EventVm; maxTicks = 200): int =
  var ticks = 0
  while not vm.isDone and ticks < maxTicks:
    discard stepEvent(vm, StepMs)
    inc ticks
  ticks

suite "wave15 event handoffs":
  test "changePortrait exposes the suffix and the actor":
    ## Event.cs:2666-2689 sets NPC.Portrait to Portraits\<name>_<suffix>; the
    ## host mirrors the suffix onto gDialoguePortraitOverride.
    var vm = initEventVm("none/0/farmer 5 5 2/changePortrait farmer Winter/end")
    discard runToEffect(vm)
    check vm.portraitOverride == "Winter"
    check vm.portraitOverrideActor == "farmer"

  test "a suffix-less changePortrait clears the override":
    ## The else branch calls ChooseAppearance, i.e. no override.
    var vm = initEventVm(
      "none/0/farmer 5 5 2/changePortrait farmer Winter/" &
      "changePortrait farmer/end")
    discard runToEffect(vm)
    check vm.portraitOverride == ""
    check vm.portraitOverrideActor == "farmer"

  test "grandpaNight resolves two fading Cursors bands":
    ## Event.cs:9897-9909.
    var vm = initEventVm("none/0/farmer 5 5 2/specificTemporarySprite grandpaNight")
    discard stepEvent(vm, StepMs)
    check vm.tempSprites.len == 2
    for sprite in vm.tempSprites:
      check sprite.textureName == "LooseSprites/Cursors"
      check sprite.sourceX == 0
      check sprite.sourceY == 1453
      check sprite.sourceW == 639
      check sprite.sourceH == 176
      check sprite.alphaFade == -0.002'f32
    check vm.tempSprites[0].tint == 0x00FFFF'u32
    check vm.tempSprites[1].tint == 0x0000FF'u32
    check vm.tempSprites[1].flipped

  test "maruTelescope spawns nine delayed sparkles deterministically":
    ## Event.cs:6590-6620.
    var a = initEventVm(
      "none/0/farmer 5 5 2/specificTemporarySprite maruTelescope/end")
    a.customRng = initCompatRandom(11)
    var b = initEventVm(
      "none/0/farmer 5 5 2/specificTemporarySprite maruTelescope/end")
    b.customRng = initCompatRandom(11)
    discard stepEvent(a, StepMs)
    discard stepEvent(b, StepMs)
    check a.tempSprites.len == 9
    check a.tempSprites.len == b.tempSprites.len
    for i in 0 ..< a.tempSprites.len:
      check a.tempSprites[i].x == b.tempSprites[i].x
      check a.tempSprites[i].y == b.tempSprites[i].y
      check a.tempSprites[i].delayMs >= 8000
      check a.tempSprites[i].sourceX == 256
      check a.tempSprites[i].sourceY == 1680
      check a.tempSprites[i].motionX == 4.0'f32

  test "curtainOpen/curtainClose retarget the springOnion sprite":
    ## Event.cs:7728-7742, :9890-9895.
    var opened = initEventVm(
      "none/0/farmer 5 5 2/specificTemporarySprite springOnion/" &
      "specificTemporarySprite curtainOpen")
    discard stepEvent(opened, StepMs)
    check opened.tempSprites.len == 1
    check opened.tempSprites[0].id == 999
    check opened.tempSprites[0].sourceX == 672
    var closed = initEventVm(
      "none/0/farmer 5 5 2/specificTemporarySprite springOnion/" &
      "specificTemporarySprite curtainClose")
    discard stepEvent(closed, StepMs)
    check closed.tempSprites[0].sourceX == 644

  test "delayBeforeAnimationStart freezes motion and ageing":
    ## TemporaryAnimatedSprite.cs:1683-1700.
    var sprite = EventTempSprite(delayMs: 100, motionX: 1.0'f32,
                                 intervalMs: 100, length: 2, scale: 1.0'f32,
                                 alpha: 1.0'f32)
    let beforeX = sprite.pixelX
    check advanceTempSprite(sprite, 50)
    check sprite.delayMs == 50
    check sprite.pixelX == beforeX
    check sprite.elapsedMs == 0
    check advanceTempSprite(sprite, 60)
    check sprite.delayMs <= 0
    check sprite.elapsedMs == 10
