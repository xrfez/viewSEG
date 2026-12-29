## An open file and what the viewer keeps of it.
##
## A `Session` is made on a job thread (`filejobs.openSession`), moved to the
## UI thread through the inbox, and kept by `AppState`, which gives it a
## `SessionId` and the survey-wide number of its first trace. Its fields do not
## change after that, apart from the file being closed, its records'
## check against a loaded relation file (`setChecks`) and the revision of
## its keys after a join (`setKeysRevision`). What the Headers window's
## Summary and File headers tabs show of the file (`facts`, `core/headers`)
## is read with it, on the same thread.
##
## Trace ids are survey-wide: `base + index`. Bases are never reused, so an id
## kept by a view never names a trace of a file opened later.
##
## A session derived from a file on disk (a correlated record) keeps that
## file's path in `origin` and a virtual key in `path`, set by `asDerived`
## before it is adopted. The key is `correlatedPath` of the file on disk and a number of
## its own (`freshDerivedKey`), not a path any file system can name; `diskOf` takes it back.
## Readers and jobs still hold, read and close by `path`. `diskPath` is the
## file on disk.
##
## A correlated view is derived the same way, and does not own a second file.
## `asCorrelatedView` keeps the raw session open and shares one `CorrelateView`.
## `file` and `filePtr` are that raw file. `facts` report the listen time
## (sample count, interval and trace length). The record length stays the raw
## header's. Header rows of the binary and general header are marked stored;
## their values stay the raw file's, including its stored sample count. `close`
## of the view does not close the raw file. `close` of the raw file is refused
## while a view of it exists: close the view first, as a derived view is closed
## before its origin.

import std/[atomics, math, options, os, strutils, times]
from std/algorithm import binarySearch
import parseSEG
from ./ownstarts import takeOwnStarts
from ./unknownstart import takeStarts
from ./vendormaps import currentVendors
import correlateview, filesystem, headers, sigtypes, stationmoves
import records as recordTypes
from surveyunit import SurveyUnit, suNotGiven

export headers, recordTypes, sigtypes

type
  SessionId* = distinct int
    ## Names an open file; never reused. `NoSession` (0) names none.

  ViewHold = object
    ## One correlated view's count against the raw session it reads. Destroying
    ## the view drops the count, so the raw file can be closed afterwards.
    raw: Session
    released: bool

  FileCrs* = object
    ## What a file's headers say of its coordinates, read on the open job (a
    ## file on a network drive may hang a read: never on the UI thread).
    units*: CoordinateUnits
      ## parseSEG's `summary.coordinateUnits`
    format*: CrsTextFormat
      ## the format of `text`; `ctNone` when the file gives none
    text*: string
      ## its coordinate reference system, as stored (`crsText`)
    epsg*: int
      ## the EPSG code of the coordinate reference system the headers state; 0 when they
      ## state none (a datum or projection alone gives no code)
    name*: string
      ## the name that system is given in the headers; "" when none
    others*: seq[int]
      ## the EPSG codes of the other systems the headers state (the other stanzas of the
      ## coordinate reference system text, before or after), each read by the library;
      ## `epsg` is not in it
    measurement*: int16
      ## the binary header's measurement system (SEG-Y): 1 metres, 2 feet,
      ## 0 not given; the unit trace offsets are in
    lengthUnit*: string
      ## the unit of length that CRS names for its grid (parseSEG's
      ## `parseCrsText`: its projection's parameters, "US survey foot",
      ## "metre"), as written; "" when it names none

  OpenKind* = enum
    ## What an open session was made as (`openKind`). A reader that must treat each its own
    ## way takes them in a `case` without an `else`, so a new one is decided there.
    okFile ## a file on disk
    okSignature ## a vibrator controller's signature file, decoded in memory
    okGather ## a receiver or CMP gather, made in memory from other files' traces
    okCorrelatedView ## a raw file seen correlated, on demand
    okCorrelatedCopy ## a correlated copy of a raw file, held in memory

  DiskVersion = object
    id: typeof(default(FileInfo).id)
    size: int64
    lastWriteTime, creationTime: Time

  Session* {.acyclic.} = ref object
    ## An open seismic file. A `ref`, so that workers can hold a stable
    ## `ptr SeismicFile` into it (docs/architecture.md, "Threads"); only the
    ## UI thread holds the `ref` itself once it is adopted.
    id: SessionId
    base: int
    path: string
    origin: string
      ## the path of the file this session was derived from; empty for a file on disk
    file: SeismicFile
    unknownStarts: seq[int]
    ownStarts: seq[int] ## the traces `hasOwnStart` names, ascending
    gathers: seq[Gather]
    records: seq[RecordRow]
    columns: set[RecordColumn]
    size: int64 ## the file's size when it was opened; -1 when not known
    modified: Time ## its modification time just before it was opened
    openVersion: Option[DiskVersion]
    traceOrigin: SessionId ## the raw session that supplied this trace order
    checkedAgainst: string ## the relation file its records were checked against; "" none
    checkNote: string ## why its records are not checked ("" when they are, or nothing says)
    crs: FileCrs ## what its headers say of its coordinates
    facts: FileFacts ## its summary and file headers, for the Headers window
    keysRevision: int
      ## its keys' revision (parseSEG's `keysRevision`) as the UI thread knows it
    leapRead: int
      ## the leap-table generation the keys were read under; -1 when it changed
      ## during the read, so the post queues a re-read
    vendorRead: int
    zeroKept: int
      ## traces with field record number 0 kept with the record before them
    signature: SignatureFacts
      ## a vibrator controller's signature file decoded in memory: what is known of it beyond
      ## the SEG-Y (`kind` `sgNone` for any other file)
    view: CorrelateView
      ## the shared correlated view; empty when this session is not one
    listenSamples: int
      ## listen-time samples; 0 when this session is not a correlated view
    listenDtMs: float64
      ## listen-time sample interval, ms; 0 when this session is not one
    originSession: Session
      ## the raw session a correlated view reads; nil otherwise
    openViews: Atomic[int]
      ## correlated views that still read this raw file; raised when a view
      ## is opened and lowered when that view is closed or destroyed, which
      ## may be another thread
    hold: ViewHold
      ## this view's count in the raw session's `openViews`
    gatherTitle: string
      ## Title of a receiver or CMP gather (`asGathered`), empty otherwise.
    cmpGather: bool
    gatherPaths: seq[string]
      ## Source files of a receiver or CMP gather, each once.
    gatherFile: seq[int32]
      ## Index in `gatherPaths` of each receiver or CMP gather trace's source file.
    gatherTrace: seq[int32]
      ## Source trace number for each trace of a receiver or CMP gather.
    gatherSpans: seq[Slice[float64]] # original sample times in ms, in gather order
    gatherPositions: SurveyUnit ## `gatherPositionUnit`
    gatherLeft: seq[int]
      ## Receiver traces excluded from picking by offset unit. Empty for CMP gathers.
    gatherBases: seq[ReceiverBase] ## `gatherMoved`
    gatherScale: seq[float64] ## `gatherOffsetScale`

