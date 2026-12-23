## Wave 18: colour previews for the DyeMenu pot families.
##
## The DyeMenu lists six pot families by name; the panel shows the family
## colour as a chip. The mapping is the shared ItemContextTagManager colour
## table (sim/tailoring.colorFromTags).

import std/[sets, unittest]

import stardew_ps3/sim/tailoring

suite "wave18 dye pot swatches":
  test "each pot family resolves to its colour":
    for i in 0 ..< DyePotGroups.len:
      let swatch = dyePotSwatch(i)
      check swatch != 0
      check (swatch shr 24) == 0xFF

  test "families are distinct colours":
    var seen = initHashSet[uint32]()
    for i in 0 ..< DyePotGroups.len:
      seen.incl dyePotSwatch(i)
    check seen.len == DyePotGroups.len

  test "out of range has no swatch":
    check dyePotSwatch(-1) == 0
    check dyePotSwatch(DyePotGroups.len) == 0
