## Fishing presentation: the bobber and line in the world, and the BobberBar
## minigame panel. Pure command building - no mutable state and no gameplay
## rules: the caller passes the pure sim state (sim/fishing.nim).
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   StardewValley.Menus/BobberBar.cs:247-287   panel position and clamping
##   StardewValley.Menus/BobberBar.cs:667-690   every source rect and offset
##   StardewValley.Tools/FishingRod.cs:1420-1569  bobber and line in the world
##
## The world bobber samples TileSheets/bobbers (39 styles of 16x32 in an
## 8-column grid, BobbersSlot=13); an unbound atlas falls back to the
## procedural two-tone placeholder. The minigame art comes from
## LooseSprites/Cursors, already bound.

import std/math
import bones_rhi
import ../sim/[crab_pot, fishing]
import ../ui/[hud, ui_scale]
import ./[hud_view, scene]

const
  ## BobberBar source rectangles in LooseSprites/Cursors (BobberBar.cs:667-679).
  BubbleSrc*: SrcRect = (652, 1685, 52, 157)     # :667
  TrackSrc*: SrcRect = (644, 1999, 38, 150)      # :668
  BarTopSrc*: SrcRect = (682, 2078, 9, 2)        # :669
  BarMidSrc*: SrcRect = (682, 2081, 9, 1)        # :670
  BarBottomSrc*: SrcRect = (682, 2085, 9, 2)     # :671
  ReelSrc*: SrcRect = (257, 1990, 5, 10)         ## :672
  FishSrc*: SrcRect = (614, 1840, 20, 20)        ## :679 (boss adds 20 to x)
  TreasureSrc*: SrcRect = (638, 1865, 20, 24)    ## :684

  ## The minigame sprites draw at 4x, the fish at 2x (BobberBar.cs:669-679).
  MiniZoom* = 4
  FishZoom* = 2

  ## TileSheets/bobbers cell (FishingRod.cs:35, :1395).
  BobberCellW* = 16
  BobberCellH* = 32
  BobberZoom* = 4          ## world sprite scale, FishingRod.cs:1363

  ## Panel box the clamp keeps on screen (BobberBar.cs:277-287).
  PanelWidth* = 96
  PanelHeight* = 636

type
  FishingViewState* = object
    ## Everything the fishing draw reads. Positions are 720p UI reference
    ## pixels; the view maps them through ui_scale.
    screenWidth*, screenHeight*: int
    cursorsSlot*: int
    cursorsTexW*, cursorsTexH*: int
    ## The player's SCREEN-space position (world position minus viewport),
    ## which is what BobberBar.Reposition uses (BobberBar.cs:251-275).
    playerX*, playerY*: int
    facing*: int            ## 0 up, 1 right, 2 down, 3 left
    ## Bobber in screen space, drawn only while it is in the water.
    bobberX*, bobberY*: int
    bobberInWater*: bool
    ## TileSheets/bobbers. width 0 = not bound: the placeholder is drawn.
    bobbersSlot*, bobbersTexW*, bobbersTexH*: int
    bobberStyle*: int        ## 0..38, Farmer.bobberStyle (FishingRod.cs:730-738)
    bar*: BobberBar
    pulseMs*: int            ## animation clock for the out-of-zone pulse
    ## Fish splash point (GameLocation.cs:1507-1517, :4099-4130). Screen-space
    ## top-left of the splash tile and the animation clock.
    splashActive*: bool
    splashX*, splashY*: int
    splashFrenzy*: bool
    splashMs*: int

proc barPanelOrigin*(state: FishingViewState): tuple[x, y: int] =
  ## BobberBar.Reposition (BobberBar.cs:247-287) in 720p reference pixels.
  ## Facing right puts the panel to the player's left too; facing left moves
  ## it 192 px right of the player and flips the bubble.
  var x: int
  var y: int
  if state.facing == 3:
    x = state.playerX + 128          # :258-260
  else:
    x = state.playerX - 64 - 132     # :253, :263, :269
  y = state.playerY - 274 - 64       # :276 (viewport + 64)
  if x + PanelWidth > state.screenWidth:   # :277-281
    x = state.screenWidth - PanelWidth
  elif x < 0:
    x = 0
  if y < 0:                          # :282-287
    y = 0
  elif y + PanelHeight > state.screenHeight:
    y = state.screenHeight - PanelHeight
  (x: x, y: y)

proc redToGreenLerp*(power: float64): uint32 =
  ## Utility.getRedToGreenLerpColor (Utility.cs:5113-5116), used by the
  ## progress bar. Truncation matches the C# (int) casts.
  let r = if power <= 0.5: 255.0 else: (1.0 - power) * 2.0 * 255.0
  let g = min(255.0, power * 2.0 * 255.0)
  0xFF000000'u32 or (uint32(r) shl 16) or (uint32(g) shl 8)

