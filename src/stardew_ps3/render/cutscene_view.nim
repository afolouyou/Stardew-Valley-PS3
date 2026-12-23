## Cutscene presentation: intro road, grandpa story and boat journey.
##
## All three scenes are drawn with the staged Minigames atlases. No new fixed
## texture slot is added: while a cutscene owns the screen it borrows the
## overlay pool slots that the title/splash use, and the host releases them
## when the scene closes (docs/RHI_CONTRACT.md §8.3 R2/R5).
##
## Source rectangles cite the C# draw methods:
##   Intro.cs:602-699          drawRoadArea
##   GrandpaStory.cs:421-505   draw
##   BoatJourney.cs:703-731    draw
##
## Coordinates: the simulation keeps the C# logical pixels (Intro: viewport /
## pixelScale; BoatJourney: map pixels with zoom 4; GrandpaStory: its 1294x730
## scene sheet). This module maps them to the real screen once.

import std/[math, strutils]

import bones_rhi
import text

import ../sim/cutscenes
import ../sim/cutscenes/[marucomet, greentea]
import ../ui/[cutscene_ui, ui_scale]
import ./[font, slots, texture, uv]

const
  ## Overlay-pool slots borrowed while a cutscene draws. They are the title
  ## and splash slots, free because a cutscene is a full-screen modal.
  CutsceneSlotA* = IntroSlot      ## 14: Minigames/Intro, jojacorps, boat map
  CutsceneSlotB* = TitleSlot      ## 13: Minigames/treestrip
  CutsceneSlotC* = CloudsSlot     ## 12: Minigames/Clouds (reserved)

  IntroSheet* = "Minigames_Intro"
  TreeStripSheet* = "Minigames_treestrip"
  GrandpaSheet* = "Minigames_jojacorps"

  IntroSkyColor = 0xFF4088F8'u32    ## new Color(64,136,248) (Intro.cs:129)
  IntroRoadColor = 0xFF828282'u32   ## new Color(130,130,130) (:130)
  InkWhite = 0xFFFFFFFF'u32
  InkGold = 0xFFFFD24A'u32
  InkDim = 0xFFB0B0B0'u32
  InkBlack = 0xFF000000'u32

type
  CutsceneArtFile* = tuple[slot: int, name: string]

proc cutsceneArtFiles*(kind: CutsceneKind; season: int): seq[CutsceneArtFile] =
  ## Which sheets the host loads before the scene starts. Missing files are
  ## tolerated by the host (the scene then draws fills only).
  case kind
  of ckIntro:
    @[(CutsceneSlotA, IntroSheet), (CutsceneSlotB, TreeStripSheet)]
  of ckGrandpaStory:
    @[(CutsceneSlotA, GrandpaSheet)]
  of ckBoatJourney:
    let seasonName = ["spring", "summer", "fall", "winter"][season mod 4]
    @[(CutsceneSlotA, "Minigames_" & seasonName & "_boatJourneyMap")]

const
  ## `cutscene marucomet` / `cutscene greenTea` are event-owned full screens
  ## (Event.cs:1949-2010). They borrow the same overlay-pool slot as the other
  ## full-screen scenes: 14 is free while an event owns the screen because the
  ## splash and the festival dialogue portrait are not active then
  ## (docs/RHI_CONTRACT.md §8.3 R2/R5).
  CustomSceneSlot* = IntroSlot
  MaruCometSheet* = "Minigames_MaruComet"
  GreenTeaSheet* = "LooseSprites_temporary_sprites_1"

  ## Palette from the C# draw code (MaruComet.cs:167-205,
  ## EventScript_GreenTea.cs:62-68, :105-210).
  MaruCometPurple* = 0xFF6E2BFF'u32  ## SpriteText.color_Purple (110,43,255)
  GreenTeaBg = 0xFF146852'u32        ## new Color(20,104,82)
  GreenTeaHill = 0xFF374435'u32      ## new Color(55,68,53)
  GreenTeaLightLeaf = 0xFF0B3827'u32 ## new Color(11,56,39)
  GreenTeaDarkLeaf = 0xFF050304'u32  ## new Color(5,3,4)
  GreenTeaInk* = 0xFF32CD32'u32      ## SpriteText.color_Green (LimeGreen)

proc customEventArtFiles*(customName: string): seq[CutsceneArtFile] =
  ## Sheets the host binds while a `cutscene <id>` custom script runs. Empty
  ## for ids the port does not draw.
  case customName.toLowerAscii
  of "marucomet": @[(CustomSceneSlot, MaruCometSheet)]
  of "greentea": @[(CustomSceneSlot, GreenTeaSheet)]
  else: @[]

proc fill(commands: ptr RhiCmd; index, maxCommands: cint; x, y, w, h: int;
          argb: uint32): cint =
  if index >= maxCommands or w <= 0 or h <= 0:
    return index
  cint(uiFill(commands, int(index), int(maxCommands),
              int32(x), int32(y), int32(w), int32(h), argb))

