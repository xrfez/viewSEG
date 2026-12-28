## Decisions of a project's life: a change as a new start, the question asked
## before leaving while ordered writing work runs, the default project and what
## waits while one is opening, and a survey close or open held until survey work
## ends.
##
## A project change as a quit and a new start of the program. With it on,
## Project > Open, New and Close, asked while a project is open, do not change
## the project inside the program: the state records one request, the project
## the new copy opens, and the frontend quits as it always does and starts the
## program again in that project. A quit the user asked for no later than that
## wins: the program ends and does not start again. New first makes the project, on the job that
## makes one, without opening it here; the request follows once it is made. A
## state without the frontend (a test) changes the project inside the program
## unless it turns this on. This module keeps the request, the make job it
## waits for, and the command line the new copy is given. A project an agent asked for is
## opened by the new copy as the agent's (`ProjectByAgentOption`): for the session only,
## as an agent's open is, so the saved settings do not change. A main window that was
## fullscreen opens fullscreen again in the new copy (`FullscreenOption`).
##
## Which running work a project change or a quit asks about, and the question that
## is waiting for the user's answer.
##
## The work asked about is work the user ordered that writes: its job says so
## (`JobSpec.userWrite`). The program's own reading and scanning is never asked
## about. Stopping it and going on cancels it as any project change or quit does;
## survey work is waited for.
##
## The project named "default": the one open when no other is. It lives in
## the program's settings folder, as the folder `default` there, and is an
## ordinary project (its own document, records database and lock). This
## module keeps where it is, and what waits while no project is open and one
## is being opened (the start's, or the default opened instead); the state
## opens it.
##
## A survey close or open waits here until survey work ends (`SurveyLeave`).
##
## Command, Close and Open decisions take facts and return choices for the
## caller to carry out. Open decisions cover the request, its replies and the
## handling of a failure.
##
## The entry points in `leaveask`, `defaultproject` and `relaunch` forward only
## the `turn` and `dir` overloads for their own state types.

import std/[options, os, strutils]
import ../[agentlevels, command, filesystem, inbox, jobs, log]

const
  CloseProjectHelp* = "Restart in the default project. If it is already open, nothing changes."
    ## The Close project tooltip in the Project window and menu.
  ProjectOption* = "--project"
    ## the command line's option that names the project a start opens:
    ## `--project=<folder>`; alone, or with nothing after `=`, the default project
  ProjectByAgentOption* = "--project-by-agent"
    ## with `ProjectOption`, the program's own: an agent asked for the project, which the
    ## start opens as the agent's (the saved settings do not change)
  FullscreenOption* = "--fullscreen"
    ## the program's own, `--fullscreen=<x>,<y>`: the main window was fullscreen on the
    ## screen with its top-left corner there, and the new start opens it so
  RelaunchSource = "project" ## the log's source for what is said here

type
  StartRequest* = object
    ## The requested project and the choices saved from the last run.
    project*: Option[string] ## normalized explicit folder; some("") asks for default
    by*: CommandOrigin       ## who explicitly asked for the project
    reopenLast*: bool        ## whether startup may reopen the saved project
    lastProject*: string     ## saved project folder, or "" when none was saved
    defaultProject*: string  ## default project folder, or "" when there is no configured default
    recentFolder*: string    ## last listed data folder, or "" when none was saved

  StartPath* = object
    ## A startup argument or drop, classified by the caller.
    path*: string    ## the normalized path supplied on the command line or in the drop
    project*: string ## normalized project folder, or "" for a data path

  StartChoice* = object
    ## Which project to try first, and what to browse once it is open.
    dir*: string        ## the project folder to try first, or "" when none was chosen
    by*: CommandOrigin  ## origin used to open the chosen project
    makeDefault*: bool  ## create the chosen project if it is the default and has no document
    files*: seq[string] ## data paths to browse once a project has opened
    quiet*: bool        ## the recently listed folder is only listed again

  Relaunch* = object
    ## Whether a project change starts the program again, and the change asked for.
    on: bool                   ## a project change is a new start
    wanted: bool               ## a new start is asked for
    dir: string                ## the project folder the new copy opens; "" for the default project
    by: CommandOrigin          ## who asked for the project change
    making: JobId = NoJob      ## the job making a project the new copy opens once it is made
    beforeReply: JobId = NoJob ## a checked Open waits for its socket reply
    checkedDir: string

  CarriedOn* = object
    ## What a run was given for itself, and how its main window is, for its new copy.
    agent*: bool       ## agent control is on at the change
    socket*: string    ## where agent control listens (an absolute path)
    level*: AgentLevel ## the level agent control runs at now
    levelGiven*: bool  ## the run was started with a level of its own (`--mcp-level`)
    fullscreen*: Option[(int, int)]
      ## the main window is fullscreen, on the screen with this top-left corner

