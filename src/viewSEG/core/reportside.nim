## Which side of the survey's relation records a FILE is checked against by the reports
## that need it (missing traces, trace quality): from the kind of recording the file is
## treated as, the one the user forced in the Files window or else the one told from the
## file (`filelist.recordingOf`).
##
## A stacked section (`isStacked`) with no kind set by the user is on no side, whatever its
## stations: the reports leave it out, and it does not make a folder mixed. A kind the user
## set wins over the headers' stacked code: the file is then judged by that kind.
##
## A shot gather (`rkShotGather`) is checked against the X record of its shot, its
## receivers expected; a receiver gather (`rkReceiverSliced`, such as a node's record
## sliced by shot) against the O record of its receiver, its shots expected; a continuous
## receiver recording (`rkReceiverContinuous`) is neither. A file whose kind is not told
## (no sample interval, or a record with nothing to judge it by) and is not forced takes
## the side its stations show when they show it (`relationside.sideOf`, the rule the
## automatic kind is built on); one receiver and one source cannot be told and is left to
## the user to set. A folder (or list) holding both shot and receiver gathers is not
## calculated (`SideCounts`).

import std/[math, options, os, sequtils, strutils]
import parseSEG
import correlatejobs, jobs, recordingkind, relationside, session, vendormaps

type
  ReportSide* = enum
    rsShot       ## a shot gather: checked against X records, receivers expected
    rsReceiver   ## a receiver gather: checked against O records, shots expected
    rsNotGather  ## continuous receiver recording: not checked
    rsCannotTell ## the kind is not told and the stations do not say
    rsStack      ## a stacked section: not checked

  FileSide* = tuple[side: ReportSide; why: string]
    ## `why` is a sentence for the user for the sides that are not checked

  SideCounts* = object
    ## The files of a scan by side. Files that are neither a gather nor told are not in
    ## `shots` or `receivers`.
    shots*, receivers*, untold*: int

const
  ContinuousWhy* = "a continuous receiver recording is not checked"
  SetKindHint* = "set its kind in the Files window (right-click the file)"
  StackedWhy* = "a stacked section has no source or receiver"

func isStacked*(gathers: openArray[Gather]): bool =
  ## Whether a file with these gathers is a stacked one: its sections are all `gkStack`.
  gathers.len > 0 and gathers[0].kind == gkStack

func reportSide*(kind: Option[RecordingKind]; forced: bool; st: Stations;
    stacked: bool): FileSide =
  ## The side of a file treated as `kind` (`forced`: set by the user), whose traces
  ## have the stations `st`; a stacked file (`stacked`, `isStacked`) with no kind set by
  ## the user is on no side. The one place that turns a file's kind into a side.
  if stacked and not forced: return (rsStack, StackedWhy)
  if kind.isSome:
    case kind.get
    of rkReceiverContinuous: return (rsNotGather, ContinuousWhy)
    of rkReceiverSliced: return (rsReceiver, "")
    of rkShotGather:
      if forced or st.sideOf((known: false, receiver: false, continuous: false)) != sdOpen:
        return (rsShot, "")
      return (rsCannotTell, "one receiver and one source: it may be one slice of a " &
        "receiver or a shot of one receiver; " & SetKindHint)
  case st.sideOf((known: false, receiver: false, continuous: false))
  of sdShot: (rsShot, "")
  of sdReceiver: (rsReceiver, "")
  of sdOpen: (rsCannotTell, "one receiver and one source: it may be one slice of a " &
    "receiver or a shot of one receiver; " & SetKindHint)
  of sdNeither: (rsCannotTell, neitherWhy(st) & "; " & SetKindHint)

func note*(c: var SideCounts; side: ReportSide) =
  ## Counts one file of `side`.
  case side
  of rsShot: inc c.shots
  of rsReceiver: inc c.receivers
  of rsCannotTell: inc c.untold
  of rsNotGather, rsStack: discard

func isMixed*(c: SideCounts): bool =
  ## Whether files of both sides were read: nothing is calculated then.
  c.shots > 0 and c.receivers > 0

func countText(n: int; one, many: string): string =
  $n & (if n == 1: one else: many)

func mixedNote*(c: SideCounts): string =
  ## What the report says instead of its figures for a mix of shot and receiver gathers.
  result = "The files are not all of one kind, so nothing is calculated: " &
    countText(c.shots, " is a shot gather", " are shot gathers") & ", " &
    countText(c.receivers, " is a receiver gather", " are receiver gathers")
  if c.untold > 0:
    result.add " and " & countText(c.untold, " could not be told", " could not be told")
  result.add ". Set the kind of each file in the Files window (right-click the file) " &
    "so that they are all shot gathers or all receiver gathers."

