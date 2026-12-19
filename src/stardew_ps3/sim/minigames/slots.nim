## Casino slot machine, ported from StardewValley.Minigames/Slots.cs.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   StardewValley.Minigames/Slots.cs:14-18    slotTurnRate / icons / bet
##   StardewValley.Minigames/Slots.cs:82-166   payout table in setSlotResults
##   StardewValley.Minigames/Slots.cs:169-241  reel animation in tick
##   StardewValley.Minigames/Slots.cs:243-271  spin buttons and bet deduction
##   StardewValley.Minigames/Slots.cs:339-353  icon -> object id table
##
## The C# reels are `float`; this port keeps float64 and the same operation
## order, so the only difference is last-bit rounding.
##
## Leaf module: imports only ../rng and ./core.

import std/math
import ../rng
import ./core

const
  SlotTurnRate* = 0.008        ## Slots.cs:14
  SlotIconCount* = 8          ## Slots.cs:16
  SlotDefaultBet* = 10        ## Slots.cs:18

type
  SlotsGame* = object
    reels*: array[3, float64]
    results*: array[3, float64]
    spinning*: bool
    showResult*: bool
    payoutModifier*: float64
    currentBet*: int
    spinsCount*: int
    slotsFinished*: int
    endTimer*: int

  SlotsAction* = enum
    saNone, saSpin10, saSpin100, saDone

proc setAll(reels: var array[3, float64]; number: int) =
  for i in 0 .. 2:
    reels[i] = float64(number)

proc drawResults*(g: var SlotsGame; target: var array[3, float64];
                  rng: var CompatRandom; dailyLuck: float64;
                  luckLevel: int) =
  ## Slots.setSlotResults (Slots.cs:82-166). The luck factor is
  ## 1 + DailyLuck*2 + LuckLevel*0.08 (:84).
  let roll = rng.nextDouble()
  let luck = 1.0 + dailyLuck * 2.0 + float64(luckLevel) * 0.08
  template triple(n: int; payout: float64) =
    setAll(target, n)
    g.payoutModifier = payout
    return
  if roll < 0.001 * luck: triple(5, 2500.0)
  if roll < 0.0016 * luck: triple(6, 1000.0)
  if roll < 0.0025 * luck: triple(7, 500.0)
  if roll < 0.005 * luck: triple(4, 200.0)
  if roll < 0.007 * luck: triple(3, 120.0)
  if roll < 0.01 * luck: triple(2, 80.0)
  if roll < 0.02 * luck: triple(1, 30.0)
  if roll < 0.12 * luck:
    ## One rare icon, the other two are the "7" jackpot icon (:117-123).
    let odd = int(rng.nextInt(3'i32))
    for i in 0 .. 2:
      target[i] = float64(if i == odd: int(rng.nextInt(7'i32)) else: 7)
    g.payoutModifier = 3.0
    return
  if roll < 0.2 * luck: triple(0, 5.0)
  if roll < 0.4 * luck:
    ## One "7", two ordinary icons (:135-141).
    let seven = int(rng.nextInt(3'i32))
    for i in 0 .. 2:
      target[i] = float64(if i == seven: 7 else: int(rng.nextInt(7'i32)))
    g.payoutModifier = 2.0
    return
  g.payoutModifier = 0.0
  ## No win: three distinct icons out of the first six (:144-164).
  var seen: array[8, int]
  for i in 0 .. 2:
    var pick = int(rng.nextInt(6'i32))
    while seen[pick] > 1:
      pick = int(rng.nextInt(6'i32))
    target[i] = float64(pick)
    inc seen[pick]

proc initSlots*(rng: var CompatRandom; dailyLuck = 0.0; luckLevel = 0;
                bet = SlotDefaultBet): SlotsGame =
  ## Slots(int toBet = -1, ...) constructor (:42-70): the initial reel values
  ## are drawn once for the idle display.
  result.currentBet = bet
  drawResults(result, result.reels, rng, dailyLuck, luckLevel)

proc tickSlots*(g: var SlotsGame; dtMs: int; ev: var MinigameEvents) =
  ## Slots.tick (:169-241), reel animation and payout. The spin buttons'
  ## hover scales are presentation and live in the view.
  if g.spinning and g.endTimer <= 0:
    for i in g.slotsFinished ..< 3:
      let before = g.reels[i]
      g.reels[i] += float64(dtMs) * SlotTurnRate * (1.0 - float64(i) * 0.05)
      g.reels[i] = g.reels[i] - trunc(g.reels[i] / 8.0) * 8.0
      if i == 2:
        let period = 0.25 + float64(g.slotsFinished) * 0.5
        let oldPhase = before - trunc(before / period) * period
        let newPhase = g.reels[i] - trunc(g.reels[i] / period) * period
        if oldPhase > newPhase:
          ev.play("shiny4")
        if before > g.reels[i]:
          inc g.spinsCount
      if g.spinsCount > 0 and i == g.slotsFinished and
         abs(g.reels[i] - g.results[i]) <= float64(dtMs) * SlotTurnRate:
        g.reels[i] = g.results[i]
        inc g.slotsFinished
        dec g.spinsCount
        ev.play("Cowboy_gunshot")
    if g.slotsFinished >= 3:
      g.endTimer = if g.payoutModifier == 0.0: 600 else: 1000
  if g.endTimer > 0:
    g.endTimer -= dtMs
    if g.endTimer <= 0:
      g.spinning = false
      g.spinsCount = 0
      g.slotsFinished = 0
      if g.payoutModifier > 0.0:
        g.showResult = true
        ## newArtifact below 5, money at 5..9, reward at 10+ (:203-206).
        if g.payoutModifier >= 10.0:
          ev.play("reward")
        elif g.payoutModifier >= 5.0:
          ev.play("money")
        else:
          ev.play("newArtifact")
      else:
        ev.play("breathout")
      ## (int)((float)currentBet * payoutModifier) keeps the C# float32 cast.
      ev.coinsDelta += int(float32(g.currentBet) * float32(g.payoutModifier))
      if g.payoutModifier == 2500.0:
        ev.message = "Jackpot!"
        ev.play("jackpot")

proc spin*(g: var SlotsGame; bet, coins: int; rng: var CompatRandom;
           dailyLuck = 0.0; luckLevel = 0; ev: var MinigameEvents): bool =
  ## Slots.receiveLeftClick's two spin branches (:243-267): a spin is only
  ## accepted while idle, with enough coins for that bet.
  if g.spinning or coins < bet:
    return false
  g.currentBet = bet
  drawResults(g, g.results, rng, dailyLuck, luckLevel)
  g.spinning = true
  g.slotsFinished = 0
  g.spinsCount = 0
  g.showResult = false
  ev.coinsDelta -= bet
  ev.play("bigSelect")
  true

proc pressDone*(g: SlotsGame; ev: var MinigameEvents): bool =
  ## The done button closes the game while the reels are idle (:268-273).
  if g.spinning:
    return false
  ev.play("bigDeSelect")
  ev.finished = true
  true

proc forceQuitSlots*(g: SlotsGame; ev: var MinigameEvents) =
  ## forceQuit refunds the stake of a spin still in flight (:485-492).
  if g.spinning:
    ev.coinsDelta += g.currentBet
  ev.finished = true

proc iconIndex*(index: int): int =
  ## Slots.getIconIndex (:339-353): icon -> springobjects item id.
  case index
  of 0: 24
  of 1: 186
  of 2: 138
  of 3: 392
  of 4: 254
  of 5: 434
  of 6: 72
  of 7: 638
  else: 24
