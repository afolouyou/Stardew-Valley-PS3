## Deterministic random numbers matching Stardew Valley on .NET 6+.
##
## Stardew uses seeded System.Random instances for world generation. On .NET 6+
## the seeded constructor still uses the legacy subtractive generator, while
## Utility.CreateRandomSeed hashes its inputs with xxHash32. Both are reproduced
## here without relying on host endianness, which matters for the big-endian PS3.

import std/[algorithm, math]

type
  CompatRandom* = object
    inext: int
    inextp: int
    seedArray: array[56, int32]

const
  Int32Max = 2147483647'i32
  Int32MaxF = 2147483647.0
  XxPrime1 = 2654435761'u32
  XxPrime2 = 2246822519'u32
  XxPrime3 = 3266489917'u32
  XxPrime4 = 668265263'u32
  XxPrime5 = 374761393'u32

proc absSeed(seed: int32): int32 =
  if seed == int32.low:
    Int32Max
  elif seed < 0:
    -seed
  else:
    seed

proc wrap32(v: int64): int32 =
  ## Reproduce C#'s unchecked int truncation: keep the low 32 bits, reinterpret
  ## as signed. int32(...) alone raises RangeDefect above Int32Max, so mask via
  ## uint32 first and bit-cast.
  cast[int32](uint32(v and 0xFFFFFFFF))

proc initCompatRandom*(seed: int32): CompatRandom =
  ## Port of System.Random's Net5CompatSeedImpl/CompatPrng initialization.
  ## The .NET reference relies on unchecked int wrapping; Nim traps on overflow
  ## and range violations with checks ON (host tools/tests). Intermediate
  ## arithmetic runs in int64 (never wide enough to overflow here) and every
  ## store goes through wrap32, which reproduces the exact C# truncation. This
  ## keeps identical output for ALL seeds, including the extreme negatives that
  ## folding real uniqueIDForThisGame/latestID values produces
  ## (SaveGame.cs:110/:167).
  result.seedArray.fill(0)
  let subtraction = int64(absSeed(seed))
  var mj = int64(161803398) - subtraction
  result.seedArray[55] = wrap32(mj)
  var mk = int64(1)
  var ii = 0
  for _ in 1 ..< 55:
    ii += 21
    if ii >= 55:
      ii -= 55
    result.seedArray[ii] = wrap32(mk)
    mk = mj - mk
    if mk < 0:
      mk += int64(Int32Max)
    mj = int64(result.seedArray[ii])
  for _ in 1 ..< 5:
    for i in 1 ..< 56:
      var n = i + 30
      if n >= 55:
        n -= 55
      let diff = int64(result.seedArray[i]) - int64(result.seedArray[1 + n])
      result.seedArray[i] = wrap32(diff)
      if result.seedArray[i] < 0:
        result.seedArray[i] += Int32Max
  result.inext = 0
  result.inextp = 21

proc internalSample(rng: var CompatRandom): int32 =
  var locINext = rng.inext
  inc locINext
  if locINext >= 56:
    locINext = 1
  var locINextp = rng.inextp
  inc locINextp
  if locINextp >= 56:
    locINextp = 1
  var retVal = rng.seedArray[locINext] - rng.seedArray[locINextp]
  if retVal == Int32Max:
    dec retVal
  if retVal < 0:
    retVal += Int32Max
  rng.seedArray[locINext] = retVal
  rng.inext = locINext
  rng.inextp = locINextp
  retVal

proc sample(rng: var CompatRandom): float64 =
  float64(rng.internalSample()) * (1.0 / Int32MaxF)

proc nextInt*(rng: var CompatRandom): int32 =
  rng.internalSample()

proc nextInt*(rng: var CompatRandom, maxValue: int32): int32 =
  ## Matches Random.Next(maxValue) on the compatibility implementation.
  doAssert maxValue >= 0
  if maxValue == 0:
    return 0
  int32(rng.sample() * float64(maxValue))

proc nextInt*(rng: var CompatRandom, minValue, maxValue: int32): int32 =
  doAssert maxValue >= minValue
  if minValue == maxValue:
    return minValue
  int32(rng.sample() * float64(int64(maxValue) - int64(minValue))) + minValue

proc nextDouble*(rng: var CompatRandom): float64 =
  rng.sample()

proc nextBool*(rng: var CompatRandom, chance = 0.5): bool =
  rng.nextDouble() < chance

proc choose*[T](rng: var CompatRandom, values: openArray[T]): T =
  doAssert values.len > 0
  values[rng.nextInt(int32(values.len))]

proc shuffle*[T](rng: var CompatRandom, values: var openArray[T]) =
  for i in countdown(values.high, 1):
    let j = rng.nextInt(int32(i + 1))
    swap values[i], values[j]

proc rotl32(value: uint32, count: int): uint32 =
  (value shl uint32(count)) or (value shr uint32(32 - count))

proc readU32Le(data: openArray[byte], offset: int): uint32 =
  uint32(data[offset]) or
    (uint32(data[offset + 1]) shl 8) or
    (uint32(data[offset + 2]) shl 16) or
    (uint32(data[offset + 3]) shl 24)

