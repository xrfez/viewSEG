## An older survey copy name is metadata. It cannot name a file to open, remove or protect.
## Removing the original-path check admits an entry with only a legacy copy name.
import std/[os, strutils]
import viewSEG/core/[jobs, join, project, projectnif, state]
import utils/[fixtures, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc main*() =

  block reader:
    let doc = """(project (version 1) (survey
      (file (kind sps) (copy "../victim.sps") (path "../field/land.s"))
      (file (kind sps) (copy "survey/files/unknown.s"))))"""
    var problems: seq[string] = @[]
    let back = readProject(doc, "project.nif", problems)
    doAssert back.survey.len == 0 and back.unheld.len == 1,
      "a legacy copy with no original was listed"
    doAssert problems.len == 1 and "names no original" in problems[0], $problems
    doAssert "../victim.sps" notin projectDocument(back), "a hostile legacy name was written back"

  withFixtures fx:
    let sv = fx.surveySps()
    let victim = fx.dir / "victim.sps"
    copyFile(sv.s, victim)
    let job = fx.dir / "Job"
    createDir(job / "survey" / "files")
    let legacy = """(project (version 1) (name "Job") (survey
      (file (kind sps) (copy "../victim.sps") (absolute "/nowhere/x.sps"))))"""
    writeFile(documentOf(job), legacy)
    var st = initAppState()
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject)
    discard st.settle(st.jobs.active.len == 0)
    doAssert fileExists(victim), "a file outside the project was removed on open"
    st.shutdown()

  when not defined(windows): # Windows cannot hold such names at all
    block oddNames:
      # These originals need safe names in the project document on reopen.
      withFixtures fx:
        let survey = fx.surveySps()
        let field = fx.dir / "field"
        createDir field
        let s2 = fx.dir / "day:1.s"
        let r2 = fx.dir / "a\\b.r"
        copyFile(survey.s, s2)
        copyFile(survey.r, r2)
        let config = fx.dir / "config"
        let job = fx.dir / "Job"
        var st = initAppState()
        st.rememberFilesIn(config)
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0)
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
          JoinFile(path: s2, kind: jkSps), JoinFile(path: r2, kind: jkSps),
          JoinFile(path: survey.x, kind: jkSps)])
        doAssert st.settle(st.project.survey == srLoaded and st.project.surveyHeld and
          st.project.doc.survey.len == 4 and st.jobs.active.len == 0),
          $st.project.survey & " " & st.project.surveyNote
        st.flushFiles()
        st.shutdown()
        var again = initAppState()
        again.rememberFilesIn(config)
        again.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert again.settle(again.inProject and again.project.survey == srLoaded)
        doAssert again.project.doc.survey.len == 4, "a survey file was dropped: " &
          $again.project.doc.survey.len
        again.flushFiles()
        again.shutdown()
  echo "tprojectpaths: done"

when isMainModule:
  main()
