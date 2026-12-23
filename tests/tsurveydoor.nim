## Routing single-file opens straight to the load left no file for Import survey.
## Treating every open probe as a window show diverted ckOpen from the map.
## Dropping the origin check diverted agent shows. Checking for busy work first
## kept the file out of Import survey. Adding every offer queued duplicate rows.
## Taking the result of a superseded probe offered a file the user had left.
## Skipping direct-load admission let an agent open a survey during an import.
## A project change that forgot the survey draft but not the door handed the old project's
## file to the next one. Suppressing a pending open at first New lost the offer even
## after a Files row click or a direct Open. Without renewal, show file lost it too.
## Clearing the queue with the draft lost a waiting offer on Clear survey.

import std/[assertions, options, os, sequtils, strutils]
import viewSEG/core/state
from viewSEG/core/reads/survey import listedSurvey
import utils/[fixtures, waiting]

const Busy = "Survey work is running: try again when it ends"

var importGate, fileGate: Gate

proc shownPath(st: AppState): string =
  let i = st.shownFile(st.findPanel(MainPanel))
  if i >= 0: result = st.sessions[i].path

proc checkNotLoaded(st: AppState; path: string) =
  doAssert st.survey.findFile(path) < 0, "offered survey reached the map"
  let title = "Load " & path.extractFilename
  doAssert not st.jobs.list.anyIt(it.spec.title == title), "offered survey started a Load job"

type Switch = enum
  swFirstNew = "first New"
  swFirstOpen = "first Open"
  swReplaceNew = "New"
  swReplaceOpen = "Open"
  swClose = "Close project"

proc settleProject(st: var AppState; dir: string) =
  doAssert st.settle(st.project.dir == dir and st.projectOpening.len == 0),
    "the project was not opened: " & dir

proc begin(change: Switch; root: string): AppState =
  ## A run in the project `change` starts from; none for a first New or a first Open.
  result = initAppState()
  if change notin {swFirstNew, swFirstOpen}:
    let dir = root / ($change & " from")
    result.apply Command(kind: ckNewProject, projectPath: dir)
    result.settleProject(dir)

proc make(st: var AppState; change: Switch; root, other: string) =
  ## Changes the project, and waits until the new one is in place. `other` is what an
  ## Open opens.
  let dir = root / ($change & " to")
  case change
  of swFirstNew, swReplaceNew:
    st.apply Command(kind: ckNewProject, projectPath: dir)
    st.settleProject(dir)
  of swFirstOpen, swReplaceOpen:
    st.apply Command(kind: ckOpenProject, projectPath: other)
    st.settleProject(other)
  of swClose:
    st.apply Command(kind: ckCloseProject)
    st.settleProject("")

proc holdFile(st: var AppState; path: string) =
  ## Keeps the open job of `path` queued until `fileGate` opens.
  fileGate.close()
  let job = st.jobs.submit(JobSpec(title: "Hold the survey file", lane: jlBackground,
    exclusive: @[path]), proc (ctx: JobContext) {.gcsafe.} = fileGate.waitAt(ctx))
  doAssert waitUntil(st.jobs.info(job).get.state == jsRunning)

