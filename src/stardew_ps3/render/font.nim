## SpriteFont loading for the combined UI atlas.
##
## One texture (Fonts_UiFont, uploaded to FontSlot) holds both fonts:
## SpriteFont1 in the top block and SmallFont below it. Each RhiFont records
## its block offset (atlasY), so HUD, menu and dialogue passes all sample the
## same uploaded atlas and never rebind mid-frame.
##
## The slot and the block layout are explicit here so moving to another atlas
## layout means changing this module only.

import std/[algorithm, json, os, unicode]

import bones_rhi
import text

import ./texture

type
  FontKind* = enum
    fontSmall   ## SmallFont: HUD clock, title hint
    fontSprite  ## SpriteFont1: menus, dialogue

const
  FontSlot* = 11
    ## The slot left free by the world (0..10), title (12/13) and splash (14).
  FontAtlasName* = "Fonts_UiFont"
  FontJsonName* = "UiFont.json"

var
  fontLogHook*: proc(message: string) {.nimcall.} = nil
    ## Diagnostics: the PS3 host installs this so the font atlas upload reports
    ## its result into the boot log (the render layer stays platform-free).
  fonts*: array[FontKind, RhiFont]
  atlasTexture: Texture
  atlasBound = false

proc kindForName(name: string, kind: var FontKind): bool =
  ## SpriteFont name in the JSON -> FontKind; false when unknown.
  case name
  of "SmallFont": kind = fontSmall; true
  of "SpriteFont1": kind = fontSprite; true
  else: false

proc loadFonts*(textureDir, fontDir: string): int =
  ## Parses the combined font JSON and loads its single atlas. Returns the
  ## number of fonts wired (0..2); a missing atlas or file yields 0 and the
  ## text passes fall back to emitting nothing.
  fonts = default(array[FontKind, RhiFont])
  atlasTexture = loadTexture(textureDir & "/" & FontAtlasName & ".rgba")
  atlasBound = false
  if atlasTexture.width <= 0 or atlasTexture.height <= 0:
    return 0
  let path = fontDir & "/" & FontJsonName
  if not fileExists(path):
    return 0
  var doc: JsonNode
  try:
    doc = parseFile(path)
  except CatchableError:
    return 0
  for entry in doc["fonts"].items:
    var kind: FontKind
    if not kindForName(entry["name"].getStr, kind):
      continue
    fonts[kind] = RhiFont(
      atlasSlot: FontSlot,
      # loadTexture pads the width to the 64-byte pitch rule; address the
      # texture that is actually uploaded.
      atlasWidth: atlasTexture.width,
      atlasHeight: atlasTexture.height,
      atlasY: entry["atlasY"].getInt,
      lineHeight: entry["effectiveLineSpacing"].getInt,
      ascent: entry["ascent"].getInt)
    inc result
  for g in doc["glyphs"].items:
    var kind: FontKind
    if not kindForName(g["font"].getStr, kind):
      continue
    fonts[kind].glyphs.add RhiGlyph(
      codepoint: int32(g["id"].getInt),
      # UiFont.json stores atlas-absolute y (the combined sheet stacks
      # SpriteFont1 on top and SmallFont below), while RhiGlyph.y is relative
      # to the font block and rhiTextFont adds font.atlasY. Subtract the block
      # offset here or the second block samples 272 rows too low.
      x: int32(g["x"].getInt), y: int32(g["y"].getInt) - int32(fonts[kind].atlasY),
      w: int32(g["w"].getInt), h: int32(g["h"].getInt),
      xOffset: int32(g["xOffset"].getInt),
      yOffset: int32(g["yOffset"].getInt),
      kerning: int32(g["leftBearing"].getInt),
      xAdvance: int32(g["xAdvance"].getInt))
  for kind in FontKind:
    fonts[kind].glyphs.sort(proc(a, b: RhiGlyph): int = cmp(a.codepoint, b.codepoint))

proc installFont*(kind: FontKind, font: RhiFont, texture: Texture) =
  ## Replaces one entry and the shared atlas: used by tests and, later, by a
  ## different atlas layout.
  fonts[kind] = font
  atlasTexture = texture
  atlasBound = false

proc beginText*(kind: FontKind): bool =
  ## Uploads the combined atlas once per frame. The kind keeps the call sites
  ## self-documenting and lets a future split atlas rebind per pass.
  if fonts[kind].glyphs.len == 0:
    return false
  if atlasBound:
    return true
  if atlasTexture.width <= 0 or atlasTexture.height <= 0:
    return false
  let pixelCount = atlasTexture.width * atlasTexture.height
  if atlasTexture.rgba.len < pixelCount * 4:
    return false
  var words = newSeq[uint32](pixelCount)
  for i in 0 ..< pixelCount:
    let offset = i * 4
    let a = uint32(atlasTexture.rgba[offset + 3])
    let r = uint32(atlasTexture.rgba[offset])
    let g = uint32(atlasTexture.rgba[offset + 1])
    let b = uint32(atlasTexture.rgba[offset + 2])
    words[i] = (a shl 24) or (r shl 16) or (g shl 8) or b
  if not rhiSetTextureSlot(FontSlot, atlasTexture.width,
                           atlasTexture.height, addr words[0]):
    if fontLogHook != nil:
      fontLogHook("slot " & $FontSlot & " upload FAILED, err=" &
                  $ord(rhiLastError()))
    return false
  if fontLogHook != nil:
    fontLogHook("slot " & $FontSlot & " atlas " & $atlasTexture.width & "x" &
                $atlasTexture.height & " uploaded")
  atlasBound = true
  true

proc fontOf*(kind: FontKind): RhiFont =
  fonts[kind]

proc textWidth*(kind: FontKind, s: string, scale = 1): int =
  rhiTextWidth(fonts[kind], s, scale)

proc lineHeight*(kind: FontKind, scale = 1): int =
  max(1, fonts[kind].lineHeight) * scale

proc textHeight*(kind: FontKind, s: string, scale = 1): int =
  ## Tallest glyph box in the text (source height * scale), used for vertical
  ## centring. Zero when the font is unavailable or the text maps nothing.
  if scale <= 0:
    return 0
  let f = fonts[kind]
  for rune in s.runes:
    let i = f.rhiGlyphIndex(int32(rune))
    if i >= 0:
      result = max(result, int(f.glyphs[i].h) * scale)

proc textCmds*(cmds: ptr RhiCmd, index, maxCommands: cint, kind: FontKind,
               x, y: cint, s: string, scale: cint, tint: uint32): cint =
  ## Emits the SpriteFont layout; the atlas is shared, so no binding is needed
  ## here beyond beginText at the start of the pass.
  cint(rhiTextFont(cmds, int(index), int(maxCommands), fonts[kind],
                   int32(x), int32(y), s, int(scale), tint))
