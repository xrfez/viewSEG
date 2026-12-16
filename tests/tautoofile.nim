## Exposing individual controls let the O job be moved ahead of its copy or cancelled.
## The O file an import makes from X records alone (`state.planO`, `ofile.autoOWork`), in
## `core` without a window, on the synthetic SPS survey (S, R, X) and generated files:
##
## - no project open, an agent's import: no job, no file anywhere (the
##   survey files' folder has the same names and bytes), one plain line in Messages;
## - a project open: the O file is made into the project (never beside the X file), loaded as
##   one more layer and kept among its survey files (4 copies), with one import (one "Importing"
##   and one "Survey imported" line, S, R and X read once);
## - another X imported, also from the Import window's file list (which sends every loaded file
##   but the made O, with the loaded X unticked by the user: two X files are refused): the O file is made again and replaces the old one; an O file chosen stays,
##   and a later X without one replaces it;
## - a cancel while the job writes, a quit during it, a folder link in the way, a gather with
##   more traces than the columns hold: the project holds the new S, R and X and no O, the
##   survey stays X only, nothing is written outside the project, and the project opened again
##   makes the O file;
## - the project opened again has its O file from its copy and makes none; an X file updated
##   from its original makes it again; names with spaces and non-ASCII letters work;
## - a `survey/made` that is a link to the user's folder: the user's files there stay;
## - another import while the O job runs: the project keeps the new import and the O file
##   for its X records; a made O file loaded while the survey is read from
##   `survey.bin` waits for that read (never cancels it); a new X takes the old O file off the
##   map at once, also when none is made (an agent's import);
## - an O file that cannot be made is said once an import (not again at a keep or an open in
##   the same run); a made file whose load fails does not stop the next one;
## - a close, or another project opened, while the job writes or waits: nothing is written
##   into the project left;
## - a project made from a survey loaded with X and no O makes the O file once.
##
## Seen to fail: with the trigger left out, "no O file was made"; with the made O counted as
## chosen, "the project keeps two O files"; with the keep of the import left out, "the project
## keeps no S, R, X after a quit"; with the link check left out, "a file went outside the
## project"; with the link check of the sweep left out, "the user's files behind the link
## changed"; with the keep of the made O not waiting, "the read was cancelled"; with the old
## O left on the map,
## "the O file of one.x is still on the map" (when none is made); with
## the failure not remembered, "said 2 times"; with the failed load not let go of, "the O file
## is not made again".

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

proc dialogFiles(st: AppState; extra: varargs[string]): seq[JoinFile] =
  ## What the Import survey window sends: every loaded survey file ticked but the O file the
  ## program made (it is listed without a box), then the files added. A loaded X file is
  ## unticked when an X is added: two relation files in one import are refused.
  var addsX = false
  for e in extra:
    if e.splitFile.ext.toLowerAscii == ".x": addsX = true
  for i in 0 ..< st.survey.layers.len:
    template l: untyped = st.survey.layers[i]
    if l.origin == loSurveyFile and not st.isMadePath(l.path) and
        not (addsX and l.path.splitFile.ext.toLowerAscii == ".x"):
      result.add JoinFile(path: l.path, kind: jkSps)
  for e in extra: result.add JoinFile(path: e, kind: jkSps)

proc reopened(fx: Fixtures; job: string): AppState =
  result = initAppState()
  result.rememberFilesIn(fx.dir / "config")
  result.apply Command(kind: ckOpenProject, projectPath: job)
  doAssert result.settle(result.inProject and result.projectOpening.len == 0 and
    result.project.survey == srLoaded and result.jobs.active.len == 0)