proc fill(commands: ptr RhiCmd, index, maxCommands: cint,
          x, y, w, h: int, argb: uint32): cint =
  ## bones_rhi.uiFill with plain ints (its ABI is int32).
  cint(uiFill(commands, int(index), int(maxCommands),
              cint(x), cint(y), cint(w), cint(h), argb))

proc emitSprite(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                slot, texW, texH: int, dstX, dstY, dstW, dstH: int,
                src: SrcRect, color: uint32, alpha: uint8,
                flipX = false) =
  ## One atlas cell through the shared scene emitter (texel-centre UVs).
  if index >= maxCommands:
    return
  emitSceneQuad(commands, int(index), SceneQuad(
    kind: quadSprite, slot: slot,
    dstX: dstX, dstY: dstY, dstW: dstW, dstH: dstH,
    srcX: src.x, srcY: src.y, srcW: src.w, srcH: src.h,
    texW: texW, texH: texH, color: color, alpha: alpha, flipX: flipX))
  inc index

proc emitScaledSprite(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                      slot, texW, texH, x, y, srcW, srcH, zoom: int,
                      src: SrcRect, color: uint32, alpha: uint8,
                      flipX = false) =
  ## A whole atlas cell at an integer zoom: position and size go through
  ## ui_scale so the cell lands on whole screen pixels (ui_scale.uiZoom).
  let z = uiZoom(zoom)
  emitSprite(commands, index, maxCommands, slot, texW, texH,
             uiPx(x), uiPx(y), srcW * z, srcH * z, src, color, alpha, flipX)

