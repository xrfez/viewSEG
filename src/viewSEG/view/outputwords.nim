## Words for the Output window and File > Output.... Drawing lives in the
## frontend; this module holds the sentences.

from ../core/outputdocs import
  ColFile, ColOutcome, ColWritten, ColDropped, ColNotes, CorrelatedNeedRef
export ColFile, ColOutcome, ColWritten, ColDropped, ColNotes, CorrelatedNeedRef

const
  OutputTip* = "Write the seismic files of the folder open in the file list, " &
    "including the folders under it, as SEG-Y or SEG-D."
  OutputNeedSource* = "Open a file or a folder first."
  OutputNeedDiskFile* = "Show a file on disk or open a folder first."
  OutputFileClosed* = "The source file is closed."
  Listing* = "Listing the folder..."
  CannotList* = "The folder could not be listed."
  CappedNote* = "The list stopped at the file limit; later files were not listed."
  NoSeismic* = "No seismic file in this folder."
  Ready* = "Ready."
  Checking* = "Checking the destination."
  Writing* = "Writing."
  Stopped* = "Stopped."
  WriteFailed* = "The write failed."
  ListTitle* = "List files to write"
  CheckTitle* = "Check the destination"
  ExportTitle* = "Export the output log"
  ExportPhase* = "writing the log"
  ExportIsData* = "The log was not written: that file is one the run read or wrote, or one " &
    "that is open in viewSEG."
  ExportExists* = "The log was not written: a file of that name with .txt already exists. " &
    "Choose that name with .txt to replace it."
  ExportFailed* = ExportTitle & " failed"
  GainTip* = "Display-only gain is not written."

func summaryLine*(written, failed, skipped: int; correlatedWith = ""): string =
  ## One sentence for the totals under the results. A correlated run adds
  ## "correlated with <reference name>".
  result = $written & " written, " & $failed & " failed, " & $skipped & " skipped"
  if correlatedWith.len > 0:
    result.add ", correlated with "
    result.add correlatedWith
  result.add "."

func tickedLine*(files: int; size: string; pattern = ""): string =
  ## "3 files ticked, 6.4 MB", under the tree. A chosen pattern adds
  ## "named by <label>".
  let word = if files == 1: "file" else: "files"
  result = $files & " " & word & " ticked, " & size
  if pattern.len > 0:
    result.add ", named by "
    result.add pattern

func folderCount*(name: string; on, total: int): string =
  ## "sub (1 of 1)": how many of a folder's files are ticked.
  name & " (" & $on & " of " & $total & ")"

func resultsText*(lines: openArray[string]; written, failed, skipped: int;
    correlatedWith = ""): string =
  ## The results table, as text, for the clipboard.
  result = ColFile & "\t" & ColOutcome & "\t" & ColWritten & "\t" & ColDropped &
    "\t" & ColNotes & "\n"
  for line in lines:
    result.add line
    result.add '\n'
  result.add summaryLine(written, failed, skipped, correlatedWith)
  result.add '\n'
