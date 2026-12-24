## Reads the cross-reference table, the page tree and each content stream of the report.
## The CSV-only emitter failed "missing PDF header". Reversing the row order failed the CSV
## comparison, and numbering one extra page failed the footer check. Removing the cell width
## limit crossed a margin. Removing the cancellation check finalized a cancelled report.
## Printing "Nothing to show." for an empty table with no filter failed the nothing-missing
## sentence. Hardcoding the File tab's figure lines failed a one-file folder against the
## window. Skipping the width break let a counted-per line cross the margin.
## Skipping part cleanup left a part file after a failed write. Publishing after a
## cancellation at close replaced the old destination.
## Without the initial cancellation check, a cancelled job opened a part file.
## Ignoring the writer's cancellation result prepared a cancelled PDF for publication.
## A refused target, a failed write and a failed close name the destination the user typed;
## naming the part file instead failed the message checks.
## Not covered: the sync of the part file (`fs.syncChecked`). The file hook has no sync
## operation, so removing that call still passes every check here.

import std/[assertions, atomics, monotimes, options, os, strutils, tempfiles, times]
import nimPDFio/[lexer, objects, parser]
from nimDeflate import inflate, isOk
import viewSEG/core/[filesystem, jobs, missingpdf, missingreport]
import viewSEG/core/app/missingpdfexport
import utils/waiting

type
  TextRun = object
    text, font: string
    x, y, size: float64

  Page = object
    width, height: float64
    runs: seq[TextRun]

func number(t: PdfToken): float64 =
  if t.kind == tkInteger: float64(t.intVal) else: t.realVal

func number(o: PdfObject): float64 =
  if o.kind == pkInt: float64(o.intVal) else: o.realVal

proc take(data: openArray[byte]; pos: var int; word: string) =
  let t = nextToken(data, pos)
  doAssert t.kind == tkKeyword and t.text == word, "expected PDF operator " & word

proc textRuns(data: openArray[byte]): seq[TextRun] =
  var pos = 0
  while true:
    let token = nextToken(data, pos)
    if token.kind == tkEof: break
    if token.kind == tkKeyword and token.text == "BT":
      let font = nextToken(data, pos)
      let size = nextToken(data, pos).number()
      take(data, pos, "Tf")
      let x = nextToken(data, pos).number()
      let y = nextToken(data, pos).number()
      take(data, pos, "Td")
      let text = nextToken(data, pos)
      doAssert font.kind == tkName and text.kind == tkString
      take(data, pos, "Tj")
      take(data, pos, "ET")
      result.add TextRun(text: text.text, font: font.text, x: x, y: y, size: size)

proc readObject(data: openArray[byte]; offsets: openArray[int]; obj: PdfRef;
    pos: var int): PdfObject =
  pos = offsets[obj.num]
  doAssert nextToken(data, pos).intVal == obj.num
  doAssert nextToken(data, pos).intVal == int64(obj.gen)
  take(data, pos, "obj")
  result = parseObject(data, pos)