proc `=destroy`(h: ViewHold)
proc `=wasMoved`(h: var ViewHold)
proc `=copy`(dest: var ViewHold; src: ViewHold) {.error.}
proc `=dup`(src: ViewHold): ViewHold {.error.}

proc `=wasMoved`(h: var ViewHold) =
  ## The count stays with the hold that was moved to. The source must not
  ## drop it when it is destroyed.
  h.released = true
  h.raw = nil

proc dropOpenView(raw: Session) =
  ## One view stopped reading `raw`. A count already at zero is put back,
  ## so a second drop cannot drive it negative.
  if raw.isNil: return
  let prev = raw.openViews.fetchSub(1, moAcquireRelease)
  if prev <= 0:
    discard raw.openViews.fetchAdd(1, moRelease)

proc `=destroy`(h: ViewHold) =
  ## Drops the count when the view is discarded without `close`.
  if not h.released: dropOpenView(h.raw)
  `=destroy`(h.raw)

template releaseHold(h: var ViewHold) =
  if not h.released:
    dropOpenView(h.raw)
    h.released = true
    h.raw = nil

const NoSession* = SessionId(0)

const CorrelateSuffix = "correlated\0"
  ## Ends a derived session's path. No file system allows a name to end in
  ## NUL, so the key cannot be a real path. The word sits before the NUL, so
  ## a C string of the key does not name the file on disk.

func correlatedPath*(raw: string): string {.inline.} =
  ## The virtual key of a session derived from the file at `raw`: stable for
  ## that file, and not a path any file system can name. Built here only.
  raw & CorrelateSuffix

var derivedKeys: Atomic[int]

proc freshDerivedKey*(raw: string): string =
  ## The virtual key of one session derived from the file at `raw`: `correlatedPath` and a
  ## number no other derived session of the run has. A view that replaces another of the
  ## same file has a key of its own, so what is held or closed under the old key does not
  ## wait for the new one.
  correlatedPath(raw) & $(derivedKeys.fetchAdd(1, moRelaxed) + 1)

