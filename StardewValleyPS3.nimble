version       = "0.1.0"
author        = "Stardew Valley PS3 contributors"
description   = "Portable simulation core for the Stardew Valley PS3 port"
license       = "GPL-3.0-or-later"
srcDir        = "src"

task test, "Run host-side simulation and save tests":
  exec "nim c -r --hints:off --warnings:off --path:src tests/all.nim"

task cli, "Build the host save inspector/simulator":
  exec "nim c --hints:off --warnings:off --path:src -o:build/farm_cli src/farm_cli.nim"
