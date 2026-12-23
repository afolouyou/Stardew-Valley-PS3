## Climate presentation (Wave 5 climate lane): turns the day/night light
## colour and the particle state into submission-ordered scene quads.
##
## Output is plain SceneQuad values, so the module stays unit-testable on the
## host and the Session emits them through the existing emitSceneQuad path.
## Nothing here mutates sim state.
##
## Vanilla draw order reproduced: lighting composite first
## (DrawLightmapOnScreen, Game1.cs:14217-14233), then the white lightning flash
## (Game1.cs:14188-14196), then weather particles (drawWeather,
## Game1.cs:14310-14394). The port draws this pass after the world quads and
## before the HUD.

import std/math
import ../sim/[calendar, climate_visual, lighting]
import ./scene

const
  ## Cursors atlas cells reused by the weather (LooseSprites/Cursors is
  ## already bound at CursorsSlot, so the climate pass needs no new texture).
  SnowFlakeSrcX* = 368
  SnowFlakeSrcY* = 192
  DebrisSrcX* = 352
  DebrisSrcY* = 1184      ## + 16 * which (WeatherDebris.cs:44-65)
  DebrisSnowSrcX* = 391   ## + 4 * n, 4x4 (WeatherDebris.cs:63)
  DebrisSnowSrcY* = 1236
  ## 0.8 * options.snowTransparency at the default 1.0 (Game1.cs:14353).
  SnowAlpha* = 204
  ## Fallback rain streak (used when no rain atlas slot is free): a thin
  ## light-blue rect instead of the 64x64 TileSheets/rain quad.
  RainWidth* = 3
  RainHeight* = 18
  RainAlpha* = 190
  GreenRainTint* = 0x64FF64'u32
  RainTint* = 0xC8DCFF'u32
  ## drawWeather's rain colours (Game1.cs:14383-14384): white for rain and
  ## Color.LimeGreen for green rain.
  RainSpriteColor* = 0xFFFFFF'u32
  GreenRainSpriteColor* = 0x32CD32'u32
  RainCell* = 16          ## Standard-tile-sheet cell of TileSheets/rain.
  RainScale* = 4          ## Drawn 4x -> 64x64 per drop.

