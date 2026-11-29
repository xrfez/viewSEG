## The O file an import makes from X records alone (`state.planO`, `ofile.autoOWork`), in
## `core` without a window, on the synthetic SPS survey (S, R, X) and generated files:
##
## - no project open: the O records are made and kept in memory, no file is written anywhere
##   (the folder of the survey files has the same names and bytes), and Messages say so;
## - a project open: the O file is made into the project (never beside the X file), kept among
##   its survey files with the S, R and X files, imported with them (both domains), and said;
## - another X imported: the project's O file is made again from it and replaces the old one,
##   which Messages say; an O file among the files chosen: nothing is made, and a later X
##   without one replaces it with a made one;
## - a cancel while the job writes: the project's previous O copy keeps its bytes, the survey
##   stays X only, and no temporary file is left;
## - a receiver with more traces than a gather holds: the error is said, nothing is written;
## - the project opened again has its O file from its copy and makes none.
##
## Seen to fail: with the trigger left out, "no O file was made"; with the second import left
## out, "the O file is not imported"; with the project's copy left out, "the project does
## not keep the O file"; with the old O copy kept, "the project keeps two O files"; with the
## cancel not checked before the write, "a cancelled job changed the O copy".

import std/[algorithm, os, sequtils, strutils, tables]
import parseSEG
import viewSEG/core/[filesystem, state]
import utils/[fixtures, steps, waiting]

proc sps(paths: varargs[string]): seq[JoinFile] =
  for p in paths: result.add JoinFile(path: p, kind: jkSps)

proc said(st: AppState; text: string): bool =
  for e in st.log:
    if text in e.text: return true

proc times(st: AppState; text: string): int =
  for e in st.log:
    if text in e.text: inc result

proc layerWith(st: AppState; O: bool): bool =
  for i in 0 ..< st.survey.layers.len:
    template l: untyped = st.survey.layers[i]
    if l.origin == loSurveyFile and (if O: l.relationRuns > l.xRuns else: l.xRuns > 0):
      return true

proc importAll(st: var AppState; files: seq[JoinFile]) =
  let before = st.joinReport.serial
  st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: files,
    joinUnits: JoinUnits(survey: suMetres))
  doAssert st.settle(st.joinReport.serial > before and not st.importing and
    not st.oFileRunning and st.jobs.active.len == 0), "the import did not end"

proc folder(dir: string): Table[string, string] =
  ## The names and bytes of the files directly in `dir`.
  for f in walkFiles(dir / "*"): result[f.extractFilename] = readFile(f)

proc copies(job: string): seq[string] =
  ## The names of the project's survey copies.
  for f in walkFiles(job / "survey" / "files" / "*"): result.add f.extractFilename
  result.sort

proc openProject(st: var AppState; fx: Fixtures; job: string) =
  let field = fx.dir / "field"
  createDir(field)
  st.rememberFilesIn(fx.dir / "config")
  st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
  doAssert st.settle(st.inProject and st.projectOpening.len == 0)

proc kept(st: AppState; names: int): bool =
  st.project.survey == srLoaded and st.project.doc.hasStore and st.jobs.active.len == 0 and
    st.project.doc.survey.len == names

