## Save-slot storage on the install root: one folder per save, vanilla-style.
##
## Layout (all under the directory holding save.xml):
##
##   saves/slot1/save.xml        full save document (same format as before)
##   saves/slot1/info.txt        small listing metadata (name, farm, date, ...)
##   saves/slot2/...
##
## Why fixed numeric slots instead of readdir: the PS3 runtime deliberately
## avoids std/os (fileio.nim explains the newlib/posix_fadvise problem), and a
## directory scan would need opendir/readdir bindings. Slot folders are probed
## with the same fileExists check the old single save used, so discovery is
## bounded at MaxSaveSlots and needs no new syscall. Vanilla keeps one folder
## per save and a SaveGameInfo file (LoadGameMenu.cs:441-526); this is the
## same shape with a text metadata file the big-endian PPU can read cheaply.
##
## Migration: a pre-multi-save install has <root>/save.xml. If the saves folder
## is empty, `migrateLegacySave` moves that file into slot1 (rename, no 3.7 MB
## copy at boot) and writes its metadata. If the move fails the caller keeps
## using the legacy path, so nothing is ever lost.

import std/strutils
import ./fileio

const
  SavesFolderName* = "saves"
  MaxSaveSlots* = 8
  SlotSaveFileName* = "save.xml"
  SlotInfoFileName* = "info.txt"
  ## Last used slot, so the next boot resumes the save the player left, not
  ## whichever folder happens to be first.
  ActiveSlotFileName* = "active.txt"

type
  SaveSlotMeta* = object
    ## Listing data only. The full document stays in save.xml and is parsed
    ## by loadSaveXml when the slot is actually loaded.
    slot*: int
    farmerName*: string
    farmName*: string
    season*: string
    day*: int
    year*: int
    money*: int64
    gameVersion*: string
    uniqueId*: uint64

proc savesRoot*(installRoot: string): string =
  installRoot & "/" & SavesFolderName

proc parseIntOrZero(text: string): int =
  try: parseInt(text.strip)
  except ValueError: 0

proc parseInt64OrZero(text: string): int64 =
  try: int64(parseBiggestInt(text.strip))
  except ValueError: 0'i64

proc parseUIntOrZero(text: string): uint64 =
  try: parseUInt(text.strip)
  except ValueError: 0'u64

proc slotDir*(installRoot: string, slot: int): string =
  savesRoot(installRoot) & "/slot" & $slot

proc slotSavePath*(installRoot: string, slot: int): string =
  slotDir(installRoot, slot) & "/" & SlotSaveFileName

proc slotInfoPath*(installRoot: string, slot: int): string =
  slotDir(installRoot, slot) & "/" & SlotInfoFileName

proc ensureSavesRoot*(installRoot: string): bool =
  ## Two mkdirs: the saves folder and nothing else. Slot folders are created
  ## by ensureSlotDir when a save is actually written.
  discard createDirPath(savesRoot(installRoot))
  true

proc activeSlotPath*(installRoot: string): string =
  savesRoot(installRoot) & "/" & ActiveSlotFileName

proc readActiveSlot*(installRoot: string): int =
  ## 0 when never written or unreadable.
  parseIntOrZero(readTextFile(activeSlotPath(installRoot)))

proc writeActiveSlot*(installRoot: string, slot: int): bool =
  if slot <= 0:
    return false
  discard ensureSavesRoot(installRoot)
  writeTextFile(activeSlotPath(installRoot), $slot)

proc ensureSlotDir*(installRoot: string, slot: int): bool =
  if slot < 1 or slot > MaxSaveSlots:
    return false
  discard ensureSavesRoot(installRoot)
  discard createDirPath(slotDir(installRoot, slot))
  true

proc saveSlotExists*(installRoot: string, slot: int): bool =
  slot >= 1 and slot <= MaxSaveSlots and
    pathExists(slotSavePath(installRoot, slot))

proc listSaveSlots*(installRoot: string): seq[int] =
  ## Occupied slot ids in ascending order. Bounded probe, no directory scan.
  for slot in 1 .. MaxSaveSlots:
    if saveSlotExists(installRoot, slot):
      result.add slot

proc findFreeSlot*(installRoot: string): int =
  ## First empty slot, or 0 when all MaxSaveSlots are full.
  for slot in 1 .. MaxSaveSlots:
    if not saveSlotExists(installRoot, slot):
      return slot