proc main*() =
  installSteps() # once: a job of a block before may still be in the hook
  block no_project_no_file:
    withFixtures fx:
      let sv = fx.surveySps()
      let before = folder(fx.dir)
      var st = initAppState()
      st.importAll(sps(sv.s, sv.r, sv.x))
      doAssert folder(fx.dir) == before, "a file was written or changed beside the survey"
      doAssert st.layerWith(false) and not st.layerWith(true)
      doAssert st.said("No O file is made (no project is open): receiver gathers and the " &
        "receiver-side reports take the receivers' shots from the X records."), "not said"
      doAssert st.oFileWritten.len == 0
      st.shutdown()

  block agent_import_writes_no_file:
    withFixtures fx:
      let sv = fx.surveySps()
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      let before = st.joinReport.serial
      st.apply Command(kind: ckJoin, origin: coAgent, joinFile: NoSession,
        joinFiles: sps(sv.s, sv.r, sv.x), joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(st.joinReport.serial > before and not st.importing and
        st.jobs.active.len == 0)
      doAssert st.said("No O file is made (an agent's import writes no file)")
      doAssert not dirExists(job / "survey" / "made") and not st.layerWith(true)
      st.shutdown()

  block project_keeps_the_o_file:
    withFixtures fx:
      let sv = fx.surveySps()
      let job = fx.dir / "Job 9"
      let before = folder(fx.dir)
      var st = initAppState()
      st.openProject(fx, job)
      st.importAll(sps(sv.s, sv.r, sv.x))
      doAssert st.settle(st.kept(4) and st.layerWith(true)), "the project does not keep the " &
        "O file: " & $st.project.doc.survey.len & " files"
      doAssert folder(fx.dir) == before, "a file beside the survey files changed"
      doAssert copies(job) == @["survey.ops", "survey.r", "survey.s", "survey.x"], $copies(job)
      doAssert st.layerWith(false), "the X records are gone"
      doAssert st.times("Importing the survey") == 1 and st.times("Survey imported") == 1,
        "the import ran twice"
      doAssert st.said("Made the project's O file survey.ops from the X records of survey.x"),
        "not said"
      st.flushFiles()
      st.shutdown()
      # opened again: the O file comes from the project's copy, none is made
      let copy = job / "survey" / "files" / "survey.ops"
      let bytes = readFile(copy)
      var again = reopened(fx, job)
      doAssert again.layerWith(true) and not again.said("Made the project's O file") and
        readFile(copy) == bytes, "the O file was made again"
      again.shutdown()

  block another_x_replaces_it:
    withFixtures fx:
      let one = fx.surveySpsIn("one", "", "")
      let two = fx.surveySpsIn("two", "", "")
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      st.importAll(sps(one.s, one.r, one.x))
      doAssert st.settle(st.kept(4) and st.layerWith(true))
      doAssert copies(job) == @["one.ops", "one.r", "one.s", "one.x"], $copies(job)
      # both X files ticked: refused with D611's sentence, nothing is taken in
      let refused = st.times("both hold relations")
      st.apply Command(kind: ckJoin, joinFile: NoSession,
        joinFiles: sps(one.s, one.r, one.x) & sps(two.x),
        joinUnits: JoinUnits(survey: suMetres))
      doAssert st.times("Name one relation file: one.x and two.x both hold relations") ==
        refused + 1, "the two-X import was not refused"
      doAssert copies(job) == @["one.ops", "one.r", "one.s", "one.x"], $copies(job)
      # as the Import survey window does it after the refusal: the old X unticked, the new added
      st.importAll(st.dialogFiles(two.x))
      doAssert st.settle(st.kept(4) and
        copies(job) == @["one.r", "one.s", "two.ops", "two.x"]),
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

  block cancel_leaves_no_o_file:
    withFixtures fx:
      let one = fx.surveySpsIn("one", "", "")
      let two = fx.surveySpsIn("two", "", "")
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      st.importAll(sps(one.s, one.r, one.x))
      doAssert st.settle(st.kept(4))
      holdStep("Writing")
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(two.s, two.r, two.x),
        joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(inStep("Writing").len == 1), "the job did not reach the write"
      let making = inStep("Writing")[0]
      st.apply Command(kind: ckCancelJob, job: making)
      doAssert not st.jobs.info(making).get.cancelRequested, "the O file job could be cancelled"
      doAssert st.jobs.cancel(making), "the operation could not stop the O job"
      releaseStep("Writing")
      doAssert st.settle(not st.importing and not st.oFileRunning and st.jobs.active.len == 0)
      doAssert st.said("cancelled"), "the cancel is not said"
      doAssert st.settle(copies(job) == @["two.r", "two.s", "two.x"]), $copies(job)
      doAssert toSeq(walkFiles(job / "survey" / "made" / "*")).len == 0, "a file is left"
      doAssert st.layerWith(false) and not st.layerWith(true), "the survey is not X only"
      st.flushFiles()
      st.shutdown()
      # opened again, the project makes the O file
      var again = reopened(fx, job)
      doAssert again.settle(copies(job) == @["two.ops", "two.r", "two.s", "two.x"] and
        again.layerWith(true) and again.jobs.active.len == 0), $copies(job)
      again.shutdown()

  block quit_during_the_job:
    withFixtures fx:
      let one = fx.surveySpsIn("one", "", "")
      let two = fx.surveySpsIn("two", "", "")
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      st.importAll(sps(one.s, one.r, one.x))
      doAssert st.settle(st.kept(4))
      holdStep("Writing")
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(two.s, two.r, two.x),
        joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(inStep("Writing").len == 1)
      releaseStep("Writing")
      st.flushFiles()
      st.shutdown()
      var again = reopened(fx, job)
      doAssert again.settle(copies(job) == @["two.ops", "two.r", "two.s", "two.x"] and
        again.layerWith(true) and again.layerWith(false)), "the project keeps no S, R, X " &
        "after a quit: " & $copies(job)
      doAssert not again.said("one.ops")
      again.shutdown()

  block link_in_the_way:
    withFixtures fx:
      let one = fx.surveySpsIn("one", "", "")
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      createDir(job / "survey")
      let user = fx.dir / "usersfolder"
      createDir(user)
      createSymlink(user, job / "survey" / "made")
      st.importAll(sps(one.s, one.r, one.x))
      doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      doAssert toSeq(walkFiles(user / "*")).len == 0, "a file went outside the project"
      doAssert st.said("is a link") and st.said("The O file was not written"), "not said"
      doAssert st.layerWith(false) and not st.layerWith(true)
      st.shutdown()

  block gather_too_big_in_a_project:
    withFixtures fx:
      let x = fx.dir / "huge.x"
      var f = SpsFile(headers: @[SpsHeader(code: "00", description: "SPS format version num.",
        data: "SPS 2.1;")])
      for i in 1 .. 100_005:
        f.relations.add SpsRelation(fieldRecord: i, recordIncrement: 1, instrumentCode: '1',
          srcLine: 10, srcPoint: float64(i), srcIndex: 1, fromChannel: 1, toChannel: 1,
          channelIncrement: 1, rcvLine: 10, fromReceiver: 1, toReceiver: 1, rcvIndex: 1)
      doAssert writeSps(f, x).len == 0
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      st.importAll(sps(x))
      doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      doAssert st.said("The O file was not made") and st.said("99999"), "the error is not said"
      doAssert toSeq(walkFiles(job / "survey" / "made" / "*")).len == 0
      doAssert st.layerWith(false) and not st.layerWith(true)
      st.shutdown()

  block names_with_spaces_and_letters:
    withFixtures fx:
      let sv = fx.surveySps()
      let odd = fx.dir / "Über blick"
      createDir(odd)
      var files: seq[string] = @[]
      for (src, ext) in [(sv.s, ".s"), (sv.r, ".r"), (sv.x, ".x")]:
        files.add odd / ("ünï survey" & ext)
        copyFile(src, files[^1])
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      st.importAll(sps(files[0], files[1], files[2]))
      doAssert st.settle(st.kept(4) and st.layerWith(true)), $copies(job)
      doAssert "ünï survey.ops" in copies(job), $copies(job)
      doAssert toSeq(walkFiles(odd / "*")).len == 3, "a file was made beside the X file"
      st.shutdown()
  block updated_x_remakes_the_o_file:
    withFixtures fx:
      let one = fx.surveySpsIn("one", "", "")
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      st.importAll(sps(one.s, one.r, one.x))
      doAssert st.settle(st.kept(4) and st.layerWith(true))
      let copy = job / "survey" / "files" / "one.ops"
      let before = readFile(copy)
      # the X file changes at its place: its last record goes
      var f = readSps(one.x)
      f.relations.setLen f.relations.len - 1
      f.order.setLen 0
      let size = getFileSize(one.x)
      doAssert writeSps(f, one.x).len == 0 and getFileSize(one.x) < size
      st.flushFiles()
      st.shutdown()
      var again = reopened(fx, job)
      doAssert again.settle(again.project.originals.anyIt(it.state == osChanged)),
        "the change of the X file is not seen"
      again.apply Command(kind: ckUpdateSurvey)
      doAssert again.settle(again.jobs.active.len == 0 and fileExists(copy) and
        readFile(copy) != before),
        "the O file is older than its X file"
      again.flushFiles()
      again.shutdown()

  block linked_made_folder_keeps_the_users_files:
    withFixtures fx:
      let one = fx.surveySpsIn("one", "", "")
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      createDir(job / "survey")
      let user = fx.dir / "usersfolder"
      createDir(user)
      writeFile(user / "mine.ops", "the user's own O file\n")
      writeFile(user / "other.ops", "another\n")
      let before = folder(user)
      createSymlink(user, job / "survey" / "made")
      st.importAll(sps(one.s, one.r, one.x))
      doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      doAssert folder(user) == before, "the user's files behind the link changed: " &
        $toSeq(folder(user).keys)
      st.shutdown()

  block import_during_the_o_job:
    withFixtures fx:
      let one = fx.surveySpsIn("one", "", "")
      let two = fx.surveySpsIn("two", "", "")
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      holdStep("Writing")
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(one.s, one.r, one.x),
        joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(inStep("Writing").len == 1), "the job did not reach the write"
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(two.s, two.r, one.x),
        joinUnits: JoinUnits(survey: suMetres))
      releaseStep("Writing")
      doAssert st.said("Survey work is running: try again when it ends")
      doAssert st.settle(st.kept(4) and st.jobs.active.len == 0)
      st.importAll(sps(two.s, two.r, one.x))
      let want = @["one.ops", "one.x", "two.r", "two.s"]
      doAssert st.settle(st.kept(4) and not st.oFileRunning and copies(job) == want and
        st.layerWith(true)), "the second import is lost: " & $copies(job)
      doAssert not st.said("Keep the survey in the project was cancelled"), "a keep was cancelled"
      st.flushFiles()
      st.shutdown()
      var again = reopened(fx, job)
      doAssert again.settle(again.jobs.active.len == 0 and copies(job) == want and
        again.layerWith(true) and again.project.doc.survey.len == 4), $copies(job)
      again.shutdown()

  block made_o_waits_for_the_survey_job:
    withFixtures fx:
      let one = fx.surveySpsIn("one", "", "")
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      holdStep("Writing")
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(one.s, one.r, one.x),
        joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(inStep("Writing").len == 1), "the job did not reach the write"
      # the survey is read again from survey.bin while the made O file is loaded
      holdStep("making the survey kept in the project")
      releaseStep("Writing")
      doAssert st.settle(inStep("making the survey kept in the project").len == 1 and
        st.layerWith(true)), "the made O file is not loaded while the survey is read"
      releaseStep("making the survey kept in the project")
      doAssert st.settle(st.kept(4) and st.layerWith(true) and "one.ops" in copies(job)),
        $copies(job)
      doAssert not st.said("Load the project's survey was cancelled"), "the read was cancelled"
      st.flushFiles()
      st.shutdown()

  block new_x_takes_the_old_o_off_the_map:
    withFixtures fx:
      let one = fx.surveySpsIn("one", "", "")
      let two = fx.surveySpsIn("two", "", "")
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      st.importAll(sps(one.s, one.r, one.x))
      doAssert st.settle(st.kept(4) and st.layerWith(true))
      holdStep("Writing")
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: st.dialogFiles(two.x),
        joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(inStep("Writing").len == 1), "the job did not reach the write"
      doAssert not st.layerWith(true), "the O file of one.x is still on the map"
      releaseStep("Writing")
      doAssert st.settle(st.kept(4) and "two.ops" in copies(job) and st.layerWith(true)),
        $copies(job)
      st.flushFiles()
      st.shutdown()

  block new_x_and_no_o_made_takes_the_old_o_off_the_map:
    withFixtures fx:
      let one = fx.surveySpsIn("one", "", "")
      let two = fx.surveySpsIn("two", "", "")
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      st.importAll(sps(one.s, one.r, one.x))
      doAssert st.settle(st.kept(4) and st.layerWith(true))
      st.flushFiles()
      # an agent's import of another X
      let before = st.joinReport.serial
      st.apply Command(kind: ckJoin, origin: coAgent, joinFile: NoSession,
        joinFiles: sps(two.x), joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(st.joinReport.serial > before and not st.importing and
        st.jobs.active.len == 0)
      doAssert st.said("No O file is made (an agent's import writes no file)")
      doAssert not st.layerWith(true), "the O file of one.x is still on the map"
      # no project open: the made O file left with it
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      st.importAll(sps(one.s, one.r, one.x))
      doAssert st.said("No O file is made (no project is open)") and not st.layerWith(true)
      st.shutdown()

  block failure_said_once_an_import:
    withFixtures fx:
      let one = fx.surveySpsIn("one", "", "")
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      createDir(job / "survey")
      let user = fx.dir / "usersfolder"
      createDir(user)
      createSymlink(user, job / "survey" / "made")
      st.importAll(sps(one.s, one.r, one.x))
      doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      doAssert st.times("is a link") == 1, "said " & $st.times("is a link") & " times"
      # the project closed and opened again in the same run: not tried again by itself
      st.flushFiles()
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.project.survey == srLoaded and
        st.jobs.active.len == 0)
      doAssert st.times("is a link") == 1, "tried again at the open: said " &
        $st.times("is a link") & " times"
      # an import tries again
      st.importAll(sps(one.s, one.r, one.x))
      doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      doAssert st.times("is a link") == 2, "said " & $st.times("is a link") & " times"
      st.flushFiles()
      st.shutdown()

  block made_load_cancelled_tries_again:
    withFixtures fx:
      let one = fx.surveySpsIn("one", "", "")
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      holdStep("Writing")
      holdStep("looking at one.x")
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(one.s, one.r, one.x),
        joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(inStep("Writing").len == 1 and inStep("looking at one.x").len == 1)
      # the X file changes before its original is looked at: an update is offered
      var f = readSps(one.x)
      f.relations.setLen f.relations.len - 1
      f.order.setLen 0
      doAssert writeSps(f, one.x).len == 0
      releaseStep("looking at one.x")
      doAssert st.settle(st.project.originals.anyIt(it.state == osChanged))
      # the made file's load fails: the file is gone when it is read
      holdStep("reading the survey file")
      releaseStep("Writing")
      doAssert st.settle(inStep("reading the survey file").len == 1),
        "the made file is not loaded"
      removeFile(job / "survey" / "made" / "one.ops")
      releaseStep("reading the survey file")
      doAssert st.settle(st.jobs.active.len == 0 and not st.oFileRunning)
      doAssert st.said("Cannot load"), "the load did not fail"
      st.apply Command(kind: ckUpdateSurvey)
      doAssert st.settle(st.kept(4) and st.layerWith(true) and "one.ops" in copies(job)),
        "the O file is not made again: " & $copies(job)
      st.flushFiles()
      st.shutdown()

  block close_during_the_job:
    withFixtures fx:
      let one = fx.surveySpsIn("one", "", "")
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      holdStep("Writing")
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(one.s, one.r, one.x),
        joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(inStep("Writing").len == 1), "the job did not reach the write"
      st.apply Command(kind: ckCloseProject)
      discard st.drainInbox()
      let waitedForO = st.inProject
      releaseStep("Writing")
      doAssert waitedForO, "Close overtook the O writer"
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      doAssert "one.ops" in copies(job), "Close left without the generated O copy"
      # A project switch also waits for O.
      let other = fx.dir / "Job 10"
      st.apply Command(kind: ckNewProject, projectPath: other, dataFolders: @[fx.dir / "field"])
      doAssert st.settle(st.inProject and st.project.dir == other)
      holdStep("Writing")
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(one.s, one.r, one.x),
        joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(inStep("Writing").len == 1)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.jobs.list.anyIt(it.spec.title.startsWith("Open the project") and
        it.state == jsDone))
      let waitedAtSwitch = st.project.dir == other
      releaseStep("Writing")
      doAssert waitedAtSwitch, "A project switch overtook the O writer"
      doAssert st.settle(st.project.dir == job and st.jobs.active.len == 0)
      doAssert "one.ops" in copies(other), "A project switch left without the generated O copy"
      # closed while the job waits for the survey's copy to be kept
      let third = fx.dir / "Job 11"
      st.apply Command(kind: ckNewProject, projectPath: third, dataFolders: @[fx.dir / "field"])
      doAssert st.settle(st.inProject and st.project.dir == third)
      holdStep("copying one.x into the project")
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(one.s, one.r, one.x),
        joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(inStep("copying one.x into the project").len == 1 and
        st.oFileRunning), "the O job is not waiting"
      let making = st.jobs.queued(jlBackground).filterIt(
        st.jobs.info(it).get.spec.title.startsWith("Make the O file"))[0]
      doAssert not st.jobs.reorder(making, 0), "the O job could move ahead of the copy"
      st.apply Command(kind: ckCloseProject)
      discard st.drainInbox()
      let waitedForCopy = st.inProject
      releaseStep("copying one.x into the project")
      doAssert waitedForCopy, "Close overtook the survey copy"
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      doAssert "one.ops" in copies(third), "Close left without the generated O copy"
      st.shutdown()

  block new_project_from_the_survey_loaded:
    withFixtures fx:
      let sv = fx.surveySps()
      var st = initAppState()
      st.importAll(sps(sv.s, sv.r, sv.x))
      doAssert not st.layerWith(true)
      let job = fx.dir / "Job 9"
      createDir(fx.dir / "field")
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[fx.dir / "field"],
        useSurvey: true)
      doAssert st.settle(st.inProject and st.kept(4) and st.layerWith(true) and
        not st.oFileRunning), "no O file was made: " & $copies(job)
      doAssert copies(job) == @["survey.ops", "survey.r", "survey.s", "survey.x"], $copies(job)
      doAssert st.times("Made the project's O file") == 1, "made " &
        $st.times("Made the project's O file") & " times"
      st.flushFiles()
      st.shutdown()
  echo "tautoofile: done"

when isMainModule:
  main()
