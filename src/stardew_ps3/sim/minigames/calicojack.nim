## Blackjack ("Calico Jack") from StardewValley.Minigames/CalicoJack.cs.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   CalicoJack.cs:22-32    bet/dealTime/playingTo/passNumber/dealerTurnDelay
##   CalicoJack.cs:88      RNG CreateRandom(timesPlayed, DaysPlayed, uniqueID)
##   CalicoJack.cs:126-200  deal schedule in tick
##   CalicoJack.cs:202-251  dealer AI and the luck draw
##   CalicoJack.cs:253-316  endGame payout branches
##   CalicoJack.cs:318-368  hit / stand
##
## Card state uses the C# encoding: -1 = face down, 0 = face up,
## 400 = flipping (the timer counts down to 0).
##
## Leaf module: imports only ../rng and ./core.

import ../rng
import ./core

const
  CardStateFlipped* = -1      ## CalicoJack.cs:22
  CardStateUp* = 0           ## CalicoJack.cs:24
  CardStateTransitioning* = 400 ## CalicoJack.cs:26
  CalicoBet* = 100           ## CalicoJack.cs:28
  CalicoDealTime* = 1000     ## CalicoJack.cs:30
  CalicoPlayingTo* = 21      ## CalicoJack.cs:32
  CalicoPassNumber* = 18     ## CalicoJack.cs:34
  CalicoDealerTurnDelay* = 1000 ## CalicoJack.cs:36

type
  CalicoCard* = object
    value*: int
    state*: int

  CalicoJackGame* = object
    playerCards*: seq[CalicoCard]
    dealerCards*: seq[CalicoCard]
    rng*: CompatRandom
    currentBet*: int
    startTimer*: int
    dealerTurnTimer*: int
    bustTimer*: int
    showingResults*: bool
    playerWon*: bool
    highStakes*: bool
    endTitle*: string
    endMessage*: string
    timesPlayed*: int
    daysPlayed*: int
    uniqueId*: int32
    quitRequested*: bool
    dailyLuck*: float64
    luckLevel*: int

proc initCalicoJack*(timesPlayed, daysPlayed: int; uniqueId: int32;
                     toBet = -1; highStakes = false;
                     dailyLuck = 0.0; luckLevel = 0): CalicoJackGame =
  ## Constructor (CalicoJack.cs:38-80). The caller has already incremented
  ## Club.timesPlayedCalicoJack, exactly like C# does before seeding.
  result.timesPlayed = timesPlayed
  result.daysPlayed = daysPlayed
  result.uniqueId = uniqueId
  result.highStakes = highStakes
  result.dailyLuck = dailyLuck
  result.luckLevel = luckLevel
  result.startTimer = CalicoDealTime
  result.currentBet =
    if toBet == -1: (if highStakes: 1000 else: CalicoBet)
    else: toBet
  result.rng = createRandom(float64(timesPlayed), float64(daysPlayed),
                           float64(uniqueId))

proc playerTotal*(g: CalicoJackGame): int =
  for card in g.playerCards:
    result += card.value

proc dealerTotal*(g: CalicoJackGame): int =
  for card in g.dealerCards:
    result += card.value

proc playButtonsActive*(g: CalicoJackGame): bool =
  ## CalicoJack.cs:105-112.
  g.startTimer <= 0 and g.dealerTurnTimer < 0 and not g.showingResults

proc endGame*(g: var CalicoJackGame; ev: var MinigameEvents) =
  ## CalicoJack.cs:253-316. The bet is *not* taken up front; it is added on a
  ## win and subtracted on a loss, clamped at zero.
  g.showingResults = true
  let mine = g.playerTotal
  if mine == CalicoPlayingTo:
    ev.play("reward")
    g.playerWon = true
    g.endTitle = "You won!"
    g.endMessage = "Blackjack!"
    ev.coinsDelta += g.currentBet
    return
  if mine > CalicoPlayingTo:
    ev.play("fishEscape")
    g.endTitle = "You lost"
    g.endMessage = "You went bust."
    ev.coinsDelta -= g.currentBet
    return
  let theirs = g.dealerTotal
  if theirs > CalicoPlayingTo:
    ev.play("reward")
    g.playerWon = true
    g.endTitle = "You won!"
    g.endMessage = "The dealer went bust."
    ev.coinsDelta += g.currentBet
    return
  if mine == theirs:
    g.endTitle = "It's a tie"
    g.endMessage = "Your bet is returned."
    return
  if mine > theirs:
    ev.play("reward")
    g.endTitle = "You won!"
    g.endMessage = "You beat the dealer."
    ev.coinsDelta += g.currentBet
    g.playerWon = true
    return
  ev.play("fishEscape")
  g.endTitle = "You lost"
  g.endMessage = "The dealer had a better hand."
  ev.coinsDelta -= g.currentBet

