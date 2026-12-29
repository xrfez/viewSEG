## Writes one loaded seismic file as SEG-Y or SEG-D, trace by trace, with the
## edits set on it. A background job (`outputWork`): the source is never
## modified. Samples are one trace at a time. With no sort key, only a bounded
## block of indices is held; a SEG-D sort holds one record; only a SEG-Y sort
## holds an index of the whole file. A later window calls `outputWork` once
## per file. A folder of files calls `writeOutput` from its own job, so
## both stay one writer.
##
## An existing destination is refused, never overwritten, and the destination
## name is never created here. A signature file written as SEG-D with no
## option that changes traces has its bytes in hand before the part file:
## those bytes are exact, and they refuse the write when they exceed the
## folder's free space. No part file is created. A rewrite has no size
## computed before it starts, so that figure is unknown and is not refused
## for space. The writer is
## otherwise given a part file in that folder (`<name>.part-<random>`,
## created exclusively so it is ours). When
## the writer finishes, `fs.moveNoReplace` moves the part onto the
## destination, and fails without touching it when that name exists by then.
## A cancel or a failure drops the writer and removes only the part file
## (and the writer's own temporary file); the destination name is not touched.
## The samples are read with a log of their own, so a trace that cannot be
## read is a failed row, never the library's exception. A file cut short
## while it is open, or a mapped file whose read fails, stops the write in
## the shared cut words (`cutWhy`); a read the drive fails on a file read
## unmapped (for example one on a network share, or on Windows one on a disk that can be
## unplugged or does not say) stops it in the shared drive words
## (`driveWords`); a trace that fails for another reason stops it with that
## reason. The part file is removed in each case. Every other failure (a
## destination that is refused, a write or a move that fails) keeps its own
## words, with the system's reason.
## A failed header read for a Start time sort also removes the part file
## and reports the read's reason.
##
## With no option on, samples are the source's decoded samples and headers
## use the writer's template (`like:`), with the SEG-Y text header supplied
## by the generated default or the project's template. The binary measurement system
## labels the coordinates without conversion unless a binary set supplies the value.
## When a survey join or
## a station move changed those keys, every path writes the session's positions
## (`writeSessionPositions`, on unless the caller keeps the file's own).
## The note is written after the writer closes, and counts only traces that
## were written: all of them when every position was stored, the ones the
## format has a place for when some were not, and none when nothing was
## stored. SEG-D's template writer keeps each record whole and in input
## order, so a sort that would cross records, or a killed trace left out, is
## written from the trace keys instead, and the result says so. With the
## tick on, that path reads the original positions from the held input's
## headers. Text templates use those same positions. Display-only gain is
## never applied.
##
## An open vibrator signature file written as SEG-D, with no option that
## changes samples or which traces are written, is written by the library's
## SEG-D writer instead: the file is read again through `fs` and the shot
## block and channel types are the library's. Positions a survey join filled
## into the keys are not in those bytes, and the result says so. Any such
## option keeps the keys writer. The note says the signature file's own
## header block is not carried, and the position tick is the same as for any
## other file.
##
## `correlation` set: each written trace is correlated with that loaded
## reference (a block of traces of one record at a time, on a pool of worker
## threads that is joined when the write ends) into the listen time, and the
## writer is opened with that sample count. SEG-Y samples are IEEE float32, whatever the source format. A
## marked auxiliary trace is shifted by its own mark first (the file's marks, or the
## project's in `projectMarks`). Time shift,
## polarity, an own filter and the plot's filters are applied after that, on
## the listen-length trace, in the order a plain write applies them. The
## reference and its spectrum are prepared once. None leaves every sample as
## it is written today. A reference the correlation job would refuse is
## refused before any byte is written, in that job's words. The result's
## lines then include that job's notes for this file. A SEG-D record with an
## auxiliary trace at another interval is written from the keys, that trace
## as zeros at the output's interval, and the result says so. A trace that
## cannot be read (a file cut short while it is open, a drive that fails)
## fails the write in that job's words, and the part file is removed.

import std/[algorithm, math, options, os, sequtils, sets, strutils, tables, times]
import parseSEG
import parseSEG/model/traceindex
import processSEG
from ./join import JoinUnits
import ./outputunit
from ./partfile import claimPart, dropOurs
from ./recordtime import moveStart
from ./unknownstart import readHeaderKeys, prepareKeys
import correlatejobs, cutfile, edits, filekinds, filesystem, geophonefix, jobs, outputnames,
    outputnamevalues,
    outputrevision,
  outputbinary, outputtext, panels, plancache, processing, reader, recordsource, references,
  session, signatures, sorting, tracerules, vendorlines, vendormaps, writeest

export outputrevision

var correlateInBlocks* = true
  ## Test only, not a user setting: false makes a correlated write correlate one
  ## trace per call, as it did before the pooled call; the bytes written are the
  ## same either way, so that path is the reference the tests compare against.
  ## It is read once per write, on the job thread, when the write starts.

var planCacheBytes* = 64 shl 20
  ## Test only: the bytes of correlation plans a pilot write keeps, one per record, so
  ## that traces of several records written in turn do not rebuild a plan each.
  ## Read once per write, on the job thread, when the write starts.

const
  TraceBlock = 64 ## traces read, then written, between two cancel checks
  HeaderNotCarried* =
    "The signature file's own header block is not carried when traces are changed."
  SurveyJoinedNotWritten* =
    "Survey positions joined to this file are not written: the file's own header block is kept."
    ## A survey join filled positions into the keys; the file's own header block is what is written.
  PositionsNotWritten* =
    "The session's positions were not written: the file's own headers were kept."
  RefDelayScalar* =
    "The reference traces' time zero could not be written: the time scalar of their " &
    "headers cannot hold it, so they keep the delay they had."
  RefDelaySharedSet* =
    "The reference traces' time zero could not be written: a SEG-D channel set has one " &
    "start time, and these traces share a set with other auxiliary traces or with " &
    "another delay, so they keep the delay they had."
  RefDelayUnread* =
    "The reference traces' delay is not where the standard puts it in this file, so it " &
    "was left as it is."
  RefDelayKeptHeaders* =
    "The reference traces' time zero could not be written: a SEG-D channel set has one " &
    "start time and the file's own headers are kept, so they keep the delay they had."
  RevisionZeroKeysLoss* =
    "SEG-Y Rev 0 written from the trace keys: the start time is rounded to whole " &
    "milliseconds, a fractional source point is rounded, and the midpoint, inline and " &
    "crossline are not written."
    ## From the library's `writeTrace(keys, ...)`: what Rev 0 has no field for.
  RevisionOneKeysLoss* =
    "SEG-Y Rev 1 written from the trace keys: there is no Trace Header Extension 1, so " &
    "the unscaled coordinates, offset, record and ensemble numbers and the time's " &
    "nanoseconds (Rev 2 only) are not written."
  RevisionStationLoss =
    "SEG-Y Rev 0 and Rev 1 leave out the station extension for line and point names " &
    "and point indices."
  OwnPositionsWritten* =
    "The file's own positions were written from its header keys."
    ## The keys path, with the tick on: geometry came from the file's own headers.

func textUsed*(name: string): string = "Text header: template '" & name & "'."

func textNotUsedLine(name, why, written: string): string =
  "Text header: template '" & name & "' was not used for this file: " &
    (if why.endsWith('.'): why else: why & ".") & " " & written

func textNotUsed*(name, why: string): string {.inline.} =
  ## The result line for a file whose template `name` was not used, with `why`.
  textNotUsedLine(name, why, "The viewSEG default text header was written.")

func sliceTextNotUsed*(name, why: string): string {.inline.} =
  ## The result line when a slice does not use template `name`, with `why`.
  ## The file keeps the header a slice writes without the template.
  textNotUsedLine(name, why, "The header it would have had was written.")

func binaryUsed*(name: string; count: int): string =
  "Binary header: set '" & name & "' (" & $count & (if count == 1: " field)." else: " fields).")

func binaryNotUsed*(name, why: string): string =
  ## The header a file keeps when its set cannot be written.
  "Binary header: set '" & name & "' was not used for this file: " &
    (if why.endsWith('.'): why else: why & ".") & " The header it would have had was written."

func charsetName(encoding: TextEncoding): string =
  if encoding == teAscii: "ASCII" else: "EBCDIC"

func lowerFirst(s: string): string =
  if s.len > 0: s[0].toLowerAscii & s.substr(1) else: s

func textKeptSet(name: string; encoding: TextEncoding): string =
  "Text header: template '" & name & "' is written in this file's own character set (" &
    charsetName(encoding) & ")."

proc nowUs(): int64 =
  let t = getTime()
  t.toUnix * 1_000_000 + int64(t.nanosecond div 1000)

