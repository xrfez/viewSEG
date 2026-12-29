## A receiver gather: the traces one receiver station recorded for each shot, collected from
## the seismic files the Files window lists into one record that is only in memory.
##
## `gatherWork` is the job. Each listed file is opened for its keys (the index cache is read
## when it is current), joined to the project's survey and station moves in memory
## (`joinOwnFile`: a file is never written), and its traces at the station are read: the
## station is a line and a point (the receiver's index never splits it, and a record number
## never names a station), and the trace's component. A file with several such traces gives
## all of them, in file order.
##
## The component asked for is the asked trace's sensor (`sensorOf`): its format, the kind of
## sensor it names, and its component number. Traces of different sensors are never taken as
## one component (`sensorsMatch`): where both kinds are known (a SEG-D sensor type 1 to 4, a
## SEG-Y code 11 to 14: hydrophone, vertical, inline, crossline) the kind alone decides, in
## any format; otherwise the number must be the same, in the same format (a SEG-D group index
## or a survey's ordinal means nothing elsewhere). A trace that states no component is taken
## only for one that states none, or for any component. An ask that names no trace (an
## agent's) names the kind of sensor, or asks for any component. The sentence counts the
## traces taken by their kind whose number is not the one asked for. A file with traces at
## the station that are not taken is named with why, from all of them, not counted as having
## none. A file cut short while it is open is left out in the shared words (`cutWhy`):
## none of its samples, including a zero tail, are shown.
##
## Each file is read with its default reading, as the recorded fold reads it. The survey that
## places the traces is the one the recorded fold uses: the survey files loaded on the map, in
## a project and outside one (`GatherAsk.relations` and `stations`; the job lays them out as
## one geometry). A file listed twice (a linked folder among the subfolders) is read once. A
## trace its file's edits or a project rule kill is taken as any other: the gather shows it
## killed, as its file does (`core/app/gathersources`).
##
## The files are read several at a time on the item pool. An item's result is plain data (the
## traces' keys and samples, or why the file gave none); the job's own thread takes them in
## file order, so the gather is the same on any number of threads. The survey is reached
## read-only through a pointer the caller keeps alive until the work is back; no `ref` is
## shared between threads. The job thread then
##
## - sorts the traces by record time, then by source station (a stable sort: the traces of
##   one shot stay in file order);
## - takes the sample interval, the length and the start time of the first trace that has a
##   finite interval above zero: a trace of another interval, or whose start differs by a
##   part of a sample, or so far that none of its samples is in the gather's window, is left
##   out and its file named; one of another length is padded with
##   zeros or cut; one that starts a whole number of samples away is shifted onto the
##   gather's time axis; and that is said;
## - stops at `gatherTraces` traces or `gatherBytes` bytes of samples (traces times samples
##   times 4) and says so; the files after that are neither opened nor read, and a single
##   trace that alone is over the byte limit is refused before it is read;
## - writes the traces as an in-memory SEG-Y file (float32, so the samples are the source
##   traces' own, bit for bit) and opens it as a `Session`, which `asGathered` marks read-only.
##
## The first-break overlay works on the session (`core/firstbreakjobs`, `gather`): the traces keep
## what the join changed in their keys (`markJoined`), the file each came from and its trace
## number there (`gatherSourceTrace`), and its sample times before padding, cutting or
## shifting (`sourceSpan`).
##
## The offsets of a gather are in one unit (`unitPlan`): the project's when it is a length, else
## the one most traces' files name, else none. Every trace whose file names a length unit is
## converted to it exactly; one whose file names none is taken as it is only when no other unit
## is named among the traces, else it gets no pick (`srUnit`); so does one whose offset is a
## distance in angles, whether derived by the join or from the file. Messages says so.
## Where the survey set both ends in a length unit, its distance replaces the header
## offset and needs no conversion. One parseSEG derived from the file's own
## coordinates is in the coordinates' unit (`offsetUnitOfTrace`). The
## gather's header says the unit (1 metres, 2 feet: US survey feet are written as feet, and the
## sentence says so).
##
## Each trace keeps its own source and receiver keys (the file's keys as the join left them,
## not what a SEG-Y header can hold), so the record list, the headers window and the offsets
## show the shots. The files the traces came from are kept by the session (`gatherSource`).
##
## A station move made or removed while a gather is open is applied to its keys in memory, as to
## an open file's (`stationmoves.applyFileMoves`); no file is read. The session keeps what that
## needs: the receiver fields the moves had replaced when it was made (`gatherMoved`) and, per
## trace, the factor that brings an offset worked out anew into the gather's unit
## (`gatherOffsetScale`). An offset the move does not work out again stays as the
## gather converted it. The gather's unit and the traces left out for theirs stay as made.
##
## Each file that gave traces has its quick identity and modification time read once its traces
## are (`quickIdentity`; one that changed while it was read is said to have), with its trace
## count, and the records database is asked once for all of them (`lookUpSources`: one request,
## one read snapshot), on this job's thread. The answer carries that (`gatherLooks`, one per
## source file), so the gather shows the files' remembered edits when it arrives.
## The session is posted as `mkGathered` with a sentence that says what was gathered and what
## was left out and why; with no trace at all nothing is posted but the sentence. A cancel
## ends the job with no session. Nothing is written to disk, and no source file is opened for
## writing.
##
## The CMP gather's job (`core/cmpgather`) shares the time axis (`GatherAxis`), the summary
## and the making of the session (`gatherSession`). It uses the project's unit throughout.

import std/[algorithm, atomics, math, options, os, sequtils, sets, strutils, times]
import parseSEG
import parseSEG/model/traceindex # (`mindex`: the keys of the new file are set below)
import processSEG/core/rows
from ./recordtime import moveStart
from ./unknownstart import readTraceKeys
from ./outputbinary import hasStationKeys
import components, cutfile, filejobs, filesystem, identity, inbox, itempool, jobs, join, memoryjobs, session,
  stationmoves, survey, surveyjobs, threads
