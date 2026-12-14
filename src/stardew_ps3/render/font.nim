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

import ../ui/ui_scale
import ./[slots, texture]
export slots

type
  FontKind* = enum
    fontSmall   ## SmallFont: HUD clock, title hint
    fontSprite  ## SpriteFont1: menus, dialogue

const
  FontAtlasName* = "Fonts_UiFont"
  FontJsonName* = "UiFont.json"

var
  fontLogHook*: proc(message: string) {.nimcall.} = nil
    ## Diagnostics: the PS3 host installs this so the font atlas upload reports
    ## its result into the boot log (the render layer stays platform-free).
  fonts*: array[FontKind, RhiFont]
  atlasTexture: Texture
  atlasBound = false
  missingFontLogged = false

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
  ##
  ## With no SpriteFont loaded (missing assets, or a host that never called
  ## loadFonts) the pass draws nothing, so report it once: a blank HUD is then
  ## a logged asset problem, not a mystery.
  if fonts[kind].glyphs.len == 0:
    if fontLogHook != nil and not missingFontLogged:
      missingFontLogged = true
      fontLogHook("no glyphs for " & $kind & "; text passes draw nothing")
    return true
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

proc vanillaScale*(kind: FontKind, legacyScale: int): int =
  ## Maps the integer scale a call site used with the old baked backend font
  ## onto the vanilla font that now draws that element.
  ##
  ## The baked font was a 15x14 placeholder, so its scale meant "small /
  ## normal / heading" rather than a pixel size (14, 28, 42 px cells). The
  ## vanilla fonts are much larger per unit: SmallFont is a 28 px line and
  ## SpriteFont1 a 42 px line at scale 1.
  ##
  ## - fontSmall: the old scale 2 was a 28 px cell and SmallFont is a 28 px
  ##   line, so both 1 and 2 land on scale 1 -- the pixel-equivalent size. 3
  ##   keeps a heading at scale 2.
  ## - fontSprite collapses 1 and 2 onto scale 1 (vanilla menu text size) and
  ##   keeps 3 as a heading at scale 2. Anything above 3 is clamped to 2 so a
  ##   heading cannot overflow its row.
  case max(1, legacyScale)
  of 1, 2: 1
  of 3: 2
  else: 2

proc textWidth*(kind: FontKind, s: string, scale = 1): int =
  ## Measured with the same layout (and the same UI-scale snap) the draw pass
  ## uses, so centring and boxes agree with rhiTextFont.
  rhiTextWidth(fonts[kind], s, scale, uiScaleNum, uiScaleDen)

proc lineHeight*(kind: FontKind, scale = 1): int =
  ## Line step as drawn: the 720p line height goes through the same snap.
  uiPx(max(1, fonts[kind].lineHeight) * scale)

proc fontLineHeight*(kind: FontKind): int =
  ## The font's raw 720p line height, before the UI scale. Layout code that
  ## works in UI space (dialogue box sizing, pagination) must use this with its
  ## own scale; lineHeight() above is already mapped to the screen and would be
  ## scaled a second time when multiplied again.
  max(1, fonts[kind].lineHeight)

proc textHeight*(kind: FontKind, s: string, scale = 1): int =
  ## Tallest glyph box in the text, snapped per edge like the draw pass (the
  ## top edge is the glyph's yOffset, the bottom edge yOffset + h). Used for
  ## vertical centring; zero when the text maps nothing.
  if scale <= 0:
    return 0
  let f = fonts[kind]
  for rune in s.runes:
    let i = f.rhiGlyphIndex(int32(rune))
    if i >= 0:
      let glyph = f.glyphs[i]
      result = max(result, uiPx(int(glyph.yOffset) + int(glyph.h) * scale) -
                           uiPx(int(glyph.yOffset)))

proc textCmds*(cmds: ptr RhiCmd, index, maxCommands: cint, kind: FontKind,
               x, y: cint, s: string, scale: cint, tint: uint32): cint =
  ## Emits the SpriteFont layout at the current UI scale (ui_scale owns the
  ## 720p -> screen snap; rhiTextFont applies it to every glyph edge). The
  ## atlas is shared, so no binding is needed here beyond beginText at the
  ## start of the pass. This is the only text path in the game.
  ##
  ## x/y are expected in 720p UI space like every other coordinate that goes
  ## through ui_scale. Call sites that already snapped their origin with uiPx
  ## would snap it twice (<= 1 px drift); pass the raw 720p position instead.
  cint(rhiTextFont(cmds, int(index), int(maxCommands), fonts[kind],
                   int32(x), int32(y), s, int(scale), tint,
                   uiScaleNum, uiScaleDen))
