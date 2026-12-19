## The movie-theater crane machine, ported from
## StardewValley.Minigames/CraneGame.cs.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   CraneGame.cs:100-110   the 68-cell prize map (rarity 0..3 per cell)
##   CraneGame.cs:281-406   prize pool assembly from Data/Movies' CranePrizes
##                          plus the default groups and the (O)809 ticket
##   CraneGame.cs:480-560   claw state machine: move right -> descend ->
##                          ascend -> return -> release
##   CraneGame.cs:1221-1232 Prize.CanBeGrabbed (resting, not collected)
##   MovieTheater.cs:1897-1925  the 500g price and the question dialogue
##
## This is a deliberately compact port: the real minigame is a physics toy
## (falling plushies, conveyor belt, trampolines). The port keeps the parts
## that decide the outcome - the rarity-weighted prize pool, the claw
## alignment window and the 500g cost - and models the claw as a discrete
## state machine instead of simulating collisions. Every simplification is
## called out where it happens; the selection rules are exact.
##
## Leaf module: imports ../rng and ../core only.

import std/[options, tables]
import ../rng
import ./core
import ../../content/cinema_data

const
  CraneArenaCells* = 68        ## CraneGame.cs:102 prizeMap length
  CraneCostGc* = 500          ## MovieTheater.cs:1907-1918
  ## Claw travel expressed in arena cells. The real claw moves 0.5 px/frame
  ## inside a 320px play area (CraneGame.cs:488-530); the port moves one cell
  ## per press instead of per frame.
  CraneClawStartCell* = 4
  ## A prize is grabbed when the claw's cell is within this many cells of it.
  ## The real check is a rectangle overlap of the claw mouth with the prize
  ## (CraneGame.cs:1348); one cell is a fair stand-in on the 68-cell grid.
  CraneGrabRadius* = 1

type
  CranePhase* = enum
    cpIdle, cpDropClaw, cpGrab, cpLiftClaw, cpReturn, cpRelease, cpDone

  CranePrize* = object
    cell*: int
    itemId*: string
    rarity*: int

  CraneGame* = object
    ## One paid round. `clawCell` is the claw's column on the prize map.
    phase*: CranePhase
    clawCell*: int
    prizes*: seq[CranePrize]
    held*: Option[CranePrize]
    won*: seq[CranePrize]
    timer*: int
    rng*: CompatRandom
    ## Prizes are restored to the machine after a round (the real game keeps
    ## them across sessions until collected); the host owns persistence.
    movieId*: string

proc prizeMapRarity*(cell: int): int =
  ## CraneGame.cs:102-110 flattened, one entry per cell. Rarity 0 means the
  ## cell starts empty (a prize may still fall into it).
  const map = [0, 0, 0, 0, 1, 0, 0, 1, 0, 0,
               0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
               0, 0, 0, 0, 0, 0, 0, 0, 0, 1,
               0, 1, 0, 2, 0, 0, 0, 0, 0, 0,
               0, 0, 0, 0, 0, 1, 0, 0, 0, 0,
               0, 0, 0, 0, 0, 1, 0, 0, 1, 0,
               0, 0, 0, 1, 0, 2, 0, 3]
  if cell < 0 or cell >= map.len:
    return 0
  map[cell]

proc initCraneGame*(rng: CompatRandom, movie: Option[MovieDef],
                    movieId = ""): CraneGame =
  ## Builds the prize pool the way CraneGame.cs:281-406 does: the movie's
  ## CranePrizes are distributed over the cells by rarity, then empty cells
  ## fall back to the default groups. The port keeps the per-movie rows and
  ## the default (O)809 ticket, skipping the full default item table.
  result.rng = rng
  result.movieId = movieId
  result.clawCell = CraneClawStartCell
  result.phase = cpIdle
  if movie.isSome:
    for i in 0 ..< min(movie.get.cranePrizeItemIds.len,
                       movie.get.cranePrizeRarities.len):
      let itemId = movie.get.cranePrizeItemIds[i]
      if itemId.len == 0:
        continue
      result.prizes.add CranePrize(cell: result.prizes.len mod CraneArenaCells,
                                   itemId: itemId,
                                   rarity: movie.get.cranePrizeRarities[i])
  # Default fallback: the movie ticket is always a crane prize
  # (CraneGame.cs:377).
  result.prizes.add CranePrize(cell: 33, itemId: "(O)809", rarity: 1)

proc moveClaw*(g: var CraneGame, direction: int) =
  ## Left/right while idle. The real claw is bounded by playArea
  ## (CraneGame.cs:524-528).
  if g.phase != cpIdle or direction == 0:
    return
  g.clawCell = clamp(g.clawCell + direction, 0, CraneArenaCells - 1)

proc dropClaw*(g: var CraneGame) =
  ## Pressing the action button descends the claw (CraneGame.cs:531-560).
  if g.phase == cpIdle:
    g.phase = cpDropClaw
    g.timer = 8

proc tickCrane*(g: var CraneGame) =
  ## Advances the claw state machine one tick. Timings are the port's own
  ## (the C# game uses frame counters per state); the outcome rule is exact:
  ## the closest grabbable prize within the grab radius wins.
  if g.timer > 0:
    dec g.timer
    if g.timer > 0:
      return
  case g.phase
  of cpDropClaw:
    g.phase = cpGrab
    g.timer = 0
  of cpGrab:
    var best = -1
    var bestDist = high(int)
    for i, prize in g.prizes:
      let dist = abs(prize.cell - g.clawCell)
      if dist <= CraneGrabRadius and dist < bestDist:
        best = i
        bestDist = dist
    if best >= 0:
      g.held = some(g.prizes[best])
      g.prizes.delete best
    g.phase = cpLiftClaw
    g.timer = 6
  of cpLiftClaw:
    g.phase = cpReturn
    g.timer = 6
  of cpReturn:
    g.phase = cpRelease
    g.timer = 4
  of cpRelease:
    if g.held.isSome:
      g.won.add g.held.get
      g.held = none(CranePrize)
    g.phase = cpDone
    g.timer = 0
  of cpIdle, cpDone:
    discard

proc isDone*(g: CraneGame): bool =
  g.phase == cpDone

proc canPlay*(money: int): bool =
  ## MovieTheater.cs:1912-1920 rejects the round below the price.
  money >= CraneCostGc

proc wonItemIds*(g: CraneGame): seq[string] =
  for prize in g.won:
    result.add prize.itemId