proc readPages(bytes: string): seq[Page] =
  doAssert bytes.startsWith("%PDF-1.7\n"), "missing PDF header"
  doAssert bytes.endsWith("%%EOF\n"), "missing end of PDF"
  let last = bytes.rfind("\nstartxref\n")
  doAssert last >= 0, "missing cross-reference pointer"
  template data: untyped = bytes.toOpenArrayByte(0, bytes.high)
  var pos = last + "\nstartxref\n".len
  pos = int(nextToken(data, pos).intVal)
  take(data, pos, "xref")
  doAssert nextToken(data, pos).intVal == 0
  let entries = int(nextToken(data, pos).intVal)
  var offsets = newSeq[int](entries)
  for i in 0..<entries:
    offsets[i] = int(nextToken(data, pos).intVal)
    discard nextToken(data, pos) # generation
    take(data, pos, if i == 0: "f" else: "n")
  take(data, pos, "trailer")
  let trailer = parseObject(data, pos)
  doAssert trailer.dictVal["Size"].intVal == entries
  let catalog = readObject(data, offsets, trailer.dictVal["Root"].refVal, pos)
  let root = catalog.dictVal["Pages"].refVal
  let count = readObject(data, offsets, root, pos).dictVal["Count"].intVal
  var pending = @[root]
  while pending.len > 0:
    let obj = readObject(data, offsets, pending.pop(), pos)
    let dict = obj.dictVal
    case string(dict["Type"].nameVal)
    of "Pages":
      let kids = dict["Kids"].arrayVal
      for i in countdown(kids.high, 0):
        pending.add kids[i].refVal
    of "Page":
      let box = dict["MediaBox"].arrayVal
      let contents = readObject(data, offsets, dict["Contents"].refVal, pos)
      take(data, pos, "stream")
      doAssert bytes[pos] == '\n'
      inc pos
      let lastByte = pos + int(contents.dictVal["Length"].intVal) - 1
      var page = Page(width: box[2].number(), height: box[3].number())
      if "Filter" in contents.dictVal:
        doAssert string(contents.dictVal["Filter"].nameVal) == "FlateDecode"
        let unpacked = inflate(bytes.toOpenArrayByte(pos, lastByte), 128 * 1024)
        doAssert unpacked.status == isOk
        page.runs = textRuns(unpacked.data)
      else:
        page.runs = textRuns(bytes.toOpenArrayByte(pos, lastByte))
      pos = lastByte + 1
      take(data, pos, "endstream")
      take(data, pos, "endobj")
      result.add page
    else:
      doAssert false, "unexpected PDF page tree object"
  doAssert result.len == count, "page tree count disagrees with its pages"

func right(run: TextRun): float64 =
  run.x + float64(run.text.len) * run.size * 0.6

proc pdf(rows: openArray[StationRow]; side: StationSide; stats: MissingStats;
    project: string; paper = mppLetter; filter = ""; folder = false): string =
  var bytes = ""
  let created = dateTime(2026, mDec, 24, 14, 30, zone = utc())
  proc emit(chunk: string) =
    bytes.add chunk
  let done = writeMissingPdf(rows, side, stats, folder, "Missing traces", project, created,
    emit, paper = paper, filter = filter)
  doAssert done, "export stopped without cancellation"
  result = bytes

func joined(lines: openArray[string]): string =
  for i, line in lines:
    if i > 0: result.add ' '
    result.add line

proc windowFigures(s: MissingStats; folder: bool): seq[string] =
  result = @[countsLine(s, folder)]
  result.add statisticLines(s, folder)

proc figureLines(page: Page; header: string): seq[string] =
  var stop = 0
  while stop < page.runs.len:
    if page.runs[stop].text == header: break
    inc stop
  doAssert stop >= 4, "first page lacks its figures"
  if page.runs[stop - 1].text.startsWith("Filter:"):
    dec stop
  for run in page.runs[3 ..< stop]:
    result.add run.text

proc checkCancellation(stopAfter: int) =
  let rows = newSeq[StationRow](350)
  var chunks = 0
  var checks = 0
  proc emit(chunk: string) =
    doAssert "%%EOF" notin chunk, "cancelled PDF was finalized"
    inc chunks
  proc cancelled(): bool =
    inc checks
    result = chunks == stopAfter
  let done = writeMissingPdf(rows, ssReceivers, MissingStats(), false, "Missing traces",
    "Synthetic", dateTime(2026, mDec, 24, zone = utc()), emit, cancelled = cancelled)
  doAssert not done and chunks == stopAfter and checks == stopAfter + 1,
    "cancellation did not stop at a page boundary"

