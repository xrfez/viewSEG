## Missing datum grids reported while placing the project's survey files.

import std/[options, sets, tables]
import ../[coordreport, join, survey]

type
  SurveyGrids* = object
    ## The union of the missing grids for the current project survey.
    files: Table[string, seq[MissingGrid]]
    missing: seq[MissingGrid]

proc addReport(grids: var seq[MissingGrid]; ways: openArray[BetterWay]) =
  for way in ways:
    for grid in way.grids:
      grids.add grid

proc addMissing(grids: var SurveyGrids; report: seq[MissingGrid]; seen: var HashSet[string]) =
  for grid in report:
    if not seen.containsOrIncl(grid.name):
      grids.missing.add grid

proc replaceFrom*(grids: var SurveyGrids; layers: Survey; paths: openArray[string]) =
  ## Collects the latest incoming grid report for each survey file.
  grids = SurveyGrids()
  for path in paths:
    let i = layers.findFile(path)
    if i >= 0:
      grids.files.mgetOrPut(path, @[]).addReport(layers.layers[i].latestGridWays)

proc rememberJoinGridWays*(layers: var Survey; joined: JoinSurvey) =
  ## Records new grid reports for files that still have map layers.
  for entry in joined.coords:
    let i = layers.findFile(entry.path)
    if i >= 0:
      layers.setJoinGridWays(i, entry.report.better)

proc replaceFrom*(grids: var SurveyGrids; joined: JoinSurvey; paths: openArray[string]) =
  ## Collects incoming join reports for the files selected for copying.
  grids = SurveyGrids()
  for path in paths:
    grids.files[path] = @[]
  for entry in joined.coords:
    if grids.files.hasKey(entry.path):
      grids.files[entry.path].addReport(entry.report.better)

proc keepReports*(grids: var SurveyGrids; incoming: Option[SurveyGrids];
    paths: openArray[(string, string)]) =
  ## Publishes the reports for the retained (original, copy) paths after copying.
  ## An incoming report can be empty. Omitted files that were kept use their previous report.
  let fresh = incoming.get(SurveyGrids())
  var kept = SurveyGrids()
  var seen: HashSet[string]
  for (original, copy) in paths:
    let previous = grids.files.getOrDefault(original)
    let report = fresh.files.getOrDefault(original, fresh.files.getOrDefault(copy, previous))
    kept.files[original] = report
    kept.addMissing(report, seen)
  grids = move kept

proc collectSurveyGrids*(layers: openArray[SurveyLayer];
    paths: openArray[(string, string)]): SurveyGrids =
  ## Collects grid reports from restored layers, keyed by their original files.
  var originals = initTable[string, string]()
  for (original, copy) in paths:
    originals[copy] = original
  result = SurveyGrids()
  var seen: HashSet[string]
  for layer in layers:
    let original = originals.getOrDefault(layer.path, layer.path)
    var report: seq[MissingGrid] = @[]
    report.addReport(layer.latestGridWays)
    result.addMissing(report, seen)
    result.files[original] = move report

func missing*(grids: SurveyGrids): lent seq[MissingGrid] {.inline.} =
  ## The missing grids in their first report's order.
  grids.missing
