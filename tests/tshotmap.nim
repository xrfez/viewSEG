## A shot log whose column map names an X and a Y column is, through the shot table, a
## layer of the map: "Shots of Shot table", one source point for each shot with a position.
##
## - The layer is listed once the log is read, drawn as a diamond in a colour
##   of its own, in the survey's bounds (so fit takes it in), and gone when
##   the shot log is cleared.
## - A row with no X, or at (0, 0), is counted and left off; a row the log
##   lists a problem for (a repeated shot) is drawn like the others.
## - With no project the table is for this run: an edit is refused (`SessionNotEdited`)
##   and the layer stays.
##   With a project the edit is written to the shot table and that layer moves.
## - A log with no X and Y column makes no layer and no entry.
## - The hover text of a shot gives the shot's identifying cells, by role.
## - A hundred thousand shots become a layer on the job's thread within a
##   second, and listing the layers stays cheap.
##
## Runs alone: it measures the time a layer takes to build.
##
## Seen to fail: with the layer never put in the survey, `layer_listed` found
## no "Shots of" entry; with the survey's bounds left out of `incl`, `bounds_take_it_in`
## saw the old extent; with the layer kept after Clear shot log, `clear_takes_it_off`
## still listed it. With the refusal not said, `edit_moves_a_shot` rejected "the refusal
## was not said". With a project edit that did not rebuild the table layer,
## `edit_moves_the_table` left the shot at its old easting.

import std/[monotimes, os, strutils, times]
import viewSEG/core/[geometry, shotlog, shotmap, state, survey]
import viewSEG/view/[maplayers, theme]
import utils/[records, waiting]

proc writeLog(path: string; withPositions: bool): ShotLogMap =
  ## Six shots on a line, a second apart: the third has no X, the fourth is at (0, 0), the
  ## fifth repeats the second's line and point.
  var text = "line,point,x,y,file,utc\n"
  let rows = [("10", "100", "1000", "2000"), ("10", "101", "1010", "2000"),
    ("10", "102", "", "2000"), ("10", "103", "0", "0"), ("10", "101", "1040", "2000"),
    ("10", "105", "1050", "2010")]
  for i, r in rows:
    text.add r[0] & "," & r[1] & "," & r[2] & "," & r[3] & "," & $(5000 + i) & "," &
      $((i + 1) * 1_000_000) & "\n"
  writeFile(path, text)
  result = initShotLogMap()
  result.hasHeader = true
  result.dateTimePattern = EpochMicros
  result.roles = @[crSourceLine, crShotPoint, (if withPositions: crX else: crText),
    (if withPositions: crY else: crText), crFileNumber, crTime]

proc writeTimed(path: string): ShotLogMap =
  ## Three shots, the third with no X. Times are microseconds since 1970.
  var text = "point,x,y,utc\n"
  text.add "100,1000,2000,1000000\n"
  text.add "101,1010,2000,2000000\n"
  text.add "102,,2000,3000000\n"
  writeFile(path, text)
  result = initShotLogMap()
  result.hasHeader = true
  result.dateTimePattern = EpochMicros
  result.roles = @[crShotPoint, crX, crY, crTime]

proc entries(st: AppState): seq[MapLayerView] =
  for l in mapLayers(st, mapInk(builtinTheme(tmDark), pcPaper)):
    if l.key.kind == mlShotLog: result.add l

