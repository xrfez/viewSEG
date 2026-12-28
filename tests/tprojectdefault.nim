## The project named "default", in the settings folder (docs/project.md), without a window:
##
## - a first start makes it (its project.nif, named "default") and opens it; a second start
##   opens the same one: nothing made again, its id and its records database kept; it is
##   never "recent" and never the project reopened at the next start;
## - a project that is refused (another program has it open) or missing ends in the default
##   project, and the sentence that says why the other was not opened stays shown;
##   the startup Open job fails with that refusal even when default opens;
## - Close leaves a project for the default; Close in the default changes nothing and says
##   that it stays open;
## - if startup cannot make or open the default project, it keeps the reason and discards
##   the commands that were waiting for the project;
## - a file opened or listed while the start's project is being opened waits and is opened in
##   that project once it is open, also when the project of the last run is missing and the
##   default is opened instead; a shot log imported then is the project's; an agent's command
##   sent then is answered "the project is opening" and is not queued;
## - an underlay added or changed while that open is held waits and is kept in the project,
##   also after a reopen; an agent's underlay is not queued;
## - a project open that is cancelled while its drive does not answer falls back to the
##   default and opens the waiting file in it;
## - another project asked for while one is being opened waits, and opens once that open is
##   answered; an agent's ask is answered "the project is opening" and is not opened.
##
## A cancelled open used to leave the refusal sentence empty.
## Seen to fail: with `openDefaultProject` opening nothing, "the default project was not
## made"; with the fallback in `takeOpened` left out, "a refused project did not end in the
## default"; with `openRefusal` cleared when the default opens, "the refusal is not shown";
## with the close arm not opening the default, "Close did not land in the default"; with
## `takeOpened` keeping the default as a recent project and the one to reopen, `lastProject`
## held its folder. With the default's failure said as any other project's, "Cannot make the
## default project" was not in the log. With `apply` not holding a command while a project is
## being opened, "the file opened in the gap was closed" and "the folder added in the gap was
## dropped". With the door still waiting only for the old set, a project-folder command was
## ignored as "no project is open" and the agent's answer did not say "the project is
## opening". With `ckImportShotLog` not held, "the shot log imported in the gap was dropped".
## With `ckUnderlay` not held, "the underlay added in the gap was dropped". With
## `endProjectWork` only forgetting the open, "a cancelled open did not end in the default".
## With the refusal saying the project waits, the log did not hold "is not opened: ask again".
## With startup answering the queue instead of abandoning it when no project could open,
## the queued browse listed files without a project.
## Running adoption during inspection writes files other than the lock file.
## The inspection writes nothing to a project with no id: with the id given before the probe
## returns, "the inspection gave a project with no id one".
## Leaving the probe handle open prevents a later open from taking the lock.
## Taking the job error only from the fallback result leaves startup Open done with an
## empty error when default opens.
## With removing a queued project open not ending that project work, the browse and Open
## after removal stayed queued behind a project that would never open.
## With the old removal handler, the open ended before the jobs inbox was drained.
## Without rollback after lock refusal, starting in a new default leaves its folder behind.
## Dropping rollback's leftover paths from the creation error hides the default's document.
## Removing the empty-arrangement check made the default write a layout at creation.
## With the CSV read held until the first drain, the read and then the comparison finished
## after each drain but before its idle check. Both checks passed before the table was listed,
## failing "the shot log imported in the gap was dropped". Wait for the table itself.
##
## Quick; headless.

import std/[algorithm, json, options, os, sequtils, strutils, times]
import viewSEG/core/[agentlevels, filesystem, inbox, jobs, project, projectjobs, projectnif, shotlog,
  state]
import viewSEG/core/app/defaultproject
import viewSEG/remote/[schema, tools]
import viewSEG/core/underlayrows
import viewSEG/view/joblist
from viewSEG/core/vendormaps import VendorFolderName, VendorReadmeName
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

