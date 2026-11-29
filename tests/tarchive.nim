## `core/archive`: stored ZIP archives, written and read as streams, ZIP64, and
## the reader against hostile files. Every hostile case is built by hand (`rawZip`
## writes any header field a test names) and must be refused with a message that
## names the rule; truncating an archive at every byte must never do anything but
## raise `ArchiveError`.
##
## Seen to fail: with the CRC check of `stream` taken out, `badCrcOnExtract` fails;
## with the `..` component rule taken out of `nameProblem`, `hostileNames` names
## "a/../b"; with the link test (`kind != 0x8000`) taken out, `linkEntry` fails.

import std/[algorithm, os, osproc, sequtils, strutils, unicode]
when not defined(windows):
  import std/posix
import viewSEG/core/[archive, filesystem]

proc put16(s: var string; v: int) =
  s.add char(v and 0xFF)
  s.add char((v shr 8) and 0xFF)

proc put32(s: var string; v: uint32) =
  for i in 0 ..< 4: s.add char((v shr uint32(8 * i)) and 0xFF)

proc put64(s: var string; v: uint64) =
  for i in 0 ..< 8: s.add char((v shr uint64(8 * i)) and 0xFF)

proc bytesOf(s: string): seq[byte] = s.mapIt(byte(it))

type Raw = object
  ## One entry as a test wants it written; every field can be made wrong.
  name, data: string
  flags: int = 0x800
  meth: int
  madeBy: int = (3 shl 8) or 20
  eattr: uint32 = 0o100644'u32 shl 16
  crc: int64 = -1 ## -1: the data's
  cdUsize, cdCsize: int64 = -1
  lcrc: int64 = -1
  lsize: int64 = -1
  lname: string
  cdExtra, lExtra: string
  offsetAdd: int64
  disk: int

proc rawZip(es: seq[Raw]; comment = ""; commentLen = -1; cdTail = ""): string =
  var cd = ""
  var body = ""
  for e in es:
    let off = body.len
    let crc = if e.crc >= 0: uint32(e.crc) else: crc32(bytesOf(e.data))
    let lcrc = if e.lcrc >= 0: uint32(e.lcrc) else: crc
    let lsize = if e.lsize >= 0: uint32(e.lsize) else: uint32(e.data.len)
    let lname = if e.lname.len > 0: e.lname else: e.name
    body.put32 0x04034b50'u32
    body.put16 20
    body.put16 e.flags
    body.put16 e.meth
    body.put16 0
    body.put16 0x21
    body.put32 lcrc
    body.put32 lsize
    body.put32 lsize
    body.put16 lname.len
    body.put16 e.lExtra.len
    body.add lname
    body.add e.lExtra
    body.add e.data
    cd.put32 0x02014b50'u32
    cd.put16 e.madeBy
    cd.put16 20
    cd.put16 e.flags
    cd.put16 e.meth
    cd.put16 0
    cd.put16 0x21
    cd.put32 crc
    cd.put32 (if e.cdCsize >= 0: uint32(e.cdCsize) else: uint32(e.data.len))
    cd.put32 (if e.cdUsize >= 0: uint32(e.cdUsize) else: uint32(e.data.len))
    cd.put16 e.name.len
    cd.put16 e.cdExtra.len
    cd.put16 0
    cd.put16 e.disk
    cd.put16 0
    cd.put32 e.eattr
    cd.put32 uint32(off + int(e.offsetAdd))
    cd.add e.name
    cd.add e.cdExtra
  cd.add cdTail
  result = body & cd
  result.put32 0x06054b50'u32
  result.put16 0
  result.put16 0
  result.put16 es.len
  result.put16 es.len
  result.put32 uint32(cd.len)
  result.put32 uint32(body.len)
  result.put16 (if commentLen >= 0: commentLen else: comment.len)
  result.add comment

let root = getTempDir() / ("tarchive-" & $getCurrentProcessId())
var counter = 0

proc fresh(ext = ".zip"): string =
  inc counter
  root / ("f" & $counter & ext)