import app/gathersources
import records/storethread

const
  KeysChunk = 65_536 ## traces whose keys are read at a time
  CancelEvery = 4096 ## traces between cancel checks
  MaxNamed = 5       ## files named one by one in the sentence; the rest are counted
  WholeSample = 0.01 ## how far from a whole number of samples a start time may be
  AnyComponent* = -1 ## `GatherAsk.component`: every component at the station, in file order

var
  gatherTraces* = 20_000
    ## Most traces one gather holds. Set only by tests.
  gatherBytes* = 512'i64 shl 20
    ## Most bytes of samples one gather holds (traces times samples times 4). Set only by tests.
  gatherReadBudget* = 256'i64 shl 20
    ## Most bytes of files in hand at once. The first file not yet taken runs whatever its size.
    ## Set only by tests.

type
  GatherFile* = object
    path*: string
    size*: int64

  GatherStations* = object
    ## The stations of one role of the map's survey files, with their coordinates.
    stations*: seq[Station]
    xs*, ys*: seq[float64]

  GatherAsk* = object
    ## What the job needs, copied on the UI thread.
    line*, point*: float64           ## the receiver station
    component*: int                  ## the component of its traces, or `AnyComponent`
    sensor*: TraceSensor             ## the asked sensor (its `component` is `component`)
    files*: seq[GatherFile]          ## the listed seismic files, in the Files window's order
    relations*: ptr SurveyGeometry
      ## the relation records of the map's survey (nil: no survey), kept alive by the caller
      ## until the work is back
    stations*: array[PointRole, GatherStations]
    options*: JoinOptions
    moves*: StationMoves
    cacheDir*: string
    access*: RecordsAccess
      ## the way to the records database, asked what is remembered of the files (none: nothing
      ## is remembered in this run)
    surveyNotLoaded*: bool ## the project has a survey that is not loaded (said in the result)
    projectUnit*: SurveyUnit ## unit of the survey positions, including angles
    maxTraces, maxBytes, budget: int ## the limits, as `gatherWork` found them

  GatherTrace* = object
    ## One trace of a gather as its file gives it, the survey and the station moves joined.
    keys*: TraceKeys
    groups: set[JoinGroup] ## what the join changed in the keys (`TraceIndex.joinedGroups`)
    trace*: int32          ## its trace number in its file
    startUnknown: bool     ## its start delay is unknown there (`Session.startUnknown`)
    ownStart: bool         ## its time is its own start there (`Session.hasOwnStart`)
    unit: SurveyUnit       ## the unit its file's header gives its offsets (`suNotGiven`: none)
    survey: bool           ## its offset is the distance between the survey's positions
    angular: bool          ## its offset is a distance of coordinates that are angles
    renamed: bool          ## taken by its kind of sensor, its component number not the asked one
    byNumber: bool         ## a SEG-D trace taken by its number alone, its sensor not stated
    moved*: Option[ReceiverBase]
      ## Receiver fields before station moves, including the offset to restore.
    movedUnit: SurveyUnit  ## the unit of the offset in `moved`
    movedSurvey: bool      ## that offset is the distance between the survey's positions
    coordUnit: SurveyUnit  ## the unit of an offset worked out from its coordinates
    samples*: seq[float32] ## Source samples needed by `place`, empty until read.

  SensorFamily* = enum
    ## The format a trace's component number is in.
    sfNotGiven = "not given" ## an ask that names no trace (an agent's): no format, no number
    sfSegy = "SEG-Y"
    sfSegd = "SEG-D"
    sfOther = "other"        ## SEG-2, or another format with neither numbering

  TraceSensor* = object
    ## What a trace says its sensor is.
    family*: SensorFamily
    kind*: ComponentKind ## `ckOther`: not known
    component*: int      ## its component number, in `family`'s numbering (0: none stated)

  Unmatched = object
    ## The traces at the station of one file that are not the sensor asked for.
    kinds: set[ComponentKind] ## known kinds, the asked kind known too and another
    numbers: set[uint8]       ## other numbers of the asked format, a kind not known
    segd: bool                ## SEG-D, its kind not known, the asked kind known
    askedSegd: bool           ## SEG-D, its kind known, the asked kind not
    notStated: bool           ## its kind not known, the ask of no format
    across: bool              ## its kind not known, of another format
    askedAcross: bool         ## its kind known, the asked kind not, of another format
    unstated: bool            ## no component and no kind stated

  GatherPart = object
    ## What reading one file came to. `skip`: why it gave nothing, "" when it gave traces.
    ## `stopped`: the file was not opened, the gather being full. `elsewhere`: why its traces
    ## at the station are not the sensor asked for ("" when none is there).
    skip, elsewhere: string
    stopped: bool
    look: SourceLook ## the file's stamp and trace count, when it gave traces
    traces: seq[GatherTrace]

  GatherItems = object
    ask: ptr GatherAsk
    survey: ptr SurveyGeometry
    full: Atomic[bool] ## set by the job thread alone, once a limit is reached

  GatherAxis* = object
    ## The time axis every trace of a gather lies on, set by the first trace it keeps, and how
    ## many traces were changed to lie on it.
    intervalUs*: float64
    t0Ms: float64 ## the time of sample 0 of the gather
    length*: int ## samples per trace; 0 until a trace was taken
    padded, cut, shifted, lostEnds: int

  GatherRow* = object
    ## One trace of a gather, its samples on the gather's axis (`place`).
    keys*: TraceKeys
    groups: set[JoinGroup]
    # First through last sample in the source file, in ms.
    span: Slice[float64]
    trace: int32
    startUnknown, ownStart: bool
    unit: SurveyUnit
    survey: bool
    angular: bool
    left: bool  ## its offset is in another unit that could not be converted (`settleUnits`)
    moved: Option[ReceiverBase]
    movedUnit, coordUnit: SurveyUnit
    movedSurvey: bool
    samples*: seq[float32]
    file: int32 ## index in the gather's source files
    order*: int ## the place in file order

  GatherUnits = object
    ## What `settleUnits` did to the offsets of a gather.
    unit: SurveyUnit ## their unit, `suNotGiven` when not one
    converted: int   ## traces whose offset was converted to `unit`
    left: int        ## traces left out of the first-break fit for their offset's unit

  Collected = object
    ## What the job thread has taken so far.
    rows: seq[GatherRow]
    paths: seq[string]
    looks: seq[SourceLook]  ## per path, its stamp, then what is remembered of it
    axis: GatherAxis
    absent, unreadable: int ## files with no trace at the station, files that could not be read
    others: seq[string]     ## sentences of the files left out for another reason
    mismatched, notAdded, twice: int
    units: GatherUnits
    renamed: int            ## traces taken by their kind, numbered otherwise than the ask
    byNumber: int           ## SEG-D traces taken by their number alone, no sensor stated
    capped: string
    maxTraces: int
    maxBytes: int64

