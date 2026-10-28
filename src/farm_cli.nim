## Host-side save inspector and day simulator. This is deliberately small: it
## exercises the same platform-neutral core the PS3 build will use.
##
## Usage: farm_cli <save-file> [days] [output-file]

import std/[options, os, strformat, strutils]
import stardew_ps3/[save_xml]
import stardew_ps3/sim/model

proc usage() =
  stderr.writeLine "usage: farm_cli <save-file> [days] [output-file]"
  quit 2

when isMainModule:
  if paramCount() < 1:
    usage()

  let inputPath = paramStr(1)
  if not fileExists(inputPath):
    stderr.writeLine "save not found: ", inputPath
    quit 2

  var days = 1
  if paramCount() >= 2:
    try:
      days = parseInt(paramStr(2))
    except ValueError:
      usage()
    if days < 0:
      usage()

  let outputPath =
    if paramCount() >= 3: paramStr(3)
    else: inputPath & ".port.xml"

  var save = loadSaveXml(readFile(inputPath))
  let summary = save.summary()
  var itemCount = 0
  for slot in save.state.farmer.inventory.slots:
    if slot.isSome:
      itemCount += 1
  echo &"{summary.farmerName} / {summary.currentLocation}"
  echo &"  {summary.season} {summary.dayOfMonth}, year {summary.year}"
  echo &"  money {summary.money}, inventory {itemCount}/{save.state.farmer.inventory.slots.len}, bin {save.state.shippingBin.len}, crops {save.state.farm.terrain.len}"

  for _ in 0 ..< days:
    save.state.advanceToNextDay()

  let written = save.toXml()
  writeFile(outputPath, written)
  let reloaded = loadSaveXml(written).summary()
  echo &"  wrote {outputPath} ({written.len} bytes), re-opened {reloaded.season} {reloaded.dayOfMonth}, year {reloaded.year}, money {reloaded.money}"
