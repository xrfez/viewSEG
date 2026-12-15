## A survey imported while a seismic file is open is placed into the project's
## coordinate system as a file loaded on the map is, before its points are matched.
##
## - samples/land/land.p1, with shots.sgy open and EPSG:2278 set, lands within 1 US
##   survey foot of samples/land/land.s. The map, a planned spread and the survey
##   after close and reopen agree bit for bit.
## - samples/land/land.s, already in that system, is bit-identical to the file.
## - A latitude and longitude file whose headers name no datum is refused in the
##   map load's words. No layer is added, no trace is matched, and the survey is
##   not kept.
## - The same file, after the user chooses EPSG:4326, is placed, and project.nif
##   holds that choice.
## - With no project system, an SPS file stays as the file gives it, and a P1 file
##   matches a map-only load of that file.
##
## Not on Windows: nimProjStatic is built for Windows only with zig.
##
## - After that file is closed and the project reopened, an import with shots.sgy
##   open, of the original and of the project's copy, and File > Open of either,
##   place it as the restore did, bit for bit. The choice kept on the copy is
##   used; the one made this run is gone.
##
## Seen to fail: before the import placed a P1 file, land.p1 with shots.sgy open
## had no station 2001.0/101.0 (the angles were not written as easting and northing).
## After a close and reopen, import with shots.sgy open and File > Open refused the
## datum-less file ("choose the file's coordinate system"); its stations were not
## the restore's.
## Without the flagged-station table, the report ended at the ten-name summaries
## and failed the check for all 26 rows with their original coordinates.
## With the map-only table still attached, the agent import report contained
## the table heading. With the direct import table appended twice, the heading
## count was two.
## Checking immediately after Import missed the map-only report while the worker
## reread a loaded file or a restored project copy.
## With numeric station labels skipped in the short summaries, the direct report
## and the map-load warning showed slashes in place of line and point numbers.
## With the map-load pointer to Messages restored, the warning still promised
## the remaining stations even though it listed only ten per kind.
## After the project rebuilt the kept survey from survey.bin, checking for
## transient import reports in that geometry failed even though both files
## were kept. With the worker's raw inputs retained, the matched join
## and the map layer still held coordinates for every flagged station.
## An import sent during a map load was refused, so its report never arrived.
## Without publishing the restore's short reports, the kept survey had no
## coordinate reports. Finishing placement for relation files gave them a coordinate report.
## Without the flaggedStations state part, a read of the report's rows is refused.
## Without the part selection check, a request for survey also returned flaggedStations.
## With base names in the station rows, two same-name inputs lost their paths.
## With every row from the offset given whatever `rows` asked, the default page of a report
## over 2,000 rows had the wrong count.
## When automatic matching replaced the import's station table, opening a second seismic file
## lost all 52 rows from the flaggedStations reply.

## Seen to fail: when the placer used its own folder list, a counted datum grid
## still gave the 11 m operation during survey import.

import std/[importutils, json, math, options, os, sequtils, strutils]
import parseSEG
import viewSEG/core/[coords, crsdef, state]
import viewSEG/core/app/gridfolderstate
import viewSEG/remote/tools
import utils/[fixtures, steps, waiting]

const root = currentSourcePath().parentDir.parentDir

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc said(st: AppState; part: string): bool =
  for e in st.log:
    if part in e.text: return true

proc story(st: AppState): string =
  result = $st.project.survey & " " & st.project.surveyNote
  for e in st.log: result.add "\n  " & e.text

proc setNow(st: var AppState; code, words: string) =
  st.apply Command(kind: ckProjectCrs, crsCode: code)
  doAssert st.settle(st.said(words)), "no answer for " & code & ": " & st.story

proc kept(st: var AppState; files: int): bool =
  st.project.survey == srLoaded and st.project.doc.hasStore and
    st.project.doc.survey.len == files and st.jobs.active.len == 0

proc layerNamed(st: AppState; name: string): int =
  result = -1
  for i, l in st.survey.layers:
    if l.origin == loSurveyFile and l.name == name: return i

proc xyOf(l: SurveyLayer; role: PointRole; line, point: float): tuple[x, y: float; ok: bool] =
  let ps = l.points[role]
  for i, s in ps.station:
    if s.line == line and s.point == point:
      return (ps.index.x(i), ps.index.y(i), true)

proc stationsOf(l: SurveyLayer; role: PointRole): seq[tuple[line, point, x, y: float]] =
  let ps = l.points[role]
  for i, s in ps.station:
    result.add (s.line, s.point, ps.index.x(i), ps.index.y(i))

proc withoutDatum(src, dst: string) =
  var lines: seq[string] = @[]
  for line in readFile(src).splitLines:
    if not line.startsWith("H1500"): lines.add line
  writeFile(dst, lines.join("\n") & "\n")

