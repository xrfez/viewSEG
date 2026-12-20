## Using the prefix as a layer label left a long-header receiver file labelled generic
## SPS on the map and in a direct join.
## With .sps in the extension table, west.sps (X records) was listed as SPS S, without X.
## Two parsed X files used to replace one another on the map or match together.
## Dropping the reused layer's X flag alone let the carried match through.
## Discarding an earlier listed receiver file left its stations unmatched.
## Waiting for layer completion reported a whole chunk before refusing the second X.
## Reading the refusal from the message dropped the earlier layer after rewording.
## A separate project message missed a change to the shared refusal.
## Applying the unread-file list on a conflict dropped an earlier layer.
## Counting standalone loads as an import broke loading two layers. Skipping the X check in
## either reader accepted a pair, as did forgetting an unmapped X on a reread.

import std/[assertions, importutils, os, sequtils, strutils]
import parseSEG
import viewSEG/core/jobs
import viewSEG/core/state {.all.}
from viewSEG/core/app/surveystate import releaseSurvey
from viewSEG/core/app/surveyrequest import noteX
from viewSEG/core/flows/survey import startJoin
import utils/[fixtures, records, waiting]

type
  Route = enum
    rtMap, rtDirect, rtProject

proc prepare(st: var AppState; fx: Fixtures; route: Route) =
  if route == rtProject:
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Project")
    doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
  if route != rtMap:
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.stationsSegd())
    doAssert st.settle(st.sessions.len == 1 and st.survey.findTraces(st.sessions[0].id) >= 0 and
      st.jobs.active.len == 0)

proc browse(st: var AppState; dir: string) =
  st.apply Command(kind: ckBrowse, paths: @[dir])
  doAssert st.settle(not st.fileList.scanning and st.jobs.active.len == 0)

proc load(st: var AppState; paths: openArray[string]; mapped = false; carried = false) =
  let serial = st.joinReport.serial
  let session = if st.sessions.len == 0: NoSession else: st.sessions[0].id
  var cmd = Command(kind: ckJoin, joinFile: session, joinUnits: JoinUnits(survey: suMetres),
    joinFiles: paths.mapIt(JoinFile(path: it, kind: jkSps)))
  if mapped: cmd.joinOptions.lineNames = @[LineName(name: "WEST", line: 42)]
  if carried: st.startJoin(0, cmd, carried = true)
  else: st.apply(cmd)
  doAssert st.settle(st.joinReport.serial > serial and not st.importing and st.jobs.active.len == 0)
  doAssert st.joinReport.serial == serial + 1, "multiple reports"

proc layerIds(st: AppState): seq[SurveyLayerId] =
  result = @[]
  for layer in st.survey.layers:
    if layer.origin == loSurveyFile: result.add layer.id

proc westFile(fx: Fixtures; path: string): string =
  result = fx.dir / "west.sps"
  var x = readSps(path).relations[0]
  x.srcLine = NaN
  x.srcLineName = "WEST"
  writeFile(result, "H00 SPS format version num.     SPS 1.0;\n" & encodeSps(x, sps10) & "\n")

