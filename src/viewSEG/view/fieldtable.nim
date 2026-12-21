## The Columns pane follows the first SPS data record, falling back to the file kind.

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
  case relation*: bool      ## Selects an X/O relation field when true, or an R/S point field.
  of true:
    link*: SpsRelationField ## The X/O field.
  of false:
    point*: SpsPointField   ## The R/S field.

func fieldRows*(p: SpsPreview; kind: FileKind; opts: SpsOptions): seq[FieldRow] =
  ## Return the point or relation fields in specification order for this reading.
  var relation = kind in SpsRelationKinds
  for line in p.lines:
    if line.verdict in {lvData, lvWarned}:
      relation = line.recordType in {'X', 'O'}
      break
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