proc writeU32Le(value: uint32, output: var openArray[byte], offset: int) =
  output[offset] = byte(value and 0xFF)
  output[offset + 1] = byte((value shr 8) and 0xFF)
  output[offset + 2] = byte((value shr 16) and 0xFF)
  output[offset + 3] = byte((value shr 24) and 0xFF)

proc xxHash32*(data: openArray[byte], seed = 0'u32): uint32 =
  ## xxHash32 with the same defaults as System.Data.HashFunction.xxHash.
  var offset = 0
  let length = data.len
  if length >= 16:
    var v1 = seed + XxPrime1 + XxPrime2
    var v2 = seed + XxPrime2
    var v3 = seed
    var v4 = seed - XxPrime1
    while offset <= length - 16:
      v1 = rotl32(v1 + readU32Le(data, offset) * XxPrime2, 13) * XxPrime1
      offset += 4
      v2 = rotl32(v2 + readU32Le(data, offset) * XxPrime2, 13) * XxPrime1
      offset += 4
      v3 = rotl32(v3 + readU32Le(data, offset) * XxPrime2, 13) * XxPrime1
      offset += 4
      v4 = rotl32(v4 + readU32Le(data, offset) * XxPrime2, 13) * XxPrime1
      offset += 4
    result = rotl32(v1, 1) + rotl32(v2, 7) + rotl32(v3, 12) + rotl32(v4, 18)
  else:
    result = seed + XxPrime5
  result += uint32(length)
  while offset <= length - 4:
    result = rotl32(result + readU32Le(data, offset) * XxPrime3, 17) * XxPrime4
    offset += 4
  while offset < length:
    result = rotl32(result + uint32(data[offset]) * XxPrime5, 11) * XxPrime1
    inc offset
  result = result xor (result shr 15)
  result *= XxPrime2
  result = result xor (result shr 13)
  result *= XxPrime3
  result = result xor (result shr 16)

proc deterministicHash*(data: openArray[byte]): int32 =
  ## BitConverter.ToInt32(xxHash32(data).ComputeHash(), 0).
  cast[int32](xxHash32(data))

proc deterministicHash*(value: string): int32 =
  if value.len == 0:
    return deterministicHash(newSeq[byte]())
  deterministicHash(value.toOpenArrayByte(0, value.high))

proc deterministicHash*(values: openArray[int32]): int32 =
  var bytes = newSeq[byte](values.len * 4)
  for i, value in values:
    writeU32Le(cast[uint32](value), bytes, i * 4)
  deterministicHash(bytes)

proc csharpRemainder(x, y: float64): float64 =
  ## C# `%` on doubles: remainder with the sign of the dividend.
  x - trunc(x / y) * y

proc createRandomSeed*(seedA: float64, seedB = 0.0, seedC = 0.0,
                       seedD = 0.0, seedE = 0.0,
                       legacy = false): int32 =
  ## Utility.CreateRandomSeed. Values are truncated toward zero in C#; using
  ## int64 before the int32 conversion preserves that for ordinary game seeds.
  let a = int32(csharpRemainder(seedA, Int32MaxF))
  let b = int32(csharpRemainder(seedB, Int32MaxF))
  let c = int32(csharpRemainder(seedC, Int32MaxF))
  let d = int32(csharpRemainder(seedD, Int32MaxF))
  let e = int32(csharpRemainder(seedE, Int32MaxF))
  if legacy:
    let sum = csharpRemainder(seedA, Int32MaxF) +
              csharpRemainder(seedB, Int32MaxF) +
              csharpRemainder(seedC, Int32MaxF) +
              csharpRemainder(seedD, Int32MaxF) +
              csharpRemainder(seedE, Int32MaxF)
    return int32(csharpRemainder(sum, Int32MaxF))
  deterministicHash([a, b, c, d, e])

proc createRandom*(seedA: float64, seedB = 0.0, seedC = 0.0,
                   seedD = 0.0, seedE = 0.0): CompatRandom =
  initCompatRandom(createRandomSeed(seedA, seedB, seedC, seedD, seedE))

proc createDaySaveRandom*(daysPlayed: uint32, uniqueIdForThisGame: uint64,
                          seedA = 0.0, seedB = 0.0,
                          seedC = 0.0): CompatRandom =
  ## Utility.CreateDaySaveRandom. uniqueIDForThisGame / 2 is integer division
  ## before it is widened to double.
  createRandom(float64(daysPlayed), float64(uniqueIdForThisGame div 2),
               seedA, seedB, seedC)

proc createDailyRandom*(uniqueIdForThisGame: uint64, daysPlayed: uint32,
                        stepsTaken: int64, dayOfMonth: int): CompatRandom =
  ## Game1._newDayAfterFade's daily Game1.random stream (Game1.cs:7854-7868):
  ##   seed = CreateRandomSeed(uniqueIDForThisGame / 100,
  ##                           stats.DaysPlayed * 10 + 1,
  ##                           stats.StepsTaken)
  ##   random = CreateRandom(seed)
  ##   dayOfMonth times random.Next()
  ## The burn makes every later consumer see the same stream position vanilla
  ## does on that morning (dayOfMonth is the NEW day of month).
  result = createRandom(float64(uniqueIdForThisGame div 100'u64),
                        float64(daysPlayed) * 10.0 + 1.0,
                        float64(stepsTaken))
  for _ in 0 ..< dayOfMonth:
    discard result.nextInt()
