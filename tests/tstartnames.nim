## An importer of the window frontend names the start-up types it named before
## the start-up code left that file, and not the module or the helpers that
## stayed private. The main window's place is read through accessors; its
## fields are not written from outside.
##
## Seen to fail: with `export startup except ...` again, `declared(startup)` was
## true and `startup.writeFailureLog` compiled ("the start-up module is named").
## With `hint` exported again, an importer of the start-up module named it
## ("hint is named"). With `MainPlace.window` public again, `p.window = nil`
## compiled ("window can be written"); likewise `moved`, `note` and `severity`.
##
## Needs a display: it imports the window code (it does not open a window).

import utils/[appnames, placenames]

proc main*() =
  doAssert startupModuleHidden(), "the start-up module is named"
  doAssert startupHelpersHidden(), "a private start-up helper is named"
  doAssert startupNamesKept(), "a start-up name an importer had is gone"
  doAssert hintPrivate(), "hint is named"
  doAssert helpersStay(), "a start-up helper the frontend calls is gone"
  doAssert windowPrivate(), "window can be written"
  doAssert movedPrivate(), "moved can be written"
  doAssert notePrivate(), "note can be written"
  doAssert severityPrivate(), "severity can be written"
  doAssert placeReadable(), "a place field cannot be read"

when isMainModule:
  main()