func diskOf*(path: string): string =
  ## The file on disk a path names. A derived session's virtual key (the suffix and the
  ## digits of its number) is stripped; any other path is returned as given.
  var j = path.len
  while j > 0 and path[j - 1] in {'0' .. '9'}: dec j
  let n = CorrelateSuffix.len
  var key = j >= n
  for k in 0 ..< n:
    if key and path[j - n + k] != CorrelateSuffix[k]: key = false
  if key: path[0 ..< j - n]
  else: path

func `==`*(a, b: SessionId): bool {.borrow.}
func `$`*(id: SessionId): string = "file " & $int(id)

func lengthUnitOf*(c: CoordinateReference): string =
  ## The unit of length a CRS's projection gives its grid parameters in (the
  ## false easting and northing, as a rule: "US survey foot", "metre"), as
  ## written; "" when no parameter names one. Angles and scale factors are
  ## passed by.
  for p in c.projection.parameters:
    let u = p.unit.strip
    let low = u.toLowerAscii
    if u.len > 0 and "degree" notin low and "radian" notin low and "grad" notin low and
        "unity" notin low and "second" notin low and "minute" notin low and
        low notin ["dms", "deg", "°", "1"]:
      return u

proc keepZeroRecords(f: SeismicFile; gathers: var seq[Gather]): int =
  ## A SEG-Y file gathered by field record number: a run of traces whose field record number
  ## is 0 (not a number: "not set") that directly follows a record of another number joins
  ## that record, and the gather is counted again, when every trace of the run is
  ## auxiliary by its identification code (a vibrator's force trace, say) or the run's shot
  ## time equals the previous record's and is set. Otherwise it stays a record of its own,
  ## as before. Returns the traces so kept. A file whose first traces are 0, or whose every
  ## number is 0, is left as it is; so is one gathered by ensemble, receiver or offset.
  if f.kind != skSegy or f.index.keys.len != f.len or
      int(f.index.segy.binary.traceSorting) in [2, 3, 4, 6, 7, 8, 9]: return
  template k(t: int): untyped = f.index.keys[t]
  var kept: seq[Gather] = @[]
  for g in gathers:
    var joins = false
    if kept.len > 0 and k(g.traces.a).record == 0 and k(kept[^1].traces.a).record != 0:
      var allAux = true
      for t in g.traces:
        if k(t).status != tsAuxiliary:
          allAux = false
          break
      let (now, before) = (k(g.traces.a).time, k(kept[^1].traces.a).time)
      joins = allAux or (now == before and not now.isNaN and now != 0)
    if joins:
      result += g.traces.len
      kept[^1] = f.index.classify(kept[^1].traces.a .. g.traces.b)
    else: kept.add g
  if result > 0: gathers = kept

proc recordsOf*(f: SeismicFile): tuple[gathers: seq[Gather]; records: seq[RecordRow]] =
  ## The gathers a session of `f` holds and their record rows, the same as
  ## `newSession` finds them. Reads the index only, so call it where the file is held.
  result.gathers = f.gathers
  discard keepZeroRecords(f, result.gathers)
  result.records = recordRows(f, result.gathers)

proc otherCodes(text: string; main: int): seq[int] =
  ## The EPSG codes the stanzas of a coordinate reference system text state besides `main`:
  ## the library reads each stanza (the text cut at its `((` lines) on its own, as it reads
  ## the whole text for `main`. P1/11 records are one system: none.
  result = @[]
  if "HC,1," notin text:
    var parts: seq[string] = @[]
    var cur = ""
    for line in text.splitLines:
      if line.strip.startsWith("(("):
        parts.add cur
        cur = ""
      cur.add line & "\n"
    parts.add cur
    if parts.len > 1:
      for part in parts:
        let code = parseCrsText(part).epsg
        if code > 0 and code != main and code notin result: result.add code

