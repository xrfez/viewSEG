## Words for the Shot log window. Drawing lives in the frontend.

import std/[strutils, times]
import parseSEG
import ../core/[optiondocs, shotfollow, shotfollowtarget, shotlog]

const
  WindowTip* = "A shot log: one row per shot, with a time in UTC and the problems the reader found."
  ImportTip* = "A shot log (a CSV or text table of shots). With a writable project open it is " &
    "kept with the project. A project whose database cannot be opened keeps the file " &
    "for this run only."
  ClearShotLogHelp* = "Remove the imported shot log: the Shot log window empties, the map loses " &
    "its shots, and a project keeps no copy of it. The log file on disk is not touched"
    ## the Clear shot log tip for a writable project's table
  ClearShotLogHelpSession* = "Clear this run's table: the Shot log window empties, the map " &
    "loses its shots, and the project's stored shot log is not changed. The log file on " &
    "disk is not touched"
    ## the Clear shot log tip when the table is for this run only
  ClearShotLogQuestionStored* = "Remove the shot log? The Shot log window empties and the " &
    "map loses the shots, and an open project's shot table keeps none. The log files on " &
    "disk are not touched."
    ## what the Clear shot log dialog asks of a writable project's table
  ClearShotLogQuestionSession* = "Remove the shot log? This clears this run's table: the " &
    "Shot log window empties and the map loses the shots. The project's stored shot log " &
    "is not changed. The log files on disk are not touched."
    ## what the Clear shot log dialog asks of a table for this run only
  NoShotLogHelp* = "No shot log is loaded or kept"
  SessionOnly* = "session only"
  NoLog* = "No shot log is loaded."
  ShotTableName* = "Shot table"                 ## the grid's name for the project's shot table
  SessionTableNote* = "for this run only, not kept"
    ## the top line's note on a table an import filled where no database keeps it
  Reading* = "Reading..."
  ColumnsButton* = "Columns..."
  ApplyButton* = columnsWords(coApply).label    ## Accepts the complete column map.
  CancelButton* = columnsWords(coCancel).label  ## Discards the staged import.
  GuessButton* = columnsWords(coGuess).label    ## Rebuilds the draft from the file.
  TimeSourceTip* = TimeSourceText               ## How GPSTB takes precedence over Time (UTC).
  PatternTip* = columnsWords(coPattern).explain ## How to write a Time (UTC) pattern.
  PresetsHint* = columnsWords(coPresets).label  ## Prompt for the time pattern list.
  PresetsTip* = columnsWords(coPresets).explain ## How a preset fills the editable pattern.
  TimePresets* = [(label: "Unix microseconds", pattern: "epoch microseconds"),
    (label: "Unix seconds", pattern: "epoch seconds"),
    (label: "2024-03-01 00:00:00.000000", pattern: "yyyy-mo-dd hh:mi:ss.ffffff"),
    (label: "2024-03-01T00:00:00Z", pattern: "yyyy-mo-ddThh:mi:ssZ"),
    (label: "2024 061 00:00:00 (day of year)", pattern: "yyyy ddd hh:mi:ss")]
    ## the Time pattern box's pick-list: the epoch forms, then calendar forms of the kind
    ## `detectTimePattern` proposes
  NameTip* = columnsWords(coName).explain ## Naming rules for user-defined columns.
  PointerRow = "Trace under the pointer: row "
  SignatureRow = "Selected signature: row "
  FileRow = "Selected file: row "
  ByTime = ", by time"
  ByTimeAndNumbers = ", by time and numbers"
  WithinSecond = ", within the second"
  ByNumbers = ", by numbers only"
  RowsAtTime = " rows at this time"
  NoRowAtTime = "No row at this time"
  HiddenByFilter = ", hidden by the filter"
  SortingNote* = "Sorting..."
  TimeHeader* = "Time (UTC)"
  StatusHeader* = " "
  EmptyProblems* = "No problems."
  CappedNote* = "The list shows the first problems only."
  DuplicateTail* = " is chosen more than once"
  SpsNoFile* = "not chosen"
  SpsNeedFile* = "Choose the file to write first."
  SpsBadLine* = "The default line is not a number."
  SpsChecking* = "Checking the destination..."
  SpsExistsTip* = "That file exists: the export never replaces a file. Choose a new name."
  SpsRunningNote* = "Writing the SPS file: the Jobs window shows the job."