proc checkProjectChange(root, record, listed, unlisted: string) =
  let folder = listed.parentDir
  let other = root / "other"
  block:
    var st = initAppState()
    defer: st.shutdown()
    st.apply Command(kind: ckNewProject, projectPath: other)
    st.settleProject(other)

  for change in Switch:
    block waiting:
      var st = begin(change, root / "waiting")
      defer: st.shutdown()
      st.apply Command(kind: ckBrowse, paths: @[folder])
      doAssert st.settle(st.listedSurvey(listed) and not st.fileList.scanning)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: listed)
      doAssert st.surveyOffers == @[listed]
      st.make(change, root / "waiting", other)
      doAssert st.surveyOffers.len == 0, $change & " kept a waiting survey file"
      st.checkNotLoaded(listed)

    block probing:
      var st = begin(change, root / "probing")
      defer: st.shutdown()
      st.holdFile(unlisted)
      try:
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: unlisted)
        st.make(change, root / "probing", other)
      finally:
        fileGate.open()
      doAssert st.settle(st.jobs.active.len == 0)
      if change == swFirstNew:
        doAssert st.surveyOffers == @[unlisted], "first New lost a survey file being opened"
      else:
        doAssert st.surveyOffers.len == 0, $change & " offered the old project's probe"
      st.checkNotLoaded(unlisted)

  for cmd in [
      Command(kind: ckLoadSurvey, paths: @[listed]),
      Command(kind: ckShowFile, panel: MainPanel, path: unlisted, origin: coAgent),
      Command(kind: ckOpen, paths: @[unlisted], origin: coAgent)]:
    let row = cmd.kind == ckLoadSurvey
    let path = if row: listed else: unlisted
    var st = initAppState()
    defer: st.shutdown()
    st.holdFile(path)
    try:
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path, listFolder: row)
      st.make(swFirstNew, root / $cmd.kind, other)
      if row:
        # Files sends Load for a row whose file is still opening.
        doAssert st.settle(st.listedSurvey(path) and not st.fileList.scanning)
      else:
        doAssert not st.listedSurvey(path)
      doAssert st.surveyLoading(path)
      st.apply cmd
    finally:
      fileGate.open()
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert st.surveyOffers == @[path] or st.survey.findFile(path) >= 0,
      $cmd.kind & " left neither an offer nor a load after first New"

  block seismicStays:
    var st = begin(swFirstNew, root / "seismic")
    defer: st.shutdown()
    st.holdFile(record)
    try:
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
      st.make(swFirstNew, root / "seismic", other)
    finally:
      fileGate.open()
    doAssert st.settle(st.shownPath == record), "first New dropped a seismic file being opened"

  block clearSurvey:
    # The project stays, so a probe under way keeps its request.
    var st = initAppState()
    defer: st.shutdown()
    st.apply Command(kind: ckBrowse, paths: @[folder])
    doAssert st.settle(st.listedSurvey(listed) and not st.fileList.scanning)
    st.apply Command(kind: ckLoadSurvey, paths: @[listed])
    doAssert st.settle(st.survey.findFile(listed) >= 0 and st.jobs.active.len == 0)
    st.holdFile(unlisted)
    try:
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: listed)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: unlisted)
      doAssert st.surveyOffers == @[listed]
      st.apply Command(kind: ckClearSurvey)
      doAssert st.survey.findFile(listed) < 0, "the survey was not cleared"
      doAssert st.takeSurveyOffers() == @[listed], "Clear survey dropped a waiting survey file"
    finally:
      fileGate.open()
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert st.surveyOffers == @[unlisted], "Clear survey dropped a probe under way"

