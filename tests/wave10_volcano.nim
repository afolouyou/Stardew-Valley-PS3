## Wave 10: Volcano Dungeon + Caldera pure core.

import std/[options, sets, strutils, tables, unittest]
import stardew_ps3/sim/[progression, rng, volcano]

const Width = 64
const Height = 64

proc makeLayout(): VolcanoLayout =
  ## A 64x64 room with a wall border, start bottom-left and exit top-right,
  ## one 8x8 set piece, a lava pool and a few switch/spawn markers.
  var colors = newSeq[Rgb](Width * Height)
  for y in 0 ..< Height:
    for x in 0 ..< Width:
      let border = x == 0 or y == 0 or x == Width - 1 or y == Height - 1
      colors[y * Width + x] = if border: (r: 0, g: 0, b: 0)
                             else: (r: 255, g: 255, b: 255)
  colors[50 * Width + 10] = (r: 0, g: 255, b: 0)      # start
  colors[10 * Width + 50] = (r: 255, g: 0, b: 0)      # end
  for y in 20 .. 27:
    for x in 20 .. 27:
      colors[y * Width + x] = (r: 255, g: 255, b: 0)  # set piece
  for x in 40 .. 45:
    colors[40 * Width + x] = (r: 0, g: 0, b: 255)     # lava pool
  colors[30 * Width + 30] = (r: 128, g: 128, b: 128)  # switch
  colors[31 * Width + 31] = (r: 128, g: 128, b: 128)
  colors[32 * Width + 32] = (r: 128, g: 128, b: 128)
  colors[35 * Width + 35] = (r: 0, g: 255, b: 255)    # monster spawn
  colors[36 * Width + 36] = (r: 0, g: 128, b: 255)    # spiker spawn
  decodeLayout(Width, Height, colors)

suite "volcano: level identity and layout choice":
  test "level names round-trip and reject non-levels":
    check volcanoLevelName(0) == "VolcanoDungeon0"
    check volcanoLevelName(9) == "VolcanoDungeon9"
    var level = -1
    check isGeneratedLevel("VolcanoDungeon7", level)
    check level == 7
    check isGeneratedLevel("volcanodungeon12", level)
    check level == 12
    check not isGeneratedLevel("Caldera", level)
    check not isGeneratedLevel("VolcanoDungeonX", level)

  test "special levels pin their layout":
    check rollLayout(0, 123, 0.0, 0.0) == 0
    check rollLayout(5, 123, 0.0, 0.0) == 31
    check rollLayout(9, 123, 0.0, 0.0) == 30

  test "layout roll is deterministic and inside the room range":
    let a = rollLayout(3, 999, 0.0, 0.0)
    let b = rollLayout(3, 999, 0.0, 0.0)
    check a == b
    check a >= 1 and a <= 29

  test "previous layout is removed from the candidates":
    # With previousLayout set, the result can never equal it.
    for level in 1 .. 8:
      if level in [5, 9]:
        continue
      let previous = rollLayout(level, 4242, 0.0, 0.0)
      let next = rollLayout(level, 4242, 0.0, 0.0, previousLayout = previous)
      check next != previous

  test "shortcut layouts only appear when unlocked":
    var sawShortcut = false
    for level in 1 .. 8:
      if level == 5:
        continue
      for seed in 0'i32 .. 40'i32:
        let layout = rollLayout(level, seed, 0.0, 0.0, shortcutUnlocked = true)
        if layout >= VolcanoShortcutLayoutFirst and
           layout <= VolcanoShortcutLayoutLast:
          sawShortcut = true
    check sawShortcut

  test "flip is false on the special layouts":
    check not layoutFlipX(1234, 0)
    check not layoutFlipX(1234, 31)

suite "volcano: lava":
  test "layout decoding finds the markers":
    let layout = makeLayout()
    check layout.startPosition == some((x: 10, y: 50))
    check layout.endPosition == some((x: 50, y: 10))
    check layout.setPieceAreas.len == 1
    check layout.setPieceAreas[0] == VolcanoRect(x: 20, y: 20, w: 8, h: 8)
    check layout.switchPositions.len == 3

  test "lava neighbor masks and blob lookup":
    let layout = makeLayout()
    let blobs = lavaBlobs(layout)
    check blobs.len == 6
    # The middle of the horizontal run has both E and W lava.
    for blob in blobs:
      if blob.x == 42 and blob.y == 40:
        check blob.neighborMask == 12
        check blob.blobTile == some(BlobLookup[12])

  test "cooling is bounds-free state and uses the plain blob table":
    var state = initVolcanoState(1)
    check not state.isCooledLava(5, 5)
    state.coolLava(5, 5)
    check state.isCooledLava(5, 5)
    # Mask 15 must use GetBlobLookup's (2,1), not the lava-pool (4,1).
    for point in [(x: 5, y: 4), (x: 5, y: 6), (x: 4, y: 5), (x: 6, y: 5)]:
      state.coolLava(point.x, point.y)
    check state.cooledBlobTile(5, 5) == some((x: 2, y: 1))
    check LavaBlobLookup[15] == (x: 4, y: 1)

  test "watering can refill rectangles":
    check canRefillWateringCan(5, 27, 29)
    check canRefillWateringCan(5, 30, 32)
    check not canRefillWateringCan(5, 26, 29)
    check canRefillWateringCan(0, 24, 43)
    check canRefillWateringCan(0, 27, 46)
    check not canRefillWateringCan(0, 23, 43)
    check not canRefillWateringCan(1, 24, 43)

  test "watering cools lava except on level 5":
    check wateringCanCoolsLava(1, true, true, false)
    check not wateringCanCoolsLava(5, true, true, false)
    check not wateringCanCoolsLava(1, false, true, false)
    check not wateringCanCoolsLava(1, true, false, false)
    check not wateringCanCoolsLava(1, true, true, true)

