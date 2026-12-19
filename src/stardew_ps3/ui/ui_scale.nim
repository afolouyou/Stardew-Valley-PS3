## The single UI scale point.
##
## The UI is authored in 720p reference pixels (1280x720). Every destination
## coordinate that reaches the command buffer is mapped to the screen through
## the functions here, so an explicit 150% choice scales the whole UI
## composition in exactly one place instead of re-tuning hundreds of literals.
## Auto is 100%, vanilla's default (see uiScaleForScreenHeight).
##
## THE RULE (documented here because it is what keeps the atlas from
## shimmering):
##
##   uiPx(v)  = floorDiv(v * num + den div 2, den)   # half-up, floor elsewhere
##   uiSpan(a, b) = uiPx(b) - uiPx(a)                # size between two edges
##
## - Round EDGES, never sizes: a rect becomes (uiPx(x), uiPx(y),
##   uiSpan(x, x + w), uiSpan(y, y + h)). Two adjacent rects that shared an
##   edge in 720p still share it afterwards, so no seams or overlaps appear.
## - Half-up with floor division keeps the rule symmetric for negative
##   coordinates (the title artwork lives at y = -900 and -1080).
## - Source rectangles and UVs are NEVER scaled. An atlas cell keeps its
##   texels; only where it lands on screen changes.
## - Stand-alone atlas sprites snap their integer zoom first (uiZoom), so a
##   source texel still maps to a whole number of destination pixels and the
##   sampled grid stays uniform. A stretched strip (gradient, hill band) is
##   already non-uniform by design and only needs uiSpan.
##
## At num == den == 1 (the default) every function is the identity: wiring
## this module in changes nothing until a scale is set.

import std/math

var
  uiScaleNum* = 1
  uiScaleDen* = 1

proc setUiScale*(num, den: int) =
  ## Sets the UI scale as num/den (e.g. 3/2 for 150%). `den` must be > 0.
  doAssert den > 0, "UI scale denominator must be positive"
  doAssert num > 0, "UI scale numerator must be positive"
  uiScaleNum = num
  uiScaleDen = den

proc uiScaleActive*(): bool =
  ## True once a scale other than 100% is in effect.
  uiScaleNum != uiScaleDen

proc uiScreenWidth*(screenWidth: int): int =
  ## The UI-space width of a screen: the inverse of uiPx for whole screens.
  ## 1920 -> 1280 at 150%, unchanged at 100%. UI code uses it when it needs
  ## the 720p equivalent of the real screen to keep a text origin in UI space.
  if uiScaleNum == uiScaleDen:
    screenWidth
  else:
    screenWidth * uiScaleDen div uiScaleNum

proc uiScreenHeight*(screenHeight: int): int =
  ## The UI-space height of a screen (see uiScreenWidth).
  if uiScaleNum == uiScaleDen:
    screenHeight
  else:
    screenHeight * uiScaleDen div uiScaleNum

proc uiScaleForScreenHeight*(screenHeight: int): tuple[num, den: int] =
  ## The host's Auto policy: 100%, matching vanilla's default.
  ##
  ## Options.cs:285 declares `singlePlayerDesiredUIScale = -1f` ("follow the
  ## base zoom"), Options.cs:503-534 resolves it and Game1.cs:3745-3749
  ## substitutes `desiredBaseZoomLevel` when it is negative; that value
  ## defaults to 1f (Options.cs:278). A fresh 1.6.15 install therefore draws
  ## the UI at 100% at every resolution, 1080p included. The UI render target
  ## is screen / uiScale (Game1.cs:2523-2525), i.e. 1920x1080 at 100%, so UI
  ## elements keep their pixel size and edge-anchored widgets pin to the real
  ## screen edges.
  ##
  ## The parameter is kept because callers pass their video mode height and
  ## because the explicit 150% choice still exists in the Options page and in
  ## the desktop `--ui-scale` override. Height does not change the Auto answer.
  discard screenHeight
  (num: 1, den: 1)

proc setUiScaleForScreenHeight*(screenHeight: int) =
  ## Applies the Auto policy above to the scale point.
  let policy = uiScaleForScreenHeight(screenHeight)
  setUiScale(policy.num, policy.den)

proc uiPx*(v: int): int =
  ## One 720p UI coordinate in screen pixels (half-up, floor for negatives).
  if uiScaleNum == uiScaleDen:
    return v
  floorDiv(v * uiScaleNum + uiScaleDen div 2, uiScaleDen)

proc uiSpan*(a, b: int): int =
  ## Distance between two UI edges; use it for widths and heights.
  uiPx(b) - uiPx(a)

proc uiRect*(x, y, w, h: var int) =
  ## Scales a destination rect in place by rounding its two edges per axis.
  let x1 = uiPx(x + w)
  let y1 = uiPx(y + h)
  x = uiPx(x)
  y = uiPx(y)
  w = x1 - x
  h = y1 - y

proc uiZoom*(zoom: int): int =
  ## Integer multiplier for an atlas cell: the 720p zoom scaled and snapped to
  ## an integer (4x -> 6x, 3x -> 5x at 150%), never below 1x.
  max(1, uiPx(zoom))

proc uiSpriteSize*(dstW, dstH: int): tuple[w, h: int] =
  ## Destination size of an atlas sprite at the current UI scale, rounded by
  ## EDGE (uiSpan) so the painted proportion matches the 720p composition.
  ## An integer-zoom snap is deliberately NOT the default here: at 150% a
  ## 3x cell becomes 4.5x, and snapping it to 5x enlarged the title sign past
  ## the screen edge. Callers that need uniform texels (small icon cells whose
  ## scaled zoom is integral) call uiZoom explicitly.
  (w: uiSpan(0, dstW), h: uiSpan(0, dstH))
