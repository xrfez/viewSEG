## What an agent may do, and what each command needs.
##
## Four levels, each including the ones below it. A need is what a command asks
## for. `admit` returns "" when the level includes the need, and a sentence
## otherwise. `nNever` is never included.
##
## `NeedOf` names every command kind with its class, so a kind added to `Command`
## does not compile until it is classed. `needOf` is that floor for one command: a
## branch may only raise it, never lower it (a reopen with a demux folder
## writes a file).
##
## The class says what a command needs; what the door offers an agent is a
## separate fact, kept beside it: `FileRefusal` and `PreferenceRefusal` name the
## kinds the door still refuses, with their two sentences, though their class
## is a keep or a write. The door admits at `alWrite`, the highest level, so
## it refuses by those two sets and by a never. The two sets are not the
## classes: they shrink as the levels open the kinds.

import state

type
  AgentLevel* = enum
    ## What an agent may do. Each level includes every need below it.
    alLook   ## a look
    alChange ## also a change of what is shown
    alKeep   ## also a change of what a save keeps
    alWrite  ## also a write of a user-visible file
  Need* = enum
    ## What a command needs before `admit` allows it. `nNever` is never allowed.
    nLook   ## a look
    nChange ## a change of what is shown
    nKeep   ## a change of what a save keeps
    nWrite  ## a write of a user-visible file
    nNever  ## never admitted

const NeedOf*: array[CommandKind, Need] = [
    ckOpen: nChange,
    ckBrowse: nChange,
    ckShowFile: nChange,
    ckShowTrace: nChange,
    ckClose: nChange,
    ckCancelJob: nChange,
    ckReorderJob: nChange,
    ckRemoveJob: nChange,
    ckGather: nChange,
    ckView: nChange,
    ckDisplay: nChange,
    ckHeader: nChange,
    ckSort: nChange,
    ckFilter: nChange,
    ckProcessing: nChange,
    ckReverseAll: nChange,
    ckBack: nChange,
    ckSettings: nNever,
    ckExportSettings: nWrite,
    ckImportSettings: nNever,
    ckResetSettings: nNever,
    ckRememberPlace: nNever,
    ckLayout: nNever,
    ckSaveLayout: nNever,
    ckLoadLayout: nNever,
    ckExportLayout: nWrite,
    ckImportLayout: nNever,
    ckExportLog: nWrite,
    ckEdit: nChange,
    ckOwnFilter: nChange,
    ckTimeShift: nChange,
    ckUndoEdit: nChange,
    ckRedoEdit: nChange,
    ckClearEdits: nChange,
    ckExportEdits: nWrite,
    ckImportEdits: nNever,
    ckFileMemory: nLook,
    ckForgetFiles: nNever,
    ckHover: nLook,
    ckSelect: nChange,
    ckClearSelection: nChange,
    ckLoadSurvey: nChange,
    ckUnloadSurvey: nChange,
    ckMapView: nChange,
    ckMapBack: nChange,
    ckMapLayer: nChange,
    ckSelectPoints: nChange,
    ckHoverPoints: nLook,
    ckShowPoints: nChange,
    ckSelectShotRows: nChange,
    ckJoin: nChange,
    ckSelectUnmatched: nChange,
    ckSurveyUnits: nLook,
    ckChooseUnit: nChange,
    ckChooseCrs: nChange,
    ckRetry: nChange,
    ckStopReading: nChange,
    ckPrepare: nChange,
    ckOpenPair: nChange,
    ckInspect: nLook,
    ckSpectrum: nChange,
    ckSpectrumDisplay: nChange,
    ckCloseSpectrum: nChange,
    ckSpectrumPanel: nChange,
    ckAuxWindow: nChange,
    ckSpectrumCursor: nLook,
    ckStepTrace: nChange,
    ckOpenPlot: nChange,
    ckPlotDisplay: nChange,
    ckPlotCursor: nLook,
    ckClosePlot: nChange,
    ckDisplayPreset: nChange,
    ckNamePattern: nKeep,
    ckOutputText: nKeep,
    ckOutputBinary: nKeep,
    ckTheme: nChange,
    ckNewProject: nWrite,
    ckOpenProject: nKeep,
    ckCloseProject: nKeep,
    ckProjectFolder: nKeep,
    ckProjectCrs: nKeep,
    ckClearSurvey: nChange,
    ckUpdateSurvey: nWrite,
    ckReopen: nChange,
    ckVendorMap: nChange,
    ckReloadVendors: nChange,
    ckListReferences: nLook,
    ckStoreReference: nWrite,
    ckGenerateReference: nWrite,
    ckPilotReference: nWrite,
    ckPilotPreview: nChange,
    ckSelectReference: nChange,
    ckDeleteReference: nWrite,
    ckRenameReference: nWrite,
    ckCopyReference: nWrite,
    ckViewReference: nChange,
    ckCloseRefView: nChange,
    ckSetCompare: nChange,
    ckClearCompare: nChange,
    ckSwapCompare: nChange,
    ckCompareDisplay: nChange,
    ckCompareWindow: nChange,
    ckCorrelate: nChange,
    ckTreatAs: nChange,
    ckFileAuxMark: nChange,
    ckProjectAuxMark: nKeep,
    ckSubfolders: nChange,
    ckVibProfile: nKeep,
    ckVibWeights: nKeep,
    ckStationMove: nKeep,
    ckTraceRule: nKeep,
    ckSensor: nKeep,
    ckOwnPosition: nLook,
    ckReceiverGather: nChange,
    ckImportShotLog: nWrite,
    ckRemoveShotLog: nKeep,
    ckClearShotLog: nKeep,
    ckRemapShotLog: nKeep,
    ckEditShotCell: nKeep,
    ckUndoShotEdit: nKeep,
    ckShotLayout: nKeep,
    ckRedoShotEdit: nKeep,
    ckAddLeap: nNever,
    ckRemoveLeap: nNever,
    ckReloadLeaps: nNever,
    ckResetLeaps: nNever,
    ckCutGather: nWrite,
    ckExportShotSps: nWrite,
    ckUnderlay: nChange,
]
  ## The floor of every command kind. A kind that is not named does not compile.
  ## A housekeeping write (the index cache, a records touch, a project's lock and
  ## owner note, the program's own temp files) is not a class: it rides with the
  ## purpose of the command. A read, however large, is not a write.
  ## `ckClearSurvey` is a write when the project keeps the survey and a change
  ## otherwise: that is not in its fields, so its floor is the change and the
  ## write that deletes the kept survey is admitted again with the need then known.
  ## `ckUnderlay` is a change: the underlay an agent adds lasts the session; the
  ## keep of a session underlay has no form yet.

