## The old writer stamped a replacement file, erased a card 39 edit, walked traces
## for literal text and refused NUL padding. Removing the freshness checks admits
## swaps, resizes and edits, even during sync. Without exclusive creation or sync
## the old bytes can be lost. Skipping the size or byte check undoes a newer stamp.
## Skipping commit writes after cancellation. Ignoring write errors loses the undo path.
## Refusing every mixed header left a torn write without a way back. Ignoring the format,
## record structure or read count admitted bad input. Reading keys before opening for
## update delayed a write refusal. Omitting the original check rewrote an unchanged file.
## Knowing the file by its path refused a renamed folder and a copy. Without the mark, or
## with a mark of the first bytes only, a file took its neighbour's old header.
## Restoring a mixed header unasked erased a later crew change. Without the check for the
## original first, a header already put back was written again or refused. Keeping the
## record of a stamp that wrote nothing listed a file never stamped, and removing a record
## the job had not made lost another file's.
## Without a checksum a valid hex edit changed the restored header. Without comparing
## retained cards even a checksummed record could overwrite cards 39 and 40.
## Excluding the checksum line from the size limit admitted a record one byte too long.
## Accepting an empty path or a size shorter than the header blamed the target.
## Dropping the record path left read failures and header conflicts ambiguous.
import std/[assertions, options, os, sequtils, strutils, tempfiles]
from std/times import fromUnix, `==`
import parseSEG
import viewSEG/core/[edits, identity, jobs, outputjobs, outputtext, stampjobs, stampundo]
from viewSEG/core/nif import nifString
from viewSEG/core/vendormaps import currentVendors, publishVendors
import utils/faultyfs
from utils/waiting import waitUntil

proc finished(jobs: Jobs; id: JobId): JobInfo =
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
  result = jobs.info(id).get

