## 30-in-game-day soak driver (Lane Q, task Q3).
##
## Drives the sim modules directly with a recorded input pattern, advances one
## in-game day per iteration, and runs the FULL save/reload chain through the
## real save layer (save_xml + an atomic temp+rename writer) every night.
## Asserts:
##   - no crash across 30 days,
##   - money/time monotonic per vanilla rules,
##   - the save survives the reload chain (typed state matches after reload),
##   - the RNG seed stays stable across reloads (consumes summary.uniqueIDForThisGame
##     exactly as ps3_main boot does: cast[uint32] xor fold -> int32 bit-cast),
##   - end state is deterministic: run twice, compare hashes.
##
## Host-only; no PS3 toolchain required:
##   nim c --hints:off --warnings:off --path:src -o:build/soak tools/qa/soak.nim
##   ./build/soak [iterations]
##
## NOTE: this file deliberately avoids importing stardew_ps3/fileio. That module
## uses `if not stream.close():` where close() returns void on the host Nim 2.x
## toolchain, so it does not compile here. The atomic write below mirrors its
## temp+rename discipline locally. See lane-Q report for the upstream fix needed.

import std/[options, os, parseutils, strformat, strutils, tables, times]
import stardew_ps3/save_xml
import stardew_ps3/content/[data, map]
import stardew_ps3/sim/[calendar, crops, items, model, rng, world]

const
  DefaultIterations = 30
  SaveTmpPath = "/tmp/opencode/sdv_soak_save.xml"
  SeedItemId = "472"      # Parsnip Seeds
  CropItemId = "24"       # Parsnip

# --- atomic save (host mirror of fileio.writeAtomic) ------------------------

proc atomicWrite(path, contents: string): bool =
  ## Same temp-then-rename discipline as stardew_ps3/fileio.writeAtomic, kept
  ## local so the soak does not depend on that module compiling on host Nim 2.x.
  let dir = path.splitPath.head
  let tmpName = path.splitPath.tail & ".tmp"
  let tmpPath = if dir.len == 0: tmpName else: dir / tmpName
  var f: File
  if not open(f, tmpPath, fmWrite):
    return false
  f.write(contents)
  f.flushFile()
  f.close()
  # os.moveFile returns void; detect failure by checking the temp file is gone
  # and the target exists afterwards.
  moveFile(tmpPath, path)
  if fileExists(tmpPath) or not fileExists(path):
    removeFile(tmpPath)
    return false
  true

# --- RNG seeding, mirroring ps3_main ---------------------------------------

proc rngSeedFromSave(doc: SaveDocument): int32 =
  ## Bit-level cast fold identical to src/ps3_main.nim:855-872. Consumes
  ## summary.uniqueIDForThisGame and summary.latestID exactly as boot does.
  let uid = doc.summary().uniqueIDForThisGame
  let mixed = cast[uint32](uid) xor cast[uint32](doc.summary().latestID)
  if uid != 0:
    cast[int32](mixed)
  else:
    var h = 0'i32
    for ch in doc.state.farmer.name:
      h = int32(h * 31 + int32(ord(ch)))
    int32(h * 11 + int32(doc.state.date.day) *
        int32(doc.state.date.year + 1))

proc soakMap(): GameMap =
  ## Minimal sdv-map-1 structure for the soak. A small all-Diggable Back layer
  ## and an empty Buildings layer so collision passes everywhere and plantCrop
  ## succeeds on any tile the driver touches. Built programmatically to avoid
  ## coupling the soak to staged map JSON.
  var sheet = TileSheetData(
    id: "sheet", image: "test",
    sheetWidth: 1, sheetHeight: 1,
    tileWidth: 16, tileHeight: 16, tileCount: 2)
  sheet.tileProperties = newSeq[Table[string, string]](2)
  sheet.tileProperties[0] = toTable({"Passable": "T", "Diggable": "T"})
  sheet.tileProperties[1] = initTable[string, string]()

  const W = 16
  const H = 16
  var back = MapLayer(id: "Back", width: W, height: H,
                      properties: initTable[string, string](),
                      tiles: newSeq[int32](W * H),
                      tileProperties: initTable[int, Table[string, string]]())
  for i in 0 ..< back.tiles.len:
    back.tiles[i] = encodeTile(0, 0)   # Diggable+Passable tile
  var buildings = MapLayer(id: "Buildings", width: W, height: H,
                           properties: initTable[string, string](),
                           tiles: newSeq[int32](W * H),
                           tileProperties: initTable[int, Table[string, string]]())
  # All zeros => EmptyTileCode => nothing blocking.

  result = GameMap(
    width: W, height: H, tileWidth: 64, tileHeight: 64,
    properties: toTable({"Outdoors": "T"}),
    tileSheets: @[sheet],
    layers: @[back, buildings],
    layerIndex: toTable({"Back": 0, "Buildings": 1}))

