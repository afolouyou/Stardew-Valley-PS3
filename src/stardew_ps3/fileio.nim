## Small text-file boundary shared by the host tools and the PS3 runtime.
## std/os is deliberately avoided here: the standalone Nim target used for the
## PS3 build does not have that module, but newlib does provide stdio.

import std/streams

proc readTextFile*(path: string): string =
  let stream = newFileStream(path, fmRead)
  if stream.isNil:
    return ""
  defer: stream.close()
  stream.readAll()

proc writeTextFile*(path, contents: string): bool =
  let stream = newFileStream(path, fmWrite)
  if stream.isNil:
    return false
  defer: stream.close()
  stream.write(contents)
  stream.flush()
  true
