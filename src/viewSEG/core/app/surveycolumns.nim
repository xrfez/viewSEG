## SPS field names and the ranges the reader requires for a record.

import parseSEG/survey/sps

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
  RequiredPoints* = required(SpsPointField) ## Point fields the reader cannot omit.
  RequiredRelations* = required(SpsRelationField) ## Relation fields the reader cannot omit.