func chooseStartProject*(request: StartRequest; paths: openArray[StartPath]): StartChoice =
  ## Selects an explicit project, the first project among the supplied paths, the last
  ## project if reopening is enabled, or the default. Every data path goes with the choice.
  ## The default may be created. With no paths or project request, the recently listed
  ## folder can be listed again in the default.
  var positionalProject = ""
  result = StartChoice(files: @[])
  for path in paths:
    if path.project.len == 0:
      result.files.add path.path
    elif positionalProject.len == 0:
      positionalProject = path.project

  if request.project.isSome:
    result.dir = request.project.get
    if result.dir.len > 0: result.by = request.by
  elif positionalProject.len > 0:
    result.dir = positionalProject
  elif request.reopenLast and request.lastProject.len > 0:
    result.dir = request.lastProject
  else:
    if paths.len == 0 and request.recentFolder.len > 0:
      result.files.add request.recentFolder
      result.quiet = true

  if result.dir.len == 0: result.dir = request.defaultProject
  result.makeDefault = result.dir.len > 0 and result.dir == request.defaultProject

func on*(r: Relaunch): bool {.inline.} =
  ## Whether a project change, with a project open, starts the program again.
  r.on

proc turn*(r: var Relaunch; on: bool) =
  ## From now on a project change starts the program again (`on`), or changes
  ## the project inside the program.
  r.on = on

func wanted*(r: Relaunch): bool {.inline.} =
  ## Whether a new start of the program is asked for.
  r.wanted

func dir*(r: Relaunch): string {.inline.} =
  ## The project folder the new copy opens; "" for the default project.
  r.dir

func by*(r: Relaunch): CommandOrigin {.inline.} =
  ## Who asked for the new start: the new copy opens the project as theirs.
  r.by

func placeWords(dir: string): string =
  ## How a sentence names the project folder `dir`; "" is the default project.
  if dir.len == 0: "the default project" else: "the project " & dir

func startsAgainWords*(dir: string): string =
  ## How every sentence of a new start in the project folder `dir` begins: "viewSEG starts
  ## again in the project <dir>", or "in the default project" for "".
  "viewSEG starts again in " & placeWords(dir)

func restartWords(dir: string): string =
  ## The sentence said when a new start is asked for.
  startsAgainWords(dir) & ": the window closes and opens again, and an agent's connection ends."

func notStartedWords*(exe, dir, why: string): string =
  ## The sentence said when the new copy, the program `exe` opening the project folder
  ## `dir` ("" for the default project), could not be started; `why` is the system's reason,
  ## of which only the first line is shown, up to the first CR or LF.
  let nl = why.find({'\r', '\n'})
  "viewSEG could not be started again in " & placeWords(dir) & ": the program " & exe &
    " did not start (" & (if nl < 0: why else: why.substr(0, nl - 1)) & ")."

proc request*(r: var Relaunch; dir: string; by: CommandOrigin; log: var MessageLog): bool
    {.discardable.} =
  ## Asks, for `by`, for a new start in the project folder `dir` ("" for the
  ## default project), and says so: true. A second request while one is waiting
  ## changes nothing (false).
  if r.wanted:
    log.add(sevInfo, RelaunchSource, "viewSEG is starting again already: " &
      (if dir.len == 0: "the default project" else: dir) & " is not opened.")
    return false
  result = true
  (r.wanted, r.dir, r.by) = (true, dir, by)
  log.add(sevInfo, RelaunchSource, restartWords(dir))

proc makeFor*(r: var Relaunch; job: JobId; log: var MessageLog) =
  ## `job` makes a project that the new copy opens once it is made: the
  ## project open now stays open meanwhile.
  r.making = job
  log.add(sevInfo, RelaunchSource, "Once the project is made, viewSEG starts again in it: " &
    "the window closes and opens again, and an agent's connection ends.")