proc keptCopy(st: AppState; original: string): string =
  ## The project's copy of `original`; "" when it keeps none.
  let asked = canonical(original)
  for c in st.project.doc.survey:
    if c.original.absolute == original or c.original.absolute == asked:
      return st.project.dir.partOf(c.copy)

proc stationGap(got, want: seq[tuple[line, point, x, y: float]]): string =
  ## "" when `got` is `want`, station for station, bit for bit; else what differs.
  if got.len != want.len: return "count " & $got.len & " and " & $want.len
  for s in want:
    var hit = false
    for t in got:
      if t.line == s.line and t.point == s.point and t.x == s.x and t.y == s.y:
        hit = true
        break
    if not hit:
      return "station " & $s.line & "/" & $s.point & " is not " & $s.x & ", " & $s.y

proc openSeismic(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.sessions[0].name == path.extractFilename and
    st.jobs.active.len == 0), st.story

proc importFor(st: var AppState; files: seq[JoinFile]) =
  let before = st.joinReport.serial
  st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: files,
    joinUnits: JoinUnits(surveyFromHeaders: true, fileFromHeaders: true))
  doAssert st.settle(st.joinReport.serial > before and st.joinUnderWay.job == NoJob and
    not st.importing), st.story

proc readState(st: AppState; arguments: JsonNode): JsonNode =
  let answer = parseJson(st.stateReport(Frontend(), $arguments))
  doAssert not answer["isError"].getBool, answer["content"][0]["text"].getStr
  result = parseJson(answer["content"][0]["text"].getStr)

proc flaggedTable(st: AppState): JsonNode =
  st.readState(%*{"parts": ["flaggedStations"]})["flaggedStations"]

proc checkNoFlaggedRows(st: AppState) =
  let table = st.flaggedTable()
  doAssert table["total"] == %0 and table["rows"] == newJArray() and
    table["next"].kind == JNull and "no station is flagged" in table["notes"][0].getStr, $table

proc openAgain(config, job: string; grids: seq[string] = @[]): AppState =
  result = start(config)
  result.setGridFolders(grids)
  result.apply Command(kind: ckOpenProject, projectPath: job / "project.nif")
  doAssert result.settle(result.inProject and result.project.survey == srLoaded and
    result.jobs.active.len == 0), "the survey did not come back: " & result.story

proc countSaid(st: AppState; part: string): int =
  for e in st.log:
    if part in e.text: inc result

proc datumGrid(config, job, path, seismic, mode: string): seq[string] =
  let programs = @[config / "grids", root / "grids"]
  var st = start(config)
  defer: st.shutdown()
  st.setGridFolders(programs)
  st.apply Command(kind: ckNewProject, projectPath: job)
  doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
  st.setNow("EPSG:2277", "is now NAD83")
  st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: path, code: "EPSG:32039",
    byHand: true))
  var picked = CrsDef()
  doAssert st.settle(st.crsChoices.chosenFor(path, picked)), st.story
  doAssert st.gridFolders == @[st.project.dir / "grids"] & programs
  var grids = GridFolderState()
  grids.requestGrids(st.jobs, st.gridFolders)
  doAssert waitUntil((discard grids.pollGrids(st.jobs); not grids.counting))
  doAssert grids.counts.len == 3 and grids.counts[^1].files == 1, $grids.counts
  case mode
  of "survey import":
    st.openSeismic(seismic)
    st.importFor(@[JoinFile(path: path, kind: jkSps)])
  of "agent import":
    st.openSeismic(seismic)
    st.apply Command(kind: ckAgentLevel, agentLevel: alChange)
    var applied = false
    let answer = st.runCommand(Frontend(), $(%*{"kind": "join geometry",
      "joinFiles": [{"path": path, "kind": "SPS"}]}), applied)
    doAssert applied, answer
  else:
    st.apply Command(kind: ckOpen, paths: @[path])
  let name = path.extractFilename
  doAssert st.settle(st.layerNamed(name) >= 0 and st.jobs.active.len == 0), st.story
  let accuracy = st.survey.layers[st.layerNamed(name)].placed.worstAccuracy
  if accuracy != some(0.15): result.add mode & " with the counted grid: " & $accuracy
  if mode == "survey import":
    doAssert st.settle(st.kept(1)), st.story
    st.shutdown()
    st = openAgain(config, job, programs)
    let restored = st.layerNamed(name)
    doAssert restored >= 0, st.story
    let accuracy = st.survey.layers[restored].placed.worstAccuracy
    if accuracy != some(0.15): result.add "project reopen with the counted grid: " & $accuracy

