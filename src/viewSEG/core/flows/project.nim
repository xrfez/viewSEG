## The project open cycle: opening or making a project, the default opened when
## none is, a failure that falls back to it, and the question asked before leaving
## while ordered writing work runs. Where the default project is, and which
## project a start opens, is set here. The carry-out of an open that has finished
## stays in `core/state`.

import std/[importutils, options, sequtils, strutils]
import ../[agentlevels, appstate, command, inbox, jobs, log, project, projectjobs, threads]
import ../app/lifecycle
from ../reads/files import canonical
from ../reads/project import writingWork
from ../reads/settings import needsKeepWords
import base

privateAccess(AppState)
privateAccess(ProjectState)

proc openDefault*(state: var AppState; by: CommandOrigin)

proc openFailed*(state: var AppState; sentence: string; tryDefault: bool; refused = false) =
  ## Logs `sentence` as why a project was not opened. While none is open and a
  ## default is configured, or when `refused`, keeps that sentence as the status
  ## line; with `tryDefault` then, opens the default project.
  state.log.add(sevError, "project", sentence)
  let starting = not state.inProject and state.projectGap.dir.len > 0
  if starting or refused:
    state.openRefusal = sentence
    inc state.openRefusals
  if starting and tryDefault: state.openDefault(coWindow)

proc askBeforeLeaving*(state: var AppState; on: bool) =
  ## With `on`, a window's Close, Open or New asked while `writingWork` names
  ## something is held (`leaveAsking`) until `answerLeave`.
  state.leaveAsk.turn(on)

proc holdsLeave*(state: var AppState; cmd: Command): bool =
  ## Whether the project change `cmd` must not go on now; an agent's is refused
  ## here, in words.
  let work = state.writingWork
  case state.leaveAsk.consider(cmd, work)
  of lrGo: false
  of lrAsk: true
  of lrRefuse:
    state.ignore(cmd, refusalWords(work))
    true

proc openProject*(state: var AppState; dir: string; by: CommandOrigin; make = false;
    np = NewProject(); useSurvey = false; orMake = false; leaving = none(Command)) =
  ## Schedules Open or New for `dir`. When Open would restart the program, the
  ## job checks the folder first. Otherwise it opens the project and also makes
  ## it with `make`, or with `orMake` if the document is missing. `leaving` is the
  ## command that leaves the open project: it may be held or refused first.
  template p: untyped = state.project
  if p.job != NoJob:
    state.log.add(sevWarning, "project", "The project " & p.jobDir.untitled & " is being " &
      "opened; " & dir.untitled & " is not " & (if make: "made" else: "opened") &
      ": ask again once " & p.jobDir.untitled & " is open.")
    return
  if not make and p.dir == dir:
    state.log.add(sevInfo, "project", "The project " & p.doc.name & " is open already.")
    return
  # Opening a project is a keep: below keep, no job, so no lock file.
  if not make and by != coWindow and state.agentLevel < alKeep:
    let reason = needsKeepWords(state.agentLevel)
    if not state.inProject and state.projectGap.dir.len > 0:
      state.openFailed("Cannot open the project " & dir & ": " & reason & ".", true)
    else: state.ignore(Command(kind: ckOpenProject, origin: by), reason)
    return
  if leaving.isSome and p.dir.len > 0 and state.holdsLeave(leaving.get): return
  # with a project open, a new start of the program opens it (D368)
  let relaunch = state.relaunch.on and p.dir.len > 0
  let work = if relaunch and not make:
      state.openRefusal = ""
      inspectProjectWork(dir, state.inbox.poster)
    else:
      openProjectWork(dir, state.inbox.poster, make, np, addr state.disk, orMake,
        state.recordsHome)
  p.job = state.jobs.submit(JobSpec(title: (if make: "Make the project " else:
    "Open the project ") & dir.untitled, lane: jlInteractive, showWaitingRemove: not make), work)
  (p.jobDir, p.jobBy, p.useSurvey) = (dir, by, useSurvey)
  if relaunch and make: state.relaunch.makeFor(p.job, state.log)

