## First-break verdicts and hand picks kept in the project's records database
## (`records/pickstore`), as `state` wires them:
##
## - `verdict` takes an agent's `pick verdict` on one trace of the record a panel shows
##   (`MarkTarget`). The program fills in its own numbers from the panel's live picks: the
##   pick judged (`algorithmMs`), the model's time (`modelMs`), the residual of the override
##   (when one is given, else of the pick judged) against the model, the basis (`basisOf`)
##   and the time of the mark. A refused verdict sends nothing; its reason is returned.
## - `keep` submits a batch of hand picks or removals for one content. Verdicts and
##   hand-pick changes wait by path for a new file's content. `writesOut` lists pending
##   changes until the database answers. Removing a hand pick leaves the verdict. A second
##   verdict on a source file trace replaces the first, including across a receiver gather
##   and the shot record. Both use the picks of the panel where the verdict was given.
## - A change lost while waiting for content, or a failed write, is said once in Messages.
##   A database switch reports unconfirmed writes and stops tracking them.
## - Stored marks are read for confirmed contents shown with the overlay on, including the
##   sources of receiver gathers. Reads share one cache per content. Each shown gather
##   also keeps its rows in gather trace order. New source bindings and completed reads
##   renew the affected snapshots. The last completed snapshot stays visible during a
##   refresh; after a write it is `pmReading` until then. A failed read is
##   asked again once before its reason is kept. Replacement answers need a fresh snapshot.
##   `waitsOn` matches outstanding writes by content and file trace.

import std/[algorithm, math, options, os, sets, strutils, tables]
from std/unicode import runeSubStr
from ../stationmoves import cleanNote
import ../[breakmodel, command, edits, firstbreaks, log, panels, session]
import ../records/[pickstore, queries, storeprotocol, storethread]

type
  FileStanding* = enum
    ## How far the file a panel shows is known in the records database.
    fsConfirmed   ## its content is a remembered one: a verdict can be kept on it
    fsNew         ## the verdict waits while the file's content is made
    fsIdentifying ## it is being read, looked up or checked
    fsSession     ## nothing is remembered in this run

  MarkTarget* = object
    ## What a verdict is about, as `state` finds it for the panel a command names
    ## (`markTarget`).
    project: bool ## a project is open
    store: StoreId ## the project's own records database, NoStore when it is not active
    storeState: StoreState ## where it stands
    storeWhy: string ## why it could not be opened
    panel: PanelId ## the panel the command names
    panelFound: bool ## there is such a panel
    file: Session ## the file of the record it shows; nil for none
    source: string ## the source path for a gather, optional for a shot record
    sourceTrace: int ## the trace there, -1 for a shot record
    sourceWhy: string ## why the source could not be resolved
    standing: FileStanding ## how far that file is known in the records database
    content: ContentId ## its content, with `fsConfirmed`
    overlay: bool ## the panel's first-break overlay is on
    made: bool ## the record's first breaks are made, being made or failed
    breaks: FirstBreaks ## the panel's picks as its overlay shows them

  HandedMark = object
    ## A write handed to the records database and not answered.
    id: RequestId
    label: string
    content: ContentId
    fileTrace: int ## the zero-based trace in that content, -1 for the user's write
    count: int     ## number of changes in a hand-pick write

  PendingMark = object
    label: string
    mark: PickMark

  HandBatch* = object
    ## Hand picks and removals for one source content.
    marks: seq[PickMark]
    removed: seq[int64]
    sources: seq[LookupItem]

  PendingFile = object
    request: RequestId ## the make that must bind the file before any mark is written
    key: string        ## the file group in a make shared by several groups
    marks: seq[PendingMark]
    hand: seq[HandBatch]
    handLabel: string

  PickStanding* = enum ## Whether the shown record or gather has a completed marks read.
    pmReading          ## a read is due or in flight
    pmReady            ## `rows` holds the last completed read, including during a refresh
    pmWhyNot           ## the marks cannot be shown: `whyNot` says why

  MarkStale* = enum   ## How a stored mark compares with the shown picks.
    msCurrent         ## The basis and live pick match.
    msBasisChanged    ## The picker inputs differ, including a possible change of view.
    msLivePickDiffers ## The live pick differs on the same basis.

  PickMarks* = object ## Stored marks keyed to the shown record or gather trace numbers.
    standing: PickStanding
    rows: seq[PickMark]
    unknown: seq[int]
    note: string
    whyNot: string

  Replaced* = object
    ## What a verdict takes the place of, from the marks last read.
    standing: PickStanding ## `pmReady`: `mark` is known (absent when none was kept)
    mark: Option[PickMark] ## the agent's mark on that trace

  MarkRead = object
    request: RequestId
    dirty: bool
    retried: bool ## a failed read was already asked again
    snapshot: PickMarks

  GatherSnapshot = object
    session: Session
    contents: seq[ContentId]
    rows: seq[PickMark]

  GatherFollow* = object ## Inputs to the last reconciliation of shown gather marks.
    gathers: HashSet[int]
    records: HashSet[int64]
    looks, edits, remembered: int
    snapshots: Table[int, GatherSnapshot]
    byContent: Table[int64, seq[int]]
    due, changedSources: HashSet[int]

  PickState* = object       ## Pending pick changes, write answers and reads for shown contents.
    pending: OrderedTable[string, PendingFile]
    handed: seq[HandedMark] ## oldest first
    followed: GatherFollow
    readStore: StoreId
    reads: Table[int64, MarkRead]
    readRequests: Table[uint64, ContentId]

