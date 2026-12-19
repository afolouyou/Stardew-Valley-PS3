## The minigame registry and the per-frame dispatcher.
##
## This is the port's equivalent of StardewValley.Minigames/IMinigame.cs: one
## state object owns the active game, input goes in, events (sounds, coin and
## token deltas, finish) come out. The rule code lives in sim/minigames/*.nim;
## render/minigame_view.nim and ui/minigame_ui.nim only present it.
##
## The wallet (clubCoins, star tokens) lives in the session because the port's
## Farmer model has no clubCoins field yet; persisting it through the save is
## a later lane's job, and the debug entry seeds it so the games are playable.
##
## Leaf module: imports ../rng and the game modules, never render or platform.

import std/options
import ./rng
import ./model
import ./minigames/[core, slots, calicojack, darts, target, minecart, prairieking,
                   wheelspin, strength, fishinggame]
export core

type
  MinigameSession* = object
    open*: bool
    kind*: MinigameKind
    ## Casino wallet and fair tokens. Not saved yet (see the module note).
    clubCoins*: int
    tokens*: int
    ## Menu cursor for the button-driven games.
    cursor*: int
    rng*: CompatRandom
    dailyLuck*: float64
    luckLevel*: int
    slots*: SlotsGame
    calico*: CalicoJackGame
    darts*: DartsGame
    target*: TargetGame
    minecart*: MineCartGame
    prairie*: PrairieKingGame
    wheel*: WheelSpinGame
    strength*: StrengthGame
    fairFishing*: FairFishingGame
    ## Best coin total seen across Prairie King runs. Vanilla's `score` field
    ## is never incremented in 1.6.15, so coins are the arcade high score.
    prairieHighScore*: int
    message*: string
    ## Internal Calico Jack counters, mirroring Club's statics.
    calicoTimesPlayed*: int
    calicoDaysPlayed*: int
    calicoUniqueId*: int32

proc startMinigame*(kind: MinigameKind; seed: CompatRandom; clubCoins = 0;
                    dailyLuck = 0.0; luckLevel = 0;
                    timesPlayed = 1; daysPlayed = 1;
                    uniqueId = 1'i32; wager = 100;
                    specialEventVariable2 = false;
                    highStakes = false): MinigameSession =
  ## Opens one game with a fresh state, like assigning Game1.currentMinigame.
  result.open = true
  result.kind = kind
  result.clubCoins = clubCoins
  result.rng = seed
  result.dailyLuck = dailyLuck
  result.luckLevel = luckLevel
  result.calicoTimesPlayed = timesPlayed
  result.calicoDaysPlayed = daysPlayed
  result.calicoUniqueId = uniqueId
  case kind
  of mgkSlots:
    result.slots = initSlots(result.rng, dailyLuck, luckLevel)
  of mgkCalicoJack:
    result.calico = initCalicoJack(timesPlayed, daysPlayed, uniqueId,
                                   highStakes = highStakes,
                                   dailyLuck = dailyLuck,
                                   luckLevel = luckLevel)
  of mgkDarts:
    result.darts = initDarts(result.rng)
  of mgkTargetGame:
    result.target = initTargetGame(result.rng)
  of mgkMineCart:
    result.minecart = initMineCart(result.rng)
  of mgkPrairieKing:
    result.prairie = initPrairieKing(result.rng)
  of mgkWheelSpin:
    result.wheel = initWheelSpin(result.rng, wager, luckLevel,
                                 specialEventVariable2)
  of mgkStrength:
    result.strength = initStrength(result.rng)
  of mgkFairFishing:
    result.fairFishing = initFairFishing(result.rng)

proc availableActions*(s: MinigameSession): seq[MinigameAction] =
  ## The rows the current screen offers, in draw order.
  case s.kind
  of mgkSlots:
    if s.slots.spinning:
      @[]
    else:
      @[maSpin10, maSpin100, maDone]
  of mgkCalicoJack:
    if playButtonsActive(s.calico):
      @[maHit, maStand]
    elif s.calico.showingResults:
      var rows: seq[MinigameAction] = @[]
      if s.calico.playerWon:
        rows.add maDoubleOrNothing
      if s.clubCoins >= s.calico.currentBet:
        rows.add maPlayAgain
      rows.add maQuit
      rows
    else:
      @[]
  of mgkDarts, mgkTargetGame, mgkMineCart, mgkPrairieKing, mgkWheelSpin,
     mgkStrength, mgkFairFishing:
    @[]

proc moveCursor*(count, cursor: int; delta: int): int =
  ## Wrap-free menu cursor: stay inside the rows.
  if count <= 0:
    return 0
  min(count - 1, max(0, cursor + delta))

proc performAction*(s: var MinigameSession; action: MinigameAction;
                    ev: var MinigameEvents) =
  case s.kind
  of mgkSlots:
    case action
    of maSpin10:
      discard spin(s.slots, 10, s.clubCoins, s.rng, s.dailyLuck,
                   s.luckLevel, ev)
    of maSpin100:
      discard spin(s.slots, 100, s.clubCoins, s.rng, s.dailyLuck,
                   s.luckLevel, ev)
    of maDone:
      discard pressDone(s.slots, ev)
    else:
      discard
  of mgkCalicoJack:
    case action
    of maHit: hit(s.calico, ev)
    of maStand: stand(s.calico, ev)
    of maDoubleOrNothing:
      doubleOrNothing(s.calico, ev)
      s.calicoTimesPlayed = s.calico.timesPlayed
    of maPlayAgain:
      playAgain(s.calico, s.clubCoins, ev)
      s.calicoTimesPlayed = s.calico.timesPlayed
    of maQuit: quit(s.calico, ev)
    else: discard
  of mgkDarts, mgkTargetGame, mgkMineCart, mgkPrairieKing, mgkWheelSpin,
     mgkStrength, mgkFairFishing:
    discard