proc inspectFolder(root: string) =
  let dir = root / "Inspect"
  createDir(dir)
  let doc = dir / ProjectFileName
  writeFile(doc, projectDocument(ProjectDoc(name: "Inspect")))
  let box = initInbox()
  let jobs = initJobs()
  defer: discard jobs.stop()
  proc inspect(dir: string): string =
    var mail: seq[Msg] = @[]
    let job = jobs.submit(JobSpec(title: "Inspect the project", lane: jlInteractive),
      inspectProjectWork(dir, box.poster))
    doAssert waitUntil((box.drainInto(mail); mail.len > 0))
    doAssert mail[0].kind == mkProject and mail[0].job == job and
      mail[0].news.kind == pnInspected
    result = mail[0].news.openProblem

  let missing = root / "Missing inspection"
  doAssert "there is no project.nif" in inspect(missing) and not dirExists(missing),
    "inspection made a project"
  doAssert inspect(dir).len == 0
  let path = dir / LockName
  doAssert readFile(path) == "", "the inspection wrote to the lock file"
  doAssert files(dir) == @[ProjectFileName] and not fileExists(dir / OwnerName),
    "the inspection wrote project files"
  doAssert readFile(doc) == projectDocument(ProjectDoc(name: "Inspect")),
    "the inspection gave a project with no id one"
  doAssert inspect(dir).len == 0
  var lock = fs.lockFile(path, initDuration())
  defer: fs.unlock(lock)
  doAssert lock.locked, "the inspection retained the lock"

proc refusedNewDefault(root: string) =
  for configName in ["config-startup", "config-default"]:
    let config = root / configName
    let home = config / DefaultProjectName
    let lock = home / LockName
    var st = start(config)
    defer: st.finish()
    fault(lock, fkFail, {foOpen})
    defer: release(lock)
    if configName == "config-startup":
      st.openStartupProject(none(string), coWindow, @[])
    else:
      st.openDefaultProject()
    doAssert st.settled(st.jobs.active.len == 0 and st.openRefusal.len > 0)
    doAssert not st.inProject and "the project's lock file cannot be opened" in st.openRefusal,
      st.openRefusal
    doAssert not dirExists(home), "the refused new default left its folder behind"
    doAssert calls(foWrite, home / ProjectFileName) == 0,
      "the refused new default tried writing before taking its lock"

proc failedDefaultNote(root: string) =
  for atStartup in [true, false]:
    let config = root / (if atStartup: "startup-note" else: "default-note")
    let home = config / DefaultProjectName
    let doc = home / ProjectFileName
    let note = home / VendorFolderName / VendorReadmeName
    var st = start(config)
    defer: st.finish()
    fault(note, fkHang, {foOpen})
    defer: release(note)
    if atStartup: st.openStartupProject(none(string), coWindow, @[])
    else: st.openDefaultProject()
    doAssert st.settled(hung() == 1), "the default did not reach its vendor note"
    fault(doc, fkFail, {foWrite})
    defer: release(doc)
    fault(note, fkFail, {foOpen})
    doAssert st.settled(st.jobs.active.len == 0 and st.openRefusal.len > 0)
    doAssert not st.inProject and fileExists(doc) and note in st.openRefusal, st.openRefusal
    doAssert "could not remove " & doc in st.openRefusal,
      "the default's creation error omitted its leftover document"