static:
  doAssert plainData(GatherPart)

func numText(x: float64): string =
  if x == floor(x) and abs(x) < 1e9: $int64(x) else: $x

func stationText*(line, point: float64): string =
  ## `line`/`point` as the user writes a station.
  numText(line) & "/" & numText(point)

func gatherTitle*(line, point: float64): string =
  ## The title of the gather of station `line`/`point`: not a source file's name.
  "Receiver gather " & stationText(line, point)

func plural(n: int; word: string): string = $n & " " & word & (if n == 1: "" else: "s")

func sameNumber(a, b: float64): bool {.inline.} = abs(a - b) < 0.005

func sensorOf*(file: SeismicKind; k: TraceKeys): TraceSensor =
  ## The sensor trace `k` of a file of format `file` names. Its family is the file's format,
  ## never guessed from a code of 0 (a SEG-Y trace may state none). Its kind is known from a
  ## SEG-D sensor type 1 to 4, or a SEG-Y identification code 11 to 14 that the file's
  ## revision defines (status live); a group index, a survey's ordinal or an accelerometer
  ## names no kind here.
  result = TraceSensor(component: int(k.component))
  result.family =
    if file == skSegy: sfSegy
    elif file == skSegd: sfSegd
    else: sfOther
  if result.family == sfSegd and k.sensorType in 1'u8 .. 4'u8:
    result.kind = kindOf(k.sensorType)
  elif result.family == sfSegy:
    let base = int(k.traceCode) and 0x3FFF
    if base in 11 .. 14 and k.status == tsLive: result.kind = kindOf(uint8(base))

func sensorsMatch*(a, b: TraceSensor): bool =
  ## Whether traces of sensors `a` and `b` are one component of a station; symmetric.
  ##
  ## - Both kinds known: the kind alone decides, in one file, one format or two. Different
  ##   kinds never match, whatever their numbers say.
  ## - Either kind not known: the same family and the same component number; never across
  ##   families, and never with a sensor not given (`sfNotGiven`).
  ## - SEG-D with exactly one kind known: never. Its number is a group index in Rev 3 and a
  ##   sensor type before, so it says nothing against a known kind; with neither known, the
  ##   number is all there is (the sentence says so).
  ## - A trace that states no component (0, no kind) matches only another that states none,
  ##   of its own family.
  ##
  ## "Any component" is no sensor: the caller takes every trace for it.
  if a.kind != ckOther and b.kind != ckOther: a.kind == b.kind
  else:
    a.family == b.family and a.family != sfNotGiven and a.component == b.component and
      (a.kind == b.kind or a.family != sfSegd and a.component != 0)

func note(u: var Unmatched; s, asked: TraceSensor) =
  ## Adds why a trace of sensor `s` at the station is not `asked` (`sensorsMatch` is false).
  if s.kind != ckOther and asked.kind != ckOther: u.kinds.incl s.kind
  elif s.kind == ckOther and s.component == 0: u.unstated = true
  elif asked.family == sfNotGiven: u.notStated = true
  elif s.family == sfSegd and asked.family == sfSegd and s.kind != asked.kind:
    if s.kind == ckOther: u.segd = true else: u.askedSegd = true
  elif s.family == asked.family: u.numbers.incl uint8(s.component)
  elif s.kind == ckOther: u.across = true
  else: u.askedAcross = true

func wordList[T](xs: set[T]): string =
  ## "a", "a and b", "a, b and c".
  var n = 0
  for x in xs:
    inc n
    if n > 1: result.add (if n == card(xs): " and " else: ", ")
    result.add $x

const SegdNumber = "a SEG-D component number alone, a group index in Rev 3 and a sensor " &
  "type before, cannot be matched"

func text(u: Unmatched; asked: TraceSensor): string =
  ## Why a file's traces at the station are not taken, from all of them; "" when none is there.
  if u.kinds != {}: "it has " & wordList(u.kinds) & ", not the " & $asked.kind & " asked for"
  elif u.numbers != {}:
    "it has component " & wordList(u.numbers) & ", not the one asked for"
  elif u.segd: "its sensor is not stated, and " & SegdNumber
  elif u.askedSegd: "the asked trace's sensor is not stated, and " & SegdNumber
  elif u.across: "its sensor is not stated and cannot be matched across formats"
  elif u.askedAcross:
    "the asked trace's sensor is not stated and cannot be matched across formats"
  elif u.notStated: "its sensor is not stated"
  elif u.unstated: "its traces state no component"
  else: ""

func coordinateUnitOf(c: FileCrs): tuple[unit: SurveyUnit; angular: bool] =
  ## The unit of a distance between the file's coordinates.
  result = (offsetUnitOf(c), false)
  case c.units
  of cuMeters: result.unit = suMetres
  of cuFeet: result.unit = suFeet
  of cuArcSeconds, cuDegrees, cuDms: result = (suNotGiven, true)
  else: discard

func isDerived(k: TraceKeys): bool =
  ## Whether the trace's offset is the distance between its coordinates.
  let d = hypot(k.rcvX - k.srcX, k.rcvY - k.srcY)
  result = k.hasSourceXY and k.hasReceiverXY and not k.offset.isNaN and
    abs(abs(k.offset) - d) <= 1e-6 * max(1.0, d)

