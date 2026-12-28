## SEG-Y measurement system for Output and Slice. The label follows Import's units.
## Coordinates stay as recorded or supplied by the survey.

import std/options
import parseSEG
import ./[filesystem, join]
from ./session import FileCrs, lengthUnitOf

type WrittenUnit* = object
  ## Binary header bytes 3255–3256 before any user override.
  code*: Option[int16]
    ## 1 metres, 2 feet, 0 unstated. Angles leave the writer's value alone.
  note*: string
    ## Explains mixed units in the result only.

proc headerUnit(f: SeismicFile): SurveyUnit =
  var crs = FileCrs()
  if f.kind == skSeg2:
    # The file descriptor already holds UNITS. A full summary reads every trace.
    crs.lengthUnit = f.index.seg2.value("UNITS").get("")
  else:
    if f.kind == skSegy and not f.inMemory: fs.mappedRead(f.path, headers = true)
    crs = FileCrs(units: f.summary.coordinateUnits, lengthUnit: lengthUnitOf(f.crs))
  result = headerUnitOf(crs)

proc writtenUnit*(f: SeismicFile; units: JoinUnits; surveyWritten: bool): WrittenUnit =
  ## Reads the recording's headers on the writing job. Survey positions include a
  ## shot log's X/Y. Both kinds of foot share one SEG-Y code.
  let own = fileUnitOf(headerUnit(f), units.survey, units.file,
    byHand = not units.fileFromHeaders and units.file != suNotGiven).unit
  let survey = units.survey
  if surveyWritten and survey != suNotGiven and own != survey and
      not (own in {suFeet, suUsFeet} and survey in {suFeet, suUsFeet}):
    result = WrittenUnit(code: some(0'i16), note:
      "Coordinates are in two units (recording in " & $own & ", survey positions in " &
      $survey & ") and nothing was converted, so check the seismic file unit in Import survey " &
      "or select Keep the file's own positions in Output.")
  else:
    case own
    of suMetres: result = WrittenUnit(code: some(1'i16))
    of suFeet, suUsFeet: result = WrittenUnit(code: some(2'i16))
    of suNotGiven: result = WrittenUnit(code: some(0'i16))
    of suDegrees, suArcSeconds, suDms: result = WrittenUnit()
