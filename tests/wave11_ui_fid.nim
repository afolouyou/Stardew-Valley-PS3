## Wave 11 UI fidelity: HUD anchoring, dialogue stacking and minigame layout.
##
## Every check here is a geometry regression for a bug that was visible at
## 720p or 1080p, with the vanilla anchor cited in the source comment of the
## code it guards. The tests stay pure: fixture fonts and the command list,
## no texture upload and no console.

import std/[sequtils, unittest]

import bones_rhi
import text

import stardew_ps3/render/[cutscene_view, dialogue_view, font, hud_view,
                         minigame_view, texture]
import stardew_ps3/ui/[hud, minigame_ui, ui_scale]
import stardew_ps3/sim/cutscenes
import stardew_ps3/sim/minigames
import stardew_ps3/sim/minigames/[calicojack, strength]

const
  CursorsSlotLocal = 9
  FontSlotLocal = 11

proc fixtureFont(atlasY, glyphH, lineH: int): RhiFont =
  ## Printable ASCII in an 8x(glyphH) cell with an 8 px advance, so a text
  ## quad's height is exactly the glyph height the layout must clear.
  result = RhiFont(atlasSlot: FontSlotLocal, atlasWidth: 128, atlasHeight: 400,
                   atlasY: atlasY, lineHeight: lineH, ascent: lineH - 2)
  for cp in 32 .. 126:
    result.glyphs.add RhiGlyph(
      codepoint: int32(cp),
      x: int32(((cp - 32) mod 16) * 8), y: int32(((cp - 32) div 16) * glyphH),
      w: 8, h: int32(glyphH), xOffset: 0, yOffset: 0, xAdvance: 8)

proc installFixtureFonts() =
  ## SmallFont mirrors the real atlas (28 px line, short glyphs); SpriteFont1
  ## keeps its real 42 px line with tall glyphs so header stacking is honest.
  let atlas = Texture(width: 128, height: 400,
                      rgba: newSeq[uint8](128 * 400 * 4))
  installFont(fontSmall, fixtureFont(atlasY = 272, glyphH = 10, lineH = 28),
              atlas)
  installFont(fontSprite, fixtureFont(atlasY = 0, glyphH = 40, lineH = 42),
              atlas)

proc hudState(): HudViewState =
  HudViewState(
    screenWidth: 1280, screenHeight: 720,
    cursorsSlot: CursorsSlotLocal, cursorsTexW: 640, cursorsTexH: 640,
    timeOfDay: 600, day: 1, season: 0, money: 500,
    stamina: 270, maxStamina: 270, raining: false,
    timePassing: true, machinePrompt: "", machineNoticeTicks: 0,
    volumeHudTicks: 0)

proc recordHud(state: HudViewState): seq[RhiCmd] =
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  var cache = HudClockCache()
  let count = int(drawHud(addr buffer[0], 0, cint(buffer.len), state, cache))
  buffer[0 ..< count]

proc textQuads(cmds: seq[RhiCmd]): seq[RhiCmd] =
  cmds.filterIt(rhiKind(it.kind) == RhiKindTexturedQuadAlpha and
                rhiCmdSlot(it.kind) == FontSlotLocal)

suite "wave11 ui fidelity: money dial field":
  test "painted digits keep their column in the fixed 8-digit field":
    # MoneyDial.cs:118-140 advances 24 px for skipped leading zeros too.
    check moneyFieldOffset(8) == 0
    check moneyFieldOffset(3) == 5 * MoneyDigitPitch
    check moneyFieldOffset(1) == 7 * MoneyDigitPitch
    # The ones digit always lands in the last column.
    for value in [0, 5, 500, 12345, 99999999]:
      let digits = moneyDigits(value)
      let last = moneyFieldOffset(digits.len) + digits[^1].xOffset
      check last == (MoneyNumDigits - 1) * MoneyDigitPitch