func offsetUnitOfTrace*(c: FileCrs; k: TraceKeys): tuple[unit: SurveyUnit; angular: bool] =
  ## The unit a trace's offset is in. A header's offset is in the binary header's measurement
  ## system; one parseSEG derived from the file's own coordinates (the distance between them)
  ## is in the coordinates' unit, which is no length when they are angles.
  if k.isDerived: result = coordinateUnitOf(c)
  else: result = (offsetUnitOf(c), false)

func gatherTrace*(s: Session; key: TraceKeys; trace: int;
    bases: openArray[ReceiverBase]): GatherTrace =
  ## Trace `trace` of `s`, a joined file, without samples or unit conversions. Keeps the join
  ## marks, whether its start delay is unknown, and the receiver fields a station move
  ## replaced, if any, from `OwnJoin.bases`.
  result = GatherTrace(keys: key, groups: s.file.index.joinedGroups(trace),
    trace: int32(trace), startUnknown: s.startUnknown(trace),
    ownStart: s.hasOwnStart(trace))
  let b = bases.binarySearch(trace, proc (x: ReceiverBase; i: int): int = cmp(x.index, i))
  if b >= 0: result.moved = some(bases[b])

func stationTrace(s: Session; key: TraceKeys; trace: int;
    bases: openArray[ReceiverBase]; project: SurveyUnit): GatherTrace =
  ## Use surveyed lengths for the current offset and the one a station move saved.
  func surveyed(groups: set[JoinGroup]): bool =
    project in {suMetres, suFeet, suUsFeet} and {jgSourceXy, jgReceiverXy} <= groups
  result = gatherTrace(s, key, trace, bases)
  let unit = offsetUnitOfTrace(s.crs, key)
  result.unit = unit.unit
  result.survey = surveyed(result.groups)
  result.angular = not result.survey and (unit.angular or key.angularOffset(result.groups, project))
  if result.survey: result.keys.offset = hypot(key.rcvX - key.srcX, key.rcvY - key.srcY)
  result.coordUnit = coordinateUnitOf(s.crs).unit
  if result.moved.isSome:
    let b = result.moved.get
    var before = key
    (before.rcvX, before.rcvY, before.offset) = (b.rcvX, b.rcvY, b.offset)
    result.movedUnit = offsetUnitOfTrace(s.crs, before).unit
    result.movedSurvey = surveyed(b.joined)
    if result.movedSurvey:
      result.moved.get.offset = hypot(b.rcvX - key.srcX, b.rcvY - key.srcY)

proc openKeys*(path, cacheDir: string; it: ItemContext): Session =
  ## The file at `path`, keys only, closed by the caller. A current index cache in `cacheDir`
  ## is read instead of walking the headers; a walk saves one (a failed save is ignored).
  fs.unmappedFail(path)
  let progress: Progress = proc (done, total: int64): bool {.gcsafe, raises: [].} =
    try: fs.mappedRead(path)
    except CatchableError: discard
    it.progress(done, total)
  result = openScanSession(path, cacheDir, progress)

proc readStation(it: ItemContext; a: ptr GatherItems; k: int): GatherPart {.nimcall, gcsafe.} =
  ## Opens file `k`, joins the survey and the moves to its keys in memory, and reads its
  ## traces at the station. The file is closed before this returns; a cancel is raised.
  let ask = a.ask
  let (line, point, component) = (ask.line, ask.point, ask.component)
  let path = ask.files[k].path
  if a.full.load(moRelaxed): # the gather is full: this file is neither opened nor read
    return GatherPart(stopped: true)
  var s: Session = nil
  try:
    {.cast(gcsafe).}:
      s = openKeys(path, ask.cacheDir, it)
      if s.file.kind == skUnknown: result.skip = "not a SEG-Y, SEG-D or SEG-2 file"
      elif s.file.index.keys.len == 0: result.skip = "has no trace keys"
      else:
        let file = s.filePtr
        let progress = proc (done, total: int): bool {.gcsafe, raises: [].} = not it.cancelled
        let bases = joinOwnFile(file, a.survey, ask.options, ask.moves, progress).bases
        let n = file[].len
        var keys = newSeq[TraceKeys](min(n, KeysChunk))
        var at: seq[int] = @[]
        var unmatched = Unmatched()
        var t = 0
        while t < n:
          let m = min(keys.len, n - t)
          file[].readTraceKeys(t ..< t + m, keys.toOpenArray(0, m - 1))
          for j in 0 ..< m:
            if (t + j) mod CancelEvery == 0: it.checkCancelled()
            template key: untyped = keys[j]
            if key.status != tsAuxiliary and sameNumber(key.rcvLine, line) and
                sameNumber(key.rcvPoint, point):
              let own = sensorOf(file[].kind, key)
              if component != AnyComponent and not sensorsMatch(own, ask.sensor):
                unmatched.note(own, ask.sensor)
              else:
                at.add t + j
                var trace = stationTrace(s, key, t + j, bases, ask.projectUnit)
                trace.renamed = component != AnyComponent and own.component != component
                trace.byNumber = component != AnyComponent and own.family == sfSegd and
                  own.kind == ckOther and own.component != 0
                result.traces.add trace
          t += m
        result.elsewhere = unmatched.text(ask.sensor)
        var bytes = 0'i64
        for i, trace in at:
          it.checkCancelled()
          let count = int(file[].index.entries[trace].numSamples)
          if int64(count) * 4 > ask.maxBytes:
            result = GatherPart(skip: "a trace of " & plural(count, "sample") &
              " is over the memory limit of " & formatSize(ask.maxBytes, includeSpace = true))
            break
          bytes += int64(count) * 4
          if i >= ask.maxTraces or bytes > ask.maxBytes:
            result.traces.setLen i # more than the gather can take: the rest is not read
            break
          if not file[].inMemory: fs.mappedRead(path)
          var log: DiagLog
          let block1 = file[].readTraces([trace], 0 ..< count, log)
          # A cut returns a zero tail and no error on the first read. Ask
          # `cutShort` and leave the file out; those samples are not copied.
          let cut = cutWhy(file[])
          if cut.len > 0:
            result = GatherPart(skip: cut)
            break
          if log.hasErrors:
            result = GatherPart(skip: "a trace could not be read")
            break
          result.traces[i].samples = newSeq[float32](count)
          if count > 0:
            copyMem(addr result.traces[i].samples[0], rowBlock(block1).rowPtr(0),
              count * sizeof(float32))
        if result.skip.len == 0 and result.traces.len > 0:
          # what the file is, for what is remembered of it (`core/identity`)
          result.look = SourceLook(path: path, traces: n)
          try:
            var modified: Time
            result.look.identity = quickIdentity(path, modified)
            result.look.modified = modified
            if result.look.identity.size != s.size or modified != s.modified:
              (result.look.standing, result.look.why) = (ssUnread, "it changed while it was read")
          except IOError, OSError:
            (result.look.standing, result.look.why) = (ssUnread,
              "its first and last bytes could not be read: " & getCurrentExceptionMsg())
  except SegCancelledError:
    raise newException(JobCancelledError, "cancelled")
  except JobCancelledError:
    raise
  except CatchableError as e:
    result = GatherPart(skip: if e.msg.len > 0: e.msg else: $e.name)
  finally:
    s = nil
    clearCycleRoots()