proc main*() =
  install()
  withFixtures fx:
    inspectFolder(fx.dir)
    refusedNewDefault(canonical(fx.dir))
    failedDefaultNote(canonical(fx.dir))
    let config = fx.dir / "config"
    let home = canonical(config / DefaultProjectName)
    var recordsBefore: seq[string]
    var id = ""
    block firstStartMakesIt:
      var st = start(config)
      doAssert st.defaultProjectDir == home, st.defaultProjectDir
      st.apply Command(kind: ckLayout, arrangement: "[Window][Seismic]\n")
      st.openDefaultProject()
      doAssert st.settled(st.inProject), "the default project was not made"
      doAssert st.project.dir == home, st.project.dir
      doAssert st.project.doc.name == DefaultProjectName, st.project.doc.name
      doAssert fileExists(home / ProjectFileName)
      doAssert not fileExists(home / ProjectLayoutName), "the default wrote a layout at creation"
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
      doAssert st.settled(st.jobs.active.len == 0)
      doAssert st.settings.lastProject.len == 0, st.settings.lastProject
      let revision = st.project.revision
      st.apply Command(kind: ckCloseProject, origin: coAgent)
      st.apply Command(kind: ckCloseProject)
      doAssert st.settled(st.jobs.active.len == 0)
      doAssert st.project.dir == home and st.project.revision == revision,
        "Close in the default changed it"
      doAssert st.said("The default project stays open") == 2
      st.finish()
    block secondOpenWaits:
      # another project asked for while the default is being opened waits, and opens once
      # that open is answered. An agent's ask is not queued.
      var st = start(config)
      st.agentLevel = alKeep
      st.openDefaultProject()
      st.apply Command(kind: ckOpenProject, projectPath: job, origin: coAgent)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.said("the project is opening") == 1, $st.log.mapIt(it.text)
      # (the default's question to its records database holds the second open back a moment
      # with no job listed: the wait is for the second project itself)
      doAssert st.settled(st.inProject and st.project.dir == canonical(job) and
        st.jobs.active.len == 0), st.project.dir
      st.finish()
    block startGapWaits:
      # A file opened or listed while the start's project open is under way is opened in the
      # project once its open is answered. An agent's command is answered "the project is
      # opening" and is not queued.
      let segy = canonical(fx.oneTraceSegy())
      let listed = fx.dir / "listed"
      let agentListed = fx.dir / "agent-listed"
      createDir(listed)
      createDir(agentListed)
      var st = start(config)
      st.openDefaultProject()
      st.apply Command(kind: ckOpen, paths: @[segy])
      st.apply Command(kind: ckBrowse, paths: @[listed])
      st.apply Command(kind: ckBrowse, paths: @[agentListed], origin: coAgent)
      doAssert st.settled(st.inProject and st.jobs.active.len == 0)
      doAssert st.project.dir == home
      doAssert st.settled(st.sessions.anyIt(it.path == segy)),
        "the file opened in the gap was closed"
      doAssert st.settled(st.fileList.folder == canonical(listed)), st.fileList.folder
      doAssert st.said("the project is opening") == 1, $st.log.mapIt(it.text)
      st.finish()
    block removedQueuedProjectOpenReleasesBrowseAndOpen:
      let segy = canonical(fx.oneTraceSegy())
      let listed = fx.dir / "listed-after-removal"
      createDir(listed)
      var gate: Gate
      gate.close()
      defer: gate.open()
      var st = start(config)
      let blocker = st.jobs.submit(JobSpec(title: "Hold the lane", lane: jlInteractive,
        cancellable: false), proc (ctx: JobContext) {.gcsafe.} =
        {.cast(gcsafe).}: gate.waitAt(ctx))
      doAssert waitUntil(st.jobs.info(blocker).get.state == jsRunning), "the lane was not held"
      st.apply Command(kind: ckOpenProject, projectPath: job)
      let queued = st.jobs.active[^1].id
      doAssert queued != NoJob and st.jobs.info(queued).get.state == jsQueued,
        "the project open was not queued"
      let rows = jobRows(st.jobs.list, st.jobs.queues, fs.now())
      doAssert rows.queued.len == 1 and rows.queued[0].id == queued and rows.queued[0].canRemove,
        "waiting project open had no trash button"
      let refusals = st.said("the open was cancelled")
      st.apply Command(kind: ckRemoveJob, job: queued, queuedOnly: true, origin: coAgent)
      doAssert st.said("the open was cancelled") == refusals,
        "the remove command ended the project open before the jobs inbox was drained"
      discard st.drainInbox()
      doAssert st.said("the open was cancelled") == refusals + 1,
        "the project open did not take its cancelled ending"
      st.apply Command(kind: ckBrowse, paths: @[listed])
      st.apply Command(kind: ckOpen, paths: @[segy])
      gate.open()
      doAssert st.settled(st.inProject and st.jobs.active.len == 0)
      doAssert st.project.dir == home
      doAssert st.settled(st.fileList.folder == canonical(listed)), "browse stayed queued"
      doAssert st.settled(st.sessions.anyIt(it.path == segy)), "Open stayed queued"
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
      doAssert st.settled(st.inProject and st.shotTableListed),
        "the shot log imported in the gap was dropped"
      st.finish()
    block startGapWaitsForAnUnderlay:
      # An underlay asked while the start's project open is held waits: it is kept in that
      # project, also after a reopen. An agent's underlay is not queued.
      let other = fx.dir / "config6"
      let job = canonical(fx.dir / "Underlaid")
      createDir(job)
      writeFile(job / ProjectFileName, projectDocument(ProjectDoc(name: "Underlaid")))
      let mine = job / "mine.tif"
      let theirs = job / "theirs.tif"
      writeFile(mine, "")
      writeFile(theirs, "")
      var gate: Gate
      gate.close()
      defer: gate.open()
      var st = start(other)
      st.agentLevel = alKeep
      let blocker = st.jobs.submit(JobSpec(title: "Hold the lane", lane: jlInteractive,
        cancellable: false), proc (ctx: JobContext) {.gcsafe.} =
        {.cast(gcsafe).}: gate.waitAt(ctx))
      doAssert waitUntil(st.jobs.info(blocker).get.state == jsRunning), "the lane was not held"
      st.openStartupProject(some(job), coWindow, @[])
      st.apply Command(kind: ckUnderlay, underlayDo: uaAdd, underlayFile: mine)
      st.apply Command(kind: ckUnderlay, underlayDo: uaOpacity, underlayFile: mine,
        underlayOpacity: 0.4)
      var applied = false
      let answer = parseJson(st.runCommand(Frontend(), $ %*{"kind": "underlay",
        "underlayDo": "add", "underlayFile": theirs}, applied))
      let reply = parseJson(answer["content"][0]["text"].getStr)
      doAssert applied and answer{"isError"}.getBool and reply{"ignored"}.getBool,
        "the agent's answer while a project opens: " & $answer
      doAssert reply{"messages"}.len > 0 and
        "the project is opening" in reply{"messages"}[0]{"text"}.getStr,
        "the agent was not told the project is opening: " & $answer
      gate.open()
      doAssert st.settled(st.inProject and st.jobs.active.len == 0)
      doAssert st.project.dir == job, st.project.dir
      doAssert st.project.doc.underlays.mapIt(it.key).sorted == @[mine],
        "the underlay added in the gap was dropped: " & $st.project.doc.underlays.mapIt(it.key)
      st.finish()
      var again = start(other)
      again.openStartupProject(some(job), coWindow, @[])
      doAssert again.settled(again.inProject and again.jobs.active.len == 0)
      doAssert again.underlays.len == 1 and again.underlays.find(mine) >= 0,
        "the underlay did not stay with the project"
      doAssert again.underlays[again.underlays.find(mine)].entry.opacity == 0.4,
        "the opacity asked in the gap was not kept"
      again.finish()
    block startGapHoldsEveryCommand:
      # A command the old door did not wait for, sent while the start's project opens, waits
      # and runs once that open is answered. An agent command sent then is answered "the
      # project is opening" and is not queued.
      let other = fx.dir / "config7"
      let data = canonical(fx.dir / "gap-folder")
      let agentData = canonical(fx.dir / "agent-folder")
      createDir(data)
      createDir(agentData)
      var gate: Gate
      gate.close()
      defer: gate.open()
      var st = start(other)
      st.agentLevel = alKeep
      let blocker = st.jobs.submit(JobSpec(title: "Hold the lane", lane: jlInteractive,
        cancellable: false), proc (ctx: JobContext) {.gcsafe.} =
        {.cast(gcsafe).}: gate.waitAt(ctx))
      doAssert waitUntil(st.jobs.info(blocker).get.state == jsRunning), "the lane was not held"
      doAssert not declared(WaitKinds), "the old waiting set is still named"
      st.openDefaultProject()
      st.apply Command(kind: ckProjectFolder, folderAction: faAdd, folderPath: data)
      var applied = false
      let answer = parseJson(st.runCommand(Frontend(), $ %*{"kind": "project folder",
        "folderAction": "add", "folderPath": agentData}, applied))
      let reply = parseJson(answer["content"][0]["text"].getStr)
      doAssert applied and answer{"isError"}.getBool and reply{"ignored"}.getBool,
        "the agent's answer while a project opens: " & $answer
      doAssert reply{"messages"}.len > 0 and
        "the project is opening" in reply{"messages"}[0]{"text"}.getStr,
        "the agent was not told the project is opening: " & $answer
      gate.open()
      doAssert st.settled(st.inProject and st.jobs.active.len == 0)
      doAssert st.project.doc.isDataFolder(st.project.folders, data),
        "the folder added in the gap was dropped"
      doAssert not st.project.doc.isDataFolder(st.project.folders, agentData),
        "the agent's folder was applied"
      st.finish()
    block startGapWaitsThroughAMissingProject:
      # The project of the last run is missing: the file waits for the default project.
      let segy = canonical(fx.oneTraceSegy())
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: fx.dir / "gone")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: segy)
      doAssert st.settled(st.inProject and st.jobs.active.len == 0)
      doAssert st.project.dir == home
      doAssert st.settled(st.sessions.anyIt(it.path == segy)),
        "the file opened in the gap was closed"
      st.finish()
    block startupOpenFallsBack:
      let asked = canonical(fx.dir / "Missing startup project")
      let segy = canonical(fx.oneTraceSegy())
      var st = start(config)
      defer: st.finish()
      st.openStartupProject(some(asked), coWindow, @[segy])
      # The database can still owe a held-survey answer when no job is active.
      doAssert st.settled(st.inProject and st.sessions.anyIt(it.path == segy) and
        st.jobs.active.len == 0), "the startup file did not open in default"
      doAssert st.project.dir == home
      doAssert asked in st.openRefusal and "there is no project.nif" in st.openRefusal,
        st.openRefusal
      let opened = st.jobs.list.filterIt(it.spec.title == "Open the startup project")
      doAssert opened.len == 1
      let startup = opened[0]
      doAssert startup.state == jsFailed and startup.error == st.openRefusal,
        "startup Open ended " & $startup.state & " with error '" & startup.error & "'"
      doAssert st.said("there is no project.nif") == 1, st.openRefusal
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
      doAssert st.settled(st.sessions.anyIt(it.path == segy)),
        "the file opened in the gap was not opened"
      doAssert st.jobs.list.countIt(it.spec.title.startsWith("Open the project")) == 2,
        $st.jobs.list.mapIt(it.spec.title)
      doAssert stalled in st.openRefusal and "cancelled" in st.openRefusal, st.openRefusal
      release(stalled)
      st.finish()
    block cannotBeMade:
      let other = fx.dir / "config3"
      let data = fx.dir / "data"
      createDir(data)
      var st = start(other)
      fault(canonical(other / DefaultProjectName), fkFail, {foWrite})
      st.openStartupProject(none(string), coWindow, @[])
      st.apply Command(kind: ckBrowse, paths: @[data])
      doAssert st.settled(st.jobs.active.len == 0 and st.openRefusal.len > 0)
      fault(canonical(other / DefaultProjectName), fkNone)
      doAssert not st.inProject
      doAssert st.fileList.folder.len == 0, "queued browse listed files without a project"
      doAssert st.said("Cannot make the default project") == 1, st.openRefusal
      doAssert "no project is open" in st.openRefusal, st.openRefusal
      st.finish()
      doAssert uiCalls().len == 0, $uiCalls()
    block cannotBeOpened:
      var holder = start(config)
      holder.openDefaultProject()
      doAssert holder.settled(holder.inProject)
      var st = start(fx.dir / "config4", config) # its own records, the same default project
      st.openStartupProject(none(string), coWindow, @[])
      st.apply Command(kind: ckOpen, paths: @[fx.oneTraceSegy()])
      doAssert st.settled(st.jobs.active.len == 0 and st.openRefusal.len > 0)
      doAssert not st.inProject
      doAssert st.sessions.len == 0, "queued file opened without a project"
      doAssert st.said("has it open") == 1, st.openRefusal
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
      let opened = st.jobs.list.filterIt(it.spec.title == "Open the startup project")
      doAssert opened.len == 1
      doAssert opened[0].state == jsFailed and opened[0].error == st.openRefusal,
        "Jobs must keep both startup failures: " & opened[0].error
    echo "tprojectdefault: ok"

when isMainModule: main()