func clearShotLogQuestion*(session: bool): string =
  ## What the Clear shot log dialog asks. A table for this run only (`session`) says it
  ## clears this run's table and that the project's stored shot log is not changed; a
  ## writable project says what it says today.
  if session: ClearShotLogQuestionSession else: ClearShotLogQuestionStored

func clearShotLogHelp*(session: bool): string =
  ## The Clear shot log item's tip. A table for this run only (`session`) says it clears
  ## this run's table and that the project's stored shot log is not changed; a writable
  ## project says what `ClearShotLogHelp` says.
  if session: ClearShotLogHelpSession else: ClearShotLogHelp

func spsRevisionWords*(rev: SpsRevision): string =
  case rev
  of sps10: "1.0"
  of sps21: "2.1"
  of spsAuto: "automatic"

proc utcMicrosText*(us: int64): string =
  ## UTC microseconds since 1970 as a date and time, to the microsecond.
  var sec = us div 1_000_000
  var frac = us mod 1_000_000
  if frac < 0:
    frac += 1_000_000
    dec sec
  fromUnix(sec).utc.format("yyyy-MM-dd HH:mm:ss") & "." & align($frac, 6, '0')

func followStatus*(a: ShotFollowAnswer; hidden: bool): string =
  ## The follow line, or "" when there is nothing to follow. `hidden` adds
  ## that the one row is left out by the filter.
  if a.source == sfNone: return ""
  if a.match.count > 1: return $a.match.count & RowsAtTime
  if a.match.row < 0: return NoRowAtTime
  let who = case a.source
    of sfPointer: PointerRow
    of sfSignature: SignatureRow
    of sfFile: FileRow
    of sfNone: ""
  let how = case a.match.rule
    of mrTime: ByTime
    of mrTimeAndNumbers: ByTimeAndNumbers
    of mrSecond: WithinSecond
    of mrNumbers: ByNumbers
    of mrNone: ""
  result = who & $(a.match.row + 1) & how
  if hidden: result.add HiddenByFilter

func shotLogSummary*(file: string; rows, columns, problems: int; where: string): string =
  ## The window's top line.
  file & " · " & $rows & " rows · " & $columns & " columns · " & $problems &
    " problems · " & where

func duplicateRoles*(roles: openArray[ColumnRole]): seq[ColumnRole] =
  ## Unique roles chosen more than once, in the order they repeat.
  var seen = newSeq[bool](ColumnRole.high.ord + 1)
  var flagged = newSeq[bool](ColumnRole.high.ord + 1)
  for r in roles:
    if not roleUnique(r): continue
    let i = r.ord
    if seen[i] and not flagged[i]:
      flagged[i] = true
      result.add r
    seen[i] = true

func duplicateSentence*(role: ColumnRole): string =
  label(role) & DuplicateTail

func delimChar*(d: Delimiter): char =
  case d
  of dlComma: ','
  of dlTab: '\t'
  of dlSemicolon: ';'
  of dlSpaces: ' '

func quoteCell*(s: string; d: char): string =
  ## `s` quoted when it holds the delimiter, a quote or a new line.
  if d in s or '"' in s or '\n' in s or '\r' in s:
    result = "\""
    for c in s:
      if c == '"': result.add '"'
      result.add c
    result.add '"'
  else:
    result = s

func joinRow*(cells: openArray[string]; d: char): string =
  ## One delimited row, cells quoted where they need it.
  result = ""
  for i, c in cells:
    if i > 0: result.add d
    result.add quoteCell(c, d)

func splitSentinels*(text: string): seq[string] =
  ## Non-empty lines of the sentinel box.
  for line in text.splitLines:
    let s = line.strip
    if s.len > 0: result.add s

func sentinelsText*(items: openArray[string]): string =
  items.join("\n")
