## What an importer of the window frontend can name of the start-up module.
## A separate module so its scope is that import alone.

import viewSEG/ui/imgui/app

proc startupModuleHidden*(): bool =
  ## The module name is not passed on (`startup.writeFailureLog` must not compile).
  not declared(startup) and not compiles(startup.writeFailureLog("d", "t")) and
    not compiles(startup.toStderr("t")) and
    not compiles(startup.wrapStartupDialog("t", nil)) and
    not compiles(startup.hint(ssVideo))

proc startupHelpersHidden*(): bool =
  ## The four helpers that were private on the frontend stay unnamed.
  not declared(writeFailureLog) and not declared(toStderr) and
    not declared(wrapStartupDialog) and not declared(hint)

proc startupNamesKept*(): bool =
  ## The names an importer of the frontend already had.
  declared(failureLogName) and declared(StartupStep) and declared(ssVideo) and
    declared(ssWindow) and declared(ssGlContext) and declared(ssGlFunctions) and
    declared(ssImguiSdl) and declared(ssImguiGl) and declared(ssProject) and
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
