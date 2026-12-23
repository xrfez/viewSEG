## One Open request can load multiple survey files identified by separate probes.
## Checking survey admission at each probe refused S while the same Open loaded R.

import std/[json, options, os, sequtils, strutils]
import viewSEG/core/state {.all.}
from viewSEG/remote/tools import Frontend, runCommand
import utils/[fixtures, waiting]

const Busy = "Survey work is running: try again when it ends"
var probeGate, refusedGate: Gate

proc openFiles(st: var AppState; paths: seq[string]) =
  var applied = false
  let reply = st.runCommand(Frontend(), $(%*{"kind": "open", "paths": paths}), applied)
  doAssert applied and not parseJson(reply)["isError"].getBool, reply

proc probing(st: AppState; path: string): bool =
  let title = "Open " & path.extractFilename
  st.jobs.active.anyIt(it.spec.title == title)

proc main*() =
  block:
    withFixtures fx:
      let survey = fx.surveySps()
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      st.useLiveAgentLevel(alChange)
      probeGate.close()
      let blocker = st.jobs.submit(JobSpec(title: "Hold Open probes", lane: jlInteractive),
        proc (ctx: JobContext) {.gcsafe.} = probeGate.waitAt(ctx))
      try:
        doAssert waitUntil(st.jobs.info(blocker).get.state == jsRunning)
        st.openFiles(@[survey.r, survey.s])
        st.openFiles(@[survey.x])
      finally:
        probeGate.open()
      # Take both probes together. Loading R is still active when S is admitted.
      doAssert waitUntil(st.jobs.active.len == 0)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.survey.findFile(survey.r) >= 0
      doAssert st.survey.findFile(survey.s) >= 0, "the same Open refused the S file"
      doAssert st.survey.findFile(survey.x) < 0, "a different Open joined the first request"
      var refusals = 0
      for e in st.log:
        if Busy in e.text: inc refusals
      doAssert refusals == 1, "only the different Open should have been refused"
      discard st.shutdown()

  block:
    withFixtures fx:
      let survey = fx.surveySps()
      let other = fx.dir / "other.r"
      let listed = fx.dir / "listed" / "listed.r"
      createDir(listed.parentDir)
      writeFile(listed, readFile(survey.r))
      writeFile(other, readFile(survey.r))
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      st.useLiveAgentLevel(alChange)
      st.apply Command(kind: ckBrowse, paths: @[listed], origin: coAgent)
      doAssert st.settle(st.survey.findFile(listed) >= 0 and st.jobs.active.len == 0)
      doAssert st.listedSurvey(listed) and not st.listedSurvey(survey.s)
      st.apply Command(kind: ckClearSurvey)
      doAssert st.settle(st.survey.findFile(listed) < 0 and st.jobs.active.len == 0)
      probeGate.close()
      refusedGate.close()
      let blocker = st.jobs.submit(JobSpec(title: "Hold S probe", lane: jlBackground,
        exclusive: @[survey.s]), proc (ctx: JobContext) {.gcsafe.} = probeGate.waitAt(ctx))
      let second = st.jobs.submit(JobSpec(title: "Hold other R probe", lane: jlHashes,
        exclusive: @[other]), proc (ctx: JobContext) {.gcsafe.} = refusedGate.waitAt(ctx))
      try:
        doAssert waitUntil(st.jobs.info(blocker).get.state == jsRunning and
          st.jobs.info(second).get.state == jsRunning)
        st.openFiles(@[listed, survey.s])
        doAssert st.settle(st.survey.findFile(listed) >= 0 and not st.surveyLoading(listed))
        st.openFiles(@[survey.x, other])
        doAssert st.settle(not st.probing(survey.x))
        doAssert st.log[st.log.len - 1].text == Busy,
          "another Open was admitted while the first still had a probe pending"
        probeGate.open()
        doAssert st.settle(st.survey.findFile(survey.s) >= 0 and not st.surveyLoading(survey.s))
        doAssert st.survey.findFile(survey.x) < 0
        let before = st.log.len
        refusedGate.open()
        doAssert st.settle(st.jobs.active.len == 0)
        doAssert st.survey.findFile(other) < 0, "a refused Open later accepted another file"
        for i in before ..< st.log.len:
          doAssert Busy notin st.log[i].text, "the same Open reported the refusal twice"
        st.openFiles(@[survey.x, other])
        doAssert st.settle(st.survey.findFile(survey.x) >= 0 and st.survey.findFile(other) >= 0 and
          st.jobs.active.len == 0), "Open could not be retried after the prior request ended"
      finally:
        probeGate.open()
        refusedGate.open()
      discard st.shutdown()

when isMainModule:
  main()