proc replyBeforeOpen*(r: var Relaunch; job: JobId) =
  ## Makes this inspection wait for its answer to be queued before restarting.
  (r.beforeReply, r.checkedDir) = (job, "")

proc inspected*(r: var Relaunch; job: JobId; dir: string; by: CommandOrigin; log: var MessageLog) =
  ## Requests the restart after a successful inspection, or offers it to the socket caller.
  if r.beforeReply == job: r.checkedDir = dir
  else: r.request(dir, by, log)

func checkedOpen*(r: Relaunch; job: JobId): string =
  ## The successful inspection's folder when it is waiting for this job's reply.
  if job == r.beforeReply: r.checkedDir else: ""

proc finishOpenReply*(r: var Relaunch; job: JobId; answered: bool; log: var MessageLog) =
  ## Consumes the checked folder. Only a queued reply permits a socket Open to restart.
  let dir = r.checkedOpen(job)
  (r.beforeReply, r.checkedDir) = (NoJob, "")
  if answered: r.request(dir, coAgent, log)

proc tookMade*(r: var Relaunch; job: JobId): bool =
  ## Whether `job` is the make job of `makeFor`; it is forgotten then. The
  ## project it made is not opened here: `made` asks for the new start.
  result = job != NoJob and job == r.making
  if result: r.making = NoJob

proc made*(r: var Relaunch; dir, name: string; by: CommandOrigin; log: var MessageLog) =
  ## The project `name` in folder `dir` was made for `by`: the new start in it is asked for.
  log.add(sevInfo, RelaunchSource, "Made the project " & name & ".")
  r.request(dir, by, log)

func relaunchArgs*(c: CarriedOn; dir: string; by = coWindow): seq[string] =
  ## The command line of the new copy that opens the project folder `dir`
  ## ("" for the default project) for `by`: agent control on at the same socket and
  ## level when it is on now; the level alone when the run was started with
  ## one and agent control is off now; `ProjectByAgentOption` when an agent asked;
  ## `FullscreenOption` when the main window is fullscreen. No file to open, no other option.
  result = @[]
  if c.agent: result.add "--mcp=" & c.socket
  if c.agent or c.levelGiven: result.add "--mcp-level=" & agentLevelWord(c.level)
  result.add ProjectOption & "=" & dir
  if by == coAgent: result.add ProjectByAgentOption
  if c.fullscreen.isSome:
    let (x, y) = c.fullscreen.get
    result.add FullscreenOption & "=" & $x & "," & $y

type
  LeaveRule* = enum
    ## What to do with a project change.
    lrGo     ## carry it out
    lrAsk    ## it is held: the user is asked first
    lrRefuse ## an agent's: refused with `refusalWords`

  LeaveAsk* = object
    ## The project change held until the user answers.
    on: bool              ## a frontend can show the question
    held: Option[Command] ## the change asked about

func writingWork*(jobs: openArray[JobInfo]): seq[string] =
  ## The titles of the ordered writing work that waits or runs, each once. A job
  ## whose cancel was asked for is not named.
  result = @[]
  for job in jobs:
    if job.spec.userWrite and job.state in {jsQueued, jsRunning} and not job.cancelRequested and
        job.spec.title notin result:
      result.add job.spec.title

func refusalWords*(work: openArray[string]): string =
  ## Why an agent's project change is refused while `work` is running, and what to do.
  "work is still writing (" & work.join(", ") & ") and a project change would stop it: " &
    "wait until it ends, or stop it first (cancel job), then ask again"

proc turn*(ask: var LeaveAsk; on: bool) =
  ## With `on`, a window's project change is held and asked about while ordered
  ## writing work runs; off, it is carried out at once.
  ask.on = on
  if not on: ask.held = none(Command)

func ruleFor(ask: LeaveAsk; cmd: Command; work: openArray[string]): LeaveRule =
  ## What to do with the project change `cmd` while `work` runs.
  if cmd.stopsWork or work.len == 0: lrGo
  elif cmd.origin == coAgent: lrRefuse
  elif not ask.on: lrGo
  else: lrAsk

