## Wave 18: more specificTemporarySprite ids.
##
## swordswipe (Event.cs:9584-9593) and balloonBirds (Event.cs:9971-9990).

import std/[unittest]

import stardew_ps3/sim/[event_commands, rng]

proc vmRng(): CompatRandom = initCompatRandom(7)

suite "wave18 event specific sprites":
  test "swordswipe is a 4-frame 128x128 animations cell":
    var rng = vmRng()
    let sprites = specificTempSprites("swordswipe", @["specificTemporarySprite",
      "swordswipe", "10", "12"], rng)
    check sprites.len == 1
    let s = sprites[0]
    check s.textureName == "TileSheets/animations"
    check (s.sourceX, s.sourceY, s.sourceW, s.sourceH) == (0, 960, 128, 128)
    check s.intervalMs == 60
    check s.length == 4
    check s.x == 10 and s.y == 12 and s.pixelY == -32
    check s.scale == 1.0'f32

  test "balloonBirds is two drifting Cursors sprites":
    var rng = vmRng()
    let sprites = specificTempSprites("balloonBirds", @["specificTemporarySprite",
      "balloonBirds", "3"], rng)
    check sprites.len == 2
    for s in sprites:
      check s.textureName == "LooseSprites/Cursors"
      check (s.sourceX, s.sourceY, s.sourceW, s.sourceH) == (388, 1894, 24, 22)
      check s.motionX == -3.0'f32
      check s.delayMs == 1500
      check s.totalLoops == 9999
    check sprites[0].x == 48 and sprites[0].y == 15
    check sprites[1].x == 47 and sprites[1].y == 16

  test "unknown ids still produce the raw record":
    var rng = vmRng()
    let sprites = specificTempSprites("notAnId", @["specificTemporarySprite",
      "notAnId"], rng)
    check sprites.len == 1
    check sprites[0].spriteId == "notAnId"
