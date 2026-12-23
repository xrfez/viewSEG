## Routing single-file opens straight to the load left no file for Import survey.
## Treating every open probe as a window show diverted ckOpen from the map.
## Dropping the origin check diverted agent shows. Checking for busy work first
## kept the file out of Import survey. Adding every offer queued duplicate rows.
## Taking the result of a superseded probe offered the file after it was withdrawn.
## Skipping direct-load admission let an agent open a survey during an import.

import std/[assertions, options, os, sequtils, strutils]
import viewSEG/core/state
from viewSEG/core/reads/survey import listedSurvey
import utils/[fixtures, waiting]

const Busy = "Survey work is running: try again when it ends"

var importGate: Gate

proc shownPath(st: AppState): string =
  let i = st.shownFile(st.findPanel(MainPanel))
  if i >= 0: result = st.sessions[i].path

proc checkNotLoaded(st: AppState; path: string) =
  doAssert st.survey.findFile(path) < 0, "offered survey reached the map"
  let title = "Load " & path.extractFilename
  doAssert not st.jobs.list.anyIt(it.spec.title == title), "offered survey started a Load job"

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
