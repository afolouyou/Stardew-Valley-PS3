## Minimal Nim runtime hooks for the standalone PS3 target. PSL1GHT's newlib
## supplies stdio, but Nim's standalone system still expects an application
## panic implementation.

proc c_printf(format: cstring) {.importc: "printf", varargs,
                                header: "<stdio.h>".}

proc rawoutput*(s: string) {.used.} =
  discard

proc panic*(msg: string) {.used.} =
  c_printf("nim panic: %s\n", msg.cstring)
