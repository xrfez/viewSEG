## Which running work a project change or a quit asks about, and the question that
## is waiting for the user's answer.
##
## The work asked about is work the user ordered that writes: its job says so
## (`JobSpec.userWrite`). The program's own reading and scanning is never asked
## about. Stopping it and going on cancels it as any project change or quit does;
## survey work is waited for.

import std/[options, strutils]
import ../[command, jobs]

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