func refused*(ask: LeaveAsk; cmd: Command; work: openArray[string]): bool =
  ## Whether the project change `cmd` is refused while `work` runs, decided
  ## without holding it: an agent's is refused before anything else is asked
  ## of the user, such as approving a write.
  ask.ruleFor(cmd, work) == lrRefuse

proc consider*(ask: var LeaveAsk; cmd: Command; work: openArray[string]): LeaveRule =
  ## Decides on the project change `cmd` while `work` runs. A newer change takes
  ## the place of one still waiting for an answer.
  result = ask.ruleFor(cmd, work)
  if result == lrAsk: ask.held = some(cmd)

func asking*(ask: LeaveAsk): bool {.inline.} =
  ## Whether a project change waits for the user's answer.
  ask.held.isSome

proc answer*(ask: var LeaveAsk; goOn: bool): Option[Command] =
  ## Takes the held change. With `goOn` it is returned, marked to stop the work
  ## without a further question; otherwise it is dropped.
  result = none(Command)
  if goOn and ask.held.isSome:
    var cmd = ask.held.get
    cmd.stopsWork = true
    result = some(cmd)
  ask.held = none(Command)

const
  DefaultProjectName* = "default"
    ## The default project's name, and its folder's in the settings folder.

type
  ProjectGap* = object
    ## The moments of a run with no project open: the default project that
    ## fills them, and the commands that wait until a project's open is
    ## answered.
    dir: string ## the default project's folder; "" when this run has none
    waiting: seq[Command] ## applied once an open is answered, opened or not
    ready: bool ## an open was answered: `waiting` may be applied
    startupBrowse: bool ## the first command lists files supplied at startup

proc keepIn*(g: var ProjectGap; settingsDir: string) =
  ## From now on the default project is the folder `default` in
  ## `settingsDir` (absolute); with "" this run has none.
  g.dir = if settingsDir.len == 0: "" else: settingsDir / DefaultProjectName

func dir*(g: ProjectGap): string {.inline.} =
  ## The default project's folder; "" when this run has none.
  g.dir

func isDefault*(g: ProjectGap; dir: string): bool {.inline.} =
  ## Whether the project folder `dir` is the default project's.
  g.dir.len > 0 and dir == g.dir

func failureWords*(g: ProjectGap; dir, reason: string; making = false): string =
  ## The status and log sentence for a project that could not be opened or made.
  let home = g.isDefault(dir)
  "Cannot " & (if making: "make" else: "open") & " the " &
    (if home: "default project " else: "project ") & dir & ": " & reason &
    (if home: "; no project is open." else: ".")

proc browseFirst*(g: var ProjectGap; paths: sink seq[string]; quiet: bool) =
  ## Startup paths precede files requested while the job was checking them. They
  ## wait for the project's survey check and any restore.
  if paths.len > 0:
    g.waiting.insert(Command(kind: ckBrowse, paths: paths, showFirst: not quiet, quiet: quiet,
      atStart: true), 0)
    g.startupBrowse = true

proc waitFor*(g: var ProjectGap; cmds: openArray[Command]) =
  ## `cmds` are applied, after those already waiting, once a project's open
  ## is answered.
  g.waiting.add cmds

proc answered*(g: var ProjectGap) =
  ## A project's open was answered (opened, refused, failed) or never
  ## started: what waits for it may be applied.
  g.ready = g.waiting.len > 0

proc abandonOpen*(g: var ProjectGap) =
  ## Drops the waiting commands when startup cannot open a project.
  g.waiting.setLen 0
  g.ready = false
  g.startupBrowse = false

proc takeReady*(g: var ProjectGap; surveyBusy = false): seq[Command] =
  ## Takes commands in order after the project open is answered. When startup
  ## paths lead the queue, it also waits for survey work to finish.
  if g.ready and not (g.startupBrowse and surveyBusy):
    g.ready = false
    g.startupBrowse = false
    result = move g.waiting

type
  SurveyLeave* = object
    ## Pending project changes that may proceed once survey work ends.
    closing: Option[Command]
    opening: Option[Msg]

proc deferClose*(leave: var SurveyLeave; cmd: Command) =
  ## Retains the Close request until the survey can be left.
  leave.closing = some(cmd)

proc takeClose*(leave: var SurveyLeave): Option[Command] =
  ## Consumes the pending Close request.
  result = move leave.closing
  leave.closing = none(Command)