proc newSession*(path: string; file: sink SeismicFile; size = -1'i64;
    modified = Time(); choice = OpenChoice(); signature = SignatureFacts();
    progress: Progress = nil): Session =
  ## A session for `file`, opened from `path`, with its gathers and the
  ## record list's rows, its coordinates and what the Headers window shows of
  ## it (`facts`, with how it was opened with `choice`); `size` and
  ## `modified` are the file's as it was opened. On
  ## the thread that opened the file: the file's own headers are read from
  ## its map here (`fs.mappedRead`), so a drive that does not answer holds
  ## this thread, never the UI's, and one that fails leaves them unread, said
  ## in `facts.problems`. A signature file (`signature.kind` not `sgNone`) is decoded in
  ## memory: `path` is still the user's file, `size` and `modified` its own, and the
  ## memory file's bytes are not mapped from `path`.
  ## Builds missing keys, uses zero for unknown delays, and applies vendor clocks to
  ## continuous SEG-D receiver gathers. Save the index cache first to retain header keys.
  ## A failed clock read leaves the header times in place and adds a problem to the facts.
  ## `progress` follows the read of those clocks, in traces; when it returns false,
  ## `SegCancelledError` is raised.
  result = Session(path: path, file: file, size: size, modified: modified, signature: signature)
  result.unknownStarts = result.file.takeStarts()
  var starts = result.file.takeOwnStarts(currentVendors(), progress)
  if starts.problem.len > 0: result.facts.problems.add starts.problem
  result.ownStarts = move starts.traces
  result.gathers = result.file.gathers
  result.zeroKept = keepZeroRecords(result.file, result.gathers)
  result.records = recordRows(result.file, result.gathers)
  var anySeismic = false
  for r in result.records:
    if r.seismic > 0: anySeismic = true
  if result.records.len > 0 and not anySeismic:
    # The header's count of data traces per ensemble names seismic traces; a file of
    # auxiliary traces only has none to miss.
    for r in result.records.mitems: r.declared = -1
  result.columns = columnsOf(result.records)
  var readable = true
  try:
    # A file already in memory has no map: asking about `path` would hand a
    # virtual key to the file system when this session is derived.
    if signature.kind == sgNone and not result.file.inMemory:
      fs.mappedRead(path, headers = true)
  except OSError as e:
    readable = false
    var msg = e.msg # its first line: the system's words
    let cut = msg.find('\n')
    if cut >= 0: msg.setLen cut
    result.facts.problems.add "the file's headers cannot be read now (" & msg & "): its " &
      "drive went away or fails; open the file again once it answers"
  result.keysRevision = result.file.keysRevision
  try:
    let sum = result.file.summary
    result.crs = FileCrs(units: sum.coordinateUnits, format: sum.crsFormat,
      measurement: result.file.index.segy.binary.measurementSystem)
    if readable and sum.crsFormat != ctNone:
      result.crs.text = result.file.crsText
      let stated = result.file.crs
      result.crs.lengthUnit = lengthUnitOf(stated)
      result.crs.epsg = stated.epsg
      result.crs.name = stated.name
      result.crs.others = otherCodes(result.crs.text, stated.epsg)
  except CatchableError:
    discard # a file whose summary cannot be made says nothing of its coordinates
  var problems = move result.facts.problems
  result.facts = fileFacts(result.file, headers = readable)
  problems.add result.facts.problems
  result.facts.problems = move problems
  if readable: result.facts.opened = openFacts(result.file, choice, size)
  else: result.facts.opened = OpenFacts(choice: choice, kind: result.file.kind,
    detected: result.file.kind)

proc asDerived*(s: Session) =
  ## Records `s.path` as the file this session was derived from and retargets
  ## `path` to `correlatedPath` of that file. Call after `newSession`, which
  ## reads the file on disk under the path it was given. A session that
  ## already has an origin is left as it is.
  if s.origin.len > 0: return
  s.origin = s.path
  s.path = freshDerivedKey(s.origin)

proc freshGatherKey*(title: string): string =
  ## Unique virtual key for a receiver or CMP gather. The title, a NUL and a sequence number
  ## keep its edits separate from those of files on disk and other derived sessions.
  title & "\0gathered" & $(derivedKeys.fetchAdd(1, moRelaxed) + 1)

proc asGathered*(s: Session; title: string; sources: seq[string]; fileOf: seq[int32];
    traceOf: seq[int32] = @[]; unitOff: seq[int] = @[]; moved: seq[ReceiverBase] = @[];
    offsetScale: seq[float64] = @[]; spans: seq[Slice[float64]] = @[]; positionUnit = suNotGiven) =
  ## Marks `s`, made under `freshGatherKey(title)`, as a receiver or CMP gather.
  ## Its origin is its own key. It has no file on disk.
  ## `positionUnit` keeps the receiver survey unit after the joined file closes.
  ## `sources` are the files its traces were read from and `fileOf` holds, per trace, the
  ## index in `sources` of its file, and `traceOf` (when given) its trace number there.
  ## `spans` gives each source trace's first and last sample times in ms. Omit only
  ## when all traces retain their original time axes and lengths.
  ## `moved` are the receiver fields station moves had replaced when it was made
  ## (`gatherMoved`), `offsetScale` what `applyFileMoves` takes (`gatherOffsetScale`).
  assert fileOf.len == s.file.len, "a source file is named for each trace"
  assert traceOf.len == 0 or traceOf.len == fileOf.len, "a source trace for each trace"
  assert spans.len == 0 or spans.len == fileOf.len, "a source sample span for each trace"
  s.origin = s.path
  s.gatherTitle = title
  s.gatherPaths = sources
  s.gatherFile = fileOf
  s.gatherTrace = traceOf
  s.gatherSpans = spans
  s.gatherPositions = positionUnit
  s.gatherLeft = unitOff
  s.gatherBases = moved
  s.gatherScale = offsetScale

