## ZIP archives with every entry stored (method 0, no compression): a writer
## and a reader that stream, so a database snapshot of several GiB passes
## through a buffer of the caller's chunk size and nothing more.
##
## - **Format.** Local headers, the data, a central directory, and an end
##   record. Sizes, offsets or an entry count that do not fit the classic
##   fields use ZIP64 (the extra field of an entry, the ZIP64 end record and
##   its locator). Names are UTF-8 (flag bit 11 set), relative, with `/`.
##   Every local header is complete (no data descriptors): the writer goes
##   back to put in the CRC-32 once an entry's data is written.
## - **Files.** Every file access goes through `fs` (`core/filesystem`), so the
##   file-system hook sees it. The module starts no thread and has no UI; a
##   progress callback may refuse to go on (cancel).
## - **The writer** writes to a temporary name beside the target and
##   `finish` moves it into place without replacing a file. On any failure the
##   temporary is removed and nothing else is touched.
## - **The reader treats the archive as hostile**: a file from elsewhere. The
##   whole central directory is checked when it is opened, and an archive is
##   refused (`ArchiveError`, the message names the rule) for: a name that is
##   empty, absolute, has a drive letter, a `..` (or all-dots) component, a
##   backslash, NUL, a control character or a character Windows forbids, is
##   not UTF-8, ends in `/`, or is longer than `MaxNameBytes`; a duplicate name
##   (case-insensitively too); an entry marked as a link, a device, a folder,
##   compressed or encrypted; sizes or offsets outside the file; data that
##   overlaps another entry's or the directory; a local header that disagrees
##   with the central directory; more entries than the limit given; a record,
##   a comment or an extra field that runs past its end; a truncated file.
##   Not checked: Unicode normalisation (two names that differ only in it),
##   and Windows device names (`CON`, `NUL`).
## - **Extraction** never overwrites (`extract` into a path that exists is an
##   error), writes to a temporary name and moves it into place, checks the
##   CRC-32 and the size, and `extractUnder` writes only inside the folder it
##   is given: it follows no link on the way and checks the resolved path.

import std/[algorithm, os, sets, strutils, unicode]
import filesystem

type
  ArchiveError* = object of CatchableError
    ## The archive is refused: it breaks a rule of the format or of this
    ## module (the message says which), or an operation was misused.

  ArchiveCancelled* = object of CatchableError
    ## The progress callback asked to stop. Nothing is left behind.

  ArchiveProgress* = proc (done: int64): bool {.closure.}
    ## Called after each chunk with the bytes done so far (the writer: all
    ## bytes written to the archive; `extract`: bytes of that entry). Returns
    ## false to cancel.

  ArchiveEntry* = object
    name*: string     ## relative, `/` separated, UTF-8
    size*: int64      ## bytes (stored: also the size in the archive)
    crc*: uint32      ## CRC-32 of the data
    offset*: int64    ## where its local header starts in the file
    dataStart*: int64 ## where its data starts

  Archive* = ref object
    ## An opened archive: its entries, checked.
    path: string
    fileSize: int64
    cdOffset: int64
    items: seq[ArchiveEntry]

  Written = object
    name: string
    crc: uint32
    size: int64
    offset: int64

  ArchiveWriter* = ref object
    ## An archive being written. End it with `finish` or `abandon`.
    path, tmp: string
    f: File
    live: bool     ## the temporary file exists and is ours
    fileOpen: bool ## `f` is open
    pos: int64
    done: int64
    chunk: int
    zip64At: int64
    maxEntries: int
    progress: ArchiveProgress
    written: seq[Written]
    seen: HashSet[string]

const
  DefaultChunk* = 1 shl 20
    ## The chunk size used when none is given.
  MinChunk* = 4096
  MaxChunk* = 64 shl 20
  DefaultMaxEntries* = 100_000
    ## Most entries a writer adds and a reader accepts by default.
  MaxNameBytes* = 4096
    ## Longest entry name accepted.
  MaxDirBytes = 64 shl 20 ## the central directory is read whole: its cap
  Zip64Limit* = 0xFFFFFFFF'i64
    ## From this size or offset on, the fields of the classic format are
    ## full and ZIP64 is used.

  SigLocal = 0x04034b50'u32
  SigCentral = 0x02014b50'u32
  SigEnd = 0x06054b50'u32
  SigEnd64 = 0x06064b50'u32
  SigLocator64 = 0x07064b50'u32
  Full16 = 0xFFFF
  Full32 = 0xFFFFFFFF'u32
  DosDate = 0x0021 # 1980-01-01, so that an archive does not depend on the clock
  Utf8Flag = 0x0800
  DeviceNames = ["con", "prn", "aux", "nul", "com0", "com1", "com2", "com3", "com4", "com5",
    "com6", "com7", "com8", "com9", "lpt0", "lpt1", "lpt2", "lpt3", "lpt4", "lpt5", "lpt6",
    "lpt7", "lpt8", "lpt9", "com\xC2\xB9", "com\xC2\xB2", "com\xC2\xB3", "lpt\xC2\xB9",
    "lpt\xC2\xB2", "lpt\xC2\xB3", "conin$", "conout$"]
    ## names Windows keeps for devices, with any extension: refused on every
    ## platform, as an archive made here may be restored there

