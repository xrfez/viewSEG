## A project that cannot be written is not opened. Each cause (another program
## holds the lock, the lock file cannot be opened, the folder cannot be written,
## a newer document) leaves the previous project in place, as a missing
## project.nif does, holds nothing of the refused project, and says why in one
## sentence in the log and on the status line, ending "it was not opened". The
## same words from the window and from an agent, with a project change done in this
## program and with one done by a new start (the real program's Open). At start the
## last project is not opened: the program starts in the default project and the
## sentence stays.
## A result posted as opened, with no refusal, is refused the same way when the
## lock was not taken or the document is newer, and a lock it holds is released.
## The same folder opens writable once the cause is gone. A new project whose
## lock cannot be opened does not take the session's survey. A refused open never
## opens the project's records database, so a survey staged there as by another
## program's import is kept; the open made once the lock is free sweeps it.
##
## Seen to fail: with a held lock still opening the project, the held-lock case
## left the previous project ("the previous project was left: Held job"); with that
## refusal (`projectOpenProblem`) taken out, "a refused open swept the survey another
## program is staging".
## With `takeOpened` still adopting a posted open whose lock was not taken,
## "a posted open was adopted: Slipped". With the Open of a new start
## (`inspectProjectWork`) and the start's own open still saying "<why>" then "Cannot open
## the project <dir>." on two lines, "not the one sentence (relaunch true)" and "not the
## one sentence at start".
##
## A project that cannot write its database keeps no shot table: an import fills one for
## this run only (Q157 a). With the project's database not open the import's rows are the table's view (in time order, a repeated time once),
## Messages says the log is not kept, the database holds no shot, the SPS export writes the
## table, a cell edit, undo and redo are refused, and closing the project takes the table.
## Seen to fail: with the import loaded as before instead of held (`holdSessionTable` not
## called), "the import did not fill the table for this run"; with the session check left
## out of `editShotTable`, "a cell edit of the session table was not refused"; with the
## no-time refusal left out of `tookShotImport`, "a log with no time was not refused".
##
## Quick; headless.

import std/[importutils, options, os, strutils, times]
import viewSEG/core/settingsnif
import parseSEG
import viewSEG/core/[filesystem, join, project, shotlogsps, state, survey]
import viewSEG/core/records/[jobqueries, schema, surveyparts]
import viewSEG/core/store/db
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

proc stageSurvey(records: string) =
  ## Leaves a survey file staged in `records`, as an import in another program would.
  let db = open(records, RecordsAppId, Migrations)
  let file = db.beginSurveyFile(SurveyFileDraft(format: sfSps, name: "staged.x",
    path: "staged.x", contents: "X"))
  db.stageSurveyPart(file, 0, packRelations([SpsRelation(recordType: 'X')], rdSource))

proc incoming(records: string): int64 =
  ## How many survey files `records` holds staged.
  let db = open(records, RecordsAppId, Migrations, dmReadOnly)
  let s = db.prepare("SELECT count(*) FROM survey_file WHERE state=0")
  doAssert s.step()
  s.columnInt(0)

const SessionLog = "source line,shot point,x,y,note,gpstb\n" &
  "10,1002,500.5,600.5,c,1300000003000000\n10,1000,500.0,600.0,a,1300000001000000\n" &
  "10,1001,500.2,600.2,b,1300000002000000\n10,1003,501.0,601.0,d,1300000002000000\n"
  ## four rows, out of time order, the last repeating a time: three shots

proc said(st: AppState; words: string): bool =
  for e in st.log:
    if words in e.text: return true

proc sessionRows(st: AppState): seq[string] =
  ## The table's shot points, in its order, when it is one held for this run.
  let v = st.shotTableView
  if v == nil or not st.shotTableState.session: return
  for row in v.view.rows: result.add $row.shotPoint