proc checkSinglePage*(bytes, noun: string; width, height: float64;
    rows: seq[string]; filter = ""; empty = "") =
  ## Checks the PDF saved by the window against the displayed single-page table.
  let pages = readPages(bytes)
  doAssert pages.len == 1
  let page = pages[0]
  doAssert abs(page.width - width) < 0.01 and abs(page.height - height) < 0.01,
    "export used the wrong paper size"
  var runs: seq[string] = @[]
  var filters: seq[string] = @[]
  for run in page.runs:
    runs.add run.text
    if run.text.startsWith("Filter: "): filters.add run.text
  let header = runs.find(noun & " line")
  doAssert header >= 0, "export used the wrong station side: " & $runs
  doAssert runs[header + 1..header + 2] == @[noun & " point", "Missing"]
  doAssert filters == (if filter.len == 0: @[] else: @["Filter: " & filter]),
    "PDF filter differs from the rows it hid"
  var expected: seq[string] = @[]
  for row in rows: expected.add row.split(' ')
  if empty.len > 0: expected.add empty
  doAssert runs[header + 3..^2] == expected, "PDF rows differ from the window: " & $runs

var closedPart: Atomic[bool]
var diskFailureArmed: Atomic[bool]
var allowRename: Gate
var writingPart: Atomic[bool]
var allowWrite: Gate
var exportReady: Gate
var openedPart: Atomic[bool]

proc isPart(path: string): bool =
  ## The temporary file `writePdfFile` makes beside a PDF: `<name>.pdf.<process id>.tmp`.
  ".pdf." in path and path.endsWith(".tmp")

