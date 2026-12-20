## Day/night lighting model (Wave 5 climate lane).
##
## Vanilla keeps two colours and recomputes them every frame:
##
##   Game1.UpdateGameClock            -> Game1.outdoorLight  (Game1.cs:6054-6075)
##   GameLocation._updateAmbientLighting -> Game1.ambientLight (GameLocation.cs:7178-7201)
##
## The lightmap is then composited over the world with a REVERSE-SUBTRACT
## blend (`lightingBlend`, Game1.cs:1183-1188; DrawLightmapOnScreen,
## Game1.cs:14217-14233), so the visible result is `scene - light` (per
## channel, clamped), plus an extra OrangeRed wash while it rains outdoors.
## The PS3 backend only offers alpha blending (RhiKindBlendRect maps to
## SRC_ALPHA/ONE_MINUS_SRC_ALPHA in bones_rhi src/rsx/core.c), so
## render/climate_view approximates the subtraction with a black shade plus a
## complement tint. Everything vanilla computes is reproduced exactly here and
## unit-tested; the overlay mapping is the documented approximation.
##
## Pure sim: imports only ./calendar, never render/ui/platform/host.

import std/[math, options, strutils, tables]
import ./calendar

type
  LightRgb* = object
    ## One XNA Color without alpha (the lighting math only reads RGB; XNA's
    ## `Color * float` scales alpha too, but alpha is opaque white every time
    ## and the composite ignores it).
    r*, g*, b*: uint8

  Overlay* = object
    ## One alpha-blended approximation layer: RGB in the low 24 bits plus an
    ## alpha byte. render/climate_view turns it into a quadBlend quad.
    color*: uint32
    alpha*: uint8

const
  LightWhite* = LightRgb(r: 255, g: 255, b: 255)
  LightBlack* = LightRgb(r: 0, g: 0, b: 0)
  ## GameLocation indoor defaults (GameLocation.cs:477-479, re-set at
  ## :6162-6163 before the map properties can override them).
  IndoorLight* = LightRgb(r: 100, g: 120, b: 30)
  IndoorNightLight* = LightRgb(r: 150, g: 150, b: 30)
  ## Rain ambient light for outdoor locations (GameLocation.cs:7199).
  RainAmbientLight* = LightRgb(r: 255, g: 200, b: 80)

proc parseMapColor*(value: string): Option[LightRgb] =
  ## One `GetMapPropertySplitBySpaces` colour: three integers "r g b"
  ## (GameLocation.TryGetAmbientLightFromMap, GameLocation.cs:7203-7220).
  ## A malformed value returns none so the caller keeps its default, exactly
  ## like the vanilla `if (TryGetAmbientLightFromMap(...))` guard.
  let parts = value.splitWhitespace()
  if parts.len != 3:
    return none(LightRgb)
  var channels: array[3, int]
  for i in 0 .. 2:
    try:
      channels[i] = parseInt(parts[i])
    except ValueError:
      return none(LightRgb)
  some(LightRgb(r: uint8(clamp(channels[0], 0, 255)),
                g: uint8(clamp(channels[1], 0, 255)),
                b: uint8(clamp(channels[2], 0, 255))))

proc ambientLightColors*(properties: Table[string, string],
                         day = IndoorLight,
                         night = IndoorNightLight): tuple[day, night: LightRgb] =
  ## GameLocation.setUpLocationSpecificFlair's map overrides
  ## (GameLocation.cs:6162-6181):
  ##
  ##   indoorLightingColor     = AmbientLight      (default 100,120,30)
  ##   indoorLightingNightColor = AmbientNightLight (default 150,150,30)
  ##
  ## A present but malformed property is ignored (the vanilla helper returns
  ## false and logs). A valid white AmbientLight becomes black, and a missing
  ## AmbientNightLight copies the resolved day colour rather than the default
  ## night colour. When AmbientLight is absent both defaults stay untouched.
  result = (day: day, night: night)
  if not properties.hasKey("AmbientLight"):
    return
  let parsedDay = parseMapColor(properties["AmbientLight"])
  if parsedDay.isNone:
    return
  var resolvedDay = parsedDay.get
  if resolvedDay == LightWhite:
    resolvedDay = LightBlack
  result.day = resolvedDay
  if properties.hasKey("AmbientNightLight"):
    let parsedNight = parseMapColor(properties["AmbientNightLight"])
    if parsedNight.isSome:
      result.night = parsedNight.get
    else:
      result.night = resolvedDay
  else:
    result.night = resolvedDay

