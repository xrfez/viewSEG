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

proc stated(f: SeismicFile; units: JoinUnits; given: bool; whose, choice: string): WrittenUnit =
  ## `given`: the file holds lengths in the survey's unit, named by `whose`. `choice` ends
  ## the note with what else the user can do. Both kinds of foot share one SEG-Y code.
  let own = fileUnitOf(headerUnit(f), units.survey, units.file,
    byHand = not units.fileFromHeaders and units.file != suNotGiven).unit
  let survey = units.survey
  if given and survey != suNotGiven and own != survey and
      not (own in {suFeet, suUsFeet} and survey in {suFeet, suUsFeet}):
    result = WrittenUnit(code: some(0'i16), note:
      "Coordinates are in two units (recording in " & $own & ", " & whose & " in " &
      $survey & ") and nothing was converted, so check the seismic file unit in Import survey" &
      choice & ".")
  else:
    case own
    of suMetres: result = WrittenUnit(code: some(1'i16))
    of suFeet, suUsFeet: result = WrittenUnit(code: some(2'i16))
    of suNotGiven: result = WrittenUnit(code: some(0'i16))
    of suDegrees, suArcSeconds, suDms: result = WrittenUnit()

proc writtenUnit*(f: SeismicFile; units: JoinUnits; surveyWritten: bool): WrittenUnit =
  ## The unit Output states for `f`. `surveyWritten`: a written trace holds a coordinate,
  ## an elevation or an offset that the survey or a station move gave; line and point
  ## numbers do not count. Reads the recording's headers, so it runs on the writing job.
  stated(f, units, surveyWritten, "survey positions",
    " or select Keep the file's own positions in Output")

proc sliceUnit*(f: SeismicFile; units: JoinUnits; receivers, shotLog: bool): WrittenUnit =
  ## The unit a slice of `f` states. `receivers`: a receiver position from the survey or a
  ## station move is stored. `shotLog`: the shot log gives X/Y, which are taken to be in the
  ## survey's unit. A slice cannot keep the file's own positions, so its note names Import
  ## survey only. Reads the recording's headers, so it runs on the writing job.
  let whose =
    if not shotLog: "survey positions"
    elif receivers: "survey positions and the shot log's X/Y"
    else: "the shot log's X/Y"
  result = stated(f, units, receivers or shotLog, whose, "")