suite "wave11 ui fidelity: health gauge":
  test "health frame clears the stamina gauge and the fill uses vanilla offsets":
    installFixtureFonts()
    for height in [720, 1080]:
      setUiScaleForScreenHeight(height)
      var state = hudState()
      state.screenWidth = height * 16 div 9
      state.screenHeight = height
      state.inMine = true
      state.health = 50
      state.maxHealth = 100
      let cmds = recordHud(state)
      let blends = cmds.filterIt(rhiKind(it.kind) == RhiKindBlendRect)
      # The stamina fill and its darker top edge are blend rects too, so pick
      # the health fill by its vanilla 24 px column.
      let uiW = uiScreenWidth(state.screenWidth)
      let barH = 168
      # The stamina fill shares the 24 px width, so anchor on the health
      # column (frame + 12) first.
      let fills = blends.filterIt(it.x == int32(uiPx(uiW - 112 + 12)) and
                                  it.w == int32(uiPx(24)) and
                                  it.h > int32(uiPx(4)))
      check fills.len == 1
      let fill = fills[0]
      let frameX = fill.x - int32(uiPx(12))
      # Game1.cs:14534-14556: frame at staminaOrigin.X - 56 = right - 112.
      check frameX == int32(uiPx(uiW - 112))
      check fill.w == int32(uiPx(24))
      # Fill starts 48 px below the frame top and grows upward.
      let frameY = int32(uiPx(uiScreenHeight(state.screenHeight) - (224 + 16)))
      check fill.y + fill.h == frameY + int32(uiPx(48 + barH))
      check fill.h == int32(uiPx(barH div 2))
      # The frame itself is three Cursors cells (top cap 268,408, stretched
      # middle 268,424 and bottom cap 268,448 at 4x).
      var caps = 0
      for c in cmds:
        if rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
           rhiCmdSlot(c.kind) == state.cursorsSlot and
           int(c.x) == int(uiPx(uiW - 112)):
          inc caps
      check caps >= 3
      # No horizontal overlap with the stamina gauge at right - 56.
      check frameX + int32(uiPx(48)) <= int32(state.screenWidth - uiPx(56))
    setUiScaleForScreenHeight(720)

suite "wave11 ui fidelity: clock text":
  test "shadow sits left and below the lit glyphs in the darker colour":
    installFixtureFonts()
    var state = hudState()
    let cmds = recordHud(state)
    let quads = textQuads(cmds)
    let dateLen = formatDate(state.day).len
    # The date is the first block: dateLen shadow glyphs, then dateLen lit.
    check quads.len >= 2 * dateLen
    check quads[0].x == quads[dateLen].x - 3   # Utility.cs:5341-5345 (-3, +3)
    check quads[0].y == quads[dateLen].y + 3
    check quads[0].color == TextShadowDarkerColor

  test "time after midnight is red, not dimmed":
    installFixtureFonts()
    var state = hudState()
    state.timeOfDay = 2500
    state.timePassing = false
    let cmds = recordHud(state)
    let quads = textQuads(cmds)
    let dateLen = formatDate(state.day).len
    let timeLen = formatClock(state.timeOfDay).len
    # date shadow+lit, time shadow+lit: the lit time block starts here.
    let litTimeStart = 2 * dateLen + timeLen
    for i in 0 ..< timeLen:
      check quads[litTimeStart + i].color == TimeLateColor

suite "wave11 ui fidelity: dialogue box":
  test "speaker line never overlaps the first body line":
    installFixtureFonts()
    let view = DialogueView(
      screenWidth: 1280, screenHeight: 720,
      speaker: "Abigail",
      lines: @["Hello there."],
      charsShown: 12, pageChars: 12, pageIndex: 0, pageCount: 1)
    var buffer = newSeq[RhiCmd](RhiMaxCommands)
    let count = int(drawDialogueBox(addr buffer[0], 0, cint(buffer.len), view))
    let quads = textQuads(buffer[0 ..< count])
    check quads.len >= "Abigail".len + 1
    let speakerY = quads[0].y
    let speakerH = quads[0].h
    let bodyY = quads["Abigail".len].y
    check bodyY >= speakerY + speakerH

  test "hint stays inside the panel's right and bottom edges":
    installFixtureFonts()
    let view = DialogueView(
      screenWidth: 1280, screenHeight: 720,
      speaker: "Abigail",
      lines: @["Hello there."],
      charsShown: 12, pageChars: 12, pageIndex: 9, pageCount: 10)
    var buffer = newSeq[RhiCmd](RhiMaxCommands)
    let count = int(drawDialogueBox(addr buffer[0], 0, cint(buffer.len), view))
    let quads = textQuads(buffer[0 ..< count])
    let hint = quads[^1]
    let panelH720 = DialoguePanelMinH
    let py720 = 720 - panelH720 - DialoguePanelBottom
    let px720 = (1280 - DialoguePanelW) div 2
    check hint.x + hint.w <= int32(uiPx(px720 + DialoguePanelW -
                                       DialoguePadX))
    check hint.y + hint.h <= int32(uiPx(py720 + panelH720))

