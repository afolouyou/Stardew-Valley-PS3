## Minigame presentation: background, play field, text and button chrome.
##
## Every game here is drawn with solid fills and the shared UI font because the
## Minigames atlases are not extracted yet. What each screen will need from the
## asset pipeline is listed in the `Asset needs` comment of its proc; the
## vanilla source rectangles are cited there so the ARQG pass can add them
## without redesigning the layout.
##
## No sprites are sampled, so this view never rebinds a texture slot: it only
## needs FontSlot, which beginText uploads.

import std/[math, tables]
import bones_rhi
import text
import ../sim/minigames
from ../sim/minigames/darts import DartBoardCenter, DartSectors,
  isPerfectVictory, dpAiming, dpCharging, dpFiring, dpShowScore, dpScoring,
  dpGameOver
from ../sim/minigames/calicojack import CalicoCard, dealerTotal, playerTotal
from ../sim/minigames/target import TargetSpawnRight, TargetWidth,
  TargetBonus, TargetDeluxe, TargetFarLane, TargetMiddleLane, TargetNearLane,
  TargetSuperNearLane, TargetBehindLane
import ../sim/minigames/minecart
import ../sim/minigames/prairieking
import ../sim/minigames/wheelspin
import ../sim/minigames/strength
import ../sim/minigames/fishinggame
import ../ui/[minigame_ui, ui_scale]
import ./font

const
  InkWhite = 0xFFFFFFFF'u32
  InkGold = 0xFFFFD24A'u32
  InkRed = 0xFFFF4A4A'u32
  InkGreen = 0xFF5FD35F'u32
  InkBlue = 0xFF6FA8FF'u32
  InkDim = 0xFFB0B0B0'u32

proc fill(commands: ptr RhiCmd; index, maxCommands: cint; x, y, w, h: int;
          argb: uint32): cint =
  ## bones_rhi.uiFill with the project's edge-snapping rule.
  if index >= maxCommands:
    return index
  cint(uiFill(commands, int(index), int(maxCommands),
              cint(uiPx(x)), cint(uiPx(y)), cint(uiSpan(x, x + w)),
              cint(uiSpan(y, y + h)), argb))

proc label(commands: ptr RhiCmd; index, maxCommands: cint; x, y: int;
           s: string; tint = InkWhite; scale = 1; kind = fontSmall): cint =
  textCmds(commands, index, maxCommands, kind, cint(x), cint(y), s,
           cint(scale), tint)

proc textWidthUi(s: string; scale = 1; kind = fontSmall): int =
  rhiTextWidth(fontOf(kind), s, scale, 1, 1)

proc toUi*(v: int): int =
  ## Real screen pixels -> 720p UI space, the inverse of uiPx at the same edge.
  ## The minigame fields are drawn in real pixels while every text pass goes
  ## through textCmds (UI space), so a HUD origin derived from the field must
  ## cross this boundary exactly once or 1080p draws it 1.5x too far out.
  if uiScaleNum == uiScaleDen: v
  else: v * uiScaleDen div uiScaleNum

proc lineStep(scale = 1; gap = MinigameLineGap): int =
  ## Pitch between two stacked HUD lines in 720p UI space. The small font's
  ## line is 28 px, so a fixed 16 px pitch used to overlap every row; deriving
  ## it from the font keeps the rows legible at any text scale.
  lineAdvance(scale, fontLineHeight(fontSmall), gap)

proc centered(commands: ptr RhiCmd; index, maxCommands: cint; centerX, y: int;
              s: string; tint = InkWhite; scale = 1;
              kind = fontSmall): cint =
  label(commands, index, maxCommands,
        centerX - textWidthUi(s, scale, kind) div 2, y, s, tint, scale, kind)

proc panel(commands: ptr RhiCmd; index, maxCommands: cint; x, y, w, h: int;
           body, border: uint32; thickness = 2): cint =
  ## A bordered box: border ring then the body inset by the ring.
  result = fill(commands, index, maxCommands, x, y, w, h, border)
  result = fill(commands, result, maxCommands, x + thickness, y + thickness,
                w - thickness * 2, h - thickness * 2, body)

