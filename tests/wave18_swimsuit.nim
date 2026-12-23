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

import std/options
import stardew_ps3/render/appearance
import stardew_ps3/sim/[items, model]

suite "wave18 hat layer":
  test "the appearance atlas reserves a hat band":
    check appearance.AtlasWidth == 128
    check appearance.AtlasHeight == 320
    check appearance.HatY == 256
    check appearance.HatY + appearance.HatCell <= appearance.AtlasHeight

  test "an equipped hat composes a hat cell from the real sheets":
    var save = initGameSave()
    save.farmer.equipment.hat = some(initItemStack("Hat", "0", 1))
    let composed = composeFarmerAppearance("build/ps3/run/assets/textures/",
                                          save.farmer)
    check composed.hasBase
    check composed.hasHat
    check composed.texture.width == appearance.AtlasWidth
    check composed.texture.height == appearance.AtlasHeight

  test "no hat means no hat layer":
    let save = initGameSave()
    let composed = composeFarmerAppearance("build/ps3/run/assets/textures/",
                                          save.farmer)
    check not composed.hasHat

suite "wave18 accessory layer":
  test "the accessory band fits the atlas":
    check appearance.AccessoryY == 288
    check appearance.AccessoryY + appearance.AccessoryCell <=
      appearance.AtlasHeight

  test "the save's accessory index is typed":
    var save = initGameSave()
    save.farmer.accessoryIndex = 3
    check save.farmer.accessoryIndex == 3

  test "an accessory composes a cell from the real sheet":
    var save = initGameSave()
    save.farmer.accessoryIndex = 0
    let composed = composeFarmerAppearance("build/ps3/run/assets/textures/",
                                          save.farmer)
    check composed.hasBase
    check composed.hasAccessory

  test "no accessory means no accessory layer":
    let save = initGameSave()   # accessoryIndex defaults to -1
    let composed = composeFarmerAppearance("build/ps3/run/assets/textures/",
                                          save.farmer)
    check not composed.hasAccessory
