## What an importer of the window frontend can name of the start-up module and
## of the test input.
## A separate module so its scope is that import alone.

import viewSEG/ui/imgui/app
from viewSEG/core/geometry import vec2

proc startupModuleHidden*(): bool =
  ## The module name is not passed on (`startup.writeFailureLog` must not compile).
  not declared(startup) and not compiles(startup.writeFailureLog("d", "t")) and
    not compiles(startup.startSession) and
    not compiles(startup.wrapStartupDialog("t", nil)) and
    not compiles(startup.hint(ssVideo, "", ""))

proc startupHelpersHidden*(): bool =
  ## The start-up module's helpers the frontend calls stay unnamed.
  not declared(writeFailureLog) and not declared(startSession) and
    not declared(wrapStartupDialog) and not declared(hint)

proc startupNamesKept*(): bool =
  ## The names an importer of the frontend already had.
  declared(failureLogName) and declared(StartupStep) and declared(ssVideo) and
    declared(ssWindow) and declared(ssGlContext) and declared(ssGlFunctions) and
    declared(ssImguiSdl) and declared(ssImguiGl) and declared(ssProject) and
    declared(ssDrawing) and
    declared(StartupFailure) and declared(FailureHook) and declared(failureText) and
    declared(InstanceLockName) and declared(AlreadyRunningText) and
    declared(InstanceClaim) and declared(icStarted) and declared(icAlreadyRunning) and
    declared(claimInstance) and declared(releaseInstance) and declared(sayAlreadyRunning) and
    compiles(block:
      var f = StartupFailure()
      discard f.step
      discard f.reason
      discard f.text
      discard f.logFile)

proc layoutModuleHidden*(): bool =
  ## The layout module and its part stay unnamed through the frontend.
  not declared(layoutflow) and not declared(LayoutFlow) and
    not declared(drawDockSpace) and not declared(drawSaveLayout) and
    not declared(askSave)

proc simModuleHidden*(): bool =
  ## The test-input module and what it keeps from the frontend's importers stay
  ## unnamed: its part object, its queue routine and the module itself.
  not declared(siminput) and not declared(SimInput) and not declared(deliverInput) and
    not compiles(siminput.deliverInput)

proc simNamesKept*(): bool =
  ## The keys and modifiers a test presses, and the six procs that queue test
  ## input on a frame, as an importer of the frontend named them.
  declared(SimKey) and declared(skEquals) and declared(skF2) and declared(SimMod) and
    declared(smCtrl) and declared(smShift) and declared(smAlt) and
    compiles(block:
      let f = FrameInfo()
      f.moveMouse(vec2(1, 2))
      f.pressMouse(vec2(1, 2), true)
      f.pressMouse(vec2(1, 2), false, 3)
      f.scrollWheel(vec2(1, 2), 1)
      f.scrollWheel(vec2(1, 2), 1, -1)
      f.pressKey(skEnter, true)
      f.pressKey(skZ, true, {smCtrl, smShift})
      f.typeText("t")
      f.dropPaths(["p"])
      f.dropPaths(@["p"], vec2(1, 2)))

proc trayPartsHidden*(): bool =
  ## The tray, notices and drop-zone modules and their parts stay unnamed through
  ## the frontend, as do their routines.
  not declared(trayflow) and not declared(TrayFlow) and not declared(initTrayFlow) and
    not declared(followTray) and not declared(hideInTray) and
    not declared(notices) and not declared(Notices) and not declared(drawNotices) and
    not declared(dropzone) and not declared(DropZone) and not declared(beginDrop) and
    not declared(drawDropHint) and not declared(openOnMap)

proc uistatePartsHidden*(): bool =
  ## The `Ui` module, the event module, the frame module and what they hold stay
  ## unnamed through the frontend: the state object, its titles and IDs, the
  ## event routines, and the frame's draw routine and stop flag.
  not declared(uistate) and not declared(uievents) and not declared(uicontent) and
    not declared(drawUi) and not declared(stopAsked) and not declared(Ui) and
    not declared(onActions) and not declared(onShellEvent) and not declared(requestQuit) and
    not declared(toggleAgent) and not declared(echoNewLog) and not declared(followTitle) and
    not declared(openReopen) and not declared(askOpenFile) and not declared(glslVersion) and
    not declared(plotId) and not declared(mapId) and not declared(headersTitle) and
    not declared(newProjectTitle)

proc dialogHookKept*(): bool =
  ## `DialogHook` is still named through the frontend, as `RunOptions.dialogs` has it.
  declared(DialogHook) and compiles(block:
    let o = RunOptions(dialogs: proc (kind: DialogKind; location: string): seq[string] = @[])
    discard o)

proc trayFrameProcsKept*(): bool =
  ## The frame procs a GUI test reads the tray with, and drops files with.
  compiles(block:
    let f = FrameInfo()
    discard f.inTray
    discard f.trayHides
    discard f.trayProblem
    discard f.mainWindowHidden
    f.dropPaths(["p"]))