proc fail(msg: string) {.noinline, noreturn.} =
  raise newException(ArchiveError, msg)

# ---------------------------------------------------------------- CRC-32 --

const crcTable = block:
  var t: array[256, uint32]
  for i in 0 ..< 256:
    var c = uint32(i)
    for _ in 0 ..< 8:
      c = if (c and 1) != 0: 0xEDB88320'u32 xor (c shr 1) else: c shr 1
    t[i] = c
  t

proc crc32*(data: openArray[byte]; crc = 0'u32): uint32 =
  ## The CRC-32 (the one of ZIP and zlib) of `data`, continuing from `crc`,
  ## the result of an earlier call on the bytes before (0 for none).
  var c = not crc
  for b in data:
    c = crcTable[int((c xor uint32(b)) and 0xFF)] xor (c shr 8)
  not c

# ----------------------------------------------------------------- names --

proc nameProblem*(name: string): string =
  ## Why `name` cannot be an entry name, or "" when it can.
  if name.len == 0: return "the name is empty"
  if name.len > MaxNameBytes: return "the name is longer than " & $MaxNameBytes & " bytes"
  if validateUtf8(name) >= 0: return "the name is not valid UTF-8"
  if name[0] == '/': return "the name is absolute"
  if name.len >= 2 and name[1] == ':': return "the name has a drive letter"
  for c in name:
    if c == '\0': return "the name has a NUL"
    if c == '\\': return "the name has a backslash"
    if c < ' ' or c == '\x7f': return "the name has a control character"
    if c in {':', '*', '?', '"', '<', '>', '|'}:
      return "the name has a character Windows forbids"
  for part in name.split('/'):
    if part.len == 0: return "the name has an empty component (a '//' or a trailing '/')"
    if part.strip(chars = {'.', ' '}).len == 0:
      return "the name has a '.' or '..' component"
    if part[^1] in {'.', ' '}: return "the name has a component that ends in a dot or a space"
    var stem = part
    let dot = part.find('.')
    if dot >= 0: stem = part.substr(0, dot - 1)
    stem = stem.strip(leading = false, chars = {'.', ' '}).toLowerAscii()
    if stem in DeviceNames: return "the name has a component that is a Windows device name"
  ""

proc shown(name: string): string =
  ## `name` for an error message: at most 60 bytes (cut on a character
  ## boundary), quoted, with quotes, backslashes, control characters and
  ## (when the text is not UTF-8) high bytes escaped.
  var cut = min(name.len, 60)
  while cut > 0 and cut < name.len and (byte(name[cut]) and 0xC0) == 0x80: dec cut
  let piece = name.substr(0, cut - 1)
  let plain = validateUtf8(piece) < 0
  result = "'"
  for c in piece:
    if c in {'\\', '\''}: result.add '\\'; result.add c
    elif c < ' ' or c == '\x7f' or (c >= '\x80' and not plain): result.add "\\x" & toHex(int(c), 2)
    else: result.add c
  if cut < name.len: result.add "..."
  result.add "'"

# -------------------------------------------------------- little-endian --

proc u16(b: openArray[byte]; p: int): int =
  if p < 0 or p > b.len - 2: fail("a record runs past the end of its data")
  int(b[p]) or (int(b[p + 1]) shl 8)

proc u32(b: openArray[byte]; p: int): uint32 =
  if p < 0 or p > b.len - 4: fail("a record runs past the end of its data")
  uint32(b[p]) or (uint32(b[p + 1]) shl 8) or (uint32(b[p + 2]) shl 16) or
    (uint32(b[p + 3]) shl 24)

proc u64(b: openArray[byte]; p: int): uint64 =
  uint64(u32(b, p)) or (uint64(u32(b, p + 4)) shl 32)

proc put16(s: var seq[byte]; v: int) =
  s.add byte(v and 0xFF)
  s.add byte((v shr 8) and 0xFF)

proc put32(s: var seq[byte]; v: uint32) =
  for i in 0 ..< 4: s.add byte((v shr uint32(8 * i)) and 0xFF)

proc put64(s: var seq[byte]; v: int64) =
  for i in 0 ..< 8: s.add byte((uint64(v) shr uint64(8 * i)) and 0xFF)

proc putStr(s: var seq[byte]; t: string) =
  for c in t: s.add byte(c)

proc clampChunk(n: int): int = min(max(n, MinChunk), MaxChunk)

# ---------------------------------------------------------------- writer --

proc abandon*(w: ArchiveWriter) =
  ## Closes the archive and removes the temporary file. Does nothing when the
  ## writer is already finished or abandoned.
  if w.fileOpen:
    w.fileOpen = false
    try: w.f.close()
    except CatchableError: discard
  if w.live:
    w.live = false
    discard fs.tryRemoveFile(w.tmp)

proc usable(w: ArchiveWriter) =
  if not w.live: fail("the archive writer is finished or abandoned")

proc emit(w: ArchiveWriter; data: openArray[byte]) =
  if data.len == 0: return
  if fs.writeBuffer(w.f, w.tmp, unsafeAddr data[0], data.len) != data.len:
    raise newException(IOError, "cannot write to " & w.tmp)
  w.pos += data.len

proc tick(w: ArchiveWriter; n: int) =
  w.done += n
  if w.progress != nil and not w.progress(w.done):
    raise newException(ArchiveCancelled, "the archive was cancelled")

proc beginEntry(w: ArchiveWriter; name: string; size: int64): int64 =
  ## Checks the name, writes the local header with a CRC of 0, returns the
  ## header's offset.
  let why = nameProblem(name)
  if why.len > 0: fail("entry " & shown(name) & ": " & why)
  if w.written.len >= w.maxEntries: fail("more than " & $w.maxEntries & " entries")
  if w.seen.containsOrIncl(name.toLower()): fail("entry " & shown(name) & ": the name is used already")
  result = w.pos
  let big = size >= w.zip64At
  var h: seq[byte] = @[]
  h.put32 SigLocal
  h.put16 (if big: 45 else: 20)
  h.put16 Utf8Flag
  h.put16 0 # stored
  h.put16 0 # time
  h.put16 DosDate
  h.put32 0 # CRC, put in later
  h.put32 (if big: Full32 else: uint32(size))
  h.put32 (if big: Full32 else: uint32(size))
  h.put16 name.len
  h.put16 (if big: 20 else: 0)
  h.putStr name
  if big:
    h.put16 1
    h.put16 16
    h.put64 size
    h.put64 size
  w.emit h

proc endEntry(w: ArchiveWriter; name: string; size: int64; crc: uint32; offset: int64;
    patch: bool) =
  if patch:
    var c: seq[byte] = @[]
    c.put32 crc
    setFilePos(w.f, offset + 14)
    w.emit c
    w.pos -= 4 # not new bytes
    setFilePos(w.f, w.pos)
  w.written.add Written(name: name, crc: crc, size: size, offset: offset)

proc add*(w: ArchiveWriter; name, text: string) =
  ## Adds an entry `name` holding `text`. Raises `ArchiveError` for a bad or
  ## used name; on any failure the writer is abandoned (the temporary file is
  ## gone) and the error raised.
  w.usable()
  var ok = false
  try:
    let offset = w.beginEntry(name, text.len)
    var i = 0
    while i < text.len:
      let n = min(w.chunk, text.len - i)
      w.emit toOpenArrayByte(text, i, i + n - 1)
      w.tick n
      i += n
    let crc = if text.len == 0: 0'u32 else: crc32(toOpenArrayByte(text, 0, text.len - 1))
    w.endEntry(name, text.len, crc, offset, patch = true)
    ok = true
  finally:
    if not ok: w.abandon()

proc addFile*(w: ArchiveWriter; name, path: string) =
  ## Adds an entry `name` with the contents of the file `path`, read in
  ## chunks. Raises `ArchiveError` when the file is not a regular file or
  ## changes size while it is read; otherwise as `add`.
  w.usable()
  var ok = false
  var src: File
  var opened = false
  try:
    if not fs.isRegularFile(path): fail("'" & path & "' is not a regular file")
    let size = fs.getFileSize(path)
    if not fs.open(src, path): raise newException(IOError, "cannot open " & path)
    opened = true
    let offset = w.beginEntry(name, size)
    var buf = newSeq[byte](int(min(int64(w.chunk), max(size, 1))))
    var left = size
    var crc = 0'u32
    while left > 0:
      let want = int(min(int64(buf.len), left))
      let got = fs.readBuffer(src, path, addr buf[0], want)
      if got <= 0: fail("'" & path & "' became shorter while it was read")
      crc = crc32(buf.toOpenArray(0, got - 1), crc)
      w.emit buf.toOpenArray(0, got - 1)
      left -= got
      w.tick got
    if fs.getFileSize(path) != size: fail("'" & path & "' changed size while it was read")
    w.endEntry(name, size, crc, offset, patch = true)
    ok = true
  finally:
    if opened: src.close()
    if not ok: w.abandon()

proc create*(path, manifestName, manifestText: string; chunkSize = DefaultChunk;
    progress: ArchiveProgress = nil; maxEntries = DefaultMaxEntries;
    zip64At = Zip64Limit): ArchiveWriter =
  ## Starts an archive that `finish` will put at `path` (a file that must not
  ## exist then). Its first entry is the manifest, `manifestName` with the
  ## text `manifestText`. Writes to `path & "." & <process id> & ".tmp"`.
  ## `chunkSize` (4 KiB to 64 MiB) is the buffer a file entry is copied
  ## through. `zip64At` is the size or offset from which ZIP64 is used
  ## (a lower value makes a small archive ZIP64, for tests). Raises
  ## `ArchiveError` for a bad name or when `path` exists, `OSError` or
  ## `IOError` when the file cannot be made.
  if fs.fileExists(path): fail("the archive " & path & " exists already")
  result = ArchiveWriter(path: path, tmp: path & "." & $getCurrentProcessId() & ".tmp",
    chunk: clampChunk(chunkSize), zip64At: max(zip64At, 1), maxEntries: maxEntries,
    progress: progress)
  # created and opened in one step: a link put at the name is not followed
  if not fs.createNew(result.f, result.tmp, readWrite = true):
    fail("the temporary file " & result.tmp & " exists already")
  result.live = true
  result.fileOpen = true
  # the first entry is written below; any failure removes the temporary
  var ok = false
  try:
    result.add(manifestName, manifestText)
    ok = true
  finally:
    if not ok: result.abandon()

proc finish*(w: ArchiveWriter): bool =
  ## Writes the central directory and the end record, and moves the archive
  ## to its path without replacing a file. True when it did. False when a file
  ## is at the path now: the temporary is removed and the other file left as
  ## it is. On a failure the temporary is removed and the error raised.
  w.usable()
  var ok = false
  try:
    let cdOffset = w.pos
    var d: seq[byte] = @[]
    for e in w.written:
      let bigSize = e.size >= w.zip64At
      let bigOff = e.offset >= w.zip64At
      d.put32 SigCentral
      d.put16 ((3 shl 8) or 45)
      d.put16 (if bigSize or bigOff: 45 else: 20)
      d.put16 Utf8Flag
      d.put16 0
      d.put16 0
      d.put16 DosDate
      d.put32 e.crc
      d.put32 (if bigSize: Full32 else: uint32(e.size))
      d.put32 (if bigSize: Full32 else: uint32(e.size))
      d.put16 e.name.len
      d.put16 (if bigSize or bigOff: 4 + (if bigSize: 16 else: 0) + (if bigOff: 8 else: 0) else: 0)
      d.put16 0 # comment
      d.put16 0 # disk
      d.put16 0 # internal attributes
      d.put32 (0o100644'u32 shl 16)
      d.put32 (if bigOff: Full32 else: uint32(e.offset))
      d.putStr e.name
      if bigSize or bigOff:
        d.put16 1
        d.put16 ((if bigSize: 16 else: 0) + (if bigOff: 8 else: 0))
        if bigSize:
          d.put64 e.size
          d.put64 e.size
        if bigOff: d.put64 e.offset
    w.emit d
    let cdSize = int64(d.len)
    let count = w.written.len
    var t: seq[byte] = @[]
    let big = count >= Full16 or cdSize >= w.zip64At or cdOffset >= w.zip64At
    if big:
      let end64 = w.pos
      t.put32 SigEnd64
      t.put64 44
      t.put16 ((3 shl 8) or 45)
      t.put16 45
      t.put32 0
      t.put32 0
      t.put64 count
      t.put64 count
      t.put64 cdSize
      t.put64 cdOffset
      t.put32 SigLocator64
      t.put32 0
      t.put64 end64
      t.put32 1
    t.put32 SigEnd
    t.put16 0
    t.put16 0
    t.put16 (if big: Full16 else: count)
    t.put16 (if big: Full16 else: count)
    t.put32 (if big: Full32 else: uint32(cdSize))
    t.put32 (if big: Full32 else: uint32(cdOffset))
    t.put16 0
    w.emit t
    fs.syncChecked(w.f, w.tmp)
    w.fileOpen = false # closed by the next call, whatever it says
    fs.closeChecked(w.f, w.tmp)
    if fs.moveNoReplace(w.tmp, w.path):
      result = true
    else:
      discard fs.tryRemoveFile(w.tmp)
      result = false
    w.live = false
    ok = true
  finally:
    if not ok: w.abandon() # removes the temporary, whichever step failed

# ---------------------------------------------------------------- reader --

proc readExact(f: File; path: string; pos: int64; buf: var seq[byte]; n: int) =
  ## Reads `n` bytes at `pos` into `buf[0 ..< n]`; fewer left is a truncation.
  if n <= 0: return
  setFilePos(f, pos)
  var got = 0
  while got < n:
    let k = fs.readBuffer(f, path, addr buf[got], n - got)
    if k <= 0: fail("the file is truncated (" & path & ")")
    got += k

proc zip64Fields(extra: openArray[byte]; wantU, wantC, wantO: bool; us, cs, off: var uint64):
    bool =
  ## Walks an extra field (every block checked against its end) and reads the
  ## ZIP64 block: the sizes and the offset, in that order, for those asked
  ## (the ones whose classic field is full). Returns whether the block was found.
  var p = 0
  while p < extra.len:
    if extra.len - p < 4: fail("an extra field runs past its end")
    let id = u16(extra, p)
    let n = u16(extra, p + 2)
    if n > extra.len - p - 4: fail("an extra field runs past its end")
    if id == 1 and not result:
      result = true
      var q = p + 4
      let need = 8 * (int(wantU) + int(wantC) + int(wantO))
      if n < need: fail("the ZIP64 extra field is too short")
      if wantU:
        us = u64(extra, q)
        q += 8
      if wantC:
        cs = u64(extra, q)
        q += 8
      if wantO: off = u64(extra, q)
    p += 4 + n

proc toOffset(v: uint64; limit: int64; what: string): int64 =
  if v > uint64(limit): fail(what & " lies outside the file")
  int64(v)

proc parseEntries(a: Archive; f: File; cd: seq[byte]; count: int) =
  var pos = 0
  var names = initHashSet[string]()
  for _ in 0 ..< count:
    if cd.len - pos < 46 or u32(cd, pos) != SigCentral:
      fail("a central directory entry is missing or damaged")
    let made = u16(cd, pos + 4)
    let flags = u16(cd, pos + 8)
    let meth = u16(cd, pos + 10)
    let crc = u32(cd, pos + 16)
    var csize = uint64(u32(cd, pos + 20))
    var usize = uint64(u32(cd, pos + 24))
    let nlen = u16(cd, pos + 28)
    let elen = u16(cd, pos + 30)
    let clen = u16(cd, pos + 32)
    let diskStart = u16(cd, pos + 34)
    let eattr = u32(cd, pos + 38)
    var loff = uint64(u32(cd, pos + 42))
    if cd.len - pos - 46 < nlen + elen + clen:
      fail("a name, extra field or comment runs past the end of the central directory")
    var nm = newString(nlen)
    for i in 0 ..< nlen: nm[i] = char(cd[pos + 46 + i])
    let why = nameProblem(nm)
    if why.len > 0: fail("entry " & shown(nm) & ": " & why)
    if diskStart != 0: fail("entry " & shown(nm) & " is on another disk")
    if (flags and 0x2041) != 0: fail("entry " & shown(nm) & " is encrypted")
    if meth != 0: fail("entry " & shown(nm) & " is compressed or encrypted (method " & $meth & ")")
    let host = made shr 8
    if host == 3:
      let kind = (eattr shr 16) and 0xF000'u32
      if kind != 0 and kind != 0x8000'u32:
        fail("entry " & shown(nm) & " is a link, a device or a folder")
    elif (eattr and 0x410'u32) != 0:
      fail("entry " & shown(nm) & " is a folder or a link")
    var u0, c0, o0 = 0'u64
    let eAt = pos + 46 + nlen
    discard zip64Fields(cd.toOpenArray(eAt, eAt + elen - 1), false, false, false, u0, c0, o0)
    let wantC = u32(cd, pos + 20) == Full32
    let wantU = u32(cd, pos + 24) == Full32
    let wantO = u32(cd, pos + 42) == Full32
    if wantC or wantU or wantO:
      let eStart = pos + 46 + nlen
      if not zip64Fields(cd.toOpenArray(eStart, eStart + elen - 1), wantU, wantC, wantO,
          usize, csize, loff):
        fail("entry " & shown(nm) & " has fields that need ZIP64, and no ZIP64 extra field")
    if usize != csize: fail("entry " & shown(nm) & " is compressed or encrypted (sizes differ)")
    let size = toOffset(usize, a.cdOffset, "the data of entry " & shown(nm))
    let offset = toOffset(loff, a.cdOffset, "the header of entry " & shown(nm))
    if names.containsOrIncl(nm.toLower()):
      fail("entry " & shown(nm) & ": the name is used twice (case-insensitively too)")
    # the local header must agree
    var lh = newSeq[byte](30)
    if a.cdOffset - offset < 30: fail("the header of entry " & shown(nm) & " lies outside the file")
    readExact(f, a.path, offset, lh, 30)
    if u32(lh, 0) != SigLocal: fail("the local header of entry " & shown(nm) & " is missing")
    let lflags = u16(lh, 6)
    if u16(lh, 8) != 0: fail("the local header of entry " & shown(nm) & " says compressed")
    if (lflags and 0x2041) != 0: fail("the local header of entry " & shown(nm) & " says encrypted")
    let lnlen = u16(lh, 26)
    let lelen = u16(lh, 28)
    if lnlen != nlen: fail("the local header of entry " & shown(nm) & " disagrees on the name")
    if a.cdOffset - offset - 30 < lnlen + lelen:
      fail("the local header of entry " & shown(nm) & " runs past the central directory")
    var rest = newSeq[byte](lnlen + lelen)
    readExact(f, a.path, offset + 30, rest, rest.len)
    for i in 0 ..< nlen:
      if rest[i] != byte(nm[i]): fail("the local header of entry " & shown(nm) & " disagrees on the name")
    var lu0, lc0, lo0 = 0'u64
    discard zip64Fields(rest.toOpenArray(lnlen, rest.len - 1), false, false, false, lu0, lc0, lo0)
    if (lflags and 8) == 0:
      if u32(lh, 14) != crc: fail("the local header of entry " & shown(nm) & " disagrees on the CRC")
      var ls = uint64(u32(lh, 22))
      var lc = uint64(u32(lh, 18))
      let wc = u32(lh, 18) == Full32
      let wu = u32(lh, 22) == Full32
      if wc or wu:
        var o64 = 0'u64
        if not zip64Fields(rest.toOpenArray(lnlen, rest.len - 1), wu, wc, false, ls, lc, o64):
          fail("the local header of entry " & shown(nm) & " needs ZIP64 and has no extra field")
      if ls != uint64(size) or lc != uint64(size):
        fail("the local header of entry " & shown(nm) & " disagrees on the size")
    let dataStart = offset + 30 + lnlen + lelen
    if a.cdOffset - dataStart < size:
      fail("the data of entry " & shown(nm) & " runs past the central directory")
    a.items.add ArchiveEntry(name: nm, size: size, crc: crc, offset: offset, dataStart: dataStart)
    pos += 46 + nlen + elen + clen
  if pos != cd.len: fail("the central directory has bytes after its last entry")
  # no two entries may share bytes
  var order = newSeq[int](a.items.len)
  for i in 0 ..< order.len: order[i] = i
  order.sort(proc (x, y: int): int = cmp(a.items[x].offset, a.items[y].offset))
  for k in 1 ..< order.len:
    let prev = a.items[order[k - 1]]
    if a.items[order[k]].offset < prev.dataStart + prev.size:
      fail("entries " & shown(prev.name) & " and " & shown(a.items[order[k]].name) & " overlap")

proc open*(path: string; maxEntries = DefaultMaxEntries): Archive =
  ## Opens and checks the archive at `path`. Raises `ArchiveError` (the
  ## message names the rule) for anything the module's description lists, and
  ## `IOError` or `OSError` when the file cannot be read.
  result = Archive(path: path)
  result.fileSize = fs.getFileSize(path)
  if result.fileSize > (1'i64 shl 62): fail("the file is too large")
  if result.fileSize < 22: fail("the file is too short to be an archive")
  var f: File
  if not fs.open(f, path): raise newException(IOError, "cannot open " & path)
  defer: f.close()
  # the end record: the last 22 + comment bytes
  let tailLen = int(min(result.fileSize, 22 + 65535))
  let tailAt = result.fileSize - tailLen
  var tail = newSeq[byte](tailLen)
  readExact(f, path, tailAt, tail, tailLen)
  var eocd = -1
  var reason = "there is no end record"
  var i = tailLen - 22
  while i >= 0:
    if u32(tail, i) == SigEnd:
      let cl = u16(tail, i + 20)
      if i + 22 + cl == tailLen:
        eocd = i
        break
      elif i + 22 + cl > tailLen: reason = "the comment of the end record runs past the end of the file"
      else: reason = "there are bytes after the end record's comment"
    dec i
  if eocd < 0: fail(reason)
  let eocdAt = tailAt + eocd
  if u16(tail, eocd + 4) != 0 or u16(tail, eocd + 6) != 0: fail("the archive spans disks")
  var count = uint64(u16(tail, eocd + 10))
  var cdSize = uint64(u32(tail, eocd + 12))
  var cdOff = uint64(u32(tail, eocd + 16))
  var limit = eocdAt # the central directory must end before this
  if u16(tail, eocd + 8) == Full16 or count == uint64(Full16) or u32(tail, eocd + 12) == Full32 or
      u32(tail, eocd + 16) == Full32:
    if eocdAt < 20 + 56: fail("the ZIP64 end record is missing")
    var loc = newSeq[byte](20)
    readExact(f, path, eocdAt - 20, loc, 20)
    if u32(loc, 0) != SigLocator64: fail("the ZIP64 end record locator is missing")
    if u32(loc, 4) != 0 or u32(loc, 16) != 1: fail("the archive spans disks")
    let at = toOffset(u64(loc, 8), eocdAt - 20 - 56, "the ZIP64 end record")
    var z = newSeq[byte](56)
    readExact(f, path, at, z, 56)
    if u32(z, 0) != SigEnd64: fail("the ZIP64 end record is damaged")
    if u32(z, 16) != 0 or u32(z, 20) != 0: fail("the archive spans disks")
    if u64(z, 24) != u64(z, 32): fail("the ZIP64 end record disagrees on the entry count")
    count = u64(z, 32)
    cdSize = u64(z, 40)
    cdOff = u64(z, 48)
    limit = at
  if count > uint64(max(maxEntries, 0)): fail("the archive has more than " & $maxEntries & " entries")
  if cdSize > uint64(MaxDirBytes): fail("the central directory is larger than " & $MaxDirBytes & " bytes")
  if cdOff > uint64(limit) or cdSize > uint64(limit) - cdOff:
    fail("the central directory lies outside the file")
  if count * 46 > cdSize: fail("the central directory is too small for its entry count")
  result.cdOffset = int64(cdOff)
  var cd = newSeq[byte](int(cdSize))
  readExact(f, path, result.cdOffset, cd, cd.len)
  result.parseEntries(f, cd, int(count))

proc entries*(a: Archive): lent seq[ArchiveEntry] =
  ## The entries in archive order: the manifest first, for an archive made by
  ## `create`.
  a.items

proc find*(a: Archive; name: string): int =
  ## The index of the entry named `name` (exactly), or -1.
  for i, e in a.items:
    if e.name == name: return i
  -1

proc stream(a: Archive; e: ArchiveEntry; chunkSize: int; progress: ArchiveProgress;
    consume: proc (data: openArray[byte])) =
  ## Reads the data of `e` in chunks, hands each to `consume`, and checks
  ## the size and the CRC-32 at the end.
  var f: File
  if not fs.open(f, a.path): raise newException(IOError, "cannot open " & a.path)
  defer: f.close()
  var buf = newSeq[byte](int(min(int64(clampChunk(chunkSize)), max(e.size, 1))))
  var left = e.size
  var pos = e.dataStart
  var crc = 0'u32
  setFilePos(f, pos)
  while left > 0:
    let want = int(min(int64(buf.len), left))
    let got = fs.readBuffer(f, a.path, addr buf[0], want)
    if got <= 0: fail("entry " & shown(e.name) & " is truncated")
    crc = crc32(buf.toOpenArray(0, got - 1), crc)
    consume(buf.toOpenArray(0, got - 1))
    left -= got
    pos += got
    if progress != nil and not progress(e.size - left):
      raise newException(ArchiveCancelled, "the extraction was cancelled")
  if crc != e.crc: fail("entry " & shown(e.name) & " fails its CRC-32 check")

proc readText*(a: Archive; e: ArchiveEntry; limit: int): string =
  ## The data of `e` as a string. Raises `ArchiveError` before reading when
  ## the entry is larger than `limit` bytes, or when its CRC-32 fails.
  if e.size > int64(max(limit, 0)): fail("entry " & shown(e.name) & " is larger than " & $limit & " bytes")
  var text = newStringOfCap(int(e.size))
  a.stream(e, DefaultChunk, nil, proc (data: openArray[byte]) =
    for b in data: text.add char(b))
  text

proc extract*(a: Archive; e: ArchiveEntry; toPath: string; chunkSize = DefaultChunk;
    progress: ArchiveProgress = nil) =
  ## Writes the data of `e` to the new file `toPath`, in chunks. Never
  ## overwrites: raises `ArchiveError` when a file or link is at `toPath`. The
  ## data goes to a temporary name first, is checked (size, CRC-32) and moved
  ## into place; on any failure nothing is left at `toPath` or beside it.
  ## `toPath` is the caller's: to put an entry inside a folder by its own
  ## name, use `extractUnder`.
  var exists = false
  try:
    discard fs.getFileInfo(toPath, followSymlink = false)
    exists = true
  except OSError: discard
  if exists: fail("'" & toPath & "' exists already")
  let part = toPath & "." & $getCurrentProcessId() & ".part"
  var ok = false
  var f: File
  var opened = false
  var made = false # the part file is ours: only then is it ours to remove
  try:
    # created and opened in one step: a link put at the name is not followed
    if not fs.createNew(f, part): fail("'" & part & "' exists already")
    made = true
    opened = true
    a.stream(e, chunkSize, progress, proc (data: openArray[byte]) =
      if data.len > 0 and fs.writeBuffer(f, part, unsafeAddr data[0], data.len) != data.len:
        raise newException(IOError, "cannot write to " & part))
    fs.syncChecked(f, part)
    opened = false # closed by the next call, whatever it says
    fs.closeChecked(f, part)
    if not fs.moveNoReplace(part, toPath): fail("'" & toPath & "' exists already")
    ok = true
  finally:
    if opened: f.close()
    if made and not ok: discard fs.tryRemoveFile(part)

proc isInsideAs*(path, root: string; windows: bool): bool =
  ## `isInside` for the rules of one system, so both can be tested anywhere. On
  ## Windows both separators are the same, letters compare without regard to
  ## case (ASCII only: another letter that differs in case only counts as
  ## outside, the safe way round), and a drive root (`C:\`) or a UNC share root
  ## (`\\srv\share`) is a folder like any other. On POSIX only `/` separates
  ## and case counts. Both paths are taken as resolved and absolute: `..` is not
  ## looked at. An empty `root` holds nothing.
  if root.len == 0: return false
  if windows:
    let p = path.replace('/', '\\').toLowerAscii
    let r = root.replace('/', '\\').toLowerAscii
    result = p == r or p.startsWith(if r.endsWith('\\'): r else: r & '\\')
  else:
    result = path == root or path.startsWith(if root.endsWith('/'): root else: root & '/')

proc isInside*(path, root: string): bool =
  ## Whether `path` is `root` or lies under it (both resolved, absolute), by the
  ## rules of this system (see `isInsideAs`): extraction refuses a path for which
  ## this is false.
  isInsideAs(path, root, defined(windows))

proc newExtractFolder*(parent, name: string): string =
  ## Makes the folder `name` (one component) in the existing `parent`, for its
  ## owner alone, and returns its path. `parent` must be a folder of the
  ## user's own: one that others can write in lets them rename the new
  ## folder away. Raises `ArchiveError` when anything
  ## is at that path or the name is not a plain name. Make the folder
  ## `extractUnder` is given this way.
  let why = nameProblem(name)
  if why.len > 0 or '/' in name: fail("the folder name " & shown(name) & " is not a plain name")
  result = parent / name
  if not fs.makeOwnerFolder(result): fail("'" & result & "' exists already")

proc extractUnder*(a: Archive; e: ArchiveEntry; folder: string; chunkSize = DefaultChunk;
    progress: ArchiveProgress = nil): string =
  ## Writes `e` to its own name inside `folder`, making the folders on the
  ## way (for their owner alone), and returns the path. `folder` must be one
  ## made by `newExtractFolder` for this restore: it is refused when it is a
  ## link, belongs to another user, or its group or others can write in it
  ## (POSIX; on Windows that is not checked), so that nobody else can swap
  ## a folder inside it between the checks and the write. Follows no link
  ## inside `folder` (a link where a folder or the file should be is
  ## refused), and checks that the resolved folder is inside `folder`. Never
  ## overwrites.
  let why = nameProblem(e.name)
  if why.len > 0: fail("entry " & shown(e.name) & ": " & why)
  let bad = fs.privateFolderProblem(folder)
  if bad.len > 0: fail("the folder '" & folder & "' is not safe to extract into: " & bad)
  let root = fs.expandFilename(folder)
  var cur = folder
  let parts = e.name.split('/')
  for k in 0 ..< parts.high:
    cur = cur / parts[k]
    var info: FileInfo
    var present = true
    try: info = fs.getFileInfo(cur, followSymlink = false)
    except OSError: present = false
    if present:
      if info.kind != pcDir: fail("'" & cur & "' is a link or a file where a folder is needed")
    elif not fs.makeOwnerFolder(cur):
      fail("'" & cur & "' appeared while the folders were made")
  let parent = fs.expandFilename(cur)
  if not isInside(parent, root):
    fail("entry " & shown(e.name) & " would be written outside '" & folder & "'")
  result = cur / parts[parts.high]
  a.extract(e, result, chunkSize, progress)
