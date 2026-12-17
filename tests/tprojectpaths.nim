## Survey copy names in project.nif and their validation on open.
##
## - a survey `copy` that is not `survey/files/<plain name>` ("../victim.sps",
##   "survey/files/../victim.sps", "." or "") is refused by the reader, so it
##   never names a place outside `survey/files/`;
## - a project whose document names such a copy is opened, and the file it
##   names outside the project is still there afterwards.
##
## Seen to fail: with the reader's check left out, "a copy outside the
## project is refused" (the problem list was empty) and "a file outside the
## project was removed on open" (the file was deleted).
import std/[os, strutils, times]
import viewSEG/core/[jobs, join, project, projectnif, state]
import utils/[fixtures, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc main*() =

  block reader:
    var problems: seq[string]
    for bad in ["../victim.sps", "a.sps", "survey/files/../victim.sps",
        "survey/files/a/b.sps", "survey/files/a\\b.sps", "survey/files/c:x.sps",
        "survey/files/.", "survey/files/..", "survey/files/", ""]:
      var d = ProjectDoc(name: "Job", created: getTime())
      d.survey = @[SurveyCopy(kind: jkSps, copy: bad, size: 1, quick: 1)]
      problems.setLen 0
      discard readProject(projectDocument(d), "project.nif", problems)
      doAssert problems.len == 1 and "copy" in problems[0], "refused: " & bad & " " & $problems
    problems.setLen 0
    var ok = ProjectDoc(name: "Job", created: getTime())
    ok.survey = @[SurveyCopy(kind: jkSps, copy: "survey/files/a.sps", size: 1, quick: 1)]
    let back = readProject(projectDocument(ok), "project.nif", problems)
    doAssert problems.len == 0 and back.survey.len == 1, $problems

  withFixtures fx:
    let sv = fx.surveySps()
    let victim = fx.dir / "victim.sps"
    copyFile(sv.s, victim)
    let job = fx.dir / "Job"
    createDir(job / "survey" / "files")
    var d = ProjectDoc(name: "Job", created: getTime())
    d.survey = @[SurveyCopy(kind: jkSps, copy: "../victim.sps",
      original: ProjectPath(absolute: "/nowhere/x.sps"), size: 1, quick: 1)]
    writeFile(job / ProjectFileName, projectDocument(d))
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
