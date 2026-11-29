## The codecs a TIFF picture's blocks come in, in plain Nim: LZW (TIFF 6.0:
## codes written most significant bit first, 9 to 12 bits wide, the "early
## change" of the width one code before the table fills, ClearCode 256 and
## EndOfInformation 257), PackBits, and the undo of horizontal predictor 2 on
## 8-bit samples.
##
## The input is a hostile file's bytes. Each decoder writes into a buffer the
## caller sized to the exact decoded size and never past it; what goes wrong
## is told by a `CodecOutcome`, never by an exception. The count of bytes
## written is always given, so a caller can keep what a damaged block
## decoded to before it stopped.
##
## The old form of LZW (before TIFF 6: codes written least significant bit
## first, no ClearCode first) is told from the first two bytes, as libtiff
## does, and refused with its own outcome.

{.push raises: [].}

type CodecOutcome* = enum
  coOk        ## the output buffer was filled exactly
  coTooLong   ## the data decodes to more than the buffer holds
  coTooShort  ## the data ended before the buffer was full
  coMalformed ## a code, a count or a header the format does not allow
  coOldLzw    ## LZW written the way TIFF before 6.0 did: not read

const
  LzwClear = 256
  LzwEnd = 257
  LzwFirst = 258
  LzwTableSize = 4096
  MaxPredictorSamples = 16