proc sprite(commands: ptr RhiCmd; index, maxCommands: cint;
            slot, texW, texH: int;
            srcX, srcY, srcW, srcH: int;
            dstX, dstY, dstW, dstH: int;
            alpha = 255'u8; tint = InkWhite): cint =
  ## One alpha-cutout sprite, the same command encoding as emitIntroQuad.
  if index >= maxCommands or slot < 0 or texW <= 0 or texH <= 0 or
     srcW <= 0 or srcH <= 0 or dstW <= 0 or dstH <= 0 or alpha == 0:
    return index
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var command = table[int(index)]
  command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, slot)
  command.x = int32(dstX)
  command.y = int32(dstY)
  command.w = int32(dstW)
  command.h = int32(dstH)
  command.color = (uint32(alpha) shl 24) or (tint and 0x00FFFFFF'u32)
  let mapped = spriteUv(srcX, srcY, srcW, srcH, texW, texH, RhiUvScale, false)
  command.u0 = mapped.u0
  command.v0 = mapped.v0
  command.u1 = mapped.u1
  command.v1 = mapped.v1
  table[int(index)] = command
  index + 1

proc label(commands: ptr RhiCmd; index, maxCommands: cint; x, y: int;
           s: string; tint = InkWhite; scale = 1;
           kind = fontSmall): cint =
  textCmds(commands, index, maxCommands, kind, cint(x), cint(y), s,
           cint(scale), tint)

proc textWidthUi(s: string; scale = 1; kind = fontSmall): int =
  rhiTextWidth(fontOf(kind), s, scale, 1, 1)

proc centered(commands: ptr RhiCmd; index, maxCommands: cint; centerX, y: int;
              s: string; tint = InkWhite; scale = 1;
              kind = fontSmall): cint =
  label(commands, index, maxCommands,
        centerX - textWidthUi(s, scale, kind) div 2, y, s, tint, scale, kind)

proc dims(bank: TextureBank; slot: int): tuple[w, h: int] =
  if slot >= 0 and slot < bank.len:
    (bank[slot].width, bank[slot].height)
  else:
    (0, 0)

# --- Intro ------------------------------------------------------------------

proc drawIntro(commands: ptr RhiCmd; index, maxCommands: cint;
               s: IntroCutsceneState; bank: TextureBank;
               screenW, screenH: int): cint =
  ## Intro.drawRoadArea (Intro.cs:602-699). The logical 480x270 scene is
  ## multiplied by the same integer pixelScale the C# class uses.
  result = index
  let sc = cutscenePixelScale(screenH)
  let yPan = int(s.globalYPan)
  template X(v: float): int = int(v) * sc
  template Y(v: float): int = int(v) * sc + yPan
  template W(v: int): int = v * sc
  let (introW, introH) = dims(bank, CutsceneSlotA)
  let (treeW, treeH) = dims(bank, CutsceneSlotB)

  result = fill(commands, result, maxCommands, 0, 0, screenW, screenH,
                IntroRoadColor)
  # Sky and road bands (:605-607).
  result = fill(commands, result, maxCommands, 0, Y(-float(s.screenH) * 2.0),
                screenW, W(s.screenH * 8), IntroSkyColor)
  result = fill(commands, result, maxCommands, 0,
                Y(float(s.screenH div 2 + 80 - 100)), screenW,
                W(s.screenH * 4), IntroRoadColor)
  # Sky loop (:609-620).
  for i in 0 ..< s.screenW div IntroSkyLoopWidth + 2:
    if i < s.sky.len:
      if s.sky[i] == 0:
        result = sprite(commands, result, maxCommands, CutsceneSlotA,
                        introW, introH, 129, 0, 110, 96,
                        X(-s.skyPosition + float(i * 112) - float(i * 2)),
                        Y(-16.0), W(110), W(96))
      else:
        result = sprite(commands, result, maxCommands, CutsceneSlotA,
                        introW, introH, 128, 0, 1, 96,
                        (int(-s.skyPosition) - 1 + i * 112 - i * 2) * sc,
                        Y(-16.0), W(114), W(96))
  # Distant valley bands (:621-626) stand in for the Cursors hills.
  let valleyShift = int(-s.valleyPosition) * sc
  result = fill(commands, result, maxCommands, valleyShift, Y(70.0),
                screenW, W(148), 0xFF3E6B3E'u32)
  result = fill(commands, result, maxCommands, valleyShift - screenW,
                Y(70.0), screenW, W(148), 0xFF3E6B3E'u32)
  result = fill(commands, result, maxCommands, valleyShift, Y(80.0),
                screenW, W(120), 0xFF2E5230'u32)
  result = fill(commands, result, maxCommands, valleyShift - screenW,
                Y(80.0), screenW, W(120), 0xFF2E5230'u32)
  # Tree strip (:627-630).
  for k in 0 ..< 8:
    result = sprite(commands, result, maxCommands, CutsceneSlotB,
                    treeW, treeH, 0, 0, 256, 64,
                    X(float(k * 256) - s.treePosition), Y(110.0),
                    W(256), W(64))
  # Road tiles (:631-641).
  for l, roadTile in s.road:
    if l mod 3 == 0:
      result = sprite(commands, result, maxCommands, CutsceneSlotA,
                      introW, introH, 0, 176, 48, 48,
                      X(float(l * 16) - s.roadPosition), Y(160.0),
                      W(48), W(48))
      result = sprite(commands, result, maxCommands, CutsceneSlotA,
                      introW, introH, 0, 64, 16, 16,
                      X(float(l * 16 + 16) - s.roadPosition), Y(272.0),
                      W(16), W(16))
    result = sprite(commands, result, maxCommands, CutsceneSlotA,
                    introW, introH, roadTile * 16, 240, 16, 16,
                    X(float(l * 16) - s.roadPosition), Y(208.0),
                    W(16), W(16))
  # Roadside objects (:642-673). Objects 0-3 come from the outdoors tile sheet,
  # which is not bound here, so they are simple coloured silhouettes; the sign
  # (5) is on the Intro sheet.
  for m, obj in s.roadsideObjects:
    let ox = X(float(m * 16) - s.roadPosition - 32.0)
    case obj
    of 0:
      result = fill(commands, result, maxCommands, ox, Y(96.0), W(48),
                    W(96), 0xFF2F5A2F'u32)
    of 1:
      result = fill(commands, result, maxCommands, ox, Y(96.0), W(48),
                    W(64), 0xFF2F5A2F'u32)
      result = fill(commands, result, maxCommands, ox + 16, Y(160.0), W(16),
                    W(32), 0xFF5A3A22'u32)
    of 2, 3:
      result = fill(commands, result, maxCommands, ox, Y(176.0), W(16),
                    W(16), 0xFF7A7A7A'u32)
    of 5:
      result = sprite(commands, result, maxCommands, CutsceneSlotA,
                      introW, introH, 48, 176, 64, 64,
                      ox, Y(128.0), W(64), W(64))
    else:
      discard
  # Fences (:674-689).
  for n, fence in s.roadsideFences:
    if fence != -1:
      result = fill(commands, result, maxCommands,
                    X(float(n * 16) - s.roadPosition), Y(176.0), W(16),
                    W(32), 0xFF8A5A2A'u32)
  # Car (:690-695).
  if not (s.carPositionX == 0.0 and s.carPositionY == 0.0):
    result = sprite(commands, result, maxCommands, CutsceneSlotA,
                    introW, introH, 160, 112, 80, 64,
                    X(s.carPositionX), Y(s.carPositionY), W(80), W(64))
    let carTint = 0xFF000000'u32 or
      (uint32(s.carColorR) shl 16) or (uint32(s.carColorG) shl 8) or
      uint32(s.carColorB)
    result = sprite(commands, result, maxCommands, CutsceneSlotA,
                    introW, introH, 160, 176, 80, 64,
                    X(s.carPositionX), Y(s.carPositionY), W(80), W(64),
                    tint = carTint)
  # Bus and wheels (:696-698).
  result = sprite(commands, result, maxCommands, CutsceneSlotA,
                  introW, introH, 0, 0, 128, 64,
                  X(s.busPositionX), Y(s.busPositionY), W(128), W(64))
  for wheelX in [23.5, 87.5]:
    result = sprite(commands, result, maxCommands, CutsceneSlotA,
                    introW, introH, 21, 54, 5, 5,
                    X(s.busPositionX + wheelX), Y(s.busPositionY + 56.5),
                    W(5), W(5))
  # Bird (:699-702).
  if s.birdPositionX != 0.0 or s.birdPositionY != 0.0:
    result = sprite(commands, result, maxCommands, CutsceneSlotA,
                    introW, introH, 16 + s.birdFrame * 16, 64, 16, 16,
                    X(s.birdPositionX), Y(s.birdPositionY), W(16), W(16))
  # Fade to black (:703-706).
  if s.fadeAlpha > 0.0:
    result = fill(commands, result, maxCommands, 0, 0, screenW, screenH,
                  uint32(min(255, int(s.fadeAlpha * 255.0))) shl 24)

# --- GrandpaStory -----------------------------------------------------------

proc drawGrandpa(commands: ptr RhiCmd; index, maxCommands: cint;
                 s: GrandpaCutsceneState; bank: TextureBank;
                 screenW, screenH: int): cint =
  ## GrandpaStory.draw (GrandpaStory.cs:421-505).
  result = index
  let (texW, texH) = dims(bank, CutsceneSlotA)
  let gs = min(float(screenW) / float(GrandpaSceneWidth),
               float(screenH) / float(GrandpaSceneHeight))
  template GX(v: float): int = int(v * gs)
  template GY(v: float): int = int(v * gs)
  template GW(v: float): int = max(1, int(v * gs))
  let leftX = (screenW - GX(float(GrandpaSceneWidth))) div 2
  let topY = (screenH - GY(float(GrandpaSceneHeight))) div 2
  template SX(v: float): int = leftX + GX(v)
  template SY(v: float): int = topY + GY(v)

  result = fill(commands, result, maxCommands, 0, 0, screenW, screenH,
                0xFF4088F8'u32)
  result = fill(commands, result, maxCommands, 0, 0, screenW, screenH,
                uint32(min(255, int(s.backgroundFade * 255.0))) shl 24)
  if s.drawGrandpa:
    let frameY = (if s.totalMs mod 300 < 150: 240 else: 0)
    result = sprite(commands, result, maxCommands, CutsceneSlotA,
                    texW, texH, 427, frameY, 427, 240,
                    SX(0), SY(0), GW(427 * 3), GW(240 * 3))
    result = sprite(commands, result, maxCommands, CutsceneSlotA,
                    texW, texH, 427 + 74 * ((s.totalMs mod 400) div 100),
                    480, 74, 42,
                    SX(317 * 3), SY(74 * 3), GW(74 * 3), GW(42 * 3))
    result = sprite(commands, result, maxCommands, CutsceneSlotA,
                    texW, texH, 427, 522, 70, 32,
                    SX(320 * 3), SY(75 * 3), GW(70 * 3), GW(32 * 3))
    if s.speechTimer > 8000 and s.speechTimer mod 10000 < 5000:
      result = sprite(commands, result, maxCommands, CutsceneSlotA,
                      texW, texH, 497 + 18 * ((s.totalMs mod 400) div 200),
                      523, 18, 18,
                      SX(189 * 3), SY(69 * 3), GW(18 * 3), GW(18 * 3))
    if s.letterReceived:
      result = sprite(commands, result, maxCommands, CutsceneSlotA,
                      texW, texH, 463, 556, 37, 17,
                      SX(157 * 3), SY(113 * 3), GW(37 * 3), GW(17 * 3))
      if s.speechTimer > 8000 and s.speechTimer mod 10000 > 7000 and
         s.speechTimer mod 10000 < 9000 and s.totalMs mod 600 < 300:
        result = sprite(commands, result, maxCommands, CutsceneSlotA,
                        texW, texH, 500, 556, 37, 17,
                        SX(157 * 3), SY(113 * 3), GW(37 * 3), GW(17 * 3))
      result = sprite(commands, result, maxCommands, CutsceneSlotA,
                      texW, texH, 729, 524, 131, 63,
                      SX(s.letterPositionX), SY(s.letterPositionY),
                      GW(131.0 * s.letterScale), GW(63.0 * s.letterScale))
    # Speech caption (GrandpaStory.cs:449-467). The real queued lines live in
    # sim/cutscenes/grandpa.nim; this tree predates that merge, so the check
    # below uses them as soon as they are exported and keeps a labelled
    # stand-in only until then. Wrapped to the viewport so the longest vanilla
    # line cannot run off either edge.
    if s.speechTimer > 3000:
      let lines =
        when declared(grandpaSpeechLines):
          grandpaSpeechLines(s)
        else:
          @["Grandpa: ...", "Grandpa: This old farm...",
            "Grandpa: ...is yours now.", "Grandpa: Be good.",
            "Grandpa: Now, where is that letter?",
            "Grandpa: Ah.", "Grandpa: Read it when you're ready.",
            "Grandpa: Good luck."]
      let idx = min(s.speechIndex, lines.len - 1)
      let uiW = uiScreenWidth(screenW)
      let uiH = uiScreenHeight(screenH)
      let maxChars = max(20, (uiW - 80) div max(1, textWidthUi("M")))
      let wrapped = wrapText(lines[idx], maxChars)
      let lineStep = fontLineHeight(fontSmall)
      for i, line in wrapped:
        result = centered(commands, result, maxCommands, uiW div 2,
                          uiH - 48 - (wrapped.len - 1 - i) * lineStep, line)
  elif s.scene == GrandpaSceneTimePass:
    result = centered(commands, result, maxCommands,
                      uiScreenWidth(screenW) div 2,
                      uiScreenHeight(screenH) div 2, GrandpaTimePassString)
  elif s.scene == GrandpaSceneJojaOverhead:
    let fade = 1.0 - (float(s.speechTimer) - 7000.0) / 2000.0
    let a = uint8(max(0, min(255, int(max(0.0, min(1.0, fade)) * 255.0))))
    result = sprite(commands, result, maxCommands, CutsceneSlotA,
                    texW, texH, 0, 0, 427, 240,
                    SX(0), SY(0), GW(427 * 3), GW(240 * 3), alpha = a)
    result = sprite(commands, result, maxCommands, CutsceneSlotA,
                    texW, texH, 264 + (s.totalMs mod 500) div 250 * 19,
                    581, 19, 17, SX(22 * 3), SY(211 * 3),
                    GW(19 * 3), GW(17 * 3), alpha = a)
  if (s.scene == GrandpaSceneJojaOverhead and s.speechTimer >= 5000) or
     s.scene == GrandpaSceneJojaPan:
    let alpha =
      if s.scene == GrandpaSceneJojaPan: 255'u8
      else: uint8(max(0, min(255, int((float(s.speechTimer) - 7000.0) /
                                    2000.0 * 255.0))))
    result = sprite(commands, result, maxCommands, CutsceneSlotA,
                    texW, texH, 0, 600, 1200, 180,
                    GX(s.panX), GY(float(screenH) / gs / 2.0 - 360.0),
                    GW(1200 * 4), GW(180 * 4), alpha = alpha)
  if s.scene == GrandpaSceneDesk:
    result = sprite(commands, result, maxCommands, CutsceneSlotA,
                    texW, texH, 550, 540, 56 + s.parallaxPan, 35,
                    SX(float(261 - s.parallaxPan)), SY(145.0),
                    GW(float(56 + s.parallaxPan) * 4), GW(35 * 4))
    let lift = max(0, min(60, (s.speechTimer - 5000) div 8))
    result = sprite(commands, result, maxCommands, CutsceneSlotA,
                    texW, texH, 264, 434, 56 + s.parallaxPan, 141,
                    SX(float(261 - s.parallaxPan)), SY(float(4 + lift)),
                    GW(float(56 + s.parallaxPan) * 4), GW(141 * 4))
    if s.speechTimer > 3000:
      result = sprite(commands, result, maxCommands, CutsceneSlotA,
                      texW, texH,
                      729 + min(2, s.letterOpenTimer div 200) * 131,
                      508, 131, 79,
                      SX(float(286 - s.parallaxPan)),
                      SY(float(32 + lift + min(30, s.letterOpenTimer div 4))),
                      GW(131 * 3), GW(79 * 3))
    result = sprite(commands, result, maxCommands, CutsceneSlotA,
                    texW, texH, s.parallaxPan, 240, 320, 180,
                    SX(0), SY(0), GW(320 * 4), GW(180 * 4))
    result = sprite(commands, result, maxCommands, CutsceneSlotA,
                    texW, texH, 20, 428, 232, 172,
                    SX(187.0 - float(s.parallaxPan) * 2.5), SY(8.0),
                    GW(232 * 4), GW(172 * 4))
  # Final fade (:500-503): blue when leaving to the Intro, black otherwise.
  if s.foregroundFade > 0.0:
    let color =
      if s.fadingToQuit: 0xFF4088F8'u32
      else: InkBlack
    result = fill(commands, result, maxCommands, 0, 0, screenW, screenH,
                  (uint32(min(255, int(s.foregroundFade * 255.0))) shl 24) or
                  (color and 0x00FFFFFF'u32))
  # Letter overlay (the LetterViewerMenu stand-in). Laid out in 720p UI space
  # and mapped once: the text pass (label/textCmds) applies ui_scale itself, so
  # the old device-space panel origin was scaled a second time and the lines
  # left the parchment at 1080p.
  if s.letterOpen:
    result = fill(commands, result, maxCommands, 0, 0, screenW, screenH,
                  0xB0000000'u32)
    let uiW = uiScreenWidth(screenW)
    let uiH = uiScreenHeight(screenH)
    let panelW = min(uiW - 80, 760)
    let panelH = min(uiH - 80, 520)
    let panelX = (uiW - panelW) div 2
    let panelY = (uiH - panelH) div 2
    result = fill(commands, result, maxCommands,
                  uiPx(panelX), uiPx(panelY),
                  uiSpan(panelX, panelX + panelW),
                  uiSpan(panelY, panelY + panelH), 0xFFF4E4C1'u32)
    result = fill(commands, result, maxCommands,
                  uiPx(panelX), uiPx(panelY),
                  uiSpan(panelX, panelX + panelW), uiPx(6),
                  0xFF8A5A2A'u32)
    var y = panelY + 24
    let lineHeight = 24
    let maxChars = max(8, (panelW - 40) div max(1, textWidthUi("M")))
    for line in wrapText(grandpaLetterText(s).join("\n"), maxChars):
      if y + lineHeight > panelY + panelH - 40:
        break
      result = label(commands, result, maxCommands, panelX + 20, y,
                     line, 0xFF3A2A16'u32)
      y += lineHeight
    result = centered(commands, result, maxCommands, uiW div 2,
                      panelY + panelH - 32,
                      "Cross: close", 0xFF6A4A26'u32)
  elif s.mouseActive:
    result = centered(commands, result, maxCommands,
                      uiScreenWidth(screenW) div 2,
                      uiScreenHeight(screenH) - 56,
                      "Cross: read the letter", InkGold)

# --- BoatJourney ------------------------------------------------------------

proc drawBoat(commands: ptr RhiCmd; index, maxCommands: cint;
              s: BoatJourneyState; bank: TextureBank;
              screenW, screenH: int): cint =
  ## BoatJourney.draw (BoatJourney.cs:703-731).
  result = index
  let sc = cutscenePixelScale(screenH)
  let (texW, texH) = dims(bank, CutsceneSlotA)
  template BX(v: float): int = int(s.boatTransformX(v)) * sc
  template BY(v: float): int = int(s.boatTransformY(v)) * sc
  template BW(v: float): int = max(1, int(v * s.zoom) * sc)

  result = fill(commands, result, maxCommands, 0, 0, screenW, screenH,
                boatWaterColor(s.season))
  # Map sheet and its two side strips (:709-711).
  result = sprite(commands, result, maxCommands, CutsceneSlotA, texW, texH,
                  0, 0, BoatMapWidth, BoatMapHeight,
                  BX(0.0), BY(0.0), BW(float(BoatMapWidth)),
                  BW(float(BoatMapHeight)))
  result = sprite(commands, result, maxCommands, CutsceneSlotA, texW, texH,
                  0, 337, 640, 294,
                  BX(-640.0), BY(331.0), BW(640), BW(294))
  result = sprite(commands, result, maxCommands, CutsceneSlotA, texW, texH,
                  0, 337, 640, 294,
                  BX(640.0), BY(343.0), BW(640), BW(294))
  # Waves and sparkles (:712-720).
  for wave in s.waves:
    result = sprite(commands, result, maxCommands, CutsceneSlotA, texW, texH,
                    640, 506, 32, 12, BX(wave.x), BY(wave.y),
                    BW(32), BW(12), alpha = 170'u8)
  for sparkle in s.sparkles:
    result = sprite(commands, result, maxCommands, CutsceneSlotA, texW, texH,
                    647, 524, 1, 1, BX(sparkle.x), BY(sparkle.y),
                    BW(3), BW(3), alpha = 200'u8)
  # Other boats (:721-724).
  for boat in s.otherBoats:
    result = sprite(commands, result, maxCommands, CutsceneSlotA, texW, texH,
                    640, 416, 32, 32, BX(boat.x), BY(boat.y),
                    BW(32), BW(32))
  # Seagulls (:725-728).
  for gull in s.seagulls:
    result = sprite(commands, result, maxCommands, CutsceneSlotA, texW, texH,
                    646, 560, 5, 14, BX(gull.x), BY(gull.y),
                    BW(5), BW(14))
  # Smoke puffs from the dock stack (:654-660).
  for puff in s.smoke:
    result = sprite(commands, result, maxCommands, CutsceneSlotA, texW, texH,
                    640, 480, 16, 16, BX(puff.x), BY(puff.y),
                    BW(16), BW(16), alpha = 180'u8)
  # The player's boat (:731).
  result = sprite(commands, result, maxCommands, CutsceneSlotA, texW, texH,
                  s.boatFrameX, s.boatFrameY, 32, 32,
                  BX(s.boatX) - BW(16), BY(s.boatY) - BW(16),
                  BW(32), BW(32))
  if s.fade > 0.0:
    result = fill(commands, result, maxCommands, 0, 0, screenW, screenH,
                  uint32(min(255, int(s.fade * 255.0))) shl 24)

# --- event-owned custom scenes ---------------------------------------------

proc drawMaruComet*(commands: ptr RhiCmd; index, maxCommands: cint;
                    s: MaruCometState; bank: TextureBank;
                    screenW, screenH: int): cint =
  ## MaruComet.draw (MaruComet.cs:167-205). The C# class works in real
  ## viewport pixels with zoomLevel 1, so the view derives the centre from the
  ## actual screen instead of trusting the state's default 1920x1080 centre.
  result = index
  let (texW, texH) = dims(bank, CustomSceneSlot)
  let zoom = max(1, s.zoom)
  let centerX = screenW div 2
  let centerY = screenH div 2
  let originX = centerX - 71 * zoom
  let originY = centerY + 71 * zoom
  let ms = s.totalTimer
  let shift = (ms div 2) mod 808
  if texW > 0 and texH > 0:
    # Comet tail: source (247,0,265,240) with origin (265,0), drawn twice 808
    # apart so the diagonal always covers the telescope.
    result = sprite(commands, result, maxCommands, CustomSceneSlot,
                    texW, texH, 247, 0, 265, 240,
                    originX + shift - 265 * zoom, originY - shift,
                    265 * zoom, 240 * zoom)
    result = sprite(commands, result, maxCommands, CustomSceneSlot,
                    texW, texH, 247, 0, 265, 240,
                    originX + shift + 808 - 265 * zoom,
                    originY - shift - 808, 265 * zoom, 240 * zoom)
    # Telescope circle, animated over three frames every 300 ms.
    let frame = (ms mod 300) div 100
    result = sprite(commands, result, maxCommands, CustomSceneSlot,
                    texW, texH, frame * 143, 240, 143, 143,
                    centerX - 71 * zoom, centerY - 71 * zoom,
                    143 * zoom, 143 * zoom)
    # Flyby stars at three depths, Color.White * 0.4.
    for point in s.flybys:
      result = sprite(commands, result, maxCommands, CustomSceneSlot,
                      texW, texH, 0, 0, 8, 8,
                      originX + int(point.x), originY + int(point.y),
                      8 * zoom, 8 * zoom, alpha = 102'u8)
    for point in s.flybysClose:
      result = sprite(commands, result, maxCommands, CustomSceneSlot,
                      texW, texH, 0, 0, 8, 8,
                      originX + int(point.x), originY + int(point.y),
                      8 * (zoom + 1), 8 * (zoom + 1), alpha = 102'u8)
    for point in s.flybysFar:
      result = sprite(commands, result, maxCommands, CustomSceneSlot,
                      texW, texH, 0, 0, 8, 8,
                      originX + int(point.x), originY + int(point.y),
                      8 * max(1, zoom - 1), 8 * max(1, zoom - 1),
                      alpha = 102'u8)
    # Telescope mask over the flybys.
    result = sprite(commands, result, maxCommands, CustomSceneSlot,
                    texW, texH, 0, 97, 143, 143,
                    centerX - 71 * zoom, centerY - 71 * zoom,
                    143 * zoom, 143 * zoom)
  # Black surround outside the telescope (four staminaRect draws).
  let left = centerX - 71 * zoom
  let top = centerY - 71 * zoom
  let right = centerX + 71 * zoom
  let bottom = centerY + 71 * zoom
  result = fill(commands, result, maxCommands, 0, 0, max(0, left), screenH,
                InkBlack)
  result = fill(commands, result, maxCommands, 0, 0, screenW, max(0, top),
                InkBlack)
  result = fill(commands, result, maxCommands, right, 0,
                max(0, screenW - right), screenH, InkBlack)
  result = fill(commands, result, maxCommands, left, bottom,
                screenW, max(0, screenH - bottom), InkBlack)
  # Typewriter caption, horizontally centred at centerOfScreen.X with the
  # bottom clamp from MaruComet.cs:187-194.
  let shown = min(s.currentString.len, max(0, s.currentStringCharacter))
  if shown > 0:
    let caption = s.currentString[0 ..< shown]
    let uiW = uiScreenWidth(screenW)
    let uiH = uiScreenHeight(screenH)
    var y = (centerY + 79 * zoom) * uiH div max(1, screenH)
    let lineH = fontLineHeight(fontSmall)
    if y + lineH > uiH:
      y = uiH - lineH
    result = centered(commands, result, maxCommands, uiW div 2, y, caption,
                      MaruCometPurple)
  # Closing black wash (Color.Black * fade).
  if s.fade > 0.0:
    result = fill(commands, result, maxCommands, 0, 0, screenW, screenH,
                  uint32(min(255, max(0, int(s.fade * 255.0)))) shl 24)

proc drawGreenTea*(commands: ptr RhiCmd; index, maxCommands: cint;
                   s: GreenTeaState; bank: TextureBank;
                   screenW, screenH: int): cint =
  ## EventScript_GreenTea.draw and drawAboveAlwaysFront (:105-212). The
  ## painting is a fixed 1920x1080 canvas centred on the viewport, exactly
  ## like the C# topLeft calculation; the buddy's sim position is relative to
  ## the state's own top-left, so it is rebased onto the real one.
  result = index
  let (texW, texH) = dims(bank, CustomSceneSlot)
  let topX = (screenW - GreenTeaW) div 2
  let topY = (screenH - GreenTeaH) div 2
  template GX(v: float): int = topX + int(v)
  template GY(v: float): int = topY + int(v)
  # Painted wall, carpet strips, hill and tea set.
  result = fill(commands, result, maxCommands, GX(208), GY(8),
                GreenTeaW - 416, GreenTeaH - 16, GreenTeaBg)
  if texW > 0 and texH > 0:
    for i in 0 ..< 5:
      result = sprite(commands, result, maxCommands, CustomSceneSlot,
                      texW, texH, 386, 472, 71, 16,
                      GX(float(208 + i * 71 * 4)), GY(540.0), 71 * 4, 16 * 4)
  result = fill(commands, result, maxCommands, GX(208), GY(540 + 60),
                GreenTeaW - 416, GreenTeaH div 2 - 76, GreenTeaHill)
  if texW > 0 and texH > 0:
    result = sprite(commands, result, maxCommands, CustomSceneSlot,
                    texW, texH, 0, 315, 72, 69,
                    GX(276 * 4), GY(110 * 4), 72 * 4, 69 * 4)
    result = sprite(commands, result, maxCommands, CustomSceneSlot,
                    texW, texH, 145, 440, 129, 72,
                    GX(196 * 4), GY(144 * 4), 129 * 4, 72 * 4)
    let cupFrame = (s.phaseTimer div 200) mod 4
    result = sprite(commands, result, maxCommands, CustomSceneSlot,
                    texW, texH, 336 + cupFrame * 44, 493, 44, 19,
                    GX(200 * 4), GY(152 * 4), 44 * 4, 19 * 4)
    result = sprite(commands, result, maxCommands, CustomSceneSlot,
                    texW, texH, 278, 482, 19, 30,
                    GX(215 * 4), GY(170 * 4), 19 * 4, 30 * 4)
    # Buddy: setBuddyFrame (:465-473): x = frame%5*27, y = 242 + frame/5*32.
    if s.buddy.active:
      let frame = max(0, s.buddy.frame)
      let bx = int(s.buddy.x - float(s.topLeftX) + float(topX))
      let by = int(s.buddy.y - float(s.topLeftY) + float(topY))
      result = sprite(commands, result, maxCommands, CustomSceneSlot,
                      texW, texH, frame mod 5 * 27, 242 + frame div 5 * 32,
                      27, 32, bx, by, 27 * 4, 32 * 4)
  # Light leaf frame bands.
  result = fill(commands, result, maxCommands, GX(208), GY(8), 296,
                GreenTeaH - 16, GreenTeaLightLeaf)
  result = fill(commands, result, maxCommands, GX(float(GreenTeaW - 504)),
                GY(8), 296, GreenTeaH - 16, GreenTeaLightLeaf)
  result = fill(commands, result, maxCommands, GX(504), GY(900), 936, 180,
                GreenTeaLightLeaf)
  result = fill(commands, result, maxCommands, GX(504), GY(8), 936, 180,
                GreenTeaLightLeaf)
  if texW > 0 and texH > 0:
    # A representative run of the leaf ornaments (:122-145). The C# list is
    # longer and rotates many of them; the RHI quad has no rotation field, so
    # the port keeps their positions and drops only the angle.
    for leaf in [(124, 213), (154, 205), (200, 213), (244, 209), (290, 205),
                 (325, 213), (148, 27), (142, 40), (148, 70), (138, 102),
                 (148, 150), (135, 186)]:
      result = sprite(commands, result, maxCommands, CustomSceneSlot,
                      texW, texH, 462, 470, 50, 22,
                      GX(float(leaf[0] * 4)), GY(float(leaf[1] * 4)),
                      50 * 4, 22 * 4, tint = GreenTeaLightLeaf)
  # Dark leaf frame bands.
  result = fill(commands, result, maxCommands, GX(208), GY(8), 140,
                GreenTeaH - 16, GreenTeaDarkLeaf)
  result = fill(commands, result, maxCommands, GX(float(GreenTeaW - 340)),
                GY(8), 132, GreenTeaH - 16, GreenTeaDarkLeaf)
  result = fill(commands, result, maxCommands, GX(340), GY(1020), 1240, 60,
                GreenTeaDarkLeaf)
  result = fill(commands, result, maxCommands, GX(340), GY(8), 1240, 60,
                GreenTeaDarkLeaf)
  if texW > 0 and texH > 0:
    for leaf in [(94, 213), (124, 213), (153, 207), (200, 214), (244, 209),
                 (290, 205), (325, 213), (350, 213)]:
      result = sprite(commands, result, maxCommands, CustomSceneSlot,
                      texW, texH, 462, 470, 50, 22,
                      GX(float(leaf[0] * 4)), GY(float((leaf[1] + 112) * 4)),
                      50 * 4, 22 * 4, tint = GreenTeaDarkLeaf)
    # Flower clusters and stems (:182-203), again unrotated.
    for flower in [(111, 228), (159, 214), (226, 232), (294, 218), (358, 221)]:
      result = sprite(commands, result, maxCommands, CustomSceneSlot,
                      texW, texH, 79, 354, 41, 27,
                      GX(float(flower[0] * 4)), GY(float(flower[1] * 4)),
                      41 * 4, 27 * 4, tint = GreenTeaDarkLeaf)
  # Typewriter caption: Event.draw draws e.spriteTextToDraw centred at
  # viewport.Width/2, viewport.Height-192 with int_useMeForAnything2 = 6,
  # i.e. SpriteText.color_Green (Event.cs:11428-11433).
  if s.spriteTextToDraw.len > 0:
    result = centered(commands, result, maxCommands,
                      uiScreenWidth(screenW) div 2,
                      max(0, uiScreenHeight(screenH) - 192),
                      s.spriteTextToDraw, GreenTeaInk)
  # Closing wash (drawAboveAlwaysFront :206-212).
  if s.currentPhase == GreenTeaPhaseEnd:
    let a = uint32(min(255, max(0, int((1.0 -
      float(min(2000, max(0, s.phaseTimer))) / 2000.0) * 255.0))))
    result = fill(commands, result, maxCommands, 0, 0, screenW, screenH,
                  (a shl 24) or (GreenTeaDarkLeaf and 0x00FFFFFF'u32))

# --- entry point ------------------------------------------------------------

proc drawCutscene*(commands: ptr RhiCmd; index, maxCommands: cint;
                   cutscene: CutsceneSession; bank: TextureBank;
                   screenW, screenH: int): cint =
  ## Draw the open cutscene as an opaque full screen. Returns the next free
  ## command index. The caller has already checked cutscene.open.
  result = case cutscene.kind
    of ckIntro:
      drawIntro(commands, index, maxCommands, cutscene.intro, bank,
                screenW, screenH)
    of ckGrandpaStory:
      drawGrandpa(commands, index, maxCommands, cutscene.grandpa, bank,
                  screenW, screenH)
    of ckBoatJourney:
      drawBoat(commands, index, maxCommands, cutscene.boat, bank,
               screenW, screenH)
