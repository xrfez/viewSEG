## What the state holds of each picture under the map: the entry the project keeps (or would
## keep), what the session changed of it, and what the open job found. Plain data; the
## state's commands change it (`ckUnderlay`).

import jobs, underlayjobs, underlayplace, underlays
export underlayjobs.UnderlayInfo, underlayplace.Placement, underlayplace.PlacementKind

type
  UnderlayStatus* = enum
    usOpening = "opening" ## the open job is reading the file
    usShown = "shown"     ## opened and placed: it can be drawn
    usMissing = "missing" ## the file is not found
    usRefused = "refused" ## the file cannot be used, or placed in the map's system
    usChanged = "changed" ## the file changed since it was added
    usStalled = "stalled" ## the drive does not answer

  UnderlayRow* = object
    ## One picture under the map. `entry` is what is on show; `kept` is what a project
    ## keeps of it, which differs while an agent's fade or hide for the session stands.
    id*: int ## the state's number for it, never reused in a run
    entry*: UnderlayEntry
    kept*: UnderlayEntry
    sessionOnly*: bool ## an agent added it below keep, or with no writable project: not kept
    status*: UnderlayStatus
    sentence*: string ## why it is not shown, or what to tell; "" when there is nothing
    info*: UnderlayInfo ## what the open job learnt (when `status` is not opening or missing)
    placement*: Placement
    job*: JobId = NoJob ## the open job; `NoJob` for none

func changedSinceAdded*(name: string): string =
  ## The sentence when the file is not the one added to the project.
  name & " has changed since it was added to the project: shown as it is now."

func isDrawn*(r: UnderlayRow): bool =
  ## Whether the picture can be drawn now: opened, placed, and not hidden.
  r.status in {usShown, usChanged} and r.entry.shown and
    r.placement.kind in {pkDirect, pkMesh}

func find*(rows: openArray[UnderlayRow]; key: string): int =
  ## The index of the row `key` names (a path as the entries name it), or -1.
  result = -1
  for i, r in rows:
    if r.entry.namesPicture(key):
      return i
