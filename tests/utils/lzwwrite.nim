## Test-only writers for fixtures of the TIFF codecs: LZW (TIFF 6.0, with the
## early change) and PackBits.

import std/tables

proc lzwPack*(codes: openArray[int]): seq[byte] =
  ## Packs LZW codes most significant bit first, the width of each following
  ## the rule a decoder keeps (9 bits, one more as its table reaches
  ## 511, 1023, 2047), so any code sequence can be written, bad ones too.
  var
    acc = 0'u64
    nbits = 0
    width = 9
    next = 258
    firstAfterClear = true
  for code in codes:
    acc = (acc shl width) or uint64(code)
    nbits += width
    while nbits >= 8:
      nbits -= 8
      result.add byte((acc shr nbits) and 0xFF)
    if code == 256:
      width = 9
      next = 258
      firstAfterClear = true
    elif code != 257:
      if not firstAfterClear and next < 4096:
        inc next
        if next >= (1 shl width) - 1 and width < 12:
          inc width
      firstAfterClear = false
  if nbits > 0:
    result.add byte((acc shl (8 - nbits)) and 0xFF)

proc lzwCodes*(data: openArray[byte], clearAt = 4094, endCode = true): seq[int] =
  ## The codes of `data`: a ClearCode first, a ClearCode when the table
  ## holds `clearAt` entries (0: never, the table then stays full), and an
  ## EndOfInformation unless `endCode` is false.
  var
    table = initTable[int, int]()
    next = 258
    cur = -1
  result.add 256
  for b in data:
    if cur < 0:
      cur = int(b)
    else:
      let key = cur * 256 + int(b)
      if key in table:
        cur = table[key]
      else:
        result.add cur
        if next < 4096:
          table[key] = next
          inc next
        if clearAt > 0 and next >= clearAt:
          result.add 256
          table.clear()
          next = 258
        cur = int(b)
  if cur >= 0:
    result.add cur
  if endCode:
    result.add 257

proc lzwEncode*(data: openArray[byte], clearAt = 4094): seq[byte] =
  ## `data` as a TIFF 6.0 LZW stream.
  lzwPack(lzwCodes(data, clearAt))

proc addLiterals(output: var seq[byte], data: openArray[byte], a, b: int) =
  var p = a
  while p < b:
    let n = min(128, b - p)
    output.add byte(n - 1)
    for k in 0 ..< n:
      output.add data[p + k]
    p += n

proc packBitsEncode*(data: openArray[byte]): seq[byte] =
  ## `data` as PackBits: runs of three or more equal bytes repeat, the rest
  ## is copied in literals of at most 128 bytes.
  var i = 0
  var litStart = 0
  while i < data.len:
    var run = 1
    while i + run < data.len and data[i + run] == data[i] and run < 128:
      inc run
    if run >= 3:
      result.addLiterals(data, litStart, i)
      result.add byte(256 - (run - 1))
      result.add data[i]
      i += run
      litStart = i
    else:
      i += run
  result.addLiterals(data, litStart, data.len)
