## A failed final flush of an updated survey copy leaves the old copy in place.
## Seen to fail: with `flushFile` unchecked, the test misses the error report; the published
## copy still matches all 365 source bytes.
import std/[atomics, os, strutils, times]
import parseSEG
import viewSEG/core/[filesystem, state]
import utils/[fixtures, waiting]

var copyWrites: Atomic[int]

proc failFinalCopyFlush(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foWrite and path.endsWith(".tmp") and path.contains("survey.s."):
    copyWrites.atomicInc(1)
    if copyWrites.load() == 2:
      raise newException(OSError, "drive gone (simulated)")

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc main*() =
  ## Checks that a failed final flush is reported and leaves the old survey copy intact.
  withFixtures fx:
    let survey = fx.surveySps()
    let job = fx.dir / "Job"
    let config = fx.dir / "config"
    var st = initAppState()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.projectOpening.len == 0)
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
      JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
      JoinFile(path: survey.x, kind: jkSps)])
    doAssert st.settle(st.project.survey == srLoaded and st.project.doc.hasStore and
      not st.project.doc.hasImport)
    let copyPath = job / "survey" / "files" / "survey.s"
    let before = readFile(copyPath)

    var sf = readSps(survey.s)
    var point = sf.points[^1]
    point.point += 1
    point.pointName = ""
    point.easting += 50
    sf.points.add point
    sf.order.setLen 0
    sleep 20
    doAssert writeSps(sf, survey.s).len == 0

    st.shutdown()
    var again = initAppState()
    again.rememberFilesIn(config)
    again.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert again.settle(again.inProject and again.project.survey == srLoaded and
      again.project.offer)
    copyWrites.store(0)
    setFsHook(failFinalCopyFlush)
    again.apply Command(kind: ckUpdateSurvey)
    let ended = again.settle(again.jobs.active.len == 0)
    setFsHook(nil)
    doAssert ended, "the update job did not end"
    var copyErrorReports = 0
    for entry in again.log:
      if entry.severity == sevError and entry.source == "project" and
          "drive gone (simulated)" in entry.text:
        inc copyErrorReports
    doAssert copyErrorReports == 1,
      "the project did not report the copy error exactly once: " & $again.log
    doAssert readFile(copyPath) == before, "the short copy replaced the old one"
    for f in walkFiles(job / "survey" / "files" / "*.tmp"):
      doAssert false, "a temporary file is left: " & f
    again.shutdown()

when isMainModule: main()
