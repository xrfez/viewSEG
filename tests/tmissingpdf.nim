## Reads the cross-reference table, the page tree and each content stream of the report.
## The CSV-only emitter failed "missing PDF header". Reversing the row order failed the CSV
## comparison, and numbering one extra page failed the footer check. Removing the cell width
## limit crossed a margin. Removing the cancellation check finalized a cancelled report.
## Printing "Nothing to show." for an empty table with no filter failed the nothing-missing
## sentence. Hardcoding the File tab's figure lines failed a one-file folder against the
## window. Skipping the width break let a counted-per line cross the margin.

import std/[assertions, strutils, times]
import nimPDFio/[lexer, objects, parser]
from nimDeflate import inflate, isOk
import viewSEG/core/[missingpdf, missingreport]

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
  while stop < page.runs.len and page.runs[stop].text != header:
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

proc main*() =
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
          while at < page.runs.len and page.runs[at].text != noun & " line":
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
          while at < tableEnd and page.runs[at].text != noun & " line":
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
