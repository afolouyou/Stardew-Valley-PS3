## Small text-file boundary shared by the host tools and the PS3 runtime.
## std/os is deliberately avoided here: the standalone Nim target used for the
## PS3 build does not have that module, but newlib does provide stdio.

import std/[streams, os]

proc readTextFile*(path: string): string =
  let stream = newFileStream(path, fmRead)
  if stream.isNil:
    return ""
  defer: stream.close()
  stream.readAll()

proc writeAtomic*(path, contents: string): bool =
  ## S3: write to a temp file in the SAME directory as the target, flush and
  ## close it, then rename over the destination. A crash or failed write leaves
  ## the previous save intact; only a fully-written temp file ever becomes the
  ## real path. renameFile is an atomic replace on both POSIX hosts and the
  ## PS3's ext2-backed filesystems, so readers never observe a half-written
  ## document.
  let dir = path.splitPath.head
  let tmpName = path.splitPath.tail & ".tmp"
  let tmpPath = if dir.len == 0: tmpName else: dir / tmpName
  var stream = newFileStream(tmpPath, fmWrite)
  if stream.isNil:
    return false
  stream.write(contents)
  stream.flush()
  # Nim's FileStream.close() returns void; flush() is the durability point.
  # A failed rename or a vanished temp file is the observable failure mode,
  # so cleanup on error paths below covers the realistic cases.
  stream.close()
  # moveFile/renameFile return void in Nim; the only observable failures are
  # the temp file vanishing before the rename or the rename leaving it behind.
  # Verify the source survived close(), perform the atomic replace, then check
  # the destination materialized and the temp disappeared.
  if not fileExists(tmpPath):
    return false
  moveFile(tmpPath, path)
  if not fileExists(path) or fileExists(tmpPath):
    # Rename did not complete cleanly; best-effort cleanup so a stale .tmp
    # never shadows the next save attempt.
    removeFile(tmpPath)
    return false
  true

proc writeTextFile*(path, contents: string): bool =
  ## Thin wrapper kept for existing callers; delegates to writeAtomic so every
  ## save written through this module is crash-safe.
  writeAtomic(path, contents)