proc bad(bytes: string; needle: string; maxEntries = DefaultMaxEntries): string {.discardable.} =
  ## `bytes` must be refused by `open`, with `needle` in the message (returned).
  let p = fresh()
  writeFile(p, bytes)
  try:
    discard archive.open(p, maxEntries)
    doAssert false, "not refused: expected '" & needle & "'"
  except ArchiveError as e:
    doAssert needle in e.msg, "refused for the wrong reason: '" & e.msg & "', expected '" & needle & "'"
    return e.msg

var victimPath = ""

when not defined(windows):
  let rlimitFsize {.importc: "RLIMIT_FSIZE", header: "<sys/resource.h>".}: cint

  proc inChild(body: proc (): bool): bool =
    ## Runs `body` in a forked child with writes limited to 1024 bytes per file
    ## (the signal ignored, so a write fails as it does on a full disk); true
    ## when the child says yes.
    let pid = fork()
    if pid == 0:
      var code = 2
      try:
        signal(SIGXFSZ, SIG_IGN)
        var rl = RLimit(rlim_cur: 1024, rlim_max: 1024)
        discard setrlimit(rlimitFsize, rl)
        code = if body(): 0 else: 1
      except CatchableError: code = 3
      exitnow(cint(code))
    var status: cint
    discard waitpid(pid, status, 0)
    WIFEXITED(status) and WEXITSTATUS(status) == 0

proc entry(name, data: string): Raw = Raw(name: name, data: data)

proc readAll(p: string): string = readFile(p)

proc pattern(n: int): string =
  result = newString(n)
  var x = 12345'u32
  for i in 0 ..< n:
    x = x * 1664525'u32 + 1013904223'u32
    result[i] = char(x shr 24)

proc listing(p: string): seq[string] =
  for f in walkDirRec(p): result.add f