const MaxNamed = 5 ## Gather source names in the marks note before counting the rest.

let NoRows = default(seq[PickMark]) ## what `markRows` lends when nothing is cached

const BasisVersion = 3'u64
  ## changes when the basis is made from other inputs, or equal inputs give other picks

func unavailableMarks*(why: string): PickMarks =
  ## A reason why the request cannot show stored marks.
  PickMarks(standing: pmWhyNot, whyNot: why)

func standing*(marks: PickMarks): PickStanding {.inline.} =
  ## Whether the marks are being read, were read, or cannot be shown.
  marks.standing

func whyNot*(marks: PickMarks): string {.inline.} =
  ## Why the marks are unavailable; empty unless the standing is `pmWhyNot`.
  marks.whyNot

func rows*(marks: PickMarks): lent seq[PickMark] {.inline.} =
  ## Completed marks in displayed-file trace order, user before agent.
  marks.rows

func unknown*(marks: PickMarks): lent seq[int] {.inline.} =
  ## Gather trace ordinals whose marks are unavailable or still being read, in order.
  marks.unknown

func note*(marks: PickMarks): lent string {.inline.} =
  ## Names unavailable gather sources with their reasons when known.
  marks.note

func firstMark*(marks: openArray[PickMark]; trace: int): int {.inline.} =
  ## Lower bound of `trace` in marks ordered by trace ordinal.
  marks.lowerBound(int64(trace), proc (mark: PickMark; key: int64): int = cmp(mark.trace, key))

func handPickVisible*(stored: openArray[PickMark]; trace: int; edits: FileEdits;
    killed: openArray[int]): bool =
  ## Whether the sorted marks hold a hand pick for this trace and its edits keep it visible.
  result = false
  let i = stored.firstMark(trace)
  if i < stored.len:
    let mark {.cursor.} = stored[i]
    result = mark.trace == trace and mark.source == psUser and mark.pickMs.isSome and
      not edits.has(teKilled, trace) and killed.binarySearch(trace) < 0

func markedIn*(rows: openArray[PickMark]; traces: Slice[int]): int =
  ## How many of `rows` (record or gather trace order) lie in the range `traces`.
  if rows.len == 0 or traces.b < traces.a:
    result = 0
  else:
    var count = 0
    var i = rows.lowerBound(int64(traces.a), proc (mark: PickMark; key: int64): int =
      cmp(mark.trace, key))
    let last = int64(traces.b)
    while i < rows.len and rows[i].trace <= last:
      inc count
      inc i
    result = count

func known*(r: Replaced): bool {.inline.} =
  ## Whether the marks were read, so `mark` is the whole answer; `Replaced()` is not known.
  r.standing == pmReady

func mark*(r: Replaced): Option[PickMark] {.inline.} =
  ## The agent's stored mark on the trace; none when nothing is kept or it is not known.
  r.mark

func marksFor*(p: PickState; store: StoreId; content: ContentId; fresh = false): PickMarks =
  ## The visible content's last completed read or its refusal. With `fresh`, also return
  ## `pmReading` with empty rows while a refresh is due or in flight.
  if p.readStore == store and int64(content) in p.reads:
    let read {.cursor.} = p.reads[int64(content)]
    if fresh and (read.dirty or read.request != NoRequest): return PickMarks()
    result = read.snapshot

func markReadNote*(p: PickState; store: StoreId; content: ContentId; gather: Session;
    trace: int): string =
  ## Explains a gap in cached marks for a record or one trace of a followed gather.
  ## Returns empty once the source's marks are `pmReady`, also during a refresh after
  ## another program's change. After a verdict's own write they are being read again.
  result = "stored marks are being read"
  if p.readStore == store:
    var id = content
    if not gather.isNil:
      p.followed.snapshots.withValue(int(gather.id), snapshot):
        let source = gather.gatherSourceIndex(trace)
        if source in 0..<snapshot.contents.len:
          id = snapshot.contents[source]
          if id == ContentId(0) or gather.gatherSourceTrace(trace) < 0:
            id = ContentId(0)
            result = "the gather source trace is unavailable"
    p.reads.withValue(int64(id), read):
      let marks {.cursor.} = read.snapshot
      case marks.standing
      of pmReading: discard
      of pmReady: result = ""
      of pmWhyNot:
        result = if marks.whyNot.len > 0: marks.whyNot else: "the stored marks could not be read"

