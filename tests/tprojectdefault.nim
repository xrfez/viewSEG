## The project named "default", in the settings folder (docs/project.md), without a window:
##
## - a first start makes it (its project.nif, named "default") and opens it; a second start
##   opens the same one: nothing made again, its id and its records database kept; it is
##   never "recent" and never the project reopened at the next start;
## - a project that is refused (another program has it open) or missing ends in the default
##   project, and the sentence that says why the other was not opened stays shown;
## - Close leaves a project for the default; Close in the default changes nothing and says
##   that it stays open;
## - a default project that cannot be made (its folder cannot be written) or opened (another
##   program holds its lock) leaves no project open and says why in one sentence; what waited
##   for it (the command line's files) still goes on;
## - a file opened or listed while the start's project is being opened, from the window or an
##   agent, waits and is opened in that project once it is open, also when the project of the
##   last run is missing and the default is opened instead; a shot log imported then is the
##   project's;
## - the start's project open that ends without an answer (cancelled while its drive does not
##   answer, and left) ends in the default project, the file opened meanwhile in it; the
##   default's own open ended so leaves no project, opens none again, and opens the file;
## - another project asked for while one is being opened is not opened, and the refusal says
##   to ask again once the other is open.
##
## A cancelled open used to leave the refusal sentence empty.
## Seen to fail: with `openDefaultProject` opening nothing, "the default project was not
## made"; with the fallback in `takeOpened` left out, "a refused project did not end in the
## default"; with `openRefusal` cleared when the default opens, "the refusal is not shown";
## with the close arm not opening the default, "Close did not land in the default"; with
## `takeOpened` keeping the default as a recent project and the one to reopen, `lastProject`
## held its folder. With the default's failure said as any other project's, "Cannot make the
## default project" was not in the log. With `apply` not holding the commands of
## `WaitKinds` while a project is being opened, "the file opened in the gap was closed"; with
## `ckImportShotLog` left out of them, "the shot log imported in the gap was dropped". With
## `endProjectWork` only forgetting the open, "a cancelled open did not end in the default";
## with it not answering the default's own open, or opening the default again after it, "the
## file opened in the gap was not opened". With the refusal saying the project waits, the
## log did not hold "is not opened: ask again".
## With a failed startup releasing the commands queued for it, "files opened without a project".
##
## Quick; headless.

import std/[algorithm, options, os, sequtils, strutils, times]
import viewSEG/core/[filesystem, jobs, project, shotlog, state]
import viewSEG/core/app/defaultproject
import utils/[faultyfs, fixtures, waiting]