func fits(c: Collected; length: int): bool =
  ## Whether one more trace of `length` samples is within both limits.
  c.rows.len < c.maxTraces and int64(c.rows.len + 1) * int64(length) * 4 <= c.maxBytes

func validInterval(us: float64): bool {.inline.} = us > 0 and us < Inf

func startMs(k: TraceKeys): float64 {.inline.} =
  ## The time of the trace's sample 0 in ms; none given counts as 0, as the reader takes it.
  if k.t0Ms.isNaN: 0.0 else: k.t0Ms

func shiftedBy(x: seq[float32]; by, length: int): seq[float32] =
  ## `x` on a time axis that starts `by` samples earlier (a trace that starts `by` samples
  ## later gets zeros in front; `by` below 0 cuts the front), `length` samples long.
  result = newSeq[float32](length)
  for j in 0 ..< length:
    let src = j - by
    if src in 0 ..< x.len: result[j] = x[src]

func initGatherAxis*(k: TraceKeys; samples: int): GatherAxis =
  ## The axis of a gather whose first trace has keys `k` and `samples` samples.
  GatherAxis(intervalUs: k.intervalUs, t0Ms: k.startMs, length: samples)

func samplesLater(axis: GatherAxis; k: TraceKeys): float64 {.inline.} =
  ## How many of the axis's samples after its start the trace starts, not rounded.
  (k.startMs - axis.t0Ms) * 1000.0 / axis.intervalUs

func misfit*(axis: GatherAxis; k: TraceKeys; samples: int): string =
  ## Why a trace of the axis's interval cannot lie on it without being resampled, or has none
  ## of its `samples` samples in its window; "" when it can.
  let off = axis.samplesLater(k)
  let whole = round(off)
  if abs(off - whole) > WholeSample:
    result = "starts " & numText(k.startMs - axis.t0Ms) &
      " ms from the gather's start, not a whole number of samples"
  elif not (whole < float64(axis.length) and whole + float64(samples) > 0):
    result = "starts outside the gather's time window"
  else: result = ""

func samplesToRead*(axis: GatherAxis; k: TraceKeys; count: Natural): int =
  ## Number of source samples to read for a trace that fits. With no shift, a prefix suffices.
  if round(axis.samplesLater(k)) == 0: min(count, axis.length) else: count

proc place*(axis: var GatherAxis; t: sink GatherTrace; file: int32; order: int;
    sourceSamples: Natural = 0): GatherRow =
  ## Trace `t`, which has no `misfit`, with its samples on the axis: shifted by whole samples,
  ## padded with zeros and cut as they need, which the axis counts. The row keeps the times
  ## the samples had in the source file (`Session.sourceSpan`). `file` is the index of the
  ## trace's file in the gather's source files, `order` the trace's place in file order.
  ## Pass the full length in `sourceSamples` when only the prefix from `samplesToRead` was read.
  let start = t.keys.startMs
  let by = int(round(axis.samplesLater(t.keys)))
  let count = max(t.samples.len, sourceSamples)
  if count < axis.length: inc axis.padded
  elif count > axis.length: inc axis.cut
  if by != 0:
    inc axis.shifted
    if by < 0 or by + count > axis.length: inc axis.lostEnds
    t.samples = t.samples.shiftedBy(by, axis.length)
  else: t.samples.setLen axis.length
  t.keys.moveStart(axis.t0Ms)
  result = GatherRow(keys: t.keys, groups: t.groups, trace: t.trace,
    startUnknown: t.startUnknown, ownStart: t.ownStart,
    span: start .. start + float64(count - 1) * (axis.intervalUs / 1000), unit: t.unit,
    survey: t.survey, angular: t.angular, moved: t.moved, movedUnit: t.movedUnit,
    movedSurvey: t.movedSurvey,
    coordUnit: t.coordUnit, samples: move t.samples, file: file, order: order)