type
  OutputFormat* = enum
    ## The standard of the file to write.
    ofSegy = "SEG-Y"
    ofSegd = "SEG-D"

  OutputCorrelation* = object
    ## A loaded reference, the sweep `correlateWork` takes, and the project's
    ## marked auxiliary positions. None on `OutputOptions` leaves every sample as
    ## it is written today.
    reference*: seq[float32]
    referenceDtMs*: float64
    referenceName*: string ## Name of the loaded sweep for the text header.
    projectMarks*: seq[AuxMarkEntry]
      ## The project's auxiliary positions marked for correlation. The file's own
      ## marks are in the edits the write is given, and win over these.
    pilot*: Option[PilotRule] ## Takes each record's reference from the trace the rule names.
                                ## If set, this rule takes precedence over `reference`.
                                ## A record without the named trace fails the write.

  OutputOptions* = object
    ## What to apply while writing one file. Display-only gain is never applied.
    format*: OutputFormat
    revision*: OutputRevision
      ## `orSame`: a file of the standard written keeps its own revision, any
      ## other is written as SEG-Y 2.1 or SEG-D 3.0. Explicit: that revision,
      ## where the way the file is written can honour it (see `refusedRevision`).
    applyReversals*: bool ## reversed traces written reversed
    applyShifts*: bool
      ## Shifted traces are written shifted, same length, zeros where no sample exists.
    dropKilled*: bool
      ## Killed traces left out. A killed trace that is kept is written like
      ## any other, with the chosen options applied: a kill only drops.
    rules*: TraceRules
      ## The project's trace rules, copied when the job is made. The write folds them
      ## into the file's edits (`foldedEdits`), so a reversal, a kill or a filter a rule
      ## holds is written exactly as the plot shows it, and the summary names them.
    applyOwnFilters*: bool
    applyProcessing*: bool
    processing*: Processing ## the plot's filters, when `applyProcessing`
    sortKeys*: seq[SortKey] ## empty: the file's order
    writeSessionPositions*: bool = true
      ## A survey join or a station move is written into the headers, on every
      ## path. Off: the file's own positions are written, and the result says so.
    units*: JoinUnits ## Survey and seismic units chosen at import.
    headerText*: Option[OutputText]
      ## For SEG-Y output. Set to render the project's chosen template for the file.
      ## None uses the default header with the source, applied trace edits,
      ## correlation reference, version and provenance for any survey positions stored.
    headerBinary*: Option[OutputBinary]
      ## The set's fields override the SEG-Y binary header, including the
      ## automatic measurement system. SEG-D is unaffected.
    correlation*: Option[OutputCorrelation]
      ## None: the samples written today. Set: correlate each trace with this
      ## reference, into the listen time. Correlated samples are IEEE float32
      ## in the source's amplitude units (an arrival shaped like the sweep
      ## with amplitude a correlates to a peak of a). Positions are written
      ## by the same rule as any other Output, not as the correlation job's
      ## in-memory file.

  OutputResult* = object
    ## What the write did. `ok` false: `reason` is a sentence for the user.
    ok*: bool
    written*: int
    dropped*: int
    lines*: seq[string] ## writer's diagnostics; correlation notes when correlating
    path*: string
    reason*: string
    removed*: bool      ## a partial file of ours was removed

  OutputSinkObj* {.acyclic.} = object of RootObj
    ## Filled when the job ends, including when it fails or is cancelled.
    ## Read it after the job is no longer running. A submitter that hands it to a
    ## job keeps it alive until that job's work is back (`holdRef`).
    result*: OutputResult
  OutputSink* = ref OutputSinkObj

const SegdLike = {fkSegd, fkDat, fkVib} ## written to SEG-D with their own revision

func revisionChoices*(format: OutputFormat; sources: set[FileKind]): seq[OutputRevision] =
  ## The revisions the window offers for `format`, written from files of the
  ## `sources` standards (empty: not known): "same as the source" first, then
  ## those every such source can be written as. A SEG-D file (a signature file
  ## too) keeps its own revision, so a SEG-D output is explicit only when no
  ## source is one.
  result = @[orSame]
  case format
  of ofSegy: result.add SegyRevisions
  of ofSegd:
    if sources * SegdLike == {}: result.add SegdRevisions

func refusedRevision*(format: OutputFormat; revision: OutputRevision;
    source: FileKind): string =
  ## "" when the write can honour `revision`; otherwise the sentence that says
  ## why not. `source` is the standard of the file written.
  if revision == orSame: ""
  elif format == ofSegy and not revision.isSegy:
    "SEG-D " & revision.revisionLabel & " does not apply to a SEG-Y output."
  elif format == ofSegd and not revision.isSegd:
    "SEG-Y " & revision.revisionLabel & " does not apply to a SEG-D output."
  elif format == ofSegd and source in SegdLike:
    "A SEG-D file is written with its own revision; " & revision.revisionLabel &
      " cannot be chosen for it."
  else: ""

proc outputSpec*(source, dest: string): JobSpec =
  ## The job that writes `source` to `dest`: background, reading `source`,
  ## needing `dest` to itself. The file must stay open until the job ends
  ## (`reads` keeps a close from taking it).
  JobSpec(title: "Write " & extractFilename(dest), lane: jlBackground, reads: @[source],
    exclusive: @[dest], userWrite: true)

const StepsBackRefusal* =
  "The folder cannot be checked: the path steps back through a folder that does not exist yet."

proc trimSeps(path: string): string =
  ## `path` without trailing separators, a root (`/`, `C:\`) kept.
  result = path
  while result.len > 1 and result[^1] in {DirSep, AltSep} and
      not (result.len == 3 and result[1] == ':'):
    result.setLen result.len - 1

proc resolveByExisting*(path: string): tuple[path: string; stepsBack: bool] =
  ## Absolute path with its links resolved: the whole path when it exists,
  ## otherwise its longest existing prefix, with the missing parts joined to
  ## it. `..` is not folded as text (`parentDir`, `/` and `absolutePath` all
  ## fold it, so the path is cut by hand): the prefix goes to the seam's
  ## `expandFilename`, so the system resolves it after any link. `stepsBack`
  ## is true when a missing part is `.` or `..`: such a path cannot be placed
  ## without guessing, and the caller refuses it. On Windows `expandFilename`
  ## gives a short name such as `RUNNER~1` its long form. Reads the file
  ## system: not for the UI thread.
  var cur =
    try:
      trimSeps(if path.isAbsolute: path else: getCurrentDir() & DirSep & path)
    except OSError, ValueError: trimSeps(path)
  var missing: seq[string] = @[]
  var base = cur
  while cur.len > 0:
    try:
      base = fs.expandFilename(cur).normalizedPath
      break
    except OSError, ValueError:
      var cut = cur.high
      while cut >= 0 and cur[cut] notin {DirSep, AltSep}: dec cut
      if cut < 0:
        base = cur.normalizedPath
        break
      let name = cur.substr(cut + 1)
      if name == "..": result.stepsBack = true
      if name.len > 0 and name != ".": missing.add name
      let up = trimSeps(cur.substr(0, cut))
      if up == cur: # a root that cannot be resolved
        base = cur.normalizedPath
        break
      cur = up
  result.path = base
  for i in countdown(missing.high, 0):
    result.path = result.path / missing[i]
  if result.stepsBack: result.path = result.path.normalizedPath

proc canon(path: string): string =
  ## Absolute path, with the links of the longest existing part resolved and
  ## the missing parts joined to it (see `resolveByExisting`).
  resolveByExisting(path).path

proc samePath(a, b: string): bool =
  when defined(windows): cmpIgnoreCase(a, b) == 0
  else: a == b

proc insideFolder(path, folder: string): bool =
  if folder.len == 0: return false
  if samePath(path, folder): return true
  let prefix = if folder.endsWith(DirSep): folder else: folder & DirSep
  when defined(windows): path.toLowerAscii.startsWith(prefix.toLowerAscii)
  else: path.startsWith(prefix)

proc canonPath*(path: string): string =
  ## Absolute path, with the parent folder's links resolved, as
  ## `refuseDestination` uses. A missing file's parent is resolved, so a
  ## path under a linked folder is still seen as inside it. Reads the file
  ## system: not for the UI thread.
  canon(path)

proc pathsEqual*(a, b: string): bool =
  ## Whether `a` and `b` are the same path. On Windows the comparison
  ## ignores case.
  samePath(a, b)

proc pathInside*(path, folder: string): bool =
  ## Whether `path` is `folder` or lies inside it. On Windows the comparison
  ## ignores case.
  insideFolder(path, folder)

proc refuseDestination*(dest: string; openPaths: openArray[string]): string =
  ## "" when `dest` may be written. A path equal to an open source file, or
  ## inside the folder of one, is refused: a sentence says which.
  if dest.len == 0: return "No destination was given."
  let (to, stepsBack) = resolveByExisting(dest)
  if stepsBack: return StepsBackRefusal
  for raw in openPaths:
    if raw.len == 0: continue
    let open = canon(raw)
    if samePath(to, open):
      return "The destination is an open file (" & extractFilename(open) & ")."
    if insideFolder(to, open.parentDir):
      return "The destination is inside the folder of an open file (" &
        extractFilename(open) & ")."
    # an open file given as a link also protects the link's own folder
    var cut = raw.high
    while cut > 0 and raw[cut] notin {DirSep, AltSep}: dec cut
    if cut > 0 and insideFolder(to, resolveByExisting(raw.substr(0, cut)).path):
      return "The destination is inside the folder of an open file (" &
        extractFilename(open) & ")."

func positionsWritten*(n: int): string =
  ## The note when every joined or moved position of a written trace was stored.
  "Survey and moved positions were written into the headers (" & $n & " traces changed)."

func positionsWherePlace*(n: int): string =
  ## The note when some of those positions were stored and some were not.
  "Survey and moved positions were written where the format has a place for them (" &
    $n & " traces changed)."

func sessionPositions(file: SeismicFile): tuple[any: bool; changed: int] =
  ## Whether the session's keys hold positions that did not come from the
  ## file's own headers, and how many traces a join or a move changed.
  if not file.hasKeys: return
  var changed = 0
  for groups in file.index.joinedTraces:
    if groups.card > 0: inc changed
  (file.index.joined or changed > 0, changed)

type
  WrittenPositions = object
    n: int
    sourceXy, receiverXy, sourceZ, receiverZ, derived: int
    sourceStation, receiverStation: int
  GapCounts = object
    n: array[8, int]
    unnamed: bool

const GapKind = [
  "source X/Y", "receiver X/Y", "source elevation", "receiver elevation",
  "midpoint", "offset", "source station", "receiver station"]

