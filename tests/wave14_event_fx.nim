## Wave 14 events lane: real TemporaryAnimatedSprite state, scene shake,
## specific temporary sprites and the remaining `end` behaviors.
##
## Pure host tests: no PS3 toolchain, renderer or game assets required.

import std/[options, strutils, unittest]

import stardew_ps3/sim/[event_commands, event_script]
import stardew_ps3/render/[event_overlay, slots]

proc newVm(script: string): EventVm =
  initEventVm("none/-1000 -1000/farmer 1 1 2/" & script,
              farmerTileX = 1, farmerTileY = 1)

proc newVmWith(actor: string, script: string): EventVm =
  initEventVm("none/-1000 -1000/farmer 1 1 2 " & actor & " 3 3 2/" & script,
              farmerTileX = 1, farmerTileY = 1)

suite "wave14 TemporaryAnimatedSprite":
  test "long form keeps texture/rect/timing/scale (Event.cs:1180-1256)":
    var vm = newVm("temporaryAnimatedSprite LooseSprites\\Cursors 211 428 7 6 " &
                   "2000 1 0 5 6 false false 1 0.01 1 0 0 0")
    let effects = vm.stepEvent(16)
    check vm.tempSprites.len == 1
    let sprite = vm.tempSprites[0]
    check sprite.textureName == "LooseSprites/Cursors"
    check (sprite.sourceX, sprite.sourceY, sprite.sourceW, sprite.sourceH) ==
      (211, 428, 7, 6)
    check (sprite.x, sprite.y) == (5, 6)
    check sprite.intervalMs == 2000
    check sprite.length == 1
    check abs(sprite.scale - 4.0'f32) < 0.001'f32
    check abs(sprite.alphaFade - 0.01'f32) < 0.001'f32
    var saw = false
    for effect in effects:
      if effect.kind == efTemporarySprite and
         effect.text == "LooseSprites/Cursors":
        saw = true
    check saw

  test "ping_pong bounces over 2*(length-1) (TemporaryAnimatedSprite.cs:1860)":
    var sprite = EventTempSprite(length: 4, intervalMs: 100, pingPong: true,
                                 pingPongMotion: 1)
    check sprite.tempSpriteFrame() == 0
    sprite.elapsedMs = 100
    check sprite.tempSpriteFrame() == 1
    sprite.elapsedMs = 300
    check sprite.tempSpriteFrame() == 3
    sprite.elapsedMs = 400
    check sprite.tempSpriteFrame() == 2
    sprite.elapsedMs = 600
    check sprite.tempSpriteFrame() == 0

  test "non-ping-pong wraps every length":
    var sprite = EventTempSprite(length: 3, intervalMs: 100)
    sprite.elapsedMs = 250
    check sprite.tempSpriteFrame() == 2
    sprite.elapsedMs = 300
    check sprite.tempSpriteFrame() == 0

  test "source rect walks X for row sprites, explicit rect for long form":
    var row = EventTempSprite(row: 2, length: 4, intervalMs: 100)
    row.elapsedMs = 100
    check row.tempSpriteSourceRect(64, 64) == (64, 128, 64, 64)
    var explicit = EventTempSprite(sourceX: 211, sourceY: 428, sourceW: 7,
                                   sourceH: 6, length: 1)
    check explicit.tempSpriteSourceRect(64, 64) == (211, 428, 7, 6)

  test "alpha fade unloads a sprite":
    var sprite = EventTempSprite(scale: 1, alpha: 1, alphaFade: 0.25)
    check sprite.advanceTempSprite(16)
    check sprite.alpha < 1.0'f32
    discard sprite.advanceTempSprite(64)
    check not sprite.advanceTempSprite(16)

  test "motion moves the pixel offset per 16 ms":
    var sprite = EventTempSprite(scale: 1, alpha: 1, motionY: -0.5)
    discard sprite.advanceTempSprite(32)
    check sprite.pixelY == -1

suite "wave14 specific temporary sprites":
  test "heart resolves the Cursors sprite (Event.cs:10624-10632)":
    var vm = newVm("specificTemporarySprite heart 5 6")
    discard vm.stepEvent(16)
    check vm.tempSprites.len == 1
    let sprite = vm.tempSprites[0]
    check sprite.spriteId == "heart"
    check sprite.textureName == "LooseSprites/Cursors"
    check (sprite.sourceX, sprite.sourceY, sprite.sourceW, sprite.sourceH) ==
      (211, 428, 7, 6)
    check (sprite.pixelX, sprite.pixelY) == (-16, -16)
    check abs(sprite.scale - 4.0'f32) < 0.001'f32
    check abs(sprite.motionY - (-0.5'f32)) < 0.001'f32

  test "staticSprite keeps its rect/id and removeSprite drops it by id " &
       "(Event.cs:9810-9850)":
    var vm = newVm("specificTemporarySprite staticSprite LooseSprites\\Cursors " &
                   "10 20 30 40 5 6 777 0.5/pause 500/" &
                   "specificTemporarySprite removeSprite 777")
    discard vm.stepEvent(16)
    check vm.tempSprites.len == 1
    let sprite = vm.tempSprites[0]
    check sprite.id == 777
    check (sprite.sourceX, sprite.sourceY, sprite.sourceW, sprite.sourceH) ==
      (10, 20, 30, 40)
    check (sprite.x, sprite.y) == (5, 6)
    check abs(sprite.layerDepth - 0.5'f32) < 0.001'f32
    discard vm.stepEvent(500)
    check vm.tempSprites.len == 0

  test "unknown ids stay as one raw record until removeTemporarySprites":
    var vm = newVm("specificTemporarySprite unhandledId 2 3/pause 500/" &
                   "removeTemporarySprites")
    discard vm.stepEvent(16)
    check vm.tempSprites.len == 1
    check vm.tempSprites[0].spriteId == "unhandledId"
    discard vm.stepEvent(500)
    check vm.tempSprites.len == 0

suite "wave14 scene shake":
  test "sceneShakeOffset mirrors the actor shake and decays":
    var vm = newVmWith("Haley", "shake Haley 500/pause 5000")
    discard vm.stepEvent(16)
    check vm.sceneShakeOffset() == vm.shakeOffset()
    check vm.sceneShakeOffset() != (0, 0)
    discard vm.stepEvent(600)
    check vm.sceneShakeOffset() == (0, 0)

suite "wave14 remaining end behaviors":
  test "parseEndBehavior maps Maru1 and Leo (Event.cs:4486-4700)":
    check parseEventCommand("end Maru1").parseEndBehavior.kind == ebMaru1
    check parseEventCommand("end Leo").parseEndBehavior.kind == ebLeo

  test "dialogueWarpOut warps after the line closes (Event.cs:4606-4620)":
    var vm = newVmWith("Emily", """end dialogueWarpOut Emily "See you!"""")
    discard vm.stepEvent(16)
    check vm.phase == epWaitingDialogue
    vm.closeDialogue()
    check vm.phase == epAwaitingEnd
    var sawWarp = false
    for effect in vm.stepEvent(16):
      if effect.kind == efWarpOut:
        sawWarp = true
    check sawWarp

  test "plain dialogue does not warp after closing":
    var vm = newVmWith("Emily", """end dialogue Emily "Bye"""")
    discard vm.stepEvent(16)
    vm.closeDialogue()
    var sawWarp = false
    for effect in vm.stepEvent(16):
      if effect.kind == efWarpOut:
        sawWarp = true
    check not sawWarp

  test "beginGame and credits reach the host as end effects":
    var beginVm = newVm("end beginGame")
    var beginArgs = ""
    for effect in beginVm.stepEvent(16):
      if effect.kind == efEnd:
        beginArgs = effect.text
    check beginArgs.startsWith("beginGame")
    var creditsVm = newVm("end credits")
    var creditsArgs = ""
    for effect in creditsVm.stepEvent(16):
      if effect.kind == efEnd:
        creditsArgs = effect.text
    check creditsArgs.startsWith("credits")

suite "wave14 temp sprite drawing":
  test "a bound sheet emits a scaled quad with alpha and flip":
    var sprite = EventTempSprite(textureName: "LooseSprites/Cursors", x: 5, y: 6,
                                 pixelX: -16, pixelY: -16, sourceX: 211,
                                 sourceY: 428, sourceW: 7, sourceH: 6,
                                 length: 1, scale: 4, alpha: 0.5, flipped: true)
    let quads = tempSpriteQuads(
      EventOverlayView(tempSprites: @[sprite],
        tempTextures: @[TempSpriteTexture(name: "LooseSprites/Cursors", slot: 9,
                                          width: 640, height: 2048)]),
      cameraX = 100, cameraY = 50)
    check quads.len == 1
    let quad = quads[0]
    check quad.slot == 9
    check (quad.dstX, quad.dstY) == (5 * 64 - 16 - 100, 6 * 64 - 16 - 50)
    check (quad.dstW, quad.dstH) == (28, 24)
    check quad.srcX == 211
    check quad.flipX
    check quad.alpha == 128'u8

  test "an unbound sheet is skipped":
    let sprite = EventTempSprite(textureName: "TileSheets/animations",
                                 length: 1, scale: 1, alpha: 1)
    let quads = tempSpriteQuads(
      EventOverlayView(tempSprites: @[sprite], tempTextures: @[]),
      cameraX = 0, cameraY = 0)
    check quads.len == 0

suite "wave14 event sprite sheet slot":
  test "prefers 14 when no cutscene or festival portrait owns it":
    check eventSpriteSlot(cutsceneOpen = false, festival = true, menuOpen = true,
      rainPass = true, buffIcons = true,
      dialoguePortraitSlot = -1) == DialogueFestivalPortraitSlot

  test "falls to 13 for a non-festival event without a portrait":
    check eventSpriteSlot(cutsceneOpen = true, festival = false,
      menuOpen = false, rainPass = true, buffIcons = true,
      dialoguePortraitSlot = -1) == ShopPortraitSlot

  test "a non-festival portrait blocks 13, leaving 12 when idle":
    check eventSpriteSlot(cutsceneOpen = true, festival = false,
      menuOpen = false, rainPass = false, buffIcons = false,
      dialoguePortraitSlot = ShopPortraitSlot) == MenuChromeSlot

  test "festival NPC atlas and portrait leave only 12 when idle":
    check eventSpriteSlot(cutsceneOpen = true, festival = true,
      menuOpen = false, rainPass = false, buffIcons = false,
      dialoguePortraitSlot = DialogueFestivalPortraitSlot) == MenuChromeSlot

  test "no slot when every owner is active":
    check eventSpriteSlot(cutsceneOpen = true, festival = true,
      menuOpen = true, rainPass = true, buffIcons = true,
      dialoguePortraitSlot = DialogueFestivalPortraitSlot) == -1

  test "animation sheet dims are 64x64 cells of TileSheets/animations":
    ## Staged dump: 640x3328 (10 columns x 52 rows), each cell 64x64 like the
    ## TemporaryAnimatedSprite row constructor (TemporaryAnimatedSprite.cs:603-620).
    let sprite = EventTempSprite(row: 3, length: 4, intervalMs: 100)
    check sprite.tempSpriteSourceRect(64, 64) == (0, 192, 64, 64)
