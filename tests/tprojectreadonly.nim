## A project that cannot be written is not opened. Each cause (another program
## holds the lock, the lock file cannot be opened, a newer document) leaves the
## previous project in place, as a missing project.nif does, holds nothing of
## the refused project, and says why in one sentence in the log and on the
## status line, ending "it was not opened". The same folder opens writable once
## the cause is gone. A new project whose lock cannot be opened does not take
## the session's survey.
##
## Seen to fail: with the open still adopted read-only, the held-lock case
## left the previous project ("the previous project was left: Held job").
##
## Quick; headless.

import std/[os, strutils, times]
import parseSEG
import viewSEG/core/[filesystem, join, project, state, survey]
import utils/[faultyfs, fixtures, steps, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc refusalOf(st: AppState): string =
  for e in st.log:
    if "it was not opened." in e.text: result = e.text

proc quiet(st: var AppState) =
  doAssert st.settle(st.jobs.active.len == 0), "a job was still running"

proc main*() =
  withFixtures fx:
    installSteps()
    install()
    let config = fx.dir / "config"

    block missingLeavesPrevious:
      # an open that fails for another reason leaves the previous project; the
      # three causes below do the same
      let keep = fx.dir / "Keep"
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: keep, projectName: "Keep job")
      doAssert st.settle(st.inProject and st.project.doc.name == "Keep job")
      quiet(st)
      let records = st.recordsFile
      st.apply Command(kind: ckOpenProject, projectPath: fx.dir / "NoSuchProject")
      quiet(st)
      doAssert st.inProject and st.project.doc.name == "Keep job",
        "a missing project.nif left the previous project"
      doAssert st.recordsFile == records, st.recordsFile
      doAssert st.openRefusal.len == 0, st.openRefusal
      st.shutdown()

    block held:
      let job = fx.dir / "Held"
      let other = fx.dir / "Other"
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job, projectName: "Held job")
      doAssert st.settle(st.inProject)
      quiet(st)
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      quiet(st)
      st.flushFiles()
      st.apply Command(kind: ckNewProject, projectPath: other, projectName: "Other job")
      doAssert st.settle(st.inProject and st.project.doc.name == "Other job")
      quiet(st)
      let records = st.recordsFile
      var ours = fs.lockFile(job / LockName, initDuration())
      doAssert ours.locked, "the test could not hold the lock: " & ours.failure
      st.apply Command(kind: ckOpenProject, projectPath: job)
      quiet(st)
      let said = st.refusalOf
      doAssert st.inProject and st.project.doc.name == "Other job",
        "the previous project was left: " & st.project.doc.name
      doAssert st.recordsFile == records, st.recordsFile
      doAssert "Held job" in said and "has it open" in said and
        said.endsWith("it was not opened."), said
      doAssert "read-only" notin said, said
      doAssert st.openRefusal == said, st.openRefusal
      fs.unlock(ours)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.project.doc.name == "Held job" and
        not st.project.readOnly), "the folder did not open once the lock was free"
      doAssert st.openRefusal.len == 0, st.openRefusal
      quiet(st)
      st.shutdown()

    block cannotOpen:
      # the lock file cannot be opened: a fault on its open, which holds as
      # root (mode 000 does not). Same words as a mode of 000.
      let job = fx.dir / "LockedOut"
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job, projectName: "Locked out")
      doAssert st.settle(st.inProject)
      quiet(st)
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      quiet(st)
      st.flushFiles()
      let keep = fx.dir / "Keep2"
      st.apply Command(kind: ckNewProject, projectPath: keep, projectName: "Keep two")
      doAssert st.settle(st.inProject)
      quiet(st)
      let records = st.recordsFile
      fault(job / LockName, fkFail, {foOpen})
      st.apply Command(kind: ckOpenProject, projectPath: job)
      quiet(st)
      let said = st.refusalOf
      doAssert st.project.doc.name == "Keep two", st.project.doc.name
      doAssert st.recordsFile == records, st.recordsFile
      doAssert "Locked out" in said and "cannot be opened" in said and
        "has it open" notin said and said.endsWith("it was not opened."), said
      doAssert st.openRefusal == said, st.openRefusal
      fault(job / LockName, fkNone)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.project.doc.name == "Locked out" and
        not st.project.readOnly), "the folder did not open once the lock file could"
      quiet(st)
      st.shutdown()

    block mode000:
      # the same cause from the operating system. Root opens any file.
      let job = fx.dir / "Mode000"
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job, projectName: "Mode zero")
      doAssert st.settle(st.inProject)
      quiet(st)
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      quiet(st)
      st.flushFiles()
      st.shutdown()
      let lock = job / LockName
      setFilePermissions(lock, {})
      var openable = true
      try: close(open(lock, fmRead))
      except IOError: openable = false
      if openable:
        echo "tprojectreadonly: mode 000 skipped (running as root)"
        setFilePermissions(lock, {fpUserRead, fpUserWrite})
      else:
        var s2 = start(config)
        s2.apply Command(kind: ckOpenProject, projectPath: job)
        quiet(s2)
        let said = s2.refusalOf
        doAssert not s2.inProject, "a lock that cannot be opened was adopted"
        doAssert "cannot be opened" in said and "has it open" notin said, said
        doAssert s2.openRefusal == said, s2.openRefusal
        setFilePermissions(lock, {fpUserRead, fpUserWrite})
        s2.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert s2.settle(s2.inProject and not s2.project.readOnly)
        s2.shutdown()

    block newer:
      let job = fx.dir / "Newer"
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job, projectName: "Newer job")
      doAssert st.settle(st.inProject)
      quiet(st)
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      quiet(st)
      st.flushFiles()
      let doc = job / ProjectFileName
      let text = readFile(doc)
      doAssert "(version 1)" in text, "the document has no version 1 to raise"
      writeFile(doc, text.replace("(version 1)", "(version 2)"))
      let keep = fx.dir / "Keep3"
      st.apply Command(kind: ckNewProject, projectPath: keep, projectName: "Keep three")
      doAssert st.settle(st.inProject)
      quiet(st)
      let records = st.recordsFile
      st.apply Command(kind: ckOpenProject, projectPath: job)
      quiet(st)
      let said = st.refusalOf
      doAssert st.project.doc.name == "Keep three", st.project.doc.name
      doAssert st.recordsFile == records, st.recordsFile
      doAssert "Newer job" in said and "a newer viewSEG made it" in said and
        said.endsWith("it was not opened."), said
      doAssert st.openRefusal == said, st.openRefusal
      var probe = fs.lockFile(job / LockName, initDuration())
      doAssert probe.locked, "the lock was still held: " & probe.failure
      fs.unlock(probe)
      writeFile(doc, readFile(doc).replace("(version 2)", "(version 1)"))
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.project.doc.name == "Newer job" and
        not st.project.readOnly), "the folder did not open once the version was known"
      doAssert st.openRefusal.len == 0, st.openRefusal
      quiet(st)
      st.shutdown()

    block surveyNotTaken:
      let survey = fx.surveySps()
      let job = fx.dir / "Unkept"
      var st = start(config)
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
        JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
        JoinFile(path: survey.x, kind: jkSps)])
      doAssert st.settle(not st.importing and st.survey.layers.len > 0)
      let layers = st.survey.layers.len
      fault(job / LockName, fkFail, {foOpen})
      st.apply Command(kind: ckNewProject, projectPath: job, projectName: "Unkept",
        useSurvey: true)
      quiet(st)
      doAssert not st.inProject, "a project that cannot be written was opened"
      doAssert st.survey.layers.len == layers, "the session survey was cleared"
      doAssert not fileExists(job / "survey" / "survey.bin"), "survey.bin was written"
      let said = st.refusalOf
      doAssert "Unkept" in said and "cannot be opened" in said, said
      doAssert st.openRefusal == said, st.openRefusal
      fault(job / LockName, fkNone)
      st.shutdown()

  echo "tprojectreadonly: done"

when isMainModule:
  main()