func writtenPositions(file: SeismicFile; edits: FileEdits; dropKilled: bool): WrittenPositions =
  ## Position groups on traces that are written, not on a killed trace left out.
  if not file.hasKeys: return
  let marks = file.index.joinedTraces
  for t in 0 ..< file.len:
    if dropKilled and edits.has(teKilled, t): continue
    if t >= marks.len: continue
    let g = marks[t]
    var any = false
    if jgSourceXy in g:
      inc result.sourceXy
      any = true
    if jgReceiverXy in g:
      inc result.receiverXy
      any = true
    if jgSourceZ in g:
      inc result.sourceZ
      any = true
    if jgReceiverZ in g:
      inc result.receiverZ
      any = true
    if jgDerived in g:
      inc result.derived
      any = true
    if jgSourceStation in g:
      inc result.sourceStation
      any = true
    if jgReceiverStation in g:
      inc result.receiverStation
      any = true
    if any: inc result.n

func messageOf(line: string): string =
  let at = line.find("]:")
  if at >= 0: line[at + 2 .. ^1].strip()
  else:
    let colon = line.find(": ")
    if colon >= 0: line[colon + 2 .. ^1] else: line

func intAfter(line: string; at: int): int =
  var i = at
  while i < line.len and line[i] == ' ': inc i
  var n = 0
  var any = false
  while i < line.len and line[i] in {'0'..'9'}:
    any = true
    n = n * 10 + (ord(line[i]) - ord('0'))
    inc i
  if any and n > 0: n else: 1

func gapsNoted(line, msg: string): int =
  const inMark = "; not written in "
  let inAt = line.find(inMark)
  if inAt >= 0: return intAfter(line, inAt + inMark.len)
  if line.find("not written:") >= 0:
    const comma = ", in "
    let at = line.find(comma)
    if at >= 0: return intAfter(line, at + comma.len)
  if line.find("do not fit") >= 0: return intAfter(msg, 0)
  1

func addGap(g: var GapCounts; line: string) =
  if line.find("; not written") < 0 and line.find("not written:") < 0 and
      line.find("do not fit") < 0:
    return
  let msg = messageOf(line)
  let n = gapsNoted(line, msg)
  let colon = msg.find(": ")
  if colon > 0 and not msg.startsWith("not written"):
    let kind = msg[0 ..< colon].strip()
    for i, name in GapKind:
      if kind == name:
        g.n[i] += n
        return
  g.unnamed = true

func positionSentence(w: WrittenPositions; gaps: GapCounts): string =
  ## What to say after close. "" when no written trace carried a position.
  if w.n == 0: return ""
  var groups = 0
  var full = 0
  template cover(need: int; ok: bool) =
    if need > 0:
      inc groups
      if ok: inc full
  cover(w.sourceXy, gaps.n[0] >= w.sourceXy)
  cover(w.receiverXy, gaps.n[1] >= w.receiverXy)
  cover(w.sourceZ, gaps.n[2] >= w.sourceZ)
  cover(w.receiverZ, gaps.n[3] >= w.receiverZ)
  cover(w.derived, gaps.n[4] >= w.derived and gaps.n[5] >= w.derived)
  cover(w.sourceStation, gaps.n[6] >= w.sourceStation)
  cover(w.receiverStation, gaps.n[7] >= w.receiverStation)
  if groups == 0: return ""
  if full == groups: return PositionsUnstored
  var anyGap = gaps.unnamed
  if not anyGap:
    for c in gaps.n:
      if c > 0: anyGap = true
  if anyGap: return positionsWherePlace(w.n)
  positionsWritten(w.n)

func withOwnGeometry(session, own: TraceKeys): TraceKeys =
  ## `session` with the position fields of the file's own header keys.
  result = session
  result.srcX = own.srcX
  result.srcY = own.srcY
  result.srcZ = own.srcZ
  result.rcvX = own.rcvX
  result.rcvY = own.rcvY
  result.rcvZ = own.rcvZ
  result.offset = own.offset
  result.cmpX = own.cmpX
  result.cmpY = own.cmpY
  result.srcLine = own.srcLine
  result.srcPoint = own.srcPoint
  result.srcIndex = own.srcIndex
  result.rcvLine = own.rcvLine
  result.rcvPoint = own.rcvPoint
  result.rcvIndex = own.rcvIndex
  result.component = own.component

proc kindOf(format: OutputFormat): SeismicKind =
  if format == ofSegy: skSegy else: skSegd

proc recordKey(file: SeismicFile; trace: int): int64 =
  ## The field-record number, from the keys (0 when it is not set).
  let r = file.traceKeys(trace).record
  if r.isNaN: 0 else: int64(round(r))

proc boundary(file: SeismicFile; trace: int; byEntry, segdOut: bool): int64 =
  ## The record a cancel check stops at. A SEG-D source uses the entry's
  ## record (no keys). A SEG-Y file written as SEG-D uses the field record.
  ## A SEG-Y file written as itself is one record, so the block check is enough.
  if byEntry: int64(file.traceEntry(trace).record)
  elif segdOut: recordKey(file, trace)
  else: 0

func processingSentence*(p: Processing): string =
  ## What writing with the Seismic window's filters does, in plain words: the
  ## filters in force, or that none is on; and, while the plot restores a geophone's low
  ## frequencies, that they are not restored in what is written.
  if p.filtering:
    let band = if p.band == pbBandPass: "band-pass " else: ""
    result = "The written traces will be filtered: " & band & p.describe & "."
  else:
    result = "The Seismic window has no filter on."
  if p.geophone.on: result.add " " & LowEndNotHere

func changesTraces(opts: OutputOptions): bool =
  ## Whether an option that changes samples or which traces are written is on.
  ## The flag counts, not whether a trace is actually different.
  opts.correlation.isSome or opts.sortKeys.len > 0 or opts.dropKilled or
    opts.applyReversals or opts.applyShifts or opts.applyOwnFilters or
    opts.applyProcessing

proc writePart(path: string; bytes: openArray[byte]) =
  ## Writes `bytes` into the empty part file `path`, through `fs`.
  var f: File
  if not fs.open(f, path, fmWrite):
    raise newException(IOError, extractFilename(path) & " cannot be written.")
  try:
    if bytes.len > 0 and fs.writeBuffer(f, path, addr bytes[0], bytes.len) != bytes.len:
      raise newException(IOError, extractFilename(path) & " was not written whole.")
  finally:
    close(f)

proc abort(sink: ptr OutputSinkObj; dest, part: string; claimed: bool; why: string; cancel: bool) =
  ## Ends the job. When `claimed`, removes only `part` (ours); `dest` is never
  ## touched.
  var removed = false
  if claimed: removed = dropOurs(part)
  var reason = why
  if removed: reason.add " The partial file was removed."
  elif claimed: reason.add " The partial file could not be removed."
  if sink != nil:
    sink.result.ok = false
    sink.result.path = dest
    sink.result.reason = reason
    sink.result.removed = removed
    if sink.result.lines.len == 0: sink.result.lines = @[]
  if cancel: raise newException(JobCancelledError, reason)
  raise newException(ValueError, reason)

proc stopAsked(ctx: JobContext): bool {.inline.} = ctx.cancelled

func sourceDelayMs(keys: TraceKeys): float64 =
  ## The trace's own delay in ms; a file that holds none reads as 0.
  if keys.t0Ms.isNaN: 0.0 else: keys.t0Ms

proc delayOverrides(file: SeismicFile; trace: int; delayMs: float64;
    over: var seq[HeaderOverride]): bool =
  ## Adds the SEG-Y delay override that makes trace `trace` start at `delayMs`,
  ## in the trace's own time scalar (the scalar also scales its other time
  ## fields, so it is kept; a Rev 0 file has none). False, nothing added, when
  ## that scalar cannot hold the value in the 16-bit field.
  var scalar = 0
  # Rev 0 left bytes 215-216 unassigned, and the library reads no scalar there.
  if file.kind == skSegy and file.index.segy.revision.major >= 1:
    let held = file.findTraceField(trace, "trace.timeScalar")
    if held.isSome and held.get.kind == fvInt: scalar = int(held.get.intVal)
  let stored = delayMs * (if scalar < 0: float64(-scalar) else: 1.0 / float64(max(scalar, 1)))
  let whole = round(stored)
  if abs(stored - whole) <= 1e-6 and whole >= -32768.0 and whole <= 32767.0:
    over.add headerOverride("trace.delayRecordingTime", int(whole))
    result = true

type DelayWritten* = enum
  ## What `referenceDelay` did for a trace.
  dwAdded
    ## The override is in `over`.
  dwScalar
    ## The trace's time scalar cannot hold the value.
  dwUnread
    ## The source's delay was not read, so the header is left alone.

proc referenceDelay*(file: SeismicFile; trace: int; heldMs, leadMs: float64;
    over: var seq[HeaderOverride]): DelayWritten =
  ## The delay override for a reference trace whose source delay is `heldMs`
  ## (NaN: the delay was not read, and bytes 109-110 may hold another value,
  ## so nothing is written).
  if heldMs.isNaN: dwUnread
  elif delayOverrides(file, trace, heldMs - leadMs, over): dwAdded
  else: dwScalar

func byRule(n: int): string =
  ## The tail of a summary sentence that says how many came from a project rule.
  if n > 0: ", " & $n & " of them by a project rule" else: ""

func exclusionsWritten*(applyProcessing: bool; processing: Processing): bool =
  ## Whether the project's exclusion rules change what is written: the plot's filters are
  ## applied and filter (the writer leaves out of them the traces a rule excludes).
  applyProcessing and processing.filtering

func rulesSentence*(rules: TraceRules; dropKilled, reversals, ownFilters,
    processing: bool): string =
  ## The line said before a write when the project's rules change what is written: how many
  ## rules of each kind the options write hold (a kill only when killed traces are left out,
  ## a reversal when reversals are applied, a filter with the own filters, an exclusion when
  ## the plot's filters are applied and filter), each for a receiver's component from its record on. The traces are
  ## not counted here (that reads every trace's keys of every file chosen, open or not): the
  ## summary counts those they changed. "" when none applies.
  if rules.len == 0: return ""
  let n = ruleCounts(rules)
  var parts: seq[string] = @[]
  var total = 0
  for (kind, on, word) in [(rkKilled, dropKilled, "kill"), (rkReversed, reversals, "reversal"),
      (rkFilter, ownFilters, "filter"), (rkExcluded, processing, "exclusion")]:
    if on and n[kind] > 0:
      parts.add $n[kind] & " " & word
      total += n[kind]
  if parts.len == 0: return ""
  let listed = if parts.len == 1: parts[0]
               else: parts[0 ..< ^1].join(", ") & " and " & parts[^1]
  "Project rules apply to the files written: " & listed &
    (if total == 1: " rule" else: " rules") & "; the summary counts the traces they change."