proc main*() =
  privateAccess(ProjectState)
  when not HaveCoords:
    echo "timportplace: no coordinate library; placement not run"
  else:
    let p1 = root / "samples" / "land" / "land.p1"
    let src = root / "samples" / "land" / "land.s"
    let rcv = root / "samples" / "land" / "land.r"
    let sgy = root / "samples" / "land" / "shots.sgy"
    doAssert fileExists(p1) and fileExists(src) and fileExists(rcv) and fileExists(sgy),
      "missing samples/land"
    let sources = readSps(src).points
    let receivers = readSps(rcv).points
    doAssert sources.len == 6 and receivers.len == 96, "unexpected land survey"
    let units = JoinUnits(surveyFromHeaders: true, fileFromHeaders: true)

    withFixtures fx:
      let config = fx.dir / "config"
      let field = fx.dir / "field"
      createDir(field)

      block counted_datum_grid:
        let path = field / "nad27.s"
        var survey = SpsFile(headers: @[SpsHeader(code: "00", data: "SPS 2.1;")])
        var point = initSpsPoint()
        (point.kind, point.line, point.point, point.index) = (pkSource, 1.0, 1.0, 1)
        (point.easting, point.northing) = (2_100_000.0, 500_000.0)
        survey.points.add point
        let issues = writeSps(survey, path)
        doAssert issues.len == 0, $issues
        # Import with an explicit source CRS, as SPS headers need not name one.
        var failures: seq[string]
        for mode in ["survey import", "agent import", "file open"]:
          failures.add datumGrid(config, fx.dir / mode, path, sgy, mode)
        doAssert failures.len == 0, failures.join("\n")

      block placed_while_open:
        let job = fx.dir / "placed"
        var st = start(config)
        st.checkNoFlaggedRows()
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        st.setNow("EPSG:2278", "is now NAD83")
        st.openSeismic(sgy)
        st.importFor(@[JoinFile(path: p1, kind: jkP1), JoinFile(path: rcv, kind: jkSps)])
        doAssert st.joinReport.outcome in {joJoined, joNothing}, st.story
        doAssert st.settle(st.kept(2)), "the files were not kept: " & st.story
        doAssert fileExists(st.keptCopy(p1)), "The project lost the imported P1 copy or its path"
        doAssert fileExists(st.keptCopy(rcv)), "The project lost the imported SPS copy or its path"
        let at = st.layerNamed("land.p1")
        doAssert at >= 0, "land.p1 is not a layer: " & st.story
        var worst = 0.0
        var found = 0
        for q in sources:
          let got = st.survey.layers[at].xyOf(prSource, q.line, q.point)
          doAssert got.ok, "no station " & $q.line & "/" & $q.point
          worst = max(worst, hypot(got.x - q.easting, got.y - q.northing))
          inc found
        echo "  land.p1 imported open: ", found, " sources, worst ",
          worst.formatFloat(ffDecimal, 3), " ft"
        doAssert worst < 1.0, "worst " & $worst & " ft"
        doAssert st.countSaid("coordinates transformed from") == 1, st.story
        doAssert "coordinates transformed from" in st.joinReport.words.join(" "), st.story
        doAssert "Flagged stations" notin st.joinReport.words.join("\n"), st.story
        st.checkNoFlaggedRows()
        doAssert not st.said("The file was not loaded"), st.story
        doAssert st.project.doc.units.survey == suUsFeet, $st.project.doc.units.survey
        let captured = st.survey.layers[at].stationsOf(prSource)
        var look = st.settings
        look.map.templateBox = true
        look.map.spreadTemplate.lines = 2
        look.map.spreadTemplate.channels = 10
        st.apply Command(kind: ckSettings, settings: look)
        doAssert st.settle(st.spreads.words.anyIt("Generated" in it) and
          not st.spreads.relations.isNil), st.story
        var ends = 0
        var spreadWorst = 0.0
        var spreadPlaces = 0
        for rec in st.spreads.relations[].records(rdSource):
          var source = StationKey()
          for run in st.spreads.relations[].relationRuns(rec, rdSource): source = run.fixed
          let spread = st.survey.recordsSpread(st.spreads.relations[], [rec], rdSource, source)
          for p in spread.places:
            var hit = false
            for s in st.survey.layers[st.layerNamed("land.r")].stationsOf(prReceiver):
              if s.x == p.x and s.y == p.y: hit = true
            for s in captured:
              if s.x == p.x and s.y == p.y: hit = true
            doAssert hit, "a spread place is not a map place: " & $p.x & ", " & $p.y
            inc spreadPlaces
          for run in st.spreads.relations[].relationRuns(rec):
            let srcKey = run.fixed
            var rawS: tuple[x, y: float; ok: bool]
            for q in sources:
              if q.line == srcKey.line and q.point == srcKey.point:
                rawS = (q.easting, q.northing, true)
            doAssert rawS.ok, "generated source not in land.s"
            let placedS = st.survey.layers[at].xyOf(prSource, srcKey.line, srcKey.point)
            doAssert placedS.ok, "placed source missing"
            for i in [0, run.stations - 1]:
              let key = run.station(i)
              var rawR: tuple[x, y: float; ok: bool]
              for q in receivers:
                if q.line == key.line and q.point == key.point:
                  rawR = (q.easting, q.northing, true)
              doAssert rawR.ok, "generated receiver not in land.r"
              let placedR = st.survey.layers[st.layerNamed("land.r")].xyOf(prReceiver,
                key.line, key.point)
              doAssert placedR.ok, "placed receiver missing"
              let want = hypot(rawS.x - rawR.x, rawS.y - rawR.y)
              let got = hypot(placedS.x - placedR.x, placedS.y - placedR.y)
              spreadWorst = max(spreadWorst, abs(got - want))
              inc ends
        echo "  spreads: ", ends, " ends, ", spreadPlaces, " places, worst ",
          spreadWorst.formatFloat(ffDecimal, 3), " ft"
        doAssert ends > 0 and spreadPlaces > 0 and spreadWorst < 1.0,
          "ends " & $ends & " worst " & $spreadWorst
        st.shutdown()
        st = openAgain(config, job)
        let back = st.layerNamed("land.p1")
        doAssert back >= 0, st.story
        let restored = st.survey.layers[back].stationsOf(prSource)
        doAssert restored.len == captured.len, $restored.len
        for s in captured:
          var hit = false
          for r in restored:
            if r.line == s.line and r.point == s.point and r.x == s.x and r.y == s.y:
              hit = true
          doAssert hit, "reopen moved " & $s.line & "/" & $s.point
        st.shutdown()

      block capped_flagged_stations:
        var st = start(config)
        st.setNow("EPSG:26914", "is now NAD83")
        st.openSeismic(sgy)
        var files: seq[JoinFile] = @[]
        for name in ["many.s", "more.s"]:
          let path = fx.dir / name
          var survey = SpsFile(headers: @[SpsHeader(code: "00", data: "SPS 2.1;")])
          for i in 1..1002:
            var point = initSpsPoint()
            (point.kind, point.line, point.point, point.index) = (pkSource, 2050.0, float(i), 1)
            (point.easting, point.northing) = (-96.0, 120.0)
            survey.points.add point
          let issues = writeSps(survey, path)
          doAssert issues.len == 0, $issues
          st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: path,
            code: "EPSG:4267", byHand: true))
          var picked = CrsDef()
          doAssert st.settle(st.crsChoices.chosenFor(path, picked)), st.story
          files.add JoinFile(path: path, kind: jkSps)
        st.importFor(files)
        let usual = st.flaggedTable()
        doAssert usual["total"] == %2004, "The page changed the total flagged station count"
        doAssert usual["rows"].len == 200 and usual["next"] == %200,
          "A large report's default page is not 200 rows"
        let reply = st.readState(%*{"parts": ["flaggedStations"],
          "rows": 2000})["flaggedStations"]
        doAssert reply["rows"].len == 2000 and reply["next"] == %2000,
          "A large report did not return exactly 2,000 rows"
        let rest = st.readState(%*{"parts": ["flaggedStations"], "rows": 2000,
          "offset": 2000})["flaggedStations"]
        doAssert rest["rows"].len == 4 and rest["next"].kind == JNull and
          rest["rows"][0]["path"] == %files[1].path, "The last page is wrong: " & $rest
        doAssert reply["rows"][1001]["path"] == %files[0].path and
          reply["rows"][1002]["path"] == %files[1].path and
          reply["rows"][1999]["words"].getStr.startsWith("2050.0/998.0 |"),
          "The first page did not keep the report order"
        st.shutdown()

      block flagged_stations:
        let record = fx.stationsSegd()
        let paths = [fx.dir / "sources" / "A.sps", fx.dir / "receivers" / "A.sps"]
        for file in paths: createDir(file.parentDir)
        let path = paths[0]
        var tables: array[2, seq[string]]
        for k, file in paths:
          var survey = SpsFile(headers: @[SpsHeader(code: "00", data: "SPS 2.1;")])
          let kind = if k == 0: pkSource else: pkReceiver
          for i in 1..26:
            let ballpark = i <= 13
            var point = initSpsPoint()
            (point.kind, point.line, point.point, point.index) =
              (kind, 2050.0, float(i), 1)
            if i == 1:
              # The first flagged station of each kind matches the record's headers.
              (point.line, point.point) = if k == 0: (SrcLine, FirstSrcPoint)
                else: (RcvLine, FirstRcvPoint)
            point.easting = (if ballpark: 10.0 else: -96.0) + float(i) / 8.0
            point.northing = if ballpark: 50.0 else: 100.0 + float(i)
            survey.points.add point
          let issues = writeSps(survey, file)
          doAssert issues.len == 0, $issues
          let input = readSps(file).points
          doAssert input.len == 26, $input.len
          tables[k] = @["Flagged stations in " & file.extractFilename & " (coordinates as read)",
            "Line/point | Outcome | X | Y"]
          for i, point in input:
            let flag = if i < 13: "ballpark" else: "failed"
            tables[k].add $point.line & "/" & $point.point & " | " & flag & " | " &
              $point.easting & " | " & $point.northing
        for mode in ["join", "agent", "agent-join", "loaded", "restored", "loading", "opening"]:
          let job = fx.dir / ("flagged-" & mode)
          var st = start(config)
          st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
          doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
          st.setNow("EPSG:26914", "is now NAD83")
          var files = @[JoinFile(path: path, kind: jkSps)]
          if mode in ["join", "agent-join"]: files.add JoinFile(path: paths[1], kind: jkSps)
          for file in files:
            st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: file.path,
              code: "EPSG:4267", byHand: true))
            var picked = CrsDef()
            doAssert st.settle(st.crsChoices.chosenFor(file.path, picked)), st.story
          case mode
          of "agent", "agent-join":
            if mode == "agent-join": st.openSeismic(sgy)
            st.apply Command(kind: ckAgentLevel, agentLevel: alChange)
            var applied = false
            let listed = files.mapIt(%*{"path": it.path, "kind": "SPS"})
            let answer = st.runCommand(Frontend(), $(%*{"kind": "join geometry",
              "joinFiles": listed}), applied)
            doAssert applied, answer
            doAssert "Flagged stations" notin answer, answer
            let outcomes = if mode == "agent": {joMapOnly} else: {joJoined, joNothing}
            doAssert st.settle(st.joinReport.outcome in outcomes and not st.importing), st.story
          of "restored":
            st.apply Command(kind: ckJoin, joinFiles: files)
            doAssert st.settle(st.kept(1)), st.story
            st.shutdown()
            st = openAgain(config, job)
            let layer = st.layerNamed(path.extractFilename)
            doAssert layer >= 0, st.story
            let reports = st.project.joinSurvey.coords
            doAssert reports.len == 1 and reports[0].name == path.extractFilename,
              "Missing coordinate report after reopen"
            doAssert (reports[0].report.ballpark, reports[0].report.failed) == (13, 13)
            files[0].path = st.survey.layers[layer].path
            let serial = st.joinReport.serial
            st.apply Command(kind: ckJoin, joinFiles: files)
            doAssert st.settle(st.joinReport.serial > serial), st.story
            doAssert st.joinReport.outcome == joMapOnly and not st.importing, st.story
          of "loaded", "loading", "opening":
            let load = if mode == "opening": Command(kind: ckOpen, paths: @[path])
                       else: Command(kind: ckLoadSurvey, paths: @[path])
            const reading = "reading the survey file"
            installSteps()
            if mode != "loaded": holdStep(reading)
            let serial = st.joinReport.serial
            try:
              st.apply load
              doAssert st.surveyLoading(path), st.story
              if mode != "loaded":
                doAssert st.settle(inStep(reading).len == 1), st.story
                st.apply Command(kind: ckJoin, joinFiles: files)
                doAssert st.said("Survey work is running: try again when it ends"), st.story
                doAssert st.joinReport.serial == serial and not st.importing, st.story
            finally:
              releaseStep(reading)
            doAssert st.settle(st.layerNamed(path.extractFilename) >= 0 and
              not st.surveyLoading(path) and st.jobs.active.len == 0), st.story
            doAssert st.joinReport.serial == serial and not st.importing,
              mode & ": an import ran before it was requested on the loaded map"
            st.apply Command(kind: ckJoin, joinFiles: files)
            doAssert st.settle(st.joinReport.serial > serial), st.story
            doAssert st.joinReport.outcome == joMapOnly and not st.importing, st.story
            let placed = st.survey.layers[st.layerNamed(path.extractFilename)].placed
            doAssert (placed.ballpark, placed.failed) == (13, 13), st.story
          else:
            st.openSeismic(record)
            st.importFor(files)
            doAssert st.joinReport.outcome == joJoined and st.joins.len == 1, st.story
            let reports = st.joins[0].survey.coords
            doAssert reports.mapIt(it.path) == files.mapIt(it.path),
              "The matched file lost its coordinate reports"
            for c in reports:
              doAssert c.report.ballparkInput.len == 0 and c.report.failedInput.len == 0,
                "The matched file contains raw flag inputs for " & c.name
          let summary = st.joinReport.words.join("\n")
          if mode == "join":
            doAssert st.settle(st.kept(files.len)), st.story
            for file in files:
              doAssert fileExists(st.keptCopy(file.path)), "Missing kept copy of " & file.path
            let reports = st.project.joinSurvey.coords
            doAssert reports.len == files.len, "Missing kept coordinate reports"
            doAssert reports.mapIt(it.path) == files.mapIt(st.keptCopy(it.path)),
              "The kept reports are not the kept copies': " & $reports.mapIt(it.path)
            doAssert reports.mapIt(it.name) == reports.mapIt(it.path.extractFilename),
              $reports.mapIt(it.name)
            for c in reports:
              doAssert (c.report.ballpark, c.report.failed) == (13, 13), c.name
              doAssert c.report.ballparkInput.len == 0 and c.report.failedInput.len == 0,
                "Kept survey contains raw flag inputs for " & c.name
          for file in files:
            let layer = st.survey.findFile(file.path)
            doAssert layer >= 0, mode & ": missing map layer for " & file.path
            let placed = st.survey.layers[layer].placed
            doAssert placed.ballparkInput.len == 0 and placed.failedInput.len == 0,
              mode & ": map layer contains raw flag inputs for " & file.path
          doAssert not st.said("Flagged stations"), st.story
          if mode in ["join", "agent-join"]:
            doAssert summary.count("and 3 more (the Import survey report lists them all)") == 4,
              st.story
            let lines = summary.splitLines()
            let expected = tables[0] & tables[1]
            let short = lines[0 ..< lines.find(expected[0])].join("\n").replace(".00", ".0")
            for point in ["10.0", "23.0"]:
              let station = "2050.0/" & point
              doAssert short.count(station & " and 3 more") == 2,
                "Direct import summaries missing numeric station " & station
            doAssert lines.count(tables[0][0]) == 2, "Expected a heading for each input file"
            doAssert lines[lines.find(expected[0]) .. ^1] == expected, summary
            st.apply Command(kind: ckAgentLevel, agentLevel: alLook)
            let reply = st.flaggedTable()
            doAssert reply["total"] == %52 and reply["rows"].len == 52
            doAssert reply["rows"][0].getOrDefault("path").getStr == paths[0] and
              reply["rows"][26].getOrDefault("path").getStr == paths[1],
              "Same-name survey files lost their imported paths"
            var stationRows = newJArray()
            for i, table in tables:
              for words in table[2 .. ^1]:
                stationRows.add %*{"path": paths[i], "words": words}
            doAssert reply["rows"] == stationRows,
              "The rows differ from the Import survey station lines and their paths"
            let counts = %*[{"path": paths[0], "rows": 26}, {"path": paths[1], "rows": 26}]
            let revision = st.surveyImportReport.serial
            doAssert reply == %*{"files": counts, "rows": stationRows, "revision": revision,
              "notes": [], "total": 52, "offset": 0, "limit": 200, "returned": 52,
              "hardCap": 2000, "next": nil}, "Unexpected table fields: " & $reply
            let summary = %*{"files": counts, "rows": [], "revision": revision,
              "notes": ["no rows are given unless the part is named in `parts`"],
              "total": 52, "offset": 0, "limit": 0, "returned": 0, "hardCap": 2000, "next": nil}
            let overview = st.readState(newJObject())["flaggedStations"]
            doAssert overview == summary, "A request for all parts is not the summary: " &
              $overview
            let mixed = st.readState(%*{"parts": ["picks", "flaggedStations"], "rows": 1})
            doAssert mixed["flaggedStations"]["rows"] == %*[stationRows[0]] and
              mixed["flaggedStations"]["next"] == %1,
              "A request naming two table parts did not page the flagged stations"
            doAssert not st.readState(%*{"parts": ["survey"]}).hasKey("flaggedStations"),
              "A request for survey also returned flaggedStations"
            var applied = false
            let denied = parseJson(st.runCommand(Frontend(), $(%*{"kind": "join geometry",
              "joinFiles": files.mapIt(%*{"path": it.path, "kind": "SPS"})}), applied))
            doAssert not applied and denied["isError"].getBool and
              "needs change" in denied["content"][0]["text"].getStr,
              "Look level did not refuse a survey import"
            if mode == "join":
              let second = field / "second.sgd"
              copyFile(record, second)
              let serial = st.joinReport.serial
              st.apply Command(kind: ckShowFile, panel: MainPanel, path: second)
              doAssert st.settle(st.joinReport.serial > serial and
                st.joinReport.name == second.extractFilename and st.jobs.active.len == 0),
                "The second seismic file did not automatically match: " & st.story
              let explicit = st.flaggedTable()
              let all = st.readState(newJObject())["flaggedStations"]
              doAssert explicit == reply,
                "Automatic matching changed the explicit flagged-stations reply: " & $explicit
              doAssert all == summary,
                "Automatic matching changed the all-parts flagged-stations reply: " & $all
              st.apply Command(kind: ckClearSurvey)
              st.checkNoFlaggedRows()
          else:
            st.checkNoFlaggedRows()
            doAssert "Flagged stations" notin summary, mode & ": " & summary
            doAssert "the Import survey report lists them all" notin summary, summary
            if mode != "restored":
              doAssert not st.said("and 3 more (the Messages list names them)"),
                "Map-load warning points to Messages for unlisted stations"
              let messages = st.story.replace(".00", ".0")
              for point in ["10.0", "23.0"]:
                doAssert "2050.0/" & point & " and 3 more." in messages,
                  "Map-load warning missing numeric station 2050.0/" & point
            doAssert summary.count("and 3 more") == 2, summary
            let names = summary.replace(".00", ".0")
            doAssert "2050.0/10.0 and 3 more" in names, mode & ": " & summary
            doAssert "2050.0/23.0 and 3 more" in names, mode & ": " & summary
            doAssert "2050.0/11.0" notin names and "2050.0/24.0" notin names, summary
          st.shutdown()

      block identical_s:
        let job = fx.dir / "same"
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        st.setNow("EPSG:2278", "is now NAD83")
        st.openSeismic(sgy)
        st.importFor(@[JoinFile(path: src, kind: jkSps)])
        doAssert st.settle(st.kept(1)), "land.s was not kept: " & st.story
        let at = st.layerNamed("land.s")
        doAssert at >= 0, st.story
        for q in sources:
          let got = st.survey.layers[at].xyOf(prSource, q.line, q.point)
          doAssert got.ok and got.x == q.easting and got.y == q.northing,
            "moved " & $q.point & ": " & $got.x & ", " & $got.y
        st.shutdown()

      block refused:
        let bare = fx.dir / "bare.p1"
        var lf = PLogicalFile(format: pfP1, header: @["H0100 angles and no datum"])
        var r = initP1Record()
        (r.lineName, r.pointName, r.point) = ("1", "1", 1.0)
        (r.longitude, r.latitude) = (-97.5, 28.0)
        lf.records.add r
        doAssert writeP1(P1File(files: @[lf]), bare).len == 0
        let job = fx.dir / "refused"
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        st.setNow("EPSG:2278", "is now NAD83")
        st.openSeismic(sgy)
        let traces = st.sessions[0].file.index.len
        st.importFor(@[JoinFile(path: bare, kind: jkP1)])
        doAssert st.joinReport.outcome == joFailed, st.story
        doAssert st.said("headers name no datum") and
          st.said("use Choose system... in the Files window") and
          st.said("Import the survey again to match them"), st.story
        doAssert st.layerNamed("bare.p1") < 0, "a refused file became a layer"
        doAssert st.project.doc.survey.len == 0, "a refused survey was kept"
        doAssert st.sessions[0].file.index.len == traces, "traces changed"
        doAssert not st.said("Survey imported for"), st.story
        st.shutdown()

      block chosen:
        let bare = fx.dir / "nodatum.p1"
        withoutDatum(p1, bare)
        let job = fx.dir / "chosen"
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        st.setNow("EPSG:2278", "is now NAD83")
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: bare, code: "EPSG:4326",
          byHand: true))
        var picked = CrsDef()
        doAssert st.settle(st.crsChoices.chosenFor(bare, picked)), "the choice was not kept: " &
          st.story
        st.openSeismic(sgy)
        st.importFor(@[JoinFile(path: bare, kind: jkP1)])
        doAssert st.settle(st.kept(1) and st.layerNamed("nodatum.p1") >= 0),
          "the chosen file was not kept: " & st.story
        let at = st.layerNamed("nodatum.p1")
        var worst = 0.0
        for q in sources:
          let got = st.survey.layers[at].xyOf(prSource, q.line, q.point)
          doAssert got.ok, "no station " & $q.line & "/" & $q.point
          worst = max(worst, hypot(got.x - q.easting, got.y - q.northing))
        doAssert worst < 1.0, "chosen worst " & $worst & " ft"
        var stored = false
        for c in st.project.doc.survey:
          if c.original.absolute == bare:
            doAssert c.crs.isSome and c.crs.get.origin == coUser and
              c.crs.get.def.code == "EPSG:4326", "the copy does not keep the choice"
            stored = true
        doAssert stored, "the chosen file is not a copy: " & st.story
        st.flushFiles()
        let nif = readFile(job / "project.nif")
        doAssert "(from user)" in nif and "EPSG:4326" in nif, "the choice was not stored"
        st.shutdown()

      block no_system:
        let job = fx.dir / "none"
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
          JoinFile(path: p1, kind: jkP1)], joinUnits: units)
        doAssert st.settle(st.layerNamed("land.p1") >= 0 and st.jobs.active.len == 0), st.story
        let mapOnly = st.survey.layers[st.layerNamed("land.p1")].stationsOf(prSource)
        doAssert mapOnly.len == sources.len, $mapOnly.len
        st.shutdown()
        st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: fx.dir / "none-s", dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        st.openSeismic(sgy)
        st.importFor(@[JoinFile(path: src, kind: jkSps)])
        doAssert st.settle(st.kept(1)), st.story
        let at = st.layerNamed("land.s")
        for q in sources:
          let got = st.survey.layers[at].xyOf(prSource, q.line, q.point)
          doAssert got.x == q.easting and got.y == q.northing, "no system moved land.s"
        doAssert st.project.doc.units.surveyFromHeaders, "a missing system overrode the unit"
        st.shutdown()
        st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: fx.dir / "none-p1", dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        st.openSeismic(sgy)
        st.importFor(@[JoinFile(path: p1, kind: jkP1)])
        doAssert st.settle(st.layerNamed("land.p1") >= 0 and not st.importing), st.story
        let again = st.survey.layers[st.layerNamed("land.p1")].stationsOf(prSource)
        doAssert again.len == mapOnly.len, $again.len
        for i, s in mapOnly:
          doAssert again[i].x == s.x and again[i].y == s.y, "no system disagreed with the map load"
        doAssert st.settle(st.kept(1)), st.story
        let x = root / "samples" / "land" / "land.x"
        st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: x, kind: jkSps)])
        doAssert st.settle(st.project.survey == srLoaded and st.keptCopy(x).len > 0 and
          st.jobs.active.len == 0), st.story
        doAssert st.project.joinSurvey.coords.mapIt(it.name) == @["land.p1"],
          "A relation file got a coordinate report or displaced the point file's report"
        st.shutdown()

      block kept_after_reopen:
        # The choice is on the copy. This run has none: import and File > Open must
        # still place the file as the restore did.
        let bare = fx.dir / "kept-nodatum.p1"
        withoutDatum(p1, bare)
        let job = fx.dir / "kept"
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        st.setNow("EPSG:2278", "is now NAD83")
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: bare, code: "EPSG:4326",
          byHand: true))
        var picked = CrsDef()
        doAssert st.settle(st.crsChoices.chosenFor(bare, picked)), "the choice was not kept: " &
          st.story
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
          JoinFile(path: bare, kind: jkP1)])
        doAssert st.settle(st.kept(1)), "the chosen file was not kept: " & st.story
        st.shutdown()
        st = openAgain(config, job)
        let name = bare.extractFilename
        let at = st.layerNamed(name)
        doAssert at >= 0, "the restore placed nothing: " & st.story
        let want = st.survey.layers[at].stationsOf(prSource)
        doAssert want.len == sources.len, "restore placed " & $want.len
        let copy = st.keptCopy(bare)
        doAssert copy.len > 0 and fileExists(copy), "no copy of the chosen file"
        st.shutdown()

        proc placed(st: AppState; how: string) =
          doAssert not st.said("headers name no datum"), how & " was refused: " & st.story
          let i = st.layerNamed(name)
          doAssert i >= 0, how & " left no layer: " & st.story
          let gap = stationGap(st.survey.layers[i].stationsOf(prSource), want)
          doAssert gap.len == 0, how & " disagreed with the restore: " & gap

        st = openAgain(config, job)
        st.openSeismic(sgy)
        st.importFor(@[JoinFile(path: bare, kind: jkP1)])
        doAssert st.joinReport.outcome != joFailed, "import of the original failed: " & st.story
        doAssert st.settle(st.jobs.active.len == 0 and not st.importing), st.story
        placed(st, "import of the original")
        st.shutdown()

        st = openAgain(config, job)
        st.openSeismic(sgy)
        st.importFor(@[JoinFile(path: copy, kind: jkP1)])
        doAssert st.joinReport.outcome != joFailed, "import of the copy failed: " & st.story
        doAssert st.settle(st.jobs.active.len == 0 and not st.importing), st.story
        placed(st, "import of the copy")
        st.shutdown()

        st = openAgain(config, job)
        st.apply Command(kind: ckOpen, paths: @[bare])
        doAssert st.settle(st.jobs.active.len == 0), st.story
        placed(st, "Open of the original")
        st.shutdown()

        st = openAgain(config, job)
        st.apply Command(kind: ckOpen, paths: @[copy])
        doAssert st.settle(st.jobs.active.len == 0), st.story
        placed(st, "Open of the copy")
        st.shutdown()

        st = openAgain(config, job)
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: copy)
        doAssert st.settle(st.jobs.active.len == 0), st.story
        placed(st, "Open of an unlisted copy")
        st.shutdown()

    echo "timportplace: placed, identical, refused, chosen, no system, kept after reopen"

when isMainModule:
  main()