proc deferOpen*(leave: var SurveyLeave; message: sink Msg) =
  ## Retains a project open result while the current survey finishes.
  leave.opening = some(message)

func hasOpen*(leave: SurveyLeave): bool =
  ## Whether a project open result is waiting.
  leave.opening.isSome

proc takeOpen*(leave: var SurveyLeave): Option[Msg] =
  ## Consumes the project open result.
  result = move leave.opening
  leave.opening = none(Msg)

proc cancelLeave*(leave: var SurveyLeave) =
  ## Quit supersedes pending project changes and releases the next project's lock.
  leave.closing = none(Command)
  if leave.hasOpen:
    var opening = leave.takeOpen()
    fs.unlock(opening.get.news.lock)

type
  CommandDisposition* = enum
    ## What becomes of a command that passed the survey refusal.
    cmApply  ## carried out now
    cmWait   ## waits until the project being opened is answered (`ProjectGap.waitFor`)
    cmRefuse ## refused: the project is opening

  CloseDisposition* = enum
    ## What Close project does. The last three leave the project: the question
    ## asked before leaving (`LeaveAsk`) may hold or refuse them first.
    ccNotOpen ## refused: no project is open
    ccDefault ## nothing: the default project stays open
    ccDefer ## held until survey work ends (`SurveyLeave.deferClose`)
    ccRestart ## a new start of the program opens the default project (`Relaunch.request`)
    ccHere ## the project is left here and the default project opened

func commandDisposition*(kind: CommandKind; origin: CommandOrigin;
    inProject, opening: bool): CommandDisposition =
  ## What becomes of a command of `kind` from `origin`, where `inProject` tells
  ## whether a project is open and `opening` whether one is being opened. While
  ## none is open and one is opening, a window command waits and an agent command,
  ## a single trace-rule edit or a hand pick is refused; a cancel or remove is
  ## carried out, so the open can be stopped.
  if inProject or not opening or kind in {ckCancelJob, ckRemoveJob}: cmApply
  # A hand pick that waited would be made after the click, on whatever record is shown then.
  elif origin == coAgent or kind in {ckTraceRule, ckHandPick}: cmRefuse
  else: cmWait

func closeDisposition*(inProject, isDefault, surveyBusy, restarts: bool): CloseDisposition =
  ## What Close project does, where `inProject` tells whether a project is open,
  ## `isDefault` whether it is the default project, `surveyBusy` whether survey
  ## work runs and `restarts` whether a project change starts the program again.
  if not inProject: ccNotOpen
  elif isDefault: ccDefault
  elif surveyBusy: ccDefer
  elif restarts: ccRestart
  else: ccHere

func leaves*(d: CloseDisposition): bool {.inline.} =
  ## Whether the close leaves the project, so the leave question comes first.
  d in {ccDefer, ccRestart, ccHere}

type
  OpenDisposition* = enum ## What to do with an Open or New request.
    odBusy                ## another open job owns the request slot
    odAlreadyOpen         ## the requested project is already open
    odDenied              ## the command origin lacks permission to open it
    odInspect             ## check the project for a restart
    odOpen                ## open or make the project here
    odMakeForRelaunch     ## make the project here for the next start to open

  OpenArrival* = enum ## What to do before settling a project-open reply.
    oaIgnore          ## a stale reply with no lock to release
    oaUnlock          ## a stale reply with a lock to release
    oaDefer           ## hold the reply until survey work ends
    oaSettle          ## clear the current job and handle the outcome

  OpenOutcome* = enum ## What to do with the settled reply.
    ooFailed          ## report the worker's failure
    ooRefused         ## report the worker's refusal
    ooRefuse          ## report the writability verdict
    ooUnlockAndRefuse ## release the lock and report the writability verdict
    ooRelaunch        ## release the lock and restart in the project just made
    ooAdopt           ## adopt the open project here

  InspectionDisposition* = enum ## What to do with an inspection reply.
    idIgnore                    ## the reply is stale
    idRefused                   ## the current inspection found a problem
    idReady                     ## the current inspection cleared the project for restart

  StartupOpenDisposition* = enum ## How an open reply enters startup handling.
    soOrdinary                   ## hand the reply directly to the ordinary open handler
    soFailed                     ## report the startup failure and abandon the wait
    soEmpty                      ## take the startup browse and answer with no project
    soOpened                     ## take the startup browse and hand over the open project

  FailureDisposition* = enum ## What to do in addition to logging the failure.
    fdLog                    ## the log suffices
    fdKeep                   ## retain the reason as an open refusal
    fdFallback               ## retain the reason and open the default project

  OpenEndDisposition* = enum ## How to handle an open job ending without a settled reply.
    oeDeferred               ## the reply is still held until survey work ends
    oeFailed                 ## report the job's error
    oeCancelled              ## report that the open was cancelled