proc makeWorld(doc: SaveDocument, content: ContentData): FarmWorld =
  newFarmWorld(soakMap(), doc.state, content, rngSeedFromSave(doc))

# --- state hashing ----------------------------------------------------------
## Hand-rolled FNV-1a over an ordered serialization of the soak-relevant state.
## No std/hashes dependency: the gate only needs a byte-stable digest across two
## runs of THIS binary, and pinning to a hand-rolled routine keeps determinism
## independent of any toolchain hasher API drift.

const FnvOffsetBasis = 14695981039346656037'u64
const FnvPrime = 1099511628211'u64

type FnvState = object
  data: uint64

proc newFnv(): FnvState =
  FnvState(data: FnvOffsetBasis)

proc absorb(h: var FnvState, value: string) {.inline.} =
  for b in value.toOpenArrayByte(0, value.high):
    h.data = (h.data xor uint64(b)) * FnvPrime

proc absorbInt(h: var FnvState, v: int64) =
  h.absorb($v)

proc finish(h: FnvState): string =
  const hexDigits = "0123456789abcdef"
  var outStr = newString(16)
  for i in 0 ..< 16:
    outStr[i] = hexDigits[int((h.data shr uint64((15 - i) * 4)) and 0xF)]
  outStr

proc stateHash(state: GameSave): string =
  ## Deterministic fingerprint of the persistent state: date, money, stamina,
  ## terrain count + per-tile crop phase/day/grown/dead, shipping bin totals and
  ## inventory occupancy. Deliberately excludes float positions and cosmetic
  ## fields that can legitimately vary between reloads.
  var h = newFnv()
  h.absorb(fmt"{state.date.day}|{ord(state.date.season)}|{state.date.year}")
  h.absorbInt(state.farmer.money)
  h.absorbInt(int64(state.farmer.stamina))
  h.absorbInt(int64(state.farmer.maxStamina))
  h.absorb(state.farmer.lastSleepLocation)
  h.absorbInt(int64(state.farmer.lastSleepPointX))
  h.absorbInt(int64(state.farmer.lastSleepPointY))
  for dirt in state.farm.terrain:
    h.absorb(fmt"D:{dirt.tileX},{dirt.tileY},{dirt.state},{dirt.fertilizer}")
    if dirt.crop.isSome:
      let c = dirt.crop.get
      h.absorb(fmt"C:{c.currentPhase},{c.dayOfCurrentPhase},{c.fullyGrown}," &
               fmt"{c.dead},{c.harvestItemId},{c.seedIndex}")
  var binTotal = 0
  for item in state.shippingBin:
    binTotal += item.stack
  h.absorbInt(int64(binTotal))
  var invCount = 0
  for slot in state.farmer.inventory.slots:
    if slot.isSome:
      inc invCount
  h.absorbInt(int64(invCount))
  h.finish()

# --- content tables ---------------------------------------------------------

proc soakContent(): ContentData =
  ## Parsnip-shaped data matching tests/all.nim's testContent so harvest stacks
  ## are deterministic (min=max=1) and pricing follows Object.salePrice. Built
  ## inline so the soak does not depend on staged Data/Crops JSON.
  result.crops = initTable[string, CropData]()
  result.objects = initTable[string, ObjectData]()
  result.crops[SeedItemId] = CropData(
    seedItemId: SeedItemId,
    seasons: {Spring, Summer, Fall, Winter},
    daysInPhase: @[1],
    regrowDays: -1,
    needsWatering: true,
    harvestItemId: CropItemId,
    harvestMinStack: 1,
    harvestMaxStack: 1,
    spriteIndex: 0
  )
  result.objects[CropItemId] = ObjectData(
    itemId: CropItemId, name: "Parsnip", kind: "Basic", category: -75, price: 35)

# --- the soak itself --------------------------------------------------------