proc emptyMarkRows*(): lent seq[PickMark] {.inline.} =
  ## The empty list `markRows` lends when nothing is cached.
  NoRows

proc markRows*(p: PickState; store: StoreId; content: ContentId): lent seq[PickMark] =
  ## The cached completed marks of `content`, in file trace order, borrowed (no copy, for a
  ## caller that asks every frame); empty when none are cached or were read. Not `fresh`:
  ## the last snapshot stays while it is read again. A single lookup lends the stored rows
  ## when the key is present.
  result = NoRows
  if p.readStore == store:
    # The slot overload lends the rows directly from the table.
    (addr p.reads)[].withValue(int64(content), read):
      result = read[].snapshot.rows

func agentMarkAt*(p: PickState; store: StoreId; content: ContentId; trace: int;
    fresh = false): Replaced =
  ## The agent's mark on file trace `trace` in the cached content, or its read standing.
  if p.readStore == store and int64(content) in p.reads:
    let read {.cursor.} = p.reads[int64(content)]
    if fresh and (read.dirty or read.request != NoRequest): return Replaced()
    result = Replaced(standing: read.snapshot.standing)
    if result.standing == pmReady:
      for mark in read.snapshot.rows:
        if mark.trace == trace and mark.source == psAgent:
          return Replaced(standing: pmReady, mark: some(mark))

func collectGatherMarks(p: PickState; store: StoreId; s: Session; contents: seq[ContentId];
    withDetails: static[bool]; reasons = default(Table[int, string])): auto =
  assert contents.len == s.gatherSources.len
  var rows: seq[PickMark] = @[]
  when withDetails:
    var marks = PickMarks(standing: pmReady)
    var unavailableFiles: HashSet[int]
    var names: seq[string] = @[]
  for g in 0..<s.len:
    let f = s.gatherSourceIndex(g)
    let trace = s.gatherSourceTrace(g)
    let id = int64(contents[f])
    when withDetails:
      var standing = pmWhyNot
      var why = ""
    if id != 0 and trace >= 0:
      when withDetails:
        standing = pmReading
      if p.readStore == store and id in p.reads:
        let snapshot {.cursor.} = p.reads[id].snapshot
        when withDetails:
          standing = snapshot.standing
          why = snapshot.whyNot
        var i = snapshot.rows.firstMark(trace)
        while i < snapshot.rows.len and snapshot.rows[i].trace == trace:
          var mark = snapshot.rows[i]
          mark.trace = g
          rows.add mark
          inc i
    when withDetails:
      if standing != pmReady: marks.unknown.add g
      case standing
      of pmReady: discard
      of pmReading: marks.standing = pmReading
      of pmWhyNot:
        if not unavailableFiles.containsOrIncl(f) and names.len < MaxNamed:
          names.add s.gatherSources[f].extractFilename
          if why.len == 0: why = reasons.getOrDefault(f)
          if why.len > 0: names[^1].add " (" & why & ")"
  when withDetails:
    if names.len > 0:
      marks.note = "Stored marks are unknown for " & names.join(", ")
      if unavailableFiles.len > names.len:
        marks.note.add " and " & $(unavailableFiles.len - names.len) & " more"
      marks.note.add "."
    marks.rows = rows
    marks
  else:
    rows

func gatherMarks*(p: PickState; store: StoreId; s: Session; contents: seq[ContentId];
    reasons = default(Table[int, string])): PickMarks =
  ## Re-key each source's completed marks to the gather's trace ordinals. Supply a content
  ## ID per gather source, zero when unconfirmed. `reasons` maps source indices to
  ## lookup failures or advice. A failed marks read supplies its own reason.
  ## Other sources' marks remain visible while a read is pending or fails.
  collectGatherMarks(p, store, s, contents, true, reasons)

proc addGather*(inputs: var GatherFollow; s: Session; contents: sink seq[ContentId];
    changed: bool) =
  ## Remember each source binding and which gather snapshots its read will renew.
  let id = int(s.id)
  inputs.snapshots[id] = GatherSnapshot(session: s, contents: contents)
  inputs.due.incl id
  if changed: inputs.changedSources.incl id
  for content in inputs.snapshots[id].contents:
    inputs.byContent.mgetOrPut(int64(content), @[]).add id

proc gatherRows*(p: PickState; id: SessionId): lent seq[PickMark] =
  ## Borrow the last followed snapshot in gather trace order, empty before the first follow.
  result = NoRows
  (addr p.followed.snapshots)[].withValue(int(id), snapshot):
    result = snapshot[].rows