proc main*() =
  withFixtures fx:
    let survey = fx.surveySps()
    let folder = fx.dir / "listed"
    createDir(folder)
    let record = folder / "record.sgy"
    copyFile(fx.surveySegy(), record)
    let listed = folder / "listed.r"
    copyFile(survey.r, listed)
    let unlisted = fx.dir / "unlisted.txt"
    copyFile(survey.r, unlisted)

    block projectChange:
      checkProjectChange(fx.dir / "projects", record, listed, unlisted)

    block windowShows:
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: record, listFolder: true)
      doAssert st.settle(st.shownPath == record and not st.fileList.scanning and
        st.jobs.active.len == 0)
      doAssert st.listedSurvey(listed) and not st.listedSurvey(unlisted)
      for path in [listed, unlisted]:
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(st.jobs.active.len == 0)
        doAssert st.surveyOffers == @[path], "show file did not offer " & path.extractFilename
        st.checkNotLoaded(path)
        doAssert st.shownPath == record and st.fileList.chosen == record
        doAssert st.takeSurveyOffers() == @[path]
        doAssert st.surveyOffers.len == 0

      st.apply Command(kind: ckShowTrace, panel: MainPanel, path: listed, traceIndex: 0)
      doAssert st.surveyOffers == @[listed], "show trace did not offer the listed survey"
      let alias = folder & DirSep & "." & DirSep & "listed.r"
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: alias)
      doAssert st.surveyOffers == @[listed], "the same canonical path was offered twice"
      st.apply Command(kind: ckShowTrace, panel: MainPanel, path: unlisted, traceIndex: 0)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.takeSurveyOffers() == @[listed, unlisted], "show trace lost the unlisted survey"
      doAssert st.surveyOffers.len == 0
      st.checkNotLoaded(listed)
      st.checkNotLoaded(unlisted)
      doAssert st.shownPath == record and st.fileList.chosen == record
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: unlisted)
      doAssert waitUntil(st.jobs.active.len == 0), "the survey probe did not finish"
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.surveyOffers.len == 0, "a superseded probe offered a survey"

    block directLoads:
      for cmd in [
          Command(kind: ckShowFile, panel: MainPanel, path: listed, origin: coAgent),
          Command(kind: ckShowFile, panel: MainPanel, path: unlisted, origin: coAgent),
          Command(kind: ckShowTrace, panel: MainPanel, path: listed, origin: coAgent),
          Command(kind: ckOpen, paths: @[unlisted]),
          Command(kind: ckOpen, paths: @[unlisted], origin: coAgent),
          Command(kind: ckLoadSurvey, paths: @[unlisted], origin: coAgent)]:
        var st = initAppState()
        defer: st.shutdown()
        st.apply Command(kind: ckBrowse, paths: @[folder])
        doAssert st.settle(not st.fileList.scanning and st.jobs.active.len == 0)
        doAssert st.listedSurvey(listed) and not st.listedSurvey(unlisted)
        let path = if cmd.kind in {ckShowFile, ckShowTrace}: cmd.path else: unlisted
        st.apply cmd
        doAssert st.settle(st.jobs.active.len == 0)
        doAssert st.surveyOffers.len == 0, $cmd.kind & " offered a direct load"
        doAssert st.survey.findFile(path) >= 0, $cmd.kind & " did not load " & path.extractFilename

    block duringImport:
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckBrowse, paths: @[folder])
      doAssert st.settle(not st.fileList.scanning and st.jobs.active.len == 0)
      importGate.close()
      let hold = st.jobs.submit(JobSpec(title: "Hold the survey source file", lane: jlBackground,
        exclusive: @[survey.s]), proc (ctx: JobContext) {.gcsafe.} = importGate.waitAt(ctx))
      try:
        doAssert waitUntil(st.jobs.info(hold).get.state == jsRunning)
        st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: survey.s, kind: jkSps)])
        doAssert st.importing, "the import was not in progress"
        let before = st.log.nextSerial
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: listed)
        doAssert st.takeSurveyOffers() == @[listed], "busy import refused a listed show"
        st.apply Command(kind: ckShowTrace, panel: MainPanel, path: listed)
        doAssert st.takeSurveyOffers() == @[listed], "busy import refused show trace"
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: unlisted, listFolder: true)
        let title = "Open " & unlisted.extractFilename
        doAssert st.settle(not st.jobs.active.anyIt(it.spec.title == title) and
          not st.fileList.scanning)
        doAssert st.takeSurveyOffers() == @[unlisted], "busy import refused an open probe"
        doAssert st.importing
        for entry in st.log.since(before):
          doAssert Busy notin entry.text, "a window offer logged a busy refusal"

        # The last show listed a new folder. Exercise both direct-load routes there.
        doAssert st.settle(st.listedSurvey(unlisted) and not st.listedSurvey(listed)),
          "the opened file's folder was not listed"
        for path in [unlisted, listed]:
          let beforeAgent = st.log.nextSerial
          st.apply Command(kind: ckShowFile, panel: MainPanel, path: path, origin: coAgent)
          let probe = "Open " & path.extractFilename
          doAssert st.settle(not st.jobs.active.anyIt(it.spec.title == probe))
          var refused = false
          for entry in st.log.since(beforeAgent):
            refused = refused or entry.text == Busy
          doAssert refused, "busy agent load was not refused for " & path.extractFilename
        doAssert st.surveyOffers.len == 0
        st.checkNotLoaded(listed)
        st.checkNotLoaded(unlisted)
      finally:
        importGate.open()
      doAssert st.settle(st.jobs.active.len == 0)

when isMainModule:
  main()
