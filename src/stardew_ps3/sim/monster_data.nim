## Pure parsing and mutation of one Data/Monsters row.
##
## Reference decompilation (read-only): SV/StardewValley.Monsters/Monster.cs.
## The row is a slash-delimited string; parseMonsterInfo (:424-464) is the only
## reader, so both the runtime content loader and the host tests share this
## parser instead of duplicating index constants.

import std/[strutils]
import ./rng

type
  MonsterDrop* = object
    itemId*: string
    chance*: float64

  MonsterData* = object
    ## Typed view of the Data/Monsters fields used by the mine MVP.
    ## Field indexes are the ones in Monster.cs:48-70.
    health*: int                 ## index 0
    damageToFarmer*: int         ## index 1
    isGlider*: bool              ## index 4
    drops*: seq[MonsterDrop]      ## index 6
    resilience*: int             ## index 7
    jitteriness*: float64        ## index 8
    moveTowardPlayerThreshold*: int ## index 9
    speed*: int                  ## index 10
    missChance*: float64         ## index 11
    isMineMonster*: bool         ## index 12
    experience*: int             ## index 13, defaults to 1 on failure
    displayName*: string         ## index 14

proc field(parts: seq[string], index: int): string =
  if index >= 0 and index < parts.len: parts[index] else: ""

proc parseIntOr(value: string, fallback: int): int =
  try:
    parseInt(value.strip)
  except ValueError:
    fallback

proc parseFloatOr(value: string, fallback: float64): float64 =
  try:
    parseFloat(value.strip)
  except ValueError:
    fallback

proc parseMonsterData*(raw: string): MonsterData =
  ## Monster.parseMonsterInfo (Monster.cs:424-464). A short or malformed row
  ## keeps the same fallbacks as vanilla: missing numeric fields read 0 and a
  ## missing/unparsable XP field becomes 1 (:455-462).
  let parts = raw.split('/')
  result.health = parseIntOr(field(parts, 0), 0)
  result.damageToFarmer = parseIntOr(field(parts, 1), 0)
  result.isGlider = field(parts, 4).strip.toLowerAscii == "true"
  # Drops are space-separated pairs (itemId chance); an odd trailing token is
  # ignored rather than reading past the end.
  let dropTokens = field(parts, 6).splitWhitespace()
  var i = 0
  while i + 1 < dropTokens.len:
    result.drops.add MonsterDrop(itemId: dropTokens[i],
                                 chance: parseFloatOr(dropTokens[i + 1], 0.0))
    i += 2
  result.resilience = parseIntOr(field(parts, 7), 0)
  result.jitteriness = parseFloatOr(field(parts, 8), 0.0)
  result.moveTowardPlayerThreshold = parseIntOr(field(parts, 9), 0)
  result.speed = parseIntOr(field(parts, 10), 0)
  result.missChance = parseFloatOr(field(parts, 11), 0.0)
  result.isMineMonster = field(parts, 12).strip.toLowerAscii == "true"
  result.experience = parseIntOr(field(parts, 13), 1)
  result.displayName = field(parts, 14)

proc lerp(a, b: int, t: float64): int =
  ## Utility.Lerp for integers: C# casts the float result to int (truncation).
  int(float64(a) + (float64(b) - float64(a)) * t)

proc buffForAdditionalDifficulty*(data: var MonsterData, difficulty: int) =
  ## Monster.BuffForAdditionalDifficulty (Monster.cs:401-418). Resilience is
  ## incremented by its own value per difficulty point; health and damage get
  ## the interpolated floors so a high-difficulty floor never stays trivial.
  if difficulty <= 0:
    return
  if data.damageToFarmer != 0:
    data.damageToFarmer =
      int(float64(data.damageToFarmer) * (1.0 + float64(difficulty) * 0.25))
    let floor = 20 + (difficulty - 1) * 20
    if data.damageToFarmer < floor:
      data.damageToFarmer = lerp(data.damageToFarmer, floor, 0.5)
  data.health =
    int(float64(data.health) * (1.0 + float64(difficulty) * 0.5))
  let healthFloor = 500 + (difficulty - 1) * 300
  if data.health < healthFloor:
    data.health = lerp(data.health, healthFloor, 0.5)
  data.resilience += difficulty * data.resilience

proc applyMineBottomBonus*(data: var MonsterData, rng: var CompatRandom,
                           timesReachedMineBottom: int) =
  ## The post-bottom mine buff (Monster.cs:445-460). Only mine monsters are
  ## affected and only once the player has reached the bottom at least once.
  ## Draw order is resilience/missChance first, then health, then damage.
  if timesReachedMineBottom < 1 or not data.isMineMonster:
    return
  data.resilience += data.resilience div 2
  data.missChance *= 2.0
  data.health += int(rng.nextInt(0, int32(max(0, data.health))))
  data.damageToFarmer +=
    int(rng.nextInt(0, int32(max(0, data.damageToFarmer div 2))))
