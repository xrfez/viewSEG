## SPS field names and the ranges the reader requires for a record.

import parseSEG/survey/sps
from ../filekinds import FileKind, fkP1

const
  PointLabels* = [pfLine: "Line", pfPoint: "Point", pfIndex: "Index", pfCode: "Code",
    pfStatic: "Static correction", pfDepth: "Point depth", pfDatum: "Seismic datum",
    pfUphole: "Uphole time", pfWater: "Water depth", pfEasting: "Easting",
    pfNorthing: "Northing", pfElevation: "Elevation", pfDay: "Day of year", pfTime: "Time"]
    ## Labels in R and S record order.
  RelationLabels* = [rfTape: "Field tape", rfRecord: "Field record",
    rfRecordIncrement: "Record increment", rfInstrument: "Instrument code",
    rfSrcLine: "Source line", rfSrcPoint: "Source point", rfSrcIndex: "Source index",
    rfFromChannel: "From channel", rfToChannel: "To channel",
    rfChannelIncrement: "Channel increment",
    rfRcvLine: "Receiver line", rfFromReceiver: "From receiver", rfToReceiver: "To receiver",
    rfRcvIndex: "Receiver index"]
    ## Labels in X and O record order.

func required[F: enum](fields: typedesc[F]): set[F] =
  result = {}
  for field in F:
    when F is SpsPointField:
      var columns = specPointColumns(sps21)
    else:
      var columns = specRelationColumns(sps21)
    columns[field] = Columns()
    if columns.check.len > 0: result.incl field

const
  RequiredPoints* = required(SpsPointField)       ## Point fields the reader cannot omit.
  RequiredRelations* = required(SpsRelationField) ## Relation fields the reader cannot omit.

func label(name: string): string =
  result = name
  for field in SpsPointField:
    if $field == name:
      return PointLabels[field]
  for field in SpsRelationField:
    if $field == name:
      return RelationLabels[field]

func sentence(p: ColumnProblem; readAs: SpsReadAs): string =
  let name = label(p.field)
  let span = name & " (" & $p.columns & ")"
  case p.kind
  of cpOverlap:
    result = span & " and " & label(p.other) & " (" & $p.otherColumns & ") overlap"
  of cpMissing:
    result = name & " has no columns"
  of cpInverted:
    result = name & ": from " & $p.columns.first & " is after to " & $p.columns.last
  of cpOutside:
    let first = if readAs == sraLetter: 2 else: 1
    result = span & " must be within columns " & $first & "-" & $SpsRecordColumns
  of cpWidth:
    let width = if p.field == $pfTime: "6 columns (hhmmss)" else: "1 column"
    result = span & " must be " & width

func columnProblem*(kind: FileKind; issues: seq[ColumnProblem]; readAs: SpsReadAs): string =
  ## Give the first unreadable range in the Columns pane's words, or an empty string.
  ## SEG P1 uses fixed columns.
  result = ""
  if kind != fkP1:
    if issues.len > 0:
      result = sentence(issues[0], readAs)
