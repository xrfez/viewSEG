## What a survey file's headers say of its coordinate system is on its layer after the project
## is opened again: the layers are made from the project's own copy of the file, and its first
## bytes give the proposal the chooser shows (as when the file was first loaded).
##
## A project is made, a survey whose S file states a datum, a projection and a zone is joined
## into it, the program ends; a new run opens the project: the layer of the S file keeps
## those words and its unit.
##
## Seen to fail: with the restore not keeping the headers' words, `headCrs.datum` was empty
## after the reopen.
##
## Quick; headless.

import std/[os, strutils]
import parseSEG
import viewSEG/core/[inbox, jobs, project, state, survey, surveyunit]
import utils/[fixtures, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc headOf(st: AppState; name: string): int =
  for i, l in st.survey.layers:
    if l.origin == loSurveyFile and l.path.extractFilename == name: return i
  -1

proc main*() =
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let record = field / "stations-only.sgd"
    moveFile(fx.stationsSegd(), record)
    let survey = fx.surveySps()
    var sf = readSps(survey.s)
    for (code, what, data) in [("12", "Geodetic datum spheroid", "NAD83;"),
        ("18", "Projection type", "State Plane Coordinate System;"),
        ("19", "Zone", "Texas South Central;"), ("20", "Description of grid units",
        "US survey feet;")]:
      sf.headers.add SpsHeader(code: code, description: what, data: data)
    sf.order.setLen 0 # headers first, then the records
    doAssert writeSps(sf, survey.s).len == 0
    let job = fx.dir / "Job"
    let config = fx.dir / "config"
    block made:
      var st = start(config)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
      doAssert st.settle(st.sessions.len >= 1 and st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      let before = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: @[
        JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
        JoinFile(path: survey.x, kind: jkSps)])
      doAssert st.settle(st.joinReport.serial > before and not st.importing)
      doAssert st.settle(st.project.survey == srLoaded and st.project.doc.hasSurvey and
        not st.oFileRunning), "the survey was not kept"
      let i = st.headOf("survey.s")
      doAssert i >= 0 and st.survey.layers[i].headCrs.datum == "NAD83",
        "the first load did not keep the headers' words"
      st.shutdown()
    block reopened:
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.project.survey == srLoaded and
        st.headOf("survey.s") >= 0), "the survey did not come back"
      let l = st.survey.layers[st.headOf("survey.s")]
      doAssert l.headCrs.datum == "NAD83" and l.headCrs.zone == "Texas South Central" and
        l.headCrs.projection == "State Plane Coordinate System", $l.headCrs
      doAssert l.headUnit == suUsFeet, $l.headUnit
      st.shutdown()
  echo "tprojectheadcrs: ok"

when isMainModule: main()