proc markCmpGather*(s: Session) =
  ## Identifies an assembled gather session as a CMP bin.
  s.cmpGather = true

proc markStoredHeaders(facts: var FileFacts) =
  ## Binary and general-header rows are the raw file's. `facts.rows` groups
  ## them by `blockName` (`binary`, `gh1`, ...). Their descriptions say stored,
  ## so a listen count is not read as the stored sample count. SEG-D general
  ## headers are per record and are not in `facts.rows`; the summary's record
  ## length is that header fact.
  for row in facts.rows.mitems:
    if (row.blockName == "binary" or row.blockName.startsWith("gh")) and
        not row.description.startsWith("Stored: "):
      row.description = "Stored: " & row.description

proc applyListenFacts(facts: var FileFacts; listen: int; dtMs: float64) =
  ## Summary and channel-set sample counts become the listen time. The record
  ## length stays the raw header's. Binary and general-header rows are marked
  ## stored; their values are left as the raw file stored them.
  let us = dtMs * 1000.0
  facts.summary.samplesPerTrace = listen
  facts.summary.sampleIntervalUs = us
  for c in facts.channelSets.mitems:
    c.samplesPerTrace = listen
    c.sampleIntervalUs = us
    if c.startTimeMs.isNaN: c.endTimeMs = float64(listen) * dtMs
    else: c.endTimeMs = c.startTimeMs + float64(listen) * dtMs
  markStoredHeaders(facts)

proc viewReady(view: CorrelateView): bool =
  view.listenSamples > 0 and view.dtMs > 0 and not view.dtMs.isNaN and view.dtMs != Inf

proc asCorrelatedView*(raw: Session; view: CorrelateView): Session =
  ## A derived session that is `raw`'s file seen at `view`'s listen time.
  ## The raw file stays open: this session does not own a copy of it, and
  ## `file` / `filePtr` are that file. `facts` report the listen sample count,
  ## interval and trace length. The record length stays the raw header's.
  ## Binary and general-header rows are marked stored; their values stay
  ## `raw`'s, including the stored sample count. Raises `ValueError` when `raw`
  ## is closed, is itself a view, or `view` was not built.
  if raw.isNil or not raw.file.isOpen:
    raise newException(ValueError, "the file is not open.")
  if not raw.view.isNil:
    raise newException(ValueError, "a correlated view is not a raw file.")
  if not viewReady(view):
    raise newException(ValueError, "the correlated view was not built.")
  let onDisk = if raw.origin.len > 0: raw.origin else: raw.path
  if view.path.len > 0 and view.path != raw.path and view.path != onDisk:
    raise newException(ValueError, "the correlated view is of another file.")
  result = Session(path: freshDerivedKey(onDisk), origin: onDisk,
    gathers: raw.gathers, records: raw.records, columns: raw.columns,
    size: raw.size, modified: raw.modified, checkedAgainst: raw.checkedAgainst,
    crs: raw.crs, facts: raw.facts, keysRevision: raw.keysRevision,
    leapRead: raw.leapRead, zeroKept: raw.zeroKept, signature: raw.signature,
    listenSamples: view.listenSamples, listenDtMs: view.dtMs, originSession: raw)
  result.view = view
  discard raw.openViews.fetchAdd(1, moRelease)
  result.hold.raw = raw
  applyListenFacts(result.facts, view.listenSamples, view.dtMs)

proc dropView(s: Session) =
  releaseHold(s.hold)
  s.view = CorrelateView()
  s.originSession = nil
  s.listenSamples = 0
  s.listenDtMs = 0

proc close*(s: Session): bool =
  ## Closes `s`. A correlated view drops its hold and does not close the raw
  ## file. A raw file that still has a view is left open (false): close the
  ## view first. Idempotent. A nil session is already closed.
  if s.isNil: return true
  if not s.view.isNil:
    dropView(s)
    return true
  if s.openViews.load(moAcquire) > 0: return false
  if s.file.isOpen: s.file.close()
  true

proc register*(s: Session; id: SessionId; base: int) =
  ## Gives `s` its id and the survey-wide id of its first trace (`AppState`
  ## does this when it adopts the session).
  s.id = id
  s.base = base

func version(info: FileInfo): DiskVersion =
  DiskVersion(id: info.id, size: info.size, lastWriteTime: info.lastWriteTime,
    creationTime: info.creationTime)

