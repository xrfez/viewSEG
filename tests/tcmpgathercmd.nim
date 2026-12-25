## The CMP command opens an editable, source-backed gather for a named fold bin.
##
## Seen to fail with the checks removed or the older behaviour restored:
## - Counting unrelated project jobs as gathers failed on the first drain after an open.
## - Without projectSurveyLoading both gathers missed the first drain after an open.
## - A second ask replaced the running job or ran alongside a receiver gather. Without
##   gatherRuns in either start, or without its CMP half, a refused ask started a job.
##   Without the assertion in start, a pending CMP job was replaced.
## - Without the cancel at a project's end the old receiver job ran to its end. Without
##   forgetting it, the next project's asks were refused and a late answer opened.
## - A kept grid refused an outside bin at the ask.
## - Passing a grid of other bin sizes gave the wrong range. Without comparing the survey
##   at publication, the panel opened a stale answer.
## - Without the CMP edit label, Messages called the gather a receiver gather.
## - Without the survey check, an ask during an import, restore or update gave other words.
## - With foldReason left out of prepare, missing stations started a job.
## - With the grid laid when the survey arrives, a job ran before the first ask.
## - Without the checkpoint after the join, a cancelled job went on to lay the grid.
## - Without the kept grid, each gather laid it again. Without finish's failure and
##   cancel lines, those ends were not said.
## - Without `when HaveCoords` on the geographic project, a build with -d:noCoords timed out
##   waiting for the project's system.
## - Without the CMP table flag, the geometry table reported a receiver gather. Without it in
##   `closeIfUnused`, a closed CMP gather was logged as a receiver gather.

import std/[assertions, json, options, os, sequtils, strutils]
import parseSEG
import processSEG/stack/binning
import viewSEG/core/[agentlevel, cmpgather, components, coords, crsdef, edits, foldjobs, inbox,
  jobs, log, panels, session, state, survey, surveyunit, tracerules]
import viewSEG/core/app/cmpgathers
from viewSEG/core/app/pickstate import rows
from viewSEG/core/flows/files import showReplacing
from viewSEG/core/reads/files import killedInTraces
import viewSEG/remote/[agenttables, schema, tools]
import utils/[fixtures, records, steps, waiting]

const
  NoSurvey = "Open a project with a survey to gather a CMP bin."
  NoGrid = "Import the survey (relations) to lay the bins."
  NoPlaces = "The survey files give no source or receiver with coordinates."
  Loading = "the survey is still loading: ask for the CMP gather again when it is on the map."
  Updating = "the survey is being imported into the project: ask for the CMP gather again " &
    "when it is done."
  Changed = "The CMP gather was not opened because the survey or its bin sizes changed."
  JoinPhase = "gathering the survey"
  GridPhase = "laying out the CMP bins"
  PublishPhase = "publishing the CMP gather"
  StationPhase = "gathering the stations" ## Of a receiver gather's job.

proc agent(st: var AppState; request: string): string =
  var applied = false
  result = st.runCommand(Frontend(), request, applied)

proc refused(st: var AppState; request, words: string) =
  proc gatherJobs(st: AppState): seq[JobId] =
    # Applying a command can also advance the project open and start unrelated work.
    result = @[]
    for job in st.jobs.list:
      if job.spec.title.startsWith("CMP gather ") or job.spec.title.startsWith("Receiver gather "):
        result.add job.id
  let before = st.gatherJobs
  let reply = st.agent(request)
  doAssert words in reply, "expected " & words & " in " & reply
  # (an ended job may leave the history meanwhile: only a new one counts)
  doAssert st.gatherJobs.allIt(it in before), "a refused gather request started a job"

proc said(st: AppState; text: string): int =
  ## How many messages hold `text`.
  for e in st.log:
    if text in e.text: inc result

proc outside(grid: Binning): string =
  "Choose a bin in the survey grid (inline 1 to " & $grid.inlines & ", crossline 1 to " &
    $grid.crosslines & ")."

