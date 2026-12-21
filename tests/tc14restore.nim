## A reopened project's survey is placed into the project's coordinate system, as a
## file loaded on the map is, without reading a survey file for the restore itself.
##
## - samples/land/land.p1, imported after EPSG:2278 is set, comes back within 1 US
##   survey foot of samples/land/land.s.
## - samples/land/land.s, already in that system, comes back bit-identical.
## - Planned spreads from land.p1 and land.r use those placed positions: each
##   generated source-receiver offset is within 1 ft of the same stations in the
##   files, matched by line and point.
## - A kept P1 file of latitude and longitude whose headers name no datum is refused
##   in the map load's words and fails the restore job. The project still opens with
##   its usable layers. So is an SPS receiver file of degrees with no datum: it alone is
##   refused, named once in Messages, and land.s comes back.
## - A datum-less copy of land.p1, after the user chooses EPSG:4326, is kept with that
##   choice: a spread in the same session and the layer after close and reopen land
##   within 1 US survey foot, and project.nif holds the choice. land.p1, whose headers
##   name a system and that the user did not choose, stores nothing.
## - With no project system, land.p1 reopened is the same points, bit for bit, as a
##   map-only load of that file.
## - Once that file is loaded, choosing another system or taking the choice back is
##   refused and changes nothing: the station stays, project.nif stays, and a reopen
##   agrees with that placing.
## - A choice made below keep, followed by a window import, leaves the choice the
##   window had saved.
## - Reloading the original datum-less file uses its held system choice after reopen.
## - The way out of a wrong choice on a kept datum-less file is the refusal's
##   steps, in order: the change is refused in those words; unload does not
##   unlock; clear the survey, choose, then load again. That placing matches a
##   fresh project that chose the same system first, bit for bit. An agent below
##   keep, while the project keeps the survey, is told it needs keep, not to
##   clear the survey.
##
## Not on Windows: nimProjStatic is built for Windows only with zig.
##
## When one unplaceable P1 file aborted restore, reopening lost the usable receiver layer.
## With the SPS file's placement not caught per file (`readHeldSurvey`), the reopen failed
## whole: "could not be read", no land.s layer.
## Skipping that file during import marked a failed map rebuild as a successful import.
## Taking the source from the session let a below-keep choice replace the held choice.
## With restore not placing a P1 file, the land.p1 reopen found no
## station 2001.0/101.0 (the angles stayed off the map). With the choice kept only
## for the session, the same-session spread (the layers are the copies) was not
## generated (the copy was refused: headers name no datum), and project.nif held
## no `(from user)`. With a change after load still stored, the new code was kept,
## the live station stayed, and the reopen moved it. With a later keep writing every
## session choice, a choice made below keep replaced the saved one. With a load of
## the copy using only the session choice, the copy was refused (headers name no datum).
## With the refusal naming a remove that does not exist, the way out did not find
## "clear the survey (Project > Survey > Clear survey)". With the refusal taken from the last log
## line, a later note can replace it. Without carrying the placement refusal to the
## job ending, the restore job ended done with an empty error.

import std/[math, options, os, sequtils, strutils]
import parseSEG
import viewSEG/core/[coords, crsdef, jobs, state]
import utils/[fixtures, waiting]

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
  ## The survey's state, its layers, the jobs still running and the log, for a failure.
  result = $st.project.survey & " " & st.project.surveyNote & "\n layers:"
  for l in st.survey.layers: result.add " " & l.name
  result.add "\n active jobs:"
  for j in st.jobs.active: result.add " [" & j.spec.title & " " & $j.state & "]"
  for e in st.log: result.add "\n  " & e.text

proc setNow(st: var AppState; code, words: string) =
  st.apply Command(kind: ckProjectCrs, crsCode: code)
  doAssert st.settle(st.said(words)), "no answer for " & code & ": " & st.story

proc kept(st: var AppState; files: int): bool =
  st.project.survey == srLoaded and st.project.surveyHeld and
    st.project.doc.survey.len == files and st.jobs.active.len == 0

proc layerNamed(st: AppState; name: string): int =
  result = -1
  for i, l in st.survey.layers:
    if l.origin == loSurveyFile and l.name == name: return i

