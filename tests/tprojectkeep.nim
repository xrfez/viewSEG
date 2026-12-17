## Reopen restores the held survey while the original-file check is still queued.
## A touched original's new time is recorded, and its check does not delay a seismic hash.
## Moving the original checks into the open job made reopen wait for the original.
## Import and reopen preserve older folders and their contents.

import std/[options, os, sequtils, times]
import viewSEG/core/[project, state]
import utils/[fixtures, records, steps, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc importSurvey(st: var AppState; survey: tuple[s, r, x: string]) =
  st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
    JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
    JoinFile(path: survey.x, kind: jkSps)])

proc main*() =

  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let survey = fx.surveySps()
    let config = fx.dir / "config"
    installSteps()
    block originalsApart:
      # A touched original (a new time, the same bytes): the open does not wait for
      # it, it is looked at on a job of its own, and its new time is recorded.
      let job = fx.dir / "Job touch"
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
      st.importSurvey(survey)
      doAssert st.settle(st.project.survey == srLoaded and
        st.project.doc.survey.len == 4 and st.jobs.active.len == 0)
      st.flushFiles()
      st.shutdown()
      let t1 = initTime(getTime().toUnix - 5000, 0)
      setLastModificationTime(survey.s, t1)
      holdStep("looking at survey.s")
      var again = start(config)
      again.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert again.settle(again.inProject and again.project.survey == srLoaded),
        "the open waited for an original"
      let source = again.project.doc.survey.mapIt(it.original.absolute).find(survey.s)
      doAssert source >= 0 and again.project.originals[source].state == osLooking,
        "the survey restore waited for the original's check"
      # the held look at an original delays no data file's hash
      let data = field / "d.sgy"
      copyFile(fx.manyTracesSegy(200, 40), data)
      again.apply Command(kind: ckShowFile, panel: MainPanel, path: data)
      doAssert again.settle(again.sessions.len >= 1 and again.decided(data) and
        again.panel(MainPanel).laidOut)
      again.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[again.sessions[0].base + 3], on: true) # a record to confirm
      # (within StallAfter: past it the lane would give the hash a runner of its own)
      doAssert waitUntil((discard again.drainInbox(); again.persist();
        rowAtDb(again.recordsFile, data).isSome and
          rowAtDb(again.recordsFile, data).get.full.isSome),
        initDuration(seconds = 2)) and
        inStep("looking at survey.s").len == 1, "the hash waited for the original's look"
      releaseStep("looking at survey.s")
      doAssert again.settle(again.project.originals[source].state == osAsCopied),
        "the originals were not looked at afterwards"
      doAssert again.project.doc.survey[source].modified == t1, "the new time was not recorded"
      again.shutdown()

    block olderFolders:
      let job = fx.dir / "Job with older survey files"
      let folder = job / "survey"
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
      createDir(folder / "files")
      createDir(folder / "made")
      createDir(job / "cache")
      createDir(job / "files")
      let oldFiles = [folder / "survey.bin", folder / "files" / "survey.s",
        folder / "made" / "survey.ops", job / "cache" / "notes.txt", job / "files" / "notes.txt"]
      for path in oldFiles:
        writeFile(path, "older project file")
      st.importSurvey(survey)
      doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      for path in oldFiles:
        doAssert readFile(path) == "older project file", "import changed " & path
      st.shutdown()
      var reopened = start(config)
      reopened.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert reopened.settle(reopened.project.survey == srLoaded and
        reopened.jobs.active.len == 0), "reopen did not restore the database survey"
      doAssert reopened.project.doc.survey.len == 4
      for path in oldFiles:
        doAssert readFile(path) == "older project file", "reopen changed " & path
      reopened.shutdown()

when isMainModule:
  main()