func recordName(load: CorrelateLoad; at: int): string =
  ## The record as a sentence names it mid-way: "FFID 5", else "record 3".
  if load.record.len > 0: load.record else: "record " & $(at + 1)

type
  OutputTraceEdit = enum
    oteReversal = "polarity reversals"
    oteShift = "time shifts"
    oteKill = "killed traces omitted"
    oteOwnFilter = "trace filters"
    otePlotFilter = "Seismic window filters"

func pendingTextEdits(opts: OutputOptions; edits: FileEdits): set[OutputTraceEdit] =
  # Dropped traces are counted separately by the writer.
  let hasEdits = not edits.isEmpty
  for (enabled, edit) in [(opts.applyReversals, oteReversal), (opts.applyShifts, oteShift),
      (opts.applyOwnFilters, oteOwnFilter)]:
    if enabled and hasEdits: result.incl edit
  if opts.applyProcessing and opts.processing.filtering: result.incl otePlotFilter

type PlotFilterAt = object
  ## Whether the Seismic window's filters build a pipeline at the sample interval last asked.
  dtMs: float64
  runs: bool

proc findTextEdits(pending: var set[OutputTraceEdit]; opts: OutputOptions; edits: FileEdits;
    file: var SeismicFile; i: int; correlationDt: float64; plotAt: var PlotFilterAt) =
  # Only edits that reach a retained, live trace are described.
  let keys = file.traceKeys(i)
  if keys.status == tsDead: return
  if oteReversal in pending and edits.effectivelyReversed(i): pending.excl oteReversal
  template interval(): float64 = (if correlationDt > 0: correlationDt else: traceDt(addr file, i))
  if oteShift in pending and keys.isSeismic and
      wholeShiftSamples(edits.shiftOf(i), interval()) > 0:
    pending.excl oteShift
  if pending * {oteOwnFilter, otePlotFilter} != {}:
    let own = edits.ownOf(i).filter
    if oteOwnFilter in pending and own.spec.hasFilters and own.ownPipeline(interval()).len > 0:
      pending.excl oteOwnFilter
    if otePlotFilter in pending and own.place != fpInstead and not edits.has(teExcluded, i) and
        (keys.isSeismic or opts.processing.aux):
      let dtMs = interval()
      if dtMs != plotAt.dtMs:
        plotAt = PlotFilterAt(dtMs: dtMs, runs: opts.processing.filterPipeline(dtMs).len > 0)
      if plotAt.runs: pending.excl otePlotFilter

func referenceForText(correlation: Option[OutputCorrelation]): string =
  if correlation.isSome:
    let loaded = correlation.get
    if loaded.pilot.isSome:
      let pilot = loaded.pilot.get
      let words = pilotWords(pilot.aux, pilot.trace)
      let location = if pilot.aux: words & " of the record" else: words
      result = location & ": " & pilot.name
    elif loaded.referenceName.len > 0:
      result = loaded.referenceName
    else:
      result = "loaded sweep"

func escapedText(s: string): string =
  ## `s` with each byte outside ' '..'~' as \xHH; the printable ones, quotes and
  ## backslashes included, stay as they are.
  for c in s:
    if c in {' ' .. '~'}: result.add c
    else: result.add "\\x" & toHex(ord(c), 2)

proc sourcePointDiffers(file: SeismicFile; trace: int; point: float64): bool =
  if not file.inMemory: fs.mappedRead(file.path, headers = true)
  var raw: array[1, TraceKeys]
  file.readHeaderKeys([trace], raw)
  result = point != raw[0].srcPoint

func surveyLengthsWritten(file: SeismicFile; edits: FileEdits; opts: OutputOptions): bool =
  ## Whether a written trace holds a coordinate, an elevation or an offset that the survey
  ## or a station move gave: what the survey's unit applies to. Line and point numbers have
  ## no unit, and a killed trace that is left out is not written.
  result = false
  for t, groups in file.index.joinedTraces:
    if groups != {} and not (opts.dropKilled and edits.has(teKilled, t)) and
        surveyPositionsStored(pwKeys, file.traceKeys(t), groups, opts.revision != orSegy0):
      return true

proc sourcePointsWritten(file: SeismicFile; edits: FileEdits; opts: OutputOptions): bool =
  # The standard keys writer stores source point, but has no slot for the other
  # source station fields or any receiver station fields.
  result = false
  for t, groups in file.index.joinedTraces:
    if jgSourceStation in groups and not (opts.dropKilled and edits.has(teKilled, t)):
      let point = file.traceKeys(t).srcPoint
      if abs(point) < Inf and sourcePointDiffers(file, t, point):
        return true

type DefaultCards = object
  cards: seq[string]
  provenance: int ## how many of the cards are the writer's own, before the source's carried ones

proc defaultTextCards(file: SeismicFile; values: TextValues; firstKept: int): DefaultCards =
  const lines = OutputText(lines: @["SOURCE: {file}", "EDITS: {edits}",
    "REFERENCE: {reference}", "WRITTEN BY viewSEG {version}"])
  const contentWidth = MaxTextLine - 4
  # Give each field up to eight cards, leaving space for the record and source.
  const maxFieldBytes = 8 * contentWidth
  var cards: seq[string] = @[]
  for line in render(lines, values):
    let escaped = escapedText(line)
    let content =
      if escaped.len <= maxFieldBytes: escaped
      else: escaped.substr(0, maxFieldBytes - 4) & "..."
    for at in countup(0, content.high, contentWidth):
      cards.add cardPrefix(cards.len + 1) & content.substr(at, at + contentWidth - 1)
  if file.hasKeys:
    let record = recordKey(file, firstKept)
    if record != 0:
      cards.add cardPrefix(cards.len + 1) & "FIRST SOURCE RECORD: " & $record
  let provenance = cards.len
  if file.kind == skSegy:
    let text = file.index.segy.text
    let allowed = if text.encoding == teAscii: {' '..'~'} else: {' '..'~', '\xa0'..'\xff'}
    for n in 1..MaxTextLines:
      if cards.len == MaxTextLines: break
      var original = text.card(n)
      for c in original.mitems:
        if c notin allowed: c = ' '
      if original[4..^1].strip != SurveyPositionsText and
          not original.isEmptyOrWhitespace and original.strip != cardPrefix(n).strip:
        cards.add original
  result = DefaultCards(cards: cards, provenance: provenance)

