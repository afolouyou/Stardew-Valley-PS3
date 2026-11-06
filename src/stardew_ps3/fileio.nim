## Small text-file boundary shared by the host tools and the PS3 runtime.
## std/os AND std/streams are deliberately avoided here: under --os:linux
## (which the PS3 cross-build uses) std/os re-exports std/private/osfiles,
## whose copyFile path emits posix_fadvise behind `when defined(linux)`, and
## the newlib headers shipped with PSL1GHT have no such syscall. The generated
## TU therefore fails to compile at @pstd@sprivate@sosfiles.nim.c:317. Plain
## stdio from system.nim plus surgical private-module imports give the same
## behaviors without dragging osfiles into the graph (verified: every
## replacement TU carries zero posix_fadvise/copyFile references, probe K).
##
## One semantic shift callers must know about: syncio.open raises IOError when
## the path is unreadable/unwritable instead of returning nil like
## newFileStream did, so both procs below wrap their I/O in try/except and
## translate failure into "empty string" / "false" exactly as before.

import std/syncio
from std/private/oscommon import fileExists, tryMoveFSObject
from std/private/ospaths2 import splitPath

# unlink comes straight from <unistd.h>, which newlib provides on the PS3 --
# the same direct-importc pattern oscommon uses for c_rename (<stdio.h>).
# Routing through std/files would drag std/private/osfiles back into the
# graph via its own `from osfiles import removeFile` line.
proc c_unlink(filename: cstring): cint {.importc: "unlink", header: "<unistd.h>".}

proc readTextFile*(path: string): string =
  ## Returns "" when the file is absent or unreadable, matching the old
  ## newFileStream-nil contract that ps3_main's save loader relies on.
  if not fileExists(path):
    return ""
  var s: File
  try:
    if not open(s, path, fmRead):
      return ""
  except IOError:
    return ""
  defer: close(s)
  try:
    result = readAll(s)
  except IOError:
    result = ""

proc writeAtomic*(path, contents: string): bool =
  ## S3: write to a temp file in the SAME directory as the target, flush and
  ## close it, then rename over the destination. A crash or failed write leaves
  ## the previous save intact; only a fully-written temp file ever becomes the
  ## real path. tryMoveFSObject wraps rename(2), an atomic replace on both
  ## POSIX hosts and the PS3's ext2-backed filesystems, so readers never
  ## observe a half-written document.
  let dir = path.splitPath.head
  let tmpName = path.splitPath.tail & ".tmp"
  let tmpPath = if dir.len == 0: tmpName else: dir & "/" & tmpName
  # syncio.open raises IOError (including missing parent dirs) rather than
  # returning nil, so the whole write window sits inside one try block.
  var stream: File
  try:
    if not open(stream, tmpPath, fmWrite):
      return false
    stream.write(contents)
    flushFile(stream)
    close(stream)
  except IOError:
    return false
  # tryMoveFSObject returns false instead of raising when rename fails, so a
  # vanished temp file or blocked replace lands in the cleanup branch below.
  if not tryMoveFSObject(tmpPath, path, false):
    discard c_unlink(tmpPath.cstring)
    return false
  if not fileExists(path) or fileExists(tmpPath):
    # Rename did not complete cleanly; best-effort cleanup so a stale .tmp
    # never shadows the next save attempt.
    discard c_unlink(tmpPath.cstring)
    return false
  true

proc writeTextFile*(path, contents: string): bool =
  ## Thin wrapper kept for existing callers; delegates to writeAtomic so every
  ## save written through this module is crash-safe.
  writeAtomic(path, contents)