proc drawButtons(commands: ptr RhiCmd; index, maxCommands: cint;
                 actions: openArray[MinigameAction]; selected: int;
                 screenWidth, screenHeight: int): cint =
  ## One column of buttons; the selected row gets the gold frame.
  result = index
  ## The button boxes are 720p UI space (ui/minigame_ui), so the layout gets
  ## the UI-space viewport, not the real one.
  let layout = layoutActions(actions, uiScreenWidth(screenWidth),
                             uiScreenHeight(screenHeight))
  for i, button in layout:
    let isSelected = i == selected
    result = panel(commands, result, maxCommands, button.x, button.y,
                   button.w, button.h,
                   if isSelected: 0xFF3A2C10'u32 else: 0xFF1A1A1A'u32,
                   if isSelected: InkGold else: 0xFF808080'u32)
    result = centered(commands, result, maxCommands,
                      button.x + button.w div 2,
                      button.y + button.h div 2 - 10,
                      button.label,
                      if isSelected: InkGold else: InkWhite)

proc symbolColor(symbol: int): uint32 =
  ## A stable colour per slot symbol; the real art is springobjects ids
  ## (Slots.cs:339-353), already listed by sim/minigames/slots.iconIndex.
  case symbol mod 8
  of 0: 0xFFE8C547'u32
  of 1: 0xFFE05A5A'u32
  of 2: 0xFF5AD0E0'u32
  of 3: 0xFF7AE05A'u32
  of 4: 0xFFC05AE0'u32
  of 5: 0xFFE09A5A'u32
  of 6: 0xFF5A7AE0'u32
  else: 0xFFF0F0F0'u32

proc drawSlotSymbol(commands: ptr RhiCmd; index, maxCommands: cint;
                    x, y, size, symbol: int): cint =
  ## x/y/size are 720p UI space like the rest of the panel screens; fill()
  ## maps them to the screen through ui_scale.
  result = panel(commands, index, maxCommands, x, y, size, size,
                 symbolColor(symbol), 0xFFFFFFFF'u32)
  result = centered(commands, result, maxCommands, x + size div 2,
                    y + size div 2 - 10, $symbol, 0xFF101010'u32)

proc drawSlots(commands: ptr RhiCmd; index, maxCommands: cint;
               s: MinigameSession; screenWidth, screenHeight: int): cint =
  ## Slots.draw (Slots.cs:355-484). Asset needs: the casino background strip
  ## (mouseCursors 441,424,66,13), reel frames (306,320,16,16) and the
  ## springobjects icons (Slots.getIconIndex).
  result = fill(commands, index, maxCommands, 0, 0, screenWidth,
                screenHeight, 0xFF260007'u32)
  let uiW = uiScreenWidth(screenWidth)
  let uiH = uiScreenHeight(screenHeight)
  result = centered(commands, result, maxCommands, uiW div 2, 24,
                    "SLOTS", InkGold, 2)
  let reelSize = 64
  let baseX = uiW div 2 - 112 - reelSize div 2
  for i in 0 .. 2:
    let x = baseX + i * 104
    let y = uiH div 2 - 160
    result = panel(commands, result, maxCommands, x - 8, y - 8,
                   reelSize + 16, reelSize + 16, 0xFF141010'u32,
                   0xFF8A6A2A'u32)
    let phase = s.slots.reels[i] - trunc(s.slots.reels[i] / 8.0) * 8.0
    let symbol = (int(phase) + 8) mod 8
    result = drawSlotSymbol(commands, result, maxCommands, x, y, reelSize, symbol)
  var leftY = 72
  result = label(commands, result, maxCommands, 40, leftY,
                 "COINS " & $s.clubCoins, InkGold, 2)
  leftY += lineStep(2)
  result = label(commands, result, maxCommands, 40, leftY,
                 "BET " & $s.slots.currentBet, InkWhite, 1)
  leftY += lineStep(1)
  if s.slots.showResult:
    result = label(commands, result, maxCommands, 40, leftY,
                   "+" & $(int(float32(s.slots.currentBet) *
                              float32(s.slots.payoutModifier))), InkGreen, 2)
  ## Payout table on the right (:413-476).
  let tableX = uiW - 320
  result = panel(commands, result, maxCommands, tableX, 64, 280, 520,
                 0xFF1A1010'u32, 0xFF8A6A2A'u32)
  let multipliers = [5, 30, 80, 120, 200, 500, 1000, 2500]
  for j in 0 .. 7:
    let y = 80 + j * 56
    result = drawSlotSymbol(commands, result, maxCommands, tableX + 16,
                            y, 40, j)
    result = label(commands, result, maxCommands, tableX + 80, y + 10,
                   "x" & $multipliers[j], InkWhite)
  let actions = availableActions(s)
  result = drawButtons(commands, result, maxCommands, actions, s.cursor,
                       screenWidth, screenHeight)
  result = centered(commands, result, maxCommands, uiW div 2,
                    uiH - 28, hintLine(mgkSlots), InkDim)

proc cardText(c: CalicoCard): string =
  if c.state != 0:
    "?"
  elif c.value == 999:
    "BAT"
  else:
    $c.value

proc drawCards(commands: ptr RhiCmd; index, maxCommands: cint;
               cards: openArray[CalicoCard]; x0, y: int): cint =
  ## Cards as tall boxes; a face-down/transitioning card shows "?". Asset
  ## needs: mouseCursors card frames (384/399,396,15,15) and the bat icon
  ## (objectSpriteSheet 16,592,16,16) for the dealer's luck card.
  result = index
  var x = x0
  for card in cards:
    let h = 144
    result = panel(commands, result, maxCommands, x, y, 96, h,
                   0xFFF6F0E0'u32, 0xFF303030'u32)
    result = centered(commands, result, maxCommands, x + 48, y + 52,
                      cardText(card), 0xFF202020'u32, 2)
    x += 112

proc drawCalico(commands: ptr RhiCmd; index, maxCommands: cint;
                s: MinigameSession; screenWidth, screenHeight: int): cint =
  ## CalicoJack.draw (CalicoJack.cs:391-508). Asset needs: card chrome and
  ## the coin icon (mouseCursors 211,373,9,10).
  result = fill(commands, index, maxCommands, 0, 0, screenWidth,
                screenHeight,
                if s.calico.highStakes: 0xFF820052'u32 else: 0xFF004400'u32)
  let uiW = uiScreenWidth(screenWidth)
  let uiH = uiScreenHeight(screenHeight)
  result = centered(commands, result, maxCommands, uiW div 2, 20,
                    "CALICO JACK", InkGold, 2)
  result = label(commands, result, maxCommands, uiW - 280, 28,
                 "COINS " & $s.clubCoins, InkGold, 2)
  result = label(commands, result, maxCommands, uiW - 280,
                 28 + lineStep(2),
                 "BET " & $s.calico.currentBet, InkWhite)
  if not s.calico.showingResults:
    # The hand rows sit above the button column (layoutActions starts at
    # uiH/2 + 40 = 400 at 720p): the old player row at uiH - 320 overlapped
    # every HIT/STAND button. Labels move to the left margin so the rows need
    # no extra vertical band, and the results screen drops the table.
    result = drawCards(commands, result, maxCommands, s.calico.dealerCards,
                       160, 96)
    result = label(commands, result, maxCommands, 24,
                   96 + (144 - fontLineHeight(fontSmall)) div 2,
                   "DEALER " & $s.calico.dealerTotal(), InkWhite)
    result = drawCards(commands, result, maxCommands, s.calico.playerCards,
                       160, 252)
    result = label(commands, result, maxCommands, 24,
                   252 + (144 - fontLineHeight(fontSmall)) div 2,
                   "YOU " & $s.calico.playerTotal(), InkWhite)
  if s.calico.showingResults:
    result = centered(commands, result, maxCommands, uiW div 2, 200,
                      s.calico.endTitle, InkGold, 2)
    result = centered(commands, result, maxCommands, uiW div 2, 240,
                      s.calico.endMessage, InkWhite)
    result = centered(commands, result, maxCommands, uiW div 2, 288,
                      (if s.calico.playerWon: "+" else: "-") &
                      $s.calico.currentBet, InkGreen, 2)
  let actions = availableActions(s)
  result = drawButtons(commands, result, maxCommands, actions, s.cursor,
                       screenWidth, screenHeight)
  result = centered(commands, result, maxCommands, uiW div 2,
                    uiH - 28, hintLine(mgkCalicoJack), InkDim)

proc drawDarts(commands: ptr RhiCmd; index, maxCommands: cint;
               s: MinigameSession; screenWidth, screenHeight: int): cint =
  ## Darts.draw (Darts.cs:557-640). The real board is one texture
  ## (Minigames/Darts, 320x320 plus the aim and dart cells); until it is
  ## extracted the rings are concentric boxes, which keeps every radius
  ## (46/55/79/88, Darts.cs:418-468) visible at the same scale.
  result = fill(commands, index, maxCommands, 0, 0, screenWidth,
                screenHeight, 0xFF1A2430'u32)
  let cx = uiScreenWidth(screenWidth) div 2
  let cy = uiScreenHeight(screenHeight) div 2 + 20
  let zoom = 2
  ## Outer to inner, matching the scoring radii.
  const rings = [(88, 0xFF202020'u32), (79, 0xFFE8E0C0'u32),
                 (55, 0xFF202020'u32), (46, 0xFFE8E0C0'u32),
                 (12, 0xFFE04040'u32), (5, 0xFF40C040'u32)]
  for ring in rings:
    let r = ring[0] * zoom
    result = fill(commands, result, maxCommands, cx - r, cy - r, r * 2, r * 2,
                  ring[1])
  ## Sector numbers around the rim, in the vanilla clockwise order.
  for i in 0 .. 19:
    let sector = DartSectors[i]
    let angle = (float64(i) * 18.0 - 81.0 + 9.0) * PI / 180.0
    let rx = cx + int(cos(angle) * float64(100 * zoom))
    let ry = cy + int(sin(angle) * float64(100 * zoom))
    result = centered(commands, result, maxCommands, rx, ry - 8, $sector,
                      InkWhite)
  ## Aim reticle.
  if s.darts.phase in {dpAiming, dpCharging}:
    let ax = cx + int((s.darts.aimX - DartBoardCenter) * float64(zoom))
    let ay = cy + int((s.darts.aimY - DartBoardCenter) * float64(zoom))
    let radius = int(sqrt(s.darts.chargeTime) * 32.0 * float64(zoom))
    result = panel(commands, result, maxCommands, ax - radius, ay - radius,
                   radius * 2, radius * 2, 0x00000000'u32, InkGold, 1)
  result = centered(commands, result, maxCommands, cx, 24,
                    "POINTS TO GO: " & $max(0, s.darts.points), InkGold, 2)
  result = label(commands, result, maxCommands, 40, 24,
                 "DARTS " & $s.darts.dartCount, InkWhite)
  result = label(commands, result, maxCommands, 40, 24 + lineStep(1),
                 "THROWS " & $s.darts.throwsCount, InkWhite)
  if s.darts.phase in {dpShowScore, dpScoring}:
    result = centered(commands, result, maxCommands, cx,
                      24 + lineStep(2), s.darts.lastHitString, InkBlue, 2)
  if s.darts.phase == dpGameOver:
    result = fill(commands, result, maxCommands, 0, 0, screenWidth,
                  screenHeight, 0xB0000000'u32)
    result = centered(commands, result, maxCommands, cx,
                      cy - 40, s.darts.gameOverString, InkGold, 2)
    result = centered(commands, result, maxCommands, cx,
                      cy + 8,
                      (if isPerfectVictory(s.darts): "PERFECT! " else: "") &
                      $s.darts.throwsCount & " throws", InkWhite)
  result = centered(commands, result, maxCommands, uiScreenWidth(screenWidth) div 2,
                    uiScreenHeight(screenHeight) - 28,
                    hintLine(mgkDarts), InkDim)

proc drawTarget(commands: ptr RhiCmd; index, maxCommands: cint;
                s: MinigameSession; screenWidth, screenHeight: int): cint =
  ## TargetGame.draw (TargetGame.cs:469-568). Asset needs: the fair tent map
  ## (Maps/TargetGame) and the target cells (mouseCursors 289,1184,14,14 per
  ## type). The port draws the lanes and moving targets on a flat field.
  result = fill(commands, index, maxCommands, 0, 0, screenWidth,
                screenHeight, 0xFF35502A'u32)
  let uiW = uiScreenWidth(screenWidth)
  let fieldX = (uiW - TargetSpawnRight) div 2
  const lanes = [TargetFarLane, TargetMiddleLane, TargetNearLane,
                 TargetSuperNearLane, TargetBehindLane]
  for lane in lanes:
    let y = 100 + lane div 2
    result = fill(commands, result, maxCommands, fieldX, y,
                  TargetSpawnRight, 2, 0x40FFFFFF'u32)
  for target in s.target.targets:
    if not target.spawned:
      continue
    let x = fieldX + target.positionX
    let y = 100 + target.positionY div 2
    let color = case target.targetType
      of TargetBonus: InkBlue
      of TargetDeluxe: InkGold
      else: 0xFFE8E8E8'u32
    result = panel(commands, result, maxCommands, x, y - TargetWidth div 2,
                   TargetWidth, TargetWidth, color, 0xFF202020'u32)
    result = centered(commands, result, maxCommands, x + TargetWidth div 2,
                      y - 10, $target.targetType, 0xFF202020'u32, 2)
  ## Cursor crosshair.
  result = fill(commands, result, maxCommands, fieldX + s.target.cursorX - 12,
                100 + s.target.cursorY div 2, 24, 2, InkRed)
  result = fill(commands, result, maxCommands, fieldX + s.target.cursorX - 1,
                100 + s.target.cursorY div 2 - 11, 2, 24, InkRed)
  result = label(commands, result, maxCommands, 24, 24,
                 "SCORE " & $s.target.score, InkGold, 2)
  result = label(commands, result, maxCommands, 24, 24 + lineStep(2),
                 "TIME " & $(max(0, s.target.gameEndTimer) div 1000), InkWhite)
  if s.target.shotsFired > 1:
    result = label(commands, result, maxCommands, 24,
                   24 + lineStep(2) + lineStep(1),
                   "ACC " & $s.target.accuracy & "%", InkWhite)
  if s.target.showResultsTimer >= 0:
    result = fill(commands, result, maxCommands, 0, 0, screenWidth,
                  screenHeight, 0xB0000000'u32)
    var y = 220
    result = centered(commands, result, maxCommands, uiW div 2, y,
                      "SCORE " & $s.target.score, InkGold, 2)
    y += 56
    if s.target.showResultsTimer <= 14000:
      result = centered(commands, result, maxCommands, uiW div 2, y,
                        "ACCURACY " & $s.target.accuracy & "%  (" &
                        $s.target.successShots & "/" &
                        $(s.target.shotsFired - 1) & ")", InkWhite)
      y += 48
    if s.target.showResultsTimer <= 11000:
      if s.target.modifierBonus > 1.0:
        result = centered(commands, result, maxCommands, uiW div 2, y,
                          "BONUS x" & $s.target.modifierBonus, InkGreen)
      else:
        result = centered(commands, result, maxCommands, uiW div 2, y,
                          "NO ACCURACY BONUS", InkRed)
      y += 48
    if s.target.showResultsTimer <= 9000:
      if s.target.starTokensWon > 0:
        result = centered(commands, result, maxCommands, uiW div 2, y,
                          "+" & $s.target.starTokensWon & " STAR TOKENS",
                          InkBlue, 2)
      else:
        result = centered(commands, result, maxCommands, uiW div 2, y,
                          "NO STAR TOKENS", InkRed)
  result = centered(commands, result, maxCommands, uiW div 2,
                    uiScreenHeight(screenHeight) - 28,
                    hintLine(mgkTargetGame), InkDim)

proc mineThemeColor(theme: int): uint32 =
  ## Background tint per area (setUpTheme's backBGTint, MineCart.cs:5695-6002).
  case theme
  of 0: 0xFF8A6A3A'u32
  of 1: 0xFFBFF0FF'u32
  of 2: 0xFF2E4A5A'u32
  of 3: 0xFF2A2A2A'u32
  of 4: 0xFF7A2410'u32
  of 5: 0xFF2E6A3A'u32
  of 6: 0xFF3A2030'u32
  of 8: 0xFF0A1E32'u32
  of 9: 0xFF3A1A4A'u32
  else: 0xFF202020'u32

proc mcRect(commands: ptr RhiCmd; idx, maxCommands: cint;
            x, y, w, h: int; argb: uint32): cint =
  ## One fill in real screen pixels (the MineCart field is already pixel
  ## art, so it must not be mapped through the 720p UI scale again).
  if idx >= maxCommands:
    return idx
  cint(uiFill(commands, int(idx), int(maxCommands), cint(x), cint(y),
              cint(w), cint(h), argb))

proc mcText(commands: ptr RhiCmd; idx, maxCommands: cint;
            x, y: int; text: string; tint: uint32; textScale: int): cint =
  ## Text in 720p UI space (textCmds applies the UI scale); callers convert
  ## the real-pixel field origin with toUi first.
  textCmds(commands, idx, maxCommands, fontSmall, cint(x), cint(y), text,
           cint(textScale), tint)

proc drawMineCart(commands: ptr RhiCmd; index, maxCommands: cint;
                  s: MinigameSession; screenWidth, screenHeight: int): cint =
  ## Junimo Kart field. The vanilla draws the Minigames/MineCart atlas on a
  ## 400x220 virtual screen at pixelScale 3-5 (MineCart.cs:3838, 6409-6422).
  ## The port draws the same geometry with solid fills and the UI font; the
  ## staged Minigames_MineCart.rgba sheet can replace the fills later without
  ## changing the layout.
  let g = s.minecart
  let pixelScale = max(1, min(screenWidth div MineScreenWidth,
                              screenHeight div MineScreenHeight))
  let originX = (screenWidth - MineScreenWidth * pixelScale) div 2
  let originY = (screenHeight - MineScreenHeight * pixelScale) div 2

  template px(v: float64): int = originX + int(v * float64(pixelScale))
  template py(v: float64): int = originY + int(v * float64(pixelScale))
  template sp(v: int): int = v * pixelScale
  let textScale = max(1, pixelScale div 2)

  result = index
  result = mcRect(commands, result, maxCommands, 0, 0, screenWidth,
                  screenHeight, mineThemeColor(g.theme))
  result = mcRect(commands, result, maxCommands, originX, originY,
                  sp(MineScreenWidth), sp(MineScreenHeight), 0xFF101018'u32)

  # Tracks: one support column plus the rail line per visible track.
  for i in 0 ..< g.tracks.len:
    let track = g.tracks[i]
    if not track.alive:
      continue
    let vx = track.x - g.screenLeftBound
    if vx < -32.0 or vx > float64(MineScreenWidth + 32):
      continue
    let x = px(vx)
    let y = py(track.y)
    var railColor = 0xFFB0B0B0'u32
    case track.trackType
    of mttUpSlope, mttSlimeUpSlope: railColor = 0xFF90D090'u32
    of mttDownSlope: railColor = 0xFFD0B090'u32
    of mttIceDownSlope: railColor = 0xFF90C0FF'u32
    of mttMushroomLeft, mttMushroomMiddle, mttMushroomRight:
      railColor = 0xFFE080C0'u32
    else: discard
    result = mcRect(commands, result, maxCommands, x, y, sp(16),
                    originY + sp(MineScreenHeight) - y, 0xFF3A3A46'u32)
    result = mcRect(commands, result, maxCommands, x, y - sp(2), sp(16),
                    sp(4), railColor)

  # Obstacles and pickups.
  for i in 0 ..< g.entities.len:
    let e = g.entities[i]
    if not e.alive:
      continue
    let vx = e.x - g.screenLeftBound
    if vx < -32.0 or vx > float64(MineScreenWidth + 32):
      continue
    let x = px(vx)
    let y = py(e.y)
    case e.kind
    of mekCoin:
      result = mcRect(commands, result, maxCommands, x - sp(4), y - sp(4),
                      sp(8), sp(8), 0xFFFFD24A'u32)
    of mekFruit:
      const colors = [0xFFFF4A4A'u32, 0xFFFFA030'u32, 0xFFB060FF'u32]
      result = mcRect(commands, result, maxCommands, x - sp(6), y - sp(6),
                      sp(12), sp(12), colors[e.fruitType mod 3])
    of mekRoadblock:
      result = mcRect(commands, result, maxCommands, x - sp(6), y - sp(14),
                      sp(12), sp(14), 0xFF9A6A3A'u32)
    of mekSpring:
      result = mcRect(commands, result, maxCommands, x - sp(6), y - sp(10),
                      sp(12), sp(10), 0xFFE080C0'u32)
    of mekNoxiousMushroom:
      result = mcRect(commands, result, maxCommands, x - sp(6), y - sp(14),
                      sp(12), sp(14), 0xFFA040A0'u32)
    of mekNoxiousGas:
      result = mcRect(commands, result, maxCommands, x - sp(6), y - sp(10),
                      sp(12), sp(10), 0x80C040C0'u32)
    of mekBoulderSpawner:
      discard
    of mekBoulder:
      result = mcRect(commands, result, maxCommands, x - sp(7), y - sp(7),
                      sp(14), sp(14), 0xFF707070'u32)
    of mekWillOWisp:
      result = mcRect(commands, result, maxCommands, x - sp(5), y - sp(5),
                      sp(10), sp(10), 0xFFE0E0FF'u32)
    of mekHugeSlime:
      result = mcRect(commands, result, maxCommands, x - sp(30), y - sp(50),
                      sp(60), sp(50), 0xFF40C040'u32)

  # Player cart (16x16 cell drawn from its bottom-centre, MineCart.cs:3575).
  if g.player.enabled and g.player.y > -100:
    let x = px(g.player.x - g.screenLeftBound)
    let y = py(g.player.y)
    result = mcRect(commands, result, maxCommands, x - sp(7), y - sp(12),
                    sp(14), sp(10), 0xFFD0D0E0'u32)
    result = mcRect(commands, result, maxCommands, x - sp(3), y - sp(16),
                    sp(6), sp(6), 0xFF70E070'u32)

  # HUD (:6228-6354). Text is UI space; the field is real pixels, so the
  # origin and every field-derived y cross the scale boundary once here.
  let uiX = toUi(originX)
  let uiFieldTop = toUi(max(0, originY))
  let hudScale = max(1, min(textScale, 2))
  let step = lineStep(hudScale)
  var hudY = uiFieldTop + 4
  result = mcText(commands, result, maxCommands, uiX + 4, hudY,
                  "LIVES " & $max(0, g.livesLeft), InkWhite, hudScale)
  hudY += step
  result = mcText(commands, result, maxCommands, uiX + 4, hudY,
                  "SCORE " & $g.score, InkGold, hudScale)
  hudY += step
  if g.mode == MineProgressMode:
    result = mcText(commands, result, maxCommands, uiX + 4, hudY,
                    "COINS " & $g.coinCount, InkWhite, hudScale)
  let barX = originX + sp(120)
  let barY = originY + sp(6)
  let barW = sp(240)
  result = mcRect(commands, result, maxCommands, barX, barY, barW, sp(6),
                  0xFF303030'u32)
  if g.distanceToTravel > 0:
    let progress = min(1.0, max(0.0, g.player.x /
      (float64(g.distanceToTravel) * float64(MineTileSize))))
    result = mcRect(commands, result, maxCommands, barX, barY,
                    int(float64(barW) * progress), sp(6), 0xFF60C060'u32)
    let cp = min(1.0, max(0.0, g.checkpointPosition /
      (float64(g.distanceToTravel) * float64(MineTileSize))))
    result = mcRect(commands, result, maxCommands,
                    barX + int(float64(barW) * cp) - sp(1), barY - sp(2),
                    sp(2), sp(10), 0xFFFFD24A'u32)
  for fruit in 0 .. 2:
    let collected = (g.collectedFruit and (1 shl fruit)) != 0
    result = mcRect(commands, result, maxCommands,
                    originX + sp(120) + sp(fruit * 12), originY + sp(16),
                    sp(10), sp(10),
                    if collected: 0xFF60C060'u32 else: 0xFF505050'u32)

  let uiW = uiScreenWidth(screenWidth)
  if g.respawnCounter > 0:
    let text = "RESPAWN " & $((g.respawnCounter + 999) div 1000)
    let w = textWidthUi(text, hudScale)
    result = mcText(commands, result, maxCommands, (uiW - w) div 2,
                    uiFieldTop + step * 3, text, InkRed, hudScale)
  if g.gameOver:
    result = mcRect(commands, result, maxCommands, 0, 0, screenWidth,
                    screenHeight, 0xB0000000'u32)
    let text = "GAME OVER"
    let w = textWidthUi(text, hudScale)
    result = mcText(commands, result, maxCommands, (uiW - w) div 2,
                    uiFieldTop + step * 3, text, InkGold, hudScale)
    let scoreText = "SCORE " & $g.score
    let w2 = textWidthUi(scoreText, hudScale)
    result = mcText(commands, result, maxCommands, (uiW - w2) div 2,
                    uiFieldTop + step * 4, scoreText, InkWhite, hudScale)
  if g.finished and not g.gameOver:
    result = mcRect(commands, result, maxCommands, 0, 0, screenWidth,
                    screenHeight, 0xB0000000'u32)
    let text = "JUNIMO KART"
    let w = textWidthUi(text, hudScale)
    result = mcText(commands, result, maxCommands, (uiW - w) div 2,
                    uiFieldTop + step * 3, text, InkGold, hudScale)

proc pkTileColor(tile: int): uint32 =
  ## Flat placeholder colours per map legend value (no Cursors atlas slice is
  ## bound here; see the module header of sim/minigames/prairieking.nim).
  case tile
  of 0, 1: 0xFF3A2A1A'u32
  of 2: 0xFF6A4A2A'u32
  of 3: 0xFF5A7A3A'u32
  of 4: 0xFF3A5A2A'u32
  of 5: 0xFF6A6A6A'u32
  of 6: 0xFF4A4A4A'u32
  of 7: 0xFF141414'u32
  of 8, 9: 0xFF505058'u32
  of 10: 0xFF808080'u32
  else: 0xFF444444'u32

proc pkMonsterColor(kind: int): uint32 =
  case kind
  of 0: 0xFF60C040'u32   # slime
  of 1: 0xFF9050C0'u32   # bat
  of 2: 0xFFD0C090'u32   # mummy/orc
  of 3: 0xFFB07040'u32   # ogre
  of 4: 0xFFE04030'u32   # demon
  of 5: 0xFF40C0C0'u32   # snake
  of 6: 0xFFC0C040'u32   # spiky
  of -1: 0xFF806030'u32  # outlaw
  of -2: 0xFF802030'u32  # dracula
  else: 0xFFAAAAAA'u32

proc pkPowerupColor(which: int): uint32 =
  case which
  of PkCoin1, PkCoin5: 0xFFFFD24A'u32
  of PkPowerupSpread: 0xFF6FA8FF'u32
  of PkPowerupRapidFire: 0xFFFF8030'u32
  of PkPowerupNuke: 0xFFFF4A4A'u32
  of PkPowerupZombie: 0xFF80C040'u32
  of PkPowerupSpeed: 0xFF40E0E0'u32
  of PkPowerupShotgun: 0xFFE0A040'u32
  of PkPowerupLife: 0xFFFF6080'u32
  of PkPowerupTeleport: 0xFFC080FF'u32
  of PkPowerupSheriff: 0xFFFFE060'u32
  else: 0xFFE0E0E0'u32

proc pkItemName(which: int): string =
  case which
  of PkPowerupSpread: "SPREAD"
  of PkPowerupRapidFire: "RAPID"
  of PkPowerupNuke: "NUKE"
  of PkPowerupZombie: "ZOMBIE"
  of PkPowerupSpeed: "SPEED"
  of PkPowerupShotgun: "SHOTGUN"
  of PkPowerupLife: "LIFE"
  of PkPowerupTeleport: "TELEPORT"
  of PkPowerupSheriff: "SHERIFF"
  of PkPowerupLog: "LOG"
  of PkPowerupSkull: "SKULL"
  else: "?"

proc drawPrairieKing(commands: ptr RhiCmd; index, maxCommands: cint;
                     s: MinigameSession; screenWidth, screenHeight: int): cint =
  ## Journey of the Prairie King. The vanilla draws LooseSprites/Cursors
  ## sprites on a 768x768 pixel arena (AbigailGame.cs:4461-4758); the port
  ## draws the same arena with flat fills and the UI font because no
  ## AbigailGame atlas is staged. HUD text reuses the shared font.
  let g = s.prairie
  let scale = max(1, min(screenWidth div PkFieldSize,
                         screenHeight div PkFieldSize))
  let originX = (screenWidth - PkFieldSize * scale) div 2
  let originY = (screenHeight - PkFieldSize * scale) div 2

  template px(v: int): int = originX + v * scale
  template py(v: int): int = originY + v * scale

  result = index
  result = mcRect(commands, result, maxCommands, 0, 0, screenWidth,
                  screenHeight, 0xFF120A06'u32)
  result = mcRect(commands, result, maxCommands, originX, originY,
                  PkFieldSize * scale, PkFieldSize * scale, 0xFF1A140C'u32)

  # Arena tiles.
  for x in 0 ..< PkMapWidth:
    for y in 0 ..< PkMapHeight:
      result = mcRect(commands, result, maxCommands,
                      px(x * PkTileSize), py(y * PkTileSize),
                      PkTileSize * scale, PkTileSize * scale,
                      pkTileColor(g.map[x][y]))

  # Powerups on the ground.
  for pw in g.powerups:
    result = mcRect(commands, result, maxCommands,
                    px(pw.position.x + 12), py(pw.position.y + 12),
                    24 * scale, 24 * scale, pkPowerupColor(pw.which))

  # Monsters.
  for m in g.monsters:
    let color = pkMonsterColor(m.kind)
    result = mcRect(commands, result, maxCommands,
                    px(m.position.x + 6), py(m.position.y + 6),
                    (PkTileSize - 12) * scale, (PkTileSize - 12) * scale, color)
    result = mcRect(commands, result, maxCommands,
                    px(m.position.x + 12), py(m.position.y + 12),
                    (PkTileSize - 24) * scale, (PkTileSize - 24) * scale,
                    0xFF200000'u32 or (color and 0x00FFFFFF'u32))

  # Bullets.
  for b in g.bullets:
    result = mcRect(commands, result, maxCommands, px(b.position.x),
                    py(b.position.y), max(1, 6 * scale), max(1, 6 * scale),
                    InkGold)
  for b in g.enemyBullets:
    result = mcRect(commands, result, maxCommands, px(b.position.x),
                    py(b.position.y), max(1, 8 * scale), max(1, 8 * scale),
                    InkRed)

  # Player: body plus hat.
  let playerX = px(int(g.playerX))
  let playerY = py(int(g.playerY))
  result = mcRect(commands, result, maxCommands, playerX + 12 * scale,
                  playerY + 18 * scale, 24 * scale, 24 * scale, 0xFFE8C090'u32)
  result = mcRect(commands, result, maxCommands, playerX + 10 * scale,
                  playerY + 8 * scale, 28 * scale, 12 * scale, 0xFF8A4A20'u32)

  # HUD. The arena is real pixels, the text is 720p UI space: convert the
  # field edges once, then stack lines by the font's line height so no two
  # rows overlap (the old fixed 16 px pitch was shorter than the 28 px line).
  let uiX = toUi(originX)
  let uiRight = toUi(originX + PkFieldSize * scale)
  let uiTop = toUi(max(0, originY))
  let uiBottom = min(uiScreenHeight(screenHeight),
                     toUi(originY + PkFieldSize * scale))
  let uiW = uiScreenWidth(screenWidth)
  let uiH = uiScreenHeight(screenHeight)
  let hudScale = max(1, min(scale, 2))
  let step = lineStep(hudScale)
  var hudY = uiTop + 4
  result = mcText(commands, result, maxCommands, uiX + 8, hudY,
                  "LIVES " & $max(0, g.lives), InkWhite, hudScale)
  hudY += step
  result = mcText(commands, result, maxCommands, uiX + 8, hudY,
                  "COINS " & $g.coins, InkGold, hudScale)
  hudY += step
  result = mcText(commands, result, maxCommands, uiX + 8, hudY,
                  "WAVE " & $(g.whichWave + 1), InkWhite, hudScale)
  hudY += step
  result = mcText(commands, result, maxCommands, uiX + 8, hudY,
                  "TIME " & $(max(0, g.waveTimer) div 1000), InkDim, hudScale)
  let hiText = "HI " & $s.prairieHighScore
  result = mcText(commands, result, maxCommands,
                  uiRight - textWidthUi(hiText, hudScale) - 8, uiTop + 4,
                  hiText, InkGold, hudScale)
  var buffY = uiTop + 4 + step
  for k, v in g.activePowerups:
    let buffText = pkItemName(k) & " " & $(v div 1000) & "s"
    let buffX = uiRight - textWidthUi(buffText, hudScale) - 8
    result = mcRect(commands, result, maxCommands, buffX - 12, buffY + 4,
                    8, 8, pkPowerupColor(k))
    result = mcText(commands, result, maxCommands, buffX, buffY,
                    buffText, InkDim, hudScale)
    buffY += step
  if g.hasHeldItem:
    result = mcText(commands, result, maxCommands,
                    uiX + 8, uiBottom - step - 8,
                    "ITEM " & pkItemName(g.heldItem.which), InkWhite, hudScale)

  # Boss health bar.
  for m in g.monsters:
    if m.boss and m.fullHealth > 0:
      let w = PkFieldSize * scale
      result = mcRect(commands, result, maxCommands, originX,
                      originY + PkFieldSize * scale - 10, w, 8,
                      0xFF301010'u32)
      result = mcRect(commands, result, maxCommands, originX,
                      originY + PkFieldSize * scale - 10,
                      w * m.health div m.fullHealth, 8, 0xFFBC334A'u32)

  if g.onStartMenu:
    result = mcRect(commands, result, maxCommands, 0, 0, screenWidth,
                    screenHeight, 0xA0000000'u32)
    result = centered(commands, result, maxCommands, uiW div 2,
                      uiH div 2 - 40, "JOURNEY OF THE PRAIRIE KING",
                      InkGold, 2)
    result = centered(commands, result, maxCommands, uiW div 2,
                      uiH div 2 + 8, "PRESS CROSS",
                      InkWhite, 1)
  elif g.gameOver:
    result = mcRect(commands, result, maxCommands, 0, 0, screenWidth,
                    screenHeight, 0xB0000000'u32)
    result = centered(commands, result, maxCommands, uiW div 2,
                      uiH div 2 - 80, "GAME OVER", InkRed, 3)
    result = centered(commands, result, maxCommands, uiW div 2,
                      uiH div 2 - 20, "COINS " & $g.coins,
                      InkGold, 2)
    let options = ["RETRY", "QUIT"]
    for i, option in options:
      result = centered(commands, result, maxCommands, uiW div 2,
                        uiH div 2 + 40 + i * lineStep(2), option,
                        if i == g.gameOverOption: InkGold else: InkDim, 2)
  elif g.waitingForPlayerToMoveDownAMap and not g.scrollingMap:
    result = centered(commands, result, maxCommands, uiW div 2,
                      uiBottom - lineStep(1) - 8,
                      "WALK DOWN TO CONTINUE", InkGold, 1)

proc drawWheelSpin(commands: ptr RhiCmd; index, maxCommands: cint;
                   s: MinigameSession; screenWidth, screenHeight: int): cint =
  ## WheelSpinGame.draw (WheelSpinGame.cs:144-150). Asset needs: the wheel
  ## texture (mouseCursors 128,1184,160,112) and the arrow cell
  ## (120,1234,8,16) scaled 4x. Until they are staged the wheel is four
  ## coloured quadrants and the arrow is a dotted radius at the exact angle.
  ##
  ## Every layout value below is 720p UI space because fill/label map through
  ## ui_scale; deriving the centre from the real screenWidth put the wheel at
  ## 1.5x its true centre at 1080p.
  let uiW = uiScreenWidth(screenWidth)
  let uiH = uiScreenHeight(screenHeight)
  result = fill(commands, index, maxCommands, 0, 0, uiW,
                uiH, 0x80000000'u32)
  let cx = uiW div 2
  let cy = uiH div 2
  let radius = min(uiW, uiH) div 3
  ## Quadrants: the paying half is highlighted (lower half for the normal
  ## event, upper half when specialEventVariable2 flips it).
  for q in 0 .. 3:
    let paying = if s.wheel.specialEventVariable2: q in {0, 1} else: q in {2, 3}
    let color = if paying: 0xFF7A6420'u32 else: 0xFF3A3A3A'u32
    result = fill(commands, result, maxCommands,
                  cx + (if q in {1, 2}: 0 else: -radius),
                  cy + (if q in {2, 3}: 0 else: -radius),
                  radius, radius, color)
  result = panel(commands, result, maxCommands, cx - radius, cy - radius,
                 radius * 2, radius * 2, 0x00000000'u32, InkGold, 3)
  ## Arrow: 20 dots from the centre along arrowRotation (screen y down, the
  ## same sense as XNA's clockwise rotation).
  let angle = s.wheel.arrowRotation
  for step in 0 .. 20:
    let r = float64(step) * float64(radius) / 20.0
    let x = cx + int(cos(angle) * r)
    let y = cy + int(sin(angle) * r)
    result = fill(commands, result, maxCommands, x - 3, y - 3, 7, 7, InkWhite)
  result = centered(commands, result, maxCommands, cx, 20,
                    "WHEEL OF FORTUNE", InkGold, 2)
  result = label(commands, result, maxCommands, 24, 24,
                 "WAGER " & $s.wheel.wager, InkWhite, 2)
  result = label(commands, result, maxCommands, 24, 64,
                 "TOKENS " & $s.tokens, InkGold, 2)
  if s.wheel.resultText.len > 0:
    result = centered(commands, result, maxCommands, cx, cy + radius + 32,
                      s.wheel.resultText,
                      if s.wheel.won: InkGreen else: InkRed, 3)
  result = centered(commands, result, maxCommands, cx, uiH - 28,
                    hintLine(mgkWheelSpin), InkDim)

proc drawStrength(commands: ptr RhiCmd; index, maxCommands: cint;
                  s: MinigameSession; screenWidth, screenHeight: int): cint =
  ## StrengthGame.draw (StrengthGame.cs:342-364). The vanilla bar is
  ## 20x136 at the hammer's screen position; the port centres it and keeps
  ## the same fill-from-bottom rule, colour and fade.
  ##
  ## Layout in 720p UI space: fill/label map through ui_scale, so the real
  ## screen centre at 1080p would place the bar 1.5x off centre.
  let uiW = uiScreenWidth(screenWidth)
  let uiH = uiScreenHeight(screenHeight)
  result = fill(commands, index, maxCommands, 0, 0, uiW,
                uiH, 0xFF203040'u32)
  let barX = uiW div 2 - StrengthBarW div 2
  let barY = uiH div 2 - StrengthBarH div 2
  result = panel(commands, result, maxCommands, barX - 4, barY - 4,
                 StrengthBarW + 8, StrengthBarH + 8, 0xFF101010'u32,
                 0xFF808080'u32)
  let fillH = int(s.strength.power / StrengthMax * float64(StrengthBarH))
  let alpha = uint32(max(0.0, min(1.0, s.strength.transparency)) * 255.0)
  let barColor = if s.strength.orangeBar: 0xFFFFA030'u32 else: 0xFFE04040'u32
  result = fill(commands, result, maxCommands, barX,
                barY + StrengthBarH - fillH, StrengthBarW, fillH,
                (alpha shl 24) or (barColor and 0x00FFFFFF'u32))
  result = centered(commands, result, maxCommands, uiW div 2, 32,
                    "STRENGTH TEST", InkGold, 2)
  result = centered(commands, result, maxCommands, uiW div 2,
                    barY + StrengthBarH + 24,
                    "POWER " & $int(s.strength.power), InkWhite, 2)
  if s.strength.message.len > 0:
    result = centered(commands, result, maxCommands, uiW div 2,
                      barY + StrengthBarH + 64, s.strength.message,
                      if s.strength.power >= StrengthWin: InkGreen else: InkWhite)
  result = centered(commands, result, maxCommands, uiW div 2,
                    uiH - 28, hintLine(mgkStrength), InkDim)

proc fairFishPhaseText(g: FairFishingGame): string =
  case g.phase
  of ffpWaiting: "GET READY..."
  of ffpReady: "CROSS to cast"
  of ffpBite: "Wait for a bite..."
  of ffpMinigame: "Hold CROSS to keep the fish in the bar"
  of ffpResults: "Results"
  of ffpDone: ""

proc drawFairFishing(commands: ptr RhiCmd; index, maxCommands: cint;
                     s: MinigameSession; screenWidth, screenHeight: int):
                     cint =
  ## FishingGame.draw (FishingGame.cs:342-415). Asset needs: the
  ## Maps/FishingGame map, the farmer and the rod/bobber sprites. The port
  ## draws the pond, the contest HUD, the BobberBar and the exact result
  ## milestones instead.
  let g = s.fairFishing
  ## All geometry is 720p UI space (fill/label map through ui_scale), so the
  ## real 1080p screen must be converted once instead of being fed to uiPx
  ## again and landing 1.5x off centre.
  let uiW = uiScreenWidth(screenWidth)
  let uiH = uiScreenHeight(screenHeight)
  result = fill(commands, index, maxCommands, 0, 0, uiW,
                uiH, 0xFF1E4A6A'u32)
  result = fill(commands, result, maxCommands, 0, uiH div 2,
                uiW, uiH div 2, 0xFF2A6088'u32)
  ## Vanilla draws the star token wallet top-left (:411-413).
  result = panel(commands, result, maxCommands, 16, 16, 180, 48,
                 0xB0000000'u32, 0xFF808080'u32, 1)
  result = fill(commands, result, maxCommands, 30, 30, 20, 20, InkGold)
  result = label(commands, result, maxCommands, 60, 30,
                 $s.tokens, InkWhite, 2)
  if g.showResultsTimer < 0:
    result = label(commands, result, maxCommands, 220, 24,
                   "SCORE " & $g.score, InkWhite, 2)
    result = label(commands, result, maxCommands, 220, 56,
                   "TIME " & $(max(0, g.gameEndTimer) div 1000), InkWhite)
    result = centered(commands, result, maxCommands, uiW div 2,
                      uiH div 2 - 40, fairFishPhaseText(g),
                      InkGold, 2)
    if g.phase == ffpMinigame:
      ## BobberBar field is 568 tall (BarTrackHeight, BobberBar.cs:237).
      const trackH = 400
      const trackTop = 120
      let barX = uiW div 2 - 24
      result = panel(commands, result, maxCommands, barX - 8, trackTop - 8,
                     48, trackH + 16, 0xFF102030'u32, 0xFF808080'u32)
      let barY = trackTop + int(g.bar.barPos / 568.0 * float64(trackH))
      let barH = max(8, int(g.bar.barHeight / 568.0 * float64(trackH)))
      result = fill(commands, result, maxCommands, barX, barY, 40, barH,
                    if g.bar.inBar: InkGreen else: InkBlue)
      let fishY = trackTop + int(min(548.0, g.bar.fishPos) / 548.0 *
                                 float64(trackH))
      result = fill(commands, result, maxCommands, barX + 4, fishY, 32, 10,
                    0xFFE04040'u32)
      result = panel(commands, result, maxCommands, barX - 8,
                     trackTop + trackH + 16, 48, 16, 0xFF202020'u32,
                     0xFF808080'u32, 1)
      result = fill(commands, result, maxCommands, barX - 6,
                    trackTop + trackH + 18,
                    int(44.0 * max(0.0, min(1.0, g.bar.progress))), 12,
                    InkGreen)
      result = centered(commands, result, maxCommands, uiW div 2,
                        trackTop + trackH + 44,
                        g.fish.name & "  (" & $g.bar.fishSize & ")", InkWhite)
    if g.message.len > 0:
      result = centered(commands, result, maxCommands, uiW div 2,
                        uiH - 72, g.message, InkDim)
  else:
    ## The same milestone reveal as FishingGame.cs:370-410.
    var y = uiH div 2 - 120
    if g.showResultsTimer <= 11000:
      result = centered(commands, result, maxCommands, uiW div 2, y,
                        "SCORE " & $g.score,
                        if g.showResultsTimer <= 7000 and
                           g.perfectionBonus > 0: InkGreen else: InkWhite, 2)
    if g.showResultsTimer <= 9000:
      y += 48
      result = centered(commands, result, maxCommands, uiW div 2, y,
                        "FISH CAUGHT " & $g.fishCaught, InkWhite)
    if g.showResultsTimer <= 7000:
      y += 48
      if g.perfectionBonus > 1:
        result = centered(commands, result, maxCommands, uiW div 2, y,
                          "PERFECTION BONUS " & $g.perfectionBonus, InkGold)
      else:
        result = centered(commands, result, maxCommands, uiW div 2, y,
                          "NO PERFECTION BONUS", InkRed)
    if g.showResultsTimer <= 5000:
      y += 64
      if g.starTokensWon > 0:
        result = centered(commands, result, maxCommands, uiW div 2, y,
                          "+" & $g.starTokensWon & " STAR TOKENS", InkBlue, 2)
      else:
        result = centered(commands, result, maxCommands, uiW div 2, y,
                          "NO STAR TOKENS", InkRed)
  result = centered(commands, result, maxCommands, uiW div 2,
                    uiH - 28, hintLine(mgkFairFishing), InkDim)

proc drawMinigame*(commands: ptr RhiCmd; count, maxCommands: cint;
                   s: MinigameSession; screenWidth, screenHeight: int): cint =
  ## Entry point: one opaque full screen per game (IMinigame.draw).
  discard beginText(fontSmall)
  result = count
  case s.kind
  of mgkSlots:
    result = drawSlots(commands, result, maxCommands, s, screenWidth,
                       screenHeight)
  of mgkCalicoJack:
    result = drawCalico(commands, result, maxCommands, s, screenWidth,
                        screenHeight)
  of mgkDarts:
    result = drawDarts(commands, result, maxCommands, s, screenWidth,
                       screenHeight)
  of mgkTargetGame:
    result = drawTarget(commands, result, maxCommands, s, screenWidth,
                        screenHeight)
  of mgkMineCart:
    result = drawMineCart(commands, result, maxCommands, s, screenWidth,
                          screenHeight)
  of mgkPrairieKing:
    result = drawPrairieKing(commands, result, maxCommands, s, screenWidth,
                             screenHeight)
  of mgkWheelSpin:
    result = drawWheelSpin(commands, result, maxCommands, s, screenWidth,
                           screenHeight)
  of mgkStrength:
    result = drawStrength(commands, result, maxCommands, s, screenWidth,
                          screenHeight)
  of mgkFairFishing:
    result = drawFairFishing(commands, result, maxCommands, s, screenWidth,
                             screenHeight)
