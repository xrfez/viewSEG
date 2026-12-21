## Line counts, field ranges and values for the Columns pane of an SPS preview.

import std/options
import parseSEG/survey/sps
from ../core/filekinds import FileKind, SpsRelationKinds
from ../core/app/surveycolumns import PointLabels, RelationLabels, RequiredPoints, RequiredRelations

type FieldRow* = object
  ## One field with its chosen and standard one-based inclusive ranges.
  label*: string            ## Name in the Columns pane.
  required*: bool           ## Whether the reader needs this field.
  columns*: Columns         ## Chosen range. A zero first column means the field is omitted.
  specification*: Columns   ## Range specified for the preview's SPS revision.
  valueText*: string        ## Text in the shown field, or a label for an empty value.
  reason*: string           ## The reader's diagnostic for that field, when present.
  case relation*: bool      ## Selects an X/O relation field when true, or an R/S point field.
  of true:
    link*: SpsRelationField ## The X/O field.
  of false:
    point*: SpsPointField   ## The R/S field.

func firstUnread(p: SpsPreview): string =
  result = ""
  for line in p.lines:
    if line.verdict == lvUnread:
      result = "line " & $line.number
      for i, field in line.fields:
        # A blank relation name can fail the read without a field diagnostic.
        let missing = line.kind == slRelation and field.text.len == 0 and
          SpsRelationField(i) in RequiredRelations
        if field.problem.len > 0 or missing:
          let label =
            if line.kind == slRelation: RelationLabels[SpsRelationField(i)]
            else: PointLabels[SpsPointField(i)]
          result.add ", " & label
          break
      break

func previewCount*(p: SpsPreview): string =
  ## Count warned lines as read and skip dimmed lines. Name the first unread
  ## file line and its first problem field in specification order, when present.
  let total = p.dataLines + p.unreadLines
  let scope = " of the first " & $total & " data lines read with these columns"
  if p.unreadLines == 0:
    result = "All " & $total & scope & "."
  else:
    let verb = if p.unreadLines == 1: " does not" else: " do not"
    result = $p.dataLines & scope & "; " & $p.unreadLines & verb &
      " (first: " & p.firstUnread & ")."

func shownLine*(p: SpsPreview; picked: Natural): int =
  ## Return the picked record's index, or the first data record's index.
  ## The pick is a one-based file line number. Return -1 when neither is available.
  result = -1
  for i, line in p.lines:
    if picked > 0 and line.number == picked and line.verdict != lvNone:
      return i
    if result < 0 and line.verdict in {lvData, lvWarned}:
      result = i

func fieldRows*(p: SpsPreview; kind: FileKind; opts: SpsOptions; lineIndex: int;
    relationMap = none(bool)): seq[FieldRow] =
  ## Return fields in specification order, with values from the shown line at `lineIndex`.
  ## Pass -1 when no line is shown. An explicit `relationMap` picks the map to correct.
  let empty = SpsPreviewLine()
  let line {.cursor.} = if lineIndex >= 0: p.lines[lineIndex] else: empty
  let lineMap = case line.recordType
    of 'R', 'S': some(false)
    of 'X', 'O': some(true)
    else: none(bool)
  let relation = relationMap.get(lineMap.get(kind in SpsRelationKinds))
  result = @[]
  if relation:
    let spec = specRelationColumns(p.revision)
    let chosen = opts.relationColumns.get(spec)
    for field in SpsRelationField:
      result.add FieldRow(relation: true, link: field, label: RelationLabels[field],
        required: field in RequiredRelations, columns: chosen[field], specification: spec[field])
  else:
    let spec = specPointColumns(p.revision)
    let chosen = opts.pointColumns.get(spec)
    for field in SpsPointField:
      result.add FieldRow(relation: false, point: field, label: PointLabels[field],
        required: field in RequiredPoints, columns: chosen[field], specification: spec[field])
  if lineMap == some(relation):
    for i, field in line.fields:
      result[i].valueText =
        if field.columns.first == 0: "Omitted"
        elif field.text.len == 0: "Blank"
        else: field.text
      result[i].reason = field.problem

func editedColumns*(current: Columns; first, last: Option[int]): Option[Columns] =
  ## Return the range for a committed endpoint, or `none` when neither box was edited.
  ## Blank (zero) omits the field. Re-entering either endpoint of an omitted field
  ## starts a one-column range.
  let value = first.get(last.get(0))
  if first.isNone and last.isNone:
    result = none(Columns)
  elif value == 0:
    result = some(Columns())
  elif current.first == 0:
    result = some(Columns(first: value, last: value))
  else:
    result = some(Columns(first: first.get(current.first), last: last.get(current.last)))
