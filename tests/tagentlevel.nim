## The agent-level check (`core/agentlevel`). `ckWindows` is offered, at keep.
##
## Every command kind is classed in `NeedOf` (a kind added to `Command` without
## a class does not compile). The door refuses the two sets `FileRefusal` and
## `PreferenceRefusal` from the schema, and offers every other kind. A
## write-class kind in the file set can still be requested by name. A kind
## classed never is refused at every level.
##
## Moved out of the preference set into offered: project folder, project crs,
## vibrator profile, vibrator weights, shot log layout. Moved into the file
## set: new project. Update survey, import of a shot log, and storing, generating,
## a pilot rule, deleting, and renaming a reference are keep and offered
## (what the project stores). With no project the door raises them to write.
## Remove, clear, remap, cell edit, undo and redo of a shot
## log are keep and offered (the project's stored copy is what it keeps).
##
## Seen to fail: with `ckSort` classed `nNever` and named in `FileRefusal`,
## `(k in WasOffered) == (k in Offered)` failed for sort. With the write
## permanent refusal still saying "the asking step is not built", `fileSentence`
## failed for reset settings. With `ckUpdateSurvey` classed `nWrite`,
## `NeedOf[k] != nWrite or k in FileRefusal` failed for update survey. With the
## six reference kinds classed write and named in `FileRefusal`, they were not
## offered and `counts[nKeep] == 30` failed. With `ckExportEdits` still classed
## `nWrite`, "export edits is nWrite" failed.
##
## D508: the export and import trace edit kinds are "Not offered." (`writeRefused`).
## Seen to fail: with the new expectations and the old `writeRefused`, the
## `fileSentence` check failed for export edits ("The user does this in the window").
## Removing the special case alone (`if false:`) fails the same check.
## Classing hand picks as keep failed with "hand pick is nKeep". Leaving them out of
## `FileRefusal` failed the compile-time check that a never is refused.

import std/[json, strutils]
import viewSEG/core/[agentlevel, state]
import viewSEG/remote/schema

const
  WasOffered = {ckOpen, ckBrowse, ckShowFile, ckShowTrace, ckClose, ckCancelJob, ckReorderJob,
    ckRemoveJob,
    ckGather, ckView, ckDisplay, ckHeader, ckSort, ckFilter, ckProcessing, ckReverseAll, ckBack,
    ckEdit, ckOwnFilter, ckTimeShift, ckUndoEdit, ckRedoEdit, ckClearEdits, ckFileMemory,
    ckLookDatabase, ckHover, ckSelect, ckClearSelection, ckLoadSurvey, ckUnloadSurvey, ckMapView,
    ckMapBack,
    ckMapFilters, ckMapOptions, ckFollowLatest, ckNoiseOptions, ckHeadersOptions, ckShotLogOptions,
    ckComponentColours,
    ckMapLayer, ckSelectPoints, ckHoverPoints,
    ckSelectShotRows,
    ckShowPoints, ckJoin,
    ckClearSurvey, ckSelectUnmatched, ckSurveyUnits, ckChooseUnit, ckChooseCrs,
    ckRetry,
    ckStopReading, ckPrepare, ckOpenPair, ckInspect, ckSpectrum, ckSpectrumDisplay,
    ckCloseSpectrum, ckSpectrumPanel, ckAuxWindow, ckSpectrumCursor, ckStepTrace,
    ckDisplayPreset, ckNamePattern, ckOutputText, ckOutputBinary, ckTheme, ckUiSize, ckIdleDraw,
    ckOpenPlot,
    ckPlotDisplay, ckPlotCursor, ckClosePlot, ckOpenProject, ckCloseProject,
    ckBackupDatabase, ckImportDatabase,
    ckProjectFolder, ckProjectCrs, ckVibProfile, ckQcLimits, ckVibWeights, ckShotLayout,
    ckClearShotLog, ckEditShotCell, ckUndoShotEdit,
    ckRedoShotEdit, ckReopen, ckListReferences, ckReloadVendors, ckVendorMap,
    ckPilotPreview, ckSelectReference, ckViewReference, ckCloseRefView, ckSetCompare,
    ckClearCompare, ckSwapCompare, ckCompareDisplay, ckCompareWindow, ckSubfolders, ckCorrelate,
    ckTreatAs, ckFileAuxMark, ckProjectAuxMark, ckStationMove, ckTraceRule, ckSensor,
    ckOwnPosition, ckPickVerdict, ckReceiverGather, ckCmpGather, ckUnderlay, ckWindows,
    ckUpdateSurvey,
    ckImportAgain, ckImportShotLog,
    ckReportOptions, ckStoreReference, ckGenerateReference, ckPilotReference, ckDeleteReference,
    ckRenameReference, ckAddJobCounts, ckClearJobCounts,
    ckJobSwitches, ckRunMissing, ckRunQuality, ckRunVibratorQc}
  WasWrites = {ckExportSettings, ckExportLayout, ckExportLog, ckSaveLayout, ckImportLayout,
    ckResetSettings, ckExportEdits, ckImportEdits, ckForgetFiles, ckCompactDatabase,
    ckNewProject,
    ckAddLeap, ckRemoveLeap,
    ckReloadLeaps, ckResetLeaps, ckCutGather, ckExportShotSps, ckAnswerShotImport,
    ckTraceRulesAction, ckSurveyDraft, ckHandPick}
  WasPreferences = {ckSettings, ckRememberPlace, ckImportSettings, ckLayout, ckLoadLayout,
    ckAgentLevel}