proc conflicts(route: Route) =
  withFixtures fx:
    let input = fx.surveySps()
    let west = fx.westFile(input.x)
    let old = fx.surveySpsIn("old", "", "")
    let o = fx.dir / "companion.o01"
    copyFile(input.x, o)
    var st = initAppState()
    defer: st.shutdown()
    st.prepare(fx, route)
    st.load([old.r, old.x])
    doAssert st.joinReport.outcome in {joMapOnly, joJoined}, st.joinReport.words.join(" ")
    let before = st.layerIds
    doAssert before.len >= 2, $route & " " & st.joinReport.words.join(" ")
    let held = if route == rtProject: heldRows(st.recordsFile) else: HeldRows()
    let revision = if route == rtMap: 0 else: st.sessions[0].file.keysRevision
    for listed in [false, true]:
      if listed: st.browse(fx.dir)
      for path in [input.x, west]:
        let i = st.fileList.find(path)
        doAssert (i >= 0) == listed, path
        if listed: doAssert st.fileList.entries[i].kind == fkSpsRelation, path
      for mapped in [false, true]:
        for reverse in [false, true]:
          let (a, b) = if reverse: (west, input.x) else: (input.x, west)
          let start = st.log.nextSerial
          st.load([input.r, a, b], mapped)
          doAssert st.joinReport.outcome == joFailed, $route & " accepted two X files"
          if route == rtProject:
            var first = a
            let refusal = first.noteX(b, true)
            doAssert toSeq(st.log.since(start)).anyIt(refusal in it.text),
              $route & " missed shared refusal"
          let errors = toSeq(st.log.since(start)).filterIt("Name one relation file" in it.text)
          doAssert errors.len == 1 and "west.sps" in errors[0].text and
            "survey.x" in errors[0].text, st.joinReport.words.join(" ")
          doAssert st.layerIds == before, $route & " prior layers changed"
          if route != rtMap:
            doAssert st.sessions[0].file.keysRevision == revision and
              st.sessions[0].file.index.keys[1].rcvX == rcvX(1), $route & " prior keys changed"
          if route == rtProject:
            doAssert heldRows(st.recordsFile) == held
    st.load([input.r, input.x, o])
    doAssert st.joinReport.outcome in {joMapOnly, joJoined}, $route & " X plus O refused"
    if route == rtProject:
      doAssert st.project.doc.store.relations == Shots and
        st.project.doc.store.receiverRelations == Shots
    else:
      doAssert st.survey.findFile(input.x) >= 0 and st.survey.findFile(o) >= 0
    let other = fx.dir / "gathers.sps"
    var record = readSps(input.x).relations[0]
    record.recordType = 'O'
    writeFile(other, "H00 SPS format version num.     SPS 2.1;\n" & encodeSps(record, sps21) & "\n")
    st.load([input.x, other])
    doAssert st.joinReport.outcome in {joMapOnly, joJoined, joNothing}, "O letter counted as X"

proc longHeader(route: Route) =
  withFixtures fx:
    let input = fx.surveySps()
    let path = fx.dir / "long.sps"
    let header = "H00 SPS format version num.     SPS 2.1;\n" & repeat(
      "H01 " & repeat(' ', 76) & "\n", 60)
    writeFile(path, header & readFile(input.r))
    var st = initAppState()
    defer: st.shutdown()
    st.prepare(fx, route)
    st.browse(fx.dir)
    let i = st.fileList.find(path)
    doAssert i >= 0 and st.fileList.entries[i].kind == fkSps, "expected generic SPS in Files"
    st.load([path, input.x])
    let layer = st.survey.findFile(path)
    doAssert layer >= 0 and st.survey.layers[layer].kind == fkSpsReceiver,
      $route & " lost long.sps receivers"

proc rematch() =
  withFixtures fx:
    let input = fx.surveySps()
    let west = fx.westFile(input.x)
    var st = initAppState()
    defer: st.shutdown()
    st.prepare(fx, rtDirect)
    st.browse(fx.dir)
    st.load([input.x])
    let before = st.layerIds
    doAssert before.len == 1
    let start = st.log.nextSerial
    st.load([input.x, west], carried = true)
    doAssert st.joinReport.outcome == joFailed, "carried match accepted two X files"
    doAssert toSeq(st.log.since(start)).countIt("Name one relation file" in it.text) == 1
    doAssert st.layerIds == before
    # WEST has no mapping. Its current layer has no runs to share, so the
    # rematch reads the records again without building another layer.
    st.load([west])
    doAssert st.survey.layers[st.survey.findFile(west)].xRuns == 0
    st.load([west, input.x], carried = true)
    doAssert st.joinReport.outcome == joFailed, "reread accepted two X files"

proc points(route: Route; reverse: bool) =
  withFixtures fx:
    let input = fx.surveySps()
    let a = fx.dir / "first.r"
    let b = fx.dir / "second.r"
    let points = readSps(input.r).points
    var subset = SpsFile(headers: readSps(input.r).headers, points: points[0..1])
    doAssert writeSps(subset, a).len == 0
    subset.points = points[1..2]
    subset.points[0].easting += 5
    doAssert writeSps(subset, b).len == 0
    var st = initAppState()
    defer: st.shutdown()
    st.prepare(fx, route)
    st.browse(fx.dir)
    let (first, last) = if reverse: (b, a) else: (a, b)
    st.load([first, last])
    if route != rtMap:
      let keys = st.sessions[0].file.index.keys
      doAssert keys[1].rcvX == rcvX(1) and keys[3].rcvX == rcvX(3), $route & " missing receiver file"
      doAssert keys[2].rcvX == rcvX(2) + (if reverse: 0 else: 5), $route & " receiver order"
    if route == rtProject:
      doAssert heldRows(st.recordsFile).receivers == 3
    else:
      doAssert st.survey.findFile(first) < 0 and st.survey.findFile(last) >= 0, "map order"

