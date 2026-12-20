## Minimal zlib (RFC 1950) / DEFLATE (RFC 1951) decoder, pure Nim.
##
## Stardew Valley 1.6 can write a save as a zlib stream: SaveGame.cs:627-633
## peeks the first byte and wraps the file in Ionic.Zlib's ZlibStream when it
## is 0x78. The port reads the same files with this decoder, which only needs
## strings and the language itself - no C zlib, no std/regex, nothing that
## would drag a new dependency into the PS3 cross build.
##
## Compression is opt-in. Two writers are offered: `deflateZlib` emits RFC
## 1951 *stored* blocks (no Huffman coding, no compressor state, no C
## dependency) inside a valid RFC 1950 wrapper, and `deflateFixed` adds LZ77
## matching with the fixed Huffman code (RFC 1951 §3.2.6) for real
## compression on repetitive XML. `deflateZlibBest` keeps whichever output is
## smaller. Saving defaults to plain XML because SaveGame.Load reads both
## forms and that keeps the byte-for-byte XML round-trip contract; callers
## that want a compressed file ask for it explicitly
## (save_xml.toXml(compress = true)).

type
  BitReader = object
    data: string
    pos: int
    bitBuf: uint32
    bitCount: int

  Huffman = object
    counts: array[16, int]
    symbols: seq[int]

const
  MaxBits = 15
  ## RFC 1951 §3.2.5 length/distance bases.
  LengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
                35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
  LengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
                 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
  DistanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
                  257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
                  8193, 12289, 16385, 24577]
  DistanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
                   7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
  CodeLengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2,
                     14, 1, 15]

proc zlibError(message: string) {.noreturn.} =
  raise newException(ValueError, "zlib: " & message)

