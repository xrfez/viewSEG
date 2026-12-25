## Words for the Missing traces window and View > Grids. Drawing lives in
## the frontend; this module holds the sentences.

import std/[sequtils, strutils]
import ../core/[missingjobs, missingreport, reportdocs, reportside]
export reportdocs.ReceiversOption, reportdocs.SourcesOption, reportdocs.UntoldLabel,
  reportdocs.UntoldTip, reportdocs.UntoldNames, reportside.stackedNote

const
  MenuTip* = "Stations the survey's relation records call for that a file does not hold: " &
    "the open file, or the files of a folder you choose."
  NeedFile* = NeedFileWhy
  Ready* = "Ready."
  Scanning* = "Scanning."
  Stopped* = "The scan was stopped."
  ScanFailed* = "The scan failed."
  CappedNote* = "The list stopped at the file limit; later files were not scanned."
  NeedFolder* = "Choose a folder, then press Run."
  NoTemplate* = NoRelationsWhy
  KilledNote* = "Killed traces count as present: the file is checked as it is on disk."
  SignatureNote* = MissingSignatureWhy
  Continuous* = "This file is a continuous receiver recording; it is not checked."
  NoTemplateRecord* = "No record of the file has a record in the relation records."
  FiguresTip* = moFigures.missingTip
  StopButton* = moFileStop.missingLabel
  ExportButton* = rwMissing.optionLabel(roExport)
  RunButton* = rwMissing.optionLabel(roRun)
  FolderButton* = rwMissing.optionLabel(roFolder)
  FileTab* = rwMissing.optionLabel(roTabFile)
  FolderTab* = rwMissing.optionLabel(roTabFolder)
  SubfoldersBox* = rwMissing.optionLabel(roSubfolders)
  SubfoldersTip* = rwMissing.optionTip(roSubfolders)
  MissingFileTabTip* = rwMissing.optionTip(roTabFile)
  MissingFolderTabTip* = rwMissing.optionTip(roTabFolder)
  MissingFolderTip* = rwMissing.optionTip(roFolder)
  MissingRunTip* = rwMissing.optionTip(roRun)
  MissingExportTip* = rwMissing.optionTip(roExport)
  NoFolderChosen* = "No folder chosen."
  WithStats* = rwMissing.optionLabel(roStats)
  StatsTip* = rwMissing.optionTip(roStats)
  SuggestedName* = "missing-traces.csv"
  Written* = "Wrote the CSV."
  ExportFailed* = "The CSV could not be written."
  ExportIsData* = "The CSV was not written: that file is one the scan read, or one that is " &
    "open in viewSEG."
  NoneSkipped* = "No file was skipped."
  NoneUnmatched* = "No record was left unmatched."
  SkippedFiles* = moSkipped.missingLabel
  UnmatchedRecords* = moUnmatched.missingLabel
  NotChecked* = moNotChecked.missingLabel
  NoneNotChecked* = "Every file was checked."
  ColLine* = "Line"
  ColPoint* = "Point"
  ColReceiverLine* = moReceiverLine.missingLabel
  ColReceiverPoint* = moReceiverPoint.missingLabel
  ColSourceLine* = moSourceLine.missingLabel
  ColSourcePoint* = moSourcePoint.missingLabel
  ColMissing* = moMissing.missingLabel
  MissingTip* = moMissing.missingTip
  FilterStations* = rwMissing.optionLabel(roFilter)
  FilterStationsTip* = rwMissing.optionTip(roFilter)

func nothingChecked*(r: MissingJobResult): string =
  ## What the tab says when no record was checked. Files left out on purpose are counted,
  ## with the advice to set a kind only when one that cannot be told is among them. Stacked
  ## files are counted apart, by `stackedNote`, after what is said of the other files; that
  ## note stands alone when the scan had no other file.
  let stacked = stackedNote(r.notChecked)
  let others = r.notChecked.filterIt(it.why != StackedWhy)
  if others.len > 0:
    result = $others.len & (if others.len == 1: " file was" else: " files were") &
      " not checked, so there is nothing to show."
    if others.anyIt(SetKindHint in it.why):
      result.add " A file of one receiver and one source cannot be told: " &
        SetKindHint & ", or say above what such files are."
  elif stacked.len == 0 or r.sides.shots + r.sides.receivers > 0 or r.skipped.len > 0:
    result = NoTemplateRecord
  if stacked.len > 0:
    if result.len > 0: result.add " "
    result.add stacked

func columnNames*(side: StationSide): array[3, string] =
  ## The table's headers: the stations are the receivers missing from shot gathers, or the
  ## shots (source stations) missing from receiver gathers.
  if side == ssReceivers: [ColReceiverLine, ColReceiverPoint, ColMissing]
  else: [ColSourceLine, ColSourcePoint, ColMissing]

func fileNotChecked*(why: string): string =
  ## What the File tab says of a file that is not checked.
  if why == ContinuousWhy: Continuous
  else: "This file is not checked: " & why & "."

func countLabel*(what: string; n: int): string =
  ## A button label with its count.
  what & " (" & $n & ")"