const
  FileRefusal* = {ckExportSettings, ckResetSettings, ckSaveLayout, ckExportLayout, ckImportLayout,
      ckExportLog, ckExportEdits, ckImportEdits, ckForgetFiles, ckImportShotLog, ckRemoveShotLog,
      ckClearShotLog, ckRemapShotLog, ckEditShotCell, ckUndoShotEdit, ckRedoShotEdit, ckAddLeap,
      ckRemoveLeap, ckReloadLeaps, ckResetLeaps, ckCutGather, ckExportShotSps}
    ## The kinds the door refuses as writing a file or the project's shot log,
    ## whatever their class.
  PreferenceRefusal* = {ckSettings, ckImportSettings, ckRememberPlace, ckLayout, ckLoadLayout,
      ckProjectFolder, ckProjectCrs, ckUpdateSurvey, ckVibProfile, ckVibWeights, ckShotLayout}
    ## The kinds the door refuses as a preference, a project's data setting or a
    ## survey's update, whatever their class.

func levelWord(level: AgentLevel): string =
  case level
  of alLook: "look"
  of alChange: "change"
  of alKeep: "keep"
  of alWrite: "write"

func needWord(need: Need): string =
  case need
  of nLook: "look"
  of nChange: "change"
  of nKeep: "keep"
  of nWrite: "write"
  of nNever: "never"

func admit*(level: AgentLevel; need: Need): string =
  ## "" when `level` includes `need`. Otherwise the sentence an agent is told.
  ## A level includes every need below it. `nNever` is never included.
  if need == nNever:
    "The user does this in the window."
  elif ord(need) <= ord(level):
    ""
  else:
    "It needs " & needWord(need) & "; this run is at " & levelWord(level) &
      ". The user raises it in Settings > Agent."

func needOf*(cmd: Command): Need =
  ## The need of `cmd`. `NeedOf[cmd.kind]` is the floor. A branch may only raise
  ## that floor, never lower it; what is not named keeps the floor. Raised:
  ## `ckReopen` with a demux folder writes a file.
  result = NeedOf[cmd.kind]
  case cmd.kind
  of ckReopen:
    if cmd.openChoice.demuxDir.len > 0: result = max(result, nWrite)
  else: discard

static:
  doAssert ord(nLook) == ord(alLook)
  doAssert ord(nChange) == ord(alChange)
  doAssert ord(nKeep) == ord(alKeep)
  doAssert ord(nWrite) == ord(alWrite)
  doAssert ord(nNever) > ord(alWrite)
  doAssert FileRefusal * PreferenceRefusal == {}
  for k in CommandKind:
    # a never is never offered
    doAssert NeedOf[k] != nNever or k in FileRefusal + PreferenceRefusal, $k
