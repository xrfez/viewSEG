## A project opened by a second program (docs/project.md), without a window:
##
## - a lock file that cannot be opened (mode 000) is said as such, with the
##   OS error, and not as "another program has it open" (the owner's note).
##   Skipped as root, which opens any file.
##
## What is remembered about files is the user's own database, whatever the project's
## state, so a read-only project holds no file memory to protect.
##
## Seen to fail: with the lock's open failure given the owner's note, "cannot be opened"
## (the reason named the owner, "has it open").
import std/[os, strutils]
import parseSEG
import viewSEG/core/[join, project, state, survey]
import utils/[faultyfs, fixtures, steps, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc said(st: AppState; words: string): bool =
  for e in st.log:
    if words in e.text: return true

proc main*() =

  withFixtures fx:
    installSteps()
    let config = fx.dir / "config"
    block lockOpen:
      # a lock file nobody can open (mode 000) is said as such, not as another
      # program's; as root every file opens, so there is nothing to test
      let j2 = fx.dir / "Job2"
      var st2 = start(config)
      st2.apply Command(kind: ckNewProject, projectPath: j2)
      doAssert st2.settle(st2.inProject)
      st2.apply Command(kind: ckCloseProject)
      discard st2.settle(not st2.inProject and st2.jobs.active.len == 0)
      st2.shutdown()
      let lock = j2 / LockName
      setFilePermissions(lock, {})
      var openable = true
      try: close(open(lock, fmRead))
      except IOError: openable = false
      if openable:
        echo "tprojectreadonly: lock open case skipped (running as root)"
      else:
        var s2 = start(config)
        s2.apply Command(kind: ckOpenProject, projectPath: j2)
        doAssert s2.settle(s2.inProject)
        doAssert s2.project.readOnly and "cannot be opened" in s2.project.whyReadOnly and
          "has it open" notin s2.project.whyReadOnly, s2.project.whyReadOnly
        s2.shutdown()
      setFilePermissions(lock, {fpUserRead, fpUserWrite})
    block newSurveyNotKept:
      # a new project whose lock cannot be opened is read-only: the session's
      # survey is not copied into it (nothing under survey/ is written)
      install()
      let survey = fx.surveySps()
      let job = fx.dir / "Unkept"
      var st = start(config)
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
        JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
        JoinFile(path: survey.x, kind: jkSps)])
      doAssert st.settle(not st.importing and st.survey.layers.len > 0)
      fault(job / LockName, fkFail, {foOpen})
      st.apply Command(kind: ckNewProject, projectPath: job, useSurvey: true)
      doAssert st.settle(st.inProject and st.project.readOnly)
      doAssert st.settle(st.said("is not kept in the project")), "the refusal is not said"
      discard st.settle(st.jobs.active.len == 0)
      doAssert not fileExists(job / "survey" / "survey.bin"), "survey.bin was written"
      if dirExists(job / "survey" / "files"):
        var copies = 0
        for k, p in walkDir(job / "survey" / "files"): inc copies
        doAssert copies == 0, "a survey file was copied into a read-only project: " & $copies
      fault(job / LockName, fkNone)
      st.shutdown()
  echo "tprojectreadonly: done"

when isMainModule:
  main()