proc add(c: var Collected; path: string; part: sink GatherPart) =
  ## Takes the traces file `path` gave, in file order.
  if part.stopped: inc c.notAdded
  elif part.skip.len > 0:
    inc c.unreadable
    c.others.add path.extractFilename & " (" & part.skip & ")"
  else:
    if part.traces.len == 0 and part.elsewhere.len > 0:
      c.others.add path.extractFilename & " (at the station " & part.elsewhere & ")"
    elif part.traces.len == 0: inc c.absent
    elif c.capped.len > 0: inc c.notAdded
    else:
      var named = false
      template nameOnce(why: string) =
        inc c.mismatched
        if not named: c.others.add path.extractFilename & " (" & why & ")"
        named = true
      let file = int32(c.paths.len)
      var added = 0
      for t in part.traces.mitems:
        let usable = t.samples.len > 0 and t.keys.intervalUs.validInterval
        if c.axis.length == 0 and usable:
          c.axis = initGatherAxis(t.keys, t.samples.len)
        if t.samples.len == 0:
          inc c.mismatched # a trace with no samples says nothing
          named = true
        elif not t.keys.intervalUs.validInterval:
          nameOnce "sample interval not given"
        elif t.keys.intervalUs != c.axis.intervalUs:
          nameOnce "sample interval " & numText(t.keys.intervalUs / 1000) &
              " ms, the gather's is " &
            numText(c.axis.intervalUs / 1000) & " ms"
        else:
          let why = c.axis.misfit(t.keys, t.samples.len)
          if why.len > 0: nameOnce why
          elif not c.fits(c.axis.length):
            c.capped = if c.rows.len >= c.maxTraces: "the limit of " & plural(c.maxTraces, "trace")
                       else: "the memory limit of " &
                         formatSize(c.maxBytes, includeSpace = true) & " of samples"
            inc c.notAdded
            break
          else:
            if t.renamed: inc c.renamed
            if t.byNumber: inc c.byNumber
            c.rows.add c.axis.place(move t, file, c.rows.len)
            inc added
      if added > 0:
        c.paths.add path
        c.looks.add move part.look

func lengthWords(axis: GatherAxis): string =
  ## How many traces were padded or cut to the axis's length; "" for none.
  if axis.padded > 0 or axis.cut > 0:
    result = " The gather has " & plural(axis.length, "sample") & " per trace, as the first " &
      "file has:"
    if axis.padded > 0:
      result.add " " & plural(axis.padded, "shorter trace") & " padded with zeros"
    if axis.padded > 0 and axis.cut > 0: result.add ","
    if axis.cut > 0: result.add " " & plural(axis.cut, "longer trace") & " cut"
    result.add "."

func shiftWords(axis: GatherAxis): string =
  ## How many traces were shifted onto the axis, and how many lost samples by it; "" for none.
  if axis.shifted > 0:
    result = " " & plural(axis.shifted, "trace") & " start" &
      (if axis.shifted == 1: "s" else: "") & " at another time and " &
      (if axis.shifted == 1: "was" else: "were") & " shifted to the gather's"
    if axis.lostEnds > 0:
      result.add "; " & $axis.lostEnds & " of them lost samples at an end"
    result.add "."

func unitWords(units: GatherUnits; any: bool): string =
  ## What was done about the offsets' units, for a gather with `any` traces; "" for nothing.
  if units.converted > 0:
    result.add " " & plural(units.converted, "trace") & "'s offset" &
      (if units.converted == 1: " was" else: "s were") & " converted to " & $units.unit &
      ", the gather's unit."
  if units.left > 0:
    result.add " " & plural(units.left, "trace") & " (" &
      (if units.left == 1: "its" else: "their") & " offset in no unit that can be told to be " &
      $units.unit & ", the gather's, or in a distance of angles) " &
      (if units.left == 1: "gets" else: "get") & " no pick."
  if any and units.unit == suNotGiven:
    result.add " The unit of the offsets is not known: no project unit, and no file names one."
  if units.unit == suUsFeet:
    result.add " The offsets are in US survey feet, which the gather's header can only call feet."

func gatherWords*(axis: GatherAxis; project: SurveyUnit): string =
  ## The CMP gather's time adjustments and any limits on naming the project's length unit.
  result = axis.lengthWords & axis.shiftWords
  if project == suNotGiven:
    result.add " The project has no length unit for the offsets."
  else:
    result.add GatherUnits(unit: project).unitWords(true)

func leftOutWords*(files: openArray[string]): string =
  ## A sentence, after a space, of the files something was left out of, each with its reason in
  ## `files`: the first `MaxNamed` are named, the rest counted. "" for none.
  if files.len > 0:
    result = " Left out: "
    for i in 0..<min(files.len, MaxNamed):
      result.add (if i > 0: ", " else: "") & files[i]
    if files.len > MaxNamed:
      result.add ", and " & plural(files.len - MaxNamed, "more file")
    result.add "."

func sentence(c: Collected; ask: GatherAsk; kept, listed: int): string =
  ## What the gather came to, in plain words.
  let kind = ask.sensor.kind
  let station = "receiver station " & stationText(ask.line, ask.point) &
    (if ask.component == AnyComponent: " (any component)"
      elif kind == ckOther: " (component " & $ask.component & ")"
      else: " (component " & $ask.component & ", " & $kind & ")")
  if kept == 0:
    result = "No listed file holds " & station & "."
  else:
    result = "Gathered " & plural(kept, "trace") & " of " & station & " from " &
      plural(c.paths.len, "file") & " of the " & $listed & " listed."
  if c.absent > 0:
    result.add " " & plural(c.absent, "file") & (if c.absent == 1: " has" else: " have") &
      " no trace at the station."
  if c.twice > 0:
    result.add " " & plural(c.twice, "file") & " listed twice " &
      (if c.twice == 1: "was" else: "were") & " read once."
  result.add leftOutWords(c.others)
  if c.renamed > 0:
    let one = c.renamed == 1
    result.add " " & plural(c.renamed, "trace") & (if one: " was" else: " were") &
      " taken as the " & $kind & " asked for by the kind of sensor alone: " &
      (if one: "its" else: "their") & " component number is not " & $ask.component & "."
  if c.byNumber > 0:
    result.add " " & plural(c.byNumber, "SEG-D trace") &
      (if c.byNumber == 1: " was taken by number, its" else: " were taken by number, their") &
      " sensor not stated."
  result.add c.axis.lengthWords
  if c.units.left > 0 and c.units.left == kept and c.units.unit == suNotGiven:
    result.add " All traces have offsets in angles and get no pick."
  else:
    result.add c.units.unitWords(kept > 0)
  result.add c.axis.shiftWords
  if c.capped.len > 0:
    result.add " Stopped at " & c.capped & ": the traces of " &
      plural(c.notAdded, "later file") & " (or the rest of one) were not added."
  if ask.surveyNotLoaded:
    result.add " The project's survey is not loaded: stations come from the headers and the " &
      "survey files on the map."