proc noteOpenVersion*(s: Session; before, after: FileInfo) =
  ## Records the disk version when the two looks around the index read agree.
  let opened = before.version
  if opened == after.version: s.openVersion = some(opened)

func sameOpenVersion*(a, b: Session): bool =
  ## Whether both index reads saw the same disk version and trace format.
  a.openVersion.isSome and a.openVersion == b.openVersion and a.file.kind == b.file.kind

func traceOrigin*(s: Session): SessionId {.inline.} =
  ## The raw session that established the trace order, or this session's own id.
  if s.traceOrigin == NoSession: s.id else: s.traceOrigin

proc noteTraceOrigin*(s: Session; origin: SessionId) {.inline.} =
  ## Records the raw trace order used by a verified reopen or a derived copy.
  s.traceOrigin = origin

func signature*(s: Session): lent SignatureFacts {.inline.} = s.signature
  ## What is known of a signature file beyond its in-memory SEG-Y.
func traceNames*(s: Session): seq[string] =
  ## A signature file's name of each trace, in the file's order; empty for any other file.
  for t in s.signature.traces: result.add t.short & "\t" & t.name

func isSignature*(s: Session): bool {.inline.} = s.signature.kind != sgNone
  ## Whether the file is a vibrator controller's signature file, decoded in memory.

func id*(s: Session): SessionId {.inline.} = s.id
func base*(s: Session): int {.inline.} = s.base
  ## The survey-wide id of trace 0.
func path*(s: Session): lent string {.inline.} = s.path
func origin*(s: Session): lent string {.inline.} = s.origin
  ## The path of the file this session was derived from; empty for a file on disk.
func derived*(s: Session): bool {.inline.} = s.origin.len > 0
  ## Whether this session was derived from a file on disk.
func isCorrelatedView*(s: Session): bool {.inline.} =
  ## Whether `s` is a correlated view of a raw file that stays open.
  not s.isNil and not s.view.isNil
func correlatedView*(s: Session): CorrelateView {.inline.} =
  ## The shared view, or an empty handle when `s` is not a correlated view.
  if s.isNil: CorrelateView() else: s.view
func listenSamples*(s: Session): int {.inline.} =
  ## Listen-time samples; 0 when `s` is not a correlated view.
  if s.isNil: 0 else: s.listenSamples
func listenDtMs*(s: Session): float64 {.inline.} =
  ## Listen-time sample interval, ms; 0 when `s` is not a correlated view.
  if s.isNil: 0 else: s.listenDtMs
func diskPath*(s: Session): string {.inline.} =
  ## The file on disk: the origin when this session was derived from one,
  ## otherwise its path.
  if s.origin.len > 0: s.origin else: s.path
func gathered*(s: Session): bool {.inline.} = not s.isNil and s.gatherTitle.len > 0
  ## Whether `s` is a receiver or CMP gather made in memory from source files' traces.
func isCmpGather*(s: Session): bool {.inline.} =
  ## Whether the open session `s` is a CMP gather.
  s.cmpGather

func openKind*(s: Session): OpenKind =
  ## What the open session `s` was made as.
  if s.gathered: okGather
  elif s.isSignature: okSignature
  elif s.isCorrelatedView: okCorrelatedView
  elif s.derived: okCorrelatedCopy
  else: okFile

func gatherSource*(s: Session; trace: int): string =
  ## Source file path for trace `trace` of a receiver or CMP gather.
  ## Empty for another session or an out-of-range trace.
  if s.gathered and trace in 0 ..< s.gatherFile.len: s.gatherPaths[s.gatherFile[trace]]
  else: ""
func gatherSourceIndex*(s: Session; trace: int): int =
  ## Index in `gatherSources` for trace `trace` of a receiver or CMP gather.
  ## Returns -1 for another session or an out-of-range trace.
  if s.gathered and trace in 0 ..< s.gatherFile.len: int(s.gatherFile[trace]) else: -1
func gatherSourceTrace*(s: Session; trace: int): int =
  ## Source trace index for trace `trace` of a receiver or CMP gather.
  ## Returns -1 for another session, an out-of-range trace or an unknown index.
  if s.gathered and trace in 0 ..< s.gatherTrace.len: int(s.gatherTrace[trace]) else: -1
func sourceSpan*(s: Session; trace: Natural): Slice[float64] =
  ## First through last sample in file time (ms) for a valid session trace index.
  ## Receiver and CMP gathers keep source times even for padded, cut or shifted samples.
  if s.gatherSpans.len > 0:
    return s.gatherSpans[trace]
  let key = s.file.index.keys[trace]
  let samples = int(s.file.index.entries[trace].numSamples)
  result = key.t0Ms .. key.t0Ms + float64(samples - 1) * (key.intervalUs / 1000)