func fileSentence(k: CommandKind): string =
  if k in {ckExportEdits, ckImportEdits}: "\"" & $k & "\": Not offered."
  else: "\"" & $k & "\": The user does this in the window."

func prefSentence(k: CommandKind): string =
  "\"" & $k & "\" changes the user's preferences or the windows' arrangement, " &
    "which an agent may not do"

proc main*() =
  block everyKindClassed:
    doAssert WasOffered * WasWrites == {}
    doAssert WasOffered * WasPreferences == {}
    doAssert WasWrites * WasPreferences == {}
    for k in CommandKind:
      doAssert NeedOf[k] != nNever or k notin Offered, $k
      doAssert ord(k in Offered) + ord(k in WritesAFile) + ord(k in Preferences) == 1, $k
      doAssert needOf(newCommand(k)) == NeedOf[k], $k
      doAssert (k in WasOffered) == (k in Offered), $k
      doAssert (k in WasWrites) == (k in WritesAFile), $k
      doAssert (k in WasPreferences) == (k in Preferences), $k

  block derivedSets:
    doAssert Offered == WasOffered, "offered drifted: extra " & $(Offered - WasOffered) &
      " missing " & $(WasOffered - Offered)
    doAssert WritesAFile == WasWrites, "file refusals drifted: extra " &
      $(WritesAFile - WasWrites) & " missing " & $(WasWrites - WritesAFile)
    doAssert Preferences == WasPreferences, "preference refusals drifted: extra " &
      $(Preferences - WasPreferences) & " missing " & $(WasPreferences - Preferences)
    doAssert WritesAFile == FileRefusal
    doAssert Preferences == PreferenceRefusal

  block admitLetsAChangeThrough:
    doAssert admit(alChange, nChange) == ""
    doAssert admit(alKeep, nChange) == ""
    doAssert admit(alWrite, nChange) == ""
    doAssert admit(alLook, nLook) == ""
    doAssert admit(alKeep, nKeep) == ""
    doAssert admit(alWrite, nWrite) == ""
    doAssert admit(alWrite, nKeep) == "", "the door's level admits every class but never"
    doAssert admit(alChange, nKeep).len > 0
    doAssert admit(alKeep, nWrite).len > 0
    let low = admit(alLook, nChange)
    doAssert "change" in low and "look" in low and "Settings > Agent" in low, low
    let never = admit(alWrite, nNever)
    doAssert never == "The user does this in the window.", never
    doAssert admit(alLook, nNever) == never
    for k in Offered:
      doAssert admit(alWrite, NeedOf[k]) == "", $k
    for k in CommandKind:
      if NeedOf[k] == nNever: doAssert admit(alWrite, NeedOf[k]) == never, $k

  block classesAreTheDesignsTable:
    # a literal copy of the design's table; a kind named twice or missing fails
    const
      Looks = {ckInspect, ckSurveyUnits, ckFileMemory, ckLookDatabase,
        ckListReferences,
        ckOwnPosition, ckHover, ckHoverPoints, ckSpectrumCursor, ckPlotCursor}
      Keeps = {ckMapFilters, ckMapOptions, ckFollowLatest, ckNoiseOptions, ckHeadersOptions,
        ckShotLogOptions,
        ckComponentColours, ckReportOptions, ckNamePattern,
        ckOutputText,
        ckOutputBinary,
        ckProjectAuxMark,
        ckStationMove, ckPickVerdict,
        ckTraceRule, ckSensor, ckOpenProject, ckCloseProject, ckBackupDatabase,
        ckImportDatabase,
        ckProjectFolder, ckProjectCrs,
        ckVibProfile, ckQcLimits, ckVibWeights, ckShotLayout, ckClearShotLog,
        ckEditShotCell, ckUndoShotEdit, ckRedoShotEdit, ckWindows,
        ckUpdateSurvey, ckImportAgain, ckImportShotLog, ckStoreReference, ckGenerateReference,
        ckPilotReference, ckDeleteReference, ckRenameReference,
        ckAddJobCounts, ckClearJobCounts, ckJobSwitches}
      Writes = {ckNewProject, ckExportSettings,
        ckExportLayout, ckExportLog, ckExportShotSps, ckCutGather}
      Nevers = {ckSettings, ckImportSettings, ckResetSettings, ckRememberPlace, ckLayout,
        ckLoadLayout, ckSaveLayout, ckImportLayout, ckExportEdits, ckImportEdits, ckForgetFiles,
        ckCompactDatabase, ckAddLeap,
        ckRemoveLeap, ckReloadLeaps, ckResetLeaps, ckAgentLevel, ckAnswerShotImport,
        ckTraceRulesAction, ckSurveyDraft, ckHandPick}
    var counts: array[Need, int]
    for k in CommandKind:
      let want =
        if k in Looks: nLook
        elif k in Keeps: nKeep
        elif k in Writes: nWrite
        elif k in Nevers: nNever
        else: nChange
      doAssert NeedOf[k] == want, $k & " is " & $NeedOf[k]
      inc counts[NeedOf[k]]
    doAssert Looks * Keeps == {} and Looks * Writes == {} and Keeps * Writes == {}
    doAssert counts[nLook] == 10 and counts[nKeep] == 42 and counts[nWrite] == 6 and
      counts[nNever] == 21 and counts[nChange] == 77, $counts
    doAssert ckUnderlay notin Nevers and NeedOf[ckUnderlay] == nChange, "D246"

  block varyingKinds:
    var c = newCommand(ckReopen)
    doAssert needOf(c) == nChange
    c.openChoice.demuxDir = "/some/folder"
    doAssert needOf(c) == nWrite
    doAssert needOf(newCommand(ckClearSurvey)) == nChange, "the floor; the refusal knows"
    for k in CommandKind:
      if k != ckReopen: doAssert needOf(newCommand(k)) == NeedOf[k], $k

  block admitAtEveryLevel:
    for level in AgentLevel:
      for need in nLook..nWrite:
        doAssert (admit(level, need) == "") == (ord(need) <= ord(level)), $level & $need
      doAssert admit(level, nNever).len > 0

  block messagesUnchanged:
    var k: CommandKind
    for kind in CommandKind:
      let why = kindOf(parseJson("{\"kind\":\"" & $kind & "\"}"), k)
      if kind in WasWrites:
        if NeedOf[kind] == nWrite: doAssert why == "", why
        else: doAssert why == fileSentence(kind), why
      elif kind in WasPreferences:
        doAssert why == prefSentence(kind), why
      else:
        doAssert why == "", $kind & ": " & why
      doAssert "Settings > Agent" notin why, why
      doAssert kind in WasWrites or "The user does this in the window." notin why, why
    doAssert kindOf(parseJson("""{"kind":"SORT"}"""), k) == "" and k == ckSort
    doAssert kindOf(parseJson("""{"kind":"export messages"}"""), k) == ""
    doAssert writeRefused(ckResetSettings) == fileSentence(ckResetSettings)
    for name in ["export edits", "import edits"]:
      let why = kindOf(parseJson("{\"kind\":\"" & name & "\"}"), k)
      doAssert why == "\"" & name & "\": Not offered.", name & " is not refused: " & why
    doAssert "preferences" in kindOf(parseJson("""{"kind":"settings"}"""), k)
    doAssert "no command" in kindOf(parseJson("""{"kind":"rm -rf"}"""), k)
    doAssert kindOf(parseJson("[]"), k).len > 0 and kindOf(parseJson("{}"), k).len > 0

when isMainModule:
  main()