proc checkSession(st: var AppState; log, dir: string; words: string) =
  ## Imports `log` into a project that cannot keep it, and checks the table for this run.
  st.apply Command(kind: ckImportShotLog, logPath: log)
  doAssert st.settle(st.jobs.active.len == 0 and st.sessionRows.len == 3),
    "the import did not fill the table for this run: " & $st.sessionRows
  doAssert st.sessionRows == @["1000.0", "1001.0", "1002.0"], $st.sessionRows
  doAssert st.said(words), "the import did not say the log is not kept"
  doAssert st.shotTableListed, "the table for this run is not what the readers list"
  doAssert not dirExists(st.projectDir / "shotlogs"), "a copy of the log was written"
  let v = st.shotTableView
  let column = ShotColumn(name: "note")
  for why in [st.editShotTableCell(v.ids[0], column, "a", "x"), st.undoShotTableEdit,
      st.redoShotTableEdit]:
    doAssert why == SessionNotEdited, "a cell edit of the session table was not refused: " & why
  let sps = dir / "session.sps"
  st.apply Command(kind: ckExportShotSps, spsOptions: initShotSpsOptions(), spsDest: sps)
  doAssert st.settle(st.jobs.active.len == 0 and not st.spsRunning and fileExists(sps)),
    "the session table was not exported: " & st.spsOutcome
  var points = 0
  for line in readFile(sps).splitLines:
    if line.startsWith("S"): inc points
  doAssert points == 3, "the export did not hold the three shots: " & readFile(sps) & st.spsOutcome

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
      doAssert st.settle(st.recordsStatus.state == ssReady), st.recordsStatus.why
      let heldRecords = st.recordsFile
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      quiet(st)
      st.flushFiles()
      stageSurvey(heldRecords)
      st.apply Command(kind: ckNewProject, projectPath: other, projectName: "Other job")
      doAssert st.settle(st.inProject and st.project.doc.name == "Other job")
      quiet(st)
      let records = st.recordsFile
      var ours = fs.lockFile(job / LockName, initDuration())
      doAssert ours.locked, "the test could not hold the lock: " & ours.failure
      st.apply Command(kind: ckOpenProject, projectPath: job)
      quiet(st)
      let said = st.refusalOf
      doAssert st.settle(st.recordsStatus.state == ssReady), st.recordsStatus.why
      doAssert incoming(heldRecords) == 1,
        "a refused open swept the survey another program is staging"
      doAssert st.inProject and st.project.doc.name == "Other job",
        "the previous project was left: " & st.project.doc.name
      doAssert st.recordsFile == records, st.recordsFile
      doAssert "Held job" in said and "has it open" in said and
        said.endsWith("it was not opened."), said
      doAssert "read-only" notin said, said
      doAssert st.openRefusal == said, st.openRefusal
      fs.unlock(ours)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.project.doc.name == "Held job"), "the folder did not open once the lock was free"
      doAssert st.openRefusal.len == 0, st.openRefusal
      quiet(st)
      doAssert st.settle(st.recordsStatus == (ssReady, heldRecords, "")),
        "the records database did not open: " & st.recordsStatus.why
      doAssert incoming(heldRecords) == 0, "the open with the lock left a dead import's survey"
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
      doAssert st.settle(st.inProject and st.project.doc.name == "Locked out"), "the folder did not open once the lock file could"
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
        doAssert s2.settle(s2.inProject)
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
      doAssert st.settle(st.inProject and st.project.doc.name == "Newer job"), "the folder did not open once the version was known"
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

    block sessionTableWhenNotKept:
      let log = fx.dir / "session-log.csv"
      writeFile(log, SessionLog)
      let noTime = fx.dir / "no-time.csv"
      writeFile(noTime, "shot point,note\n1000,a\n")
      # the project's database cannot be opened: its folder is a file
      let held = fx.dir / "config-nodb"
      createDir(held / "records")
      writeFile(held / "records" / "projects", "a file where the folder would be")
      var st = start(held)
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "NoDatabase")
      doAssert st.settle(st.inProject and st.recordsStatus.state == ssUnavailable and
        st.jobs.active.len == 0), "the project's database was not unavailable"
      st.checkSession(log, fx.dir, ShotLogNotKept)
      st.apply Command(kind: ckImportShotLog, logPath: noTime)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.said("no column is mapped as GPSTB or Time (UTC)"),
        "a log with no time was not refused"
      doAssert st.sessionRows.len == 3, "a log with no time changed the table"
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      doAssert st.shotTableView == nil, "the session table outlived the project"
      st.shutdown()

    block windowAndAgent:
      let heldDir = fx.dir / "Agent held"
      let newerDir = fx.dir / "Agent newer"
      let writeDir = fx.dir / "Agent write"
      var st = start(config)
      for (dir, name) in [(heldDir, "Agent held"), (newerDir, "Agent newer"),
          (writeDir, "Agent write")]:
        st.apply Command(kind: ckNewProject, projectPath: dir, projectName: name)
        doAssert st.settle(st.inProject and st.project.doc.name == name)
        quiet(st)
        st.apply Command(kind: ckCloseProject)
        doAssert st.settle(not st.inProject)
        quiet(st)
      st.flushFiles()
      let text = readFile(newerDir / ProjectFileName)
      doAssert "(version 1)" in text, "the document has no version 1 to raise"
      writeFile(newerDir / ProjectFileName, text.replace("(version 1)", "(version 2)"))
      let keep = fx.dir / "Agent keep"
      st.apply Command(kind: ckNewProject, projectPath: keep, projectName: "Agent keep")
      doAssert st.settle(st.inProject)
      quiet(st)
      let records = st.recordsFile
      var ours = fs.lockFile(heldDir / LockName, initDuration())
      doAssert ours.locked, ours.failure
      fault(writeDir, fkFail, {foWrite})
      var first: array[3, string]
      for relaunch in [false, true]:
        st.relaunchOnProjectChange(relaunch)
        for origin in [coWindow, coAgent]:
          for i, (dir, why) in [(heldDir, "has it open"), (newerDir, "a newer viewSEG made it"),
              (writeDir, "cannot be written")]:
            let before = st.log.len
            st.apply Command(kind: ckOpenProject, projectPath: dir, origin: origin)
            quiet(st)
            let said = st.refusalOf
            doAssert st.project.doc.name == "Agent keep", st.project.doc.name
            doAssert st.recordsFile == records, st.recordsFile
            doAssert st.log.len > before and st.log[st.log.len - 1].text == st.openRefusal,
              "the refusal was not the last log line: " & st.openRefusal
            doAssert said.startsWith("The project " & dir.extractFilename & " (") and
              why in said and said.endsWith("it was not opened.") and '\n' notin said,
              "not the one sentence (relaunch " & $relaunch & "): " & st.openRefusal
            doAssert st.openRefusal == said, st.openRefusal
            if first[i].len == 0: first[i] = said
            doAssert said == first[i], "other words than " & first[i] & ": " & said
      fs.unlock(ours)
      fault(writeDir, fkNone)
      st.shutdown()

    block atStart:
      proc landInDefault(name, why: string; arm: proc (dir: string)) =
        let dir = fx.dir / name
        var maker = start(config)
        maker.apply Command(kind: ckNewProject, projectPath: dir, projectName: name)
        doAssert maker.settle(maker.inProject and maker.project.doc.name == name)
        quiet(maker)
        maker.apply Command(kind: ckCloseProject)
        doAssert maker.settle(not maker.inProject)
        quiet(maker)
        maker.flushFiles()
        maker.shutdown()
        arm(dir)
        let cfg = fx.dir / ("cfg-" & name)
        createDir(cfg)
        writeFile(cfg / SettingsFileName, settingsDocument(Settings(
          reopenProject: true, lastProject: dir)))
        var st = start(cfg)
        st.keepSettingsIn(cfg, loadSettings(cfg / SettingsFileName))
        st.keepDefaultProjectIn(cfg)
        st.openStartupProject(none(string), coWindow, @[])
        doAssert st.settle(st.inProject and st.jobs.active.len == 0),
          name & " at start did not open the default"
        doAssert st.project.dir == st.defaultProjectDir, st.project.dir
        doAssert st.openRefusal.startsWith("The project " & name & " (") and
          why in st.openRefusal and st.openRefusal.endsWith("it was not opened.") and
          '\n' notin st.openRefusal, "not the one sentence at start: " & st.openRefusal
        st.shutdown()
      var startLock: FileLock
      landInDefault("Start held", "has it open") do (dir: string):
        startLock = fs.lockFile(dir / LockName, initDuration())
        doAssert startLock.locked, startLock.failure
      fs.unlock(startLock)
      landInDefault("Start newer", "a newer viewSEG made it") do (dir: string):
        let doc = dir / ProjectFileName
        writeFile(doc, readFile(doc).replace("(version 1)", "(version 2)"))
      landInDefault("Nowrite", "cannot be written") do (dir: string):
        fault(dir, fkFail, {foWrite})
      fault(fx.dir / "Nowrite", fkNone)

    block posted:
      privateAccess(AppState)
      privateAccess(ProjectState)
      let keep = fx.dir / "Posted keep"
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: keep, projectName: "Posted keep")
      doAssert st.settle(st.inProject and st.project.doc.name == "Posted keep")
      quiet(st)
      let records = st.recordsFile
      let slipped = fx.dir / "Slipped"
      createDir(slipped)
      var held = fs.lockFile(slipped / LockName, initDuration())
      doAssert held.locked, held.failure
      st.project.job = JobId(1)
      st.inbox.poster.post Msg(job: JobId(1), kind: mkProject, news: ProjectNews(
        dir: slipped, kind: pnOpened,
        doc: ProjectDoc(name: "Slipped", version: ProjectVersion + 1),
        lock: held, owner: Owner(host: "ws", user: "ada", pid: 9)))
      discard st.drainInbox()
      quiet(st)
      doAssert st.project.doc.name == "Posted keep",
        "a posted open was adopted: " & st.project.doc.name
      doAssert st.recordsFile == records, st.recordsFile
      let said = st.refusalOf
      doAssert "Slipped" in said and "a newer viewSEG made it" in said and
        said.endsWith("it was not opened."), said
      doAssert st.openRefusal == said, st.openRefusal
      var again = fs.lockFile(slipped / LockName, initDuration())
      doAssert again.locked, "the lock taken for the refused open was not released: " &
        again.failure
      fs.unlock(again)
      let deniedDir = fx.dir / "Posted denied"
      createDir(deniedDir)
      st.project.job = JobId(2)
      st.inbox.poster.post Msg(job: JobId(2), kind: mkProject, news: ProjectNews(
        dir: deniedDir, kind: pnOpened, doc: ProjectDoc(name: "Posted denied"),
        lock: FileLock(failure: "Permission denied"), owner: Owner()))
      discard st.drainInbox()
      quiet(st)
      let denied = st.refusalOf
      doAssert st.project.doc.name == "Posted keep",
        "a posted open was adopted: " & st.project.doc.name
      doAssert "cannot be opened" in denied and "Permission denied" in denied and
        denied.endsWith("it was not opened."), denied
      let busyDir = fx.dir / "Posted held"
      createDir(busyDir)
      st.project.job = JobId(3)
      st.inbox.poster.post Msg(job: JobId(3), kind: mkProject, news: ProjectNews(
        dir: busyDir, kind: pnOpened, doc: ProjectDoc(name: "Posted held"),
        lock: FileLock(), owner: Owner()))
      discard st.drainInbox()
      quiet(st)
      let busy = st.refusalOf
      doAssert st.project.doc.name == "Posted keep",
        "a posted open was adopted: " & st.project.doc.name
      doAssert "has it open" in busy and busy.endsWith("it was not opened."), busy
      st.shutdown()

  echo "tprojectreadonly: done"

when isMainModule:
  main()