func gatherChanged*(p: PickState; id: SessionId): bool {.inline.} =
  ## Whether a source has changed since this gather read it.
  int(id) in p.followed.changedSources

proc renewGathers(p: var PickState; content: int64) =
  for id in p.followed.byContent.getOrDefault(content):
    p.followed.due.incl id

proc refresh(p: var PickState; content: int64) =
  template read: untyped = p.reads[content]
  read.dirty = true
  read.retried = false
  if read.snapshot.standing == pmWhyNot:
    read.snapshot = PickMarks()
    p.renewGathers(content)

proc changed*(p: var PickState; change: StoreChange) =
  ## Refresh visible contents named in a change from their own database.
  if p.readStore == change.store:
    for id in p.reads.keys:
      if change.overflow or ContentId(id) in change.ids: p.refresh(id)

proc reconcile[T](p: var PickState; shown: HashSet[T]) =
  # The test key counts comparisons made by membership checks.
  var hidden: seq[int64] = @[]
  for id in p.reads.keys:
    if T(id) notin shown: hidden.add id
  for id in hidden:
    p.readRequests.del(uint64(p.reads[id].request))
    p.reads.del(id)
  for id in shown:
    discard p.reads.mgetOrPut(int64(id), MarkRead(dirty: true))

proc sendDue(p: var PickState; th: StoreThread; store: StoreId) =
  for id, read in p.reads.mpairs:
    if read.dirty and read.request == NoRequest:
      read.request = th.send(picksReadRequest(store, ContentId(id)))
      read.dirty = false
      if read.request == NoRequest:
        p.renewGathers(id)
        read.snapshot = unavailableMarks("the records database's thread has stopped")
      else:
        p.readRequests[uint64(read.request)] = ContentId(id)
  # Batch answers received in one frame into one rebuild per affected gather.
  for id in p.followed.due:
    template snapshot: untyped = p.followed.snapshots[id]
    snapshot.rows = collectGatherMarks(p, store, snapshot.session, snapshot.contents, false)
  p.followed.due.clear()

func initGatherFollow*(gathers: sink HashSet[int]; records: sink HashSet[int64];
    looks, edits, remembered: int): GatherFollow =
  ## Save the visible gather session IDs, shot contents and source revisions used to reconcile.
  result = GatherFollow(gathers: gathers, records: records, looks: looks, edits: edits,
    remembered: remembered)

proc resumeGather*(p: var PickState; th: StoreThread; store: StoreId;
    gathers: HashSet[int]; records: HashSet[int64]; looks, edits, remembered: int): bool =
  ## Reuse the visible contents when the store, shown sessions and source revisions match.
  ## Refreshes and retries remain due even when no source needs resolving.
  result = p.readStore == store and p.followed.looks == looks and p.followed.edits == edits and
    p.followed.remembered == remembered and p.followed.gathers == gathers and
    p.followed.records == records
  if result: p.sendDue(th, store)

proc followMarks*(p: var PickState; th: StoreThread; store: StoreId;
    shown: HashSet[int64]; inputs: sink GatherFollow = GatherFollow()) =
  ## Keep only the confirmed contents still shown, and send each due read once.
  ## For gathers, supply the inputs that produced `shown` for the next `resumeGather`.
  if p.readStore != store:
    p.reads.clear()
    p.readRequests.clear()
    p.readStore = store
  p.followed = inputs
  p.reconcile(shown)
  p.sendDue(th, store)

when defined(testPickCount):
  var requestComparisons {.threadvar.}: int

  func `==`(a, b: RequestId): bool =
    {.cast(noSideEffect).}:
      inc requestComparisons
    result = uint64(a) == uint64(b)

func readContent*(p: PickState; ans: Answer): ContentId =
  ## The content whose outstanding read got this answer, or zero when it is another reply.
  if ans.store == p.readStore:
    result = p.readRequests.getOrDefault(uint64(ans.request))

proc takeRead*(p: var PickState; content: ContentId; ans: sink Answer) =
  ## Take a matching read answer. A failed read is asked again once, on the next
  ## `followMarks`, before its reason is kept.
  let id = int64(content)
  if id in p.reads and p.reads[id].request == ans.request:
    template read: untyped = p.reads[id]
    p.readRequests.del(uint64(ans.request))
    read.request = NoRequest
    if not read.dirty:
      if ans.kind == akOk:
        read.snapshot = PickMarks(standing: pmReady, rows: ans.picks)
        p.renewGathers(id)
      elif not read.retried: # a busy or failing database may answer the next time
        (read.dirty, read.retried) = (true, true)
      else:
        read.snapshot = unavailableMarks(ans.why)
        p.renewGathers(id)