proc refusalSince(st: AppState; at: int; source, part: string): string =
  ## The warning `source` added at or after log index `at` whose text holds
  ## `part`: the answer of the command issued then, not a later line of another job.
  for i in at ..< st.log.len:
    let e = st.log[i]
    if e.severity == sevWarning and e.source == source and part in e.text:
      return e.text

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

proc openAgain(config, job: string): AppState =
  result = start(config)
  result.apply Command(kind: ckOpenProject, projectPath: job / "project.nif")
  doAssert result.settle(result.inProject and result.project.survey == srLoaded and
    result.jobs.active.len == 0), "the survey did not come back: " & result.story

proc main*() =
  when not HaveCoords:
    echo "tc14restore: no coordinate library; placement not run"
  else:
    let p1 = root / "samples" / "land" / "land.p1"
    let src = root / "samples" / "land" / "land.s"
    let rcv = root / "samples" / "land" / "land.r"
    doAssert fileExists(p1) and fileExists(src) and fileExists(rcv), "missing samples/land"
    let sources = readSps(src).points
    let receivers = readSps(rcv).points
    doAssert sources.len == 6 and receivers.len == 96, "unexpected land survey"

    withFixtures fx:
      var missed: seq[string] = @[]
      let config = fx.dir / "config"
      let field = fx.dir / "field"
      createDir(field)
      block placed_p1:
        let job = fx.dir / "placed"
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        st.setNow("EPSG:2278", "is now NAD83")
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
          JoinFile(path: p1, kind: jkP1)])
        doAssert st.settle(st.kept(1)), "land.p1 was not kept: " & st.story
        st.shutdown()
        st = openAgain(config, job)
        let at = st.layerNamed("land.p1")
        doAssert at >= 0, "land.p1 is not a layer: " & st.story
        var worst = 0.0
        var found = 0
        for q in sources:
          let got = st.survey.layers[at].xyOf(prSource, q.line, q.point)
          doAssert got.ok, "no station " & $q.line & "/" & $q.point
          worst = max(worst, hypot(got.x - q.easting, got.y - q.northing))
          inc found
        echo "  land.p1 restored: ", found, " sources, worst ", worst.formatFloat(ffDecimal, 3),
          " ft"
        doAssert worst < 1.0, "worst " & $worst & " ft"
        st.shutdown()

      block identical_s:
        let job = fx.dir / "same"
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        st.setNow("EPSG:2278", "is now NAD83")
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
          JoinFile(path: src, kind: jkSps)])
        doAssert st.settle(st.kept(1)), "land.s was not kept: " & st.story
        st.shutdown()
        st = openAgain(config, job)
        let at = st.layerNamed("land.s")
        doAssert at >= 0, "land.s is not a layer: " & st.story
        for q in sources:
          let got = st.survey.layers[at].xyOf(prSource, q.line, q.point)
          doAssert got.ok, "no station " & $q.line & "/" & $q.point
          doAssert got.x == q.easting and got.y == q.northing, "moved " & $q.point &
            ": " & $got.x & ", " & $got.y
        st.shutdown()

      block spreads:
        let job = fx.dir / "spreads"
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        st.setNow("EPSG:2278", "is now NAD83")
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
          JoinFile(path: p1, kind: jkP1), JoinFile(path: rcv, kind: jkSps)])
        doAssert st.settle(st.kept(2)), "the spread files were not kept: " & st.story
        st.shutdown()
        st = openAgain(config, job)
        doAssert st.layerNamed("land.p1") >= 0 and st.layerNamed("land.r") >= 0, st.story
        var look = st.settings
        look.map.templateBox = true
        look.map.spreadTemplate.lines = 2
        look.map.spreadTemplate.channels = 10
        st.apply Command(kind: ckSettings, settings: look)
        doAssert st.settle(st.spreads.words.anyIt("Generated" in it) and
          not st.spreads.relations.isNil), st.story
        var worst = 0.0
        var ends = 0
        for rec in st.spreads.relations[].records(rdSource):
          for run in st.spreads.relations[].relationRuns(rec):
            let srcKey = run.fixed
            var rawS: tuple[x, y: float; ok: bool]
            for q in sources:
              if q.line == srcKey.line and q.point == srcKey.point:
                rawS = (q.easting, q.northing, true)
            doAssert rawS.ok, "generated source not in land.s: " & $srcKey.line & "/" &
              $srcKey.point
            let srcAt = st.layerNamed("land.p1")
            let placedS = st.survey.layers[srcAt].xyOf(prSource, srcKey.line, srcKey.point)
            doAssert placedS.ok, "placed source missing"
            for i in [0, run.stations - 1]:
              let key = run.station(i)
              var rawR: tuple[x, y: float; ok: bool]
              for q in receivers:
                if q.line == key.line and q.point == key.point:
                  rawR = (q.easting, q.northing, true)
              doAssert rawR.ok, "generated receiver not in land.r: " & $key.line & "/" & $key.point
              let rAt = st.layerNamed("land.r")
              let placedR = st.survey.layers[rAt].xyOf(prReceiver, key.line, key.point)
              doAssert placedR.ok, "placed receiver missing"
              let want = hypot(rawS.x - rawR.x, rawS.y - rawR.y)
              let got = hypot(placedS.x - placedR.x, placedS.y - placedR.y)
              worst = max(worst, abs(got - want))
              inc ends
        echo "  spreads: ", ends, " ends, worst offset error ", worst.formatFloat(ffDecimal, 3),
          " ft"
        doAssert ends > 0 and worst < 1.0, "ends " & $ends & " worst " & $worst
        st.shutdown()

      block refused:
        let bare = fx.dir / "bare.p1"
        var lf = PLogicalFile(format: pfP1, header: @["H0100 angles and no datum"])
        var r = initP1Record()
        (r.lineName, r.pointName, r.point) = ("1", "1", 1.0)
        (r.longitude, r.latitude) = (-97.5, 28.0)
        lf.records.add r
        doAssert writeP1(P1File(files: @[lf]), bare).len == 0
        for withReceivers in [true, false]:
          let job = fx.dir / ("refused-" & $withReceivers)
          var st = start(config)
          st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
          doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
          var files = @[JoinFile(path: bare, kind: jkP1)]
          if withReceivers: files.add JoinFile(path: rcv, kind: jkSps)
          st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: files)
          doAssert st.settle(st.kept(files.len)), "the unplaceable file was not kept: " & st.story
          st.shutdown()
          # A command to set the system is refused once a survey is kept. The code is
          # written into the document as a save writes it, and the reopen is the check.
          let nif = job / "project.nif"
          var text = readFile(nif)
          let at = text.rfind(')')
          doAssert at > 0, "the project document has no end"
          text = text[0 ..< at] & "(crs (code \"EPSG:2278\"))\n" & text[at .. ^1]
          writeFile(nif, text)
          st = openAgain(config, job)
          doAssert st.project.surveyNote.len == 0, st.story
          doAssert st.said("headers name no datum"), st.story
          doAssert st.said("use Choose system... in the Files window"), st.story
          doAssert st.layerNamed("bare.p1") < 0, "a refused file became a layer"
          if withReceivers:
            doAssert st.layerNamed("land.r") >= 0, "the usable receiver layer was lost"
          doAssert not st.said("could not be read"), st.story
          let restored = st.jobs.list.filterIt(it.spec.title == "Load the project's survey")
          doAssert restored.len == 1
          let restore = restored[0]
          doAssert restore.state == jsFailed and "headers name no datum" in restore.error,
            "the restore job ended " & $restore.state & " with error '" & restore.error & "'"
          doAssert st.log.countIt(restore.error in it.text) == 1, st.story
          doAssert not st.notices.anyIt(restore.error in it.text)
          if withReceivers:
            let serial = st.joinReport.serial
            st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: rcv, kind: jkSps)])
            doAssert st.settle(st.joinReport.serial > serial and st.jobs.active.len == 0)
            doAssert st.joinReport.outcome == joFailed and
              "headers name no datum" in st.joinReport.words.join(" "), st.story
            doAssert st.layerNamed("land.r") >= 0, "the failed rebuild removed the existing map"
          st.shutdown()

      block refusedSps:
        # An SPS receiver file of degrees whose headers name no datum, held beside land.s
        # while the project had no system: once the project has one, the reopen refuses that
        # file alone, names it once, and land.s comes back.
        let bare = field / "degrees.r"
        var text = "H00 SPS format version num.     SPS 2.1;\n" &
          "H20 Description of grid units   degrees;\n"
        for i, a in [(-97.5, 28.0), (-97.4, 28.1)]:
          let station = "R   1001.00" & align(formatFloat(float(101 + i), ffDecimal, 2), 10) &
            "  1G1"
          text.add alignLeft(station, 46) & align(formatFloat(a[0], ffDecimal, 1), 9) &
            align(formatFloat(a[1], ffDecimal, 1), 10) & " 820.0\n"
        writeFile(bare, text)
        let job = fx.dir / "refused-sps"
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        let files = @[JoinFile(path: bare, kind: jkSps), JoinFile(path: src, kind: jkSps)]
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: files)
        doAssert st.settle(st.kept(files.len)), "the two files were not kept: " & st.story
        st.shutdown()
        let nif = job / "project.nif"
        var doc = readFile(nif)
        let at = doc.rfind(')')
        doAssert at > 0, "the project document has no end"
        doc = doc[0 ..< at] & "(crs (code \"EPSG:2278\"))\n" & doc[at .. ^1]
        writeFile(nif, doc)
        st = openAgain(config, job)
        doAssert st.project.surveyNote.len == 0, st.story
        doAssert st.layerNamed("degrees.r") < 0, "the refused file became a layer"
        doAssert st.layerNamed("land.s") >= 0, "the usable source layer was lost: " & st.story
        doAssert not st.said("could not be read"), st.story
        let restore = st.jobs.list.filterIt(it.spec.title == "Load the project's survey")
        doAssert restore.len == 1 and restore[0].state == jsFailed and
          "degrees.r" in st.log.toSeq.filterIt(restore[0].error in it.text).mapIt(it.text).join,
          "the restore did not name the refused file: " & st.story
        doAssert st.log.countIt(restore[0].error in it.text) == 1, st.story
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
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
          JoinFile(path: bare, kind: jkP1), JoinFile(path: rcv, kind: jkSps)])
        doAssert st.settle(st.kept(2) and st.layerNamed("nodatum.p1") >= 0),
          "the chosen file was not kept: " & st.story
        # The import's layers still name the originals. Close and open again in this
        # run: the choice is still held, and the layers are the copies.
        st.apply Command(kind: ckCloseProject)
        doAssert st.settle(not st.inProject), st.story
        doAssert st.crsChoices.chosenFor(bare, picked), "closing dropped the choice"
        st.apply Command(kind: ckOpenProject, projectPath: job / "project.nif")
        doAssert st.settle(st.inProject and st.project.survey == srLoaded and
          st.jobs.active.len == 0 and st.layerNamed("nodatum.p1") >= 0),
          "the chosen file did not come back in the session: " & st.story
        var look = st.settings
        look.map.templateBox = true
        look.map.spreadTemplate.lines = 2
        look.map.spreadTemplate.channels = 10
        st.apply Command(kind: ckSettings, settings: look)
        doAssert st.settle(st.spreads.words.anyIt("Generated" in it) and
          not st.spreads.relations.isNil), "no spread in the session: " & st.story
        var worst = 0.0
        var ends = 0
        for rec in st.spreads.relations[].records(rdSource):
          for run in st.spreads.relations[].relationRuns(rec):
            let srcKey = run.fixed
            var rawS: tuple[x, y: float; ok: bool]
            for q in sources:
              if q.line == srcKey.line and q.point == srcKey.point:
                rawS = (q.easting, q.northing, true)
            doAssert rawS.ok, "generated source not in land.s: " & $srcKey.line & "/" &
              $srcKey.point
            let srcAt = st.layerNamed("nodatum.p1")
            let placedS = st.survey.layers[srcAt].xyOf(prSource, srcKey.line, srcKey.point)
            doAssert placedS.ok, "placed source missing"
            for i in [0, run.stations - 1]:
              let key = run.station(i)
              var rawR: tuple[x, y: float; ok: bool]
              for q in receivers:
                if q.line == key.line and q.point == key.point:
                  rawR = (q.easting, q.northing, true)
              doAssert rawR.ok, "generated receiver not in land.r: " & $key.line & "/" & $key.point
              let rAt = st.layerNamed("land.r")
              let placedR = st.survey.layers[rAt].xyOf(prReceiver, key.line, key.point)
              doAssert placedR.ok, "placed receiver missing"
              let want = hypot(rawS.x - rawR.x, rawS.y - rawR.y)
              let got = hypot(placedS.x - placedR.x, placedS.y - placedR.y)
              worst = max(worst, abs(got - want))
              inc ends
        echo "  chosen spread: ", ends, " ends, worst ", worst.formatFloat(ffDecimal, 3), " ft"
        doAssert ends > 0 and worst < 1.0, "ends " & $ends & " worst " & $worst
        st.flushFiles()
        let text = readFile(job / "project.nif")
        doAssert "(from user)" in text and "EPSG:4326" in text, "the choice is not in project.nif"
        doAssert "(from header)" notin text and "(from assumed)" notin text, text
        var stored = false
        for c in st.project.doc.survey:
          if c.original.absolute == bare:
            doAssert c.crs.isSome and c.crs.get.origin == coUser and
              c.crs.get.def.code == "EPSG:4326", "the copy does not keep the choice"
            stored = true
          else:
            doAssert c.crs.isNone, "a file the user did not choose stores a system"
        doAssert stored, "the chosen file is not a copy"
        st.shutdown()
        st = openAgain(config, job)
        let at = st.layerNamed("nodatum.p1")
        doAssert at >= 0, "the chosen file is not a layer after reopen: " & st.story
        doAssert not st.said("headers name no datum"), st.story
        worst = 0.0
        var found = 0
        for q in sources:
          let got = st.survey.layers[at].xyOf(prSource, q.line, q.point)
          doAssert got.ok, "no station " & $q.line & "/" & $q.point
          worst = max(worst, hypot(got.x - q.easting, got.y - q.northing))
          inc found
        echo "  chosen restored: ", found, " sources, worst ", worst.formatFloat(ffDecimal, 3),
          " ft"
        doAssert worst < 1.0, "worst " & $worst & " ft"
        st.shutdown()

      block headers_not_stored:
        let job = fx.dir / "headers"
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        st.setNow("EPSG:2278", "is now NAD83")
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
          JoinFile(path: p1, kind: jkP1)])
        doAssert st.settle(st.kept(1)), "land.p1 was not kept: " & st.story
        doAssert st.project.doc.survey.len == 1 and st.project.doc.survey[0].crs.isNone,
          "a file whose headers name a system stored one"
        st.flushFiles()
        let text = readFile(job / "project.nif")
        doAssert "surveycrs" notin text, "headers were stored: " & text
        st.shutdown()

      block degrees:
        var mapSt = start(config)
        mapSt.apply Command(kind: ckOpen, paths: @[p1])
        doAssert mapSt.settle(mapSt.layerNamed("land.p1") >= 0 and mapSt.jobs.active.len == 0),
          mapSt.story
        let drawn = mapSt.survey.layers[mapSt.layerNamed("land.p1")].stationsOf(prSource)
        doAssert drawn.len == sources.len, "map-only load lost stations: " & $drawn.len
        mapSt.shutdown()
        let job = fx.dir / "degrees"
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        doAssert st.mapCrs.isNone, "a new project already has a system"
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
          JoinFile(path: p1, kind: jkP1)])
        doAssert st.settle(st.kept(1)), "land.p1 was not kept: " & st.story
        st.shutdown()
        st = openAgain(config, job)
        let at = st.layerNamed("land.p1")
        doAssert at >= 0, "land.p1 is not a layer: " & st.story
        let back = st.survey.layers[at].stationsOf(prSource)
        doAssert back.len == drawn.len, "reopen lost stations: " & $back.len
        for want in drawn:
          var hit = false
          for got in back:
            if got.line == want.line and got.point == want.point:
              doAssert got.x == want.x and got.y == want.y, "moved " & $want.point &
                ": " & $got.x & ", " & $got.y & " against " & $want.x & ", " & $want.y
              hit = true
          doAssert hit, "no station " & $want.line & "/" & $want.point
        st.shutdown()

      block choice_locked:
        let bare = fx.dir / "locked.p1"
        withoutDatum(p1, bare)
        let job = fx.dir / "locked"
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        st.setNow("EPSG:2278", "is now NAD83")
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: bare, code: "EPSG:4326",
          byHand: true))
        var picked = CrsDef()
        doAssert st.settle(st.crsChoices.chosenFor(bare, picked) and picked.code == "EPSG:4326"),
          "a choice before load was not kept: " & st.story
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
          JoinFile(path: bare, kind: jkP1)])
        doAssert st.settle(st.kept(1) and st.layerNamed("locked.p1") >= 0), st.story
        let at = st.layerNamed("locked.p1")
        let key = sources[0]
        let held = st.survey.layers[at].xyOf(prSource, key.line, key.point)
        doAssert held.ok, "no station to hold"
        st.flushFiles()
        let nif = readFile(job / "project.nif")
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: bare, code: "EPSG:4267",
          byHand: true))
        if not st.settle(st.jobs.active.len == 0):
          missed.add "change after load: jobs did not finish: " & st.story
        elif not st.said("cannot be changed while the survey is loaded"):
          missed.add "change after load was not refused: " & st.story
        else:
          var still = CrsDef()
          let now = st.survey.layers[st.layerNamed("locked.p1")].xyOf(prSource, key.line,
            key.point)
          st.flushFiles()
          if not st.crsChoices.chosenFor(bare, still) or still.code != "EPSG:4326":
            missed.add "change after load stored a new choice"
          if now.x != held.x or now.y != held.y:
            missed.add "change after load moved the station"
          if readFile(job / "project.nif") != nif:
            missed.add "change after load wrote project.nif"
        let logged = st.log.len
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: bare, byHand: false))
        if not st.settle(st.jobs.active.len == 0):
          missed.add "clear after load: jobs did not finish: " & st.story
        elif "cannot be changed while the survey is loaded" notin
            st.refusalSince(logged, "project", "locked.p1"):
          missed.add "clear after load was not refused: " & st.story
        else:
          var still = CrsDef()
          st.flushFiles()
          if not st.crsChoices.chosenFor(bare, still) or still.code != "EPSG:4326":
            missed.add "clear after load dropped the choice"
          if readFile(job / "project.nif") != nif:
            missed.add "clear after load wrote project.nif"
        st.shutdown()
        st = openAgain(config, job)
        let back = st.layerNamed("locked.p1")
        if back < 0:
          missed.add "reopen after a refused change has no layer: " & st.story
        else:
          let got = st.survey.layers[back].xyOf(prSource, key.line, key.point)
          if not got.ok or got.x != held.x or got.y != held.y:
            missed.add "reopen after a refused change moved the station"
        st.shutdown()

      block kept_choice:
        let bare = fx.dir / "kept.p1"
        withoutDatum(p1, bare)
        let job = fx.dir / "keptchoice"
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        st.setNow("EPSG:2278", "is now NAD83")
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: bare, code: "EPSG:4326",
          byHand: true))
        var picked = CrsDef()
        doAssert st.settle(st.crsChoices.chosenFor(bare, picked)), st.story
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
          JoinFile(path: bare, kind: jkP1)])
        doAssert st.settle(st.kept(1)), st.story
        st.flushFiles()
        doAssert "EPSG:4326" in readFile(job / "project.nif"), "the window choice was not stored"
        st.apply Command(kind: ckCloseProject)
        doAssert st.settle(not st.inProject), st.story
        st.agentLevel = alChange
        st.apply Command(kind: ckChooseCrs, origin: coAgent, crsChoice: CrsChoice(path: bare,
          code: "EPSG:4267", byHand: true))
        var agent = CrsDef()
        if not st.settle(st.crsChoices.chosenFor(bare, agent) and agent.code == "EPSG:4267"):
          missed.add "a choice below keep was not kept for the session: " & st.story
        else:
          st.apply Command(kind: ckOpenProject, projectPath: job / "project.nif")
          if not st.settle(st.inProject and st.project.survey == srLoaded and
              st.jobs.active.len == 0):
            missed.add "reopen before the window import failed: " & st.story
          else:
            let held = st.project.doc.survey[0].crs
            doAssert held.isSome and held.get.def.code == "EPSG:4326",
              "reopen used the below-keep choice instead of the held choice"
            st.agentLevel = alKeep
            st.apply Command(kind: ckJoin, origin: coWindow, joinFile: NoSession, joinFiles: @[
              JoinFile(path: bare, kind: jkP1)])
            if not st.settle(st.kept(1)):
              missed.add "window import after a below-keep choice did not keep: " & st.story
            else:
              st.flushFiles()
              var code = ""
              for c in st.project.doc.survey:
                if c.crs.isSome: code = c.crs.get.def.code
              let text = readFile(job / "project.nif")
              if code != "EPSG:4326" or "EPSG:4267" in text:
                missed.add "a below-keep choice replaced the window's stored choice (" &
                  code & ")"
        st.shutdown()

      block original_load:
        let bare = fx.dir / "reload.p1"
        withoutDatum(p1, bare)
        let job = fx.dir / "reload"
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        st.setNow("EPSG:2278", "is now NAD83")
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: bare, code: "EPSG:4326",
          byHand: true))
        var picked = CrsDef()
        doAssert st.settle(st.crsChoices.chosenFor(bare, picked)), st.story
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
          JoinFile(path: bare, kind: jkP1)])
        doAssert st.settle(st.kept(1)), st.story
        st.shutdown()
        st = openAgain(config, job)
        let at = st.layerNamed("reload.p1")
        doAssert at >= 0, "the held file is not a layer: " & st.story
        let original = st.survey.layers[at].path
        doAssert original == bare
        let id = st.survey.layers[at].id
        let key = sources[0]
        let want = st.survey.layers[at].xyOf(prSource, key.line, key.point)
        doAssert want.ok, "no station on the restored layer"
        st.apply Command(kind: ckUnloadSurvey, layer: id)
        doAssert st.layerNamed("reload.p1") < 0, "unload left the layer"
        st.apply Command(kind: ckLoadSurvey, paths: @[original])
        if not st.settle(st.jobs.active.len == 0):
          missed.add "load of the original did not finish: " & st.story
        elif st.said("headers name no datum") or st.layerNamed("reload.p1") < 0:
          missed.add "load of the original was refused: " & st.story
        else:
          let got = st.survey.layers[st.layerNamed("reload.p1")].xyOf(prSource, key.line,
            key.point)
          if not got.ok or got.x != want.x or got.y != want.y:
            missed.add "load of the original moved the station"
        st.shutdown()

      block way_out:
        # A kept datum-less file with a wrong choice. The refusal names the true
        # steps. Unload does not unlock. Clear, choose, load again: the new
        # choice, bit for bit with a fresh project that chose it first.
        const
          Steps = "The coordinate system of wayout.p1 cannot be changed while the " &
            "survey is loaded: clear the survey (Project > Survey > Clear survey), choose the " &
            "system, then load the survey files again."
          NeedsKeep = "The coordinate system of wayout.p1 cannot be changed while the " &
            "survey is loaded. \"clear survey\" needs keep; this run is at change. " &
            "The user raises it in Settings > Agent."
          NeedsKeepLook = "The coordinate system of wayout.p1 cannot be changed while the " &
            "survey is loaded. \"clear survey\" needs keep; this run is at look. " &
            "The user raises it in Settings > Agent."
          NeedsChange = "The coordinate system of wayout.p1 cannot be changed while the " &
            "survey is loaded. \"clear survey\" needs change; this run is at look. " &
            "The user raises it in Settings > Agent."
        let bare = fx.dir / "wayout.p1"
        withoutDatum(p1, bare)
        var picked = CrsDef()
        var fresh = start(config)
        fresh.apply Command(kind: ckNewProject, projectPath: fx.dir / "freshway",
          dataFolders: @[field])
        doAssert fresh.settle(fresh.inProject and fresh.projectOpening.len == 0), fresh.story
        fresh.setNow("EPSG:2278", "is now NAD83")
        fresh.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: bare,
          code: "EPSG:4326", byHand: true))
        doAssert fresh.settle(fresh.crsChoices.chosenFor(bare, picked) and
          picked.code == "EPSG:4326"), fresh.story
        fresh.apply Command(kind: ckLoadSurvey, paths: @[bare])
        doAssert fresh.settle(fresh.layerNamed("wayout.p1") >= 0 and
          fresh.jobs.active.len == 0), fresh.story
        let want = fresh.survey.layers[fresh.layerNamed("wayout.p1")].stationsOf(prSource)
        doAssert want.len > 0 and
          fresh.survey.layers[fresh.layerNamed("wayout.p1")].placed.source.id == "EPSG:4326",
          fresh.story
        fresh.shutdown()

        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: fx.dir / "wayout",
          dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
        st.setNow("EPSG:2278", "is now NAD83")
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: bare,
          code: "EPSG:4267", byHand: true))
        doAssert st.settle(st.crsChoices.chosenFor(bare, picked) and picked.code == "EPSG:4267"),
          st.story
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
          JoinFile(path: bare, kind: jkP1)])
        doAssert st.settle(st.kept(1) and st.layerNamed("wayout.p1") >= 0), st.story
        let id = st.survey.layers[st.layerNamed("wayout.p1")].id
        proc asked(st: var AppState; origin: CommandOrigin; code: string): string =
          ## The refusal this choose-crs added, not a later line of another job.
          let at = st.log.len
          st.apply Command(kind: ckChooseCrs, origin: origin, crsChoice: CrsChoice(
            path: bare, code: code, byHand: true))
          doAssert st.settle(st.jobs.active.len == 0), st.story
          result = st.refusalSince(at, "project", "wayout.p1")
        let sentence = asked(st, coWindow, "EPSG:4326")
        doAssert sentence == Steps, sentence
        doAssert st.crsChoices.chosenFor(bare, picked) and picked.code == "EPSG:4267",
          "the refused change stored a new choice"
        # An agent at keep can clear a kept survey, so the steps are true for them.
        doAssert st.agentLevel == alKeep
        let atKeep = asked(st, coAgent, "EPSG:4326")
        doAssert atKeep == Steps, atKeep
        # Below keep the door refuses clear of a kept survey: do not name that step.
        st.agentLevel = alChange
        let below = asked(st, coAgent, "EPSG:4326")
        doAssert below == NeedsKeep, below
        doAssert "clear the survey" notin below and "Clear survey" notin below
        doAssert st.crsChoices.chosenFor(bare, picked) and picked.code == "EPSG:4267"
        # At look the door still raises a kept survey's clear to keep.
        st.agentLevel = alLook
        let atLook = asked(st, coAgent, "EPSG:4326")
        doAssert atLook == NeedsKeepLook, atLook
        st.agentLevel = alKeep
        st.apply Command(kind: ckUnloadSurvey, layer: id)
        doAssert st.layerNamed("wayout.p1") < 0, "unload left the layer"
        let afterUnload = asked(st, coWindow, "EPSG:4326")
        doAssert afterUnload == Steps, "unload unlocked the choice: " & afterUnload
        doAssert st.crsChoices.chosenFor(bare, picked) and picked.code == "EPSG:4267",
          "unload unlocked the choice"
        st.apply Command(kind: ckClearSurvey)
        # the clear's removal and table jobs end before the next step starts
        doAssert st.settle(not st.project.surveyHeld and st.jobs.active.len == 0),
          "the survey was not cleared: " & st.story
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: bare,
          code: "EPSG:4326", byHand: true))
        doAssert st.settle(st.crsChoices.chosenFor(bare, picked) and picked.code == "EPSG:4326"),
          "the choice after clear was not kept: " & st.story
        st.apply Command(kind: ckLoadSurvey, paths: @[bare])
        doAssert st.settle(st.layerNamed("wayout.p1") >= 0 and st.jobs.active.len == 0), st.story
        let back = st.layerNamed("wayout.p1")
        doAssert st.survey.layers[back].placed.source.id == "EPSG:4326" and
          not st.survey.layers[back].placed.sourceFromHeader, $st.survey.layers[back].placed
        let gap = stationGap(st.survey.layers[back].stationsOf(prSource), want)
        doAssert gap.len == 0, gap
        # Loaded, but the project no longer keeps it: an agent below keep can clear.
        st.agentLevel = alChange
        let notKept = asked(st, coAgent, "EPSG:4267")
        doAssert notKept == Steps, notKept
        # Not kept: clear is a change, so look is refused and change is not.
        st.agentLevel = alLook
        let lookOnly = asked(st, coAgent, "EPSG:4267")
        doAssert lookOnly == NeedsChange, lookOnly
        st.shutdown()

      doAssert missed.len == 0, "\n" & missed.join("\n")

when isMainModule:
  main()
