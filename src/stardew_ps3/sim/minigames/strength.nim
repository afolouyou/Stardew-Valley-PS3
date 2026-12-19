## The hammer strength meter at the Stardew Valley Fair, ported from
## StardewValley.Menus/StrengthGame.cs.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   StrengthGame.cs:25-32     constructor: power 0, changeSpeed 3 or 4
##   StrengthGame.cs:35-56     click: swing animation, then stop the meter
##   StrengthGame.cs:58-76     afterSwingAnimation: hammer sound, end timer
##   StrengthGame.cs:79-329    update: meter bounce, result tiers and tokens
##   StrengthGame.cs:342-364   draw: the vertical bar
##
## One tick is one vanilla update call: the meter moves by changeSpeed per
## tick (not per second), exactly like the C# code. Timers that vanilla drives
## from GameTime (the swing, the end delay) use the millisecond delta.
##
## The reward rule is vanilla's: power >= 99 or power < 2 earns a festival
## star token; every other result only shows the tier dialogue. The
## StringsFromCSFiles keys 11661..11701 are kept as integer tiers because the
## localisation dump is not staged; the view renders its own English text.
##
## Leaf module: imports ../rng and ./core only.

import ../rng
import ./core

const
  StrengthMax* = 100.0          ## StrengthGame.cs:318
  StrengthWin* = 99.0          ## :85, :113
  StrengthSwingMs* = 640       ## animateOnce(168, 80f, 8) = 8 * 80 ms
  StrengthEndWinMs* = 2000     ## :71
  StrengthEndLoseMs* = 1000    ## :74
  StrengthBarW* = 20           ## :26 width
  StrengthBarH* = 136         ## :26 height

type
  StrengthGame* = object
    ## Field names follow StrengthGame.cs.
    power*: float64
    changeSpeed*: float64
    endTimer*: int
    transparency*: float64
    victorySound*: bool
    clicked*: bool
    showedResult*: bool
    hammerDone*: bool
    orangeBar*: bool
    swingTimer*: int
    finished*: bool
    rng*: CompatRandom
    message*: string

proc initStrength*(rng: CompatRandom): StrengthGame =
  ## StrengthGame constructor (:25-32): changeSpeed = 3 + Next(2).
  result.rng = rng
  result.power = 0.0
  result.changeSpeed = 3.0 + float64(result.rng.nextInt(2))
  result.transparency = 1.0

proc strengthTier*(power: int): int =
  ## The StringsFromCSFiles key selected by the `switch ((int)power)` at
  ## StrengthGame.cs:122-303. 0 means no tier row (the outer if/else covers
  ## power >= 99 and power < 2).
  case power
  of 97, 98: 11661
  of 93 .. 96: 11662
  of 91, 92: 11663
  of 88, 90: 11664
  of 87, 89: 11665
  of 84 .. 86: 11666
  of 82, 83: 11667
  of 80, 81: 11668
  of 77 .. 79: 11669
  of 73 .. 76: 11670
  of 69 .. 72: 11671
  of 64 .. 68: 11672
  of 60 .. 63: 11673
  of 56 .. 59: 11674
  of 54, 55: 11675
  of 52, 53: 11676
  of 50, 51: 11677
  of 48, 49: 11678
  of 46, 47: 11679
  of 44, 45: 11680
  of 42, 43: 11681
  of 40, 41: 11682
  of 38, 39: 11683
  of 36, 37: 11684
  of 34, 35: 11685
  of 32, 33: 11686
  of 30, 31: 11687
  of 28, 29: 11688
  of 26, 27: 11689
  of 24, 25: 11690
  of 22, 23: 11691
  of 20, 21: 11692
  of 18, 19: 11693
  of 16, 17: 11694
  of 14, 15: 11695
  of 12, 13: 11696
  of 10, 11: 11697
  of 8, 9: 11698
  of 6, 7: 11699
  of 4, 5: 11700
  of 2, 3: 11701
  else: 0

proc strengthTierLabel*(tier: int): string =
  ## Short English stand-in for the localised StrengthGame.cs.11xxx strings.
  case tier
  of 11661: "UNBELIEVABLE!"
  of 11662: "INCREDIBLE!"
  of 11663: "AMAZING!"
  of 11664, 11665: "HUGE!"
  of 11666, 11667, 11668: "GREAT!"
  of 11669 .. 11672: "STRONG!"
  of 11673 .. 11678: "GOOD!"
  of 11679 .. 11686: "NOT BAD!"
  of 11687 .. 11694: "WEAK..."
  of 11695 .. 11701: "SO WEAK..."
  else: ""

proc strengthResultText*(power: int): string =
  ## The result dialogue (:113-312). The token rule is stated in the text
  ## so the player sees when festivalScore moved.
  if power >= int(StrengthWin):
    "PERFECT! You earn a star token!"
  elif power >= 2:
    "Power " & $power & ": " & strengthTierLabel(strengthTier(power))
  else:
    "Barely moved... but you still earn a star token!"

proc tickStrength*(g: var StrengthGame; input: MinigameInput; dtMs: int;
                   ev: var MinigameEvents) =
  ## One update of StrengthGame.update (:79-329) plus the click handler
  ## (:35-56) and afterSwingAnimation (:58-76).
  if g.finished:
    return
  ## A confirm that appears in the same tick as the result only starts the
  ## dialogue (vanilla checks !dialogueTyping), so it must not dismiss it.
  let resultWasShown = g.showedResult
  if not g.clicked and input.confirm:
    g.clicked = true
    g.swingTimer = StrengthSwingMs
  ## The meter moves from the moment the menu opens, before the click.
  if g.changeSpeed != 0.0:
    g.power += g.changeSpeed
    if g.power > StrengthMax:
      g.power = StrengthMax
      g.changeSpeed = -g.changeSpeed
    elif g.power < 0.0:
      g.power = 0.0
      g.changeSpeed = -g.changeSpeed
  if g.clicked and not g.hammerDone:
    g.swingTimer -= dtMs
    if g.swingTimer <= 0:
      g.hammerDone = true
      g.changeSpeed = 0.0
      g.endTimer =
        if g.power >= StrengthWin: StrengthEndWinMs else: StrengthEndLoseMs
      ev.play "hammer"
  if g.changeSpeed == 0.0 and g.hammerDone:
    g.endTimer -= dtMs
    if g.power >= StrengthWin:
      if g.endTimer < 1500 and not g.victorySound:
        g.victorySound = true
        g.orangeBar = true
        ev.play "getNewSpecialItem"
    else:
      ## Vanilla fades the bar per update call (:106).
      g.transparency = max(0.0, g.transparency - 0.02)
    if g.endTimer <= 0 and not g.showedResult:
      g.showedResult = true
      let wholePower = int(g.power)
      g.message = strengthResultText(wholePower)
      if wholePower >= int(StrengthWin) or wholePower < 2:
        ev.tokensDelta += 1
        ev.play "purchase"
      else:
        ev.play "dwop"
  if resultWasShown and input.confirm:
    g.finished = true
    ev.finished = true
