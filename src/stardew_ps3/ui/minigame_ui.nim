## Pure UI layout for the minigames: labels, rows and 720p button boxes.
##
## The C# games draw their own buttons with SpriteText; the port keeps the
## text and the hit boxes here so sim (menu cursor), render (drawing) and the
## host (input) agree on one layout. Nothing in this module touches the
## renderer, so the host suite can assert the row order and hit tests.
##
## UI space is the project's 720p reference (ui/ui_scale.nim); the view maps
## these boxes through uiPx.

import ../sim/minigames

type
  MinigameButtonLayout* = object
    action*: MinigameAction
    label*: string
    x*, y*, w*, h*: int

const
  MinigameButtonW* = 260
  MinigameButtonH* = 52
  MinigameButtonGap* = 12
  MinigameLineGap* = 4   ## breathing room between two stacked HUD lines

proc lineAdvance*(scale = 1; lineHeight: int; gap = MinigameLineGap): int =
  ## Vertical pitch between two stacked text lines: the scaled font line plus
  ## the gap. A fixed pitch shorter than the line is what made the Prairie
  ## King LIVES/COINS/WAVE/TIME rows overlap each other.
  max(1, scale) * max(1, lineHeight) + gap

proc stackOffsets*(scales: openArray[int]; lineHeight: int;
                   gap = MinigameLineGap): seq[int] =
  ## Top offset of each line in a stacked HUD block. Consecutive offsets are
  ## always at least one full scaled line apart, so no two lines can overlap
  ## whatever mix of text scales a screen uses.
  var y = 0
  for scale in scales:
    result.add y
    y += lineAdvance(scale, lineHeight, gap)

proc actionLabel*(action: MinigameAction): string =
  ## Short English labels. The vanilla copy lives in
  ## Strings\StringsFromCSFiles (Slots.cs.12117/12118, CalicoJack.cs.11924...);
  ## the localization dump is not staged, so these are plain placeholders.
  case action
  of maNone: ""
  of maSpin10: "SPIN  x10"
  of maSpin100: "SPIN  x100"
  of maDone: "DONE"
  of maHit: "HIT"
  of maStand: "STAND"
  of maDoubleOrNothing: "DOUBLE OR NOTHING"
  of maPlayAgain: "PLAY AGAIN"
  of maQuit: "QUIT"

proc minigameTitle*(kind: MinigameKind): string =
  case kind
  of mgkSlots: "Calico Desert Casino - Slots"
  of mgkCalicoJack: "Calico Jack"
  of mgkDarts: "Darts"
  of mgkTargetGame: "Slingshot Range"
  of mgkMineCart: "Junimo Kart"
  of mgkPrairieKing: "Journey of the Prairie King"
  of mgkWheelSpin: "Stardew Valley Fair - Wheel of Fortune"
  of mgkStrength: "Stardew Valley Fair - Strength Test"
  of mgkFairFishing: "Stardew Valley Fair - Fishing Contest"

proc layoutActions*(actions: openArray[MinigameAction];
                    screenWidth, screenHeight: int): seq[MinigameButtonLayout] =
  ## A centred column under the play field. Vanilla anchors each button to a
  ## different corner; one column keeps the pad cursor and the hit test
  ## unambiguous in this port.
  let x = screenWidth div 2 - MinigameButtonW div 2
  var y = screenHeight div 2 + 40
  for action in actions:
    result.add MinigameButtonLayout(
      action: action, label: actionLabel(action),
      x: x, y: y, w: MinigameButtonW, h: MinigameButtonH)
    y += MinigameButtonH + MinigameButtonGap

proc buttonAt*(layout: openArray[MinigameButtonLayout];
               x, y: int): MinigameAction =
  ## Hit test in 720p UI space (mouse/touch debug paths).
  for button in layout:
    if x >= button.x and x < button.x + button.w and
       y >= button.y and y < button.y + button.h:
      return button.action
  maNone

proc hintLine*(kind: MinigameKind): string =
  ## One line of controls under the field.
  case kind
  of mgkSlots: "UP/DOWN choose   CROSS spin   CIRCLE done"
  of mgkCalicoJack: "UP/DOWN choose   CROSS confirm"
  of mgkDarts: "DPAD aim   hold CROSS to charge, release to throw"
  of mgkTargetGame: "DPAD aim   CROSS shoot"
  of mgkMineCart: "CROSS jump   CIRCLE quit"
  of mgkPrairieKing:
    "DPAD move   hold CROSS to shoot   SQUARE powerup   CIRCLE quit"
  of mgkWheelSpin: "CROSS/any key skip   the arrow stops on its own"
  of mgkStrength: "CROSS swing the hammer   CROSS dismiss the result"
  of mgkFairFishing:
    "CROSS cast, then hold CROSS to lift the bar   CROSS skips results"
