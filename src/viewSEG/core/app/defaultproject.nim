## The project named "default": the one open when no other is. It lives in
## the program's settings folder, as the folder `default` there, and is an
## ordinary project (its own document, records database and lock). This
## module keeps where it is and what waits until it is open; the state opens
## it.

import std/os
import ../command

const DefaultProjectName* = "default"
  ## The default project's name, and its folder's in the settings folder.

type
  DefaultProject* = object
    ## The default project of a run: its folder, and the commands that wait
    ## until its open is answered.
    dir: string ## "" when this run has none (its settings are not kept)
    waiting: seq[Command] ## applied once the open is answered, opened or not
    ready: bool ## the open was answered: `waiting` may be applied

proc keepIn*(d: var DefaultProject; settingsDir: string) =
  ## From now on the default project is the folder `default` in
  ## `settingsDir` (absolute); with "" this run has none.
  d.dir = if settingsDir.len == 0: "" else: settingsDir / DefaultProjectName

func dir*(d: DefaultProject): string {.inline.} =
  ## The default project's folder; "" when this run has none.
  d.dir

func isDefault*(d: DefaultProject; dir: string): bool {.inline.} =
  ## Whether the project folder `dir` is the default project's.
  d.dir.len > 0 and dir == d.dir

proc waitFor*(d: var DefaultProject; cmds: openArray[Command]) =
  ## `cmds` are applied once the default project's open is answered.
  d.waiting.add cmds

proc answered*(d: var DefaultProject) =
  ## The default project's open was answered (opened, refused, failed) or
  ## never started: what waits for it may be applied.
  d.ready = d.waiting.len > 0

proc takeReady*(d: var DefaultProject): seq[Command] =
  ## The commands to apply now, in the order given; none while the open is
  ## still under way.
  if d.ready:
    d.ready = false
    result = move d.waiting
    d.waiting = @[]