proc addBlendQuad(quads: var seq[SceneQuad], x, y, w, h: int, overlay: Overlay) =
  if overlay.alpha == 0 or w <= 0 or h <= 0:
    return
  quads.add SceneQuad(kind: quadBlend, dstX: x, dstY: y, dstW: w, dstH: h,
                      color: (uint32(overlay.alpha) shl 24) or
                             (overlay.color and 0x00FFFFFF'u32))

proc addSpriteQuad(quads: var seq[SceneQuad], slot, texW, texH: int,
                   x, y, w, h, srcX, srcY, srcW, srcH: int,
                   alpha: uint8 = 255, color: uint32 = 0x00FFFFFF'u32) =
  if slot < 0 or texW <= 0 or texH <= 0 or w <= 0 or h <= 0:
    return
  quads.add SceneQuad(kind: quadSprite, slot: slot, dstX: x, dstY: y,
                      dstW: w, dstH: h, srcX: srcX, srcY: srcY, srcW: srcW,
                      srcH: srcH, texW: texW, texH: texH,
                      color: color, alpha: alpha)

proc buildClimateQuads*(state: ClimateState, quads: var seq[SceneQuad],
                        screenW, screenH: int, light: LightRgb,
                        outdoors, rainingHere, mine: bool,
                        cursorsSlot, cursorsW, cursorsH: int,
                        rainSlot = -1, rainTexW = 0, rainTexH = 0,
                        cameraX = 0, cameraY = 0) =
  ## Fill `quads` with this frame's climate pass (it is cleared first).
  ##
  ## `light` is the composited colour from sim/lighting.compositedLight and
  ## `mine` disables the pass: a mine floor has its own lighting
  ## (MineShaft.getLightingColor, Game1.cs:14306) that this lane does not
  ## model.
  quads.setLen(0)
  if mine:
    return
  # --- lighting ---------------------------------------------------------
  # A white light produces alpha 0 layers and emits nothing, which is the
  # same gate as Game1.drawLighting (Game1.cs:6544).
  let layers = overlayFor(light)
  addBlendQuad(quads, 0, 0, screenW, screenH, layers.shade)
  addBlendQuad(quads, 0, 0, screenW, screenH, layers.tint)
  if outdoors and rainingHere:
    # DrawLightmapOnScreen's extra OrangeRed * 0.45 wash
    # (Game1.cs:14228-14230) is a reverse-subtract, approximated as a mild
    # dark shade.
    addBlendQuad(quads, 0, 0, screenW, screenH,
                 Overlay(color: 0x000000, alpha: 48))
  # --- lightning flash --------------------------------------------------
  if state.flash > 0.0:
    addBlendQuad(quads, 0, 0, screenW, screenH,
                 Overlay(color: 0xFFFFFF,
                         alpha: uint8(min(255.0, state.flash * 255.0))))
  # --- lightning bolt (Utility.drawLightningBolt, Utility.cs:3291-3306) ---
  # The bolt is a world-space temporary sprite, so it is drawn before the
  # weather particles but scrolled by the camera. Nothing shows during the
  # 200 ms delayBeforeAnimationStart.
  if state.boltActive and state.boltDelayMs <= 0 and state.boltAlpha > 0.0:
    let alpha = uint8(min(255.0, float(state.boltAlpha) * 255.0))
    let srcX = 644
    let srcY = 1078
    let drawW = BoltSourceW * BoltScale
    let drawH = BoltSourceH * BoltScale
    let baseX = int(state.boltX) - drawW div 2 - cameraX
    var segY = int(state.boltY) - drawH - cameraY
    for i in 0 ..< state.boltSegments:
      addSpriteQuad(quads, cursorsSlot, cursorsW, cursorsH,
                    baseX, segY, drawW, drawH, srcX, srcY,
                    BoltSourceW, BoltSourceH, alpha)
      segY -= drawH
  # --- weather particles (outdoors only, drawWeather's IsOutdoors gate) --
  if not outdoors:
    return
  case state.sky
  of skySnow:
    # Game1.cs:14343-14356: a 64 px grid of 16x16 Cursors flakes, animated by
    # the game clock.
    let srcX = SnowFlakeSrcX + (int(state.totalMs mod 1200) div 75) * 16
    var y = -64.0 + state.snowPhaseY
    while y < float32(screenH):
      var x = -64.0 + state.snowPhaseX
      while x < float32(screenW):
        addSpriteQuad(quads, cursorsSlot, cursorsW, cursorsH,
                      int(x), int(y), 64, 64, srcX, SnowFlakeSrcY, 16, 16,
                      SnowAlpha)
        x += 64.0
      y += 64.0
  of skyDebris:
    # WeatherDebris.draw (WeatherDebris.cs:143-146): 3x scale, Cursors cells.
    for i in 0 ..< state.debrisCount:
      let p = state.debris[i]
      if p.which == 3:
        addSpriteQuad(quads, cursorsSlot, cursorsW, cursorsH,
                      int(p.x), int(p.y), 12, 12,
                      DebrisSnowSrcX + (i mod 5) * 4, DebrisSnowSrcY, 4, 4)
      else:
        addSpriteQuad(quads, cursorsSlot, cursorsW, cursorsH,
                      int(p.x), int(p.y), 48, 48,
                      DebrisSrcX + p.animationIndex * 16,
                      DebrisSrcY + p.which * 16, 16, 16)
  of skyRain, skyStorm, skyGreenRain:
    # Rain drops as thin streaks: frame 0 is the falling drop, frames 1..3 the
    # splash. Green rain draws the same drop twice in LimeGreen
    # (Game1.cs:14379-14391).
    let green = state.sky == skyGreenRain
    let tint = if green: GreenRainTint else: RainTint
    let passes = if green: 2 else: 1
    let useSprites = rainSlot >= 0 and rainTexW > 0 and rainTexH > 0
    let spriteColor = if green: GreenRainSpriteColor else: RainSpriteColor
    for i in 0 ..< MaxRainDrops:
      let drop = state.rain[i]
      let x = int(drop.x) + 8
      let y = int(drop.y) + 8
      for pass in 0 ..< passes:
        if useSprites:
          # drawWeather (Game1.cs:14387-14391): the standard-tile-sheet cell
          # `frame + (green ? 4 : 0)`, drawn 4x at the drop position with no
          # per-pass offset (green rain simply draws the same drop twice).
          let frame = drop.frame + (if green: 4 else: 0)
          addSpriteQuad(quads, rainSlot, rainTexW, rainTexH,
                        int(drop.x), int(drop.y),
                        RainCell * RainScale, RainCell * RainScale,
                        (frame mod 4) * RainCell, (frame div 4) * RainCell,
                        RainCell, RainCell, 255, spriteColor)
        else:
          let ox = pass * 12
          let oy = pass * 12
          if drop.frame == 0:
            quads.add SceneQuad(kind: quadFill, dstX: x + ox, dstY: y + oy,
                                dstW: RainWidth, dstH: RainHeight, color: tint)
          else:
            quads.add SceneQuad(kind: quadFill, dstX: x + ox, dstY: y + oy,
                                dstW: 8, dstH: 3, color: tint)
  of skyClear:
    discard

proc climateQuadBudget*(screenW, screenH: int): int =
  ## Upper bound for the climate pass, used by the command-budget test:
  ## 2 lighting layers + 1 rain wash + 1 flash, snow grid, or the worst of
  ## (green rain 2x70, debris 64) plus the same fixed layers.
  let fixed = 4
  let snow = ((screenW + 63) div 64 + 1) * ((screenH + 63) div 64 + 1)
  fixed + max(snow, max(MaxRainDrops * 2, MaxDebris))
