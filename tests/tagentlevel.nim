## The agent-level check (`core/agentlevel`), with no change to what an agent
## can do.
##
## Every command kind is classed in `NeedOf` (a kind added to `Command` without
## a class does not compile). The door's offered and refused sets are derived
## from that classification, and they equal a copy of the sets the door had.
## The sentences the door gives are the ones it gave before the check.
##
## Seen to fail: with `ckSort` classed `nNever` and named in `FileRefusal`,
## `(k in WasOffered) == (k in Offered)` failed for sort.

import std/[json, strutils]
import viewSEG/core/[agentlevel, state]
import viewSEG/remote/schema

const
  WasOffered = {ckOpen, ckBrowse, ckShowFile, ckShowTrace, ckClose, ckCancelJob, ckReorderJob,
    ckRemoveJob,
    ckGather, ckView, ckDisplay, ckHeader, ckSort, ckFilter, ckProcessing, ckReverseAll, ckBack,
    ckEdit, ckOwnFilter, ckTimeShift, ckUndoEdit, ckRedoEdit, ckClearEdits, ckFileMemory,
    ckHover, ckSelect, ckClearSelection, ckLoadSurvey, ckUnloadSurvey, ckMapView, ckMapBack,
    ckMapLayer, ckSelectPoints, ckHoverPoints, ckSelectShotRows, ckShowPoints, ckJoin,
    ckClearSurvey, ckSelectUnmatched, ckSurveyUnits, ckChooseUnit, ckChooseCrs, ckRetry,
    ckStopReading, ckPrepare, ckOpenPair, ckInspect, ckSpectrum, ckSpectrumDisplay,
    ckCloseSpectrum, ckSpectrumPanel, ckAuxWindow, ckSpectrumCursor, ckStepTrace,
    ckDisplayPreset, ckNamePattern, ckOutputText, ckOutputBinary, ckTheme, ckOpenPlot,
    ckPlotDisplay, ckPlotCursor, ckClosePlot, ckNewProject, ckOpenProject, ckCloseProject,
    ckReopen, ckListReferences, ckReloadVendors, ckVendorMap, ckStoreReference,
    ckGenerateReference, ckPilotReference, ckPilotPreview, ckSelectReference, ckDeleteReference,
    ckRenameReference, ckCopyReference, ckViewReference, ckCloseRefView, ckSetCompare,
    ckClearCompare, ckSwapCompare, ckCompareDisplay, ckCompareWindow, ckSubfolders, ckCorrelate,
    ckTreatAs, ckFileAuxMark, ckProjectAuxMark, ckStationMove, ckTraceRule, ckSensor,
    ckOwnPosition, ckReceiverGather, ckUnderlay}
  WasWrites = {ckExportSettings, ckExportLayout, ckExportLog, ckSaveLayout, ckImportLayout,
    ckResetSettings,
    ckExportEdits, ckImportEdits, ckForgetFiles, ckImportShotLog, ckRemoveShotLog,
    ckClearShotLog, ckRemapShotLog, ckEditShotCell, ckUndoShotEdit, ckRedoShotEdit, ckAddLeap,
    ckRemoveLeap, ckReloadLeaps, ckResetLeaps, ckCutGather, ckExportShotSps}
  WasPreferences = {ckSettings, ckRememberPlace, ckImportSettings, ckLayout, ckLoadLayout,
    ckProjectFolder,
    ckProjectCrs, ckUpdateSurvey, ckVibProfile, ckVibWeights, ckShotLayout}

func fileSentence(k: CommandKind): string =
  "\"" & $k & "\" writes a file, which an agent may not do; the user can, from the windows"

func prefSentence(k: CommandKind): string =
  "\"" & $k & "\" changes the user's preferences or the windows' arrangement, " &
    "which an agent may not do"

proc main*() =
  block everyKindClassed:
    doAssert WasOffered * WasWrites == {}
    doAssert WasOffered * WasPreferences == {}
    doAssert WasWrites * WasPreferences == {}
    for k in CommandKind:
      doAssert NeedOf[k] in {nChange, nNever}, $k
      doAssert (k in Offered) == (NeedOf[k] == nChange), $k
      doAssert (k in WritesAFile or k in Preferences) == (NeedOf[k] == nNever), $k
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
      doAssert admit(alChange, NeedOf[k]) == "", $k
    for k in WritesAFile + Preferences:
      doAssert admit(alWrite, NeedOf[k]) == never, $k

  block messagesUnchanged:
    var k: CommandKind
    for kind in CommandKind:
      let why = kindOf(parseJson("{\"kind\":\"" & $kind & "\"}"), k)
      if kind in WasWrites:
        doAssert why == fileSentence(kind), why
      elif kind in WasPreferences:
        doAssert why == prefSentence(kind), why
      else:
        doAssert why == "", $kind & ": " & why
      doAssert "Settings > Agent" notin why, why
      doAssert "The user does this in the window." notin why, why
    doAssert kindOf(parseJson("""{"kind":"SORT"}"""), k) == "" and k == ckSort
    doAssert "writes a file" in kindOf(parseJson("""{"kind":"export messages"}"""), k)
    doAssert "preferences" in kindOf(parseJson("""{"kind":"settings"}"""), k)
    doAssert "no command" in kindOf(parseJson("""{"kind":"rm -rf"}"""), k)
    doAssert kindOf(parseJson("[]"), k).len > 0 and kindOf(parseJson("{}"), k).len > 0

when isMainModule:
  main()