suite "volcano: chances":
  test "special and themed levels override the base chances":
    var stone = 0.1
    var monster = 0.01
    var item = 0.001
    var gem = 0.003
    adjustLevelChances(0, 3, stone, monster, item, gem)
    check stone == 0.0 and monster == 0.0 and item == 0.0 and gem == 0.0
    stone = 0.1; monster = 0.01; item = 0.001; gem = 0.003
    adjustLevelChances(1, 32, stone, monster, item, gem)
    check stone == 0.0
    check monster == 0.025
    check abs(item - 0.035) < 1e-12
    stone = 0.1; monster = 0.01; item = 0.001; gem = 0.003
    adjustLevelChances(1, 35, stone, monster, item, gem)
    check stone == 0.0 and item == 0.0
    check abs(monster - 0.02) < 1e-12

  test "monster buff doubles monsters, gem chance always halves":
    var stone = 0.1
    var monster = 0.01
    var item = 0.001
    var gem = 0.004
    adjustLevelChances(1, 1, stone, monster, item, gem, monsterBuff = true)
    check abs(monster - 0.02) < 1e-12
    check abs(gem - 0.002) < 1e-12

suite "volcano: dirt":
  test "dirt stays on floor pixels and is deterministic":
    let layout = makeLayout()
    var rngA = initCompatRandom(77)
    var rngB = initCompatRandom(77)
    let dirtA = generateDirtTiles(layout, rngA, 1)
    let dirtB = generateDirtTiles(layout, rngB, 1)
    check dirtA == dirtB
    for point in dirtA:
      check layout.pixelKindAt(point.x, point.y) == vpFloor

  test "level 5 has no dirt":
    let layout = makeLayout()
    var rng = initCompatRandom(1)
    check generateDirtTiles(layout, rng, 5).len == 0

suite "volcano: entities":
  test "generation is deterministic and inside the map":
    let layout = makeLayout()
    var rngA = initCompatRandom(5152)
    var rngB = initCompatRandom(5152)
    let a = generateEntities(layout, 4, 3, rngA, 0.0, 0.0)
    let b = generateEntities(layout, 4, 3, rngB, 0.0, 0.0)
    check a.objects.len == b.objects.len
    check a.monsters.len == b.monsters.len
    for obj in a.objects:
      check obj.x >= 0 and obj.x < Width
      check obj.y >= 0 and obj.y < Height
      check layout.pixelKindAt(obj.x, obj.y) == vpFloor
    for monster in a.monsters:
      check monster.x >= 0 and monster.x < Width
      check monster.y >= 0 and monster.y < Height

  test "well floor has no stones":
    # adjustLevelChances zeroes stoneChance on level 5.
    let layout = makeLayout()
    var rng = initCompatRandom(9)
    let entities = generateEntities(layout, 5, 31, rng, 0.0, 0.0)
    for obj in entities.objects:
      check obj.kind != vokStone

  test "spiker marker spawns a spiker":
    let layout = makeLayout()
    var rng = initCompatRandom(3)
    let entities = generateEntities(layout, 2, 2, rng, 0.0, 0.0)
    var sawSpiker = false
    for monster in entities.monsters:
      if monster.kind == vmSpiker:
        sawSpiker = true
        check (monster.x, monster.y) == (36, 36)
    check sawSpiker

