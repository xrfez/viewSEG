## Coordinate and displayed length units shared by the map and its state report.

import std/math
import state

func surveyUnit*(st: AppState): SurveyUnit =
  ## The unit of the survey's coordinates, as the data say it, never guessed:
  ## the axis unit of the map's coordinate system when known, else the one the
  ## user confirmed when joining a file with its survey files,
  ## else the first survey file's that says (SPS H20 and H201: `feet` with
  ## 0.3048006096 m a unit is US survey feet), else the first open seismic
  ## file's headers' (SEG-Y's measurement system, a CRS); not given when
  ## nothing says (`unitSources`; when they disagree, `unitsDisagree` says
  ## so in the Layers list and the messages).
  let all = st.unitSources
  if all.len > 0: all[0].unit else: suNotGiven

func unitsOf*(st: AppState): string =
  ## The survey's unit as the status bar writes coordinates: "m", "ft" or
  ## "ftUS" (`surveyUnit`); "" when nothing says.
  st.surveyUnit.abbreviation

func shownLengths*(st: AppState): tuple[unit: SurveyUnit; factor: float64] =
  ## The unit the scale bar and the ruler state lengths in, and what a length
  ## in the survey's units is multiplied by to be in it: the survey's own
  ## (1), or the one the map's settings choose, converted exactly (1 ft =
  ## 0.3048 m, 1 ftUS = 1200/3937 m) when the survey's unit is a length; the
  ## survey's own when it is not known (nothing to convert from).
  let u = st.surveyUnit
  let want = case st.settings.map.lengths
    of dlSurvey: u
    of dlMetres: suMetres
    of dlFeet: suFeet
    of dlUsFeet: suUsFeet
  if want == u or metresPerUnit(u).isNaN: (u, 1.0)
  else: (want, metresPerUnit(u) / metresPerUnit(want))

func lengthUnitName*(u: SurveyUnit): string =
  ## The unit a length is stated in, as the ruler's tooltip names it.
  case u
  of suMetres: "metres (m)"
  of suFeet: "feet (ft)"
  of suUsFeet: "US survey feet (ftUS)"
  of suNotGiven: "the survey's units"
  of suDegrees: "degrees"
  of suArcSeconds: "arc seconds"
  of suDms: "degrees, minutes and seconds"
