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
## The class says what a command needs. The door admits by the live level.
## `FileRefusal` and `PreferenceRefusal` name the kinds it still refuses at
## every level, with their two sentences. The two sets are not the classes:
## they shrink as the levels open the kinds. The level itself is `AgentLevel`
## in `agentlevels`, re-exported here.
##
## At write the door asks before a write outside the project. Below write the
## level sentence refuses it. A never stays refused.

import agentlevels, state
from writeest import writeFolder

export agentlevels

type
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
    ckExportEdits: nNever,
    ckImportEdits: nNever,
    ckFileMemory: nLook,
    ckForgetFiles: nNever,
    ckLookDatabase: nLook,
    ckCompactDatabase: nNever,
    ckHover: nLook,
    ckSelect: nChange,
    ckClearSelection: nChange,
    ckLoadSurvey: nChange,
    ckUnloadSurvey: nChange,
    ckMapView: nChange,
    ckMapBack: nChange,
    ckMapFilters: nKeep,
    ckFollowLatest: nKeep,
    ckMapOptions: nKeep,
    ckNoiseOptions: nKeep,
    ckHeadersOptions: nKeep,
    ckShotLogOptions: nKeep,
    ckComponentColours: nKeep,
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
    ckIdleDraw: nChange,
    ckNewProject: nWrite,
    ckOpenProject: nKeep,
    ckCloseProject: nKeep,
    ckBackupDatabase: nKeep,
    ckImportDatabase: nKeep,
    ckProjectFolder: nKeep,
    ckProjectCrs: nKeep,
    ckClearSurvey: nChange,
    ckUpdateSurvey: nKeep,
    ckImportAgain: nKeep,
    ckReopen: nChange,
    ckVendorMap: nChange,
    ckReloadVendors: nChange,
    ckListReferences: nLook,
    ckStoreReference: nKeep,
    ckGenerateReference: nKeep,
    ckPilotReference: nKeep,
    ckPilotPreview: nChange,
    ckSelectReference: nChange,
    ckDeleteReference: nKeep,
    ckRenameReference: nKeep,
    ckCopyReference: nKeep,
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
    ckReportOptions: nKeep,
    ckVibProfile: nKeep,
    ckQcLimits: nKeep,
    ckVibWeights: nKeep,
    ckStationMove: nKeep,
    ckTraceRule: nKeep,
    ckTraceRulesAction: nNever,
    ckSensor: nKeep,
    ckOwnPosition: nLook,
    ckReceiverGather: nChange,
    ckImportShotLog: nKeep,
    ckAnswerShotImport: nNever,
    ckClearShotLog: nKeep,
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
    ckWindows: nKeep,
    ckAddJobCounts: nKeep,
    ckClearJobCounts: nKeep,
    ckJobSwitches: nKeep,
    ckAgentLevel: nNever,
    ckRunMissing: nChange,
    ckRunQuality: nChange,
    ckRunVibratorQc: nChange,
  ]
  ## The floor of every command kind. A kind that is not named does not compile.
  ## A housekeeping write (the index cache, a records touch, a project's lock and
  ## owner note, the program's own temp files) is not a class: it rides with the
  ## purpose of the command. A read, however large, is not a write.
  ## `ckClearSurvey`'s floor is the change. Whether the project keeps the survey
  ## is not in the command: `clearSurveyRefusal` answers, and the door uses that.
  ## `ckUpdateSurvey`, `ckImportAgain`, `ckImportShotLog` and the stored-reference kinds are
  ## keep: what the project stores. With no project the door raises them to
  ## write (`RaisedWithoutProject`). A copy with no project is asked and then
  ## ignored: it never writes the program's own archive.
## `ckUnderlay` is a change, including `find`: an add at keep is the same class
## (the floor is not raised; a write is the handler's keep gate, not a higher
## Need). Below keep an agent cannot change an underlay the project keeps, and
## its own underlay lasts the session. At keep an agent's fade or hide lasts the
## session; its add, move, remove and Find are kept. `ckAgentLevel` is never:
## only a window sets how far agent control may go.

const
  FileRefusal* = {ckExportSettings, ckResetSettings, ckSaveLayout, ckExportLayout, ckImportLayout,
      ckExportLog, ckExportEdits, ckImportEdits, ckForgetFiles, ckCompactDatabase, ckNewProject,
      ckAddLeap, ckRemoveLeap, ckReloadLeaps, ckResetLeaps, ckCutGather, ckExportShotSps,
      ckAnswerShotImport, ckTraceRulesAction}
    ## The kinds the schema does not offer. A write is asked at write, and the
    ## level sentence refuses it below write. A never stays refused: the answer to
    ## a shot-log import's open question (`ckAnswerShotImport`) is the user's, in the
    ## window; an agent gives its own with its import (`logAnswer`, a keep).
    ## Only the user can edit selected rules or traverse their history (`ckTraceRulesAction`).
    ## What the project stores (the survey, the shot-log copy, the references, and removing,
    ## clearing or editing that copy) is a keep. With no project the door raises the survey,
    ## the shot log and the references to write.
  RaisedWithoutProject* = {ckUpdateSurvey, ckImportAgain, ckImportShotLog, ckStoreReference,
      ckGenerateReference, ckPilotReference, ckDeleteReference, ckRenameReference,
      ckCopyReference}
    ## Keep when a project is open. With no project the door raises these to
    ## write. Store, generate, a reference from a record, delete and rename then write the
    ## program's own archive. A copy is asked and then ignored.
  PreferenceRefusal* = {ckSettings, ckImportSettings, ckRememberPlace, ckLayout, ckLoadLayout,
      ckAgentLevel}
    ## The kinds the door refuses as the user's preferences, the windows'
    ## arrangement or the level, at every level. A project's data folder, its
    ## coordinate system, its vibrator profile and a shot-log layout follow
    ## the level and are not named here.

