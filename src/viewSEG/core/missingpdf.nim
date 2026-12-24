## Streams the Missing traces table and its figures as a printable PDF.

import std/[strutils, times, unicode]
import nimPDFio
import ./missingreport
from ./records import stationNumber

type
  MissingPdfPaper* = enum
    ## Paper size for a portrait Missing traces PDF.
    mppLetter ## US Letter (8.5 × 11 inches).
    mppA4     ## A4 (210 × 297 mm).

const
  PaperSizes = [mppLetter: PageSize(width: 612, height: 792),
    mppA4: PageSize(width: 595.28, height: 841.89)]
  Margin = 36.0
  FooterY = 40.0
  LastRowY = 60.0
  RowStep = 13.0
  HeaderGap = 18.0
  BodySize = 10.0
  TitleSize = 18.0
  TableSize = 9.0
  Columns = 2
  Gutter = 16.0
  CellGap = 7.0
  ProjectLabel = "Project: "
  FilterLabel = "Filter: "

proc printable(text: string; replaced: var int): string =
  result = newStringOfCap(text.len)
  var i = 0
  while i < text.len:
    var step = text.runeLenAt(i)
    let glyph = text.substr(i, i + step - 1)
    var supported = false
    try:
      supported = sfCourier.firstUnencodable(glyph) < 0
    except PdfValueError:
      # A malformed byte can precede a valid character.
      step = 1
    if supported:
      result.add glyph
    else:
      result.add '?'
      inc replaced
    inc i, step

func shortened(text: string; font: StandardFont; size, width: float64): string =
  let capacity = int(width / font.textWidth(size, "0"))
  if text.runeLen() > capacity:
    let head = (capacity - 3) div 2
    let tail = capacity - 3 - head
    result = text.runeSubStr(0, head) & "..." & text.runeSubStr(-tail)
  else:
    result = text

func plural(noun: string; count: int): string =
  noun & (if count == 1: "" else: "s")

func fittedLines(text: string; font: StandardFont; size, width: float64): seq[string] =
  if font.textWidth(size, text) <= width:
    result = @[text]
  else:
    var line = ""
    for word in text.split(' '):
      let piece = if font.textWidth(size, word) <= width: word
        else: shortened(word, font, size, width)
      let next = if line.len == 0: piece else: line & " " & piece
      if font.textWidth(size, next) <= width:
        line = next
      else:
        if line.len > 0:
          result.add line
        line = piece
    if line.len > 0:
      result.add line

proc rightText(c: var Content; left, right, y: float64; font: StandardFont; value: string) =
  let width = font.textWidth(TableSize, value)
  let fitted = min(width, right - left)
  c.text(right - fitted, y, font, TableSize * fitted / width, value)

func rowsPerColumn(headerY: float64): int =
  int((headerY - HeaderGap - LastRowY) / RowStep) + 1

proc table(c: var Content; rows: openArray[StationRow]; start, count: int;
    side: StationSide; width, headerY: float64; perColumn: int; empty: string) =
  let station = side.stationNoun
  let headers = [station & " line", station & " point", "Missing"]
  let groupWidth = (width - Gutter) / float64(Columns)
  let edges = [0.0, 78.0, 164.0, groupWidth - CellGap]
  let groups = max(1, (count + perColumn - 1) div perColumn)
  for group in 0..<groups:
    let x = Margin + float64(group) * (groupWidth + Gutter)
    c.fillRect(x, headerY - 5, groupWidth, 17, grey(0.92))
    for col, label in headers:
      c.rightText(x + edges[col] + CellGap, x + edges[col + 1], headerY, sfCourierBold, label)
    let groupStart = group * perColumn
    let groupCount = min(perColumn, count - groupStart)
    for row in 0..<groupCount:
      let r = rows[start + groupStart + row]
      let y = headerY - HeaderGap - float64(row) * RowStep
      let values = [stationNumber(r.line), stationNumber(r.point), $r.missing]
      for col, value in values:
        c.rightText(x + edges[col] + CellGap, x + edges[col + 1], y, sfCourier, value)
  if count == 0:
    c.text(Margin, headerY - HeaderGap, sfCourier, BodySize, empty)

proc neverCancelled(): bool {.raises: [].} = false

proc writeMissingPdf*(rows: openArray[StationRow]; side: StationSide; stats: MissingStats;
    folder: bool; title, project: string; created: DateTime;
    emit: proc (chunk: string) {.gcsafe.}; paper = mppLetter; filter = "";
    cancelled: proc (): bool {.gcsafe, raises: [].} = neverCancelled): bool =
  ## Sends PDF bytes to `emit` once per page, then once for the trailer.
  ## Pass filtered rows in display order and the figures for the whole result.
  ## `folder` is the window's Folder tab: false is the File tab. Figure lines are
  ## `countsLine` and `statisticLines` for that tab. Pass the filter text only when
  ## it narrowed the rows. No row and no filter says `NothingMissing`; a filter that
  ## left no row says `NoRows`. Use an initialized creation time.
  ## The title and column headings use Courier-Bold. Other text uses Courier, with unsupported
  ## characters and malformed bytes replaced with question marks and counted before
  ## shortening. Checks `cancelled` before each page. Returns false on cancellation,
  ## leaving any emitted bytes incomplete. Errors from the writer and `emit` propagate.
  let size = PaperSizes[paper]
  let width = size.width - 2 * Margin
  var replaced = 0
  let heading = shortened(printable(title, replaced), sfCourierBold, TitleSize, width)
  let name = shortened(ProjectLabel & printable(project, replaced), sfCourier, BodySize, width)
  var details = @[name, "Made: " & created.format("yyyy-MM-dd HH:mm:ss zzz")]
  for line in fittedLines(countsLine(stats, folder), sfCourier, BodySize, width):
    details.add line
  for line in statisticLines(stats, folder):
    for fitted in fittedLines(line, sfCourier, BodySize, width):
      details.add fitted
  if filter.len > 0:
    details.add shortened(FilterLabel & printable(filter, replaced), sfCourier, BodySize, width)
  let empty = if rows.len == 0 and filter.len == 0: NothingMissing else: NoRows
  let firstHeader = size.height - 83 - RowStep * float64(details.len)
  let otherHeader = size.height - 52
  let pageCapacity = Columns * rowsPerColumn(otherHeader)
  # Count the row slots occupied by the first-page figures before rounding up.
  let reservedSlots = pageCapacity - Columns * rowsPerColumn(firstHeader)
  let pageCount = 1 + (rows.len + reservedSlots - 1) div pageCapacity
  var doc = initPdfDocument(heading, creationDate = created)
  var start = 0
  for page in 1..pageCount:
    if cancelled():
      return false
    var c: Content
    let headerY = if page == 1: firstHeader else: otherHeader
    let perColumn = rowsPerColumn(headerY)
    if page == 1:
      c.text(Margin, size.height - 52, sfCourierBold, TitleSize, heading)
      for i, line in details:
        c.text(Margin, size.height - 72 - float64(i) * RowStep, sfCourier, BodySize, line)
    let count = min(rows.len - start, perColumn * Columns)
    c.table(rows, start, count, side, width, headerY, perColumn, empty)
    if page == 1 and replaced > 0:
      c.text(Margin, FooterY, sfCourier, TableSize,
        $replaced & " " & plural("character", replaced) & " replaced with ?.")
    c.rightText(Margin, size.width - Margin, FooterY, sfCourier,
      "Page " & $page & " of " & $pageCount)
    doc.addPage(size, c)
    emit(doc.take())
    inc start, count
  doc.finish()
  emit(doc.take())
  result = true
