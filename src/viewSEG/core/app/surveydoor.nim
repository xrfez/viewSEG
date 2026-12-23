## Holds survey paths until the Import survey window takes them.

from ../command import CommandOrigin, coWindow

type SurveyDoor* = object
  ## Survey files offered to the window in the order they were named.
  offered: seq[string]

proc offer*(door: var SurveyDoor; path: string) =
  ## Queues a canonical path once per handover.
  if path notin door.offered:
    door.offered.add path

proc take*(door: var SurveyDoor): seq[string] =
  ## Returns the queued paths and empties the holder.
  result = move(door.offered)

proc forget*(door: var SurveyDoor) {.inline.} =
  ## Drops the queued paths when clearing the survey or changing projects.
  door.offered.setLen 0

func waiting*(door: SurveyDoor): lent seq[string] {.inline.} =
  ## Borrows the paths queued for the window.
  door.offered

func opensWindow*(by: CommandOrigin): bool {.inline.} =
  ## Whether a show request came from the window.
  by == coWindow