proc main*() =
  let dir = getTempDir() / ("viewseg-shotmap-" & $getCurrentProcessId())
  removeDir(dir)
  createDir(dir)
  defer: removeDir(dir)
  let path = dir / "shots.csv"
  let map = writeLog(path, true)

  block layer_listed:
    var st = initAppState()
    st.apply Command(kind: ckImportShotLog, logPath: path, logMap: map, logMapped: true)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0 and
      st.entries.len == 1), "no shot log layer was listed"
    let e = st.entries[0]
    doAssert e.name == "Shots of Shot table", e.name
    doAssert e.points == 4, "points: " & $e.points
    doAssert e.shape == msDiamond and e.shown and e.own
    let ink = mapInk(builtinTheme(tmDark), pcPaper)
    doAssert e.colour != ink.roles[prSource] and e.colour != ink.roles[prReceiver]
    let at = st.survey.findShotLog(ShotTableLogId)
    let l = st.survey.layers[at]
    doAssert l.counts[prSource].given == 6 and l.counts[prSource].missing == 1 and
      l.counts[prSource].zero == 1, $l.counts[prSource]
    discard st.shutdown()

  block bounds_take_it_in:
    var st = initAppState()
    doAssert st.survey.bounds.isEmpty
    st.apply Command(kind: ckImportShotLog, logPath: path, logMap: map, logMapped: true)
    doAssert st.settle(st.entries.len == 1), "no layer"
    let b = st.survey.bounds
    doAssert b.minX == 1000 and b.maxX == 1050 and b.minY == 2000 and b.maxY == 2010,
      $(b.minX, b.maxX, b.minY, b.maxY)
    discard st.shutdown()

  block toggle_hides_it:
    var st = initAppState()
    st.apply Command(kind: ckImportShotLog, logPath: path, logMap: map, logMapped: true)
    doAssert st.settle(st.entries.len == 1), "no layer"
    let key = st.entries[0].key
    st.apply Command(kind: ckMapLayer, mapLayer: key, shown: false)
    doAssert not st.entries[0].shown and not st.entries[0].own
    st.apply Command(kind: ckMapLayer, mapLayer: key, shown: true)
    doAssert st.entries[0].shown
    discard st.shutdown()

  block edit_moves_a_shot:
    var st = initAppState()
    st.apply Command(kind: ckImportShotLog, logPath: path, logMap: map, logMapped: true)
    doAssert st.settle(st.entries.len == 1 and st.jobs.active.len == 0), "no layer"
    # with no project the table is for this run only: the edit is refused, the layer stays
    let before = st.survey.bounds.maxX
    let x = st.shotTableView[].columnFor(crX, "")
    doAssert x >= 0
    st.apply Command(kind: ckEditShotCell, logRow: 5, logCol: x, logCell: "1500")
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert st.survey.bounds.maxX == before, "a refused edit moved a shot"
    var said = false
    for e in st.log:
      if SessionNotEdited in e.text: said = true
    doAssert said, "the refusal was not said"
    st.apply Command(kind: ckEditShotCell, logRow: 2, logCol: x, logCell: "1020")
    doAssert st.settle(st.jobs.active.len == 0 and st.entries[0].points == 4),
      "a refused edit added a shot"
    discard st.shutdown()

  block edit_moves_the_table:
    let job = dir / "Job"
    let timed = dir / "timed.csv"
    let tmap = writeTimed(timed)
    createDir(dir / "cfg")
    var st = initAppState()
    st.rememberFilesIn(dir / "cfg")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0),
      "the project did not open"
    st.apply Command(kind: ckImportShotLog, logPath: timed, logMap: tmap, logMapped: true)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0 and
      st.shotTableOnMap.layers == 1 and st.shotTableOnMap.points == 2),
      "the table layer was not listed"
    doAssert st.entries[0].name == "Shots of Shot table", st.entries[0].name
    doAssert st.survey.bounds.maxX == 1010, "east before the edit: " & $st.survey.bounds.maxX
    st.apply Command(kind: ckEditShotCell, logRow: 0, logCol: 1, logCell: "1500")
    doAssert st.settle(st.jobs.active.len == 0 and st.survey.bounds.maxX == 1500),
      "the edit did not move the table's shot: " & $st.survey.bounds.maxX
    let on = st.shotTableOnMap
    doAssert on.layers == 1 and st.entries[0].key.path == "shot table", st.entries[0].key.path
    discard st.shutdown()

  block hover_names_the_row:
    var st = initAppState()
    st.apply Command(kind: ckImportShotLog, logPath: path, logMap: map, logMapped: true)
    doAssert st.settle(st.entries.len == 1), "no layer"
    let e = st.entries[0]
    let l = st.survey.layers[st.survey.find(e.layer)]
    var found = false
    for p in 0 ..< l.points[prSource].len:
      if l.points[prSource].index.x(p) == 1050:
        let info = pointInfo(st, PointRef(layer: e.layer, role: prSource, point: p), "m")
        doAssert info.title == "Shot, line 10, point 105", info.title
        doAssert "SourceLine: 10" in info.lines and "SourcePoint: 105" in info.lines and
          "FFID: 5005" in info.lines, $info.lines
        doAssert not opensRecord(st, PointRef(layer: e.layer, role: prSource, point: p))
        found = true
    doAssert found
    discard st.shutdown()

  block clear_takes_it_off:
    var st = initAppState()
    st.apply Command(kind: ckImportShotLog, logPath: path, logMap: map, logMapped: true)
    doAssert st.settle(st.entries.len == 1), "no layer"
    st.apply Command(kind: ckClearShotLog)
    st.apply Command(kind: ckRemoveShotLog)
    doAssert st.entries.len == 0 and st.survey.layers.len == 0 and st.survey.bounds.isEmpty
    discard st.shutdown()

  block no_positions_no_layer:
    let plain = dir / "plain.csv"
    let m = writeLog(plain, false)
    var st = initAppState()
    st.apply Command(kind: ckImportShotLog, logPath: plain, logMap: m, logMapped: true)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0), "not read"
    doAssert st.entries.len == 0 and st.survey.layers.len == 0
    discard st.shutdown()

  block a_hundred_thousand_shots:
    var text = "line,point,x,y,utc\n"
    for i in 0 ..< 100_000:
      text.add "1," & $i & "," & $(1000 + (i mod 400) * 5) & "," & $(2000 + (i div 400) * 5) &
        "," & $((i + 1) * 1_000_000) & "\n"
    let big = dir / "big.csv"
    writeFile(big, text)
    var m = initShotLogMap()
    m.hasHeader = true
    m.dateTimePattern = EpochMicros
    m.roles = @[crSourceLine, crShotPoint, crX, crY, crTime]
    let log = parseShotLog(text, m)
    let view = shots(log, m)
    let t0 = getMonoTime()
    let layer = shotLayer(view, m)
    let ms = float64((getMonoTime() - t0).inNanoseconds) / 1e6
    doAssert layer != nil and layer[].points[prSource].len == 100_000
    doAssert ms < 1000, "the layer took " & $ms & " ms"
    var st = initAppState()
    st.apply Command(kind: ckImportShotLog, logPath: big, logMap: m, logMapped: true)
    doAssert st.settle(st.entries.len == 1 and st.jobs.active.len == 0), "not read"
    let t1 = getMonoTime()
    for _ in 0 ..< 100: discard st.entries
    let per = float64((getMonoTime() - t1).inNanoseconds) / 1e6 / 100
    doAssert per < 5, "listing the layers took " & $per & " ms"
    echo "tshotmap: 100000 shots, layer ", ms.formatFloat(ffDecimal, 1), " ms, listing ",
      per.formatFloat(ffDecimal, 3), " ms"
    discard st.shutdown()

when isMainModule:
  main()
