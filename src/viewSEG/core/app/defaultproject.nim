## The project named "default": the one open when no other is. It lives in
## the program's settings folder, as the folder `default` there, and is an
## ordinary project (its own document, records database and lock). This
## module keeps where it is, and what waits while no project is open and one
## is being opened (the start's, or the default opened instead); the state
## opens it.

import std/os
import ../command

const
  DefaultProjectName* = "default"
    ## The default project's name, and its folder's in the settings folder.
  WaitKinds* = {ckOpen, ckBrowse, ckShowFile, ckShowTrace, ckOpenPair, ckLoadSurvey,
      ckImportShotLog, ckUnderlay}
    ## The commands that open or list files (seismic, survey, shot log files), and
    ## every underlay action: with no project open and one being opened, they wait
    ## for its open to be answered.

type
  ProjectGap* = object
    ## The moments of a run with no project open: the default project that
    ## fills them, and the commands that wait until a project's open is
    ## answered.
    dir: string ## the default project's folder; "" when this run has none
    waiting: seq[Command] ## applied once an open is answered, opened or not
    ready: bool ## an open was answered: `waiting` may be applied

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
  ## Startup paths precede files requested while the job was checking them.
  if paths.len > 0:
    g.waiting.insert(Command(kind: ckBrowse, paths: paths, showFirst: not quiet, quiet: quiet), 0)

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

proc takeReady*(g: var ProjectGap): seq[Command] =
  ## The commands to apply now, in the order given; none while no open was
  ## answered since they were given.
  if g.ready:
    g.ready = false
    result = move g.waiting
