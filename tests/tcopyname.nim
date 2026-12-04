## A new survey file with the same name as a kept copy gets a distinct copy name.
## Seen to fail first: with kept copies not reserved before the import loop, the new source
## overwrites the kept receiver copy when its name comes first.

import std/[os, strutils]
import parseSEG
import viewSEG/core/[join, state]
import utils/[fixtures, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc main*() =
  withFixtures fx:
    let input = fx.surveySps()
    let receiver = fx.dir / "points.sps"
    let source = fx.dir / "new" / "points.sps"
    createDir(source.parentDir)
    copyFile(input.r, receiver)
    copyFile(input.s, source)

    var st = initAppState()
    st.rememberFilesIn(fx.dir / "config")
    let job = fx.dir / "project"
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.projectOpening.len == 0)
    st.apply Command(kind: ckJoin, joinFile: NoSession,
      joinFiles: @[JoinFile(path: receiver, kind: jkSps)])
    doAssert st.settle(st.project.survey == srLoaded and st.project.doc.survey.len == 1 and
      st.jobs.active.len == 0), "the receiver file was not kept"

    let kept = job / "survey" / "files" / "points.sps"
    doAssert fileExists(kept), "the receiver copy is missing"
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
      JoinFile(path: source, kind: jkSps),
      JoinFile(path: kept, kind: jkSps)])
    doAssert st.settle(st.project.survey == srLoaded and st.project.doc.survey.len == 2 and
      st.jobs.active.len == 0), "the two copies were not kept: " & st.project.surveyNote

    let copies = st.project.doc.survey
    doAssert copies[0].copy != copies[1].copy, "both entries name one copy"
    doAssert copies[0].copy.extractFilename == "points-2.sps",
      "the new source did not get a free name: " & copies[0].copy
    doAssert copies[1].copy.extractFilename == "points.sps"
    doAssert readFile(job / copies[0].copy) == readFile(source), "the source copy was overwritten"
    doAssert readFile(job / copies[1].copy) == readFile(receiver),
      "the kept receiver copy was overwritten"
    st.flushFiles()
    st.shutdown()

when isMainModule:
  main()