func markTarget*(project: bool; store: StoreId; storeState: StoreState; storeWhy: string;
    panel: PanelId; panelFound: bool; file: Session; standing: FileStanding;
    content: ContentId; overlay, made: bool; breaks: sink FirstBreaks;
    source = ""; sourceTrace = -1; sourceWhy = ""): MarkTarget =
  ## The record shown in `panel` and the active database. Pass `NoStore` for `store`
  ## unless the database belongs to the open project. For a receiver gather, supply the
  ## source path and zero-based file trace or the reason they cannot be used.
  MarkTarget(project: project, store: store, storeState: storeState, storeWhy: storeWhy,
    panel: panel, panelFound: panelFound, file: file, standing: standing, content: content,
    overlay: overlay, made: made, breaks: breaks, source: source, sourceTrace: sourceTrace,
    sourceWhy: sourceWhy)

func mix(h: var uint64; x: uint64) =
  ## FNV-1a over the eight bytes of `x`, the low byte first: the same in every build.
  for i in 0 ..< 8:
    h = (h xor ((x shr (8 * i)) and 0xff)) * 0x100000001b3'u64

func mix(h: var uint64; x: float64) {.inline.} =
  h.mix(cast[uint64](x))

func basisOf*(b: FirstBreaks): uint64 =
  ## A hash of what the picks of `b` were made with: what they were picked on, the high
  ## cut, the picker's window, whether the guided pass made them, the model that guided it,
  ## the picker's constants and version (`BasisVersion`), component selection, fitted component
  ## and killed traces.
  ## Equal settings give an equal basis in every run.
  result = 0xcbf29ce484222325'u64
  result.mix(BasisVersion)
  result.mix(uint64(ord(b.pickedOn)))
  result.mix(b.highCutHz)
  result.mix(b.pickWindowMs)
  result.mix(uint64(ord(b.twoPass)))
  let guide = b.key.guide
  result.mix(uint64(ord(guide.source)))
  for x in [guide.v1, guide.interceptMs, guide.v2, guide.crossover, FirstPassWindowMs,
      GuidedWindowMs, PickHighCutHz, PickHighCutSlope, PickCutNyquistShare, PickMinCutHz]:
    result.mix(x)
  # The component switches and killed trace numbers are in ascending order.
  result.mix(uint64(b.key.off.len))
  for component in b.key.off: result.mix(uint64(component))
  result.mix(uint64(b.fittedFrom.len))
  for c in b.fittedFrom: result.mix(uint64(ord(c)))
  result.mix(uint64(b.key.killed.len))
  for trace in b.key.killed: result.mix(uint64(trace))

func staleOf*(mark: PickMark; basis: uint64; live: float64): MarkStale =
  ## A hand pick belongs to the trace's time axis. Agent marks compare the picker basis
  ## and the live file-time pick. Pass NaN when the trace has no live pick.
  if mark.source == psUser and mark.pickMs.isSome:
    result = msCurrent
  elif mark.basis != basis:
    result = msBasisChanged
  elif mark.algorithmMs != (if live.isNaN: none(float64) else: some(live)):
    result = msLivePickDiffers
  else:
    result = msCurrent

func staleWords*(stale: MarkStale; gathered: bool): string =
  ## Gives the stale reason for the picks table, or an empty string for a current mark.
  case stale
  of msCurrent: ""
  of msBasisChanged:
    if gathered: "judged with other pick settings or on another view of the trace"
    else: "the pick settings or killed traces changed"
  of msLivePickDiffers: "the live pick changed"

func markWords*(mark: PickMark; stale: MarkStale; gathered: bool): string =
  ## Gives the source, any verdict, up to 60 characters of the reason, any override
  ## labelled as file time, and any stale reason. A gather's basis mismatch can also mean
  ## another view of the trace.
  result = $mark.source & ": "
  let start = result.len
  if mark.verdict != pvNone:
    result.add $mark.verdict
  if mark.reason.len > 0:
    result.addSep(", ", start)
    result.add runeSubStr(mark.reason, 0, 60)
  if mark.pickMs.isSome:
    result.addSep(", ", start)
    result.add "override " & formatFloat(mark.pickMs.get, ffDecimal, 1) & " ms file time"
  case stale
  of msCurrent: discard
  of msBasisChanged:
    result.addSep(", ", start)
    if gathered: result.add staleWords(stale, gathered)
    else: result.add "judged with other pick settings"
  of msLivePickDiffers:
    result.addSep(", ", start)
    result.add staleWords(stale, gathered)

func storeWords(t: MarkTarget; manual = false): string =
  let cannot = if manual: "a hand pick" else: "a verdict"
  let wait = if manual: "try again when it is ready" else: "call wait and send it again"
  case t.storeState
  of ssReady:
    if t.store == NoStore:
      "the project's id cannot be read or its own records database is not active"
    else: ""
  of ssOpening: "the project's records database is still opening: " & wait
  of ssReadOnly: "the project's records database is read-only, so " & cannot & " cannot be kept"
  of ssUnavailable:
    "the project's records database could not be opened (" & t.storeWhy &
      "), so " & cannot & " cannot be kept"
  of ssClosed: "the project's records database is not open: " & wait