proc main*() =
  removeDir root
  createDir root
  block crcKnown:
    doAssert crc32(bytesOf("123456789")) == 0xCBF43926'u32
    doAssert crc32(bytesOf("6789"), crc32(bytesOf("12345"))) == 0xCBF43926'u32
    doAssert crc32(newSeq[byte]()) == 0'u32

  block roundTrip:
    let src = root / "src"
    createDir src
    writeFile(src / "small.txt", "hello archive")
    writeFile(src / "empty.bin", "")
    let big = pattern(5 * 1024 * 1024 + 123)
    writeFile(src / "big.bin", big)
    var seen: seq[int64] = @[]
    let out1 = root / "round.zip"
    let w = archive.create(out1, "manifest.nif", "manifest text\n", chunkSize = 64 * 1024,
      progress = proc (done: int64): bool = seen.add done; true)
    w.addFile("small.txt", src / "small.txt")
    w.addFile("data/empty.bin", src / "empty.bin")
    w.addFile("data/big.bin", src / "big.bin")
    w.addFile("Zürich-データ.txt", src / "small.txt")
    w.add("notes/text.txt", "text from a string")
    doAssert not fileExists(out1), "the archive is only there after finish"
    doAssert w.finish()
    doAssert fileExists(out1)
    doAssert seen.len > 80 and seen.isSorted, "progress per chunk"
    let a = archive.open(out1)
    let names = a.entries.mapIt(it.name)
    doAssert names == @["manifest.nif", "small.txt", "data/empty.bin", "data/big.bin",
      "Zürich-データ.txt", "notes/text.txt"], $names
    doAssert a.readText(a.entries[0], 100) == "manifest text\n"
    doAssert a.entries[2].size == 0 and a.entries[2].crc == 0
    doAssert a.entries[3].size == big.len
    doAssert a.entries[3].crc == crc32(bytesOf(big))
    doAssert a.entries[3].offset < a.entries[3].dataStart
    doAssert a.find("small.txt") == 1 and a.find("nope") == -1
    let dest = newExtractFolder(root, "out")
    for e in a.entries: discard a.extractUnder(e, dest, chunkSize = 4096)
    doAssert readAll(dest / "small.txt") == "hello archive"
    doAssert readAll(dest / "data/empty.bin") == ""
    doAssert readAll(dest / "data/big.bin") == big
    doAssert readAll(dest / "Zürich-データ.txt") == "hello archive"
    doAssert readAll(dest / "notes/text.txt") == "text from a string"
    # extract never overwrites
    var refused = false
    try: a.extract(a.entries[1], dest / "small.txt")
    except ArchiveError: refused = true
    doAssert refused
    doAssert readAll(dest / "small.txt") == "hello archive"
    doAssert listing(dest).filterIt(".part" in it).len == 0
    refused = false
    try: discard a.readText(a.entries[3], 1000)
    except ArchiveError as e: refused = "larger than" in e.msg
    doAssert refused
    # the tool that ships on most systems agrees
    if findExe("unzip").len > 0:
      let (o, code) = execCmdEx("unzip -t " & quoteShell(out1))
      doAssert code == 0, o
    else:
      echo "tarchive: unzip not found, `unzip -t` not run"

  block zip64Forced:
    let p = root / "z64.zip"
    let w = archive.create(p, "manifest.nif", "m", zip64At = 100)
    w.add("zero", "")
    w.add("fifty", 'x'.repeat(50))
    w.add("big", pattern(300))
    w.add("after", "past the offset threshold")
    doAssert w.finish()
    let raw = readAll(p)
    doAssert "\x50\x4b\x06\x06" in raw and "\x50\x4b\x06\x07" in raw, "the ZIP64 end records"
    let a = archive.open(p)
    doAssert a.entries.len == 5
    doAssert a.entries[3].size == 300 and a.entries[4].offset > 100
    doAssert a.readText(a.entries[3], 400) == pattern(300)
    doAssert a.readText(a.entries[4], 400) == "past the offset threshold"
    if findExe("unzip").len > 0:
      let (o, code) = execCmdEx("unzip -t " & quoteShell(p))
      doAssert code == 0, o

  block manyEntriesAreZip64:
    let p = root / "many.zip"
    let w = archive.create(p, "manifest.nif", "m")
    for i in 0 ..< 66_000: w.add("e" & $i, "")
    doAssert w.finish()
    let a = archive.open(p)
    doAssert a.entries.len == 66_001 and a.entries[66_000].name == "e65999"
    bad(readAll(p), "more than 100 entries", maxEntries = 100)
    # the writer holds the same limit
    let w2 = archive.create(root / "limit.zip", "m", "", maxEntries = 2)
    w2.add("a", "")
    var raised = false
    try: w2.add("b", "")
    except ArchiveError: raised = true
    doAssert raised and not fileExists(root / "limit.zip")

  block writerRules:
    let p = root / "rules.zip"
    let w = archive.create(p, "m", "")
    var raised = false
    try: w.add("../x", "")
    except ArchiveError as e: raised = "'.' or '..'" in e.msg
    doAssert raised
    doAssert listing(root).filterIt(it.endsWith(".tmp")).len == 0, "the temporary is gone"
    raised = false
    try: w.add("ok", "")
    except ArchiveError as e: raised = "abandoned" in e.msg
    doAssert raised, "a failed writer stays closed"
    let w2 = archive.create(p, "m", "")
    w2.add("A.txt", "")
    raised = false
    try: w2.add("a.TXT", "")
    except ArchiveError as e: raised = "used already" in e.msg
    doAssert raised
    # a file that is there when finish moves is not replaced
    let w3 = archive.create(p, "m", "")
    writeFile(p, "someone else's")
    doAssert not w3.finish()
    doAssert readAll(p) == "someone else's"
    doAssert listing(root).filterIt(it.endsWith(".tmp")).len == 0
    # an existing target is refused at the start
    raised = false
    try: discard archive.create(p, "m", "")
    except ArchiveError: raised = true
    doAssert raised
    # a file that is not there
    let w4 = archive.create(root / "gone.zip", "m", "")
    raised = false
    try: w4.addFile("x", root / "no-such-file")
    except ArchiveError: raised = true
    doAssert raised and not fileExists(root / "gone.zip")

  block cancelLeavesNothing:
    let src = root / "cancel.bin"
    writeFile(src, pattern(1_000_000))
    let target = root / "cancel.zip"
    var calls = 0
    let w = archive.create(target, "m", "", chunkSize = 4096,
      progress = proc (done: int64): bool = inc calls; calls < 5)
    var cancelled = false
    try: w.addFile("big", src)
    except ArchiveCancelled: cancelled = true
    doAssert cancelled and calls == 5
    doAssert not fileExists(target)
    doAssert listing(root).filterIt(it.endsWith(".tmp")).len == 0
    # cancel during an extraction leaves no file and no part
    let p = root / "forcancel.zip"
    let w2 = archive.create(p, "m", "")
    w2.addFile("big", src)
    doAssert w2.finish()
    let a = archive.open(p)
    let dest = newExtractFolder(root, "cancelled-out")
    cancelled = false
    try:
      discard a.extractUnder(a.entries[1], dest, chunkSize = 4096,
        progress = proc (done: int64): bool = done < 8192)
    except ArchiveCancelled: cancelled = true
    doAssert cancelled and listing(dest).len == 0

  block hostileNames:
    for name in ["", "../x", "a/../b", "a/..", "/abs", "C:/x", "c:x", "a\\b", "a\0b", "a//b",
        "dir/", "./x", "a/./b", "...", "a/ ", "tab\tname", "q?", "pipe|", "con:", "a/b/"]:
      bad(rawZip(@[entry(name, "x")]), "entry")
    bad(rawZip(@[entry("ok.txt", "x"), entry("OK.TXT", "y")]), "used twice")
    bad(rawZip(@[entry("ü.txt", "x"), entry("Ü.txt", "y")]), "used twice")
    bad(rawZip(@[entry("a", "x"), entry("a", "y")]), "used twice")
    bad(rawZip(@[entry("bad\xff.txt", "x")]), "not valid UTF-8")
    bad(rawZip(@[entry('n'.repeat(5000), "x")]), "longer than")

  block linkEntry:
    var l = entry("link", "target")
    l.eattr = 0o120777'u32 shl 16
    bad(rawZip(@[l]), "link, a device or a folder")
    var d = entry("folder", "")
    d.eattr = 0o040755'u32 shl 16
    bad(rawZip(@[d]), "link, a device or a folder")
    var w = entry("win", "x")
    w.madeBy = 10 shl 8
    w.eattr = 0x410'u32
    bad(rawZip(@[w]), "folder or a link")

  block compressedOrEncrypted:
    var c = entry("c", "x")
    c.meth = 8
    bad(rawZip(@[c]), "compressed or encrypted")
    var e = entry("e", "x")
    e.flags = 0x801
    bad(rawZip(@[e]), "encrypted")
    var s = entry("s", "xx")
    s.cdCsize = 1
    bad(rawZip(@[s]), "sizes differ")
    var m = entry("m", "x")
    m.meth = 99
    bad(rawZip(@[m]), "method 99")
    var raw = rawZip(@[entry("l", "x")])
    raw[8] = '\x08' # the local header's method
    bad(raw, "local header")
    var multi = entry("d", "x")
    multi.disk = 1
    bad(rawZip(@[multi]), "another disk")

  block outsideTheFile:
    var big = entry("big", "x")
    big.cdUsize = 1_000_000
    big.cdCsize = 1_000_000
    bad(rawZip(@[big]), "outside the file")
    var off = entry("off", "x")
    off.offsetAdd = 1_000_000
    bad(rawZip(@[off]), "outside the file")
    var neg = entry("neg", "x")
    neg.offsetAdd = -1
    bad(rawZip(@[entry("first", "xxxx"), neg]), "local header")
    var u = entry("u", "x")
    u.cdUsize = 0xFFFFFFFF'i64
    u.cdCsize = 0xFFFFFFFF'i64
    bad(rawZip(@[u]), "need ZIP64")
    var z = entry("z", "x")
    z.cdUsize = 0xFFFFFFFF'i64
    z.cdCsize = 0xFFFFFFFF'i64
    z.cdExtra = "\x01\x00\x04\x00abcd"
    bad(rawZip(@[z]), "too short")
    var huge = entry("h", "x")
    huge.cdUsize = 0xFFFFFFFF'i64
    huge.cdCsize = 0xFFFFFFFF'i64
    var ex = ""
    ex.put16 1
    ex.put16 16
    ex.put64 0xFFFFFFFFFFFFFFFF'u64
    ex.put64 0xFFFFFFFFFFFFFFFF'u64
    huge.cdExtra = ex
    bad(rawZip(@[huge]), "outside the file")

  block localDisagrees:
    var n = entry("one", "data")
    n.lname = "two"
    bad(rawZip(@[n]), "disagrees on the name")
    var c = entry("c", "data")
    c.lcrc = 7
    bad(rawZip(@[c]), "disagrees on the CRC")
    var s = entry("s", "data")
    s.lsize = 3
    bad(rawZip(@[s]), "disagrees on the size")
    var x = entry("x", "data")
    x.lExtra = "\x01\x00\x40\x00"
    bad(rawZip(@[x]), "extra field runs past")
    var sig = rawZip(@[entry("sig", "data")])
    sig[0] = 'X'
    bad(sig, "local header")

  block overlapAndDirectory:
    let a = entry("a", "aaaa")
    var b = entry("b", "bbbb")
    b.offsetAdd = -5 # b's header points inside a's bytes: its signature will not be there
    bad(rawZip(@[a, b]), "local header")
    bad(rawZip(@[entry("a", "x")], cdTail = "junk"), "bytes after")
    bad(rawZip(@[entry("a", "xx"), entry("a", "xx")]), "used twice")
    # an entry whose size runs over the next one's header and data
    var long = entry("long", "aaaa")
    long.cdUsize = 30
    long.cdCsize = 30
    long.lsize = 30
    bad(rawZip(@[long, entry("next", "bbbb")]), "overlap")

  block endRecord:
    bad("", "too short")
    bad("PK\x05\x06", "too short")
    bad('x'.repeat(100), "no end record")
    bad(rawZip(@[entry("a", "x")], comment = "hello", commentLen = 500), "comment of the end record")
    bad(rawZip(@[entry("a", "x")], comment = "hello") & "trailing", "bytes after")
    # the comment holds an end record signature: still read as the real one
    let p = fresh()
    writeFile(p, rawZip(@[entry("a", "x")], comment = "PK\x05\x06 not it"))
    doAssert archive.open(p).entries.len == 1
    var raw = rawZip(@[entry("a", "x")])
    raw[raw.len - 6] = '\xff' # the directory's offset
    bad(raw, "outside the file")
    var cnt = rawZip(@[entry("a", "x")])
    cnt[cnt.len - 12] = '\x09'
    cnt[cnt.len - 14] = '\x09'
    bad(cnt, "too small for its entry count")
    var z = rawZip(@[entry("a", "x")])
    z[z.len - 12] = '\xff'
    z[z.len - 11] = '\xff'
    bad(z, "ZIP64")
    var ce = entry("ce", "x")
    ce.cdExtra = "\x99\x99\x40\x00"
    bad(rawZip(@[ce]), "extra field runs past")

  block zip64EndLies:
    # build a real ZIP64 archive, then damage its pieces
    let p = root / "lie.zip"
    let w = archive.create(p, "m", "", zip64At = 50)
    w.add("a", 'a'.repeat(60))
    doAssert w.finish()
    let good = readAll(p)
    let end64 = good.find("\x50\x4b\x06\x06")
    doAssert end64 > 0
    var noLoc = good
    noLoc[good.len - 22 - 20] = 'X'
    bad(noLoc, "locator is missing")
    var badAt = good
    badAt[good.len - 22 - 20 + 8] = '\xff'
    badAt[good.len - 22 - 20 + 9] = '\xff'
    bad(badAt, "ZIP64 end record")
    var sig = good
    sig[end64] = 'X'
    bad(sig, "ZIP64 end record is damaged")
    var cnt = good
    cnt[end64 + 24] = '\x07'
    bad(cnt, "entry count")
    var dirs = good
    dirs[end64 + 48 + 7] = '\x7f'
    bad(dirs, "outside the file")
    var disks = good
    disks[end64 + 16] = '\x01'
    bad(disks, "spans disks")

  block truncationAtEveryByte:
    for z64 in [false, true]:
      let p = root / ("trunc" & $z64 & ".zip")
      let w = archive.create(p, "manifest.nif", "m", zip64At = (if z64: 40'i64 else: Zip64Limit))
      w.add("a.txt", "some text")
      w.add("dir/b.txt", 'b'.repeat(70))
      doAssert w.finish()
      let full = readAll(p)
      let cut = root / "cut.zip"
      for n in 0 ..< full.len:
        writeFile(cut, full[0 ..< n])
        var refused = false
        try: discard archive.open(cut)
        except ArchiveError: refused = true
        doAssert refused, "an archive cut at " & $n & " of " & $full.len & " bytes was opened"
      writeFile(cut, full)
      doAssert archive.open(cut).entries.len == 3
      # and damaged at every byte: never anything but a refusal (or an archive)
      var flipped = full
      for n in 0 ..< full.len:
        flipped[n] = char(byte(flipped[n]) xor 0x5A)
        writeFile(cut, flipped)
        try:
          let a = archive.open(cut)
          for e in a.entries:
            try: discard a.readText(e, 1000)
            except ArchiveError: discard
        except ArchiveError: discard
        flipped[n] = full[n]

  block badCrcOnExtract:
    let p = root / "crc.zip"
    let w = archive.create(p, "m", "")
    w.add("a.txt", "abcdefgh")
    doAssert w.finish()
    var raw = readAll(p)
    raw[raw.find("abcdefgh")] = 'X'
    writeFile(p, raw)
    let a = archive.open(p)
    let dest = newExtractFolder(root, "crc-out")
    var raised = false
    try: discard a.extractUnder(a.entries[1], dest)
    except ArchiveError as e: raised = "CRC-32" in e.msg
    doAssert raised
    doAssert listing(dest).len == 0, "nothing is left after a failed extraction"
    raised = false
    try: discard a.readText(a.entries[1], 100)
    except ArchiveError: raised = true
    doAssert raised

  block extractStaysInside:
    let p = root / "inside.zip"
    let w = archive.create(p, "m", "")
    w.add("sub/file.txt", "inside")
    w.add("top.txt", "top")
    doAssert w.finish()
    let a = archive.open(p)
    let dest = newExtractFolder(root, "in-out")
    let outside = root / "outside"
    createDir outside
    createSymlink(outside, dest / "sub")
    var raised = false
    try: discard a.extractUnder(a.entries[1], dest)
    except ArchiveError as e: raised = "link" in e.msg
    doAssert raised
    doAssert listing(outside).len == 0, "nothing written through the link"
    when defined(windows):
      # removeFile cannot delete a directory link there; the folder is empty, so this
      # removes only the link
      removeDir(dest / "sub")
    # a link in place of the file: not followed, not replaced
    createSymlink(outside / "victim", dest / "top.txt")
    raised = false
    try: discard a.extractUnder(a.entries[2], dest)
    except ArchiveError as e: raised = "exists already" in e.msg
    doAssert raised
    doAssert not fileExists(outside / "victim")
    # an existing file is not overwritten
    writeFile(dest / "keep.txt", "mine")
    let w2 = archive.create(root / "keep.zip", "m", "")
    w2.add("keep.txt", "theirs")
    doAssert w2.finish()
    let b = archive.open(root / "keep.zip")
    raised = false
    try: discard b.extractUnder(b.entries[1], dest)
    except ArchiveError: raised = true
    doAssert raised and readAll(dest / "keep.txt") == "mine"
    doAssert listing(dest).filterIt(it.endsWith(".part")).len == 0
    # an entry with a hostile name cannot be extracted even when handed over by hand
    raised = false
    try: discard a.extractUnder(ArchiveEntry(name: "../escape", size: 0), dest)
    except ArchiveError: raised = true
    doAssert raised and not fileExists(root / "escape")
    # a plain folder is made on the way
    let c = newExtractFolder(root, "plain-out")
    doAssert a.extractUnder(a.entries[1], c) == c / "sub" / "file.txt"
    doAssert readAll(c / "sub" / "file.txt") == "inside"


  when not defined(windows):
    block fullDisk:
      # the limit is hit when the buffered end of the archive is flushed
      let target = root / "efbig.zip"
      doAssert inChild(proc (): bool =
        let w = archive.create(target, "m", 'x'.repeat(960))
        try:
          discard w.finish()
          return false
        except IOError:
          return not fileExists(target) and listing(root).filterIt(it.endsWith(".tmp")).len == 0)
      doAssert not fileExists(target)
      # a restore onto a full disk raises and leaves no file and no part
      let src = root / "efbig-src.zip"
      let w = archive.create(src, "m", "")
      w.add("e.bin", 'z'.repeat(2000))
      doAssert w.finish()
      let a = archive.open(src)
      let dest = newExtractFolder(root, "efbig-out")
      doAssert inChild(proc (): bool =
        try:
          discard a.extractUnder(a.entries[1], dest)
          return false
        except IOError:
          return listing(dest).len == 0)
      doAssert listing(dest).len == 0

  block moveFails:
    let target = root / "mv.zip"
    let w = archive.create(target, "m", "x")
    setFsHook(proc (op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
      if op == foWrite and path.endsWith("mv.zip"): raise newException(OSError, "drive gone"))
    var raised = false
    try: discard w.finish()
    except OSError: raised = true
    setFsHook(nil)
    doAssert raised and not fileExists(target)
    doAssert listing(root).filterIt("mv.zip" in it).len == 0, "no temporary is left"

  block swapsAfterCreation:
    # a link put at the temporary's name just before it is made is not followed
    let victim = root / "victim.txt"
    victimPath = victim
    writeFile(victim, "precious")
    setFsHook(proc (op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
      if op == foOpen and (path.endsWith(".tmp") or path.endsWith(".part")):
        {.cast(gcsafe).}:
          try:
            removeFile(path)
            createSymlink(victimPath, path)
          except CatchableError: discard)
    var raised = false
    try: discard archive.create(root / "wr.zip", "m", "")
    except ArchiveError: raised = true
    doAssert raised
    setFsHook(nil)
    doAssert readAll(victim) == "precious"
    removeFile(root / "wr.zip.tmp".replace("wr.zip.tmp", "wr.zip." & $getCurrentProcessId() & ".tmp"))
    let p = root / "race.zip"
    let w = archive.create(p, "m", "")
    w.add("x.txt", "ARCHIVE DATA")
    doAssert w.finish()
    let a = archive.open(p)
    let dest = newExtractFolder(root, "race-out")
    setFsHook(proc (op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
      if op == foOpen and path.endsWith(".part"):
        {.cast(gcsafe).}:
          try:
            removeFile(path)
            createSymlink(victimPath, path)
          except CatchableError: discard)
    raised = false
    try: discard a.extractUnder(a.entries[1], dest)
    except ArchiveError: raised = true
    setFsHook(nil)
    doAssert raised and readAll(victim) == "precious"

  when not defined(windows):
    block extractFolders:
      let a = archive.open(root / "inside.zip")
      let open1 = root / "open1"
      createDir open1
      setFilePermissions(open1, {fpUserRead, fpUserWrite, fpUserExec, fpGroupWrite, fpGroupRead,
        fpGroupExec})
      var raised = false
      try: discard a.extractUnder(a.entries[1], open1)
      except ArchiveError as e: raised = "group or others" in e.msg
      doAssert raised and listing(open1).len == 0
      let real = newExtractFolder(root, "real")
      createSymlink(real, root / "linked")
      raised = false
      try: discard a.extractUnder(a.entries[1], root / "linked")
      except ArchiveError as e: raised = "is a link" in e.msg
      doAssert raised and listing(real).len == 0
      # (a folder of another user cannot be made without privileges: not tested)
      let ok = newExtractFolder(root, "private")
      doAssert getFilePermissions(ok) == {fpUserRead, fpUserWrite, fpUserExec}
      discard a.extractUnder(a.entries[1], ok)
      doAssert getFilePermissions(ok / "sub") == {fpUserRead, fpUserWrite, fpUserExec}
      raised = false
      try: discard newExtractFolder(root, "private")
      except ArchiveError: raised = true
      doAssert raised
      for n in ["a/b", "..", ""]:
        raised = false
        try: discard newExtractFolder(root, n)
        except ArchiveError: raised = true
        doAssert raised, n

  block deviceNames:
    for n in ["a.", "a ", "nul", "NUL.txt", "dir/con", "Aux.tar.gz", "com1", "lpt9.x",
        "com\xC2\xB9", "LPT\xC2\xB2.log", "conin$", "CONOUT$", "nul .txt", "a/prn /b", "COM0"]:
      doAssert nameProblem(n).len > 0, n
    for n in ["console", "conx.txt", "com10", "com", "nul1", "auxiliary.txt", "a.b", "lpt",
        "x/com.1", "con$"]:
      doAssert nameProblem(n) == "", n
    bad(rawZip(@[entry("dir/NUL.txt", "x")]), "device name")

  block namesInMessages:
    for n in ["bad\nname", "esc\x1b[31mred", "nl\r\n", "\xff\xfe bad utf8", "q\"uote\\"]:
      let m = bad(rawZip(@[entry(n, "x")]), "entry")
      doAssert '\n' notin m and '\r' notin m and '\x1b' notin m and validateUtf8(m) < 0, m.repr
    let m = bad(rawZip(@[entry("\xC3\xBC".repeat(100) & "\n", "x")]), "entry")
    doAssert m.len < 200 and validateUtf8(m) < 0 and "..." in m, m
    let m2 = bad(rawZip(@[entry("n".repeat(5000), "x")]), "longer than")
    doAssert m2.len < 200

  block rootFolder:
    when defined(windows):
      doAssert isInside("C:\\a", "C:\\") and isInside("C:\\", "C:\\")
      doAssert isInside("C:\\A\\b", "c:\\a") and isInside("C:/a/b", "C:\\a")
      doAssert isInside("C:\\a", "C:\\a") and isInside("C:\\a\\", "C:\\a")
      doAssert not isInside("C:\\ab", "C:\\a") and not isInside("C:\\", "C:\\a")
      doAssert not isInside("D:\\a", "C:\\") and not isInside("D:\\a", "C:\\a")
    else:
      doAssert isInside("/a", "/") and isInside("/", "/") and isInside("/a/b", "/a")
      doAssert isInside("/a", "/a") and not isInside("/ab", "/a") and not isInside("/", "/a")
      doAssert not isInside("/A/b", "/a"), "case counts on POSIX"
    # the Windows rules, tried on any system
    doAssert isInsideAs("C:\\a", "C:\\", true) and isInsideAs("C:\\", "C:\\", true)
    doAssert isInsideAs("C:\\A\\b", "c:\\a", true) and isInsideAs("C:/a/b", "C:\\a", true)
    doAssert isInsideAs("C:\\a", "C:\\a", true) and isInsideAs("C:\\a\\", "C:\\a", true)
    doAssert not isInsideAs("C:\\ab", "C:\\a", true) and not isInsideAs("C:\\", "C:\\a", true)
    doAssert not isInsideAs("D:\\a", "C:\\", true) and not isInsideAs("D:\\a", "C:\\a", true)
    doAssert isInsideAs("\\\\srv\\share\\x", "\\\\srv\\share", true)
    # an empty root holds nothing (seen to fail: every path counted as inside)
    doAssert not isInsideAs("/a", "", false) and not isInsideAs("C:\\a", "", true)
    doAssert not isInsideAs("\\\\srv\\share2\\x", "\\\\srv\\share", true)
    doAssert not isInsideAs("\\\\other\\share\\x", "\\\\srv\\share", true)
    doAssert isInsideAs("/a/b", "/a", false) and not isInsideAs("C:\\a\\b", "C:\\a", false)

  block partNotOurs:
    # a file that is already at the part name is not ours to remove
    let pid = $getCurrentProcessId()
    let p = root / "del.zip"
    let w = archive.create(p, "m", "")
    w.add("a." & pid & ".part", "I WAS EXTRACTED FIRST")
    w.add("a", "second")
    doAssert w.finish()
    let a = archive.open(p)
    let dest = newExtractFolder(root, "del-out")
    discard a.extractUnder(a.entries[1], dest)
    var raised = false
    try: discard a.extractUnder(a.entries[2], dest)
    except ArchiveError as e: raised = "exists already" in e.msg
    doAssert raised
    doAssert readAll(dest / ("a." & pid & ".part")) == "I WAS EXTRACTED FIRST"
    doAssert not fileExists(dest / "a")

  removeDir root
  echo "tarchive: ok"

when isMainModule: main()