func defaultProjectOptions*(state: AppState): NewProject =
  ## The options a default project is made with: `DefaultProjectName` and the
  ## processing in effect, which is taken. The presets in effect are passed but not
  ## taken (`takePresets` stays false), so the default project starts with none of its own.
  ## The default project is created without a window arrangement.
  NewProject(name: DefaultProjectName, presets: state.settings.displayPresets,
    processing: state.settings.plot.processing, takeProcessing: true)

proc openDefault*(state: var AppState; by: CommandOrigin) =
  ## Opens or creates the default project and answers requests waiting for it.
  let dir = state.projectGap.dir
  if dir.len > 0 and state.project.dir != dir:
    state.openProject(dir, by, orMake = true, np = state.defaultProjectOptions)
  if state.project.job == NoJob or state.project.jobDir != dir: state.projectGap.answered()

proc newProject*(state: var AppState; cmd: Command) =
  ## Makes a project with the window arrangement in effect and the first entry for each
  ## data folder. Opens it or requests a restart after creation.
  if cmd.projectPath.len == 0:
    state.ignore(cmd, "no folder was named for the project")
    return
  let dir = canonical(cmd.projectPath)
  let name = if not cmd.projectName.isEmptyOrWhitespace: cmd.projectName.strip else: dir.untitled
  let why = projectNameProblem(name)
  if why.len > 0:
    state.ignore(cmd, "the project's name cannot be \"" & name & "\": " & why)
    return
  var data: seq[string] = @[]
  for d in cmd.dataFolders:
    if d.len > 0:
      let path = canonical(d)
      if not data.anyIt(it.sameFolder(path)): data.add(path)
  if data.len == 0 and state.files.folder.len > 0: data.add state.files.folder
  for d in data:
    if dir.isInside(d):
      state.log.add(sevWarning, "project", "A project cannot be made inside its data folder " &
        d & ": data folders are never written to. Choose another place.")
      return
  let np = NewProject(name: name, data: data, arrangement: state.arrangement,
    presets: state.settings.displayPresets, takePresets: cmd.takePresets,
    processing: state.settings.plot.processing, takeProcessing: true)
  state.openProject(dir, cmd.origin, make = true, np = np, useSurvey = cmd.useSurvey,
    leaving = some(cmd))

proc keepDefaultProjectIn*(state: var AppState; dir: string) =
  ## From now on the project open when no other is, is the folder `default`
  ## (`DefaultProjectName`) in the settings folder `dir`; with "" this run has none.
  state.projectGap.keepIn(if dir.len == 0: "" else: canonical(dir))

proc openStartupProject*(state: var AppState; project: Option[string]; by: CommandOrigin;
    paths: seq[string]) =
  ## Opens the startup project and browses the supplied data in it after its job returns.
  assertUiThread()
  var request = StartRequest(project: project, by: by, reopenLast: state.settings.reopenProject,
    lastProject: state.settings.lastProject, defaultProject: state.projectGap.dir)
  if project.isSome and project.get.len > 0: request.project = some(projectDirOf(canonical(project.get)))
  if request.lastProject.len > 0: request.lastProject = canonical(request.lastProject)
  if state.settings.recentFolders.len > 0: request.recentFolder = state.settings.recentFolders[0]
  var named: seq[string] = @[]
  for path in paths: named.add canonical(path)
  state.project.jobDir = if request.project.isSome and request.project.get.len > 0:
    request.project.get else: request.defaultProject
  let denied = if state.agentLevel < alKeep: needsKeepWords(state.agentLevel) else: ""
  state.project.jobBy = by
  state.project.job = state.jobs.submit(JobSpec(title: "Open the startup project",
    lane: jlInteractive, cancellable: false), startProjectWork(request, named,
    state.projectGap, state.defaultProjectOptions, denied, state.inbox.poster,
    state.recordsHome))