proc handWhy*(project: bool; store: StoreId; storeState: StoreState; storeWhy: string;
    th: StoreThread; file: Session): string =
  ## The plot's hand-pick availability message, or an empty string when available.
  if not project:
    result = "No project is open. Hand picks are kept in a project's records database."
  else:
    result = MarkTarget(store: store, storeState: storeState, storeWhy: storeWhy).storeWords(true)
    if result.len == 0:
      if not th.acceptsRequests():
        result = "The records database's thread has stopped."
      elif file.isNil:
        result = "Show a seismic record to pick first breaks."
      elif file.derived and not file.gathered:
        result = "This is a correlated record. Show the traces as recorded to pick first breaks."

const IdentifyingMarkWords* =
  "still being identified in the records database: call wait and send it again"
  ## The advice for a file whose content the records database is still checking.

func standingWords(t: MarkTarget): string =
  let which = if t.file.gathered: t.source.extractFilename else: "the file " & $t.panel & " shows"
  case t.standing
  of fsConfirmed, fsNew: ""
  of fsIdentifying:
    which & " is " & IdentifyingMarkWords
  of fsSession:
    "nothing about " & which & " is remembered in this run, so a verdict cannot be kept"

func breaksWords(t: MarkTarget): string =
  if not t.overlay:
    "the first-break overlay is off in " & $t.panel & ", so no picks are made: turn " &
      "it on (command display, firstBreaks true), call wait, and send it again"
  elif not t.made:
    "the first breaks of this record are not being made: call wait and send it again"
  elif t.breaks.state == bkComputing or t.breaks.guided == gdMaking:
    "the first breaks of this record are being made: call wait and send it again"
  elif t.breaks.state == bkFailed:
    "the first breaks of this record could not be made: " & t.breaks.why
  elif t.breaks.guided == gdFailed:
    "the first breaks guided by this model could not be made: " & t.breaks.guideWhy
  else: ""

func traceWords*(t: MarkTarget; trace: int): string =
  ## The survey-wide trace named by a verdict and its source in the answer and `wait`.
  result = "trace " & $trace
  if t.file.gathered:
    result.add " (trace " & $t.sourceTrace & " of " & t.source.extractFilename & ")"
  else:
    result.add " of " & t.file.path.extractFilename

func pickWords(t: MarkTarget; cmd: Command): string =
  # Check the lower bound before subtracting the file base from an arbitrary id.
  let trace = if cmd.trace < t.file.base + t.breaks.first: -1 else: cmd.trace - t.file.base
  let named = if t.file.gathered: t.traceWords(cmd.trace) else: "trace " & $cmd.trace
  if t.breaks.place(trace) < 0:
    named & " is not in the record " & $t.panel & " shows"
  elif cleanNote(cmd.reason).isEmptyOrWhitespace:
    "a reason is needed: what the trace shows that the verdict rests on"
  elif cmd.verdict == pvNone and cmd.pickMs.isNone:
    "give a verdict, a pick (pickMs), or both"
  elif cmd.verdict in {pvGood, pvBad} and t.breaks.pickOf(trace).isNaN:
    named & " has no pick of the program's to judge: send \"cannot judge\", or a pick " &
      "(pickMs)"
  elif cmd.pickMs.isSome and cmd.pickMs.get.classify notin {fcNormal, fcSubnormal, fcZero,
      fcNegZero}:
    "pickMs is not a finite time in ms"
  elif cmd.pickMs.isSome and cmd.pickMs.get notin t.file.sourceSpan(trace):
    let span = t.file.sourceSpan(trace)
    "pickMs " & $cmd.pickMs.get & " is outside the samples of " & named & " (" & $span.a &
      " to " & $span.b & " ms, file time)"
  else: ""

proc refusal(t: MarkTarget; th: StoreThread; cmd: Command): string =
  ## Why `cmd` is refused on `t`; "" when it is not.
  if cmd.origin != coAgent:
    return "a pick verdict is an agent's: the windows do not give one"
  if not t.project:
    return "no project is open: a verdict is kept in a project's records database"
  result = t.storeWords
  if result.len > 0: return
  if not th.acceptsRequests(): return "the records database's thread has stopped"
  if not t.panelFound:
    return "there is no " & $t.panel
  if t.file.isNil:
    return "no record is shown in " & $t.panel & ": show a file first (command show file)"
  if t.file.gathered:
    if t.sourceWhy.len > 0: return t.sourceWhy
    if t.sourceTrace < 0: return "the source trace of trace " & $cmd.trace & " is not known"
  elif t.file.derived:
    return $t.panel & " shows a correlated record: a verdict is kept on the " &
      "traces of the file as recorded; show them (command correlate, correlate false)"
  result = t.standingWords
  if result.len == 0: result = t.breaksWords
  if result.len == 0: result = t.pickWords(cmd)