proc `*`*(c: LightRgb, factor: float): LightRgb =
  ## XNA Color * float: per-channel scale, truncated to a byte and clamped
  ## (Microsoft.Xna.Framework.Color operator*). Alpha is dropped here.
  let f = max(0.0, factor)
  LightRgb(r: uint8(min(255.0, float(c.r) * f)),
           g: uint8(min(255.0, float(c.g) * f)),
           b: uint8(min(255.0, float(c.b) * f)))

proc lerpLight*(a, b: LightRgb, t: float): LightRgb =
  ## Color.Lerp: byte channels interpolated with the clamped weight.
  let w = clamp(t, 0.0, 1.0)
  proc mix(x, y: uint8): uint8 =
    uint8(clamp(int(round(float(x) + (float(y) - float(x)) * w)), 0, 255))
  LightRgb(r: mix(a.r, b.r), g: mix(a.g, b.g), b: mix(a.b, b.b))

proc toArgb*(c: LightRgb): uint32 =
  (uint32(c.r) shl 16) or (uint32(c.g) shl 8) or uint32(c.b)

proc startingToGetDarkTime*(season: Season, inIslandContext = false): int =
  ## Game1.getStartingToGetDarkTime (Game1.cs:4501-4513): island context is
  ## always 18:00, otherwise Fall 17:00, Winter 15:00 and Spring/Summer 18:00.
  if inIslandContext:
    return 1800
  case season
  of Fall: 1700
  of Winter: 1500
  else: 1800

proc trulyDarkTime*(season: Season, inIslandContext = false): int =
  ## Game1.getTrulyDarkTime = starting + 200 (Game1.cs:4553-4556).
  startingToGetDarkTime(season, inIslandContext) + 200

proc moderatelyDarkTime*(season: Season, inIslandContext = false): int =
  ## Game1.getModeratelyDarkTime (Game1.cs:4549-4551).
  (trulyDarkTime(season, inIslandContext) +
   startingToGetDarkTime(season, inIslandContext)) div 2

proc isStartingToGetDarkOut*(timeOfDay: int, season: Season,
                             inIslandContext = false): bool =
  ## Game1.isStartingToGetDarkOut (Game1.cs:4496-4499).
  timeOfDay >= startingToGetDarkTime(season, inIslandContext)

proc isDarkOut*(timeOfDay: int, season: Season, inIslandContext = false): bool =
  ## Game1.isDarkOut (Game1.cs:4486-4489).
  timeOfDay >= trulyDarkTime(season, inIslandContext)

proc eveningColor*(season: Season): LightRgb =
  ## Game1.eveningColor, assigned per season when a location loads
  ## (Game1.cs:9176-9259): yellow for Spring/Summer/Fall, a warmer cream for
  ## Winter.
  if season == Winter: LightRgb(r: 245, g: 225, b: 170)
  else: LightRgb(r: 255, g: 255, b: 0)

proc clockPseudoTime*(timeOfDay: int): int =
  ## `int num = (int)((float)(timeOfDay - timeOfDay % 100) + (float)(timeOfDay
  ## % 100 / 10) * 16.66f)` shared by both dusk branches (Game1.cs:6058, :6064).
  ## Integer division for the minutes part matters: 18:30 -> 1800 + 3 * 16.66,
  ## and vanilla truncates the whole expression to int before using it, so the
  ## fractional .98 of 1849.98 is discarded here too.
  int(float(timeOfDay - timeOfDay mod 100) +
      float(timeOfDay mod 100 div 10) * 16.66)

proc outdoorLight*(timeOfDay: int, gameTimeIntervalMs, realMsPerTenMinutes: float,
                   season: Season, isRaining: bool,
                   ambient: LightRgb = LightWhite,
                   inIslandContext = false): LightRgb =
  ## Game1.UpdateGameClock's four outdoorLight branches (Game1.cs:6056-6074).
  ## `gameTimeIntervalMs` is the port's GameClock.accumulatedMs (ms into the
  ## current ten-minute step) and `realMsPerTenMinutes` is
  ## RealMsPerTenGameMinutes (7000), matching vanilla's statics.
  let start = startingToGetDarkTime(season, inIslandContext)
  let truly = start + 200
  let base = if isRaining: ambient else: eveningColor(season)
  let subStep = gameTimeIntervalMs / realMsPerTenMinutes * 16.6
  if timeOfDay >= truly:
    let num = clockPseudoTime(timeOfDay)
    let factor = min(0.93, 0.75 + (float(num) - float(truly) + subStep) * 0.000625)
    base * factor
  elif timeOfDay >= start:
    let num = clockPseudoTime(timeOfDay)
    let factor = min(0.93, 0.3 + (float(num) - float(start) + subStep) * 0.00225)
    base * factor
  elif isRaining:
    ambient * 0.3
  else:
    ambient

