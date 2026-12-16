## The project named "default": the one open when no other is. It lives in
## the program's settings folder, as the folder `default` there, and is an
## ordinary project (its own document, records database and lock). Where it is,
## and what waits while no project is open and one is being opened, is decided
## in `lifecycle`; the names are passed on here.

import lifecycle

export DefaultProjectName, ProjectGap, keepIn, isDefault, failureWords,
  browseFirst, waitFor, answered, abandonOpen, takeReady

func dir*(g: ProjectGap): string {.inline.} =
  ## The default project's folder. An empty string means this run has no default project.
  lifecycle.dir(g)