func classCount*(need: Need): int =
  ## How many command kinds have the class `need`.
  for k in CommandKind:
    if NeedOf[k] == need: inc result

func offeredCount*(need: Need): int =
  ## How many kinds of the class `need` the door offers: those neither refused
  ## set names.
  for k in CommandKind:
    if NeedOf[k] == need and k notin FileRefusal and k notin PreferenceRefusal: inc result

func refusedCount*(): int =
  ## How many kinds the door refuses at every level.
  card(FileRefusal + PreferenceRefusal)

func needWord*(need: Need): string =
  ## The level word of `need`: "look", "change", "keep", "write" or "never".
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
    "It needs " & needWord(need) & "; this run is at " & agentLevelWord(level) &
      ". The user raises it in Settings > Agent."

func writeRefused*(kind: CommandKind): string =
  ## What an agent is told for a write the schema refuses: the permanent refusal.
  ## The trace edit lists are not offered at all (D508), so they are not told the
  ## user does them in the window.
  if kind in {ckExportEdits, ckImportEdits}:
    "\"" & $kind & "\": Not offered."
  else:
    "\"" & $kind & "\": " & admit(alWrite, nNever)

func doorWords*(kind: CommandKind; level: AgentLevel; need: Need): string =
  ## What the door tells an agent for `kind` at `level`. "" when `level`
  ## includes `need`. A write at write is asked by the door, not refused here.
  if need == nWrite:
    if level >= alWrite: return ""
    return "\"" & $kind & "\" needs write; this run is at " &
      agentLevelWord(level) & ". The user raises it in Settings > Agent."
  let why = admit(level, need)
  if why.len == 0: return ""
  if need == nNever: return "\"" & $kind & "\": " & why
  "\"" & $kind & "\" needs " & needWord(need) & "; this run is at " &
    agentLevelWord(level) & ". The user raises it in Settings > Agent."

func placeOf(cmd: Command): tuple[folder: string; files: int] =
  ## The folder and file count a command names. "" and 0 when it does not.
  case cmd.kind
  of ckCutGather:
    (writeFolder(cmd.cutDest), if cmd.cutDest.len == 0: 0 else: 1)
  of ckExportShotSps:
    (writeFolder(cmd.spsDest), if cmd.spsDest.len == 0: 0 else: 1)
  of ckExportSettings, ckExportLayout, ckExportLog:
    (writeFolder(cmd.docPath), if cmd.docPath.len == 0: 0 else: 1)
  of ckNewProject:
    (writeFolder(cmd.projectPath), if cmd.projectPath.len == 0: 0 else: 1)
  of ckReopen:
    if cmd.openChoice.demuxDir.len > 0: (cmd.openChoice.demuxDir, 1) else: ("", 0)
  else:
    ("", 0)

func grantFolder*(cmd: Command): string =
  ## The folder a run grant is for. "" when the command names none.
  placeOf(cmd).folder

func needOf*(cmd: Command): Need =
  ## The need of `cmd`. `NeedOf[cmd.kind]` is the floor. A branch may only raise
  ## that floor, never lower it; what is not named keeps the floor. Raised:
  ## `ckReopen` with a demux folder writes a file.
  result = NeedOf[cmd.kind]
  case cmd.kind
  of ckReopen:
    if cmd.openChoice.demuxDir.len > 0: result = max(result, nWrite)
  else: discard

const DestKinds = {
  ckExportSettings, ckExportLayout, ckExportLog, ckNewProject,
  ckCutGather, ckExportShotSps, ckReopen, ckStoreReference, ckGenerateReference,
  ckPilotReference, ckDeleteReference, ckRenameReference, ckCopyReference,
  ckImportShotLog, ckUpdateSurvey, ckImportAgain}
  ## Every asked write: the `nWrite` floor, a demux reopen, and the kinds the
  ## door raises to write when no project is open.

static:
  for k in CommandKind:
    if NeedOf[k] == nWrite or k == ckReopen or k in RaisedWithoutProject:
      doAssert k in DestKinds, $k
  doAssert ord(nLook) == ord(alLook)
  doAssert ord(nChange) == ord(alChange)
  doAssert ord(nKeep) == ord(alKeep)
  doAssert ord(nWrite) == ord(alWrite)
  doAssert ord(nNever) > ord(alWrite)
  doAssert FileRefusal * PreferenceRefusal == {}
  for k in CommandKind:
    # a never is never offered; a write is asked, not listed as offered
    doAssert NeedOf[k] != nNever or k in FileRefusal + PreferenceRefusal, $k
    doAssert NeedOf[k] != nWrite or k in FileRefusal, $k
