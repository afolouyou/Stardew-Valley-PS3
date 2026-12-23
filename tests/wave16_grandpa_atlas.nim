## Wave 16 lane GRANDPA-ATLAS: pin the real roster/atlas facts that the
## W15-DIALOGUE pendency assumed were missing.
##
## Re-running assetdump against the 1.6.15 Content shows Grandpa is already in
## Data/Characters and therefore already in characters.json. He is *not*
## packable into Characters_NPCs_atlas: Content/Characters/Grandpa.xnb decodes
## to a 1x1 placeholder (the visible Grandpa artwork is
## Minigames/jojacorps, drawn by render/cutscene_view for GrandpaStory), so the
## packer records atlasX/atlasY = -1 exactly like the other sheet-less actors.
## Gil has only a portrait, Welwick has no texture, and "???" is the
## Shadow_Brute monster whose sheet lives in the monster atlas.
##
## The test fails if any of those four ever gains NPC-atlas art, forcing the
## packed/unpacked/maxY expectations in tests/all.nim to be updated
## deliberately instead of silently.

import std/[json, os, strutils, unittest]
import stardew_ps3/content/npc

const
  CharactersJson = "build/ps3/run/assets/data/characters.json"
  NpcAtlasRgba = "build/ps3/run/assets/textures/Characters_NPCs_atlas.rgba"

proc readU32Le(bytes: string, offset: int): uint32 =
  ## WriteTexture stores the header with BitConverter (little-endian), so the
  ## width/height must be decoded explicitly rather than host-endian.
  result = uint32(byte(bytes[offset])) or
           (uint32(byte(bytes[offset + 1])) shl 8) or
           (uint32(byte(bytes[offset + 2])) shl 16) or
           (uint32(byte(bytes[offset + 3])) shl 24)

suite "wave16 grandpa atlas: sheet-less actors stay explicit":
  test "Grandpa, Gil, Welwick and ??? load with no atlas origin":
    if not fileExists(CharactersJson):
      echo "  [SKIP] missing ", CharactersJson
    else:
      let chars = loadCharactersJson(parseJson(readFile(CharactersJson)))
      check chars.len == 48

      var packed = 0
      var unpacked = 0
      var byName: seq[CharacterData]
      for c in chars:
        if c.atlasX < 0:
          inc unpacked
          check c.atlasY < 0
          check not c.hasArt
        else:
          inc packed
          check c.atlasY >= 0
          check c.hasArt
        byName.add c
      check packed == 44
      check unpacked == 4

      proc character(name: string): CharacterData =
        for c in byName:
          if c.name == name:
            return c
        raise newException(KeyError, "character not in roster: " & name)

      # Grandpa is a real Data/Characters entry with a portrait, but its
      # character sheet is the 1x1 placeholder the packer rejects.
      let grandpa = character("Grandpa")
      check grandpa.spritePath == "Characters/Grandpa"
      check grandpa.portraitPath == "Portraits/Grandpa"

      # Gil is a shop/interior portrait actor with no walking sheet.
      let gil = character("Gil")
      check gil.portraitPath == "Portraits/Gil"

      # Welwick has neither a walking sheet nor a usable portrait sheet.
      let welwick = character("Welwick")
      check welwick.portraitPath == "Portraits/Welwick"

      # "???" is a monster name: Shadow_Brute lives under Characters/Monsters
      # and is packed by the separate monster atlas, not the NPC one.
      let monster = character("???")
      check monster.spritePath.replace('\\', '/') ==
        "Characters/Monsters/Shadow_Brute"

  test "staged NPC atlas header matches the 44-character pack":
    if not fileExists(NpcAtlasRgba):
      echo "  [SKIP] missing ", NpcAtlasRgba
    else:
      let raw = readFile(NpcAtlasRgba)
      check raw.len >= 15
      check raw[0 ..< 7] == "SDVTEX1"
      let width = readU32Le(raw, 7)
      let height = readU32Le(raw, 11)
      # One 256-wide sheet, four 64px columns, under the RSX 4096 limit; the
      # tallest block (maxY 3008) sets the height.
      check width == 256
      check height == 3008
      check raw.len == 15 + int(width) * int(height) * 4
