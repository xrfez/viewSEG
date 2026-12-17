## Holds fold work while a test checks the tracker or requests cancellation.

import std/[monotimes, os]
import viewSEG/core/jobs
import waiting

var foldHold: Gate
var foldReached: Gate

proc foldHoldReached*(): bool =
  ## Whether a worker has waited at a phase in the current hold.
  not foldHold.isOpen and foldReached.isOpen

proc holdFoldHook(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  if phase.len > 0 and not back:
    let deadline = getMonoTime() + Patience + Patience
    while not foldHold.isOpen and getMonoTime() < deadline:
      foldReached.open()
      sleep(1)

template withFoldHeld*(body: untyped) =
  ## Holds the worker at its first phase through `body`. Begin with other jobs settled
  ## because the phase hook is process-wide. Let the fold job finish before using it again.
  foldReached.close()
  foldHold.close()
  setJobHook(holdFoldHook)
  try:
    body
  finally:
    setJobHook(nil)
    foldHold.open()