proc writeOutput*(ctx: JobContext; file: ptr SeismicFile; source, dest: string;
    opts: OutputOptions; fileEdits: FileEdits; openPaths: seq[string]; sink: ptr OutputSinkObj;
    report: proc (done, total: int): bool {.gcsafe.}; signature = SignatureFacts();
    unknownStarts: ptr seq[int] = nil) =
  ## Writes `file` to `dest` on `ctx`'s thread, as `outputWork` does, into `sink`
  ## (nil writes nothing into it). A job that keeps `sink` after this returns
  ## holds it (`holdRef`).
  ## The project's trace rules (`opts.rules`) match the keys in `file`.
  ## `unknownStarts` borrows the session's immutable indices for the output log.
  ## A trace named there is handed to `referenceDelay` as NaN, so a shifted
  ## reference whose delay was not read leaves those header bytes alone.
  ## `report` is told traces handled of the file's traces, the same numbers
  ## `progress` is told, and false from it cancels. The caller names the
  ## phase. The library path names the write of the part file, so a cancel
  ## asked as those bytes are written is seen before the rename.
  ## The default SEG-Y text header of a conversion checks a joined source
  ## point against the held input headers when deciding whether to add POSITIONS.
  ## A SEG-Y Rev 2 conversion writes the station extension if a kept trace names a station.
  ## `sink.result` is set before this returns, fails or is cancelled. A
  ## cancel is looked for at each record and each block of traces, and after
  ## a signature file's own bytes are written; either that or a failure
  ## removes the part file and says so.
  ## The destination name is never touched.
  if sink != nil: sink.result = OutputResult(path: dest, lines: @[])
  var claimed = false
  var part = ""
  var lines: seq[string] = @[]
  try:
    {.cast(gcsafe).}:
      var opens = openPaths
      opens.add source
      if file != nil and file[].path.len > 0: opens.add file[].path
      let refused = refuseDestination(dest, opens)
      if refused.len > 0: abort(sink, dest, part, false, refused, false)
      if fs.dirExists(dest):
        abort(sink, dest, part, false, "The destination is a folder.", false)
      if fs.fileExists(dest):
        abort(sink, dest, part, false, "The destination already exists.", false)
      if file != nil and file[].isOpen:
        # Before anything is created: a refusal never started a write.
        let revisionWhy = refusedRevision(opts.format, opts.revision,
          if signature.isSignature: fkDat else: fileKind(file[].kind))
        if revisionWhy.len > 0: abort(sink, dest, part, false, revisionWhy, false)
      var edits = fileEdits
      var ruleKilled, ruleReversed, ruleFiltered, ruleExcluded: seq[int]
        ## the traces only a project rule edits
      if opts.rules.len > 0 and file != nil and file[].isOpen:
        if not file[].hasKeys:
          if not file[].inMemory: fs.mappedRead(source, headers = true)
          file[].prepareKeys()
        let folded = foldedEdits(opts.rules, file[], fileEdits)
        edits = folded.edits
        ruleKilled = folded.ruleKilled
        ruleReversed = folded.ruleReversed
        ruleFiltered = folded.ruleFiltered
        ruleExcluded = folded.ruleExcluded
      var correlating = false
      var listen = 0
      var recordSamples = 0
      var lags = initTable[int, int]()
      var marked: seq[AuxMark] = @[]
      var outUs = 0.0
      var refs = initHashSet[int]()
      var odd = initHashSet[int]()
      var corrPlans: seq[CorrelationPlan[float32]] = @[]           ## only the current record's
      var pilotLoads: seq[tuple[span: Slice[int]; load: CorrelateLoad]] = @[]
      var planRec = -1 ## the record `corrPlans[0]` is for
      var planDt = 0.0
      var planOf: seq[int] = @[] ## pilot: each trace's plan; stored sweep: none, plan 0
      var sweepLen = 0
      var ws = initWorkspace()
      var corrDst: seq[float32] = @[]
      var corrDtMs = 0.0
      let blocked = correlateInBlocks ## the pool, or the one-row call (tests)
      var pool: ProcessPool ## joined when this proc ends, on every path
      var planCache = initPlanCache(planCacheBytes) ## blocked pilot writes: plans by record
      var blockSlot: seq[int] = @[] ## each row's place in the block, grouped by plan
      var blockSrc: seq[float32] = @[] ## up to TraceBlock traces of a record, as read
      var blockDst: seq[float32] = @[]
      var blockKeys: seq[TraceKeys] = @[]
      var blockCounts: seq[int] = @[]
      var rowShifted: seq[bool] = @[]
      var rowKeeps: seq[bool] = @[]
      var shape: ListenShape
      var markNotes: seq[string] = @[]
      if opts.correlation.isSome:
        if file == nil or not file[].isOpen:
          raise newException(ValueError, "The source file is not open.")
        if file[].len == 0:
          raise newException(ValueError, "The file has no traces.")
        if not file[].hasKeys:
          if not file[].inMemory: fs.mappedRead(source, headers = true)
          file[].prepareKeys()
        var loaded = opts.correlation.get
        var first = loaded.reference
        var sweepDt = loaded.referenceDtMs
        if loaded.pilot.isSome:
          # Each record's pilot, read from this file: never another file's. Each
          # is read here to check that the records agree, then dropped; the trace
          # loop reads it again as its record begins.
          pilotLoads = recordPilots(file, loaded.pilot.get, edits,
            opts.applyReversals, opts.applyShifts) # (`edits` holds the rules' now)
          planOf = newSeq[int](file[].len)
          for k, rec in pilotLoads:
            if stopAsked(ctx): raise newException(JobCancelledError, "Cancelled.")
            let got = loadSweep(file, source, rec.load)
            if k == 0:
              first = got.samples
              sweepDt = got.dtMs
            elif got.samples.len != first.len or got.dtMs != sweepDt:
              let names = recordName(pilotLoads[0].load, 0) & " and " &
                recordName(rec.load, k)
              raise newException(ValueError, "The traces taken from " & names &
                " differ in length or interval, so the records cannot be written as " &
                "one correlated file.")
            for t in rec.span: planOf[t] = k
          if pilotLoads.len == 0:
            raise newException(ValueError, "The file has no record to take a trace from.")
        let picked = markedAuxiliaries(file, edits.auxMarks, loaded.projectMarks)
        marked = picked.marked
        markNotes = picked.notes
        let ready = listenShape(file, first, sweepDt, marked)
        refs = referenceSet(file[].len, marked)
        listen = ready.listen
        recordSamples = ready.samples
        sweepLen = first.len
        for t in ready.odd: odd.incl(t)
        lags = appliedLags(file, marked, odd, ready.dtMs)
        if opts.format == ofSegd: outUs = wholeMicroseconds(ready.dtMs)
        planDt = sweepDt
        corrPlans.add storedSweepPlan(first, sweepDt, ready.dtMs, recordSamples)
        planRec = 0
        ws.reserve(corrPlans[^1].workspaceSize)
        corrDst = newSeq[float32](listen)
        if blocked:
          pool = newProcessPool(workerCount())
          discard planCache.put(0, corrPlans[0]) # the first record's plan, as built above
          blockSrc = newSeq[float32](TraceBlock * recordSamples)
          blockDst = newSeq[float32](TraceBlock * listen)
          blockKeys = newSeq[TraceKeys](TraceBlock)
          for k in blockKeys.mitems: k = initTraceKeys()
          blockCounts = newSeq[int](TraceBlock)
          for c in blockCounts.mitems: c = recordSamples
          blockSlot = newSeq[int](TraceBlock)
          rowShifted = newSeq[bool](TraceBlock)
          rowKeeps = newSeq[bool](TraceBlock)
        corrDtMs = ready.dtMs
        shape = ready
        correlating = true
      # A signature written as SEG-D with nothing that changes traces is the
      # bytes `signatureSegdBytes` already produces. Those bytes are the
      # figure, read before the part file. A rewrite has no such figure
      # (`summaryWords` and `estimateBytes` are the slice's), so it is unknown
      # and is not refused for space.
      var carried: seq[byte] = @[]
      var haveCarried = false
      let copying = signature.isSignature and opts.format == ofSegd and
        not changesTraces(opts) and file != nil and file[].isOpen
      if copying:
        if stopAsked(ctx): abort(sink, dest, part, false, "Cancelled.", true)
        carried = signatureSegdBytes(source, signature)
        haveCarried = true
      var est = WriteEstimate(folder: writeFolder(dest), files: 1, bytes: -1,
        figure: fgUnknown)
      if haveCarried:
        est.bytes = int64(carried.len)
        est.figure = fgExact
      let spaceWhy = overSpace(est.folder, est)
      if spaceWhy.len > 0: abort(sink, dest, part, false, spaceWhy, false)
      try:
        fs.refuseDbFile(dest)
      except IOError as e:
        abort(sink, dest, part, false, e.msg, false)
      part = claimPart(dest)
      if part.len == 0:
        abort(sink, dest, part, false, "The destination's folder has no free name.", false)
      claimed = true
      if file == nil or not file[].isOpen:
        abort(sink, dest, part, claimed, "The source file is not open.", false)
      let n = file[].len
      if n == 0: abort(sink, dest, part, claimed, "The file has no traces.", false)
      let outKind = kindOf(opts.format)
      let srcKind = file[].kind
      let segdOut = outKind == skSegd
      if signature.isSignature and segdOut and not changesTraces(opts):
        # `index.joined` is set only when a join changed the keys, the same
        # fact a finished join keeps once positions were filled in.
        if file[].index.joined: lines.add SurveyJoinedNotWritten
        if not haveCarried:
          if stopAsked(ctx): abort(sink, dest, part, claimed, "Cancelled.", true)
          carried = signatureSegdBytes(source, signature)
        if stopAsked(ctx): abort(sink, dest, part, claimed, "Cancelled.", true)
        ctx.setPhase "writing the signature file"
        writePart(part, carried)
        if stopAsked(ctx): abort(sink, dest, part, claimed, "Cancelled.", true)
        if not fs.moveNoReplace(part, dest):
          let kept = "The file appeared while writing; the output is kept as " & part & "."
          if sink != nil:
            sink.result = OutputResult(ok: false, written: n, lines: lines, path: part,
              reason: kept)
          claimed = false
          raise newException(ValueError, kept)
        claimed = false
        if sink != nil:
          sink.result = OutputResult(ok: true, written: n, lines: lines, path: dest)
        return
      if srcKind notin {skSegy, skSegd, skSeg2}:
        abort(sink, dest, part, claimed, "The file is not SEG-Y, SEG-D or SEG-2.", false)
      let segyRev =
        if opts.revision.isSegy:
          some(SegyRevision(major: opts.revision.major, minor: opts.revision.minor))
        else: none(SegyRevision)
      let byEntry = srcKind == skSegd
      let splitRecords = outKind == skSegd
      let wantedEdits = if segdOut: {} else: pendingTextEdits(opts, edits)
      var pendingEdits = wantedEdits
      var plotAtInterval = PlotFilterAt(dtMs: NaN)
      if not file[].hasKeys and
          (opts.sortKeys.len > 0 or (splitRecords and not byEntry) or wantedEdits != {}):
        if not file[].inMemory: fs.mappedRead(source, headers = true)
        file[].prepareKeys()
      var dropped = 0
      var written = 0
      var ownFiltered, reversedCount, shiftedCount, ownIgnored = 0
      # by a rule: of `ownFiltered`, and the traces left out of the plot's filters
      var ruleFilteredCount, ruleExcludedCount = 0
      var ruleDropped, ruleReversedCount = 0 ## of `dropped`, `reversedCount`: by a rule
      var records = 0
      var rec = int64(-1)
      var firstKept = -1
      for i in 0 ..< n:
        if opts.dropKilled and edits.has(teKilled, i):
          inc dropped
          if ruleKilled.binarySearch(i) >= 0: inc ruleDropped
          continue
        if firstKept < 0: firstKept = i
        if pendingEdits != {}:
          findTextEdits(pendingEdits, opts, edits, file[], i, corrDtMs, plotAtInterval)
        if segdOut:
          let r = boundary(file[], i, byEntry, true)
          if records == 0 or r != rec:
            inc records
            rec = r
      if firstKept < 0:
        if sink != nil: sink.result.dropped = dropped
        abort(sink, dest, part, claimed, "Nothing to write: every trace was left out.", false)
      var sortVendor = VendorLines()
      var sortVendorRead = false # the vendor columns the sort keys name, read once a file
      template sortInto(traces: var seq[int]): bool =
        var changed = false
        if opts.sortKeys.len > 0 and traces.len > 1:
          var perm: seq[int] = @[]
          let rows = file[].rowsOf(traces)
          let stop = proc (): bool {.gcsafe, raises: [].} = ctx.cancelled
          var startOf: StartProc = nil
          var starts: seq[float64] = @[]
          for key in opts.sortKeys:
            if key.field == hfStartTime and starts.len == 0:
              try:
                starts = vendorStartsOf(file, source, stop)
              except JobCancelledError as e:
                abort(sink, dest, part, claimed, e.msg, true)
              except IOError, OSError:
                abort(sink, dest, part, claimed, getCurrentExceptionMsg(), false)
          if starts.len > 0:
            startOf = proc (t: int): float64 {.gcsafe, raises: [].} = starts[t]
          let names = vendorNames(opts.sortKeys)
          if names.len > 0 and not sortVendorRead:
            if not sortVendor.build(file, NoSession, source, 0, names, stop):
              abort(sink, dest, part, claimed, "The sort was stopped.", true)
            sortVendorRead = true
            for note in sortVendor.takeNotes(): lines.add note
          if not sortRowsInto(rows, opts.sortKeys, perm, stop, nil, startOf, sortVendor):
            abort(sink, dest, part, claimed, "The sort was stopped.", true)
          for k, row in perm:
            if row != k: changed = true
          var next = newSeq[int](traces.len)
          for k, row in perm: next[k] = traces[row]
          traces = next
        changed
      var head = firstKept
      var sameOrder = opts.sortKeys.len == 0 and dropped == 0
      if segdOut and opts.sortKeys.len > 0:
        var crosses = false
        var identity = dropped == 0
        var prevLast = -1
        var recTraces: seq[int] = @[]
        var recId = int64(-1)
        var firstRecord = true
        for i in 0 ..< n:
          if opts.dropKilled and edits.has(teKilled, i): continue
          let r = boundary(file[], i, byEntry, true)
          if recTraces.len > 0 and r != recId:
            if sortInto(recTraces): identity = false
            if firstRecord: head = recTraces[0]
            firstRecord = false
            if prevLast >= 0:
              var edge = @[prevLast, recTraces[0]]
              if sortInto(edge): crosses = true
            prevLast = recTraces[^1]
            recTraces.setLen 0
          if recTraces.len == 0: recId = r
          recTraces.add i
        if recTraces.len > 0:
          if sortInto(recTraces): identity = false
          if firstRecord: head = recTraces[0]
          if prevLast >= 0:
            var edge = @[prevLast, recTraces[0]]
            if sortInto(edge): crosses = true
        sameOrder = identity
        if crosses:
          lines.add "The sort crosses records, so it was applied within each record. " &
            "SEG-D records stay in input order."
      # SEG-Y's template writer allows any order and a missing trace. SEG-D's
      # does not: a record must be written whole, in input order. It also
      # keeps each channel set's interval, so a correlated SEG-D record with
      # a trace at another interval is written from the keys, that trace as
      # zeros at the output's interval, as the correlation job writes it.
      let oddSegd = correlating and segdOut and odd.len > 0
      # A reference trace written shifted by the lead says so in its delay: its
      # own delay less the lead. The template writer cannot change a SEG-D channel
      # set's start time, and a file is never rebuilt from its keys just for this
      # (that drops the source's own headers), so only an output already written
      # from the keys carries it. SEG-D keeps one start time per channel set: it
      # is written only when every auxiliary trace of a record is such a
      # reference with the same delay.
      let like = srcKind == outKind and not oddSegd and
        (srcKind == skSegy or (sameOrder and dropped == 0))
      template leadOf(t: int): float64 =
        ## How much later trace `t` was put, in the whole samples applied.
        float64(-lags.getOrDefault(t, 0)) * corrDtMs
      var segdDelays = false
      if correlating and segdOut and lags.len > 0 and not like:
        var want = initTable[int64, float64]()
        var fits = true
        for i in 0 ..< n:
          if opts.dropKilled and edits.has(teKilled, i): continue
          let keys = file[].traceKeys(i)
          if keys.status == tsAuxiliary:
            if i in refs and i notin odd:
              let r = boundary(file[], i, byEntry, true)
              let delay = sourceDelayMs(keys) - leadOf(i)
              if want.getOrDefault(r, delay) != delay: fits = false
              want[r] = delay
            else: fits = false
        segdDelays = fits and want.len > 0
      var delayLost = false
      var delayUnread = false
      if not file[].hasKeys and (opts.sortKeys.len > 0 or not like or opts.applyReversals or
          opts.applyShifts or opts.applyOwnFilters or opts.applyProcessing):
        if not file[].inMemory: fs.mappedRead(source, headers = true)
        file[].prepareKeys()
      if not like:
        lines.add "Headers were built from the trace keys. Template headers were not copied."
        if not segdOut and opts.revision == orSegy0: lines.add RevisionZeroKeysLoss
        elif not segdOut and opts.revision == orSegy1: lines.add RevisionOneKeysLoss
      if signature.isSignature and segdOut and changesTraces(opts):
        lines.add HeaderNotCarried
      let positions = sessionPositions(file[])
      let carryPositions = like and opts.writeSessionPositions and positions.any
      let ownPositions = not opts.writeSessionPositions and positions.any
      if like and ownPositions: lines.add PositionsNotWritten
      let lengthsWritten = not segdOut and opts.writeSessionPositions and
        surveyLengthsWritten(file[], edits, opts)
      var unit = WrittenUnit()
      if not segdOut:
        try:
          unit = writtenUnit(file[], opts.units, lengthsWritten)
        except IOError:
          abort(sink, dest, part, claimed, driveWords("") & ".", false)
          raise
      proc keysToWrite(trace: int): TraceKeys =
        ## The keys of `trace` as an output built from the keys takes them.
        result = file[].traceKeys(trace)
        if ownPositions:
          var own: array[1, TraceKeys]
          file[].readHeaderKeys([trace], own)
          result = withOwnGeometry(result, own[0])
      proc leftOut(trace: int): bool = opts.dropKilled and edits.has(teKilled, trace)
      var stationHeader = false
      block findStation:
        if not like and not segdOut:
          for first in countup(0, n - 1, TraceBlock):
            ctx.checkCancelled()
            for trace in first..<min(first + TraceBlock, n):
              if not leftOut(trace):
                if keysToWrite(trace).hasStationKeys:
                  stationHeader = true
                  break findStation
      let newRevision = segyRev.get(SegyOutputOptions().revision)
      if not segdOut and newRevision.major < 2:
        if stationHeader or (like and file[].index.segy.revision.major >= 2 and
            file[].index.segy.layout.entries.anyIt(it.extension == "PSEGD001")):
          lines.add RevisionStationLoss
      var sources = initRecordSources(n, keysToWrite, leftOut)
      var samples = newSeq[float32]()
      var plans: TracePlans # one compiled filter per interval, not per trace
      var correlatedOver: seq[HeaderOverride] = @[]
      if correlating and not segdOut:
        correlatedOver = @[headerOverride("trace.correlated", CorrelatedYes)]
      var appliedEdits = wantedEdits - pendingEdits
      if dropped > 0: appliedEdits.incl oteKill
      var editNames: seq[string] = @[]
      for edit in appliedEdits: editNames.add $edit
      let provenance = TextValues(source: source, edits: editNames.join(", "),
        reference: referenceForText(opts.correlation))
      let defaults = if segdOut: DefaultCards()
        else: defaultTextCards(file[], provenance, firstKept)
      let defaultCards = defaults.cards
      let defaultEncoding = if like and not segdOut: file[].index.segy.text.encoding else: teEbcdic
      var cards = defaultCards
      var cardsEncoding = defaultEncoding
      var usingTemplate = false
      var textName = ""
      var recoded = false ## the template is written in the source's own character set
      if opts.headerText.isSome and not segdOut:
        var t = opts.headerText.get
        textName = t.name
        let asChosen = t
        if like and file[].index.segy.text.encoding != t.encoding:
          t.encoding = file[].index.segy.text.encoding
          recoded = true
        if not file[].hasKeys:
          if not file[].inMemory: fs.mappedRead(source, headers = true)
          file[].prepareKeys()
        var wanted: set[NamePartKind] = {}
        for line in t.lines:
          if "{sensorSerial" in line: wanted.incl npSensorSerial
        var values = textValuesOf(file[], source, signature, edits, opts.dropKilled,
          nowUs(), ownPositions, wanted, currentVendors(), vendorFieldsOf(t))
        values.edits = provenance.edits
        values.reference = provenance.reference
        let why = renderProblem(t, values)
        if why.len > 0:
          if recoded and renderProblem(asChosen, values).len == 0:
            lines.add textNotUsed(textName, "this file keeps its own character set (" &
              charsetName(t.encoding) & "), and " & lowerFirst(why))
          else: lines.add textNotUsed(textName, why)
        else:
          cards = cardsOf(t, values)
          if cards.len == 0: cards.add "" # fullText uses an empty sequence for its own header
          cardsEncoding = t.encoding
          usingTemplate = true
      var binOver: seq[HeaderOverride] = @[] ## the set's fields as the writer takes them
      var binNotes: seq[string] = @[]
      var binName = ""
      var binUsable = false ## the set holds no problem
      if opts.headerBinary.isSome and not segdOut:
        let b = opts.headerBinary.get
        binName = b.name
        let why = binaryProblem(b)
        if why.len > 0: lines.add binaryNotUsed(binName, why)
        else:
          let rev =
            if segyRev.isSome: segyRev.get
            elif like: file[].index.segy.revision
            else: SegyRevision(major: 2, minor: 1)
          let made = overridesOf(b, rev,
            if like and file[].index.segy.revision.major >= 2: some(file[].index.segy.binary)
            else: none(SegyBinaryHeader))
          binUsable = true
          binOver = made.overrides
          binNotes = made.notes
      block writing:
        var w: SeismicWriter
        template openWriter() =
          var fields = binOver
          if like and not segdOut:
            let original = file[].index.segy.binary.measurementSystem
            let code = unit.code.get(original)
            if code != original and not fields.anyIt(it.name == "binary.measurementSystem"):
              fields.add headerOverride("binary.measurementSystem", int(code))
          if like:
            if correlating and segdOut:
              w = openSeismicWriter(part, file[], segdFormat = tf8058)
            elif correlating:
              w = openSeismicWriter(part, file[], segyFormat = st5, segyRevision = segyRev,
                fullText = cards, binaryOverrides = fields)
            else:
              w = openSeismicWriter(part, like = file[], segyRevision = segyRev, fullText = cards,
                binaryOverrides = fields)
          elif segdOut:
            var count = int(file[].traceEntry(head).numSamples)
            if correlating: count = listen
            else:
              for i in 0 ..< n:
                if opts.dropKilled and edits.has(teKilled, i): continue
                let c = int(file[].traceEntry(i).numSamples)
                if c != count:
                  abort(sink, dest, part, claimed,
                    "SEG-D output needs one sample count; this file has more than one.", false)
            var o = SegdOutputOptions(sampleIntervalUs: file[].sampleIntervalUs(head),
              numSamples: count)
            if opts.revision.isSegd:
              o.revision = SegdRevision(major: opts.revision.major, minor: opts.revision.minor)
            if correlating: o.sampleIntervalUs = outUs
            let t0 = file[].traceKeys(head).time
            if not t0.isNaN: o.time = t0
            w = openSeismicWriter(part, o)
          else:
            let o = SegyOutputOptions(revision: newRevision, traceSorting: 1,
              measurementSystem: unit.code.get(1'i16), fullText: cards,
              textEncoding: cardsEncoding, binaryOverrides: fields,
              stationHeader: newRevision.major >= 2 and stationHeader)
            w = openSeismicWriter(part, o)
        var textWhy = ""
        var binWhy = ""
        template useDefaultText() =
          cards = defaultCards
          cardsEncoding = defaultEncoding
          usingTemplate = false
        try: openWriter()
        except ValueError as e:
          if not usingTemplate and binOver.len == 0: raise
          # Which of the two the library refused is told by opening without
          # one: the set first (a refusal of it is about `binary.` names).
          let kept = binOver
          if binOver.len > 0 and usingTemplate:
            binOver.setLen 0
            try:
              openWriter()
              binWhy = e.msg
            except ValueError as second:
              textWhy = second.msg
              useDefaultText()
              binOver = kept
              try: openWriter()
              except ValueError as third:
                binWhy = third.msg
                binOver.setLen 0
                openWriter()
          elif binOver.len > 0:
            binWhy = e.msg
            binOver.setLen 0
            openWriter()
          else:
            textWhy = e.msg
            useDefaultText()
            openWriter()
        if textWhy.len > 0: lines.add textNotUsed(textName, textWhy)
        if binWhy.len > 0: lines.add binaryNotUsed(binName, binWhy)
        elif binUsable:
          lines.add binaryUsed(binName, binOver.len)
          lines.add binNotes
        if usingTemplate:
          lines.add textUsed(textName)
          if recoded: lines.add textKeptSet(textName, cardsEncoding)
        var readLog: DiagLog
        template readSamples(t: int) =
          readLog = DiagLog()
          # A trace that cannot be read is a zero row and a row of `readLog`,
          # never an exception. The first read past a cut returns a zero tail
          # and no row: `cutWhy` asks `cutShort` (one fstat) and those samples
          # are not written.
          let x = file[].readTraces(t .. t, readLog)
          let cut = cutWhy(file[])
          if cut.len > 0:
            abort(sink, dest, part, claimed, cut & ".", false)
          if readLog.len > 0:
            if correlating:
              # The correlation job refuses the whole file, in these words.
              let why = unreadWhy(file[])
              raise newException(ValueError, if why.endsWith('.'): why else: why & ".")
            let row = readLog[0]
            if row.code == dcIo: # unmapped: the drive failed this read; the file is not cut
              abort(sink, dest, part, claimed, driveWords("") & ".", false)
            raise newException(ValueError, "trace " & $row.loc.trace &
              " could not be decoded: " & row.msg & ".")
          let cols = x.shape[1]
          samples.setLen cols
          for j in 0 ..< cols: samples[j] = x[0, j]
        template fitRecord() =
          # Zero-padded or cut to the record length the correlation takes.
          let have = samples.len
          if have < recordSamples:
            samples.setLen recordSamples
            for j in have ..< recordSamples: samples[j] = 0
          elif have > recordSamples:
            samples.setLen recordSamples
        template ensurePlan(want: int) =
          if want != planRec:
            # Traces stay inside their record: only this record's plan is kept.
            corrPlans.setLen 0
            let got = loadSweep(file, source, pilotLoads[want].load)
            corrPlans.add storedSweepPlan(got.samples, planDt, corrDtMs, recordSamples)
            ws.reserve(corrPlans[0].workspaceSize)
            planRec = want
        template planFor(t: int): int = (if planOf.len > 0: planOf[t] else: 0)
        template prepareCorrelation(t: int; shifted: var bool; dead, keeps: var bool) =
          # An auxiliary trace marked as a reference is shifted by its own mark first.
          let status = file[].traceKeys(t).status
          let aux = status == tsAuxiliary
          let isOdd = t in odd
          let isRef = t in refs
          if aux and isRef and not isOdd and t in lags:
            timeShift(samples, lags[t])
            shifted = true
          # A dead seismic trace stays dead. correlateInto then writes zeros,
          # as the correlation job does; marking it live would correlate it.
          dead = status == tsDead or (aux and (not isRef or isOdd))
          keeps = aux and not isRef and not isOdd
        template finishOne(t: int; shifted: bool) =
          let reversed = opts.applyReversals and edits.effectivelyReversed(t)
          let shiftMs = if opts.applyShifts: edits.shiftOf(t) else: 0.0
          if reversed or shiftMs != 0.0 or opts.applyOwnFilters or opts.applyProcessing:
            var own = OwnFilter()
            if opts.applyOwnFilters or opts.applyProcessing:
              let listed = edits.plotFiltersIn(t .. t)
              if listed.len > 0: own = listed[0].filter
            # Designed at this trace's interval: an auxiliary trace at another
            # interval does not set the seismic traces' filters.
            let dtMs = if correlating: corrDtMs else: traceDt(file, t)
            let traceKeys = file[].traceKeys(t)
            if traceKeys.status != tsDead:
              if reversed:
                inc reversedCount
                if ruleReversed.binarySearch(t) >= 0: inc ruleReversedCount
              if shiftMs != 0.0 and traceKeys.isSeismic: inc shiftedCount
              if opts.applyOwnFilters and own.spec.hasFilters:
                inc ownFiltered
                if ruleFiltered.binarySearch(t) >= 0: inc ruleFilteredCount
              elif opts.applyProcessing and not opts.applyOwnFilters and
                  opts.processing.filtering and own.place == fpInstead:
                inc ownIgnored
              if exclusionsWritten(opts.applyProcessing, opts.processing) and
                  own.place == fpInstead and ruleExcluded.binarySearch(t) >= 0:
                inc ruleExcludedCount
            applyPreparedTrace(samples, file[].traceKeys(t), dtMs, reversed, shiftMs,
              opts.processing, opts.applyProcessing, own, opts.applyOwnFilters, plans)
          if like:
            # A station extension lives in the template trace. Pass it even when keys
            # replace the joined geometry, so the extension and Layout stay together.
            if correlating:
              var over = correlatedOver
              if shifted and not segdOut:
                var heldMs = file[].traceKeys(t).t0Ms
                if unknownStarts != nil:
                  if unknownStarts[].binarySearch(t) >= 0: heldMs = NaN
                case referenceDelay(file[], t, heldMs, leadOf(t), over)
                of dwAdded: discard
                of dwScalar: delayLost = true
                of dwUnread: delayUnread = true
              if carryPositions:
                w.writeTrace(file[], t, toOpenArray(samples, 0, listen - 1),
                  keys = file[].traceKeys(t), overrides = over)
              else:
                w.writeTrace(file[], t, toOpenArray(samples, 0, listen - 1),
                  overrides = over)
            elif carryPositions:
              w.writeTrace(file[], t, samples, keys = file[].traceKeys(t))
            else:
              w.writeTrace(file[], t, samples)
          else:
            var keys = keysToWrite(t)
            if segdOut: keys = sources.withRecordSource(t, keys)
            let channel = if keys.status == tsAuxiliary: sctOther else: sctSeismic
            if correlating:
              if segdOut: keys.intervalUs = outUs
              if shifted and (not segdOut or segdDelays):
                keys.moveStart(sourceDelayMs(keys) - leadOf(t))
              w.writeTrace(keys, toOpenArray(samples, 0, listen - 1),
                overrides = correlatedOver, channelType = channel)
            else:
              w.writeTrace(keys, samples, channelType = channel)
          inc written
        template writeOne(t: int) =
          readSamples(t)
          # A kill is only applied by leaving the trace out. A killed trace
          # that is kept is written like any other, options applied. With
          # no option on, the samples stay as read (no key lookup, so a
          # file opened without keys still writes).
          var shifted = false
          if correlating:
            fitRecord()
            ensurePlan(planFor(t))
            var dead, keeps = false
            prepareCorrelation(t, shifted, dead, keeps)
            corrPlans[0].correlateRows(samples, corrDst, [dead], recordSamples, listen,
              corrDtMs, ws)
            if not keeps:
              for j in 0 ..< listen: samples[j] = corrDst[j]
            # Edits below see the listen length, as a plain write of the
            # correlated file does. A shift or a filter before correlation
            # is not that result.
            samples.setLen(listen)
          finishOne(t, shifted)
        template writeCorrelated(list: openArray[int]) =
          ## The correlated path for up to TraceBlock traces: each read and
          ## prepared as writeOne does and placed with the rows of its plan, then
          ## each plan's rows correlated together on the pool, then each written
          ## in the order given.
          let rows = list.len
          var kinds: seq[int] = @[] ## the plans in the block, as first met
          var fill: seq[int] = @[] ## rows of each, counted, then the next free slot
          for i in 0 ..< rows:
            let want = planFor(list[i])
            var g = kinds.find(want)
            if g < 0:
              g = kinds.len
              kinds.add want
              fill.add 0
            inc fill[g]
            blockSlot[i] = g
          var next = 0
          for g in 0 ..< kinds.len:
            let count = fill[g]
            fill[g] = next
            next += count
          var starts = fill ## where each plan's rows begin
          for i in 0 ..< rows:
            let g = blockSlot[i]
            blockSlot[i] = fill[g]
            inc fill[g]
          for i in 0 ..< rows:
            let t = list[i]
            let slot = blockSlot[i]
            readSamples(t)
            fitRecord()
            var dead, keeps = false
            rowShifted[slot] = false
            prepareCorrelation(t, rowShifted[slot], dead, keeps)
            blockKeys[slot].status = if dead: tsDead else: tsLive
            rowKeeps[slot] = keeps
            copyMem(addr blockSrc[slot * recordSamples], addr samples[0],
              recordSamples * sizeof(float32))
          for g in 0 ..< kinds.len:
            let from0 = starts[g]
            let upTo = if g + 1 < kinds.len: starts[g + 1] else: rows
            var at = planCache.find(kinds[g])
            if at < 0:
              let got = loadSweep(file, source, pilotLoads[kinds[g]].load)
              at = planCache.put(kinds[g],
                storedSweepPlan(got.samples, planDt, corrDtMs, recordSamples))
            let meta = initChunkMeta(rowsOf(blockKeys.toOpenArray(from0, upTo - 1),
              blockCounts.toOpenArray(from0, upTo - 1)), corrDtMs)
            pool.correlateInto(planCache.plan(at),
              rowBlock(blockSrc, TraceBlock, recordSamples).sub(from0 ..< upTo),
              rowBlock(blockDst, TraceBlock, listen).sub(from0 ..< upTo), meta)
          for i in 0 ..< rows:
            let slot = blockSlot[i]
            samples.setLen recordSamples
            copyMem(addr samples[0], addr blockSrc[slot * recordSamples],
              recordSamples * sizeof(float32))
            if not rowKeeps[slot]:
              for j in 0 ..< listen: samples[j] = blockDst[slot * listen + j]
            samples.setLen(listen)
            finishOne(list[i], rowShifted[slot])
        template writeList(list: openArray[int]) =
          if list.len > 0:
            if stopAsked(ctx): abort(sink, dest, part, claimed, "Cancelled.", true)
            if not file[].inMemory: fs.mappedRead(source)
            if correlating and blocked: writeCorrelated(list)
            else:
              for t in list: writeOne(t)
            if report == nil or not report(written + dropped, n):
              abort(sink, dest, part, claimed, "Cancelled.", true)
        template flush(batch: var seq[int]) =
          if segdOut and opts.sortKeys.len > 0: discard sortInto(batch)
          var at = 0
          while at < batch.len:
            let last = min(batch.len, at + TraceBlock)
            writeList(toOpenArray(batch, at, last - 1))
            at = last
          batch.setLen 0
        if opts.sortKeys.len > 0 and not segdOut:
          var whole = newSeqOfCap[int](n - dropped)
          for i in 0 ..< n:
            if opts.dropKilled and edits.has(teKilled, i): continue
            whole.add i
          discard sortInto(whole)
          flush(whole)
        else:
          var batch: seq[int] = @[]
          var batchRec = int64(-1)
          let holdRecord = segdOut and opts.sortKeys.len > 0
          for i in 0 ..< n:
            if opts.dropKilled and edits.has(teKilled, i): continue
            let r = if segdOut: boundary(file[], i, byEntry, true) else: int64(0)
            let newRecord = segdOut and batch.len > 0 and r != batchRec
            if newRecord or (batch.len == TraceBlock and not holdRecord):
              flush(batch)
              if stopAsked(ctx): abort(sink, dest, part, claimed, "Cancelled.", true)
            if batch.len == 0: batchRec = r
            batch.add i
          if batch.len > 0: flush(batch)
        if stopAsked(ctx): abort(sink, dest, part, claimed, "Cancelled.", true)
        let log = w.close()
        if unit.note.len > 0: lines.add unit.note
        if not like and ownPositions:
          lines.add OwnPositionsWritten
        elif opts.writeSessionPositions and positions.any:
          var gaps: GapCounts
          for d in log: addGap(gaps, $d)
          let sentence = positionSentence(writtenPositions(file[], edits, opts.dropKilled), gaps)
          if sentence.len > 0: lines.add sentence
          if not segdOut and not usingTemplate:
            let stored =
              if like: surveyPositionsStored(pwLike, sentence = sentence)
              else: lengthsWritten or sourcePointsWritten(file[], edits, opts)
            let textOffset = if like: file[].index.segy.tapeLabel.len else: 0
            writeSurveyPositionsCard(part, defaultEncoding, textOffset, defaults.provenance,
              defaultCards.len, stored)
        if opts.applyProcessing: lines.add processingSentence(opts.processing)
        if ownIgnored > 0:
          lines.add(if ownIgnored == 1: "1 trace has a filter of its own that is not applied: " &
            "it is written unfiltered." else: $ownIgnored & " traces have a filter of their " &
            "own that is not applied: they are written unfiltered.")
        if ownFiltered > 0:
          lines.add($ownFiltered & (if ownFiltered == 1: " trace had its own filter applied"
            else: " traces had their own filters applied") & byRule(ruleFilteredCount) & ".")
        if ruleExcludedCount > 0:
          lines.add($ruleExcludedCount & (if ruleExcludedCount == 1: " trace was" else:
            " traces were") & " left out of the plot's filters by a project rule.")
        if reversedCount > 0:
          lines.add($reversedCount & (if reversedCount == 1: " trace had its polarity reversed"
            else: " traces had their polarity reversed") & byRule(ruleReversedCount) & ".")
        if shiftedCount > 0:
          lines.add($shiftedCount & (if shiftedCount == 1: " trace was time shifted."
            else: " traces were time shifted."))
        if dropped > 0:
          lines.add($dropped & (if dropped == 1: " killed trace was left out"
            else: " killed traces were left out") & byRule(ruleDropped) & ".")
        if unknownStarts != nil:
          var unknown = unknownStarts[].len
          if opts.dropKilled:
            for t in unknownStarts[]:
              if edits.has(teKilled, t): dec unknown
          if unknown > 0:
            let noun = if unknown == 1: "trace has" else: "traces have"
            lines.add $unknown & " " & noun & " an unknown start time (drawn from 0)."
        for d in log: lines.add($d)
        for d in w.revisionNotes: lines.add($d)
        if correlating:
          # The job's notes read only the index and the keys, so a file cut
          # after its traces were read keeps them. The binary header's note
          # reads the file, and a cut refuses that read.
          lines.add correlationLines(file, file[].len, shape.listen, sweepLen,
            float64(shape.listen) * shape.dtMs, float64(sweepLen) * shape.dtMs, shape.dtMs,
            lags, shape.padded, shape.cut, refs, shape.odd)
          lines.add markNotes
          if lags.len > 0:
            if delayLost: lines.add RefDelayScalar
            if segdOut and not segdDelays:
              lines.add(if like: RefDelayKeptHeaders else: RefDelaySharedSet)
            if delayUnread: lines.add RefDelayUnread
          try:
            let uncorrelated = binaryUncorrelatedLine(file)
            if uncorrelated.len > 0: lines.add uncorrelated
          except SegTruncatedError:
            discard
          if segdOut:
            var zeroed = 0
            for t in shape.odd:
              if not (opts.dropKilled and edits.has(teKilled, t)): inc zeroed
            let every = " written as zeros every " & msText(shape.dtMs) &
              " ms, the output's interval."
            if zeroed == 1: lines.add("1 trace at another interval is" & every)
            elif zeroed > 1: lines.add($zeroed & " traces at another interval are" & every)
        if not fs.moveNoReplace(part, dest):
          let kept = "The file appeared while writing; the output is kept as " & part & "."
          if sink != nil:
            sink.result = OutputResult(ok: false, written: written, dropped: dropped,
              lines: lines, path: part, reason: kept)
          claimed = false # the part file is the kept output, not a partial to drop
          raise newException(ValueError, kept)
        claimed = false
        if sink != nil:
          sink.result = OutputResult(ok: true, written: written, dropped: dropped,
            lines: lines, path: dest)
  except JobCancelledError as e:
    if sink != nil and sink.result.reason.len == 0:
      abort(sink, dest, part, claimed, e.msg, true)
    raise
  except CatchableError as e:
    if sink != nil and sink.result.reason.len == 0:
      let why = if e of SegTruncatedError: readProblem(e) & "." else: e.msg
      abort(sink, dest, part, claimed, why, false)
    raise

proc outputWork*(file: ptr SeismicFile; source, dest: string; opts: OutputOptions;
    edits: FileEdits; openPaths: seq[string]; sink: ptr OutputSinkObj;
    signature = SignatureFacts()): JobWork {.jobMaker.} =
  ## Writes `file` to `dest` on a job thread, into `sink`. `file` stays open until
  ## the job ends (submit it with `outputSpec`). The caller keeps `sink` alive until
  ## the work is back (`holdRef`). `sink.result` is set before the job returns, fails
  ## or is cancelled. A cancel is looked for at each record and each block of traces,
  ## and after a signature file's own bytes are written; either that or a failure
  ## removes the part file and says so. The destination name is never touched.
  let into = sink
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "writing"
    {.cast(gcsafe).}:
      writeOutput(ctx, file, source, dest, opts, edits, openPaths, into,
        proc (done, total: int): bool {.gcsafe.} = ctx.progress(done, total), signature)
