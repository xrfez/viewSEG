## Words for the Missing traces window and the Reports menu. Drawing lives in
## the frontend; this module holds the sentences.

import std/strutils
import ../core/[missingjobs, missingreport, reportdocs, reportside, settings]
export reportdocs.ReceiversOption, reportdocs.SourcesOption, reportdocs.UntoldLabel,
  reportdocs.UntoldTip, reportdocs.UntoldNames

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
  NothingMissing* = "Every station the template calls for is in the data."
  FiguresTip* = "In the template, found and missing: each station (line and point) counts " &
    "once, over all the records. In the line counted per record, a station counts once for " &
    "each record that calls for it, so found and missing can add up to more than the " &
    "template: a station found in one record and missing from another is in both."
  StopButton* = "Stop"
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
  NoRows* = "Nothing to show."
  NoneSkipped* = "No file was skipped."
  NoneUnmatched* = "No record was left unmatched."
  SkippedFiles* = "Skipped"
  UnmatchedRecords* = "Unmatched"
  NotChecked* = "Not checked"
  NoneNotChecked* = "Every file was checked."
  ColLine* = "Line"
  ColPoint* = "Point"
  ColReceiverLine* = "Receiver line"
  ColReceiverPoint* = "Receiver point"
  ColSourceLine* = "Source line"
  ColSourcePoint* = "Source point"
  ColMissing* = "Missing"
  MissingTip* = "The records (of the files) whose relation record calls for this station and " &
    "that do not have it."
  FilterStations* = rwMissing.optionLabel(roFilter)
  FilterStationsTip* = rwMissing.optionTip(roFilter)

func nothingChecked*(rows: openArray[tuple[path, why: string]]): string =
  ## What the tab says when no file was checked and some were left out on purpose. The
  ## advice to set a kind comes only when a file that cannot be told is among them.
  let files = rows.len
  result = $files & (if files == 1: " file was" else: " files were") &
    " not checked, so there is nothing to show."
  for r in rows:
    if r.why.contains(SetKindHint):
      return result & " A file of one receiver and one source cannot be told: " &
        SetKindHint & ", or say above what such files are."

func columnNames*(side: StationSide): array[3, string] =
  ## The table's headers: the stations are the receivers missing from shot gathers, or the
  ## shots (source stations) missing from receiver gathers.
  if side == ssReceivers: [ColReceiverLine, ColReceiverPoint, ColMissing]
  else: [ColSourceLine, ColSourcePoint, ColMissing]

func fileNotChecked*(why: string): string =
  ## What the File tab says of a file that is not checked.
  if why == ContinuousWhy: Continuous else: "This file is not checked: " & why & "."

func stationNoun*(side: StationSide): string =
  ## "Receiver" for a shot gather's stations, "Source" for a receiver gather's.
  if side == ssReceivers: "Receiver" else: "Source"

func templateName*(s: MissingStats): string =
  ## The relation records the side is checked against.
  if s.side == ssReceivers: "X records"
  elif s.derived: "O records derived from the X records"
  else: "O records"

func statisticLines*(s: MissingStats; folder: bool): seq[string] =
  ## One line for each figure, worded for what is counted; the counts per
  ## record only when there is more than one record.
  let noun = s.side.stationNoun
  let where = if folder: "the files" else: "the file"
  result.add noun & " stations expected by the " & s.templateName & "."
  result.add noun & " stations in the template: " & $s.inTemplate
  result.add noun & " stations found in " & where & ": " & $s.found
  result.add noun & " stations missing: " & $s.missing
  result.add "Percent of the template missing: " & percentText(s.percentMissing) & "%"
  if s.records > 1:
    let each = if s.side == ssSources: "receiver" else: "record"
    result.add "Counted per " & each & ", each station once for each " & each &
      " that calls for it: " &
      $s.expectedInRecords & " expected, " & $s.presentInRecords & " present, " &
      $s.missingInRecords & " missing, " & percentText(s.percentMissingInRecords) & "% missing"

func countsLine*(s: MissingStats; folder: bool): string =
  ## What was read: files (for a folder) and records; for a receiver side, the
  ## receivers checked (a receiver cut into slices is one check).
  let noun = if s.side == ssSources: "receiver" else: "record"
  let records = $s.records & " " & noun & (if s.records == 1: "" else: "s")
  if folder: $s.files & (if s.files == 1: " file, " else: " files, ") & records
  else: records

func countLabel*(what: string; n: int): string =
  ## A button label with its count.
  what & " (" & $n & ")"