proc indoorAmbient*(timeOfDay: int, gameTimeIntervalMs: float,
                     season: Season,
                     indoor: LightRgb = IndoorLight,
                     night: LightRgb = IndoorNightLight,
                     inIslandContext = false,
                     lightLevel = 0.0): LightRgb =
  ## The indoor half of GameLocation._updateAmbientLighting
  ## (GameLocation.cs:7182-7195): from dusk on, blend day -> night over the
  ## 120 in-game minutes before truly-dark; otherwise the day colour.
  ## `startTime` adds the elapsed fraction of the current in-game minute
  ## (realMsPerGameMinute = 700, Game1.cs:185).
  ##
  ## `lightLevel` is GameLocation.lightLevel (GameLocation.cs:342-343, a
  ## persisted NetFloat): vanilla blends when the clock says dusk OR the
  ## location's own light is on (:7186). Before that light is modelled by the
  ## runtime this stays 0, which is exactly the old behavior.
  let truly = trulyDarkTime(season, inIslandContext)
  if isStartingToGetDarkOut(timeOfDay, season, inIslandContext) or lightLevel > 0:
    let startTime = timeOfDay + int(gameTimeIntervalMs / 700.0)
    let minutesBetween = convertTimeToMinutes(truly) -
      convertTimeToMinutes(startTime)
    let t = 1.0 - clamp(float(minutesBetween) / 120.0, 0.0, 1.0)
    lerpLight(indoor, night, t)
  else:
    indoor

proc ambientLight*(outdoors, ignoreOutdoorLighting, isRaining: bool,
                   timeOfDay: int, gameTimeIntervalMs: float, season: Season,
                   indoor: LightRgb = IndoorLight,
                   night: LightRgb = IndoorNightLight,
                   inIslandContext = false,
                   lightLevel = 0.0): LightRgb =
  ## GameLocation._updateAmbientLighting (GameLocation.cs:7178-7201): an
  ## outdoor location gets rain-orange or white; any indoor location (or one
  ## ignoring outdoor light, like a mine entrance) blends its own palette.
  if not outdoors or ignoreOutdoorLighting:
    indoorAmbient(timeOfDay, gameTimeIntervalMs, season, indoor, night,
                  inIslandContext, lightLevel)
  elif isRaining:
    RainAmbientLight
  else:
    LightWhite

proc compositedLight*(outdoor, ambient: LightRgb, outdoors,
                      isRaining: bool): LightRgb =
  ## The colour DrawLighting hands to the lightmap
  ## (Game1.cs:14306-14307): outdoorLight when the ambient is white or the
  ## player is outdoors in the rain, otherwise ambientLight.
  if (ambient.r == 255 and ambient.g == 255 and ambient.b == 255) or
     (outdoors and isRaining):
    outdoor
  else:
    ambient

proc shouldDrawLighting*(outdoor, ambient: LightRgb, outdoors: bool): bool =
  ## Game1.drawLighting gate (Game1.cs:6544): outdoors only when a light
  ## colour is not white; indoors whenever the ambient differs. The mine has
  ## its own lighting and is handled by the caller.
  let outdoorWhite = outdoor.r == 255 and outdoor.g == 255 and outdoor.b == 255
  let ambientWhite = ambient.r == 255 and ambient.g == 255 and ambient.b == 255
  (outdoors and not outdoorWhite) or not ambientWhite

proc overlayFor*(light: LightRgb): tuple[shade, tint: Overlay] =
  ## Alpha-blend approximation of `scene - light`.
  ##
  ## shade: black at alpha = max(r,g,b), i.e. the strongest subtracted
  ##        channel. For a white light this is 0 (no quad is emitted) and for
  ##        the night cap (237,237,0) it is 237 (the scene goes almost black,
  ##        like the clamped subtraction).
  ## tint:  the complement (255-r, 255-g, 255-b) at a small alpha that grows
  ##        with the colour's saturation, restoring the hue shift subtraction
  ##        produces (yellow night leaves a blue cast, indoor green a pink one).
  ## A white light returns two zero layers, mirroring Game1.drawLighting's
  ## "skip when the light is white" gate (Game1.cs:6544).
  if light.r == 255 and light.g == 255 and light.b == 255:
    return (shade: Overlay(color: 0x000000, alpha: 0),
            tint: Overlay(color: 0x000000, alpha: 0))
  let mx = max(light.r, max(light.g, light.b))
  let mn = min(light.r, min(light.g, light.b))
  let complement = (uint32(255 - light.r) shl 16) or
    (uint32(255 - light.g) shl 8) or uint32(255 - light.b)
  (shade: Overlay(color: 0x000000, alpha: uint8(mx)),
   tint: Overlay(color: complement,
                 alpha: uint8((int(mx) - int(mn)) * 60 div 255)))