proc tickMinigame*(s: var MinigameSession; input: MinigameInput;
                   dtMs: int): MinigameEvents =
  ## One fixed-step update. Applies the wallet deltas to the session and
  ## returns the same events so the host only has to drain the sounds.
  if not s.open:
    return
  case s.kind
  of mgkSlots:
    tickSlots(s.slots, dtMs, result)
    let rows = availableActions(s)
    if input.up or input.left:
      s.cursor = moveCursor(rows.len, s.cursor, -1)
    elif input.down or input.right:
      s.cursor = moveCursor(rows.len, s.cursor, 1)
    if input.cancel:
      discard pressDone(s.slots, result)
    elif input.confirm and s.cursor < rows.len:
      performAction(s, rows[s.cursor], result)
  of mgkCalicoJack:
    tickCalicoJack(s.calico, dtMs, result)
    let rows = availableActions(s)
    if input.up or input.left:
      s.cursor = moveCursor(rows.len, s.cursor, -1)
    elif input.down or input.right:
      s.cursor = moveCursor(rows.len, s.cursor, 1)
    if input.confirm and s.cursor < rows.len:
      performAction(s, rows[s.cursor], result)
    if s.calico.quitRequested:
      result.finished = true
  of mgkDarts:
    tickDarts(s.darts, dtMs, input, result)
  of mgkTargetGame:
    tickTarget(s.target, dtMs, input, result)
  of mgkMineCart:
    tickMineCart(s.minecart, dtMs, input, result)
  of mgkPrairieKing:
    tickPrairieKing(s.prairie, dtMs, input, result)
    s.prairieHighScore = max(s.prairieHighScore, s.prairie.coins)
    s.prairie.highScore = s.prairieHighScore
  of mgkWheelSpin:
    tickWheelSpin(s.wheel, dtMs, result)
  of mgkStrength:
    tickStrength(s.strength, input, dtMs, result)
  of mgkFairFishing:
    tickFairFishing(s.fairFishing, input, dtMs, result)

  s.clubCoins = max(0, s.clubCoins + result.coinsDelta)
  s.tokens += result.tokensDelta
  if result.message.len > 0:
    s.message = result.message
  if result.finished:
    s.open = false

# --- save bridge -----------------------------------------------------------
# The minigame layer never owns the save itself: host/session copies these
# values in and out of FarmerState (clubCoins, jotpkProgress) at the points
# vanilla does (SaveGame on death/wave change, AbigailGame.cs:1714-1748).

proc toPkProgress*(j: JotpkProgressState): PkProgress =
  result.bulletDamage = j.bulletDamage
  result.fireSpeedLevel = j.fireSpeedLevel
  result.ammoLevel = j.ammoLevel
  result.spreadPistol = j.spreadPistol
  result.runSpeedLevel = j.runSpeedLevel
  result.lives = j.lives
  result.coins = j.coins
  result.score = j.score
  result.died = j.died
  result.whichRound = j.whichRound
  result.whichWave = j.whichWave
  result.heldItem = j.heldItem
  result.world = j.world
  result.waveTimer = j.waveTimer
  for i in 0 ..< min(7, j.monsterChances.len):
    result.monsterChances[i] =
      PkVec2(x: j.monsterChances[i].x, y: j.monsterChances[i].y)

proc toJotpkProgress*(p: PkProgress): JotpkProgressState =
  result.bulletDamage = p.bulletDamage
  result.fireSpeedLevel = p.fireSpeedLevel
  result.ammoLevel = p.ammoLevel
  result.spreadPistol = p.spreadPistol
  result.runSpeedLevel = p.runSpeedLevel
  result.lives = p.lives
  result.coins = p.coins
  result.score = p.score
  result.died = p.died
  result.whichRound = p.whichRound
  result.whichWave = p.whichWave
  result.heldItem = p.heldItem
  result.world = p.world
  result.waveTimer = p.waveTimer
  for c in p.monsterChances:
    result.monsterChances.add (x: c.x, y: c.y)

proc seedFromSave*(s: var MinigameSession; clubCoins: int;
                   jotpk: Option[JotpkProgressState]) =
  ## Restore the persisted wallets/progress before a game starts. The casino
  ## wallet is Farmer.clubCoins; Prairie King resumes from <JOTPKProgress>
  ## exactly like the AbigailGame constructor's LoadGame (AbigailGame.cs:1754).
  s.clubCoins = clubCoins
  if s.kind == mgkPrairieKing and jotpk.isSome:
    s.prairie.savedProgress = toPkProgress(jotpk.get)
    s.prairie.hasSavedProgress = true
    s.prairie.restartRun()
    s.prairieHighScore = max(s.prairieHighScore, jotpk.get.coins)
    s.prairie.highScore = s.prairieHighScore

proc captureClubCoins*(s: MinigameSession): int =
  ## Current Qi-coin wallet to write back to Farmer.clubCoins.
  s.clubCoins

proc captureJotpk*(s: MinigameSession): Option[JotpkProgressState] =
  ## The progress vanilla would have in jotpkProgress right now. After the
  ## final death the port mirrors AbigailGame.cs:2343 (NetRef cleared), so this
  ## is None and the save writes xsi:nil.
  if s.kind == mgkPrairieKing and s.prairie.hasSavedProgress:
    return some(toJotpkProgress(s.prairie.savedProgress))
  none(JotpkProgressState)