proc pauseAfterClose(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foClose and isPart(path):
    closedPart.store(true)
    if not waitUntil(allowRename.isOpen):
      raise newException(OSError, "the PDF close gate did not open")

proc submitPdf(queue: Jobs; dest: string; rowCount = 1): JobId =
  queue.submit(JobSpec(title: "Export missing traces PDF", lane: jlBackground),
    proc (ctx: JobContext) =
    var rows = newSeq[StationRow](rowCount)
    for i in 0..<rows.len:
      rows[i] = StationRow(line: 10, point: float64(i + 4), missing: 1)
    ctx.writePdfFile(dest, rows, MissingStats(), false, "Synthetic", mppLetter, ""))

proc finished(queue: Jobs; id: JobId): JobInfo =
  doAssert waitUntil(queue.info(id).get.state notin {jsQueued, jsRunning}),
    "the PDF export did not finish"
  result = queue.info(id).get

proc checkFilePublication() =
  let folder = createTempDir("viewseg-pdf-", "")
  defer: removeDir(folder)
  let queue = initJobs()
  defer: queue.stop()
  let existing = folder / "existing.pdf"
  let kept = "old report"
  writeFile(existing, kept)

  block diskFull:
    setFsHook(proc (op: FsOp; path: string) =
      if op == foWrite and isPart(path) and diskFailureArmed.exchange(false):
        raise newException(OSError, "disk full"))
    defer: setFsHook(nil)
    for path in [folder / "new.pdf", existing]:
      diskFailureArmed.store(true)
      let info = queue.finished(queue.submitPdf(path))
      doAssert info.state == jsFailed and "disk full" in info.error, info.error
      doAssert info.error.startsWith("cannot write " & path & ": "), info.error
      doAssert readFile(existing) == kept, "a failed export replaced the old PDF"
      doAssert not fileExists(folder / "new.pdf"), "a failed export published a PDF"
      for file in walkFiles(folder / "*"):
        doAssert file == existing, "a failed export left a part file"

  block unwritableDestination:
    let blocker = folder / "ordinary-file"
    writeFile(blocker, "ordinary file")
    let dest = blocker / "new.pdf"
    let info = queue.finished(queue.submitPdf(dest))
    doAssert info.state == jsFailed
    doAssert info.error.startsWith("cannot write " & dest & ": "), info.error
    doAssert not fileExists(dest) and readFile(blocker) == "ordinary file"

  block renameRefused:
    setFsHook(proc (op: FsOp; path: string) =
      if op == foWrite and path.endsWith("existing.pdf"):
        raise newException(OSError, "destination access denied"))
    defer: setFsHook(nil)
    let info = queue.finished(queue.submitPdf(existing))
    doAssert info.state == jsFailed and "destination access denied" in info.error, info.error
    doAssert readFile(existing) == kept, "a refused rename replaced the old PDF"
    for file in walkFiles(folder / "*.pdf.*.tmp"):
      doAssert false, "a refused rename left a part file: " & file

  block cancelledBeforeOpen:
    exportReady.close()
    allowWrite.close()
    openedPart.store(false)
    setFsHook(proc (op: FsOp; path: string) =
      if op == foOpen and isPart(path): openedPart.store(true))
    defer:
      allowWrite.open()
      setFsHook(nil)
    let id = queue.submit(JobSpec(title: "Export missing traces PDF", lane: jlBackground),
      proc (ctx: JobContext) =
      exportReady.open()
      if not waitUntil(allowWrite.isOpen):
        raise newException(IOError, "the PDF start gate did not open")
      ctx.writePdfFile(existing, @[], MissingStats(), false, "Synthetic", mppLetter, ""))
    doAssert waitUntil(exportReady.isOpen)
    doAssert queue.cancel(id)
    allowWrite.open()
    doAssert queue.finished(id).state == jsCancelled
    doAssert not openedPart.load(), "a cancelled export created a part file"

  block cancelledWhileWriting:
    allowWrite.close()
    writingPart.store(false)
    closedPart.store(false)
    setFsHook(proc (op: FsOp; path: string) =
      if isPart(path):
        if op == foClose: closedPart.store(true)
        if op == foWrite and not writingPart.exchange(true):
          if not waitUntil(allowWrite.isOpen):
            raise newException(OSError, "the PDF write gate did not open"))
    defer:
      allowWrite.open()
      setFsHook(nil)
    let id = queue.submitPdf(existing, 1000)
    doAssert waitUntil(writingPart.load())
    doAssert queue.cancel(id)
    allowWrite.open()
    doAssert queue.finished(id).state == jsCancelled
    doAssert not closedPart.load(), "a cancelled PDF was prepared for publication"

  block cancelledAfterClose:
    allowRename.close()
    closedPart.store(false)
    setFsHook(pauseAfterClose)
    defer:
      allowRename.open()
      setFsHook(nil)
    let id = queue.submitPdf(existing)
    doAssert waitUntil(closedPart.load()), "the export never reached close"
    doAssert readFile(existing) == kept, "PDF was published before it was closed"
    doAssert queue.cancel(id)
    allowRename.open()
    let info = queue.finished(id)
    doAssert readFile(existing) == kept, "a cancelled export replaced the old PDF"
    doAssert info.state == jsCancelled
    for file in walkFiles(folder / "*.pdf.*.tmp"):
      doAssert false, "a cancelled export left a part file: " & file

  block closeRefused:
    setFsHook(proc (op: FsOp; path: string) =
      if op == foClose and isPart(path): raise newException(OSError, "close refused"))
    defer: setFsHook(nil)
    let info = queue.finished(queue.submitPdf(existing))
    doAssert info.state == jsFailed, info.error
    doAssert info.error.startsWith("cannot write " & existing & ": "), info.error
    doAssert "close refused" in info.error, info.error
    doAssert readFile(existing) == kept, "a refused close replaced the old PDF"
    for file in walkFiles(folder / "*.pdf.*.tmp"):
      doAssert false, "a refused close left a part file: " & file

  block millionRows:
    let dest = folder / "million.pdf"
    let id = queue.submit(JobSpec(title: "Export missing traces PDF", lane: jlBackground),
      proc (ctx: JobContext) =
      var rows = newSeq[StationRow](1_000_000)
      for i in 0..<rows.len:
        rows[i] = StationRow(line: 10, point: float64(i + 1), missing: 1)
      ctx.writePdfFile(dest, rows, MissingStats(), true, "Synthetic", mppLetter, ""))
    let info = queue.finished(id)
    doAssert info.state == jsDone, info.error
    let bytes = readFile(dest)
    doAssert bytes.startsWith("%PDF-1.7\n") and bytes.endsWith("%%EOF\n")
    doAssert bytes.rfind("\nstartxref\n") > 0

proc main*() =
  ## Checks the PDF's pages, figures, station rows and cancellation.
  checkFilePublication()
  block paginated:
    var rows: seq[StationRow] = @[]
    for i in 0..<267:
      rows.add StationRow(line: -1_000_000_000.0 - float64(i),
        point: 2_000_000_000.0 + float64(i), missing: i + 1)
    rows[0] = StationRow(line: -1.234567890123456e200, point: 2.345678901234567e-200,
      missing: high(int))
    let created = dateTime(2026, mDec, 24, 14, 30, zone = utc())
    for paper in [mppLetter, mppA4]:
      let side = if paper == mppLetter: ssReceivers else: ssSources
      let stats = MissingStats(side: side, derived: side == ssSources, files: 9, records: 19,
        inTemplate: 913, found: 800, missing: 311, percentMissing: 34.06,
        expectedInRecords: 1234, presentInRecords: 834, missingInRecords: 400,
        percentMissingInRecords: 32.41)
      let expected = stationsCsv(rows, side).splitLines()
      let noun = if side == ssReceivers: "Receiver" else: "Source"
      var bytes = ""
      var chunks = 0
      proc emit(chunk: string) =
        inc chunks
        doAssert (if chunk.startsWith("%PDF-"): bytes.len == 0 else: bytes.len > 0)
        let final = chunk.endsWith("%%EOF\n")
        doAssert chunk.count("/Type/Page/MediaBox") == (if final: 0 else: 1),
          "expected one page per output chunk"
        bytes.add chunk
      let done = writeMissingPdf(rows, side, stats, true, "Missing traces",
        "Synthetic (north) Δ", created, emit, paper = paper, filter = "100")
      doAssert done
      let pages = readPages(bytes)
      doAssert pages.len == 3, "expected three pages"
      doAssert chunks == pages.len + 1, "expected one chunk per page and a trailer"
      var row = 1
      for i, page in pages:
        if paper == mppLetter:
          doAssert page.width == 612 and page.height == 792
        else:
          doAssert abs(page.width - 595.28) < 0.01 and abs(page.height - 841.89) < 0.01
        const Epsilon = 0.001
        var at = 0
        let footer = page.runs[^1]
        doAssert footer.text == "Page " & $(i + 1) & " of " & $pages.len,
          "footer disagrees with page tree"
        for run in page.runs:
          doAssert run.font in ["Courier", "Courier-Bold"]
          doAssert run.x >= 36 - Epsilon and run.right() <= page.width - 36 + Epsilon,
            "text crosses a page margin: " & run.text
          doAssert run.y - run.size * 0.25 >= 36 - Epsilon and
            run.y + run.size * 0.8 <= page.height - 36 + Epsilon,
            "text crosses a vertical margin: " & run.text
        if i == 0:
          while at < page.runs.len:
            if page.runs[at].text == noun & " line": break
            inc at
          doAssert page.runs[0].text == "Missing traces"
          doAssert page.runs[1].text == "Project: Synthetic (north) ?"
          doAssert page.runs[2].text == "Made: 2026-12-24 14:30:00 " & created.format("zzz")
          doAssert page.runs[at - 1].text == "Filter: 100"
          let figures = figureLines(page, noun & " line")
          doAssert joined(figures) == joined(windowFigures(stats, true)),
            "PDF figures differ from the window: " & joined(figures)
          doAssert page.runs[^2].text == "1 character replaced with ?.",
            "the replacement note belongs in the first-page footer"
          doAssert page.runs[at].y + 16 < page.runs[at - 1].y,
            "the first table header overlaps the figures"
        let tableEnd = page.runs.high - (if i == 0: 1 else: 0)
        var groups = 0
        var previousGroup = 36.0
        while at < tableEnd:
          let headers = page.runs[at..at + 2]
          inc groups
          inc at, 3
          doAssert headers[0].text == noun & " line" and headers[1].text == noun & " point" and
            headers[2].text == "Missing", "missing repeated column headers"
          var previousY = headers[0].y
          while at < tableEnd:
            if page.runs[at].text == noun & " line": break
            doAssert at + 2 < tableEnd, "unexpected text after station rows: " & page.runs[at].text
            let cells = page.runs[at..at + 2]
            doAssert row < expected.high, "PDF has extra station rows"
            doAssert cells[0].text & "," & cells[1].text & "," & cells[2].text == expected[row],
              "PDF station rows differ from CSV order or values"
            for col, cell in cells:
              let left = if col == 0: previousGroup else: headers[col - 1].right()
              doAssert cell.x > left + 1, "station crosses into the preceding column"
              doAssert abs(cell.right() - headers[col].right()) < Epsilon,
                "station value is not right-aligned with its header"
              doAssert cell.y == cells[0].y and cell.y < previousY and cell.y >= footer.y + 15,
                "station rows overlap or reach the footer"
            previousY = cells[0].y
            inc row
            inc at, 3
          previousGroup = headers[2].right()
        if i < pages.high:
          doAssert groups >= 2, "a full page does not use multiple table columns"
      doAssert row == expected.high, "PDF omitted station rows"

  block characters:
    let project = "Café (west)\\雪" & repeat("é", 140) & "😀 (east)\xE2XY"
    let pages = readPages(pdf([], ssReceivers, MissingStats(), project, filter = "北"))
    let runs = pages[0].runs
    doAssert runs[1].text.startsWith("Project: Caf\xE9 (west)\\?") and
      runs[1].text.endsWith("? (east)?XY") and "..." in runs[1].text,
      "project name was not shortened in the middle with replacements"
    doAssert runs[1].right() <= pages[0].width - 36 + 0.001, "project name crosses the margin"
    doAssert runs[^2].text == "4 characters replaced with ?.",
      "wrong replacement count or placement"

  block file_tab:
    let stats = MissingStats(side: ssSources, files: 1, records: 1)
    let pages = readPages(pdf([], ssSources, stats, "Synthetic"))
    doAssert pages.len == 1, "an empty report should have one page"
    doAssert pages[0].width == 612 and pages[0].height == 792, "the default paper is Letter"
    let runs = pages[0].runs
    let header = "Source line"
    doAssert figureLines(pages[0], header) == windowFigures(stats, false),
      "File tab figures differ from the window: " & $figureLines(pages[0], header)
    doAssert runs[^2].text == NothingMissing, "empty report lacks its empty message"
    doAssert runs[^5].text == header, "the empty report lacks its table header"
    doAssert runs[^1].text == "Page 1 of 1"
    for run in runs:
      doAssert "Counted per" notin run.text, "one record shows the per-record block"
      doAssert not run.text.startsWith("Filter:"), "empty filter was printed"
      doAssert "replaced" notin run.text, "zero replacements were printed"
      doAssert run.text != NoRows, "an unfiltered empty table uses the filter sentence"

  block folder_one_file:
    let stats = MissingStats(side: ssReceivers, files: 1, records: 1, inTemplate: 4, found: 4)
    let pages = readPages(pdf([], ssReceivers, stats, "Synthetic", folder = true))
    let header = "Receiver line"
    doAssert figureLines(pages[0], header) == windowFigures(stats, true),
      "one-file folder figures differ from the window: " & $figureLines(pages[0], header)
    doAssert pages[0].runs[^2].text == NothingMissing, "empty report lacks its empty message"
    for run in pages[0].runs:
      doAssert "the file:" notin run.text, "a one-file folder says the file"
      doAssert "Counted per" notin run.text, "one record shows the per-record block"

  block filtered_empty:
    let stats = MissingStats(side: ssReceivers, files: 2, records: 3)
    let pages = readPages(pdf([], ssReceivers, stats, "Synthetic", folder = true, filter = "100"))
    let header = "Receiver line"
    doAssert figureLines(pages[0], header) == windowFigures(stats, true) or
      joined(figureLines(pages[0], header)) == joined(windowFigures(stats, true)),
      "filtered folder figures differ from the window"
    doAssert pages[0].runs[^2].text == NoRows, "a filter that hid every row lacks its sentence"
    for run in pages[0].runs:
      doAssert run.text != NothingMissing, "a filter that hid every row says nothing is missing"

  block cancelled:
    checkCancellation(0)
    checkCancellation(1)

when isMainModule:
  main()