proc pendingLoads() =
  withFixtures fx:
    let input = fx.surveySps()
    let west = fx.westFile(input.x)
    let cmd = Command(kind: ckJoin, joinFiles: @[input.x, west, input.s].mapIt(
      JoinFile(path: it, kind: jkSps)))
    block independent:
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckLoadSurvey, paths: @[west, input.x])
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.joinReport.serial == 0 and st.survey.findFile(input.x) >= 0,
        "counted a separate load"
    block late:
      var st = initAppState()
      defer: st.shutdown()
      st.apply(cmd)
      doAssert waitUntil(st.jobs.active.len == 0)
      doAssert st.settle(not st.importing)
      doAssert st.joinReport.outcome == joFailed and st.layerIds.len == 0, "late layer added"
    block queued:
      var gate: Gate
      var st = initAppState()
      defer:
        gate.open()
        st.shutdown()
      let blocker = st.jobs.submit(JobSpec(title: "Hold S", lane: jlBackground,
        exclusive: @[input.s]), proc (ctx: JobContext) {.gcsafe.} = gate.waitAt(ctx))
      doAssert waitUntil(st.jobs.workingOn(blocker))
      st.apply(cmd)
      doAssert st.settle(not st.importing)
      doAssert st.joinReport.outcome == joFailed and st.jobs.active.len == 1,
        "outstanding load not cancelled"
      gate.open()
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.layerIds.len == 0

proc earlierUnread(route: Route) =
  withFixtures fx:
    let input = fx.surveySps()
    let west = fx.westFile(input.x)
    var st = initAppState()
    defer: st.shutdown()
    st.prepare(fx, route)
    st.load([input.r])
    let before = st.layerIds
    writeFile(input.r, "unreadable")
    st.load([input.r, input.x, west])
    doAssert st.joinReport.outcome == joFailed and st.layerIds == before,
      $route & " dropped earlier layer"

proc rewordedConflict() =
  withFixtures fx:
    let input = fx.surveySps()
    let west = fx.westFile(input.x)
    var st = initAppState()
    defer: st.shutdown()
    st.prepare(fx, rtDirect)
    st.load([input.r])
    let before = st.layerIds
    writeFile(input.r, "unreadable")
    st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
      joinUnits: JoinUnits(survey: suMetres),
      joinFiles: [input.r, west, input.x].mapIt(JoinFile(path: it, kind: jkSps)))
    doAssert waitUntil(st.jobs.active.len == 0)
    privateAccess(AppState)
    var finished = st.jobs.takeFinished()
    discard st.drainInbox() # take the unread file before delivering the failure
    var failure: JobInfo
    for job in finished.mitems:
      if job.id == st.survey.joining.job:
        failure = job
        job.error = "Conflicting survey inputs"
      st.onFinished(job)
      st.survey.releaseSurvey(job)
    doAssert failure.state == jsFailed and "survey.x" in failure.error,
      "second X file was not refused"
    doAssert failure.progress.done == 0, "finished the conflicting X chunk"
    doAssert st.settle(not st.importing)
    doAssert st.joinReport.outcome == joFailed and st.layerIds == before,
      "reworded refusal dropped earlier layer"

proc main*() =
  ## Checks layer labels, X suppliers, receiver-domain companions and point files.
  for route in Route: longHeader(route)
  block distinctPaths:
    var first = ""
    doAssert first.noteX("points.r", false) == "" and first.len == 0, "counted a point file"
    doAssert first.noteX("one/file.sps", true) == "", "refused the first X"
    doAssert first.noteX("one/file.sps", true) == "", "counted the same path twice"
    doAssert first.noteX("two/file.sps", true).len > 0, "ignored a distinct path"
  rewordedConflict()
  for route in Route: conflicts(route)
  pendingLoads()
  for route in [rtMap, rtDirect]: earlierUnread(route)
  rematch()
  for route in Route:
    for reverse in [false, true]: points(route, reverse)

when isMainModule: main()
