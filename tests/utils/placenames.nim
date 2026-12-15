## The start-up module's private hint, and the main window place's fields.
## A separate module so its import is not the frontend's.

import viewSEG/ui/imgui/[mainwindow, startup]

proc hintPrivate*(): bool =
  ## `hint` is not named outside the start-up module.
  not declared(hint)

proc helpersStay*(): bool =
  ## The helpers the frontend calls stay on the start-up module.
  declared(writeFailureLog) and declared(startSession) and declared(wrapStartupDialog)

proc windowPrivate*(): bool =
  not compiles(block:
    var p = MainPlace()
    p.window = nil)

proc movedPrivate*(): bool =
  not compiles(block:
    var p = MainPlace()
    p.moved = true)

proc notePrivate*(): bool =
  not compiles(block:
    var p = MainPlace()
    p.note = "x")

proc severityPrivate*(): bool =
  not compiles(block:
    var p = MainPlace()
    p.severity = p.severity)

proc placeReadable*(): bool =
  compiles(block:
    let p = MainPlace()
    discard p.window
    discard p.moved
    discard p.note.len
    discard p.severity)
