## Wave 11 simulation-fidelity lane: fixes verified against the decompilation
## in already-implemented systems. Every expectation cites the vanilla line.

import std/[options, unittest]
import stardew_ps3/content/data
import stardew_ps3/sim/[calendar, crops, lighting]

proc forageCrop(which: string, dead = false): CropState =
  CropState(phaseDays: @[1, 99999], basePhaseDays: @[1, 99999],
            currentPhase: 0, forageCrop: true, whichForageCrop: which,
            dead: dead, harvestItemId: "399")

suite "wave11 crops fidelity":
  test "forage crop '1' drops a 399 regardless of growth phase":
    # Crop.cs:493-553: the forage branch runs before the phase check.
    var dirt = HoeDirtState(tileX: 3, tileY: 4, crop: some(forageCrop("1")))
    let harvested = dirt.harvestCrop(ContentData(), 0, 10, 5'u64)
    check harvested.items.len == 1
    check harvested.items[0].itemId == "399"
    check harvested.removed
    check dirt.crop.isNone

  test "forage crop '2' shakes the soil and keeps the crop":
    # Crop.cs:500-505: whichForageCrop "2" returns false after the shake.
    var dirt = HoeDirtState(tileX: 3, tileY: 4, crop: some(forageCrop("2")))
    let harvested = dirt.harvestCrop(ContentData(), 0, 10, 5'u64)
    check harvested.items.len == 0
    check not harvested.removed
    check dirt.crop.isSome

  test "botanist forces iridium forage quality":
    # Crop.cs:513-516: profession 16 sets Quality 4 before any draw.
    var dirt = HoeDirtState(tileX: 3, tileY: 4, crop: some(forageCrop("1")))
    let harvested = dirt.harvestCrop(ContentData(), 0, 10, 5'u64,
                                    foragingLevel = 0, botanist = true)
    check harvested.items.len == 1
    check harvested.items[0].quality == 4

  test "a dead crop never harvests":
    # Crop.cs:485-492.
    var dirt = HoeDirtState(tileX: 1, tileY: 1, crop: some(forageCrop("1", true)))
    let harvested = dirt.harvestCrop(ContentData(), 10, 10, 5'u64)
    check harvested.items.len == 0
    check not harvested.removed

suite "wave11 lighting fidelity":
  test "clockPseudoTime truncates like the C# int cast":
    # Game1.cs:6058, :6064 cast the expression to int; 18:30 is 1849.98 -> 1849.
    check clockPseudoTime(1830) == 1849
    check clockPseudoTime(2000) == 2000

  test "the dusk branch uses the truncated pseudo-time":
    # Spring dusk starts at 18:00. At 18:10 with no elapsed interval the
    # factor is 0.3 + 16 * 0.00225 = 0.336, not the 0.3374 a fractional
    # pseudo-time would give. eveningColor is (255,255,0), so 255*0.336 = 85.
    check outdoorLight(1810, 0.0, 7000.0, Spring, false) ==
      LightRgb(r: 85, g: 85, b: 0)