proc writeSlotMeta*(installRoot: string, slot: int, meta: SaveSlotMeta): bool =
  ## info.txt is a flat key=value file: one short line per field, parsed by
  ## readSlotMeta. Written after the save itself so a half-written pair is
  ## detected by the missing save.xml, never the other way round.
  if not ensureSlotDir(installRoot, slot):
    return false
  var text = ""
  text.add "slot=" & $slot & "\n"
  text.add "name=" & meta.farmerName.replace("\n", " ") & "\n"
  text.add "farm=" & meta.farmName.replace("\n", " ") & "\n"
  text.add "season=" & meta.season & "\n"
  text.add "day=" & $meta.day & "\n"
  text.add "year=" & $meta.year & "\n"
  text.add "money=" & $meta.money & "\n"
  text.add "version=" & meta.gameVersion & "\n"
  text.add "uid=" & $meta.uniqueId & "\n"
  writeTextFile(slotInfoPath(installRoot, slot), text)

proc readSlotMeta*(installRoot: string, slot: int): SaveSlotMeta =
  ## Missing/garbled info.txt leaves the defaults plus the slot id; the Load
  ## menu then shows a placeholder row instead of hiding the save.
  result.slot = slot
  let text = readTextFile(slotInfoPath(installRoot, slot))
  if text.len == 0:
    return
  for line in text.splitLines():
    let eq = line.find('=')
    if eq <= 0:
      continue
    let key = line[0 ..< eq]
    let value = line[eq + 1 .. ^1]
    case key
    of "name": result.farmerName = value
    of "farm": result.farmName = value
    of "season": result.season = value
    of "day": result.day = parseIntOrZero(value)
    of "year": result.year = parseIntOrZero(value)
    of "money": result.money = parseInt64OrZero(value)
    of "version": result.gameVersion = value
    of "uid": result.uniqueId = parseUIntOrZero(value)
    else: discard

proc deleteSaveSlot*(installRoot: string, slot: int): bool =
  ## Remove the two files we own and then the folder. Unknown extra files keep
  ## the folder alive (rmdir fails), which is deliberate: never delete what we
  ## did not write.
  if slot < 1 or slot > MaxSaveSlots:
    return false
  let dir = slotDir(installRoot, slot)
  discard removeFilePath(slotSavePath(installRoot, slot))
  discard removeFilePath(slotInfoPath(installRoot, slot))
  discard removeFilePath(slotSavePath(installRoot, slot) & ".tmp")
  discard removeFilePath(slotSavePath(installRoot, slot) & "_old")
  removeDirPath(dir) or not pathExists(slotSavePath(installRoot, slot))

proc migrateLegacySave*(installRoot, legacyPath: string,
                        meta: SaveSlotMeta): int =
  ## Adopt <root>/save.xml as slot1 when no slot exists yet. Returns the slot
  ## now holding the save (1 on success), or 0 when there was nothing to do
  ## or the rename failed (the caller keeps using legacyPath).
  if legacyPath.len == 0 or not pathExists(legacyPath):
    return 0
  if listSaveSlots(installRoot).len > 0:
    return 0
  if not ensureSlotDir(installRoot, 1):
    return 0
  if not moveFilePath(legacyPath, slotSavePath(installRoot, 1)):
    return 0
  var migrated = meta
  migrated.slot = 1
  discard writeSlotMeta(installRoot, 1, migrated)
  1

type
  SaveFileProbe* = object
    ## Cheap sanity check for the Load menu: no full XML parse.
    exists*: bool
    readable*: bool
    compressed*: bool
    validHeader*: bool
    version*: string

proc probeSaveFile*(path: string): SaveFileProbe =
  ## Sniff <path>: exists, can be opened, is XML or a 0x78 zlib stream
  ## (SaveGame.cs:627-633), and - for plain XML - the trailing gameVersion.
  result.exists = pathExists(path)
  if not result.exists:
    return
  let head = readFilePrefix(path, 4)
  result.readable = head.len > 0
  if not result.readable:
    return
  result.compressed = uint8(ord(head[0])) == 0x78'u8
  result.validHeader = result.compressed or head[0] == '<'
  if result.validHeader and not result.compressed:
    let tail = readFileTail(path, 4096)
    const openTag = "<gameVersion>"
    const closeTag = "</gameVersion>"
    let start = tail.rfind(openTag)
    if start >= 0:
      let stop = tail.find(closeTag, start + openTag.len)
      if stop > start:
        result.version = tail[start + openTag.len ..< stop].strip

proc summaryLine*(meta: SaveSlotMeta): string =
  ## One-line listing label shared by the Load menu and the tests.
  result = meta.farmerName
  if meta.farmName.len > 0:
    result.add " - " & meta.farmName & " Farm"
  if meta.year > 0:
    result.add "  (" & meta.season & " " & $meta.day & ", Year " &
               $meta.year & ")"
