## An importer of the window frontend names the start-up types it named before
## the start-up code left that file, and not the module or the helpers that
## stayed private. The main window's place is read through accessors; its
## fields are not written from outside. Likewise the test input: the keys and
## the six procs that queue it are named as before, its module and part object
## are not, and the part's fields are private. Likewise the docking layout:
## its module and part are not named through the frontend, and the part's
## fields are private. Likewise the tray, the notices and the drop zone.
##
## Seen to fail: with `export startup except ...` again, `declared(startup)` was
## true and `startup.writeFailureLog` compiled ("the start-up module is named").
## With `hint` exported again, an importer of the start-up module named it
## ("hint is named"). With `MainPlace.window` public again, `p.window = nil`
## compiled ("window can be written"); likewise `moved`, `note` and `severity`.
## With `export siminput` in place of the frontend's `export SimKey, SimMod`,
## `declared(siminput)` was true ("the test-input module or its part is named");
## with that export line gone, `declared(SimKey)` was false ("a test-input name
## an importer had is gone"); with `SimInput.typed` public, `SimInput().typed`
## compiled ("a test-input field is named outside its module"). With
## `export layoutflow` in place of a bare import, `declared(layoutflow)` was
## true ("the layout module or its part is named"); with `checkPlaces`
## exported, `LayoutFlow().checkPlaces` compiled ("a layout field is named
## outside its module"). With `export trayflow` (or `notices`, or `dropzone`) in
## the frontend, `declared(trayflow)` was true ("a tray, notices or drop-zone name
## is passed on"); with `TrayFlow.hidden` public, `TrayFlow().hidden` compiled ("a
## tray field is named outside its module"); likewise `Notices.shown` and
## `DropZone.paths`.
##
## Likewise `Ui`: its module, the event module and their names are not named through the
## frontend, and `DialogHook` still is. With `export uistate` (or `uievents`) in the frontend,
## `declared(uistate)` was true ("the Ui or event module is named"); with `DialogHook` gone from
## the frontend's export line, `declared(DialogHook)` was false ("DialogHook is gone").
##
## Needs a display: it imports the window code (it does not open a window).

import utils/[appnames, layoutnames, placenames, simnames, traynames]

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
  doAssert simModuleHidden(), "the test-input module or its part is named"
  doAssert simNamesKept(), "a test-input name an importer had is gone"
  doAssert simFieldsPrivate(), "a test-input field is named outside its module"
  doAssert layoutModuleHidden(), "the layout module or its part is named"
  doAssert layoutFieldsPrivate(), "a layout field is named outside its module"
  doAssert trayPartsHidden(), "a tray, notices or drop-zone name is passed on"
  doAssert trayFrameProcsKept(), "a tray or drop proc a test used is gone"
  doAssert uistatePartsHidden(), "the Ui, event or frame module is named"
  doAssert dialogHookKept(), "DialogHook is gone"
  doAssert trayFieldsPrivate(), "a tray field is named outside its module"
  doAssert noticeFieldsPrivate(), "a notices field is named outside its module"
  doAssert dropFieldsPrivate(), "a drop-zone field is named outside its module"

when isMainModule:
  main()