template settled(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc start(config: string; defaultIn = ""): AppState =
  ## A run whose settings folder is `config`, as a window start makes it; its default
  ## project in `defaultIn` when given, else in `config`.
  result = initAppState()
  result.rememberFilesIn(config)
  result.keepDefaultProjectIn(if defaultIn.len > 0: defaultIn else: config)

proc bare(config: string): AppState =
  ## A run with no default project.
  result = initAppState()
  result.rememberFilesIn(config)

proc said(st: AppState; part: string): int =
  ## How many messages of the log hold `part`.
  for e in st.log:
    if part in e.text: inc result

proc files(dir: string): seq[string] =
  ## Every file under `dir`, relative, sorted; the lock and owner notes left out.
  for f in walkDirRec(dir, relative = true):
    if f.extractFilename notin [LockName, OwnerName]: result.add f
  result.sort()

proc opening(st: AppState; name: string): JobId =
  ## The job that opens (or makes) the project in the folder `name`.
  for j in st.jobs.active:
    if j.spec.title.endsWith("the project " & name): return j.id
  doAssert false, "no open of " & name & ": " & $st.jobs.active.mapIt(it.spec.title)

proc finish(st: var AppState) =
  discard st.settled(st.jobs.active.len == 0)
  discard st.shutdown()

proc main*() =
  install()
  withFixtures fx:
    let config = fx.dir / "config"
    let home = canonical(config / DefaultProjectName)
    var recordsBefore: seq[string]
    var id = ""
    block firstStartMakesIt:
      var st = start(config)
      doAssert st.defaultProjectDir == home, st.defaultProjectDir
      st.openDefaultProject()
      doAssert st.settled(st.inProject), "the default project was not made"
      doAssert st.project.dir == home, st.project.dir
      doAssert st.project.doc.name == DefaultProjectName, st.project.doc.name
      doAssert fileExists(home / ProjectFileName)
      doAssert st.said("Made the project default") == 1
      doAssert st.settings.lastProject.len == 0, st.settings.lastProject
      doAssert home notin st.settings.recentProjects, "the default became recent"
      id = st.project.doc.id
      st.finish()
      recordsBefore = files(config / "records")
      doAssert recordsBefore.len > 0, "no records database"
    block secondStartOpensTheSame:
      var st = start(config)
      st.openDefaultProject()
      doAssert st.settled(st.inProject), "the default project was not opened"
      doAssert st.project.dir == home
      doAssert st.said("Opened the project default") == 1 and st.said("Made the project") == 0
      doAssert st.project.doc.id == id, "made again: " & st.project.doc.id
      st.finish()
      doAssert files(config / "records") == recordsBefore, $files(config / "records")
    let job = fx.dir / "Job"
    block refusedEndsInDefault:
      var holder = bare(fx.dir / "config2")
      holder.apply Command(kind: ckNewProject, projectPath: job)
      doAssert holder.settled(holder.inProject and holder.project.dir == canonical(job))
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job) # the project of the last run
      doAssert st.settled(st.inProject), "a refused project did not end in the default"
      doAssert st.project.dir == home
      doAssert "it was not opened" in st.openRefusal and "Job" in st.openRefusal,
        "the refusal is not shown: " & st.openRefusal
      st.finish()
      holder.finish()
    block missingEndsInDefault:
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: fx.dir / "gone")
      doAssert st.settled(st.inProject), "a missing project did not end in the default"
      doAssert st.project.dir == home
      doAssert "Cannot open the project" in st.openRefusal, st.openRefusal
      doAssert st.said("Cannot open the project") == 1
      st.finish()
    block closeLandsInDefault:
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settled(st.inProject and st.project.dir == canonical(job))
      doAssert st.openRefusal.len == 0, st.openRefusal
      doAssert st.settings.lastProject == canonical(job)
      st.apply Command(kind: ckCloseProject)
      doAssert st.settled(st.inProject and st.project.dir == home),
        "Close did not land in the default: " & st.project.dir
      doAssert st.settings.lastProject.len == 0, st.settings.lastProject
      let revision = st.project.revision
      st.apply Command(kind: ckCloseProject, origin: coAgent)
      st.apply Command(kind: ckCloseProject)
      doAssert st.settled(st.jobs.active.len == 0)
      doAssert st.project.dir == home and st.project.revision == revision,
        "Close in the default changed it"
      doAssert st.said("The default project stays open") == 2
      st.finish()
    block secondOpenRefused:
      # another project asked for while the default is being opened is not opened, and the
      # refusal says so
      var st = start(config)
      st.openDefaultProject()
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.said("Job is not opened: ask again once default is open") == 1,
        $st.log.mapIt(it.text)
      doAssert st.settled(st.inProject and st.jobs.active.len == 0)
      doAssert st.project.dir == home, st.project.dir
      st.finish()
    block startGapWaits:
      # A file opened or listed while the start's project open is under way, from the
      # window or an agent, is opened in the project once its open is answered.
      let segy = canonical(fx.oneTraceSegy())
      let listed = fx.dir / "listed"
      createDir(listed)
      var st = start(config)
      st.openDefaultProject()
      st.apply Command(kind: ckOpen, paths: @[segy])
      st.apply Command(kind: ckBrowse, paths: @[listed], origin: coAgent)
      doAssert st.settled(st.inProject and st.jobs.active.len == 0)
      doAssert st.project.dir == home
      doAssert st.sessions.anyIt(it.path == segy), "the file opened in the gap was closed"
      doAssert st.fileList.folder == canonical(listed), st.fileList.folder
      st.finish()
    block startGapWaitsForAShotLog:
      # a shot log imported in the gap is the project's: it is not dropped when it lands
      let other = fx.dir / "config5"
      let log = fx.dir / "shots.csv"
      writeFile(log, "101,1772323201000000\n102,1772323202000000\n")
      var map = initShotLogMap()
      map.hasHeader = false
      map.roles = @[crFileNumber, crTime]
      map.dateTimePattern = EpochMicros
      var st = start(other)
      st.openDefaultProject()
      st.apply Command(kind: ckImportShotLog, logPath: log, logMap: map, logMapped: true)
      doAssert st.settled(st.inProject and st.jobs.active.len == 0)
      doAssert st.shotLogCount == 1, "the shot log imported in the gap was dropped"
      st.finish()
    block startGapWaitsThroughAMissingProject:
      # The project of the last run is missing: the file waits for the default project.
      let segy = canonical(fx.oneTraceSegy())
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: fx.dir / "gone")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: segy)
      doAssert st.settled(st.inProject and st.jobs.active.len == 0)
      doAssert st.project.dir == home
      doAssert st.sessions.anyIt(it.path == segy), "the file opened in the gap was closed"
      st.finish()
    block cancelledOpenEndsInDefault:
      # The start's project open is cancelled while its drive does not answer, and left
      # after `CancelGrace`: the default project is opened, and the file waits for it.
      let segy = canonical(fx.oneTraceSegy())
      let stalled = canonical(fx.dir / "Stalled")
      fault(stalled, fkHang)
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: stalled)
      st.apply Command(kind: ckOpen, paths: @[segy])
      doAssert waitUntil(hung() > 0), "the project open did not reach its drive"
      st.apply Command(kind: ckCancelJob, job: st.opening("Stalled"))
      advanceFsClock(CancelGrace + initDuration(seconds = 1))
      doAssert st.settled(st.inProject and st.jobs.active.len == 0),
        "a cancelled open did not end in the default"
      doAssert st.project.dir == home, st.project.dir
      doAssert st.sessions.anyIt(it.path == segy), "the file opened in the gap was not opened"
      doAssert st.jobs.list.countIt(it.spec.title.startsWith("Open the project")) == 2,
        $st.jobs.list.mapIt(it.spec.title)
      doAssert stalled in st.openRefusal and "cancelled" in st.openRefusal, st.openRefusal
      release(stalled)
      st.finish()
    block cancelledDefaultOpensNone:
      # The default's own open is cancelled the same way: no project is open, no open
      # starts again, and the file opened meanwhile is opened with none.
      let segy = canonical(fx.oneTraceSegy())
      let other = fx.dir / "config6"
      let stalled = canonical(other / DefaultProjectName)
      fault(stalled, fkHang)
      var st = start(other)
      st.openDefaultProject()
      st.apply Command(kind: ckOpen, paths: @[segy])
      doAssert waitUntil(hung() > 0), "the default's open did not reach its drive"
      st.apply Command(kind: ckCancelJob, job: st.opening(DefaultProjectName))
      advanceFsClock(CancelGrace + initDuration(seconds = 1))
      doAssert st.settled(st.sessions.anyIt(it.path == segy) and st.jobs.active.len == 0),
        "the file opened in the gap was not opened"
      doAssert not st.inProject
      doAssert st.jobs.list.countIt(it.spec.title.endsWith("the project " &
        DefaultProjectName)) == 1,
        $st.jobs.list.mapIt(it.spec.title)
      release(stalled)
      st.finish()
    block cannotBeMade:
      let other = fx.dir / "config3"
      let data = fx.dir / "data"
      createDir(data)
      var st = start(other)
      fault(canonical(other / DefaultProjectName), fkFail, {foWrite})
      st.openDefaultProject([Command(kind: ckBrowse, paths: @[data])])
      doAssert st.settled(st.jobs.active.len == 0 and st.fileList.folder == canonical(data)),
        "what waited for the default project did not go on: " & st.fileList.folder
      fault(canonical(other / DefaultProjectName), fkNone)
      doAssert not st.inProject
      doAssert st.said("Cannot make the default project") == 1, st.openRefusal
      doAssert "no project is open" in st.openRefusal, st.openRefusal
      st.finish()
      doAssert uiCalls().len == 0, $uiCalls()
    block cannotBeOpened:
      var holder = start(config)
      holder.openDefaultProject()
      doAssert holder.settled(holder.inProject)
      var st = start(fx.dir / "config4", config) # its own records, the same default project
      st.openDefaultProject()
      doAssert st.settled(st.jobs.active.len == 0 and st.openRefusal.len > 0)
      doAssert not st.inProject
      doAssert st.said("it was not opened") == 1, st.openRefusal
      st.finish()
      holder.finish()
    block neitherStartupProjectCanOpen:
      let config = fx.dir / "blocked-start"
      let home = config / DefaultProjectName
      let asked = fx.dir / "Missing project"
      let segy = fx.oneTraceSegy()
      createDir(config)
      writeFile(home, "a file occupies the folder's path")
      var st = start(config)
      defer: st.finish()
      st.openStartupProject(some(asked), coWindow, @[segy])
      st.apply Command(kind: ckOpen, paths: @[segy])
      doAssert st.settled(st.jobs.active.len == 0), "startup did not finish"
      doAssert not st.inProject and st.sessions.len == 0, "files opened without a project"
      doAssert asked in st.openRefusal and "there is no project.nif" in st.openRefusal and
        home in st.openRefusal and "Cannot make the default project" in st.openRefusal,
        "both startup failures must be kept: " & st.openRefusal
    echo "tprojectdefault: ok"

when isMainModule: main()