proc shot(path: string; value: float32; traceCode = 12'i16) =
  var writer = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  var k = initTraceKeys()
  (k.record, k.channel, k.intervalUs, k.status) = (1.0, 1.0, 2000.0, tsLive)
  k.traceCode = traceCode
  writer.writeTrace(k, @[value, -1'f32, 2, 0])
  doAssert writer.close().len == 0, path

proc idle(st: var AppState): bool =
  result = st.settle(st.jobs.active.len == 0)

proc shown(st: AppState): Session =
  let i = st.shownFile(st.findPanel(MainPanel))
  if i >= 0: result = st.sessions[i]

proc main*() =
  const
    basic = """{"kind":"cmp gather","cmpInline":1,"cmpCrossline":1}"""
    receiverRequest = """{"kind":"receiver gather","gatherLine":100,"gatherPoint":101,""" &
      """"gatherComponent":-1}"""
  var empty = initAppState()
  defer: empty.shutdown()
  empty.useLiveAgentLevel(alChange)
  empty.refused(basic, NoSurvey)

  block agentSchema:
    doAssert NeedOf[ckCmpGather] == nChange, "cmp gather must require change"
    let props = commandSchema()["properties"]
    doAssert %"cmp gather" in props["kind"]["enum"], "cmp gather is missing from the schema"
    doAssert props["cmpInline"]["type"] == %"integer" and
      props["cmpCrossline"]["type"] == %"integer", "CMP bin numbers must be integers"
    doAssert ckCmpGather.takes == @["cmpInline", "cmpCrossline", "cmpComponent", "cmpKind",
      "cmpFamily"], "the CMP schema has the wrong arguments"
    empty.refused("""{"kind":"cmp gather","cmpInline":1}""",
      "cmpInline and cmpCrossline are required")
    empty.refused("""{"kind":"cmp gather","cmpCrossline":1}""",
      "cmpInline and cmpCrossline are required")
    empty.useLiveAgentLevel(alLook)
    empty.refused(basic, "Settings > Agent")

  withFixtures fx:
    let dir = fx.dir / "shots"
    createDir(dir)
    let a = dir / "a.sgy"
    let b = dir / "b.sgy"
    shot(a, 1)
    shot(b, 2)
    shot(dir / "c.sgy", 3, 13)
    let sps = fx.mapSps()
    let xps = fx.mapXps()
    let listedSurvey = dir / "survey.s"
    copyFile(sps.s, listedSurvey)
    block outsideProject:
      var noProject = initAppState()
      defer: noProject.shutdown()
      noProject.rememberFilesIn(fx.dir / "no-project-config")
      noProject.useLiveAgentLevel(alChange)
      noProject.apply Command(kind: ckLoadSurvey, paths: @[sps.s, sps.r, xps])
      doAssert noProject.settle(noProject.survey.layers.len == 3 and
        noProject.jobs.active.len == 0)
      noProject.refused(basic, NoSurvey)
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    st.useLiveAgentLevel(alChange)

    let project = fx.dir / "Field"
    st.apply Command(kind: ckNewProject, projectPath: project, dataFolders: @[dir])
    doAssert st.settle(st.inProject and st.projectOpening.len == 0)
    st.refused(basic, NoSurvey)
    st.apply Command(kind: ckLoadSurvey, paths: @[sps.s, sps.r])
    st.refused(basic, Loading) # the first load
    doAssert st.settle(st.survey.layers.len == 2 and st.jobs.active.len == 0)
    st.refused(basic, NoGrid)

    let natural = block:
      # nothing is made for CMP gathers before the first ask: the grid is its job's
      installSteps()
      defer: setJobHook(nil)
      holdStep(JoinPhase)
      holdStep(GridPhase)
      defer: releaseStep(GridPhase)
      defer: releaseStep(JoinPhase)
      st.apply Command(kind: ckLoadSurvey, paths: @[xps])
      doAssert st.settle(st.survey.layers.len == 3 and (st.jobs.active.len == 0 or
        inStep(JoinPhase).len + inStep(GridPhase).len > 0))
      doAssert st.jobs.active.len == 0, "a CMP job ran before the first ask"
      surveyFoldGrid(st.survey, NaN, NaN).get
    let farBin = $(%*{"kind": "cmp gather", "cmpInline": natural.inlines + 1, "cmpCrossline": 1})
    block firstAsk:
      st.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert st.settle(not st.fileList.scanning and st.fileList.folder == dir)
      for count in 1..2:
        let reply = st.agent(farBin)
        doAssert not parseJson(reply)["isError"].getBool, "the ask judged the bin: " & reply
        doAssert st.idle() and st.sessions.len == 0
        doAssert st.said(outside(natural)) == count and st.said("could not be made") == 0,
          "expected one range per outside bin"

    let (along, across) = (40.0, 30.0)
    proc resize(st: var AppState; along, across: float64) =
      st.apply Command(kind: ckMapOptions,
        mapOptions: MapOptionEdit(fold: FoldEdit(along: some(along), across: some(across))))

    st.resize(along, across)
    let grid = surveyFoldGrid(st.survey, along, across).get
    let (sx, sy) = mapSrc(0, 0)
    let (rx, ry) = mapRcv(0, 0)
    let bin = grid.location(grid.binAt((sx + rx) / 2, (sy + ry) / 2))
    let (il, xl) = (int(bin.inline), int(bin.crossline))
    let cmd = Command(kind: ckCmpGather, cmpInline: il, cmpCrossline: xl, cmpKind: ckVertical)
    block cancelledJoin:
      installSteps()
      defer: setJobHook(nil)
      holdStep(JoinPhase)
      holdStep(GridPhase)
      defer: releaseStep(GridPhase)
      defer: releaseStep(JoinPhase)
      var cmp = CmpGathers()
      let box = initInbox()
      let work = cmp.start(st.jobs, box, cmd, st.survey, along, across, CmpGatherAsk())
      doAssert waitUntil(work.job in inStep(JoinPhase)), "the CMP job did not start"
      doAssert cmp.pending
      when compileOption("assertions"):
        doAssertRaises AssertionDefect:
          discard cmp.start(st.jobs, box, cmd, st.survey, along, across, CmpGatherAsk())
      cmp.cancel(st.jobs)
      doAssert not cmp.pending, "a cancelled project's gather is still pending"
      releaseStep(JoinPhase)
      doAssert waitUntil(cameBack(work.job) or work.job in inStep(GridPhase))
      doAssert work.job notin inStep(GridPhase), "a cancelled CMP job went on to lay the grid"
      doAssert not box.hasMail and work.source != nil

    block jobEnds:
      # a failure and a cancel are each said once, and another job's end is not taken
      for (state, words) in [(jsFailed, "The CMP gather could not be made: the disk is gone"),
          (jsCancelled, "The CMP gather was cancelled."), (jsDone, "")]:
        var cmp = CmpGathers()
        var messages = initMessageLog()
        let box = initInbox()
        let work = cmp.start(st.jobs, box, cmd, st.survey, along, across,
          CmpGatherAsk())
        doAssert waitUntil(st.jobs.info(work.job).get.state notin {jsQueued, jsRunning}) and
          work.source != nil
        var ended = JobInfo(id: JobId(int(work.job) + 1), state: state,
          error: "the disk is gone\nat a line")
        doAssert not cmp.finish(messages, ended) and messages.len == 0,
          "another job's end was taken"
        ended.id = work.job
        doAssert cmp.finish(messages, ended)
        doAssert not cmp.accepts(work.job, st.survey, along, across, messages),
          "an answer was accepted after the job was forgotten"
        doAssert messages.toSeq.mapIt(it.text) == (if words.len > 0: @[words] else: @[]),
          $messages.toSeq.mapIt(it.text)
        doAssert messages.toSeq.allIt(it.source == "CMP gather")

    block resizedAtOnce:
      let far = Command(kind: ckCmpGather, cmpInline: il, cmpCrossline: 0)
      st.apply far
      doAssert st.idle() and st.sessions.len == 0
      doAssert st.said(outside(grid)) == 1, "the job used the old bin sizes"
      st.resize(0, 0)
      st.apply far
      doAssert st.idle() and st.said(outside(natural)) == 3
      st.resize(along, across)
      st.apply far
      doAssert st.idle() and st.said(outside(grid)) == 2

    st.refused($(%*{"kind": "cmp gather", "cmpInline": il, "cmpCrossline": xl,
          "cmpComponent": 256}), "A component is a number from 0 to 255, or -1 for any.")
    st.refused($(%*{"kind": "cmp gather", "cmpInline": il, "cmpCrossline": xl,
          "cmpComponent": 1}), "A component number names no sensor")

    let vacant = fx.dir / "empty"
    createDir(vacant)
    st.apply Command(kind: ckBrowse, paths: @[vacant])
    doAssert st.settle(not st.fileList.scanning and st.fileList.folder == vacant)
    let unfiltered = $(%*{"kind": "cmp gather", "cmpInline": il, "cmpCrossline": xl})
    st.refused(unfiltered, GatherNoFiles)
    st.apply Command(kind: ckBrowse, paths: @[dir])
    doAssert st.settle(not st.fileList.scanning and st.fileList.folder == dir)
    doAssert st.fileList.entries.anyIt(it.path == listedSurvey), "the survey file was not listed"
    let all = st.agent(unfiltered)
    doAssert not parseJson(all)["isError"].getBool, all
    doAssert st.idle() and st.shown != nil and st.shown.len == 3,
      "the default component selection did not include all sensors"
    let request = $(%*{"kind": "cmp gather", "cmpInline": il, "cmpCrossline": xl,
      "cmpKind": "vertical"})
    let reply = st.agent(request)
    doAssert not parseJson(reply)["isError"].getBool, reply
    doAssert st.idle(), "the CMP job is still running"
    let first = st.shown
    doAssert st.said("they are drawn from 0") == 0, "a known start was called unknown"
    doAssert first != nil, "the agent command opened no CMP gather"
    doAssert first.gathered and first.len == 2 and first.gathers.len == 1,
      "the CMP command did not open the job's rows as one gather"
    doAssert first.gatherSource(0) == a and first.gatherSource(1) == b and
      first.gatherSourceTrace(0) == 0, "the CMP rows lost their listed source order"
    doAssert not st.log.anyIt(it.source == "CMP gather" and "survey.s" in it.text),
      "the CMP gather tried to open the listed survey file as a seismic file"
    doAssert "CMP gather " & $il & "/" & $xl in first.name, first.name

    block cancelledByUser:
      installSteps()
      defer: setJobHook(nil)
      holdStep(PublishPhase)
      defer: releaseStep(PublishPhase)
      let before = st.said("CMP gather")
      st.apply cmd
      doAssert waitUntil(inStep(PublishPhase).len == 1), "no CMP job reached publication"
      st.apply Command(kind: ckCancelJob, job: inStep(PublishPhase)[0])
      releaseStep(PublishPhase)
      doAssert st.idle() and st.shown.id == first.id
      doAssert st.said("The CMP gather was cancelled.") == 1 and
        st.said("CMP gather") == before + 1, "the cancel was not said once"

    block noTracesOfComponent:
      let unsupported = $(%*{"kind": "cmp gather", "cmpInline": il, "cmpCrossline": xl,
        "cmpKind": "hydrophone"})
      let reply = st.agent(unsupported)
      doAssert not parseJson(reply)["isError"].getBool, reply
      doAssert st.idle() and st.shown.id == first.id and st.log.anyIt(
        it.severity == sevWarning and "gathered 0 traces" in it.text),
        "an empty CMP result replaced the shown record"

    block geometryTable:
      let table = st.geometryPart(TableAsk(panel: int(MainPanel), page: Page(limit: 2)))
      doAssert table["available"].getBool and table["file"].hasKey("cmpGather"),
        "the geometry table did not identify the CMP gather"
      doAssert table["file"]["cmpGather"].getBool and not table["file"]["receiverGather"].getBool,
        "the geometry table labelled the CMP bin as a receiver gather"
      let sourceFile = table["columns"].elems.find(%"sourceFile")
      doAssert sourceFile >= 0, "the CMP geometry table lost source provenance"
      doAssert table["rows"][0][sourceFile] == %a, $table
      doAssert "one fold-map bin ordered by offset" in $table["notes"],
        "the geometry table described the wrong gather"
      doAssert "on a CMP gather" in table["positionCheck"]["why"].getStr,
        "the position check described the wrong gather"

    block sourceEdits:
      let side = st.addPanel()
      st.apply Command(kind: ckShowFile, panel: side, path: a)
      doAssert st.settle(st.sessions.anyIt(it.path == a) and not st.editsChecking(a))
      let source = st.sessions.filterIt(it.path == a)[0]
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, on: true,
        edited: @[first.base])
      doAssert st.settle(st.editsAt(a).has(teKilled, 0) and st.allWritten),
        "a kill made on the CMP gather did not reach its source"
      doAssert st.log.anyIt(it.source == "CMP gather" and "Edited on the CMP gather" in it.text),
        "the CMP edit named a receiver gather"
      st.apply Command(kind: ckEdit, panel: side, edit: teKilled, on: false,
        edited: @[source.base])
      doAssert st.settle(not st.editsAt(first.path).has(teKilled, 0) and st.allWritten),
        "a restore made in the source did not reach the CMP gather"
      st.apply Command(kind: ckEdit, panel: side, edit: teKilled, on: true,
        edited: @[source.base])
      doAssert st.settle(st.editsAt(first.path).has(teKilled, 0) and st.allWritten),
        "a kill made in the source did not reach the CMP gather"
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed, on: true,
        edited: @[first.base + 1])
      doAssert st.settle(st.editsAt(b).has(teReversed, 0) and st.allWritten),
        "a reversal made on the CMP gather did not reach its source"
      var display = st.panel(MainPanel).layers[0].display
      display.firstBreaks = true
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: display)
      st.apply Command(kind: ckDisplay, panel: side, display: display)
      doAssert st.idle()
      st.useLiveAgentLevel(alKeep)
      let verdict = st.agent($(%*{"kind": "pick verdict", "trace": first.base,
        "verdict": "cannot judge", "reason": "no signal"}))
      doAssert not parseJson(verdict)["isError"].getBool, verdict
      doAssert st.settle(st.shownPickMarks(st.findPanel(side)).rows.anyIt(
        it.trace == 0 and it.reason == "no signal")), "the CMP verdict did not reach its source"
      let picks = st.picksPart(TableAsk(panel: int(MainPanel), page: Page(limit: 2)))
      doAssert "one fold-map bin ordered by offset" in $picks["notes"],
        "the pick table described the wrong gather"
      st.useLiveAgentLevel(alChange)

    block reopenAndClose:
      st.apply Command(kind: ckReopen, reopenPath: first.path)
      doAssert st.log.anyIt("no options to reopen" in it.text) and st.shown.id == first.id,
        "the CMP session was reopened as a file"
      st.apply Command(kind: ckClose, file: first.id)
      doAssert st.findSession(first.id) < 0 and st.gathersBound == 0,
        "the closed CMP gather left a session or source binding"
      st.apply cmd
      doAssert st.idle() and st.shown != nil and st.shown.id != first.id,
        "the window command did not gather the bin again"
      doAssert st.editsAt(st.shown.path).has(teKilled, 0), "the new CMP gather hid the source kill"

    block changedSource:
      let older = st.shown
      let side = st.addPanel()
      st.showReplacing(st.findPanel(side), older.id, 0)
      shot(b, 9)
      st.apply cmd
      doAssert st.idle() and st.shown.id != older.id, "the changed source was not gathered"
      st.apply Command(kind: ckEdit, panel: side, edit: teExcluded, on: true,
        edited: @[older.base, older.base + 1])
      doAssert st.log.anyIt("b.sgy has changed on disk since this gather read it: gather again" in
        it.text), "an edit of the old CMP gather was not refused"
      doAssert not st.editsAt(a).has(teExcluded, 0) and not st.editsAt(b).has(teExcluded, 0),
        "an edit of the old CMP gather changed a source"
      st.apply Command(kind: ckClose, file: older.id)

    block rulesAndMoves:
      let movedX = rx + 120
      let moved = grid.location(grid.binAt((sx + movedX) / 2, (sy + ry) / 2))
      doAssert (int(moved.inline), int(moved.crossline)) != (il, xl)
      let shownBefore = st.shown.id
      st.apply Command(kind: ckStationMove, moveLine: 100, movePoint: 101, moveIndex: 1,
        moveX: movedX, moveY: ry)
      st.apply Command(kind: ckTraceRule, ruleLine: 100, rulePoint: 101, ruleIndex: 1,
        ruleComponent: 12, ruleKind: rkKilled, ruleAlways: true, ruleOn: true)
      doAssert st.idle()
      st.apply Command(kind: ckCmpGather, cmpInline: int(moved.inline),
        cmpCrossline: int(moved.crossline), cmpKind: ckVertical)
      doAssert st.idle() and st.shown.id != shownBefore and st.shown.len == 2,
        "the CMP gather did not take the moved traces from their new bin"
      let i = st.shownFile(st.findPanel(MainPanel))
      doAssert st.shown.file.traceKeys(0).rcvX == movedX, "the CMP gather lost the receiver move"
      doAssert st.killedInTraces(i, 0..1) == @[0, 1] and not st.editsAt(b).has(teKilled, 0),
        "the CMP gather did not show a project rule kill as a rule"
      st.apply Command(kind: ckTraceRule, ruleLine: 100, rulePoint: 101, ruleIndex: 1,
        ruleComponent: 12, ruleKind: rkKilled, ruleAlways: true, ruleForget: true)
      st.apply Command(kind: ckStationMove, moveLine: 100, movePoint: 101, moveIndex: 1,
        moveForget: true)
      doAssert st.idle()

    block reloadedSurvey:
      let relationLayer = st.survey.layers.filterIt(it.path == xps)[0].id
      installSteps()
      defer: setJobHook(nil)
      holdStep(PublishPhase)
      defer: releaseStep(PublishPhase)
      let showing = st.shown.id
      st.apply cmd
      doAssert waitUntil(inStep(PublishPhase).len == 1), "no CMP job reached publication"
      let pending = inStep(PublishPhase)[0]
      let told = st.said(Changed)
      st.apply Command(kind: ckUnloadSurvey, layer: relationLayer)
      releaseStep(PublishPhase)
      doAssert waitUntil(st.jobs.info(pending).get.state == jsDone),
        "the old survey's gather did not reach the inbox"
      doAssert st.settle(st.survey.layers.countIt(it.origin == loSurveyFile) == 2 and
        st.jobs.active.len == 0)
      doAssert st.shown.id == showing, "a gather from an unloaded survey opened"
      doAssert st.said(Changed) == told + 1, "the changed survey was not said once"
      st.refused(request, NoGrid)
      st.apply Command(kind: ckLoadSurvey, paths: @[xps])
      doAssert st.settle(st.survey.layers.countIt(it.origin == loSurveyFile) == 3 and
        st.jobs.active.len == 0)
      let older = st.shown.id
      st.apply cmd
      doAssert st.idle() and st.shown.id != older, "reloading the survey left the bin unavailable"

    block otherLayer:
      # an open file's positions are another layer, not another survey: the gather goes on
      installSteps()
      defer: setJobHook(nil)
      holdStep(JoinPhase)
      defer: releaseStep(JoinPhase)
      st.apply cmd
      doAssert waitUntil(inStep(JoinPhase).len == 1), "the CMP job did not start"
      let (revision, told) = (st.survey.revision, st.said(Changed))
      let side = st.addPanel()
      st.apply Command(kind: ckShowFile, panel: side, path: dir / "c.sgy")
      doAssert st.settle(st.survey.revision > revision), "the file brought no layer"
      doAssert st.said(Changed) == told and inStep(JoinPhase).len == 1,
        "an opened file cancelled the gather"
      # and its job takes the grid kept
      holdStep(GridPhase)
      defer: releaseStep(GridPhase)
      releaseStep(JoinPhase)
      doAssert st.settle(st.jobs.active.len == 0 or inStep(GridPhase).len > 0)
      doAssert inStep(GridPhase).len == 0, "the kept grid was laid again"

    let receiver = Command(kind: ckReceiverGather, gatherLine: 100, gatherPoint: 101,
      gatherComponent: -1)
    block receiverRunning:
      installSteps()
      defer: setJobHook(nil)
      holdStep(StationPhase)
      defer: releaseStep(StationPhase)
      st.apply receiver
      doAssert waitUntil(inStep(StationPhase).len == 1), "the receiver job did not start"
      let job = inStep(StationPhase)[0]
      st.refused(request, GatherRunning)
      releaseStep(StationPhase)
      doAssert st.idle() and st.jobs.info(job).get.state == jsDone

    block afterCancel:
      # a cancelled gather of one kind leaves the way free for the other
      installSteps()
      defer: setJobHook(nil)
      holdStep(PublishPhase)
      defer: releaseStep(PublishPhase)
      st.apply cmd
      doAssert waitUntil(inStep(PublishPhase).len == 1), "no CMP job reached publication"
      let (job, showing) = (inStep(PublishPhase)[0], st.shown.id)
      st.apply Command(kind: ckCancelJob, job: job)
      releaseStep(PublishPhase)
      doAssert st.idle() and st.jobs.info(job).get.state == jsCancelled and
        st.shown.id == showing, "the cancelled CMP gather opened"
      st.apply receiver
      doAssert st.idle() and st.shown.id != showing, "no receiver gather after a cancelled CMP one"

    block alreadyRunning:
      installSteps()
      defer: setJobHook(nil)
      holdStep(PublishPhase)
      defer: releaseStep(PublishPhase)
      let showing = st.shown.id
      st.apply cmd
      doAssert waitUntil(inStep(PublishPhase).len == 1), "no CMP job reached publication"
      let job = inStep(PublishPhase)[0]
      st.refused(receiverRequest, GatherRunning)
      let told = st.said(GatherRunning)
      st.apply receiver
      doAssert st.said(GatherRunning) == told + 1, "a receiver ask ran beside the CMP gather"
      st.refused(farBin, GatherRunning)
      releaseStep(PublishPhase)
      doAssert st.idle() and st.jobs.info(job).get.state == jsDone
      doAssert st.shown.id != showing and st.shown.len == 2 and
        st.shown.name.startsWith("CMP gather"), "the first gather did not open"

    block closedSaid:
      # replaced in the panel: closed, said under the gather's own source
      let name = st.shown.name
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: a)
      doAssert st.settle(st.shown != nil and st.shown.path == a)
      doAssert st.log.anyIt(it.source == "CMP gather" and it.text == "The " & name &
        " was closed."), $st.log.toSeq.mapIt(it.source & ": " & it.text)

    block switchedProject:
      installSteps()
      defer: setJobHook(nil)
      holdStep(PublishPhase)
      defer: releaseStep(PublishPhase)
      let reply = st.agent(request)
      doAssert not parseJson(reply)["isError"].getBool, reply
      doAssert waitUntil(inStep(PublishPhase).len == 1), "no CMP job reached publication"
      let pending = inStep(PublishPhase)[0]
      let told = st.said(Changed)
      let next = fx.dir / "Next"
      st.apply Command(kind: ckNewProject, projectPath: next, dataFolders: @[dir])
      doAssert st.settle(st.project.dir == next and st.projectOpening.len == 0)
      releaseStep(PublishPhase)
      doAssert st.idle()
      doAssert st.jobs.info(pending).get.state == jsCancelled and st.sessions.len == 0 and
        st.gathersBound == 0, "switching projects left work or a CMP gather behind"
      doAssert st.said(Changed) == told, "another project was said to be a changed survey"

    proc surveyed(st: var AppState) =
      ## Loads the survey and lists the shots in the project just made.
      st.apply Command(kind: ckLoadSurvey, paths: @[sps.s, sps.r, xps])
      doAssert st.settle(st.survey.layers.countIt(it.origin == loSurveyFile) == 3 and
        st.jobs.active.len == 0)
      st.resize(along, across)
      st.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert st.settle(st.fileList.folder == dir and st.jobs.active.len == 0)

    block receiverSwitched:
      # the old project's receiver job is cancelled and holds up nothing in the next one
      st.surveyed()
      installSteps()
      defer: setJobHook(nil)
      holdStep(StationPhase)
      defer: releaseStep(StationPhase)
      st.apply receiver
      doAssert waitUntil(inStep(StationPhase).len == 1), "the receiver job did not start"
      let pending = inStep(StationPhase)[0]
      let next = fx.dir / "After receiver"
      st.apply Command(kind: ckNewProject, projectPath: next, dataFolders: @[dir])
      doAssert st.settle(st.project.dir == next and st.projectOpening.len == 0)
      st.refused(request, NoSurvey)
      let reply = st.agent("""{"kind":"receiver gather","gatherLine":999,"gatherPoint":999,""" &
        """"gatherComponent":-1}""")
      doAssert GatherRunning notin reply, "the old project's gather refused a new one: " & reply
      releaseStep(StationPhase)
      doAssert waitUntil(cameBack(pending)) and st.idle()
      doAssert st.jobs.info(pending).get.state == jsCancelled,
        "the old project's receiver gather ran to its end"
      doAssert st.sessions.len == 0 and st.gathersBound == 0,
        "the old project's receiver gather opened"

    block receiverAnswerLate:
      # an answer posted before the project closed and read after it
      st.surveyed()
      let before = st.jobs.list.mapIt(it.id)
      st.apply receiver
      let started = st.jobs.list.filterIt(it.id notin before)
      doAssert started.len == 1, "the receiver ask started no job"
      doAssert waitUntil(st.jobs.info(started[0].id).get.state == jsDone)
      st.apply Command(kind: ckCloseProject)
      doAssert not st.inProject and st.idle()
      doAssert st.sessions.len == 0 and st.gathersBound == 0,
        "the closed project's receiver gather opened"
      let next = fx.dir / "After answer"
      st.apply Command(kind: ckNewProject, projectPath: next, dataFolders: @[dir])
      doAssert st.settle(st.project.dir == next and st.projectOpening.len == 0)

    block closedProject:
      st.surveyed()
      installSteps()
      defer: setJobHook(nil)
      holdStep(PublishPhase)
      defer: releaseStep(PublishPhase)
      let reply = st.agent(request)
      doAssert not parseJson(reply)["isError"].getBool, reply
      doAssert waitUntil(inStep(PublishPhase).len == 1), "no CMP job reached publication"
      let pending = inStep(PublishPhase)[0]
      let told = st.said(Changed)
      st.apply Command(kind: ckCloseProject)
      doAssert not st.inProject, "the CMP job kept the project open"
      releaseStep(PublishPhase)
      doAssert st.idle()
      doAssert st.jobs.info(pending).get.state == jsCancelled and st.sessions.len == 0 and
        st.gathersBound == 0, "closing the project left work or a CMP gather behind"
      doAssert st.said(Changed) == told, "the closed project was said to be a changed survey"

    block imported:
      # an agent's import at this level is for the map alone: the project keeps nothing of it
      let matched = fx.dir / "Matched"
      st.apply Command(kind: ckNewProject, projectPath: matched, dataFolders: @[dir])
      doAssert st.settle(st.project.dir == matched and st.projectOpening.len == 0)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: a)
      doAssert st.settle(st.shown != nil and st.shown.path == a and st.jobs.active.len == 0)
      block:
        let phase = "reading " & sps.s.extractFilename & " (1 of 3)"
        installSteps()
        defer: setJobHook(nil)
        holdStep(phase)
        defer: releaseStep(phase)
        st.apply Command(kind: ckJoin, origin: coAgent, joinFile: st.shown.id, joinFiles: @[
          JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
          JoinFile(path: xps, kind: jkSps)])
        doAssert st.settle(inStep(phase).len == 1), "the import does not read the survey"
        st.refused(basic, Loading)
      doAssert st.idle() and not st.importing

    block restoredAndUpdated:
      # a survey kept in the project: an ask while it is restored, and while it is updated
      let kept = fx.dir / "Kept"
      st.apply Command(kind: ckNewProject, projectPath: kept, dataFolders: @[dir])
      doAssert st.settle(st.project.dir == kept and st.projectOpening.len == 0)
      let own = fx.dir / "own.s"
      copyFile(sps.s, own)
      st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: own, kind: jkSps),
        JoinFile(path: sps.r, kind: jkSps), JoinFile(path: xps, kind: jkSps)])
      doAssert st.idle() and st.project.survey == srLoaded, $st.log.toSeq.mapIt(it.text)
      st.apply Command(kind: ckCloseProject)
      doAssert st.idle() and not st.inProject
      sleep 20 # a later modification time than the one stored at import
      let original = open(own, fmAppend)
      original.write "\n"
      original.close()
      block:
        const phase = "making the survey kept in the project"
        installSteps()
        defer: setJobHook(nil)
        holdStep(phase)
        defer: releaseStep(phase)
        st.apply Command(kind: ckOpenProject, projectPath: kept)
        doAssert waitUntil(block:
          discard st.drainInbox()
          st.project.dir == kept), "the project did not open"
        doAssert st.projectSurveyLoading and st.project.survey != srLoading,
          "missed the first drain before the restore"
        st.refused(basic, Loading)
        st.refused(receiverRequest, "the survey is still loading: ask for the receiver gather " &
          "again when it is on the map.")
        doAssert st.settle(inStep(phase).len == 1), "the survey was not restored"
        st.refused(basic, Loading)
      doAssert st.settle(st.project.survey == srLoaded and st.project.offer and
        st.jobs.active.len == 0), "the project did not open with a changed original"
      st.apply Command(kind: ckUpdateSurvey)
      doAssert st.project.survey == srKeeping, "the update did not start"
      st.refused(basic, Updating)
      doAssert st.idle()

    block missingStations:
      let bare = fx.dir / "Bare"
      st.apply Command(kind: ckNewProject, projectPath: bare, dataFolders: @[dir])
      doAssert st.settle(st.project.dir == bare and st.projectOpening.len == 0)
      st.apply Command(kind: ckLoadSurvey, paths: @[sps.s, xps])
      doAssert st.settle(st.survey.layers.countIt(it.origin == loSurveyFile) == 2 and
        st.jobs.active.len == 0)
      st.refused(basic, NoPlaces)

    when HaveCoords:
      block angularProject:
        let angular = fx.dir / "Geographic"
        st.apply Command(kind: ckNewProject, projectPath: angular)
        doAssert st.settle(st.project.dir == angular and st.projectOpening.len == 0)
        st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:4326")
        doAssert st.settle(st.project.doc.crs.isSome and st.project.doc.crs.get.unit == "degrees")
        for path in [sps.s, sps.r, xps]:
          st.apply Command(kind: ckChooseCrs,
            crsChoice: CrsChoice(path: path, code: "EPSG:32614", byHand: true))
        doAssert st.idle()
        st.apply Command(kind: ckLoadSurvey, paths: @[sps.s, sps.r, xps])
        doAssert st.idle()
        doAssert st.survey.layers.countIt(it.origin == loSurveyFile) == 3,
          $st.log.toSeq.mapIt(it.text)
        st.refused(basic, "CMP gathers need a project coordinate system in length units.")

when isMainModule:
  main()
