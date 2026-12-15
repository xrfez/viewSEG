## Keeps the reports for the join dialog and the agent's direct survey import table.

from ../coordreport import FlaggedStationRange
from ../session import SessionId

type
  JoinOutcome* = enum
    joNone = "none"
    joJoined = "joined"           ## its keys hold the survey's values now
    joNothing = "nothing matched" ## no trace matched: nothing changed
    joCancelled = "cancelled"     ## nothing changed
    joFailed = "failed"           ## nothing changed
    joMapOnly = "on the map"
      ## no file was open: the survey is on the map, no trace matched

  JoinReport* = object
    ## How the last join ended, for the dialog.
    serial*: int                                    ## goes up with each join that ends
    session*: SessionId
    name*: string                                   ## the file's name
    outcome*: JoinOutcome
    words*: seq[string]                             ## what it did, or why not, in plain words
    unmatched*: int                                 ## the traces it left unmatched
    heldAtJoin*: int = -1
      ## the holds on the file (readers) its keys were changed with: always
      ## none; -1 when they were not changed
    flaggedStationRanges*: seq[FlaggedStationRange] ## Station rows in `words` grouped by file.

  JoinReports* = object
    ## Owns the latest join report and the latest direct import report.
    latest, imported: ref JoinReport

func initJoinReports*(): JoinReports =
  ## Starts both readers at an empty report.
  let empty = new JoinReport
  JoinReports(latest: empty, imported: empty)

func latest*(reports: JoinReports): lent JoinReport {.inline.} =
  ## The last join to end, including automatic matches.
  reports.latest[]

func imported*(reports: JoinReports): lent JoinReport {.inline.} =
  ## The latest direct import, or an empty report after clearing the survey.
  reports.imported[]

proc publish*(reports: var JoinReports; report: sink JoinReport; replacesImport: bool) =
  ## Publishes the dialog report and advances its serial. A direct import or survey removal
  ## also updates the import report. Both readers can share the same formatted station words.
  let next = new JoinReport
  report.serial = reports.latest.serial + 1
  next[] = report
  reports.latest = next
  if replacesImport:
    reports.imported = next

proc addImportWord*(reports: var JoinReports; sentence: string) =
  ## Completes the direct import's report after the project restores its survey layers.
  reports.imported.words.add sentence
