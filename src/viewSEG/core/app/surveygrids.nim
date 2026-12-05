## Missing datum grids reported while placing the project's survey files.

import std/sets
import ../[coordreport, join, survey]

type
  SurveyGrids* = object
    ## The union of the missing grids for the current project survey.
    missing: seq[MissingGrid]

proc addMissing(grids: var SurveyGrids; report: CoordReport; seen: var HashSet[string]) =
  for way in report.better:
    for grid in way.grids:
      if not seen.containsOrIncl(grid.name):
        grids.missing.add grid

proc replaceFrom*(grids: var SurveyGrids; layers: Survey; paths: openArray[string]) =
  ## Collects the missing grids from these files' placement reports, once per grid file.
  grids.missing.setLen 0
  var seen: HashSet[string]
  for path in paths:
    let i = layers.findFile(path)
    if i >= 0:
      grids.addMissing(layers.layers[i].placed, seen)

proc replaceFrom*(grids: var SurveyGrids; joined: JoinSurvey; paths: openArray[string]) =
  ## Collects missing grids from the kept files' join reports, once per grid file.
  grids.missing.setLen 0
  let kept = paths.toHashSet
  var seen: HashSet[string]
  for entry in joined.coords:
    if entry.path in kept:
      grids.addMissing(entry.report, seen)

proc collectSurveyGrids*(layers: openArray[SurveyLayer]): SurveyGrids =
  ## Collects missing grids from the survey layers built by a restore.
  result = SurveyGrids()
  var seen: HashSet[string]
  for layer in layers:
    result.addMissing(layer.placed, seen)

func missing*(grids: SurveyGrids): lent seq[MissingGrid] {.inline.} =
  ## The missing grids in their first report's order.
  grids.missing
