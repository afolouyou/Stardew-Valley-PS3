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

import stardew_ps3/render/texture as texmod

suite "wave18 eye colour":
  test "the eye key colours come from flat pixels 276/277":
    var atlas = texmod.Texture(width: 16, height: 32,
                               rgba: newSeq[uint8](16 * 32 * 4))
    # Flat index 276 = (x 4, y 17); 277 = (x 5, y 17).
    for (flat, rgb) in [(276, (10'u8, 20'u8, 30'u8)),
                        (277, (40'u8, 50'u8, 60'u8))]:
      let o = flat * 4
      atlas.rgba[o] = rgb[0]
      atlas.rgba[o + 1] = rgb[1]
      atlas.rgba[o + 2] = rgb[2]
      atlas.rgba[o + 3] = 255
    check appearance.rgbAt(atlas, 276) == 0x0A141E'u32
    check appearance.rgbAt(atlas, 277) == 0x28323C'u32

  test "swapColor replaces every matching pixel and keeps alpha":
    var atlas = texmod.Texture(width: 4, height: 1,
                               rgba: newSeq[uint8](4 * 4))
    for i in 0 ..< 4:
      atlas.rgba[i * 4] = 10
      atlas.rgba[i * 4 + 1] = 20
      atlas.rgba[i * 4 + 2] = 30
      atlas.rgba[i * 4 + 3] = 255
    appearance.swapColor(atlas, 0x0A141E'u32, 0xFF0000'u32)
    for i in 0 ..< 4:
      check atlas.rgba[i * 4] == 255
      check atlas.rgba[i * 4 + 1] == 0
      check atlas.rgba[i * 4 + 2] == 0
      check atlas.rgba[i * 4 + 3] == 255

  test "changeBrightness matches the vanilla channel maths":
    # FarmerRenderer.cs:563-569: R/G add the delta, B uses 8/7 when negative.
    check appearance.darkenBrightness(0x7A4434'u32, -75) ==
      (uint32(max(0, 122 - 75)) shl 16 or uint32(max(0, 68 - 75)) shl 8 or
       uint32(max(0, 52 + (-75 * 8 div 7))))