proc writeSmall(path: string; encoding: TextEncoding; cards: seq[string]; record = 47;
    traces = 1; samples = @[1.0'f32, 2.0, 3.0]) =
  var w = openSeismicWriter(path, SegyOutputOptions(textEncoding: encoding, fullText: cards,
    fixCards: false, binaryOverrides: @[headerOverride("binary.lineNumber", 723)]))
  var k = initTraceKeys()
  k.record = record.float
  k.srcPoint = 101
  k.intervalUs = 2000
  k.status = tsLive
  k.traceCode = 1
  for channel in 1..traces:
    k.channel = channel.float
    w.writeTrace(k, samples)
  doAssert not w.close().hasErrors

proc writeDefault(jobs: Jobs; source, dest: string; encoding: TextEncoding) =
  writeSmall(source, encoding, @["C 1 Original"])
  var file = openSeismic(source, keys = true)
  defer: file.close()
  var edits: FileEdits
  discard edits.change(teReversed, [0], true)
  let opts = OutputOptions(format: ofSegy, applyReversals: true)
  let sink = OutputSink()
  let id = jobs.submit(outputSpec(source, dest),
    outputWork(addr file, source, dest, opts, edits, @[source], addr sink[]))
  let info = jobs.finished(id)
  doAssert info.state == jsDone and sink.result.ok, info.error & sink.result.reason

proc run(jobs: Jobs; path, record: string; t: OutputText; opened = false): JobInfo =
  let spec = stampSpec(path)
  doAssert spec.lane == jlBackground and spec.userWrite and spec.exclusive == @[path],
    "stamp needs an exclusive background write"
  result = jobs.finished(jobs.submit(spec, stampWork(path, t, record, opened)))

proc restore(jobs: Jobs; path, record: string; opened = false; at = "";
    mixed = false): JobInfo =
  ## Undoes at the record's own path, which is `path`, or at `at` when given.
  let spec = undoSpec(if at.len > 0: at else: path)
  doAssert spec.lane == jlBackground and spec.userWrite and spec.exclusive.len == 1
  result = jobs.finished(jobs.submit(spec, undoWork(record, opened, at, mixed)))

proc checkStamp(jobs: Jobs; path: string; t: OutputText; expected: seq[string];
    encoding: TextEncoding; offset = 0) =
  let before = readFile(path)
  let record = path & ".undo"
  let info = jobs.run(path, record, t)
  doAssert info.state == jsDone, info.error
  let after = readFile(path)
  doAssert before.substr(0, offset - 1) == after.substr(0, offset - 1)
  doAssert before.substr(offset + 38 * 80) == after.substr(offset + 38 * 80)
  var f = openSeismic(path)
  let header = f.index.segy.text
  doAssert header.encoding == encoding
  doAssert f.index.segy.tapeLabel.len == offset
  f.close()
  for i in 0..<38:
    let line = if i < expected.len: expected[i] else: ""
    doAssert header.card(i + 1) == line.alignLeft(80), "wrong card " & $(i + 1)
  let r = loadRecord(record)
  doAssert r.path == path and r.offset == offset and r.encoding == encoding, "label or encoding"
  doAssert jobs.restore(path, record).state == jsDone
  doAssert readFile(path) == before, "undo changed the file"
  doAssert jobs.restore(path, record).state == jsDone
  doAssert readFile(path) == before

proc survey(line: string): OutputText =
  OutputText(name: "Survey", encoding: teEbcdic, lines: @[line])

proc refusals(jobs: Jobs; dir: string) =
  var failures: seq[string] = @[]
  proc refused(jobs: Jobs; path, line, reason: string; opened = false; record = "") =
    let undo = if record.len == 0: path & ".undo" else: record
    let before = readFile(path)
    let info = jobs.run(path, undo, survey(line), opened)
    doAssert readFile(path) == before, "changed file for " & reason
    doAssert not fileExists(undo), "record left for " & reason
    # The character set is named before a character problem only.
    if info.state != jsFailed or path notin info.error or reason notin info.error or
        not info.error.endsWith('.') or '\n' in info.error or
        ("ASCII header:" in info.error) != ("cannot hold" in reason):
      failures.add "expected " & reason & ", got " & $info.state & " " & info.error

  let path = dir / "plain.sgy"
  writeSmall(path, teAscii, @["C 1 Plain"])
  block otherFormat:
    let other = dir / "other.sgy"
    writeFile(other, "This is plain text.")
    jobs.refused(other, "C 1 New", "not a SEG-Y file")
    jobs.refused(other, "C 1 {record}", "not a SEG-Y file")
  jobs.refused(path, "C 1 New", "close it first", opened = true)
  jobs.refused(path, "C 1 {vibrator}", "{vibrator} is not in this file")
  jobs.refused(path, "C 1 Café", "ASCII header: Line 1 column 8 holds a character ASCII cannot hold")
  jobs.refused(path, "C 1 Plain", "already holds this header")
  jobs.refused(path, "C 1 New", "undo record", record = dir / "missing" / "undo")
  let db = dir / "other.vsdb"
  writeSmall(db, teAscii, @["C 1 DB"])
  jobs.refused(db, "C 1 New", "database file")
  jobs.refused(path, "C 1 New", "database file", record = dir / "undo.vsdb")
  doAssert failures.len == 0, failures.join(" / ")

proc writeTokens(jobs: Jobs; dir: string) =
  const
    Refused = ["stem", "file", "date", "clock", "edits", "reference", "version"]
    Allowed = ["record", "srcLine", "srcPoint", "srcIndex", "rcvLine", "rcvPoint", "rcvIndex",
      "time", "systemSerial", "controller", "vibrator", "fileNumber", "sigLine", "sigStation",
      "shotId", "sweepId", "sensorSerial", "vendor:NAME"]
  doAssert TextTokens.mapIt(it.word) == @Refused & @Allowed, "a token nobody has ruled on"
  let path = dir / "written.sgy"
  # Cards that never were viewSEG's, cards of an earlier stamp, and a default header.
  let headers = [
    @["C 1 CLIENT", "C 2 SOURCE: VIBROSEIS 2 X 60000 LB"],
    @["C 1 CLIENT", "C 2 EDITS: none", "C 3 AREA 5"],
    @["C 1 CLIENT", "C 2 EDITS: polarity reversals", "C 3 CRS NAD83 / UTM 13N AND MORE"],
    @["C 1 SOURCE: a.sgd", "C 2 EDITS: none", "C 3 REFERENCE: none",
      "C 4 WRITTEN BY viewSEG 1.2"]]
  proc refusal(jobs: Jobs; line: string): string =
    let before = readFile(path)
    let info = jobs.run(path, path & ".undo", survey(line))
    doAssert readFile(path) == before and not fileExists(path & ".undo"), line & " was stamped"
    doAssert info.state == jsFailed, line & " passed"
    result = info.error
  for cards in headers:
    writeSmall(path, teAscii, cards)
    for word in @Refused & "source":
      let why = jobs.refusal("C 1 WRITTEN FROM {" & word & "}")
      doAssert why == path & ": {" & word & "} tells how the file was written, which a stamp " &
        "cannot know: take it out of the template.", why
  doAssert "{edits} tells how" in jobs.refusal("C 1 {record} {{{edits}}}"), "missed a later token"
  doAssert "{line}, which is not one" in jobs.refusal("C 1 LINE {line}")
  doAssert "{vendor:{edits} is not in this file" in jobs.refusal("C 1 {vendor:{edits}")
  doAssert "no } after it" in jobs.refusal("C 1 {edits")

proc recordPaths(jobs: Jobs; dir: string) =
  const Exists = "undo record already exists"
  let a = dir / "a.sgy"
  let b = dir / "b.sgy"
  writeSmall(a, teAscii, @["C 1 FILE A ORIGINAL"])
  writeSmall(b, teAscii, @["C 1 FILE B ORIGINAL"])
  let (original, other) = (readFile(a), readFile(b))
  let undo = dir / "shared.undo"
  let t = survey("C 1 NEW")
  block oneRecordForTwoFiles:
    doAssert jobs.run(a, undo, t).state == jsDone
    let entries = readFile(undo)
    let info = jobs.run(b, undo, t)
    doAssert info.state == jsFailed and Exists in info.error, $info.state & " " & info.error
    doAssert readFile(b) == other and readFile(undo) == entries, "a refusal changed a file"
    doAssert jobs.restore(a, undo).state == jsDone
    doAssert readFile(a) == original, "the record holds more than its own file"
  block somethingElse:
    let folder = dir / "folder.undo"
    createDir(folder)
    var taken = @[a, b, folder]
    when defined(posix):
      let link = dir / "link.undo"
      createSymlink(dir / "nowhere", link)
      taken.add link
    for record in taken:
      let info = jobs.run(b, record, t)
      doAssert info.state == jsFailed and record in info.error, "claimed an existing path"
    doAssert readFile(a) == original and readFile(b) == other, "wrote to a file named as record"
    doAssert dirExists(folder) and not fileExists(dir / "nowhere")

proc meddled(jobs: Jobs; path, undo: string; t: OutputText; meddle: proc ()): JobInfo =
  ## Runs `meddle` after the job has read the file and before it checks for changes.
  install()
  defer:
    setFsHook(nil)
    setIoHook(nil)
  fault(path, fkHang, {foHeaders})
  defer: release(path)
  let id = jobs.submit(stampSpec(path), stampWork(path, t, undo, false))
  doAssert waitUntil(hung() == 1)
  meddle()
  release(path)
  result = jobs.finished(id)

proc changes(jobs: Jobs; dir: string) =
  let path = dir / "change.sgy"
  let undo = dir / "change.undo"
  let t = survey("C 1 NEW {record}")
  writeSmall(path, teAscii, @["C 1 OLD"])
  let before = readFile(path)
  proc restoreTime() =
    # The setter rounds sub-microsecond times. Start and end on an exact second.
    let fixed = fromUnix(1600000000)
    setLastModificationTime(path, fixed)
    doAssert getLastModificationTime(path) == fixed
  restoreTime()
  when defined(posix):
    block replaced:
      let away = dir / "away.sgy"
      var other = before
      other[3611] = chr(48)
      let info = jobs.meddled(path, undo, t, proc () =
        moveFile(path, away)
        writeFile(path, other)
        restoreTime())
      doAssert info.state == jsFailed and "changed" in info.error and readFile(path) == other and
        readFile(away) == before, "equal-size swap"
      removeFile(path)
      moveFile(away, path)
      removeFile(undo)
  block retainedCard:
    var other = before
    other[38 * 80] = 'Z'
    let info = jobs.meddled(path, undo, t, proc () =
      writeFile(path, other)
      restoreTime())
    doAssert info.state == jsFailed and "changed" in info.error and readFile(path) == other,
      "card 39"
    removeFile(undo)
  for grow in [false, true]:
    let resize = grow
    writeFile(path, before)
    restoreTime()
    let info = jobs.meddled(path, undo, t, proc () =
      if resize:
        writeFile(path, before & "x")
        restoreTime()
      else:
        setLastModificationTime(path, fromUnix(1000000)))
    doAssert info.state == jsFailed and "changed" in info.error and not fileExists(undo),
      (if resize: "resized" else: "mtime")
  block noTokens:
    writeFile(path, before)
    install()
    defer:
      setFsHook(nil)
      setIoHook(nil)
    resetCounts()
    let info = jobs.run(path, undo, survey("C 1 {{record}}"))
    doAssert info.state == jsDone and calls(foMapped, path) == 0, "trace walk"
    removeFile(undo)
    resetCounts()
    doAssert jobs.run(path, undo, t).state == jsDone and calls(foMapped, path) == 1,
      "missing key read"
    removeFile(undo)
  for encoding in TextEncoding:
    writeSmall(path, encoding, @["C 1 Padded"])
    var bytes = readFile(path)
    bytes[39 * 80 - 1] = '\0'
    bytes[40 * 80 - 1] = '\0'
    writeFile(path, bytes)
    let info = jobs.run(path, undo, survey("C 1 NEW"))
    doAssert info.state == jsDone and readFile(path).substr(38 * 80) == bytes.substr(38 * 80),
      "NUL " & $encoding
    removeFile(undo)

proc changedMeanwhile(jobs: Jobs; dir: string) =
  let path = dir / "meanwhile.sgy"
  let undo = path & ".undo"
  let t = survey("C 1 NEW")
  writeSmall(path, teAscii, @["C 1 OLD"])
  let before = readFile(path)
  block recordAppeared:
    let info = jobs.meddled(path, undo, t, proc () = writeFile(undo, "not ours"))
    doAssert info.state == jsFailed and "undo record already exists" in info.error, info.error
    doAssert readFile(undo) == "not ours" and readFile(path) == before, "took over a record"
    removeFile(undo)
  block headerAppeared:
    let info = jobs.meddled(path, undo, t, proc () =
      var f = open(path, fmReadWriteExisting)
      defer: f.close()
      f.write "C 1 NEW")
    doAssert info.state == jsFailed and "changed" in info.error, info.error
    doAssert not fileExists(undo), "record left for no change"

proc cancelled(jobs: Jobs; path: string) =
  let undo = path & ".undo"
  let before = readFile(path)
  install()
  defer:
    setFsHook(nil)
    setIoHook(nil)
  fault(path, fkHang, {foHeaders})
  defer: release(path)
  let work = stampWork(path, survey("C 1 New"), undo, false)
  let id = jobs.submit(stampSpec(path), work)
  doAssert waitUntil(hung() == 1)
  doAssert jobs.cancel(id)
  release(path)
  doAssert jobs.finished(id).state == jsCancelled, "stamp cancel"
  doAssert readFile(path) == before and not fileExists(undo)

when defined(posix):
  from std/posix import RLimit, getrlimit, setrlimit, signal, SIGXFSZ, SIG_IGN, SIG_DFL
  let rlimitFsize {.importc: "RLIMIT_FSIZE", header: "<sys/resource.h>".}: cint

  proc runLimited(jobs: Jobs; path, undo: string; t: OutputText): JobInfo =
    ## No file can be written past its first 1024 bytes.
    var original: RLimit
    doAssert getrlimit(rlimitFsize, original) == 0
    var limit = original
    limit.rlim_cur = 1024
    signal(SIGXFSZ, SIG_IGN)
    defer: signal(SIGXFSZ, SIG_DFL)
    doAssert setrlimit(rlimitFsize, limit) == 0
    defer: doAssert setrlimit(rlimitFsize, original) == 0
    result = jobs.run(path, undo, t)

  proc fullRecord(jobs: Jobs; path: string) =
    # Not enough for even one of the two raw headers.
    let undo = path & ".full"
    let before = readFile(path)
    var t = survey("C 1 Replacement")
    t.lines.setLen(38)
    t.lines[37] = "C38 Last"
    let info = jobs.runLimited(path, undo, t)
    doAssert readFile(path) == before, "write preceded record sync"
    doAssert info.state == jsFailed and path in info.error and "record" in info.error,
      "short record write reported success"
    doAssert undo in info.error and not fileExists(undo), "short record left"

func checksummed(body: string): string =
  body & "(checksum \"" & xxh64(body).hex & "\")\n"

proc recovery(jobs: Jobs; dir: string) =
  let path = dir / "first (é).sgy"
  let one = dir / "one.nif"
  let two = dir / "two.nif"
  writeSmall(path, teAscii, @["C 1 AREA 4", "C 2 CREW 9"])
  let original = readFile(path)
  var t = survey("C 1 AREA 5")
  t.lines.add "C 2 CREW 7"
  doAssert jobs.run(path, one, t).state == jsDone
  let stamped = readFile(path)
  let record = readFile(one)
  let r = loadRecord(one)
  doAssert r.size == original.len and r.offset == 0 and r.encoding == teAscii
  doAssert r.original == original.substr(0, 3199) and r.updated == stamped.substr(0, 3199),
    "incomplete record"
  proc refused(jobs: Jobs; expected: string) =
    let before = readFile(path)
    let info = jobs.restore(path, one)
    doAssert info.state == jsFailed and path in info.error and expected in info.error and
      readFile(path) == before, expected & " " & info.error
    doAssert one in info.error, "missing record on refusal"

  block history:
    t.lines[1] = "C 2 CREW 9"
    doAssert jobs.run(path, two, t).state == jsDone
    jobs.refused(MixedHeader)
    doAssert jobs.restore(path, two).state == jsDone and readFile(path) == stamped
    doAssert jobs.restore(path, one).state == jsDone and readFile(path) == original,
      "newest first"
  block conflicts:
    for resized in [stamped & "x", stamped.substr(0, stamped.high - 1)]:
      writeFile(path, resized)
      jobs.refused("not the file of undo record " & one)
    var unknown = stamped
    unknown[3199] = '?'
    writeFile(path, unknown)
    jobs.refused("newer stamp or another program changed the header")
  block invalidRecord:
    writeFile(path, stamped)
    let mark = '"' & r.mark.hex & '"'
    let header = r.original.toHex
    doAssert record.count(mark) == 1 and record.count(header) == 1
    let body = record.substr(0, record.rfind("(checksum ") - 1)
    proc invalid(jobs: Jobs; bad, reason: string) =
      doAssert bad != record
      writeFile(one, bad)
      let info = jobs.restore(path, one)
      doAssert info.state == jsFailed and info.error == "Invalid undo record " & one & "." and
        readFile(path) == stamped and readFile(one) == bad, reason & ": " & info.error

    let stored = " " & $r.size & " 0 " & mark
    jobs.invalid(checksummed(body.replace(nifString(path), nifString(""))), "empty path")
    for (size, offset) in [(-1, 0), (3199, 0), (3200 + TapeLabelSize - 1, TapeLabelSize)]:
      let short = body.replace(stored, " " & $size & " " & $offset & " " & mark)
      jobs.invalid(checksummed(short), "short recorded size")
    var changed = header
    changed[0] = '0'
    jobs.invalid(record.replace(header, changed), "damaged original")
    for i in [38 * 80, 39 * 80, TextHeaderSize - 1]:
      var damaged = header
      damaged[2 * i] = if damaged[2 * i] == '0': '1' else: '0'
      jobs.invalid(record.replace(header, damaged), "damaged retained card")
      jobs.invalid(checksummed(body.replace(header, damaged)), "unequal retained cards")
    doAssert record == checksummed(body)
    let extra = 512 * 1024 + 1 - record.len
    jobs.invalid(checksummed(body & repeat(' ', extra - 1) & "\n"), "oversize record")
    for bad in [body, record.replace("ascii", "ebcdic"),
        record.replace("first", "other"), record.replace("viewSEG", "viewSEH"),
        record.replace(mark, '"' & (r.mark xor 1).hex & '"'),
        record.replace(" " & $r.size & " ", " " & $(r.size + 1) & " "),
        record.replace(" 0 " & mark, " 128 " & mark),
        record.replace(r.updated.toHex, '0' & r.updated.toHex.substr(1)),
        record.replace(xxh64(body).hex, (xxh64(body) xor 1).hex)]:
      jobs.invalid(bad, "checksum mismatch")
    for malformed in ["", body.replace(".nif27", ".nif28"), "(.nif27)", body.substr(0, 4000),
        body.replace("(stamp 3 ", "(stamp 2 "), body.replace("(stamp 3 ", "(stamp 3 1 "),
        body.replace("(stamp 3 ", "(stamp 2 ").substr(0, body.rfind(')') - 1) & " true)\n",
        body.replace("ascii", "other"),
        body.substr(0, body.rfind(')') - 1) & " 5)\n", body.replace(mark, "\"12\""),
        body.replace(mark, "12"), body.replace(mark, '"' & 'g' & r.mark.hex.substr(1) & '"'),
        body.replace(header, 'Z' & header.substr(1))]:
      jobs.invalid(checksummed(malformed), "damaged record")
    writeFile(one, record)
    let folder = dir / "copied"
    createDir(folder)
    let other = folder / "another.sgy"
    writeFile(other, stamped)
    doAssert jobs.restore(path, one, at = other).state == jsDone and readFile(other) == original and
      readFile(path) == stamped, "a copy in another folder"
    doAssert jobs.restore(path, one, true).state == jsFailed and readFile(path) == stamped,
      "undo of an open file"
    let noPath = jobs.restore(path, "")
    doAssert noPath.state == jsFailed and "record needs a path" in noPath.error, noPath.error
    let missing = jobs.restore(path, dir / "absent.nif")
    doAssert missing.state == jsFailed and "cannot read undo record" in missing.error,
      "missing record"

proc undoOnce(jobs: Jobs; dir: string) =
  ## The header's bytes alone say where a stamp stands: its record is written once.
  let path = dir / "once.sgy"
  let folder = dir / "records"
  createDir(folder)
  let one = folder / "one.nif"
  let two = folder / "two.nif"
  writeSmall(path, teAscii, @["C 1 AREA 4", "C 2 CREW 9"])
  let original = readFile(path)
  proc crew(area, crew: int): OutputText =
    result = survey("C 1 AREA " & $area)
    result.lines.add "C 2 CREW " & $crew
  proc refusedMix(jobs: Jobs; record, what: string) =
    let before = readFile(path)
    let info = jobs.restore(path, record)
    doAssert readFile(path) == before, what & ": wrote over a mixed header unasked"
    doAssert info.state == jsFailed and info.error == path & ": Undo record " & record &
      " was not used because the file " & MixedHeader & ".", what & ": " & info.error
  proc undone(jobs: Jobs; record, expected, what: string; mixed = false; already = false) =
    let info = jobs.restore(path, record, mixed = mixed)
    doAssert info.state == jsDone and readFile(path) == expected, what & ": " & info.error
    doAssert (info.progress.phase == "nothing to do") == already, what & ": no-op"

  block newerStampAfterUndo:
    doAssert jobs.run(path, one, crew(5, 7)).state == jsDone
    jobs.undone(one, original, "first undo")
    doAssert jobs.run(path, two, crew(5, 9)).state == jsDone
    let newer = readFile(path)
    jobs.refusedMix(one, "a spent record")
    jobs.undone(two, original, "the newer record")
    writeFile(path, newer)
    jobs.undone(one, original, "confirmed", mixed = true)
    jobs.undone(two, original, "newer record after a confirmed undo", already = true)
    removeFile(one)
    removeFile(two)
  block sameTemplateTwice:
    doAssert jobs.run(path, one, crew(5, 7)).state == jsDone
    jobs.undone(one, original, "undo")
    doAssert jobs.run(path, two, crew(5, 7)).state == jsDone
    jobs.undone(one, original, "an equal stamp's record")
    jobs.undone(two, original, "its original is back", already = true)
    jobs.undone(two, original, "asked again", already = true)
    removeFile(one)
    removeFile(two)

  var t = survey("")
  t.lines = newSeqWith(38, repeat('X', 80))
  doAssert jobs.run(path, one, t).state == jsDone
  let updated = readFile(path)
  let record = readFile(one)
  block torn:
    let (o, u) = (original.substr(0, 3199), updated.substr(0, 3199))
    for n in [0, 5, 512, 1024, 1536, 2048, 2560, 3072, 3199, 3200]:
      for (what, first, second) in [("stamp", u, o), ("undo", o, u)]:
        let torn = what & " torn at " & $n
        let header = first.substr(0, n - 1) & second.substr(n)
        writeFile(path, header & original.substr(3200))
        # Cards 39 and 40 are the same in both: a write that got that far is complete.
        if header != o and header != u:
          jobs.refusedMix(one, torn)
          jobs.undone(one, original, torn, mixed = true)
        else:
          jobs.undone(one, original, torn, already = header == o)
        doAssert readFile(one) == record, torn & ": changed the record"
  block unknownByte:
    var other = updated
    other[0] = '?'
    writeFile(path, other)
    let info = jobs.restore(path, one, mixed = true)
    doAssert info.state == jsFailed and "another program changed the header" in info.error and
      readFile(path) == other, "a yes to a mix admitted unknown bytes"
  block recordFolderFull:
    writeFile(path, updated)
    install()
    defer:
      releaseAll()
      setFsHook(nil)
      setIoHook(nil)
    resetCounts()
    fault(folder, fkFail, {foWrite})
    jobs.undone(one, original, "undo with a full record folder")
    doAssert calls(foWrite, folder) == 0, "undo wrote beside the record"
  doAssert readFile(one) == record, "undo changed the record"
  doAssert toSeq(walkDir(folder)).mapIt(it.path) == @[one], "a file beside the record"

proc markOf(path: string; offset = 0): uint64 =
  var f = open(path)
  defer: f.close()
  result = f.fileMark(path, f.getFileSize, offset)

proc notItsFile(jobs: Jobs; record, at: string; path = "") =
  ## Undoing `record` at `at` must be refused and change nothing. `path` is the record's
  ## own path, when that is where `at` is.
  let before = readFile(at)
  let info = if path.len > 0: jobs.restore(path, record) else: jobs.restore("", record, at = at)
  doAssert readFile(at) == before, at & " took the header of " & record
  doAssert info.state == jsFailed and info.error == at & ": This is not the file of undo record " &
    record & ", or another program changed it outside the text header.", info.error

proc batch(jobs: Jobs; dir: string) =
  ## Files of one line: equal in size, and in header too once stamped.
  let line = dir / "line"
  createDir(line)
  var paths, records, originals: seq[string] = @[]
  for n in 1..6:
    paths.add line / "file" & $n & ".sgy"
    records.add dir / "line" & $n & ".nif"
    writeSmall(paths[^1], teEbcdic, @["C 1 SOURCE: record " & $n], record = 46 + n)
    originals.add readFile(paths[^1])
    doAssert jobs.run(paths[^1], records[^1], survey("C 1 AREA 5")).state == jsDone
  let stamped = paths.mapIt(readFile(it))
  doAssert stamped.allIt(it.len == stamped[0].len and it.substr(0, 3599) ==
    stamped[0].substr(0, 3599)), "the files differ before their first trace"
  block otherRecords:
    for i, record in records:
      for j, path in paths:
        if i != j: jobs.notItsFile(record, path)
  block exchanged:
    writeFile(paths[0], stamped[1])
    writeFile(paths[1], stamped[0])
    for i in 0..1: jobs.notItsFile(records[i], paths[i], path = paths[i])
    doAssert jobs.restore("", records[0], at = paths[1]).state == jsDone and
      readFile(paths[1]) == originals[0], "the exchanged file's own record"
    for i in 0..1: writeFile(paths[i], stamped[i])
  block renamedFolder:
    let moved = dir / "line moved"
    moveDir(line, moved)
    for i, path in paths:
      let gone = jobs.restore(path, records[i])
      doAssert gone.state == jsFailed and gone.error == path &
        ": No file was found here for undo record " & records[i] & ".", gone.error
      let at = moved / path.extractFilename
      doAssert readFile(at) == stamped[i] and not dirExists(line)
      let info = jobs.restore(path, records[i], at = at)
      doAssert info.state == jsDone and readFile(at) == originals[i], "renamed " & info.error
    let nowhere = line / "nowhere.sgy"
    let info = jobs.restore(paths[0], records[0], at = nowhere)
    doAssert info.state == jsFailed and info.error.startsWith(nowhere & ": No file"), info.error

proc marks(jobs: Jobs; dir: string) =
  let path = dir / "mark.sgy"
  let undo = dir / "mark.nif"
  let again = dir / "again.nif"
  proc checkMark(jobs: Jobs; what: string; offset: int) =
    let original = readFile(path)
    let headerEnd = offset + TextHeaderSize
    let whole = original.len <= 2 * QuickSpan
    let expected =
      if whole: xxh64(original.substr(0, offset - 1) & original.substr(headerEnd))
      else: xxh64(original.substr(0, offset - 1) & original.substr(headerEnd, QuickSpan - 1) &
        original.substr(original.len - QuickSpan))
    doAssert markOf(path, offset) == expected, what & ": wrong bytes in the mark"
    doAssert jobs.run(path, undo, survey("C 1 STAMPED")).state == jsDone, what
    let stamped = readFile(path)
    doAssert loadRecord(undo).mark == expected and markOf(path, offset) == expected,
      what & ": after a stamp"
    writeFile(path, original.substr(0, offset + 5) & stamped.substr(offset + 6))
    doAssert readFile(path) notin [original, stamped]
    doAssert markOf(path, offset) == expected, what & ": after a torn write"
    var changes = @[offset + TextHeaderSize, original.high]
    if offset > 0: changes.add 0
    if original.len > 2 * QuickSpan: changes.add [QuickSpan - 1, original.len - QuickSpan]
    for at in changes:
      var other = stamped
      other[at] = chr(ord(other[at]) xor 1)
      writeFile(path, other)
      jobs.notItsFile(undo, path, path = path)
    writeFile(path, stamped)
    doAssert jobs.restore(path, undo).state == jsDone and readFile(path) == original, what
    doAssert markOf(path, offset) == expected, what & ": after an undo"
    doAssert jobs.run(path, again, survey("C 1 AGAIN")).state == jsDone
    doAssert loadRecord(again).mark == expected, what & ": a second record"
    removeFile(undo)
    removeFile(again)

  # Trace blocks of 1,240 bytes: under one span, between one and two, and over two.
  for traces in [1, 80, 200]:
    writeSmall(path, teAscii, @["C 1 OLD"], traces = traces, samples = newSeqWith(250, 1.0'f32))
    jobs.checkMark($traces & " traces", 0)
  doAssert readFile(path).len > 2 * QuickSpan
  block labelAndExtendedHeaders:
    writeSmall(path, teEbcdic, @["C 1 OLD"])
    var bytes = readFile(path)
    doAssert bytes[3505] == '\1' # extended text headers, bytes 3505-3506 counted from 1
    bytes[3505] = '\3'
    for i in 3520..3527: bytes[i] = '\0' # the first trace's place: not told
    let extended = repeat('\x40', 2 * TextHeaderSize)
    writeFile(path, "   1SY".alignLeft(TapeLabelSize) & bytes.substr(0, 3599) & extended &
      bytes.substr(3600))
    var f = openSeismic(path)
    doAssert (f.index.segy.tapeLabel.len, f.extendedTextHeaders.len, f.index.len) ==
      (TapeLabelSize, 3, 1), $f.index.segy.tapeLabel.len & " " & $f.extendedTextHeaders.len &
      " " & $f.index.len
    f.close()
    jobs.checkMark("tape label", TapeLabelSize)

proc cutShort(jobs: Jobs; dir: string) =
  ## An undo whose file loses bytes between the size check and the reads.
  let path = dir / "cut.sgy"
  let undo = dir / "cut.nif"
  writeSmall(path, teAscii, @["C 1 OLD"], traces = 80, samples = newSeqWith(250, 1.0'f32))
  doAssert jobs.run(path, undo, survey("C 1 NEW")).state == jsDone
  let stamped = readFile(path)
  install()
  defer:
    releaseAll()
    setFsHook(nil)
    setIoHook(nil)
  for (reads, left, reason) in [(0, 4000, "whole start"), (1, 70_000, "whole end")]:
    fault(path, fkPermits, {foRead})
    grant(reads)
    let id = jobs.submit(undoSpec(path), undoWork(undo, false))
    doAssert waitUntil(hung() == 1 and permitsLeft() == 0)
    writeFile(path, stamped.substr(0, left - 1))
    grant()
    release(path)
    let info = jobs.finished(id)
    doAssert info.state == jsFailed and reason in info.error and "unchanged" in info.error and
      readFile(path).len == left, "expected " & reason & ", got " & info.error
    writeFile(path, stamped)
  block noRoomForAHeader:
    writeFile(path, stamped.substr(0, 99))
    doAssertRaises IOError:
      discard markOf(path)

proc faults(jobs: Jobs; dir: string) =
  let path = dir / "fault.sgy"
  let record = dir / "fault.nif"
  let t = survey("C 1 NEW {record}")
  writeSmall(path, teAscii, @["C 1 Old"])
  let before = readFile(path)
  install()
  defer:
    releaseAll()
    setFsHook(nil)
    setIoHook(nil)
  block undoFailure:
    doAssert jobs.run(path, record, t).state == jsDone
    let stamped = readFile(path)
    let saved = readFile(record)
    for op in [foRead, foClose]:
      fault(record, fkFail, {op})
      let failed = jobs.restore(path, record)
      releaseAll()
      doAssert failed.state == jsFailed and record in failed.error and
        "cannot read undo record" in failed.error and readFile(path) == stamped and
        readFile(record) == saved, "unnamed record " & $op & " " & failed.error
    doAssert jobs.restore(path, record).state == jsDone and readFile(path) == before
    removeFile(record)
  block writableFirst:
    resetCounts()
    fault(path, fkFail, {foOpen})
    let info = jobs.run(path, record, t)
    doAssert info.state == jsFailed and "unchanged" in info.error and calls(foMapped) == 0 and
      not fileExists(record), "opened values before writer"
    releaseAll()
  for op in [foOpen, foWrite, foClose]:
    fault(record, fkFail, {op})
    let info = jobs.run(path, record, t)
    doAssert info.state == jsFailed and "unchanged" in info.error and record in info.error and
      readFile(path) == before, "record failure " & $op & info.error
    # The failing disk refuses the removal too when it refuses writes.
    doAssert fileExists(record) == (op == foWrite), "record after a failed " & $op
    releaseAll()
    removeFile(record)
  when defined(posix):
    block directorySync:
      fault(dir, fkFail, {foWrite})
      fault(record, fkNone, {foWrite})
      fault(path, fkNone, {foWrite})
      let info = jobs.run(path, record, t)
      doAssert info.state == jsFailed and readFile(path) == before, "directory sync"
      doAssert not fileExists(record), "record left after a failed directory sync"
      releaseAll()
  block shortRead:
    # The first read is the open's look at the file's start; the header's own comes next.
    fault(path, fkPermits, {foRead})
    let id = jobs.submit(stampSpec(path), stampWork(path, t, record, false))
    doAssert waitUntil(hung() == 1)
    grant()
    doAssert waitUntil(permitsLeft() == 0 and hung() == 1)
    writeFile(path, "short")
    grant(10)
    let info = jobs.finished(id)
    releaseAll()
    doAssert info.state == jsFailed and "whole text header" in info.error, "short read"
    writeFile(path, before)
  block changedDuringSync:
    fault(record, fkHang, {foClose})
    let id = jobs.submit(stampSpec(path), stampWork(path, t, record, false))
    doAssert waitUntil(hung() == 1)
    writeFile(path, before & "x")
    release(record)
    let info = jobs.finished(id)
    doAssert info.state == jsFailed and readFile(path) == before & "x", "changed during sync"
    doAssert not fileExists(record), "record left by a stamp that wrote nothing"
    writeFile(path, before)
  for op in [foWrite, foClose]:
    resetCounts()
    fault(path, fkFail, {op})
    let info = jobs.run(path, record, t)
    doAssert info.state == jsFailed and "may be partly changed" in info.error and
      record in info.error and '\n' notin info.error, "write failure " & $op & info.error
    doAssert calls(foWrite, record) == 2, "record sync"
    doAssert (readFile(path) == before) == (op == foWrite), "write outcome"
    releaseAll()
    if op == foClose:
      doAssert calls(foWrite, path) == 2, "header sync"
      let stamped = readFile(path)
      fault(path, fkHang, {foRead})
      let id = jobs.submit(undoSpec(path), undoWork(record, false))
      doAssert waitUntil(hung() == 1)
      doAssert jobs.cancel(id)
      release(path)
      doAssert jobs.finished(id).state == jsCancelled and readFile(path) == stamped, "undo cancel"
    let infoUndo = jobs.restore(path, record)
    doAssert infoUndo.state == jsDone and readFile(path) == before, "failed write recovery"
    doAssert (infoUndo.progress.phase == "nothing to do") == (op == foWrite), "no-op"
    removeFile(record)

proc main*() =
  ## Checks confirmed stamps and whole-header undo under file changes and I/O failures.
  let dir = createTempDir("stamp-", "")
  defer: removeDir(dir)
  let jobs = initJobs()
  defer: jobs.stop()
  refusals(jobs, dir)
  jobs.writeTokens(dir)
  jobs.recordPaths(dir)
  jobs.changes(dir)
  jobs.changedMeanwhile(dir)
  block defaultHeader:
    let path = dir / "output.sgy"
    createDir(dir / "in")
    jobs.writeDefault(dir / "in" / "source.sgy", path, teAscii)
    let t = OutputText(name: "Survey", encoding: teEbcdic,
      lines: @["C 1 {{edits}} and {{line}}", "C 2 {record:5} at {srcPoint}"])
    jobs.checkStamp(path, t, @["C 1 {edits} and {line}", "C 2 00047 at 101"], teAscii)

  block tape:
    let path = dir / "tape.sgy"
    var cards = newSeq[string](40)
    cards[0] = "C 1 SOURCE: tape.sgd"
    cards[38] = "C39 Custom revision"
    cards[39] = "C40 Custom end"
    writeSmall(path, teEbcdic, cards)
    let label = "   1SY".alignLeft(TapeLabelSize)
    writeFile(path, label & readFile(path))
    var t = OutputText(name: "Survey", encoding: teAscii,
      lines: @["C 1 Café {record}", "", "{{reference}}"])
    t.lines.setLen(38)
    t.lines[37] = "C38 Last"
    var expected = @["C 1 Caf\xe9 47", "", "{reference}"]
    expected.setLen(38)
    expected[37] = "C38 Last"
    jobs.checkStamp(path, t, expected, teEbcdic, TapeLabelSize)

  block traceFields:
    const MapText = """
(.nif27)
(vendormap "unit" (version 1) (match (format segy))
  (target (kind traceHeaderBytes) (name standardBytes)
    (field sensorSerial (at 115) (enc u16))
    (field rate (at 117) (enc u16))))
"""
    var reg: VendorRegistry
    reg.addMap(loadVendorMap(MapText))
    let saved = currentVendors()
    publishVendors(reg)
    defer: publishVendors(saved)
    let path = dir / "fields.sgy"
    writeSmall(path, teAscii, @["C 1 Original"])
    jobs.checkStamp(path, survey("C 1 {sensorSerial} {vendor:rate}"), @["C 1 3 2000"], teAscii)

  let plain = dir / "plain.sgy"
  block invalidTemplates:
    let before = readFile(plain)
    let undo = plain & ".undo"
    var long = survey("C 1 First")
    long.lines.setLen(39)
    let label = OutputText(lines: @["0001SYTEST", repeat(' ', 48) & "CX"])
    for (t, reason) in [(long, "38 lines"), (label, "tape label")]:
      let info = jobs.run(plain, undo, t)
      doAssert info.state == jsFailed and reason in info.error, "expected " & reason
      doAssert readFile(plain) == before and not fileExists(undo)
    let info = jobs.run(plain, "", survey("C 1 Stamp"))
    doAssert info.state == jsFailed and "record" in info.error, "used a default record"
    doAssert readFile(plain) == before and not fileExists(plain & ".edits.nif")
  jobs.cancelled(plain)
  jobs.recovery(dir)
  jobs.undoOnce(dir)
  jobs.batch(dir)
  jobs.marks(dir)
  jobs.cutShort(dir)
  jobs.faults(dir)
  when defined(posix):
    jobs.fullRecord(plain)

when isMainModule:
  main()
