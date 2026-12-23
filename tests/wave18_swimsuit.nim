## Wave 18: bathing clothes replace the farmer's clothing overlays.
##
## FarmerRenderer skips the shirt and pants overlays while bathingClothes is
## on (FarmerRenderer.cs:663-713) and never draws the hat (:5471); the hair
## stays. The port's scene reads the flag from the live world.

import std/[unittest]

import stardew_ps3/render/scene

suite "wave18 bathing clothes":
  test "normal clothes draw every overlay":
    let layers = farmerClothingLayers(bathing = false)
    check layers.pants
    check layers.shirt
    check layers.hair

  test "bathing clothes skip the shirt and pants but keep the hair":
    let layers = farmerClothingLayers(bathing = true)
    check not layers.pants
    check not layers.shirt
    check layers.hair