func gatherPositionUnit*(s: Session): SurveyUnit {.inline.} =
  ## Unit of the survey positions when the receiver gather was made, including angles.
  s.gatherPositions

func gatherUnitOff*(s: Session): lent seq[int] {.inline.} = s.gatherLeft
  ## Receiver gather traces excluded from picking because their offsets are angular or
  ## cannot be converted to the gather's unit. Empty for CMP gathers.
func gatherMoved*(s: Session): lent seq[ReceiverBase] {.inline.} = s.gatherBases
  ## Receiver fields before station moves, in receiver or CMP gather order.
func gatherOffsetScale*(s: Session): lent seq[float64] {.inline.} = s.gatherScale
  ## Per-trace factor for converting a distance from coordinates to the gather's unit.
  ## One for CMP gathers, variable for receiver gathers, empty for other sessions.
func findsFirstBreaks*(s: Session): bool {.inline.} =
  ## Whether the overlay can pick this file, receiver or CMP gather, or correlated view.
  not s.derived or s.gathered or s.isCorrelatedView
func gatherSources*(s: Session): lent seq[string] {.inline.} = s.gatherPaths
  ## Source files of a receiver or CMP gather, each once. Empty for other sessions.
func name*(s: Session): string =
  ## File name on disk or the title of a receiver or CMP gather, for messages and titles.
  if s.gatherTitle.len > 0: s.gatherTitle else: s.diskPath.extractFilename
func file*(s: Session): lent SeismicFile {.inline.} =
  ## The open file. A correlated view's is the raw session's, not a copy.
  if not s.originSession.isNil: return s.originSession.file
  s.file

func unknownIndices*(s: Session): lent seq[int] {.inline.} =
  ## Zero-based file indices of the traces `startUnknown` names, in file order.
  if s.originSession.isNil: result = s.unknownStarts
  else: result = s.originSession.unknownStarts

proc unknownIndicesPtr*(s: Session): ptr seq[int] {.inline.} =
  ## Borrows the immutable indices for a worker. Keep the session alive and its
  ## file held until the worker returns, just as for `filePtr`.
  addr s.unknownIndices

proc carryUnknownStarts*(s: Session; traces: sink seq[int]) =
  ## Names the traces of `s`, a session made from the traces of others, whose source trace
  ## had an unknown start delay: zero-based indices in `s`, ascending. They replace what
  ## `newSession` found, since the keys it was given already hold the time used instead.
  s.unknownStarts = traces

func ownIndices(s: Session): lent seq[int] {.inline.} =
  let raw = if s.originSession.isNil: s else: s.originSession
  raw.ownStarts

proc ownIndicesPtr*(s: Session): ptr seq[int] {.inline.} =
  ## Borrows the ascending trace indices used by `hasOwnStart`. Keep the session alive
  ## and its file held until the worker returns, as for `filePtr`.
  addr s.ownIndices

func hasOwnStart*(s: Session; trace: int): bool =
  ## Whether the time of zero-based file trace `trace` is that trace's own start (a continuous
  ## record), not its shot's. False outside the file, and where the start was not read. A
  ## correlated view uses the raw file's indices. A correlated copy carries its own copy of
  ## the source indices.
  s.ownIndices.binarySearch(trace) >= 0

proc carryOwnStarts*(s: Session; traces: sink seq[int]) =
  ## Sets the zero-based indices used by `hasOwnStart`, in ascending order. Call before
  ## publishing the session to readers.
  s.ownStarts = traces

func unknownStartCount*(s: Session): int {.inline.} =
  ## Number of traces whose unknown start delay was taken as zero.
  s.unknownIndices.len

func startUnknown*(s: Session; trace: int): bool {.inline.} =
  ## Whether zero-based file trace `trace` had an unknown start delay.
  ## Returns false outside the file. A correlated view uses the raw file's indices; a
  ## receiver gather, a CMP gather and a correlated copy answer for the trace each was made
  ## from.
  s.unknownIndices.binarySearch(trace) >= 0

func zeroKept*(s: Session): int {.inline.} = s.zeroKept
  ## Traces with field record number 0 that were kept with the record before them.
func gathers*(s: Session): lent seq[Gather] {.inline.} = s.gathers
func noSeismic*(s: Session): bool =
  ## Whether the file holds traces but no seismic one (all are auxiliary).
  if s.records.len == 0: return false
  for r in s.records:
    if r.seismic > 0: return false
  true

func records*(s: Session): lent seq[RecordRow] {.inline.} = s.records
  ## One row per gather, for the record list.
func recordColumns*(s: Session): set[RecordColumn] {.inline.} = s.columns
  ## The record list's columns some row has a value for.