func metresOf(u: SurveyUnit): float64 =
  ## What a unit of offset is in metres; 0 when the unit is not a length that is known.
  case u
  of suMetres: 1.0
  of suFeet: 0.3048
  of suUsFeet: 1200.0 / 3937.0
  else: 0.0

func intoUnit(u, gather: SurveyUnit): float64 =
  ## What an offset in `u` is multiplied by to be in `gather`; 1 when either is not known.
  if u.metresOf > 0 and gather.metresOf > 0: u.metresOf / gather.metresOf else: 1.0

type UnitPlan* = object
  ## What a gather does about its traces' offsets being in different units.
  unit*: SurveyUnit ## the unit of the gather's offsets, `suNotGiven` when none is known
  factor*: seq[float64]
    ## per trace: what its offset is multiplied by; 1 for none, 0 for a trace left out of the
    ## first-break fit (its unit differs and cannot be converted)

func unitPlan*(units: openArray[SurveyUnit]; fromSurvey: openArray[bool];
    project: SurveyUnit; angular: openArray[bool] = []): UnitPlan =
  ## The plan for traces whose offsets are in `units` (`suNotGiven`: the file names none) or,
  ## where `fromSurvey`, the survey's positions' distance (the project's unit, never changed), or,
  ## where `angular`, a distance of coordinates that are angles (no length at all).
  ##
  ## The gather's unit is the project's when it is a length, else the one most traces' files
  ## name, else none. With a unit:
  ## - a trace whose file names a length unit is converted to it exactly (a factor of 1 for the
  ##   same unit), always;
  ## - a trace whose file names none is taken as it is only when every unit named among the
  ##   traces is the gather's (nothing suggests mixing), else it is left out;
  ## - an angular one is left out.
  ## With none, every trace is taken as it is (the unit of the offsets is not known), an angular
  ## one excepted. Units are never mixed.
  result.factor = newSeq[float64](units.len)
  for i in 0 ..< units.len: result.factor[i] = 1.0
  var counts: array[SurveyUnit, int]
  for i, u in units:
    if not fromSurvey[i] and not (i < angular.len and angular[i]) and u.metresOf > 0:
      inc counts[u]
  result.unit = if project.metresOf > 0: project else: suNotGiven
  if result.unit == suNotGiven:
    var most = 0
    for u in [suMetres, suFeet, suUsFeet]:
      if counts[u] > most: (result.unit, most) = (u, counts[u])
  var unmixed = true
  for u in [suMetres, suFeet, suUsFeet]:
    if counts[u] > 0 and u != result.unit: unmixed = false
  for i, u in units:
    if i < angular.len and angular[i]: result.factor[i] = 0.0
    elif not fromSurvey[i] and result.unit.metresOf > 0:
      if u.metresOf > 0: result.factor[i] = u.metresOf / result.unit.metresOf
      elif not unmixed: result.factor[i] = 0.0

proc settleUnits(rows: var seq[GatherRow]; project: SurveyUnit): GatherUnits =
  ## Converts, or marks as left out, the traces whose offsets are in another unit than the
  ## gather's (`unitPlan`, with the `project`'s unit), and gives the gather's unit. Offsets from
  ## the survey's positions stay as they are. The offset a station move replaced is converted
  ## the same way, for the gather to take the move back.
  var units: seq[SurveyUnit] = @[]
  var surveyed, angular: seq[bool] = @[]
  for r in rows:
    units.add r.unit
    surveyed.add r.survey
    angular.add r.angular
  let plan = unitPlan(units, surveyed, project, angular)
  result = GatherUnits(unit: plan.unit)
  for i, f in plan.factor:
    if f == 0.0:
      rows[i].left = true
      inc result.left
    elif f != 1.0:
      template o: untyped = rows[i].keys.offset
      if not o.isNaN: o = o * f
      inc result.converted
  for r in rows.mitems:
    if r.moved.isSome and not r.movedSurvey:
      r.moved.get.offset *= intoUnit(r.movedUnit, result.unit)

func compareRows(a, b: GatherRow): int =
  ## Record time first (a trace with none last), then the source station, then file order.
  template timeOf(r: GatherRow): float64 =
    (if r.keys.time.isNaN: Inf else: r.keys.time)
  result = cmp(timeOf(a), timeOf(b))
  if result == 0: result = cmp(a.keys.srcLine, b.keys.srcLine)
  if result == 0: result = cmp(a.keys.srcPoint, b.keys.srcPoint)
  if result == 0: result = cmp(a.order, b.order)

