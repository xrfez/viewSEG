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
## `estimateWrite` is the size a write would take, from what the command and
## any figure already held already say. A command alone does not hold a file's
## size: that figure is unknown. A size read from a file is `sizedWrite` in
## `writeestimate` (a copy through `fs`, a stored reference as samples times 4,
## a slice through `estimateBytes`). At write the door asks before a write.
## Below write the level sentence refuses it. A never stays refused.

import std/os
import agentlevels, state, writeest

export agentlevels
export Figure, WriteEstimate, WriteFacts, figureWords, estimateWords, sizeWords,
  overFree, overSpaceSentence, referenceBytes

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
    ckUpdateSurvey: nKeep,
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
    ckVibProfile: nKeep,
    ckVibWeights: nKeep,
    ckStationMove: nKeep,
    ckTraceRule: nKeep,
    ckSensor: nKeep,
    ckOwnPosition: nLook,
    ckReceiverGather: nChange,
    ckImportShotLog: nKeep,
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
    ckWindows: nKeep,
    ckAgentLevel: nNever,
]
  ## The floor of every command kind. A kind that is not named does not compile.
  ## A housekeeping write (the index cache, a records touch, a project's lock and
  ## owner note, the program's own temp files) is not a class: it rides with the
  ## purpose of the command. A read, however large, is not a write.
  ## `ckClearSurvey` is a keep when the project keeps the survey and a change
  ## otherwise: that is not in its fields, so its floor is the change and the
  ## keep that deletes the kept survey is admitted again with the need then known.
  ## `ckUpdateSurvey`, `ckImportShotLog` and the stored-reference kinds are
  ## keep: what the project stores. With no project the door raises them to
  ## write (`RaisedWithoutProject`). A copy with no project is asked and then
  ## ignored: it never writes the program's own archive.
## `ckUnderlay` is a change: the underlay an agent adds lasts the session; the
## keep of a session underlay has no form yet. `ckAgentLevel` is never: only a
## window sets how far agent control may go.

const
  FileRefusal* = {ckExportSettings, ckResetSettings, ckSaveLayout, ckExportLayout, ckImportLayout,
      ckExportLog, ckExportEdits, ckImportEdits, ckForgetFiles, ckNewProject,
      ckAddLeap, ckRemoveLeap, ckReloadLeaps, ckResetLeaps, ckCutGather, ckExportShotSps}
    ## The kinds the schema does not offer. A write is asked at write, and the
    ## level sentence refuses it below write. A never stays refused. What the
    ## project stores (the survey, the shot-log copy, the references, and
    ## removing, clearing, remapping or editing that copy) is a keep and is
    ## not named here. With no project the door raises the survey, the shot
    ## log and the references to write.
  RaisedWithoutProject* = {ckUpdateSurvey, ckImportShotLog, ckStoreReference,
      ckGenerateReference, ckPilotReference, ckDeleteReference, ckRenameReference,
      ckCopyReference}
    ## Keep when a project is open. With no project the door raises these to
    ## write. Store, generate, a pilot rule, delete and rename then write the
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
  ## What an agent is told for a write the schema still refuses: a never.
  "\"" & $kind & "\" " & AskingNotBuilt & "; the user can, from the windows"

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
  of ckExportEdits:
    (writeFolder(cmd.listPath), if cmd.listPath.len == 0: 0 else: 1)
  of ckNewProject:
    (writeFolder(cmd.projectPath), if cmd.projectPath.len == 0: 0 else: 1)
  of ckReopen:
    if cmd.openChoice.demuxDir.len > 0: (cmd.openChoice.demuxDir, 1) else: ("", 0)
  else:
    ("", 0)

func grantFolder*(cmd: Command): string =
  ## The folder a run grant is for. "" when the command names none: no grant.
  placeOf(cmd).folder

func writeDest*(cmd: Command): string =
  ## Every path `cmd` will write, as one string: the file, or the folder and
  ## the name pattern. "" when an asked command writes no file. A reference's
  ## archive folder is not in the command: `archive` is that folder for this
  ## run (a project change drops what was waiting). A generated id is not known
  ## yet, so that pattern is `<id>.sgy`. This is not whether two open asks are
  ## the same (that is the command). A refusal is remembered on this string.
  case cmd.kind
  of ckExportSettings, ckExportLayout, ckExportLog:
    cmd.docPath
  of ckExportEdits:
    cmd.listPath
  of ckNewProject:
    if cmd.projectPath.len == 0: ""
    else: cmd.projectPath & "\nproject.nif\nlayout.nif\nowner.nif\n.lock\n" &
      "survey/\nfiles/\ncache/\nvendormaps/"
  of ckCutGather:
    cmd.cutDest
  of ckExportShotSps:
    cmd.spsDest
  of ckReopen:
    if cmd.openChoice.demuxDir.len == 0: ""
    else: cmd.openChoice.demuxDir & "\n" & extractFilename(cmd.reopenPath)
  of ckStoreReference, ckGenerateReference:
    "archive\n<id>.sgy\nindex.nif"
  of ckPilotReference:
    "archive\nindex.nif"
  of ckDeleteReference, ckRenameReference:
    "archive\n" & cmd.refId & ".sgy\nindex.nif"
  of ckCopyReference:
    "project-archive\n<id>.sgy\nindex.nif"
  of ckImportShotLog, ckUpdateSurvey:
    ""
  else:
    ""

func namedFile*(cmd: Command): string =
  ## The source file an asked write names, parked with its size and time.
  ## "" when it names none. A copy names a reference id, not a path.
  case cmd.kind
  of ckImportShotLog: cmd.logPath
  of ckReopen: cmd.reopenPath
  else: ""

func estimateWrite*(cmd: Command; facts = WriteFacts()): WriteEstimate =
  ## The size `cmd` would write, from the command and from `facts` when a job
  ## already holds the figure. Unknown when neither holds a size. Does not
  ## read a file and does not ask the drive.
  let place = placeOf(cmd)
  result.folder = if facts.folder.len > 0: facts.folder else: place.folder
  result.files = if facts.files.isSome: facts.files.get else: place.files
  if facts.copyBytes.isSome:
    result.bytes = facts.copyBytes.get
    result.figure = if result.bytes < 0: fgUnknown else: fgExact
  elif facts.samples.isSome:
    result.bytes = referenceBytes(facts.samples.get)
    result.figure = if result.bytes < 0: fgUnknown else: fgExact
  elif facts.sliceBytes.isSome:
    result.bytes = facts.sliceBytes.get
    result.figure = if result.bytes < 0: fgUnknown
                    elif facts.sliceUpper: fgUpper
                    else: fgExact
  else:
    result.bytes = -1
    result.figure = fgUnknown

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
  ckExportSettings, ckExportLayout, ckExportLog, ckExportEdits, ckNewProject,
  ckCutGather, ckExportShotSps, ckReopen, ckStoreReference, ckGenerateReference,
  ckPilotReference, ckDeleteReference, ckRenameReference, ckCopyReference,
  ckImportShotLog, ckUpdateSurvey}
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
