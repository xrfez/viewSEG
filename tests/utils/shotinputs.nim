## Job count inputs as the app builds them, from a shot table, for tests that give the rows
## and the receiver stations by hand.

import std/options
import parseSEG
import processSEG/stack/binning
import viewSEG/core/[joinedsurvey, qualityjobs, shotlog, survey]
import viewSEG/core/app/shottable

proc tableOf*(rows: sink ShotView): ref ShotTableView =
  ## A shot table holding `rows` as given: their order, and a time given twice, are kept.
  result = new ShotTableView
  result.view = rows

proc tableInputs*(rows: sink ShotView; roster: openArray[StationKey];
    shots, receivers: ref SurveyGeometry; grid = none(Binning);
    scratchDir = ""): JobCountInputs =
  ## `newJobCountInputs` of the shot table `tableOf(rows)` and a joined survey that lists
  ## the receiver stations `roster`, with no positions.
  var stations: array[PointRole, FoldStations]
  for key in roster:
    stations[prReceiver].stations.add Station(line: key.line, point: key.point, index: 1)
    stations[prReceiver].xs.add 0.0
    stations[prReceiver].ys.add 0.0
  newJobCountInputs(tableOf(rows), newJoinedSurvey(shots, move stations), shots, receivers,
    grid, scratchDir)
