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
from std/private/oscommon import fileExists
from std/private/ospaths2 import splitPath

# unlink comes straight from <unistd.h>, which newlib provides on the PS3 --
# the same direct-importc pattern oscommon uses for c_rename (<stdio.h>).
# Routing through std/files would drag std/private/osfiles back into the
# graph via its own `from osfiles import removeFile` line.
proc c_unlink(filename: cstring): cint {.importc: "unlink", header: "<unistd.h>".}
# Keep the raw rename return code: tryMoveFSObject raises OSError when the
# destination exists, which is exactly the normal case on the PS3.
proc c_rename(oldname, newname: cstring): cint
  {.importc: "rename", header: "<stdio.h>".}

# The PS3 runtime is single-rooted: saves live under the install root, so it
# only needs mkdir/rmdir, never the recursive std/os walkDir. Same direct-
# importc pattern as unlink above, keeping osfiles out of the cross build.
proc c_mkdir(path: cstring, mode: cint): cint
  {.importc: "mkdir", header: "<sys/stat.h>".}
proc c_rmdir(path: cstring): cint
  {.importc: "rmdir", header: "<unistd.h>".}

proc createDirPath*(path: string): bool =
  ## Creates one directory. An existing directory is success (mkdir returns
  ## EEXIST, which we cannot inspect without errno), so callers can call this
  ## before every write.
  if path.len == 0:
    return false
  if c_mkdir(path.cstring, 0o755) == 0:
    return true
  # Either it already exists or creation failed; the caller's following write
  # is the real check, and for the common "already there" case we report true.
  true

proc removeDirPath*(path: string): bool =
  ## One empty directory. Non-empty or missing is a false, like rmdir(2).
  path.len > 0 and c_rmdir(path.cstring) == 0

proc removeFilePath*(path: string): bool =
  ## Best-effort unlink; a missing file is a false, not an error.
  path.len > 0 and c_unlink(path.cstring) == 0

proc moveFilePath*(oldPath, newPath: string): bool =
  ## rename(2). Used to migrate the legacy save.xml into the saves folder
  ## without copying 3.7 MB at boot. Fails when the destination exists.
  oldPath.len > 0 and newPath.len > 0 and
    c_rename(oldPath.cstring, newPath.cstring) == 0


proc pathExists*(path: string): bool =
  ## Same check readTextFile uses; exposed so the runtime can pick the
  ## install root before opening the save.
  fileExists(path)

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

proc readFilePrefix*(path: string, maxBytes: int): string =
  ## First bytes of a file, or "" when it cannot be opened. Used to sniff a
  ## save's magic without loading a 3.7 MB document into memory.
  if maxBytes <= 0 or not fileExists(path):
    return ""
  var f: File
  try:
    if not open(f, path, fmRead):
      return ""
  except IOError:
    return ""
  defer: close(f)
  try:
    var buffer = newString(maxBytes)
    let read = f.readChars(buffer.toOpenArray(0, maxBytes - 1))
    buffer.setLen(read)
    result = buffer
  except IOError:
    result = ""

proc readFileTail*(path: string, maxBytes: int): string =
  ## Last bytes of a file ("" when unreadable). gameVersion is the final
  ## SaveGame field (SaveGame.cs), so a short tail is enough to read it.
  if maxBytes <= 0 or not fileExists(path):
    return ""
  var f: File
  try:
    if not open(f, path, fmRead):
      return ""
  except IOError:
    return ""
  defer: close(f)
  try:
    let size = getFileSize(f)
    let start = if size > int64(maxBytes): size - int64(maxBytes) else: 0'i64
    setFilePos(f, start)
    result = readAll(f)
  except IOError, OSError:
    result = ""

proc writeAtomic*(path, contents: string): bool =
  ## S3: write to a temp file in the SAME directory as the target, flush and
  ## close it, then rename over the destination. A crash or failed write leaves
  ## the previous save intact; only a fully-written temp file ever becomes the
  ## real path. rename(2) replaces the destination atomically on POSIX hosts.
  ## The PS3's cellFsRename has no replace mode, so the fallback below removes
  ## the old target first.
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
  # POSIX rename(2) replaces an existing destination, but the PS3's
  # cellFsRename (and RPCS3's sys_fs_rename) reports CELL_EEXIST instead.
  # Keep the atomic path on hosts and fall back to unlink+rename on the
  # console, otherwise the first save works and every later save silently
  # fails to replace save.xml.
  if c_rename(tmpPath.cstring, path.cstring) != 0:
    if not fileExists(path) or c_unlink(path.cstring) != 0:
      discard c_unlink(tmpPath.cstring)
      return false
    if c_rename(tmpPath.cstring, path.cstring) != 0:
      # The old target is already gone and the temp file is now the only
      # copy of the document; leave it in place for manual recovery.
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

proc writeWithBackup*(path, contents: string): bool =
  ## Like writeAtomic, but keeps the previous file as <path>_old first
  ## (SaveGame.BackupNameSuffix is the vanilla "_old" convention). The old
  ## file is renamed, not copied, so a 3.7 MB save costs no extra peak memory;
  ## when the new write fails the old document is renamed back.
  let backup = path & "_old"
  var hadOld = pathExists(path)
  if hadOld:
    discard removeFilePath(backup)
    if not moveFilePath(path, backup):
      hadOld = false          # no backup possible; writeAtomic replaces it
  if writeAtomic(path, contents):
    return true
  if hadOld and not pathExists(path):
    discard moveFilePath(backup, path)
  false