proc readBit(r: var BitReader): int =
  if r.bitCount == 0:
    if r.pos >= r.data.len:
      zlibError("unexpected end of stream")
    r.bitBuf = uint32(uint8(r.data[r.pos]))
    inc r.pos
    r.bitCount = 8
  result = int(r.bitBuf and 1'u32)
  r.bitBuf = r.bitBuf shr 1
  dec r.bitCount

proc readBits(r: var BitReader, count: int): int =
  ## LSB-first for plain data fields (RFC 1951 §3.1.1).
  for i in 0 ..< count:
    result = result or (r.readBit() shl i)

proc readByte(r: var BitReader): int =
  if r.pos >= r.data.len:
    zlibError("unexpected end of stored block")
  result = int(uint8(r.data[r.pos]))
  inc r.pos

proc buildHuffman(lengths: openArray[int]): Huffman =
  ## Canonical Huffman from code lengths (RFC 1951 §3.2.2).
  var offsets: array[MaxBits + 2, int]
  for length in lengths:
    if length < 0 or length > MaxBits:
      zlibError("invalid code length")
    if length > 0:
      inc result.counts[length]
  for length in 1 .. MaxBits:
    offsets[length + 1] = offsets[length] + result.counts[length]
  result.symbols = newSeq[int](offsets[MaxBits + 1])
  for symbol, length in lengths:
    if length > 0:
      result.symbols[offsets[length]] = symbol
      inc offsets[length]

proc decode(r: var BitReader, h: Huffman): int =
  ## Walk one canonical code bit by bit (the "puff" algorithm): codes arrive
  ## MSB-first, so shifting left rebuilds the canonical value.
  var code = 0
  var first = 0
  var index = 0
  for length in 1 .. MaxBits:
    code = code or r.readBit()
    let count = h.counts[length]
    if code - first < count:
      return h.symbols[index + (code - first)]
    index += count
    first = (first + count) shl 1
    code = code shl 1
  zlibError("invalid Huffman code")

proc fixedTrees(): tuple[literals, distances: Huffman] =
  var litLengths: array[288, int]
  for i in 0 .. 143: litLengths[i] = 8
  for i in 144 .. 255: litLengths[i] = 9
  for i in 256 .. 279: litLengths[i] = 7
  for i in 280 .. 287: litLengths[i] = 8
  var distLengths: array[32, int]
  for i in 0 .. 31: distLengths[i] = 5
  (buildHuffman(litLengths), buildHuffman(distLengths))

proc dynamicTrees(r: var BitReader):
    tuple[literals, distances: Huffman] =
  let literalCount = r.readBits(5) + 257
  let distanceCount = r.readBits(5) + 1
  let codeLengthCount = r.readBits(4) + 4
  var codeLengths: array[19, int]
  for i in 0 ..< codeLengthCount:
    codeLengths[CodeLengthOrder[i]] = r.readBits(3)
  let codeLengthTree = buildHuffman(codeLengths)
  let total = literalCount + distanceCount
  var lengths = newSeq[int](total)
  var i = 0
  while i < total:
    let symbol = r.decode(codeLengthTree)
    case symbol
    of 0 .. 15:
      lengths[i] = symbol
      inc i
    of 16:
      if i == 0:
        zlibError("repeat code with no previous length")
      let previous = lengths[i - 1]
      let repeat = 3 + r.readBits(2)
      for _ in 0 ..< repeat:
        if i < total:
          lengths[i] = previous
        inc i
    of 17:
      let repeat = 3 + r.readBits(3)
      for _ in 0 ..< repeat:
        if i < total:
          lengths[i] = 0
        inc i
    of 18:
      let repeat = 11 + r.readBits(7)
      for _ in 0 ..< repeat:
        if i < total:
          lengths[i] = 0
        inc i
    else:
      zlibError("invalid code-length symbol")
  (buildHuffman(lengths.toOpenArray(0, literalCount - 1)),
   buildHuffman(lengths.toOpenArray(literalCount, total - 1)))

proc inflateBlock(r: var BitReader, hlit, hdist: Huffman,
                  output: var string) =
  while true:
    let symbol = r.decode(hlit)
    if symbol < 256:
      output.add char(symbol)
    elif symbol == 256:
      return
    else:
      let lengthIndex = symbol - 257
      if lengthIndex >= LengthBase.len:
        zlibError("invalid length code")
      let length = LengthBase[lengthIndex] +
                   r.readBits(LengthExtra[lengthIndex])
      let distanceSymbol = r.decode(hdist)
      if distanceSymbol >= DistanceBase.len:
        zlibError("invalid distance code")
      let distance = DistanceBase[distanceSymbol] +
                     r.readBits(DistanceExtra[distanceSymbol])
      if distance > output.len:
        zlibError("distance reaches before the start of the output")
      for _ in 0 ..< length:
        output.add output[output.len - distance]

proc adler32(data: string): uint32 =
  const ModAdler = 65521'u32
  var a = 1'u32
  var b = 0'u32
  for ch in data:
    a = (a + uint32(uint8(ch))) mod ModAdler
    b = (b + a) mod ModAdler
  (b shl 16) or a

proc isZlib*(data: string): bool =
  ## Same check as SaveGame.cs:627-633: the first byte is 0x78.
  data.len >= 2 and uint8(data[0]) == 0x78'u8

proc inflateZlib*(data: string): string =
  ## Decompress one RFC 1950 stream and verify its Adler-32 trailer.
  ## Raises ValueError on malformed input.
  if data.len < 6:
    zlibError("stream too short")
  let cmf = uint8(data[0])
  let flg = uint8(data[1])
  if (cmf and 0x0f'u8) != 8'u8:
    zlibError("not a DEFLATE stream")
  if (int(cmf) * 256 + int(flg)) mod 31 != 0:
    zlibError("bad header checksum")
  if (flg and 0x20'u8) != 0:
    zlibError("preset dictionaries are not supported")
  var r = BitReader(data: data, pos: 2)
  var output = ""
  var final = false
  while not final:
    final = r.readBit() == 1
    let blockType = r.readBits(2)
    case blockType
    of 0:
      # Stored: skip to the next byte boundary, then LEN / ~LEN.
      r.bitCount = 0
      let length = r.readByte() or (r.readByte() shl 8)
      let complement = r.readByte() or (r.readByte() shl 8)
      if (length xor 0xffff) != complement:
        zlibError("stored block length mismatch")
      for _ in 0 ..< length:
        output.add char(r.readByte())
    of 1:
      let (hlit, hdist) = fixedTrees()
      inflateBlock(r, hlit, hdist, output)
    of 2:
      let (hlit, hdist) = dynamicTrees(r)
      inflateBlock(r, hlit, hdist, output)
    else:
      zlibError("invalid block type")
  if data.len >= 4:
    let expected = (uint32(uint8(data[^4])) shl 24) or
                   (uint32(uint8(data[^3])) shl 16) or
                   (uint32(uint8(data[^2])) shl 8) or
                   uint32(uint8(data[^1]))
    if adler32(output) != expected:
      zlibError("Adler-32 checksum mismatch")
  output

const
  ## Largest payload one stored DEFLATE block can carry (RFC 1951 §3.2.4:
  ## LEN is a 16-bit field).
  StoredBlockMax = 0xffff

proc deflateStored*(data: string): string =
  ## RFC 1951 stored blocks: a 5-byte header (BFINAL/BTYPE, LEN, ~LEN) then the
  ## raw bytes. Chunked at 65535 because LEN is 16-bit; empty input still emits
  ## one final empty block so the stream is well formed.
  var pos = 0
  while true:
    let chunk = min(data.len - pos, StoredBlockMax)
    let final = pos + chunk >= data.len
    result.add char(if final: 1 else: 0)
    result.add char(chunk and 0xff)
    result.add char((chunk shr 8) and 0xff)
    let complement = chunk xor 0xffff
    result.add char(complement and 0xff)
    result.add char((complement shr 8) and 0xff)
    if chunk > 0:
      result.add data[pos ..< pos + chunk]
    pos += chunk
    if final:
      break

proc zlibWrap(payload: string, data: string): string =
  ## RFC 1950 wrapper: CMF 0x78 (deflate, 32K window) and FLG 0x01 (no preset
  ## dictionary, header checksum valid: 0x7801 = 30721 = 31 * 991), then the
  ## Adler-32 of the *uncompressed* data, big-endian.
  result = "\x78\x01"
  result.add payload
  let sum = adler32(data)
  result.add char((sum shr 24) and 0xff)
  result.add char((sum shr 16) and 0xff)
  result.add char((sum shr 8) and 0xff)
  result.add char(sum and 0xff)

proc deflateZlib*(data: string): string =
  ## Compress `data` into one RFC 1950 stream the inflateZlib above reads back.
  ## Stored blocks make the output larger than the input, but they are exact,
  ## allocation-light and need no entropy coder on the PS3's big-endian PPU.
  zlibWrap(deflateStored(data), data)

# ---------------------------------------------------------------------------
# Fixed-Huffman writer (RFC 1951 §3.2.6) with greedy LZ77 matching
# ---------------------------------------------------------------------------

type
  BitWriter = object
    ## DEFLATE packs data fields LSB-first but Huffman codes MSB-first
    ## (RFC 1951 §3.1.1), so both writers below share one bit accumulator.
    data: string
    bitBuf: uint32
    bitCount: int

const
  WindowSize = 32768
  MinMatch = 3
  MaxMatch = 258
  HashBits = 15
  HashSize = 1 shl HashBits
  ## Chain depth cap: real saves are XML with long runs of repeated tags, and a
  ## deeper search only slows the opt-in writer down.
  MaxChain = 48

proc writeBits(w: var BitWriter, value, count: int) =
  ## Plain data field, least significant bit first.
  for i in 0 ..< count:
    w.bitBuf = w.bitBuf or (uint32((value shr i) and 1) shl w.bitCount)
    inc w.bitCount
    if w.bitCount == 8:
      w.data.add char(w.bitBuf)
      w.bitBuf = 0
      w.bitCount = 0

proc writeCode(w: var BitWriter, code, count: int) =
  ## Huffman code, most significant bit first.
  for i in countdown(count - 1, 0):
    w.writeBits((code shr i) and 1, 1)

proc flushBits(w: var BitWriter) =
  if w.bitCount > 0:
    w.data.add char(w.bitBuf)
    w.bitBuf = 0
    w.bitCount = 0

proc fixedLiteralCode(symbol: int): tuple[code, bits: int] =
  ## RFC 1951 §3.2.6 fixed literal/length code lengths.
  if symbol <= 143: (0x30 + symbol, 8)
  elif symbol <= 255: (0x190 + symbol - 144, 9)
  elif symbol <= 279: (symbol - 256, 7)
  else: (0xC0 + symbol - 280, 8)

proc lengthCode(length: int): tuple[symbol, extra, extraBits: int] =
  ## Length 3..258 -> code 257..285 plus its extra bits (RFC 1951 §3.2.5).
  ## 258 has two encodings; the canonical one is code 285 with no extra bits.
  if length == 258:
    return (285, 0, 0)
  for i in 0 ..< LengthBase.len - 1:
    let extra = LengthExtra[i]
    if extra == 0:
      if length == LengthBase[i]:
        return (257 + i, 0, 0)
    elif length >= LengthBase[i] and length < LengthBase[i] + (1 shl extra):
      return (257 + i, length - LengthBase[i], extra)
  (285, 0, 0)

proc distanceCode(distance: int): tuple[symbol, extra, extraBits: int] =
  for i in 0 ..< DistanceBase.len:
    let extra = DistanceExtra[i]
    if extra == 0:
      if distance == DistanceBase[i]:
        return (i, 0, 0)
    elif distance >= DistanceBase[i] and
         distance < DistanceBase[i] + (1 shl extra):
      return (i, distance - DistanceBase[i], extra)
  (0, 0, 0)

proc hashAt(data: string, pos: int): int =
  ## Rolling-free 3-byte hash; callers guarantee pos + 3 <= data.len.
  ((int(uint8(data[pos])) shl 10) xor
   (int(uint8(data[pos + 1])) shl 5) xor
   int(uint8(data[pos + 2]))) and (HashSize - 1)

proc deflateFixed*(data: string): string =
  ## One final fixed-Huffman block with greedy LZ77 (RFC 1951 §3.2.6).
  ## Round-trips through `inflateZlib`; on incompressible input the caller can
  ## prefer the stored writer (`deflateZlibBest`).
  var w = BitWriter()
  w.writeBits(1, 1)        # BFINAL
  w.writeBits(1, 2)        # BTYPE = 01 (fixed Huffman)
  var head: array[HashSize, int]
  for i in 0 ..< HashSize:
    head[i] = -1
  var prev = newSeq[int](data.len)
  for i in 0 ..< prev.len:
    prev[i] = -1
  var pos = 0
  while pos < data.len:
    var bestLength = 0
    var bestDistance = 0
    if pos + MinMatch <= data.len:
      let h = hashAt(data, pos)
      var candidate = head[h]
      var chain = 0
      let maxLength = min(MaxMatch, data.len - pos)
      while candidate >= 0 and pos - candidate <= WindowSize and
            chain < MaxChain:
        var length = 0
        while length < maxLength and
              data[candidate + length] == data[pos + length]:
          inc length
        if length > bestLength:
          bestLength = length
          bestDistance = pos - candidate
          if length == maxLength:
            break
        candidate = prev[candidate]
        inc chain
      prev[pos] = head[h]
      head[h] = pos
    if bestLength >= MinMatch:
      let (lengthSymbol, lengthExtra, lengthBits) = lengthCode(bestLength)
      let (lengthCodeValue, lengthCodeBits) =
        fixedLiteralCode(lengthSymbol)
      w.writeCode(lengthCodeValue, lengthCodeBits)
      if lengthBits > 0:
        w.writeBits(lengthExtra, lengthBits)
      let (distSymbol, distExtra, distBits) = distanceCode(bestDistance)
      w.writeCode(distSymbol, 5)  # fixed distance codes are all 5 bits
      if distBits > 0:
        w.writeBits(distExtra, distBits)
      # Every skipped position still enters the hash chain, or later matches
      # could never reference it.
      for offset in 1 ..< bestLength:
        let at = pos + offset
        if at + MinMatch <= data.len:
          let h = hashAt(data, at)
          prev[at] = head[h]
          head[h] = at
      pos += bestLength
    else:
      let (code, bits) = fixedLiteralCode(int(uint8(data[pos])))
      w.writeCode(code, bits)
      inc pos
  let (endCode, endBits) = fixedLiteralCode(256)
  w.writeCode(endCode, endBits)
  w.flushBits()
  zlibWrap(w.data, data)

proc deflateZlibBest*(data: string): string =
  ## Pick the smaller of the stored and fixed-Huffman streams. Both are valid
  ## zlib and decode through `inflateZlib`; the choice only affects size.
  let stored = deflateZlib(data)
  let fixed = deflateFixed(data)
  if fixed.len < stored.len: fixed else: stored
