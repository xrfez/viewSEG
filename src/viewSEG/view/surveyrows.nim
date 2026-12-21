## File table cells and tooltip summaries for Import survey.
import std/[os, strutils]
from parseSEG/survey/sps import spsAuto
from ../core/join import SurveyHead
import ../core/filekinds
import ../core/app/surveypreview
from ./filetable import sizeText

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
