## Line counts, field ranges and values for the Columns pane of an SPS preview.

import std/[math, options]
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

const
  UnreadPoints = {pfEasting, pfNorthing}
    ## Point fields without which the reader takes no data line (`SpsPreview.dataLines`).
  NamedRelations = {rfSrcLine, rfSrcPoint, rfRcvLine, rfFromReceiver, rfToReceiver}
    ## Relation fields that may hold any text in Rev 1.0.

func lacksValue(field: SpsPreviewField; name: bool; rev: SpsRevision): bool =
  ## Whether a needed field keeps its line from being a data line, as the reader decides.
  field.value.isNaN and not (rev == sps10 and name and field.text.len > 0)

func unreadField(line: SpsPreviewLine; rev: SpsRevision): string =
  ## Return the first needed field in specification order that keeps `line` from being
  ## a data line. A warning on another field does not count. Return "" when the line has
  ## no such field, as for an unknown record type or binary data.
  result = ""
  for i, field in line.fields:
    if line.kind == slRelation:
      let f = SpsRelationField(i)
      if f in RequiredRelations and field.lacksValue(f in NamedRelations, rev):
        return RelationLabels[f]
    elif SpsPointField(i) in UnreadPoints and field.lacksValue(false, rev):
      return PointLabels[SpsPointField(i)]

func firstUnread(p: SpsPreview): string =
  result = ""
  for line in p.lines:
    if line.verdict == lvUnread:
      result = "line " & $line.number
      let field = line.unreadField(p.revision)
      if field.len > 0: result.add ", " & field
      return

func previewCount*(p: SpsPreview): string =
  ## Say how many record lines (data lines and unread lines) read with these columns.
  ## Warned lines read; dimmed lines are not record lines. When some do not read, name
  ## the first unread file line and the first needed field that keeps it from being
  ## a data line, when it has one. A preview without a data line says so, as the
  ## Import warning does. "Of all" replaces "of the first" when the preview holds the
  ## whole file. When the preview has one record line and it reads, the count
  ## calls it the only or first record line depending on whether the whole file is shown.
  let records = p.dataLines + p.unreadLines
  let verb = if p.unreadLines == 1: " does not" else: " do not"
  if p.dataLines == 0:
    result = "The file has no data line"
    if p.truncated and p.lines.len > 0:
      result.add " in its first " & $p.lines[^1].number & " lines"
    if p.unreadLines > 0:
      let noun = if p.unreadLines == 1: " record line" else: " record lines"
      result.add "; " & $p.unreadLines & noun & verb & " read with these columns (first: " &
        p.firstUnread & ")"
    result.add "."
  elif p.unreadLines == 0:
    if records == 1:
      let scope = if p.truncated: "The first" else: "The only"
      result = scope & " record line reads with these columns."
    elif p.truncated:
      result = "All " & $records & " of the first " & $records &
        " record lines read with these columns."
    else:
      result = "All " & $records & " record lines read with these columns."
  else:
    let scope = if p.truncated: " of the first " else: " of all "
    result = $p.dataLines & scope & $records & " record lines read with these columns; " &
      $p.unreadLines & verb & " (first: " & p.firstUnread & ")."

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