func projectOpenRequest*(origin: CommandOrigin; level: AgentLevel;
    busy, sameDir, make, inProject, restarts: bool): OpenDisposition =
  ## Selects the request action before any leave question or job submission.
  ## New may make a project for the next start, while Open inspects it first.
  result =
    if busy: odBusy
    elif not make and sameDir: odAlreadyOpen
    elif not make and origin != coWindow and level < alKeep: odDenied
    elif inProject and restarts:
      if make: odMakeForRelaunch else: odInspect
    else: odOpen

func openArrival*(current, locked, failed, refused, surveyBusy: bool): OpenArrival =
  ## Selects stale locks for release and successful replies to defer during survey work.
  result =
    if not current:
      if locked: oaUnlock else: oaIgnore
    elif not failed and not refused and surveyBusy: oaDefer
    else: oaSettle

func openOutcome*(failure, refusal, verdict: string; locked, made: bool): OpenOutcome =
  ## Selects an outcome for a reply ready to settle. The worker's failure and
  ## refusal take precedence over the writability verdict from `refusedOpen`.
  result =
    if failure.len > 0: ooFailed
    elif refusal.len > 0: ooRefused
    elif verdict.len > 0:
      if locked: ooUnlockAndRefuse else: ooRefuse
    elif made: ooRelaunch
    else: ooAdopt

func inspectionReply*(current: bool; problem: string): InspectionDisposition =
  ## Selects what an inspection reply does, given whether its job is current and
  ## the open problem it found, if any.
  result =
    if not current: idIgnore
    elif problem.len > 0: idRefused
    else: idReady

func startupReply*(current, startup, failed, hasDir: bool): StartupOpenDisposition =
  ## Selects whether a current startup reply failed, opened a project or sent
  ## only browse data. Other replies enter the ordinary open handler directly.
  result =
    if not (current and startup): soOrdinary
    elif failed: soFailed
    elif not hasDir: soEmpty
    else: soOpened

func openFailure*(inProject, hasDefault, tryDefault, refused: bool): FailureDisposition =
  ## Keep refusals and, with a default configured and no open project, any failure.
  ## In that gap, `tryDefault` selects fallback even on refusal.
  result =
    if not inProject and hasDefault:
      if tryDefault: fdFallback else: fdKeep
    elif refused: fdKeep
    else: fdLog

func openJobEnd*(deferred: bool; status: JobState): OpenEndDisposition =
  ## Keeps an open reply pending through job completion when survey work holds it.
  ## Otherwise reports the worker's error or the cancellation.
  result =
    if deferred: oeDeferred
    elif status == jsFailed: oeFailed
    else: oeCancelled

type
  SwitchDisposition* = enum ## How to hand off the session on a local close or successful open.
    swStay                  ## No project to close.
    swLeave                 ## Leave without adopting another records store.
    swUserRecords           ## Leave and adopt the user's records store.
    swFirstOpen             ## Clear the loose session and report discarded lists.
    swFirstNew              ## Keep open files and carry lists and sensors into the new project.
    swReplaceOpen           ## Leave the old project and restore an existing one.
    swReplaceNew            ## Leave the old project and start a new one with its own lists.

func switchDisposition*(wasIn, created, restoreUser, switchRecords: bool): SwitchDisposition =
  ## A local close returns to the user context (`restoreUser`), optionally switching
  ## records stores. An incoming project always binds its own store after handoff.
  ## Only a first creation keeps the open files, station moves, trace rules and sensors.
  if restoreUser:
    if not wasIn: result = swStay
    elif switchRecords: result = swUserRecords
    else: result = swLeave
  elif wasIn:
    result = if created: swReplaceNew else: swReplaceOpen
  else:
    result = if created: swFirstNew else: swFirstOpen