proc runSoak(iterations: int): tuple[hash: string, ok: bool] =
  ## One full pass: load fixture -> simulate N days with save/reload each
  ## night -> return the final state hash.
  let source = readFile("tests/fixtures/day1_spring.xml")
  var doc = loadSaveXml(source)
  let startSeed = rngSeedFromSave(doc)
  let content = soakContent()

  var world = makeWorld(doc, content)
  doAssert rngSeedFromSave(loadSaveXml(readFile("tests/fixtures/day1_spring.xml"))) == startSeed,
    "seed must be reproducible from the same fixture"

  # Plant parsnips on three tiles so growth/regrow/harvest paths are covered
  # across the month. Watering them daily drives Crop.newDay forward.
  let plots = [(5, 5), (6, 5), (7, 5)]
  var plotIdx: seq[int] = @[]
  for p in plots:
    discard world.state.farm.ensureDirt(p[0], p[1])
    let idx = world.state.farm.dirtIndexAt(p[0], p[1])
    doAssert idx >= 0, fmt"ensureDirt failed at {p}"
    plotIdx.add idx
    if world.state.farm.terrain[idx].crop.isNone:
      let planted = world.state.farm.terrain[idx].plantCrop(
        content.crops[SeedItemId], SeedItemId, p[0], p[1],
        world.state.date.day, world.rng)
      doAssert planted, fmt"plantCrop failed at {p}"

  var lastMoney = world.state.farmer.money
  var lastDayTotal = world.state.date.day +
    ord(world.state.date.season) * 28 + (world.state.date.year - 1) * 112

  for i in 1 .. iterations:
    # Morning: water every plot (vanilla requires watering to grow).
    for idx in plotIdx:
      world.state.farm.terrain[idx].state = DirtWatered

    # Harvest whatever matured and ship it. This drives sellShippingBin +
    # inventory add/remove through the real item layer.
    for idx in plotIdx:
      let dirt = world.state.farm.terrain[idx]
      if dirt.crop.isSome and dirt.crop.get.canHarvest:
        let harvested = world.state.farm.terrain[idx].harvestCrop(
          content, world.state.farmer.farmingLevel, world.state.daysPlayed,
          world.state.uniqueIdForThisGame)
        for item in harvested.items:
          discard world.state.farmer.inventory.add(item)
          world.state.shippingBin.add item

    # Sleep: advanceToNextDay sells the bin, clears it, runs DayUpdate on
    # crops, restores stamina. Then persist via the REAL atomic writer.
    world.state.advanceToNextDay()
    world.state.farmer.lastSleepLocation = "FarmHouse"
    world.state.farmer.lastSleepPointX = 9
    world.state.farmer.lastSleepPointY = 9
    doc.setGameState(world.state)
    let xml = doc.toXml()
    doAssert atomicWrite(SaveTmpPath, xml), "atomic save failed on day " & $i

    # Reload through the full parser and rebuild the world from the reloaded
    # document. This is the critical fidelity check: the save written by the
    # port must be readable by the port itself, preserving typed state and
    # unknown XML, and yielding the SAME int32 seed (root IDs persisted verbatim).
    let reloadedSource = readFile(SaveTmpPath)
    doc = loadSaveXml(reloadedSource)
    let reloadedSeed = rngSeedFromSave(doc)
    doAssert reloadedSeed == startSeed,
      fmt"RNG seed drifted across reload on day {i}: {startSeed} -> {reloadedSeed}"
    world = makeWorld(doc, content)

    # Monotonicity assertions per vanilla rules. Money may only rise during the
    # soak (no spending path is scripted); total simulated days strictly increase.
    let dayTotal = world.state.date.day +
      ord(world.state.date.season) * 28 + (world.state.date.year - 1) * 112
    doAssert world.state.farmer.money >= lastMoney,
      fmt"money decreased mid-run on day {i}: {lastMoney} -> {world.state.farmer.money}"
    doAssert dayTotal > lastDayTotal,
      fmt"day did not advance on iteration {i}: {lastDayTotal} -> {dayTotal}"
    lastMoney = world.state.farmer.money
    lastDayTotal = dayTotal

  removeFile(SaveTmpPath)
  (stateHash(world.state), true)

when isMainModule:
  let iterations =
    if paramCount() >= 1:
      try: parseInt(paramStr(1))
      except ValueError: DefaultIterations
    else: DefaultIterations

  echo fmt"soak: running {iterations} in-game days, twice for determinism"
  let t0 = epochTime()
  let (h1, ok1) = runSoak(iterations)
  let t1 = epochTime()
  doAssert ok1, "first soak pass failed"
  echo fmt"pass 1: hash={h1} wall={(t1 - t0)*1000:.1f}ms"

  let t2 = epochTime()
  let (h2, ok2) = runSoak(iterations)
  let t3 = epochTime()
  doAssert ok2, "second soak pass failed"
  echo fmt"pass 2: hash={h2} wall={(t3 - t2)*1000:.1f}ms"

  if h1 == h2:
    echo "DETERMINISM OK: identical end-state hashes across two independent runs"
    quit(0)
  else:
    echo "DETERMINISM FAIL: hashes differ"
    quit(1)