proc gatherSession*(ctx: JobContext; title: string; rows: var seq[GatherRow];
    paths: seq[string]; unit: SurveyUnit; sorting: int16; positionUnit = suNotGiven): Session =
  ## `rows`, in the order given, as an in-memory SEG-Y file, opened and marked as a gather
  ## titled `title` of the files `paths`. `positionUnit` is the receiver survey unit.
  ## `unit` is the unit of the offsets, `sorting` the
  ## binary header's trace sorting code. The keys are the rows' own, so one ensemble needs one
  ## ensemble number there. The station extension keeps each row's own stations.
  ## Gives the rows' samples back as they are written. A cancel raises
  ## `JobCancelledError`.
  let key = freshGatherKey(title)
  let system = case unit
    of suMetres: 1'i16
    of suFeet, suUsFeet: 2'i16
    else: 0'i16
  var w = openSeismicWriterBytes(SegyOutputOptions(traceSorting: sorting,
    measurementSystem: system, stationHeader: rows.anyIt(it.keys.hasStationKeys)), key)
  for r in rows.mitems:
    ctx.checkCancelled()
    w.writeTrace(r.keys, r.samples)
    reset(r.samples)
    when defined(testJobOrder): ctx.setPhase("wrote a gather trace")
  var bytes = w.finishBytes()
  let size = int64(bytes.len)
  var opened = openSeismicBytes(move bytes, key, keys = true)
  var fileOf, traceOf = newSeq[int32](rows.len)
  var spans = newSeq[Slice[float64]](rows.len)
  var scale = newSeq[float64](rows.len)
  var left, unknown, own: seq[int] = @[]
  var moved: seq[ReceiverBase] = @[]
  for i, r in rows:
    # The viewer keeps the exact in-memory keys, including geometry rounded by SEG-Y.
    opened.mindex.keys[i] = r.keys
    opened.mindex.markJoined(i, r.groups) # the survey's positions stay known as its own
    (fileOf[i], traceOf[i], spans[i]) = (r.file, r.trace, r.span)
    scale[i] = intoUnit(r.coordUnit, unit)
    if r.left: left.add i
    if r.startUnknown: unknown.add i
    if r.ownStart: own.add i
    if r.moved.isSome:
      moved.add r.moved.get
      moved[^1].index = i
  result = newSession(key, opened, size, getTime())
  result.carryUnknownStarts(unknown)
  result.carryOwnStarts(own)
  result.asGathered(title, paths, fileOf, traceOf, left, moved, scale, spans, positionUnit)

proc buildSession(ctx: JobContext; c: var Collected; ask: GatherAsk): Session =
  ## The gather's traces by record time, one ensemble: the receiver's.
  c.rows.sort(compareRows)
  for r in c.rows.mitems: r.keys.ensemble = ask.point
  result = gatherSession(ctx, gatherTitle(ask.line, ask.point), c.rows, c.paths, c.units.unit,
    6, ask.projectUnit)

proc geometryOf(rel: ptr SurveyGeometry; stations: array[PointRole, GatherStations]):
    SurveyGeometry =
  ## The relations and the stations as one geometry, as the recorded fold lays them out.
  result = rel[]
  for r in PointRole:
    for k, st in stations[r].stations:
      if r == prSource: result.addSource(st.line, st.point, st.index, stations[r].xs[k],
        stations[r].ys[k])
      else: result.addReceiver(st.line, st.point, st.index, stations[r].xs[k], stations[r].ys[k])

proc gatherWork*(ask: sink GatherAsk; to: Poster): JobWork {.jobMaker.} =
  ## The work of a job that collects the traces at `ask`'s station from `ask`'s files and
  ## posts the gather (`mkGathered`), or only the sentence when there is none. A cancel raises
  ## `JobCancelledError` and posts nothing. Nothing is written, and no source file is opened
  ## for writing.
  var mine = ask
  mine.maxTraces = gatherTraces
  mine.maxBytes = gatherBytes
  mine.budget = int(gatherReadBudget)
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.checkCancelled()
    # a file reached twice (a linked folder among the subfolders) is read once
    ctx.setPhase "looking for files listed twice"
    var (once, seen, twice) = (newSeq[GatherFile](), initHashSet[string](), 0)
    for i, f in mine.files:
      if i mod 256 == 0: ctx.checkCancelled()
      var real = f.path
      try: real = fs.expandFilename(real)
      except OSError: discard
      if seen.containsOrIncl(real): inc twice
      else: once.add f
    mine.files = once
    var geometry = initSurveyGeometry()
    var args = GatherItems(ask: addr mine)
    if mine.relations != nil:
      ctx.setPhase "gathering the stations"
      {.cast(gcsafe).}:
        geometry = geometryOf(mine.relations, mine.stations)
      args.survey = addr geometry
    let total = mine.files.len
    var c = Collected(maxTraces: mine.maxTraces, maxBytes: mine.maxBytes, twice: twice)
    var sizes = newSeq[int64](total)
    for i, f in mine.files: sizes[i] = max(0'i64, f.size)
    ctx.setPhase "reading " & plural(total, "file")
    proc take(k: int; outcome: sink ItemOutcome[GatherPart]) {.closure, gcsafe.} =
      ctx.checkCancelled()
      let path = mine.files[k].path
      ctx.setPhase "reading " & path.extractFilename
      if outcome.ok:
        c.add(path, move outcome.value)
        if c.capped.len > 0: args.full.store(true, moRelaxed)
      elif outcome.failure.cancelled: raise newException(JobCancelledError, "cancelled")
      else:
        inc c.unreadable
        c.others.add path.extractFilename & " (" & (if outcome.failure.msg.len > 0:
          outcome.failure.msg else: outcome.failure.name) & ")"
    let ran = ctx.parallelItems(total, addr args, readStation, take,
      ItemOptions(cost: sizes, budget: int64(mine.budget)))
    if ran.taken < total: raise newException(JobCancelledError, "cancelled")
    let kept = c.rows.len
    if kept > 0:
      ctx.setPhase "looking up what is remembered of " & plural(c.looks.len, "file")
      {.cast(gcsafe).}:
        lookUpSources(c.looks, mine.access)
    ctx.checkCancelled()
    c.units = c.rows.settleUnits(mine.projectUnit)
    let said = sentence(c, mine, kept, total)
    var made: Session = nil
    if kept > 0:
      ctx.setPhase "making the gather"
      {.cast(gcsafe).}:
        made = buildSession(ctx, c, mine)
    ctx.checkCancelled()
    clearCycleRoots() # the UI thread may release the file's objects at once
    if not ctx.commit(): raise newException(JobCancelledError, "cancelled")
    to.post Msg(job: ctx.id, kind: mkGathered, gathered: move made, gatherSaid: said,
      gatherLooks: move c.looks)

func gatherSpec*(ask: GatherAsk): JobSpec =
  ## The job's spec. It names no file in `reads`, as the recorded fold does: each item opens
  ## its own session, so closing or leaving a listed file never cancels the gather.
  JobSpec(title: gatherTitle(ask.line, ask.point), lane: jlBackground)