func known(x: float64): Option[float64] {.inline.} =
  if x.isNaN: none(float64) else: some(x)

func markOf(t: MarkTarget; cmd: Command; trace: int; madeAt: int64): PickMark =
  # Read evidence at the panel index and store it at the source file index.
  let (pick, model) = (t.breaks.pickOf(trace), t.breaks.modelOf(trace))
  let judged = if cmd.pickMs.isSome: cmd.pickMs.get else: pick
  let fileTrace = if t.file.gathered: t.sourceTrace else: trace
  result = PickMark(trace: fileTrace, source: psAgent, pickMs: cmd.pickMs, verdict: cmd.verdict,
    reason: cmd.reason, residualMs: known(judged - model), algorithmMs: known(pick),
    modelMs: known(model), basis: basisOf(t.breaks), madeAt: madeAt)

proc hand(p: var PickState; th: StoreThread; store: StoreId; content: ContentId;
    mark: sink PendingMark): string =
  let fileTrace = mark.mark.trace
  let id = th.send(picksWriteRequest(store, content, @[mark.mark]))
  if id == NoRequest:
    return "the records database's thread has stopped"
  p.handed.add HandedMark(id: id, label: mark.label, content: content,
    fileTrace: fileTrace)
  result = ""

proc add*(batch: var HandBatch; trace: int; time: Option[float64]; madeAt: int64;
    stamp: LookupItem) =
  ## Append a hand pick in file time or a removal, with its source stamp.
  if stamp notin batch.sources:
    batch.sources.add stamp
  if time.isSome:
    batch.marks.add PickMark(trace: trace, source: psUser, pickMs: time, madeAt: madeAt)
  else:
    batch.removed.add trace

proc keep*(p: var PickState; th: StoreThread; store: StoreId; content: ContentId;
    batch: sink HandBatch; label: string): string =
  ## Submits the user's changes for one content or returns the reason they could not be sent.
  let count = batch.marks.len + batch.removed.len
  let id = th.send(picksWriteRequest(store, content, batch.marks, batch.removed,
    batch.sources))
  if id == NoRequest:
    result = "The records database's thread has stopped."
  else:
    p.handed.add HandedMark(id: id, label: label, content: content, fileTrace: -1, count: count)

proc queueHand*(p: var PickState; path, label: string; batch: sink HandBatch) =
  ## Holds a new file's hand picks until its content is confirmed.
  template pending: untyped = p.pending.mgetOrPut(path, PendingFile())
  pending.handLabel = label
  pending.hand.add batch

func holdsHand*(p: PickState; path: string): bool =
  ## Whether hand picks on the file at `path` wait for its content.
  if path in p.pending: result = p.pending[path].hand.len > 0

func handTraceWhy*(file: Session; trace: int; traces: Slice[int]; time: Option[float64];
    killed: bool): string =
  ## Checks membership, kills and file-time sample limits for a hand pick or removal.
  if trace notin traces:
    result = "The trace is not in the record shown."
  elif time.isSome:
    if killed:
      result = "The trace is killed."
    else:
      let span = file.sourceSpan(trace)
      if span.b.isNaN: # as the last sample's time is when either is not known
        result = "The trace's start time or sample interval is not known."
      elif not (time.get >= span.a and time.get <= span.b):
        result = "The pick is outside the trace's samples."

func skippedWords*(picks: openArray[HandPick]; skipped: int; why: string): string =
  ## Says that `skipped` of a gesture's `picks` were left out and `why`. A gesture that only
  ## removes says "not removed".
  var kept = "removed"
  for pick in picks:
    if pick.fileMs.isSome: kept = "kept"
  result = $skipped & " of " & $picks.len & " not " & kept & ". " & why

proc verdict*(p: var PickState; th: StoreThread; cmd: Command; t: MarkTarget;
    madeAt: int64): string =
  ## Takes a verdict with the program's evidence at `madeAt` (Unix nanoseconds). Returns
  ## "" after handing the write over or queuing it for the file's first content. Otherwise
  ## returns the refusal and sends nothing. An override must be within the source trace's samples
  ## in file time. A gather uses its own picks and the source file's trace number.
  ## The picks must belong to the current guide and the database to the
  ## open project. The reason must contain text after cleaning and truncation.
  result = t.refusal(th, cmd)
  if result.len > 0: return
  let mark = PendingMark(label: t.traceWords(cmd.trace),
    mark: t.markOf(cmd, cmd.trace - t.file.base, madeAt))
  if t.standing == fsNew:
    let path = if t.file.gathered: t.source else: t.file.path
    p.pending.mgetOrPut(path, PendingFile()).marks.add mark
  else:
    result = p.hand(th, t.store, t.content, mark)

