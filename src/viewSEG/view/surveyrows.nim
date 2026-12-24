## File selection, table cells and tooltip summaries for Import survey.
import std/[os, strutils, tables]
from parseSEG/survey/sps import spsAuto, SpsReadAs, sraRelation, sraLetter
from ../core/join import SurveyHead
import ../core/filekinds
import ../core/app/surveypreview
from ./filetable import sizeText

type
  RowReading* = object
    ## A file's current kind and effective Read as choice, including saved choices.
    path*: string
    kind*: FileKind
    readAs*: SpsReadAs

  Tick = object
    off: bool
    order: int
    reading: SpsReadAs
    seen: bool

  SurveyTicks* = object
    ## Inclusion by path, independent of display order and header completion order.
    files: Table[string, Tick]
    serial: int
    left: seq[string]
    notice: string

func notice*(ticks: SurveyTicks): lent string {.inline.} =
  ## The latest automatic change, empty after the next row edit.
  ticks.notice

func included*(ticks: SurveyTicks; path: string): bool {.inline.} =
  ## New rows start ticked.
  not ticks.files.getOrDefault(path).off

proc setIncluded*(ticks: var SurveyTicks; path: string; on: bool) =
  ## Record a checkbox change or an offered path in the user's order.
  inc ticks.serial
  ticks.files[path] = Tick(off: not on, order: ticks.serial)
  ticks.notice = ""
  ticks.left.setLen(0)

proc resolve*(ticks: var SurveyTicks; rows: seq[RowReading]) =
  ## Keep the last chosen X ticked. Reopened rows start in display order.
  var previous = move(ticks.files)
  var candidates: seq[string] = @[]
  var kept = ""
  var latest = 0
  for row in rows:
    var tick: Tick
    discard previous.pop(row.path, tick)
    if tick.seen and tick.reading != row.readAs:
      inc ticks.serial
      tick.order = ticks.serial
      ticks.left.setLen(0)
      ticks.notice = ""
    tick.seen = true
    tick.reading = row.readAs
    ticks.files[row.path] = tick
    let kind = if row.kind == fkUnknown: row.path.namedKind else: row.kind
    let isX = case row.readAs
      of sraLetter: kind == fkSpsRelation
      of sraRelation: fkSpsReceiverRelation notin [kind, row.path.namedKind]
      else: false
    if isX and not tick.off:
      candidates.add row.path
      if tick.order >= latest:
        latest = tick.order
        kept = row.path
  if previous.len > 0:
    ticks.left.setLen(0)
    ticks.notice = ""
  for path in candidates:
    if path != kept:
      ticks.files[path].off = true
      ticks.left.add path.extractFilename
  if candidates.len > 1:
    ticks.notice = "Kept " & kept.extractFilename & " ticked. Unticked " &
      ticks.left.join(", ") & "."

type SurveyRowCells* = object
  ## One survey file's display cells. Empty strings leave a cell blank.
  name*: string     ## Filename without its directory.
  kind*: string     ## Survey file type, or "reading..." while the header is pending.
  revision*: string ## SPS revision and how it was chosen.
  count*: string    ## Loaded points and relations, or the size of an added file.
  columns*: string  ## Specification, count of changed fields, or reading problem.
  unread*: string   ## Number of unread lines in the SPS preview.
  notice*: string   ## Filename and record-letter mismatch, if any.

func surveyKindLabel*(kind: FileKind): string =
  ## Return the file kind as shown in Import survey.
  case kind
  of fkP1: "SEG P1"
  else: $kind

func fileCells*(row: SurveyHead; loaded: string; summary: PreviewSummary;
    columnProblem = ""): SurveyRowCells =
  ## Format the file's identity, count or size, and current reading.
  ## A read or range problem takes the place of the preview's SPS verdict.
  let kind = if row.done: row.kind.surveyKindLabel else: "reading..."
  result = SurveyRowCells(name: row.file.path.extractFilename, kind: kind)
  if loaded.len > 0:
    result.count = loaded & " loaded"
  elif row.size >= 0:
    result.count = sizeText(row.size)
  if columnProblem.len > 0:
    result.columns = columnProblem
  elif summary.problem.len > 0:
    result.columns = summary.problem
  elif summary.revision != spsAuto:
    let origin =
      if summary.fixed: "saved"
      elif summary.revisionDeclared: "says H00"
      else: "detected"
    result.revision = "SPS " & $summary.revision & " (" & origin & ")"
    result.columns = if summary.changed == 0: "specification"
      else: "CHANGED (" & $summary.changed & ")"
    result.unread = $summary.unread
    let named = row.file.path.namedKind
    var counts: seq[string] = @[]
    var differs = false
    for (kind, letter) in [(fkSpsReceiver, 'R'), (fkSpsSource, 'S'), (fkSpsRelation, 'X'),
        (fkSpsReceiverRelation, 'O')]:
      let count = summary.records(kind)
      if count > 0:
        counts.add $letter & " " & $count
        differs = differs or (named != fkUnknown and kind != named)
    if differs:
      result.notice = "The filename and preview records differ (" & counts.join(", ") & ")."

func details*(cells: SurveyRowCells): string =
  ## Join the reading cells for a tooltip, with the count or size first.
  var parts: seq[string] = @[]
  let columns = if cells.revision.len > 0: "columns: " & cells.columns else: cells.columns
  let unread = if cells.unread.len > 0: "unread in preview: " & cells.unread else: ""
  for cell in [cells.count, cells.revision, columns, unread, cells.notice]:
    if cell.len > 0:
      parts.add cell
  result = parts.join("   ")

func details*(row: SurveyHead; loaded: string; summary: PreviewSummary;
    columnProblem = ""): string {.inline.} =
  ## Join the file's count or size and reading details for a tooltip.
  row.fileCells(loaded, summary, columnProblem).details
