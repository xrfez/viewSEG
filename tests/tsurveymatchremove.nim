## Jobs refuses removal of a queued survey match and accepts its Cancel.
## Before limiting waiting removal, Jobs removed the queued match.
## Without a cancellation ending, both matches left the import busy.

import std/[options, os, strutils]
import viewSEG/core/state {.all.}
from viewSEG/core/flows/survey import endJoin
import utils/[fixtures, waiting]

proc main*() =
  var stuck: seq[string]
  for automatic in [true, false]:
    withFixtures fx:
      let seismic = fx.stationsSegd()
      let survey = fx.surveySps()
      let files = @[JoinFile(path: survey.s, kind: jkSps),
        JoinFile(path: survey.r, kind: jkSps)]
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      if automatic:
        st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Project")
        doAssert st.settle(st.inProject and st.jobs.active.len == 0)
        st.apply Command(kind: ckJoin, joinFiles: files)
        doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      else:
        st.apply Command(kind: ckLoadSurvey, paths: @[survey.s])
        doAssert st.settle(st.survey.findFile(survey.s) >= 0 and st.jobs.active.len == 0)
      doAssert st.jobs.hold(seismic)
      try:
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: seismic)
        doAssert st.settle(st.sessions.len == 1)
        if not automatic:
          st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: files)
        doAssert st.settle(st.joinUnderWay.step == jpJoining and st.joinUnderWay.job != NoJob)
        let match = st.joinUnderWay.job
        doAssert st.jobs.info(match).get.state == jsQueued
        let other = st.jobs.submit(JobSpec(title: "Queued work", lane: jlInteractive,
          exclusive: @[seismic]), proc (ctx: JobContext) {.gcsafe.} = discard)
        st.apply Command(kind: ckRemoveJob, job: other)
        doAssert st.jobs.info(other).get.state == jsQueued, "Jobs removed unrelated work"
        st.apply Command(kind: ckRemoveJob, job: match)
        doAssert st.jobs.info(match).isSome, "Jobs removed the queued match"
        doAssert st.jobs.info(match).get.state == jsQueued
        st.apply Command(kind: ckCancelJob, job: match)
        discard st.drainInbox()
        let cancelled = st.joinReport.outcome == joCancelled
        st.apply Command(kind: ckClearSurvey)
        if st.importing or not cancelled or st.surveyInEffect:
          stuck.add(if automatic: "automatic project match" else: "explicit import")
        # Release the stale import on failure so the test can check both paths and quit.
        if st.importing: st.endJoin(joCancelled)
      finally:
        discard st.jobs.release(seismic)
      doAssert st.shutdown(), "Quit did not finish after cancelling the match"
  doAssert stuck.len == 0, "Clear stayed busy after cancelling " & stuck.join(" and ")

when isMainModule:
  main()