suite "wave11 ui fidelity: minigame layout space":
  test "wheel, strength and fair fishing stay inside 720p and 1080p":
    installFixtureFonts()
    for height in [720, 1080]:
      setUiScaleForScreenHeight(height)
      defer: setUiScaleForScreenHeight(720)
      let width = height * 16 div 9
      for kind in [mgkWheelSpin, mgkStrength, mgkFairFishing]:
        var buffer = newSeq[RhiCmd](RhiMaxCommands)
        let count = int(drawMinigame(addr buffer[0], 0, cint(buffer.len),
                                     MinigameSession(kind: kind), width, height))
        for c in buffer[0 ..< count]:
          checkpoint($kind & " at " & $height & ": " & $c.x & "," & $c.y &
                     " " & $c.w & "x" & $c.h)
          check c.x >= 0
          check c.y >= 0
          check c.x + c.w <= width
          check c.y + c.h <= height

  test "strength bar is centred in UI space at 1080p":
    installFixtureFonts()
    setUiScaleForScreenHeight(1080)
    defer: setUiScaleForScreenHeight(720)
    var buffer = newSeq[RhiCmd](RhiMaxCommands)
    let count = int(drawMinigame(addr buffer[0], 0, cint(buffer.len),
                                 MinigameSession(kind: mgkStrength),
                                 1920, 1080))
    let cmds = buffer[0 ..< count]
    let uiW = uiScreenWidth(1920)
    let frameX = uiW div 2 - StrengthBarW div 2 - 4
    let frame = cmds.filterIt(rhiKind(it.kind) == RhiKindFillRect and
                             it.w == int32(uiPx(StrengthBarW + 8)) and
                             it.h == int32(uiPx(StrengthBarH + 8)))
    check frame.len == 1
    check frame[0].x == int32(uiPx(frameX))

  test "calico hand rows never overlap the action buttons":
    installFixtureFonts()
    setUiScale(1, 1)
    var session = MinigameSession(kind: mgkCalicoJack)
    session.calico = CalicoJackGame(
      dealerTurnTimer: -1, startTimer: 0, showingResults: false,
      dealerCards: @[CalicoCard(value: 10, state: 1)],
      playerCards: @[CalicoCard(value: 5, state: 1),
                     CalicoCard(value: 7, state: 1)])
    var buffer = newSeq[RhiCmd](RhiMaxCommands)
    let count = int(drawMinigame(addr buffer[0], 0, cint(buffer.len),
                                 session, 1280, 720))
    let cmds = buffer[0 ..< count]
    let cards = cmds.filterIt(it.w == 96 and it.h == 144)
    let buttons = cmds.filterIt(it.w == int32(MinigameButtonW) and
                                it.h == int32(MinigameButtonH))
    check cards.len >= 2
    check buttons.len >= 2
    for card in cards:
      for button in buttons:
        check card.y + card.h <= button.y or button.y + button.h <= card.y

suite "wave11 ui fidelity: cutscene text":
  test "grandpa letter text stays inside its parchment at 1080p":
    installFixtureFonts()
    setUiScaleForScreenHeight(1080)
    defer: setUiScaleForScreenHeight(720)
    var session = CutsceneSession(kind: ckGrandpaStory)
    session.grandpa.letterOpen = true
    var bank: TextureBank
    var buffer = newSeq[RhiCmd](RhiMaxCommands)
    let count = int(drawCutscene(addr buffer[0], 0, cint(buffer.len),
                                 session, bank, 1920, 1080))
    let cmds = buffer[0 ..< count]
    let parchment = cmds.filterIt(rhiKind(it.kind) == RhiKindFillRect and
                                  it.color == 0xFFF4E4C1'u32)
    check parchment.len == 1
    let panel = parchment[0]
    let texts = cmds.filterIt(rhiKind(it.kind) == RhiKindTexturedQuadAlpha and
                              rhiCmdSlot(it.kind) == FontSlotLocal)
    check texts.len > 0
    for c in texts:
      checkpoint("letter text at " & $c.x & "," & $c.y)
      check c.x >= panel.x and c.x + c.w <= panel.x + panel.w
      check c.y >= panel.y and c.y + c.h <= panel.y + panel.h
