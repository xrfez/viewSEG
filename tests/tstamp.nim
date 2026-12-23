## A job that skipped the edit left Output's SOURCE card in place and accepted
## every refusal. Ignoring the editor result reported a short journal write as
## success. Removing the commit check wrote after cancellation. Skipping
## validation wrote invalid templates or the wrong character set. Without the
## requested sensor field the serial was missing. Removing exclusive use or
## the user write flag broke the job contract.
## Values read back out of text cards stamped other text as the file's edits,
## and {file} stamped the file's own name as its source.
import std/[assertions, options, os, sequtils, strutils, tempfiles]
import parseSEG
import viewSEG/core/[edits, jobs, outputjobs, outputtext, stampjobs]
from viewSEG/core/vendormaps import currentVendors, publishVendors
import utils/faultyfs
from utils/waiting import waitUntil

proc finished(jobs: Jobs; id: JobId): JobInfo =
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
  result = jobs.info(id).get

proc writeSmall(path: string; encoding: TextEncoding; cards: seq[string]) =
  var w = openSeismicWriter(path, SegyOutputOptions(textEncoding: encoding, fullText: cards,
    fixCards: false, binaryOverrides: @[headerOverride("binary.lineNumber", 723)]))
  var k = initTraceKeys()
  k.record = 47
  k.srcPoint = 101
  k.channel = 1
  k.intervalUs = 2000
  k.status = tsLive
  k.traceCode = 1
  w.writeTrace(k, [1.0'f32, 2.0, 3.0])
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

proc run(jobs: Jobs; path, journal: string; t: OutputText; opened = false): JobInfo =
  let spec = stampSpec(path)
  doAssert spec.lane == jlBackground and spec.userWrite and spec.exclusive == @[path],
    "stamp needs an exclusive background write"
  result = jobs.finished(jobs.submit(spec, stampWork(path, t, journal, opened)))

proc checkStamp(jobs: Jobs; path: string; t: OutputText; expected: seq[string];
    encoding: TextEncoding; offset = 0) =
  let before = readFile(path)
  let journal = path & ".undo"
  let info = jobs.run(path, journal, t)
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
  doAssert fileExists(journal)
  doAssert not rollbackJournal(path, journal).hasErrors
  doAssert readFile(path) == before, "undo changed the file"
  doAssert not rollbackJournal(path, journal).hasErrors
  doAssert readFile(path) == before

proc survey(line: string): OutputText =
  OutputText(name: "Survey", encoding: teEbcdic, lines: @[line])

proc refusals(jobs: Jobs; dir: string) =
  var failures: seq[string] = @[]
  proc refused(jobs: Jobs; path, line, reason: string; opened = false; journal = "") =
    let undo = if journal.len == 0: path & ".undo" else: journal
    let before = readFile(path)
    let info = jobs.run(path, undo, survey(line), opened)
    doAssert readFile(path) == before, "changed file for " & reason
    doAssert not fileExists(undo), "journal left for " & reason
    if info.state != jsFailed or path notin info.error or reason notin info.error or
        not info.error.endsWith('.') or '\n' in info.error:
      failures.add "expected " & reason & ", got " & $info.state & " " & info.error

  let path = dir / "plain.sgy"
  writeSmall(path, teAscii, @["C 1 Plain"])
  block otherFormat:
    let other = dir / "other.sgy"
    writeFile(other, "This is plain text.")
    jobs.refused(other, "C 1 New", "not a SEG-Y file")
  jobs.refused(path, "C 1 New", "close it first", opened = true)
  jobs.refused(path, "C 1 {vibrator}", "{vibrator} is not in this file")
  jobs.refused(path, "C 1 Café", "ASCII cannot hold")
  jobs.refused(path, "C 1 Plain", "already holds this header")
  jobs.refused(path, "C 1 New", "journal", journal = dir / "missing" / "undo")
  let db = dir / "other.vsdb"
  writeSmall(db, teAscii, @["C 1 DB"])
  jobs.refused(db, "C 1 New", "database file")
  jobs.refused(path, "C 1 New", "database file", journal = dir / "undo.vsdb")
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

proc stalled(jobs: Jobs; path: string; cancel: bool) =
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
  if cancel:
    doAssert jobs.cancel(id)
  else:
    when defined(windows):
      setFilePermissions(path, {fpUserRead})
    else:
      # Even a privileged process cannot reopen the file by its former name.
      moveFile(path, path & ".away")
  release(path)
  let info = jobs.finished(id)
  if cancel:
    doAssert info.state == jsCancelled, "cancel lost before commit"
  else:
    when defined(windows):
      setFilePermissions(path, {fpUserRead, fpUserWrite})
    else:
      moveFile(path & ".away", path)
    doAssert info.state == jsFailed and path in info.error and
      "opened for writing" in info.error, "write-open refusal missing"
  doAssert readFile(path) == before and not fileExists(undo)

when defined(posix):
  from std/posix import RLimit, getrlimit, setrlimit, signal, SIGXFSZ, SIG_IGN, SIG_DFL
  let rlimitFsize {.importc: "RLIMIT_FSIZE", header: "<sys/resource.h>".}: cint

  proc fullJournal(jobs: Jobs; path: string) =
    # Enough for the journal's opening line but not the span reaching card 38.
    let undo = path & ".full"
    let before = readFile(path)
    var t = survey("C 1 Replacement")
    t.lines.setLen(38)
    t.lines[37] = "C38 Last"
    var original: RLimit
    doAssert getrlimit(rlimitFsize, original) == 0
    var limit = original
    limit.rlim_cur = 1024
    signal(SIGXFSZ, SIG_IGN)
    defer: signal(SIGXFSZ, SIG_DFL)
    doAssert setrlimit(rlimitFsize, limit) == 0
    defer: doAssert setrlimit(rlimitFsize, original) == 0
    let info = jobs.run(path, undo, t)
    doAssert readFile(path) == before, "write preceded journal sync"
    doAssert info.state == jsFailed and path in info.error and "journal" in info.error,
      "short journal write reported success"
    doAssert getFileSize(undo) > 0 and "(edit " notin readFile(undo)

proc main*() =
  let dir = createTempDir("stamp-", "")
  defer: removeDir(dir)
  let jobs = initJobs()
  defer: jobs.stop()
  refusals(jobs, dir)
  jobs.writeTokens(dir)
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
    doAssert info.state == jsFailed and "journal" in info.error, "used a default journal"
    doAssert readFile(plain) == before and not fileExists(plain & ".edits.nif")
  jobs.stalled(plain, false)
  jobs.stalled(plain, true)
  when defined(posix):
    jobs.fullJournal(plain)

when isMainModule:
  main()