proc main*() =
  block no_project:
    withFixtures fx:
      let sv = fx.surveySps()
      let before = folder(fx.dir)
      var st = initAppState()
      st.importAll(sps(sv.s, sv.r, sv.x))
      doAssert folder(fx.dir) == before, "a file was written or changed beside the survey"
      doAssert st.layerWith(false), "the X records are not loaded"
      doAssert st.said("kept in memory for this run") and st.said("no file is written"),
        "Messages do not say it"
      doAssert st.oFileWritten.len == 0
      st.shutdown()

  block project_keeps_the_o_file:
    withFixtures fx:
      let sv = fx.surveySps()
      let job = fx.dir / "Job 9"
      let before = folder(fx.dir)
      var st = initAppState()
      st.openProject(fx, job)
      let afterProject = folder(fx.dir)
      st.importAll(sps(sv.s, sv.r, sv.x))
      doAssert st.settle(st.kept(4)), "the project does not keep the O file: " &
        $st.project.doc.survey.len & " files"
      doAssert folder(fx.dir) == afterProject and afterProject == before,
        "a file beside the survey files changed"
      doAssert copies(job) == @["survey.ops", "survey.r", "survey.s", "survey.x"], $copies(job)
      doAssert st.layerWith(true) and st.layerWith(false), "the O file is not imported"
      doAssert st.said("Made the project's O file survey.ops from the X records of survey.x"),
        "not said"
      doAssert st.said("survey.ops is imported with the survey"), "the import is not said"
      st.flushFiles()
      st.shutdown()
      # opened again: the O file comes from the project's copy, none is made
      let copy = job / "survey" / "files" / "survey.ops"
      let bytes = readFile(copy)
      let made = job / "survey" / "made"
      let before2 = folder(made)
      var again = initAppState()
      again.rememberFilesIn(fx.dir / "config")
      again.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert again.settle(again.inProject and again.projectOpening.len == 0 and
        again.project.survey == srLoaded and again.layerWith(true)),
        "the O file did not come back"
      doAssert not again.said("Made the project's O file") and readFile(copy) == bytes and
        folder(made) == before2, "the O file was made again"
      again.shutdown()

  block another_x_replaces_it:
    withFixtures fx:
      let one = fx.surveySpsIn("one", "", "")
      let two = fx.surveySpsIn("two", "", "")
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      st.importAll(sps(one.s, one.r, one.x))
      doAssert st.settle(st.kept(4))
      doAssert copies(job) == @["one.ops", "one.r", "one.s", "one.x"], $copies(job)
      st.importAll(sps(two.s, two.r, two.x))
      doAssert st.settle(st.kept(4)), "the project keeps " & $st.project.doc.survey.len
      doAssert st.settle(copies(job) == @["two.ops", "two.r", "two.s", "two.x"]),
        "the project keeps two O files: " & $copies(job)
      doAssert st.said("It replaces the O file one.ops"), "the replacement is not said"
      # an O file chosen stays; a later X without one replaces it
      let chosen = fx.dir / "chosen"
      createDir(chosen)
      copyFile(job / "survey" / "files" / "two.ops", chosen / "mine.ops")
      let madeBefore = st.times("Made the project's O file")
      st.importAll(sps(one.s, one.r, one.x, chosen / "mine.ops"))
      doAssert st.settle(st.kept(4) and "mine.ops" in copies(job) and
        "two.ops" notin copies(job)), $copies(job)
      doAssert st.times("Made the project's O file") == madeBefore, "an O file was made " &
        "though one was chosen"
      st.importAll(sps(two.s, two.r, two.x))
      doAssert st.settle(st.kept(4) and "mine.ops" notin copies(job) and
        "two.ops" in copies(job)), $copies(job)
      doAssert st.said("It replaces the O file mine.ops"), "the replacement is not said"
      st.flushFiles()
      st.shutdown()

  block cancel_keeps_the_previous_copy:
    withFixtures fx:
      let one = fx.surveySpsIn("one", "", "")
      let two = fx.surveySpsIn("two", "", "")
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      st.importAll(sps(one.s, one.r, one.x))
      doAssert st.settle(st.kept(4))
      let copy = job / "survey" / "files" / "one.ops"
      let bytes = readFile(copy)
      installSteps()
      holdStep("Writing")
      let before = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(two.s, two.r, two.x),
        joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(inStep("Writing").len == 1), "the job did not reach the write"
      st.apply Command(kind: ckCancelJob, job: inStep("Writing")[0])
      releaseStep("Writing")
      doAssert st.settle(st.joinReport.serial > before and not st.importing and
        not st.oFileRunning and st.jobs.active.len == 0)
      doAssert st.said("cancelled"), "the cancel is not said"
      doAssert readFile(copy) == bytes, "a cancelled job changed the O copy"
      doAssert not fileExists(job / "survey" / "made" / "two.ops"), "a file was made"
      doAssert toSeq(walkFiles(job / "survey" / "made" / "*.tmp")).len == 0
      doAssert st.settle("one.ops" in copies(job)), "the previous O copy is gone: " & $copies(job)
      doAssert st.layerWith(false)
      st.flushFiles()
      st.shutdown()

  block gather_too_big:
    withFixtures fx:
      let x = fx.dir / "huge.x"
      var f = SpsFile(headers: @[SpsHeader(code: "00", description: "SPS format version num.",
        data: "SPS 2.1;")])
      for i in 1 .. 100_005:
        f.relations.add SpsRelation(fieldRecord: i, recordIncrement: 1, instrumentCode: '1',
          srcLine: 10, srcPoint: float64(i), srcIndex: 1, fromChannel: 1, toChannel: 1,
          channelIncrement: 1, rcvLine: 10, fromReceiver: 1, toReceiver: 1, rcvIndex: 1)
      doAssert writeSps(f, x).len == 0
      let before = folder(fx.dir)
      var st = initAppState()
      st.importAll(sps(x))
      doAssert folder(fx.dir) == before, "a file was written"
      doAssert st.said("The O file was not made") and st.said("99999"), "the error is not said"
      doAssert st.layerWith(false) and not st.layerWith(true)
      st.shutdown()
  echo "tautoofile: done"

when isMainModule:
  main()
