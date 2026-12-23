## Animals atlas lookup for the GameMenu's Animals page portraits.
##
## tools/assetdump packs every `Animals/<type>` sprite sheet into one
## `Animals_atlas` texture and emits `data/animal_atlas.json` with the source
## rectangle of each sheet. The page only needs those rectangles plus the
## texture's dimensions (the bound texture owns those, not this table).
##
## Vanilla anchors:
##   AnimalPage.cs:76-93   the portrait is a 28 px slice of the animal sheet,
##                         `y = frameHeight * 2 - 28` (Ostrich uses -32)
##   AnimalPage.cs:224-257 one portrait component per animal entry

import std/[json, os, tables]

type
  AnimalSprite* = object
    ## Source rectangle of one species sheet inside Animals_atlas.
    x*, y*, w*, h*: int

  AnimalAtlasData* = object
    ## Parsed animal_atlas.json. `sprites` is keyed by `Animals/<type>` and
    ## `Animals/Baby<type>` exactly as assetdump writes it.
    width*, height*: int
    sprites*: Table[string, AnimalSprite]

proc jsonInt(node: JsonNode, key: string): int =
  if node.isNil or not node.hasKey(key) or node[key].kind != JInt:
    return 0
  node[key].getInt

proc parseAnimalAtlas*(node: JsonNode): AnimalAtlasData =
  ## Pure parser: the host suite feeds it an inline JSON document.
  if node.isNil or node.kind != JObject:
    return
  result.width = jsonInt(node, "width")
  result.height = jsonInt(node, "height")
  if not node.hasKey("sprites") or node["sprites"].kind != JObject:
    return
  for key, value in node["sprites"]:
    if value.kind != JObject:
      continue
    result.sprites[key] = AnimalSprite(
      x: jsonInt(value, "x"), y: jsonInt(value, "y"),
      w: jsonInt(value, "w"), h: jsonInt(value, "h"))

proc loadAnimalAtlas*(path: string): AnimalAtlasData =
  ## Reads the assetdump file. A missing or malformed file yields an empty
  ## atlas so the page falls back to its text rows instead of crashing.
  if not fileExists(path):
    return
  try:
    result = parseAnimalAtlas(parseFile(path))
  except CatchableError:
    result = AnimalAtlasData()

proc spriteKey*(species: string, baby = false): string =
  ## assetdump keys sheets by the vanilla texture name: adults are
  ## `Animals/<type>`, babies `Animals/Baby<type>`.
  if baby: "Animals/Baby" & species else: "Animals/" & species

proc spriteFor*(atlas: AnimalAtlasData, species: string,
                baby = false): AnimalSprite =
  ## Sheet of one species. A baby without its own sheet falls back to the
  ## adult art rather than drawing nothing.
  if atlas.sprites.len == 0:
    return
  let key = spriteKey(species, baby)
  if atlas.sprites.hasKey(key):
    return atlas.sprites[key]
  if baby and atlas.sprites.hasKey(spriteKey(species)):
    return atlas.sprites[spriteKey(species)]

proc portraitSource*(atlas: AnimalAtlasData, species: string,
                     baby = false): AnimalSprite =
  ## The exact slice AnimalPage.cs:79-93 draws for a species portrait:
  ## the first frame column, a 28 px band ending at the bottom of the second
  ## frame row (Ostrich uses 32). Frames are square and four columns wide, so
  ## the frame size is `sheet.w div 4` (the packed sheets always use 4).
  let sheet = atlas.spriteFor(species, baby)
  if sheet.w <= 0 or sheet.h <= 0:
    return
  let frame = max(1, sheet.w div 4)
  let offset = if species == "Ostrich": frame * 2 - 32 else: frame * 2 - 28
  result.x = sheet.x
  result.y = sheet.y + max(0, offset)
  result.w = frame
  result.h = 28