suite "volcano: chests":
  test "normal and rare loot tables are deterministic":
    var rngA = initCompatRandom(123)
    var rngB = initCompatRandom(123)
    check populateVolcanoChest(rngA, false) == populateVolcanoChest(rngB, false)
    var rngC = initCompatRandom(123)
    var rngD = initCompatRandom(123)
    check populateVolcanoChest(rngC, true) == populateVolcanoChest(rngD, true)

  test "chests always produce at least one item":
    for seed in 0'i32 .. 30'i32:
      var rng = initCompatRandom(seed)
      check populateVolcanoChest(rng, false).len >= 1
      var rng2 = initCompatRandom(seed)
      check populateVolcanoChest(rng2, true).len >= 1

  test "spawnChest is deterministic and level 9 is rarer":
    var rareAt9 = 0
    var rareAt1 = 0
    for seed in 0'i32 .. 99'i32:
      var rng9 = initCompatRandom(seed)
      if spawnVolcanoChest(rng9, 9, 0.0, 0.0).rare: inc rareAt9
      var rng1 = initCompatRandom(seed)
      if spawnVolcanoChest(rng1, 1, 0.0, 0.0).rare: inc rareAt1
    check rareAt9 > rareAt1

suite "volcano: dwarf gates":
  test "gate switch counts follow the constructor clamp":
    let switches = @[(x: 1, y: 1), (x: 2, y: 2), (x: 3, y: 3), (x: 4, y: 4)]
    var rng = initCompatRandom(50)
    let gate = createDwarfGate(rng, 0, (x: 10, y: 10), switches, false)
    check gate.switches.len >= 1 and gate.switches.len <= 3
    var rng2 = initCompatRandom(50)
    let sideGate = createDwarfGate(rng2, 2, (x: 10, y: 10), switches, false)
    check sideGate.switches.len == 1

  test "monster levels press every switch":
    let switches = @[(x: 1, y: 1), (x: 2, y: 2), (x: 3, y: 3), (x: 4, y: 4)]
    var rng = initCompatRandom(50)
    let gate = createDwarfGate(rng, 0, (x: 10, y: 10), switches, true)
    check gate.switches.len == 3

  test "pressing every switch opens the gate":
    var rng = initCompatRandom(50)
    var gate = createDwarfGate(rng, 0, (x: 10, y: 10),
                               @[(x: 1, y: 1), (x: 2, y: 2)], false)
    check not gate.opened
    for switch in gate.switches:
      discard pressDwarfSwitch(gate, switch)
    check gate.opened
    # A repeated press is ignored.
    check not pressDwarfSwitch(gate, gate.switches[0])

suite "volcano: shops and Caldera":
  test "the dwarf counter needs the translation guide":
    check volcanoShopForTile(77, true) == some("VolcanoShop")
    check volcanoShopForTile(77, false).isNone
    check volcanoShopForTile(76, true).isNone

  test "Caldera forge tiles open the forge":
    for tile in CalderaForgeTiles:
      check calderaTileAction(tile, (x: 22, y: 21), MailState()) == caForge
    check calderaTileAction(999, (x: 22, y: 21), MailState()) == caNone

  test "Caldera chest and CA mask are mail-gated":
    check calderaTileAction(0, CalderaChestTile, MailState()) == caChest
    var mail = MailState(received: @[MailCalderaTreasure])
    check calderaTileAction(0, CalderaChestTile, mail) == caNone
    var eternal = MailState(received: @[MailFarmEternal])
    check calderaTileAction(0, CalderaMaskTile, eternal) == caMask
    eternal.received.add MailGotCAMask
    check calderaTileAction(0, CalderaMaskTile, eternal) == caNone

  test "Caldera entry and day update queue their mail":
    var mail = MailState()
    calderaOnEnter(mail)
    check mail.hasOrWillReceiveMail(MailReachedCaldera)
    calderaOnEnter(mail) # idempotent
    var queued = 0
    for entry in mail.forTomorrow:
      if entry.contains(MailReachedCaldera): inc queued
    check queued == 1
    calderaDayUpdate(mail, visited = true)
    check mail.hasOrWillReceiveMail(MailVolcanoShortcutUnlocked)

suite "volcano: full floor":
  test "contents are deterministic and stay in the command budget":
    let layout = makeLayout()
    let a = generateVolcanoContents(layout, 3, 2024, averageDailyLuck = 0.05)
    let b = generateVolcanoContents(layout, 3, 2024, averageDailyLuck = 0.05)
    check a.state.layoutIndex == b.state.layoutIndex
    check a.dirt == b.dirt
    check a.entities.objects.len == b.entities.objects.len
    check a.state.level == 3
    let stats = volcanoDrawStats(a)
    check stats.totalQuads > 0
    # The PS3 frame budget is 8192 commands; a real floor must stay well
    # below it. The mask here is a whole 64x64 room, the worst case shape.
    check stats.totalQuads < 8192

  test "special levels use their fixed layout":
    let layout = makeLayout()
    check generateVolcanoContents(layout, 0, 1).state.layoutIndex == 0
    check generateVolcanoContents(layout, 5, 1).state.layoutIndex == 31
    check generateVolcanoContents(layout, 9, 1).state.layoutIndex == 30

  test "set pieces at least 8x8 get a chest":
    let layout = makeLayout()
    let floor = generateVolcanoContents(layout, 4, 8)
    check floor.chests.len == 1
    check floor.chests[0].x == 24
    check floor.chests[0].y == 24
