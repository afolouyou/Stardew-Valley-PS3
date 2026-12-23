## Wave 18: the physical TV.
##
## TV is a Furniture subclass (TV.cs:11) opened by TV.checkForAction
## (TV.cs:46-84). The port maps the working TV furniture ids from
## Data/Furniture to the existing Television page.

import std/[unittest]

import stardew_ps3/sim/tv

suite "wave18 physical TV":
  test "the working TV furniture ids are recognised":
    for id in ["1466", "1468", "1680", "2326", "RetroTV"]:
      check isTvFurniture(id)

  test "other furniture and the broken television are not TVs":
    check not isTvFurniture("0")
    check not isTvFurniture("2")        # Broken Television
    check not isTvFurniture("")