proc tickCalicoJack*(g: var CalicoJackGame; dtMs: int;
                     ev: var MinigameEvents) =
  ## CalicoJack.tick (CalicoJack.cs:126-251). Button hover scales are
  ## presentation and live in the view.
  for i in 0 ..< g.playerCards.len:
    if g.playerCards[i].state > 0:
      g.playerCards[i].state -= dtMs
      if g.playerCards[i].state <= 0:
        g.playerCards[i].state = 0
  for i in 0 ..< g.dealerCards.len:
    if g.dealerCards[i].state > 0:
      g.dealerCards[i].state -= dtMs
      if g.dealerCards[i].state <= 0:
        g.dealerCards[i].state = 0

  if g.startTimer > 0:
    let before = g.startTimer
    g.startTimer -= dtMs
    if csMod(before, 250) < csMod(g.startTimer, 250):
      case before div 250:
      of 4: g.dealerCards.add CalicoCard(value: int(g.rng.nextInt(1'i32, 12'i32)),
                                         state: CardStateFlipped)
      of 3: g.dealerCards.add CalicoCard(value: int(g.rng.nextInt(1'i32, 10'i32)),
                                         state: CardStateTransitioning)
      of 2: g.playerCards.add CalicoCard(value: int(g.rng.nextInt(1'i32, 12'i32)),
                                         state: CardStateTransitioning)
      of 1: g.playerCards.add CalicoCard(value: int(g.rng.nextInt(1'i32, 10'i32)),
                                         state: CardStateTransitioning)
      else: discard
      ev.play("shwip")
  elif g.bustTimer > 0:
    g.bustTimer -= dtMs
    if g.bustTimer <= 0:
      endGame(g, ev)
  elif g.dealerTurnTimer > 0 and not g.showingResults:
    g.dealerTurnTimer -= dtMs
    if g.dealerTurnTimer <= 0:
      var dealerSum = g.dealerTotal
      let playerSum = g.playerTotal
      if g.dealerCards.len > 0 and g.dealerCards[0].state == CardStateFlipped:
        g.dealerCards[0].state = CardStateTransitioning
        ev.play("shwip")
      elif dealerSum < CalicoPassNumber or
           (dealerSum < playerSum and playerSum <= CalicoPlayingTo):
        var drawn = int(g.rng.nextInt(1'i32, 10'i32))
        let needed = CalicoPlayingTo - dealerSum
        if playerSum == 20 and g.rng.nextBool():
          drawn = needed + int(g.rng.nextInt(1'i32, 4'i32))
        elif playerSum == 19 and g.rng.nextDouble() < 0.25:
          drawn = needed + int(g.rng.nextInt(1'i32, 4'i32))
        elif playerSum == 18 and g.rng.nextDouble() < 0.1:
          drawn = needed + int(g.rng.nextInt(1'i32, 4'i32))
        ## The dealer can "cheat" a bat card under luck (CalicoJack.cs:233).
        let luckChance = max(0.0005, 0.001 + g.dailyLuck / 20.0 +
                                     float64(g.luckLevel) * 0.002)
        if g.rng.nextDouble() < luckChance:
          drawn = 999
          g.currentBet *= 3
        g.dealerCards.add CalicoCard(value: drawn, state: CardStateTransitioning)
        dealerSum += drawn
        ev.play(if drawn == 999: "batScreech" else: "shwip")
        if dealerSum > CalicoPlayingTo:
          g.bustTimer = 2000
      else:
        g.bustTimer = 50
      g.dealerTurnTimer = CalicoDealerTurnDelay

proc hit*(g: var CalicoJackGame; ev: var MinigameEvents) =
  ## CalicoJack.receiveLeftClick hit branch (:318-351).
  if not playButtonsActive(g) or g.bustTimer > 0:
    return
  var drawn = int(g.rng.nextInt(1'i32, 10'i32))
  let needed = CalicoPlayingTo - g.playerTotal
  if needed > 1 and needed < 6 and g.rng.nextDouble() < 1.0 / float64(needed):
    drawn = int(g.rng.choose([int32(needed), int32(needed - 1)]))
  g.playerCards.add CalicoCard(value: drawn, state: CardStateTransitioning)
  ev.play("shwip")
  let total = g.playerTotal
  if total == CalicoPlayingTo or total > CalicoPlayingTo:
    g.bustTimer = 1000

proc stand*(g: var CalicoJackGame; ev: var MinigameEvents) =
  ## CalicoJack.receiveLeftClick stand branch (:352-356).
  if not playButtonsActive(g) or g.bustTimer > 0:
    return
  g.dealerTurnTimer = CalicoDealerTurnDelay
  ev.play("coin")

proc restart*(g: var CalicoJackGame; bet: int) =
  ## A new CalicoJack instance (double-or-nothing / play again) increments the
  ## play counter and reseeds from it (:340-350, :88).
  let times = g.timesPlayed + 1
  let days = g.daysPlayed
  let uid = g.uniqueId
  let high = g.highStakes
  let luck = g.dailyLuck
  let level = g.luckLevel
  g = initCalicoJack(times, days, uid, bet, high, luck, level)

proc doubleOrNothing*(g: var CalicoJackGame; ev: var MinigameEvents) =
  if g.showingResults and g.playerWon:
    restart(g, g.currentBet * 2)
    ev.play("bigSelect")

proc playAgain*(g: var CalicoJackGame; coins: int;
                ev: var MinigameEvents) =
  if g.showingResults and coins >= g.currentBet:
    restart(g, -1)
    ev.play("smallSelect")

proc quit*(g: var CalicoJackGame; ev: var MinigameEvents) =
  if g.showingResults:
    g.quitRequested = true
    ev.play("bigDeSelect")