proc lzwDecode*(src: openArray[byte], dst: var openArray[byte],
    written: var int): CodecOutcome =
  ## Decodes TIFF 6.0 LZW `src` into `dst`. `written` is the count of bytes
  ## put in `dst`, whatever the outcome. The stream must start with a
  ## ClearCode; it ends at EndOfInformation, or with the end of `src` once
  ## `dst` is full. Bytes after EndOfInformation are ignored. A data code
  ## once `dst` is full gives `coTooLong`, with `dst` filled to its end by the
  ## part of the last string that fits (`written == dst.len`: a caller may
  ## accept such a padded last block); a stream that ends with `dst` not
  ## full gives `coTooShort`; a code beyond the table, or a first code that
  ## is not ClearCode, gives `coMalformed`.
  written = 0
  if src.len >= 2 and src[0] == 0 and (src[1] and 1) != 0:
    return coOldLzw
  # Each table entry is told by where its string already sits (in `dst`, or for
  # the 256 one-byte strings in `bytes`): the entry the decoder makes is the
  # previous string and the first byte of the current one, which follow each
  # other in the output, so a string is one forward copy.
  var
    place: array[LzwTableSize, ptr UncheckedArray[byte]]
    length: array[LzwTableSize, uint16]
    first: array[LzwTableSize, uint8]
    bytes: array[256 + 8, uint8] # +8: the 8-byte word read of a literal near 255 stays inside
  let out0 = if dst.len > 0: cast[ptr UncheckedArray[byte]](addr dst[0]) else: nil
  for i in 0 .. 255:
    bytes[i] = uint8(i)
    first[i] = uint8(i)
    length[i] = 1
    place[i] = cast[ptr UncheckedArray[byte]](addr bytes[i])
  var
    pos = 0
    oldPos = 0
    ip = 0
    acc = 0'u64
    nbits = 0
    width = 9
    next = LzwFirst
    old = -1
    started = false
  while true:
    if nbits < width:
      if ip + 4 <= src.len:
        # four bytes at once; `nbits < 12` here, so the 64 bits hold them all
        acc = (acc shl 32) or (uint64(src[ip]) shl 24) or (uint64(src[ip + 1]) shl 16) or
          (uint64(src[ip + 2]) shl 8) or uint64(src[ip + 3])
        ip += 4
        nbits += 32
      else:
        while nbits < width and ip < src.len:
          acc = (acc shl 8) or uint64(src[ip])
          inc ip
          nbits += 8
        if nbits < width:
          break
    nbits -= width
    var code = int((acc shr nbits) and ((1'u64 shl width) - 1))
    if not started and code != LzwClear:
      return coMalformed
    started = true
    if code == LzwClear:
      width = 9
      next = LzwFirst
      old = -1
    elif code == LzwEnd:
      break
    else:
      var added = false
      if code >= next:
        # Only the string being built can be named before it is in the table.
        if code != next or old < 0 or next >= LzwTableSize:
          written = pos
          return coMalformed
        place[next] = cast[ptr UncheckedArray[byte]](addr out0[oldPos])
        first[next] = first[old]
        length[next] = length[old] + 1
        inc next
        added = true
      let n = int(length[code])
      let room = dst.len - pos
      let from0 = place[code]
      if n > room:
        # The part of the string that fits; the string starts before `pos`, so a
        # forward byte copy is right also when it names itself.
        for k in 0 ..< room:
          out0[pos + k] = from0[k]
        written = dst.len
        return coTooLong
      # Now `pos + n <= dst.len`, and a string in the table ends before `pos`;
      # only the one just made (`added`) ends one byte past it.
      if added:
        copyMem(addr out0[pos], from0, n - 1)
        out0[pos + n - 1] = from0[0]
      elif n <= 8 and room >= 8 and cpuEndian == littleEndian:
        # Eight bytes in, the low `n` of them replaced: the bytes after the string
        # keep the value they had.
        var w, o: uint64
        copyMem(addr w, from0, 8)
        copyMem(addr o, addr out0[pos], 8)
        let m = (not 0'u64) shr (64 - 8 * n)
        o = (w and m) or (o and not m)
        copyMem(addr out0[pos], addr o, 8)
      else:
        copyMem(addr out0[pos], from0, n)
      if old >= 0 and not added and next < LzwTableSize:
        place[next] = cast[ptr UncheckedArray[byte]](addr out0[oldPos])
        first[next] = first[old]
        length[next] = length[old] + 1
        inc next
        added = true
      oldPos = pos
      pos += n
      if added and next >= (1 shl width) - 1 and width < 12:
        inc width
      old = code
  written = pos
  result = if pos == dst.len: coOk else: coTooShort

proc packBitsDecode*(src: openArray[byte], dst: var openArray[byte],
    written: var int): CodecOutcome =
  ## Decodes PackBits `src` into `dst`. A count n of 0..127 copies the next
  ## n + 1 bytes, -127..-1 repeats the next byte 1 - n times, -128 does
  ## nothing. A run that reads past `src` gives `coMalformed`; one that
  ## writes past `dst` gives `coTooLong`, `dst` then filled to its end by the
  ## part of the run that fits (`written == dst.len`); `src` ending with `dst` not full
  ## gives `coTooShort`. `written` is the count of bytes put in `dst`.
  written = 0
  var
    ip = 0
    pos = 0
  result = coOk
  while ip < src.len:
    let n = int(cast[int8](src[ip]))
    inc ip
    if n >= 0:
      let count = n + 1
      if count > src.len - ip:
        result = coMalformed
        break
      # `pos <= dst.len` always, so `fit` is in 0 .. count, and `ip + count <= src.len`.
      let fit = min(count, dst.len - pos)
      if fit > 0:
        copyMem(addr dst[pos], addr src[ip], fit)
      ip += count
      pos += fit
      if fit < count:
        result = coTooLong
        break
    elif n != -128:
      let count = 1 - n
      if ip >= src.len:
        result = coMalformed
        break
      let v = src[ip]
      inc ip
      let fit = min(count, dst.len - pos)
      if fit > 0:
        # `fit` bytes from `dst[pos]` are inside `dst`; a plain loop on the
        # pointer is a memset to the C compiler, with no check per byte.
        let d = cast[ptr UncheckedArray[byte]](addr dst[pos])
        for k in 0 ..< fit:
          d[k] = v
      pos += fit
      if fit < count:
        result = coTooLong
        break
  written = pos
  if result == coOk and pos != dst.len:
    result = coTooShort

proc undoPredictor2*(buf: var openArray[byte], width, samples: int): CodecOutcome =
  ## Undoes horizontal differencing (TIFF predictor 2) in place on 8-bit
  ## samples, row by row: each sample, but the first pixel's, becomes the sum
  ## (modulo 256) of itself and the same channel of the pixel before.
  ## `width` is the row's pixels, `samples` 1 to 16 per pixel; `buf` holds
  ## whole rows. Anything else (`samples` outside 1 to 16 included) gives `coMalformed` and leaves `buf` alone.
  if samples < 1 or samples > MaxPredictorSamples or width < 1 or width > high(int) div samples:
    return coMalformed
  let rowBytes = width * samples
  if buf.len mod rowBytes != 0:
    return coMalformed
  if buf.len == 0:
    return coOk
  # `buf.len` is a whole number of rows of `rowBytes` bytes, so every index below
  # is inside `buf`; the raw pointer keeps a check off each element.
  let p = cast[ptr UncheckedArray[byte]](addr buf[0])
  # No overflow can happen below: `r` and `e` stay within `buf.len` (whole rows) and
  # an index is at most `e + samples`, far under `high(int)`; so the checks are off.
  {.push overflowChecks: off.}
  var r = 0
  while r < buf.len:
    let e = r + rowBytes
    case samples
    of 1:
      var acc = 0'u8
      for i in r ..< e:
        acc += p[i]
        p[i] = acc
    of 3:
      # the running sums of the channels stay in registers
      var a = p[r]
      var b = p[r + 1]
      var c = p[r + 2]
      var i = r + 3
      while i < e:
        a += p[i]
        p[i] = a
        b += p[i + 1]
        p[i + 1] = b
        c += p[i + 2]
        p[i + 2] = c
        i += 3
    of 4:
      var a = p[r]
      var b = p[r + 1]
      var c = p[r + 2]
      var d = p[r + 3]
      var i = r + 4
      while i < e:
        a += p[i]
        p[i] = a
        b += p[i + 1]
        p[i + 1] = b
        c += p[i + 2]
        p[i + 2] = c
        d += p[i + 3]
        p[i + 3] = d
        i += 4
    else:
      for i in r + samples ..< e:
        p[i] += p[i - samples]
    r = e
  {.pop.}
  result = coOk
