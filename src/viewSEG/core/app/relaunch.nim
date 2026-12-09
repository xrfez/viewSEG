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

import std/[options, strutils]
import ../agentlevels, ../command, ../jobs, ../log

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