proc notKept(log: var MessageLog; label, why: string; manual = false; count = 1) =
  var reason = why
  reason.removeSuffix('.')
  let what = if not manual: "The pick verdict on " & label & " was"
             elif count == 1: "1 hand-pick change on " & label & " was"
             else: $count & " hand-pick changes on " & label & " were"
  log.add(sevWarning, "first breaks", what & " not kept: " & reason & ".")

proc dropPending*(p: var PickState; path, why: string; log: var MessageLog) =
  ## Stop waiting for content at `path` and say why each pick change was lost.
  var file = PendingFile()
  discard p.pending.pop(path, file)
  for m in file.marks: log.notKept(m.label, why)
  for batch in file.hand:
    log.notKept(file.handLabel, why, true, batch.marks.len + batch.removed.len)

proc dropPending*(p: var PickState; why: string; log: var MessageLog) =
  ## Say why the pick changes waiting for content were lost and clear them.
  for file in p.pending.values:
    for m in file.marks: log.notKept(m.label, why)
    for batch in file.hand:
      log.notKept(file.handLabel, why, true, batch.marks.len + batch.removed.len)
  p.pending.clear()

proc awaitContent*(p: var PickState; path, key: string; request: RequestId;
    log: var MessageLog) =
  ## Associate queued pick changes at `path` with their make, or report a make that could
  ## not be queued. `key` identifies the file group when a request is shared.
  ## Call after queuing verdicts, hand picks or removals for a new file.
  if request == NoRequest:
    p.dropPending(path, "the records database's thread has stopped", log)
  else:
    (p.pending[path].request, p.pending[path].key) = (request, key)

func makingPaths*(p: PickState; request: RequestId; key: string): seq[string] =
  ## Paths waiting for this make, limited to one file group when `key` is given.
  for path, file in p.pending.pairs:
    if file.request == request and (key.len == 0 or file.key == key): result.add path

proc made*(p: var PickState; path: string; th: StoreThread; store: StoreId;
    content: ContentId; log: var MessageLog) =
  ## Send the queued pick changes at `path` after their make binds that file to `content`.
  var file = PendingFile()
  discard p.pending.pop(path, file)
  for m in file.marks:
    let why = p.hand(th, store, content, m)
    if why.len > 0: log.notKept(m.label, why)
  for batch in file.hand.mitems:
    let count = batch.marks.len + batch.removed.len
    let why = p.keep(th, store, content, move(batch), file.handLabel)
    if why.len > 0: log.notKept(file.handLabel, why, true, count)

proc restart*(p: var PickState; log: var MessageLog) =
  ## Report waiting pick changes and unconfirmed writes when the database changes.
  ## Ignore later replies to the old database's writes.
  p.dropPending("the records database changed", log)
  for h in p.handed:
    let what = if h.count > 0: "The hand-pick change on " else: "The pick verdict on "
    log.add(sevWarning, "first breaks", what & h.label &
      " may not have been kept before the records database changed.")
  p.handed.setLen(0)
  p.reads.clear()
  p.readRequests.clear()
  p.followed = GatherFollow()
  p.readStore = NoStore

proc written*(p: var PickState; ans: Answer; log: var MessageLog): bool =
  ## Handles a verdict or hand-pick write answer. Returns true for a pending write. Failure
  ## is said in Messages. A kept mark refreshes the read of its content when shown, which
  ## is `pmReading` until that read answers; its rows stay.
  var i = 0
  while i < p.handed.len and p.handed[i].id != ans.request: inc i
  if i == p.handed.len: return false
  if ans.kind != akOk:
    let h {.cursor.} = p.handed[i]
    log.notKept(h.label, ans.why, h.count > 0, h.count)
  elif ans.store == p.readStore and int64(p.handed[i].content) in p.reads:
    let content = int64(p.handed[i].content)
    p.refresh(content)
    p.reads[content].snapshot.standing = pmReading # the last read lacks this mark
  p.handed.delete(i)
  true

func writesInFlight*(p: PickState): bool {.inline.} =
  ## Whether a verdict, hand pick or removal still awaits a database write answer.
  p.handed.len > 0

func waitsOn*(p: PickState; content: ContentId; fileTrace: int): bool =
  ## Whether a verdict on `fileTrace` of `content` still waits for a write answer.
  for h in p.handed:
    if h.content == content and h.fileTrace == fileTrace: return true

func writesOut*(p: PickState): seq[string] =
  ## Verdicts, hand picks and removals awaiting content or a write answer, as listed by `wait`.
  for file in p.pending.values:
    for m in file.marks:
      result.add m.label & ": its pick verdict is waiting for the file's content"
    if file.hand.len > 0:
      result.add file.handLabel & ": its hand picks are waiting for the file's content"
  for h in p.handed:
    let what = if h.count > 0: "hand pick" else: "pick verdict"
    result.add h.label & ": its " & what & "'s write"