func crs*(s: Session): lent FileCrs {.inline.} = s.crs
  ## What the file's headers say of its coordinates: units and CRS text.
func facts*(s: Session): lent FileFacts {.inline.} = s.facts
  ## What the Headers window shows of the file: its summary and file headers.
func domainOf*(s: Session; gather: int): RelationDomain =
  ## The relation domain gather `gather` is checked in: `rdReceiver` (O records,
  ## by its receiver station) for a receiver gather, else `rdSource` (a shot's
  ## X record, by its source station). Told from the gather's stations, not
  ## from its kind alone: a time sliced receiver gather (one receiver, one shot)
  ## is a receiver's.
  if gather in 0 ..< s.records.len and s.records[gather].side == sdReceiver: rdReceiver
  else: rdSource

func checkNote*(s: Session): lent string {.inline.} = s.checkNote
  ## Why the records are not checked, when something says ("" for none).

proc setCheckNote*(s: Session; note: string) =
  ## Says why the records are not checked; `setChecks` clears it.
  s.checkNote = note

func checkedAgainst*(s: Session): lent string {.inline.} = s.checkedAgainst
  ## The relation file the records' planned stations come from; "" for none.
func vendorRead*(s: Session): int {.inline.} = s.vendorRead
  ## The vendor change number when the read started, or -1 if already stale on arrival.
proc noteVendorRead*(s: Session; change: int) {.inline.} =
  ## Records the open's vendor change number before the session is adopted or kept prepared.
  s.vendorRead = change
func leapRead*(s: Session): int {.inline.} = s.leapRead
  ## The leap-table generation the keys were read under; -1 when it changed
  ## during the read.

proc noteLeapRead*(s: Session; gen: int) =
  ## Records the generation `openSession` saw while it read the keys.
  s.leapRead = gen

func keysRevision*(s: Session): int {.inline.} =
  ## The revision of the file's keys (parseSEG's `keysRevision`) when it was
  ## opened, or after the join that changed them last: what a layer or a
  ## check made from the keys is compared with. Kept here, so the UI thread
  ## never reads the file's own, which a join's step changes on its job. A
  ## correlated view has its raw file's keys, and so their revision.
  if s.originSession.isNil: s.keysRevision else: s.originSession.keysRevision

proc setKeysRevision*(s: Session; revision: int) =
  ## A join changed the file's keys: their revision is now `revision`. Those of a
  ## correlated view are its raw file's.
  if s.originSession.isNil: s.keysRevision = revision
  else: s.originSession.keysRevision = revision

proc setChecks*(s: Session; against: string; planned, missing: openArray[int];
    unlisted: openArray[int] = []; duplicates: openArray[int] = []) =
  ## The records checked against relation file `against` (its name): per
  ## gather, the stations planned, those with no trace, the traces at
  ## stations the plan does not list and the stations recorded twice (-1 for
  ## a record the file does not plan; `unlisted` and `duplicates` may be
  ## empty: not counted). An `against` of "" clears the check. Lists of
  ## another length than the records change nothing.
  s.checkNote = ""
  if against.len == 0:
    s.checkedAgainst = ""
    for r in s.records.mitems:
      (r.planned, r.plannedMissing, r.unlisted, r.duplicates) = (-1, -1, -1, -1)
  elif planned.len == s.records.len and missing.len == s.records.len:
    s.checkedAgainst = against
    for i, r in s.records.mpairs:
      (r.planned, r.plannedMissing) = (planned[i], missing[i])
      r.unlisted = if unlisted.len == s.records.len: unlisted[i] else: -1
      r.duplicates = if duplicates.len == s.records.len: duplicates[i] else: -1

func len*(s: Session): int {.inline.} =
  ## The number of traces.
  if s.originSession.isNil: s.file.len else: s.originSession.file.len
func size*(s: Session): int64 {.inline.} = s.size
  ## The file's size in bytes once it was open; -1 when not known.
func modified*(s: Session): Time {.inline.} = s.modified
  ## The file's modification time just before it was opened: a file changed during
  ## its open has another.

func traceIds*(s: Session): Slice[int] {.inline.} =
  ## The survey-wide ids of the file's traces.
  s.base ..< s.base + s.len

func contains*(s: Session; trace: int): bool {.inline.} =
  ## Whether survey-wide trace id `trace` is one of this file's.
  trace in s.traceIds

proc filePtr*(s: Session): ptr SeismicFile {.inline.} =
  ## The file, for a worker that reads it while the UI thread keeps the
  ## session (and closes it only once no job uses it). A correlated view's
  ## pointer is the raw session's file, which that view keeps alive.
  if s.originSession.isNil: addr s.file else: addr s.originSession.file