func unanimousSide*(c: SideCounts): ReportSide =
  ## The side every file whose kind is told is on, when they are all on one; `rsCannotTell`
  ## when none is told or both sides are (a mix, not a vote).
  if c.shots > 0 and c.receivers == 0: rsShot
  elif c.receivers > 0 and c.shots == 0: rsReceiver
  else: rsCannotTell

func unreadNote*(rows: openArray[tuple[path, why: string]]): string =
  ## One line when a file or a trace could not be read, or "" when none could not.
  ## A reason that starts with "trace " is one trace; any other reason is one file.
  ## The Trace quality window shows this.
  if rows.len == 0: return ""
  var files, traces = 0
  for row in rows:
    if row.why.startsWith("trace "): inc traces
    else: inc files
  func counted(n: int; one, many: string): string =
    $n & " " & (if n == 1: one else: many)
  let filePart = if files > 0: counted(files, "file", "files") else: ""
  let tracePart = if traces > 0: counted(traces, "trace", "traces") else: ""
  if files > 0 and traces > 0: filePart & " and " & tracePart & " could not be read."
  elif files > 0: filePart & " could not be read."
  else: tracePart & " could not be read."

func stackedNote*(rows: openArray[tuple[path, why: string]]; judged: bool): string =
  ## How many of the files left out in `rows` are stacked and why, or "" for none. When
  ## every one is and the report `judged` no other file, it adds that there is nothing to
  ## judge.
  let n = rows.countIt(it.why == StackedWhy)
  if n == 0: return ""
  result = $n & (if n == 1: " stacked file was" else: " stacked files were") &
    " left out: " & StackedWhy & "."
  if n == rows.len and not judged: result.add " There is nothing to judge."

func notCheckedNote*(rows: openArray[tuple[path, why: string]]; measured: bool): string =
  ## The files the Trace quality window says it left out; "" for none. Stacked files are
  ## counted by `stackedNote` (`measured`: some trace was measured); the others are files
  ## whose kind is not told.
  let others = rows.filterIt(it.why != StackedWhy)
  result = stackedNote(rows, measured)
  if others.len > 0:
    if result.len > 0: result.add " "
    if others.len == 1: result.add "1 file was not measured: " & others[0].why & "."
    else: result.add $others.len & " files were not measured: " & others[0].why &
      " (the first of them)."

func takenNote*(n: int; side: ReportSide; chosen: bool): string =
  ## What the report says of `n` files that cannot be told and were taken for `side`: as the
  ## user chose, or like the others in the folder; "" for none.
  if n == 0 or side notin {rsShot, rsReceiver}: return ""
  let kind = if side == rsShot: "shot" else: "receiver"
  $n & (if n == 1: " file of one receiver and one source is" else:
    " files of one receiver and one source are") & " taken as " & kind & " gathers" &
    (if chosen: ", as chosen." else: ", like the others in the folder.")

proc forcedPath*(path: string): string =
  ## `path` as the kinds set in the Files window are keyed (`state.forcedKinds`): absolute
  ## and normalised.
  try: absolutePath(path).normalizedPath
  except OSError, ValueError: path.normalizedPath

proc autoKindOf*(s: Session; path: string; stop: proc () {.gcsafe.}): Option[RecordingKind] =
  ## The kind of the open file told from itself, as the Files window tells it; none when
  ## the file has no sample interval or no live trace, when the plan cannot be made, or
  ## when it reads as continuous only for want of a boundary between segments to judge
  ## by (one segment for each receiver: one live trace, or the components of one station
  ## at one start). Runs on a job's thread. `stop` is called between steps and raises
  ## `JobCancelledError` to end the work.
  let dtMs = seismicDtMs(s.filePtr)
  if dtMs.isNaN or dtMs <= 0: return
  try:
    {.cast(gcsafe).}:
      let facts = describeRecording(planRecording(s.filePtr, path, dtMs, currentVendors(),
        stop))
      if facts.ready and not (facts.kind == rkReceiverContinuous and facts.boundaries == 0):
        result = some(facts.kind)
  except JobCancelledError, SegCancelledError:
    raise
  except CatchableError:
    discard

proc autoKindOf*(s: Session; path: string; ctx: JobContext): Option[RecordingKind] =
  ## `autoKindOf` for a job's own thread: a cancel of the job raises `JobCancelledError`.
  autoKindOf(s, path, proc () {.gcsafe.} = ctx.checkCancelled())