proc drawBobber*(commands: ptr RhiCmd, count, maxCommands: cint,
                 state: FishingViewState): cint =
  ## World bobber and fishing line (FishingRod.cs:1420-1569). These are world
  ## coordinates, already in screen pixels: unlike the minigame panel they do
  ## NOT go through ui_scale (the world camera works in real pixels). Until
  ## tools/assetdump emitted TileSheets/bobbers the bobber was a two-tone
  ## placeholder; the line is two 1 px axis segments because the renderer has
  ## no rotated quads.
  result = count
  if not state.bobberInWater:
    return
  let tipX = state.playerX
  let tipY = state.playerY - 20
  let bobX = state.bobberX
  let bobY = state.bobberY
  let line = 0x40FFFFFF'u32           # thin white line, low alpha
  let midY = (tipY + bobY) div 2
  result = fill(commands, result, maxCommands,
                       tipX, min(tipY, midY), 1,
                       abs(midY - tipY), line)
  result = fill(commands, result, maxCommands,
                       min(tipX, bobX), midY, abs(bobX - tipX),
                       1, line)
  result = fill(commands, result, maxCommands,
                       bobX, min(midY, bobY), 1,
                       abs(bobY - midY), line)
  if state.bobbersSlot >= 0 and state.bobbersTexW > 0 and state.bobbersTexH > 0:
    # Real bobber: the BOTTOM 16x16 half of the style's 16x32 cell, drawn at
    # 4x centred on the bobber with origin (8,8) (FishingRod.cs:1395-1398).
    # The cell grid is 8 columns wide, so style -> (style mod 8, style div 8).
    let columns = max(1, state.bobbersTexW div BobberCellW)
    let style = max(0, state.bobberStyle)
    let srcX = (style mod columns) * BobberCellW
    let srcY = (style div columns) * BobberCellH + BobberCellH div 2
    emitSprite(commands, result, maxCommands, state.bobbersSlot,
               state.bobbersTexW, state.bobbersTexH,
               # origin (8,8) at the 4x zoom keeps the cell centred:
               # the top-left sits 8*4 px up and left of the bobber.
               state.bobberX - 8 * BobberZoom,
               state.bobberY - 8 * BobberZoom,
               BobberCellW * BobberZoom, (BobberCellH div 2) * BobberZoom,
               (x: srcX, y: srcY, w: BobberCellW, h: BobberCellH div 2),
               0xFFFFFF'u32, 255, state.facing == 1)
  else:
    # Placeholder until the atlas is bound: red cap over a white body.
    result = fill(commands, result, maxCommands,
                         bobX - 4, bobY - 12, 8, 8,
                         0xFFD02020'u32)
    result = fill(commands, result, maxCommands,
                         bobX - 4, bobY - 4, 8, 8,
                         0xFFF0F0F0'u32)

proc drawFishSplash*(commands: ptr RhiCmd, count, maxCommands: cint,
                     state: FishingViewState): cint =
  ## Fish splash point animation (GameLocation.updateFishSplashAnimation,
  ## GameLocation.cs:1507-1517, and the per-tick particle rolls at
  ## :4099-4130). The port draws a procedural expanding ripple instead of the
  ## Cursors TemporaryAnimatedSprite 51 frames, whose frame table is not in the
  ## staged data. A frenzy draws a second, wider ring and a brighter tint.
  ## World coordinates are already screen pixels, so nothing goes through
  ## ui_scale.
  result = count
  if not state.splashActive:
    return
  let cx = state.splashX + 32
  let cy = state.splashY + 32
  let period = if state.splashFrenzy: 160 else: 240
  let phase = (max(0, state.splashMs) div period) mod 4
  let radius = 8 + phase * 6
  let alpha = uint32(max(0.15, 0.8 - float64(phase) * 0.18) * 255.0)
  let tint =
    if state.splashFrenzy: (alpha shl 24) or 0x00FFFF'u32
    else: (alpha shl 24) or 0x66DDFF'u32
  let thickness = if state.splashFrenzy: 3 else: 2
  # Four sides of a square ripple.
  result = fill(commands, result, maxCommands, cx - radius, cy - radius,
                radius * 2, thickness, tint)
  result = fill(commands, result, maxCommands, cx - radius, cy + radius,
                radius * 2, thickness, tint)
  result = fill(commands, result, maxCommands, cx - radius, cy - radius,
                thickness, radius * 2, tint)
  result = fill(commands, result, maxCommands, cx + radius, cy - radius,
                thickness, radius * 2, tint)
  # Centre glint.
  result = fill(commands, result, maxCommands, cx - 2, cy - 2, 4, 4,
                0xFFFFFFFF'u32)
  if state.splashFrenzy:
    # Second, wider ring plus four spray pixels (the frenzy doubles the
    # splash particle roll, GameLocation.cs:4107-4116).
    let wide = radius + 10
    result = fill(commands, result, maxCommands, cx - wide, cy - wide,
                  wide * 2, 2, tint)
    result = fill(commands, result, maxCommands, cx - wide, cy + wide,
                  wide * 2, 2, tint)
    result = fill(commands, result, maxCommands, cx - wide, cy - wide,
                  2, wide * 2, tint)
    result = fill(commands, result, maxCommands, cx + wide, cy - wide,
                  2, wide * 2, tint)
    for i in 0 ..< 4:
      let sx = cx + (if i mod 2 == 0: -wide - 4 else: wide + 2)
      let sy = cy + (if i < 2: -wide - 4 else: wide + 2)
      result = fill(commands, result, maxCommands, sx, sy, 3, 3,
                    0xFFFFFFFF'u32)

proc drawFishingBar*(commands: ptr RhiCmd, count, maxCommands: cint,
                     state: FishingViewState): cint =
  ## BobberBar.draw (BobberBar.cs:664-690), MVP subset: bubble, track, the
  ## player's green bar, the progress column, the reel and the fish. Treasure,
  ## sparkle and sonar are later tasks.
  result = count
  if state.cursorsTexW <= 0 or state.cursorsTexH <= 0:
    return
  let (px, py) = barPanelOrigin(state)
  let flip = state.facing == 3         # flipBubble, BobberBar.cs:258-260
  let slot = state.cursorsSlot
  let texW = state.cursorsTexW
  let texH = state.cursorsTexH

  # Bubble behind the player's head (:667). Origin (26,78.5)*4 puts its
  # top-left at x-(flip?44:20), y-16.
  emitScaledSprite(commands, result, maxCommands, slot, texW, texH,
                   px - (if flip: 44 else: 20), py - 16,
                   BubbleSrc.w, BubbleSrc.h, MiniZoom, BubbleSrc,
                   0xFFFFFF'u32, 153)   # Color.White * 0.6
  # Vertical track (:668), origin (18.5,74)*4 -> top-left (x-4, y).
  emitScaledSprite(commands, result, maxCommands, slot, texW, texH,
                   px - 4, py, TrackSrc.w, TrackSrc.h, MiniZoom, TrackSrc,
                   0xFFFFFF'u32, 255)

  # The green bar: two 2 px caps and a stretched 1 px middle (:669-671).
  let barX = px + 64
  let barY = py + 12 + int(state.bar.barPos)
  let barH = int(state.bar.barHeight)
  # Outside the fish zone the bar is white * 0.25 * (round(sin(ms/100), 2) + 2)
  # (BobberBar.cs:669-671): the RGB stays white and the ALPHA pulses between
  # 0.25 and 0.75. The tint field only carries RGB, so the pulse goes in alpha.
  var barAlpha = 255'u8
  if not state.bar.inBar:
    let wobble = round(sin(float(state.pulseMs) / 100.0), 2)
    barAlpha = uint8(clamp(0.25 * (wobble + 2.0), 0.0, 1.0) * 255.0)
  let barTint = 0xFFFFFF'u32
  let z = uiZoom(MiniZoom)
  emitSprite(commands, result, maxCommands, slot, texW, texH,
             uiPx(barX), uiPx(barY), BarTopSrc.w * z, BarTopSrc.h * z,
             BarTopSrc, barTint, barAlpha)
  emitSprite(commands, result, maxCommands, slot, texW, texH,
             uiPx(barX), uiPx(barY + 8), BarMidSrc.w * z,
             uiSpan(0, barH - 16), BarMidSrc, barTint, barAlpha)
  emitSprite(commands, result, maxCommands, slot, texW, texH,
             uiPx(barX), uiPx(barY + barH - 8), BarBottomSrc.w * z,
             BarBottomSrc.h * z, BarBottomSrc, barTint, barAlpha)

  # Progress column: a solid rect tinted red-to-green (:672).
  let progressH = int(580.0 * state.bar.progress)
  if progressH > 0:
    result = fill(commands, result, maxCommands,
                         uiPx(px + 124),
                         uiPx(py + 4 + int(580.0 * (1.0 - state.bar.progress))),
                         uiSpan(0, 16), uiSpan(0, progressH),
                         redToGreenLerp(state.bar.progress))

  # Reel (:673): origin (2,10)*4 -> top-left (x+10, y+474).
  emitScaledSprite(commands, result, maxCommands, slot, texW, texH,
                   px + 10, py + 474, ReelSrc.w, ReelSrc.h, MiniZoom, ReelSrc,
                   0xFFFFFF'u32, 255)
  # Treasure chest (:681-687): origin (10,10)*2, scale 2*treasureScale. The
  # golden chest lives in Cursors_1_6, which the port does not bind, so the
  # ordinary chest is the fallback.
  if state.bar.treasure and state.bar.treasureScale > 0.0:
    let chestZoom = uiZoom(FishZoom)
    let chestW = max(1, int(float(TreasureSrc.w * chestZoom) *
                            state.bar.treasureScale))
    let chestH = max(1, int(float(TreasureSrc.h * chestZoom) *
                            state.bar.treasureScale))
    emitSprite(commands, result, maxCommands, slot, texW, texH,
               uiPx(px + 62 + state.bar.treasureShakeX),
               uiPx(py + 16 + int(state.bar.treasurePosition) +
                    state.bar.treasureShakeY),
               chestW, chestH, TreasureSrc, 0xFFFFFF'u32, 255)
    if state.bar.treasureCatchLevel > 0.0 and not state.bar.treasureCaught:
      result = fill(commands, result, maxCommands,
                    uiPx(px + 64),
                    uiPx(py + 12 + int(state.bar.treasurePosition)),
                    uiSpan(0, 40), uiSpan(0, 8), 0x80696969'u32)
      result = fill(commands, result, maxCommands,
                    uiPx(px + 64),
                    uiPx(py + 12 + int(state.bar.treasurePosition)),
                    uiSpan(0, int(state.bar.treasureCatchLevel * 40.0)),
                    uiSpan(0, 8), 0xFFFFA500'u32)
  # Fish (:679): origin (10,10)*2 -> top-left (x+62, y+16+bobberPosition).
  var fishSrc = FishSrc
  if state.bar.bossFish:
    fishSrc.x += 20
  emitScaledSprite(commands, result, maxCommands, slot, texW, texH,
                   px + 62, py + 16 + int(state.bar.fishPos),
                   fishSrc.w, fishSrc.h, FishZoom, fishSrc,
                   0xFFFFFF'u32, 255)

proc drawCrabPots*(commands: ptr RhiCmd, count, maxCommands: cint,
                   pots: openArray[CrabPotState],
                   cameraX, cameraY, objectsSlot,
                   texW, texH: int): cint =
  ## Placed crab pots in the world, drawn from Maps/springobjects at 4x like
  ## every other placed Object (CrabPot.draw, CrabPot.cs:459-466: the 16x16
  ## cell scaled 4x with the direction offset). World coordinates are screen
  ## pixels, so nothing here goes through ui_scale. Ready pots show the open
  ## lid sprite (tileIndexToShow 714, CrabPot.cs:302-315).
  result = count
  if objectsSlot < 0 or texW <= 0 or texH <= 0:
    return
  const Cell = 16
  let columns = max(1, texW div Cell)
  for pot in pots:
    let spriteIndex =
      if pot.readyForHarvest: CrabPotReadySprite else: CrabPotEmptySprite
    let srcX = (spriteIndex mod columns) * Cell
    let srcY = (spriteIndex div columns) * Cell
    emitSprite(commands, result, maxCommands, objectsSlot, texW, texH,
               pot.tileX * 64 + pot.offsetX - cameraX,
               pot.tileY * 64 + pot.offsetY - cameraY,
               64, 64, (x: srcX, y: srcY, w: Cell, h: Cell),
               0xFFFFFF'u32, 255)
