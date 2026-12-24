## The survey: where sources and receivers are, for the map and for linking
## traces to the places they were recorded at. One model, two sources of
## positions, each a `SurveyLayer`:
##
## - **an open file's traces** (`loTraces`): each trace's source and
##   receiver coordinates from the held file's headers, read on a job
##   (`core/surveyjobs`). Station links follow the session keys;
## - **a survey file** (`loSurveyFile`) loaded on its own, with or without a
##   seismic file: SPS source (S) and receiver (R) points, SPS relations (X,
##   O) and SEG P1 shotpoints.
##
## **Positions are per trace**, so land, marine and transition data all
## work: a trace's source and its receiver each become a point of the
## layer, and two become one point only where they repeat, at the same
## station and the same coordinates (a land receiver recorded in every
## shot). A streamer's receivers move with every shot, so each is a point
## of its own. A survey file's station given twice is one point, at the
## coordinates given last (as parseSEG's join takes them).
##
## **Missing and zero coordinates are data:** a position without
## coordinates, or at (0, 0) (a header left empty), is counted
## (`Positions`) and left off the map, and nothing raises.
##
## **Points** (`PointSet`, one per role) are kept in the order of their
## spatial index (`core/spatial`): point `i` of a role is at
## `index.x(i)`, `index.y(i)`, and `nearest` and `within` give point
## numbers. A survey file's points are found by station (`stationPoint`);
## a traces layer keeps, per role, each trace's point and station and the
## traces at each point and station.
##
## **Links** (for linked highlighting): `tracePoints` gives the points a
## trace was recorded at in every layer (its own file's, by trace; the
## survey files', by its stations, filled from the files' relations when
## its keys lack them, as parseSEG's join fills them); `tracesAt` gives the
## traces of the open files recorded at a point. **The join** is
## parseSEG's own: the import reads the survey files into one
## `SurveyGeometry` with `addSps` / `addP1` (`core/surveyjobs`).
##
## Layers are made off the UI thread (the builders below) and do not change
## once made. A join can change the stations that link traces to the survey.
## The Recorded coordinates always come from the trace headers.
## The map's levels of detail (`core/maplod`) are made with the layer, on the
## same worker (`withLevels`).

import std/[algorithm, intsets, math, options, os, strutils, tables, times]
from std/sequtils import anyIt
import parseSEG
import coordreport, crsnames, filekinds, maplod, session, spatial, stationindex
from app/surveyrequest import SpsChoices

export SurveyContent, maplod, spatial

type
  IdTable = object
    ## Open addressing over the ids of a list that grows (0, 1, 2 ...), each
    ## id's hash kept: a million traces are grouped in well under a second,
    ## also in a debug build.
    slots: seq[int32] ## a power of two long; -1 for empty
    hashes: seq[uint64] ## per id

  SurveyLayerId* = distinct int
    ## Names a layer; never reused. `NoSurveyLayer` (0) names none.

  PointRole* = enum
    prSource = "source"
    prReceiver = "receiver"

  LayerOrigin* = enum
    loTraces = "traces"          ## an open file's traces
    loSurveyFile = "survey file" ## an SPS or P1 file
    loShotLog = "shot log"       ## the shots of a shot log whose column map gives positions

  Station* = object
    ## A station: line, point and point index. Line and point are NaN when
    ## not known.
    line*, point*: float64
    index*: int16

  CodedRow* = object
    ## A receiver record of a station given with more than one point code
    ## (`SurveyLayer.codedRows`): its point code's id (`SurveyLayer.pointCodes`)
    ## and coordinates.
    station*: Station
    code*: uint16
    x*, y*: float64

  Positions* = object
    ## What became of the positions of one role of a layer.
    given*: int     ## traces (seismic ones) or records looked at
    placed*: int    ## with coordinates: on the map
    missing*: int   ## without coordinates (or not finite): left off the map
    zero*: int      ## at (0, 0): left off the map
    merged*: int    ## traces: placed at a point an earlier trace has (same station, same place)
    replaced*: int  ## survey files: a station given again (the last one is kept)
    moved*: int     ## survey files: of those, at other coordinates
    noStation*: int ## without a station (line or point unknown, or not a number)

  PointSet* = object
    ## The points of one role of a layer, in the order of `index`.
    index*: SpatialIndex
    z*: seq[float64] ## elevation; NaN when not known
    station*: seq[Station]
    ids: IdTable     ## survey files: the point of each station
    traceStart, traceList: seq[int32]
      ## traces: the traces at point `i` are traceList[traceStart[i] ..< traceStart[i + 1]]

  StationSet = object
    ## A traces layer's stations of one role, and the traces of each
    ## (whether they have coordinates or not).
    keys: seq[StationKey]
    ids: IdTable
    traceStart, traceList: seq[int32]

  SurveyPoints = ref object
    points: array[PointRole, PointSet]
    pointCodes: seq[string]
    receiverCode: seq[uint16]
    codedRows: seq[CodedRow]

  RecordedPositions* = object of RootObj
    ## What the trace headers of an open file say of its positions, taken before a join or a
    ## station move changed the keys. Never changed once its layer is made, so a job given its
    ## address reads it in place (`holdRef`).
    points: array[PointRole, PointSet]
    pointOf: array[PointRole, seq[int32]]
      ## per trace, its point; `Missing` or `Zero` for none
    otherZ: array[PointRole, seq[tuple[trace: int32; z: float64]]]
      ## the traces, ascending, whose header gives another elevation than their point's: they
      ## part when a join finds them other stations (a trace that gives none takes its point's)
    auxLocated: int

  SurveyLayer* = object
    ## Where the sources and receivers of one file are.
    id*: SurveyLayerId
    origin*: LayerOrigin
    kind*: FileKind                         ## the file's kind (a survey kind, or a seismic one)
    path*, name*: string
    size*: int64                            ## survey files: the file's size and time as it was read
    modified*: Time
    session*: SessionId                     ## traces: the open file; `NoSession` for a survey file
    shotLog*: int                           ## shot logs: the loaded log's id; 0 for the others
    order*: int ## survey files: when its load was asked, against another's (larger: later)
    base*: int                              ## traces: the survey-wide id of the file's trace 0
    keysRevision*: int                      ## traces: the revision of the keys that gave its stations
    traces*: int                            ## traces: the file's traces
    links*: uint64                          ## traces: `stationLinks` of those keys
    auxiliary*: int                         ## traces: of those, not seismic (no position taken)
    projectHeld: bool                       ## rebuilt from the project's held records
    positions: SurveyPoints = SurveyPoints()
    recorded: ref RecordedPositions
      ## traces: what the file's headers say; nil for the others
    counts*: array[PointRole, Positions]
    relations*: ref SurveyGeometry
      ## survey files: the SPS relation records (X, O) as parseSEG's join reads
      ## them, empty for none; nil for a traces layer. On the heap, and never
      ## changed once the layer is made, so that a job can read them where
      ## they are (`checkWork`) while the UI thread keeps them alive: a copy
      ## of a large X file's costs a frame
    suppliesX*: bool ## The file supplied source-domain relations before line mapping.
    relationRuns*: int ## X and O records kept
    xRuns*: int ## of those, X records (the source domain's): what records are checked against
    relationRecords*: int ## field records and gathers they describe
    xRecords*, oRecords*: int
      ## of those, the field records the X records describe, and the gathers the O records do
    gridUnit*: GridUnit ## survey files: the unit the SPS header gives
    placed*: CoordReport
      ## survey files: what placing the points into the map's system did (the systems, how
      ## the source was decided, points that could not be placed); empty for a layer that
      ## was not placed
    # The grid report from a later read for a join.
    joinGridWays: Option[seq[BetterWay]]
    headCrs*: HeadCrs
      ## survey files: what the file's headers say of their system (a proposal, set when the
      ## file was read; never applied)
    headUnit*: SurveyUnit ## survey files: the unit its headers say
    headLatLon*: bool ## survey files: its coordinates are angles (headers or records)
    bounds*: Bounds ## of every point
    levels*: array[PointRole, PointLevels]
      ## each role's points for the map, coarser and coarser (`withLevels`)
    shotPointOf: seq[int32] ## shot log: per row, its point (-1 for none)
    stationOf: array[PointRole, seq[int32]] ## traces: per trace, its station (-1 for none)
    stations: array[PointRole, StationSet]
    spsChoices*: SpsChoices
      ## The choices used to read this SPS layer, also used by the spreads job.

  Survey* = object
    ## Every layer: the survey files loaded and the open files' traces.
    layers: seq[SurveyLayer]
    nextId: int
    revision*: int ## bumped when layers are added, replaced or removed

  FoldSurvey* = ref FoldSurveyObj
    ## A pin that keeps the worker's borrowed fold survey alive.
  FoldSurveyObj* = object of RootObj
    ## Holds the map's immutable survey-file positions for a CMP gather job.
    survey: Survey
    relations: ptr SurveyGeometry

  PointRef* = object
    ## A point of a layer.
    layer*: SurveyLayerId
    role*: PointRole
    point*: int

const NoSurveyLayer* = SurveyLayerId(0)

func `==`*(a, b: SurveyLayerId): bool {.borrow.}

func pointCodes*(l: SurveyLayer): lent seq[string] {.inline.} =
  ## The receiver codes, where code id k names entry k - 1, and 0 names no code.
  l.positions.pointCodes

func receiverCode*(l: SurveyLayer): lent seq[uint16] {.inline.} =
  ## Code ids in receiver point order, or empty when no receiver has a code.
  l.positions.receiverCode

func codedRows*(l: SurveyLayer): lent seq[CodedRow] {.inline.} =
  ## All code records of each receiver with several codes, together in file order.
  l.positions.codedRows

func key*(p: PointRef): int {.inline.} =
  ## A number that names `p` alone (for sets of points).
  (int(p.layer) shl 33) or (ord(p.role) shl 32) or p.point
func `$`*(id: SurveyLayerId): string = "survey layer " & $int(id)

func len*(p: PointSet): int {.inline.} =
  ## The number of points.
  p.index.len

func points*(l: SurveyLayer): lent array[PointRole, PointSet] {.inline.} =
  ## The indexed source and receiver points that the layer draws.
  if l.recorded.isNil: result = l.positions.points
  else: result = l.recorded.points

func recorded*(l: SurveyLayer): ref RecordedPositions {.inline.} =
  ## A handle to this traces layer's header positions. Nil for other layers.
  l.recorded

func auxLocated*(l: SurveyLayer): int {.inline.} =
  ## Auxiliary traces whose headers give a source or a receiver position. 0 for a layer that is
  ## not an open file's traces.
  if l.recorded.isNil: 0 else: l.recorded.auxLocated

func xy*(p: RecordedPositions; role: PointRole; trace: int): (float64, float64) {.inline.} =
  ## The header position of a valid trace index of this file. Missing pairs are NaN.
  let at = p.pointOf[role][trace]
  result = (NaN, NaN)
  if at >= 0:
    template index: untyped = p.points[role].index
    result = (index.x(at), index.y(at))

func noStation(): Station {.inline.} = Station(line: NaN, point: NaN)

func known*(s: Station): bool {.inline.} =
  ## Both the line and the point are known.
  not (s.line.isNaN or s.point.isNaN)

func finite(x: float64): bool {.inline.} = abs(x) < Inf

func asStation(k: StationKey): Station {.inline.} =
  Station(line: k.line, point: k.point, index: k.index)

# ------------------------------------------------------------- id tables --

func mix(z: uint64): uint64 {.inline.} =
  # SplitMix64's finaliser: every input bit moves every output bit.
  var v = z
  v = (v xor (v shr 30)) * 0xBF58476D1CE4E5B9'u64
  v = (v xor (v shr 27)) * 0x94D049BB133111EB'u64
  v xor (v shr 31)

func bits(x: float64): uint64 {.inline.} =
  # 0.0 and -0.0 alike.
  if x == 0: 0'u64 else: cast[uint64](x)

proc resize(t: var IdTable; cap: int) =
  t.slots = newSeq[int32](cap)
  for s in t.slots.mitems: s = -1
  let mask = uint64(cap - 1)
  for id, h in t.hashes:
    var at = h and mask
    while t.slots[at] >= 0: at = (at + 1) and mask
    t.slots[at] = int32(id)

proc fitted(hashes: sink seq[uint64]): IdTable =
  ## A table of ids 0 ..< hashes.len, with those hashes.
  result = IdTable(hashes: hashes)
  var cap = 64
  while cap < 2 * result.hashes.len + 2: cap *= 2
  result.resize(cap)

template find(t: IdTable; h: uint64; isSame: untyped): int32 =
  ## The id whose key `isSame` (an expression of `id`) says is the key
  ## hashed to `h`; -1 for none.
  var found = -1'i32
  if t.slots.len > 0:
    let mask = uint64(t.slots.len - 1)
    var at = h and mask
    while found < 0 and t.slots[at] >= 0:
      let id {.inject.} = t.slots[at]
      if t.hashes[id] == h and isSame: found = id
      else: at = (at + 1) and mask
  found

template findOrAdd(t: var IdTable; h: uint64; isSame, addNew: untyped): (int32, bool) =
  ## `find`, and true when found; else runs `addNew` (which adds the key of
  ## id `t.hashes.len` to the caller's list) and gives that id, and false.
  if (t.hashes.len + 1) * 2 > t.slots.len: t.resize(max(64, t.slots.len * 2))
  let mask = uint64(t.slots.len - 1)
  var at = h and mask
  var found = -1'i32
  while found < 0 and t.slots[at] >= 0:
    let id {.inject.} = t.slots[at]
    if t.hashes[id] == h and isSame: found = id
    else: at = (at + 1) and mask
  if found >= 0: (found, true)
  else:
    found = int32(t.hashes.len)
    t.slots[at] = found
    t.hashes.add h
    addNew
    (found, false)

func stationHash(k: StationKey): uint64 {.inline.} =
  mix(bits(k.line) xor mix(bits(k.point) xor (uint64(cast[uint16](k.index)) shl 1)))

func pointHash(station: int32; x, y: float64): uint64 {.inline.} =
  mix(bits(x) xor mix(bits(y) xor (uint64(cast[uint32](station)) shl 7)))

func same(a: StationKey; b: StationKey): bool {.inline.} =
  a.line == b.line and a.point == b.point and a.index == b.index

func same(a: Station; b: StationKey): bool {.inline.} =
  a.line == b.line and a.point == b.point and a.index == b.index

# ------------------------------------------------------------ building --

proc groups(owner: openArray[int32]; count: int; start, list: var seq[int32]) =
  ## The members of each of `count` groups (`owner[member]` is its group,
  ## -1 for none), in member order: group g's are `list[start[g] ..<
  ## start[g + 1]]`.
  start = newSeq[int32](count + 1)
  for g in owner:
    if g >= 0: inc start[g + 1]
  for g in 1 .. count: start[g] += start[g - 1]
  list = newSeq[int32](start[count])
  var fill = start
  for member, g in owner:
    if g >= 0:
      list[fill[g]] = int32(member)
      inc fill[g]

proc indexed(xs, ys, zs: openArray[float64]; stations: openArray[Station]):
    tuple[points: PointSet; rank: seq[int32]] =
  ## Points (`xs[i]`, `ys[i]`) in a spatial index, with their elevations and
  ## stations in its order, and where each given point went.
  var order: seq[int32]
  result.points = PointSet(index: initSpatialIndex(xs, ys, order))
  result.points.z = newSeq[float64](order.len)
  result.points.station = newSeq[Station](order.len)
  result.rank = newSeq[int32](order.len)
  for i, old in order:
    result.points.z[i] = zs[old]
    result.points.station[i] = stations[old]
    result.rank[old] = int32(i)

type
  TracePending = object
    ## One role's points and stations while a traces layer is made.
    xs, ys, zs: seq[float64]
    pointStation: seq[int32] ## per point: its station; -1 for none
    points, stationIds: IdTable
    stations: seq[StationKey]
    last: tuple[x, y, line, point: uint64; index: int16; station, at: int32]
    hasLast: bool

  TraceLayerBuilder* = object
    ## Makes a traces layer from header positions and their station links,
    ## a chunk at a time (`add`), then `finish`.
    layer: SurveyLayer
    pending: array[PointRole, TracePending]
    next: int ## the trace `add` takes next
    zAt: array[PointRole, int] ## `addLinks`: the next of the taken `otherZ`

const
  Missing = -1'i32 ## a position without coordinates
  Zero = -2'i32    ## a position at (0, 0)

func stationLinks*(keys: openArray[TraceKeys]): uint64 =
  ## A number made from the source and receiver stations of `keys`, in their order: another
  ## one when a join changed a station of a trace.
  result = 0
  for k in keys:
    result = mix(result xor bits(k.srcLine))
    result = mix(result xor bits(k.srcPoint))
    result = mix(result xor bits(k.rcvLine))
    result = mix(result xor bits(k.rcvPoint))
    result = mix(result xor (uint64(cast[uint16](k.srcIndex)) shl 16) xor
      uint64(cast[uint16](k.rcvIndex)))

proc initTraceLayerBuilder*(path: string; kind: FileKind; session: SessionId;
    base, traces, keysRevision: int; links: uint64): TraceLayerBuilder =
  ## A builder for the `traces` traces of open file `session` (at `path`), whose trace 0 is
  ## survey-wide trace `base`. `links` is `stationLinks` of all its keys.
  result = TraceLayerBuilder(layer: SurveyLayer(origin: loTraces, kind: kind, path: path,
    name: path.extractFilename, session: session, base: base, traces: traces,
    keysRevision: keysRevision, links: links, recorded: new RecordedPositions))
  for r in PointRole:
    result.layer.recorded.pointOf[r] = newSeq[int32](traces)
    result.layer.stationOf[r] = newSeq[int32](traces)

proc place(b: var TraceLayerBuilder; r: PointRole; t: int; x, y, z, line, point: float64;
    index: int16) =
  ## Trace `t`'s position in role `r`.
  template p: untyped = b.pending[r]
  template c: untyped = b.layer.counts[r]
  inc c.given
  var station, at: int32
  let now = (x: bits(x), y: bits(y), line: bits(line), point: bits(point))
  if p.hasLast and now.x == p.last.x and now.y == p.last.y and now.line == p.last.line and
      now.point == p.last.point and index == p.last.index:
    # As the trace before (a shot's source, a station's other components).
    (station, at) = (p.last.station, p.last.at)
  else:
    station = -1
    if not (line.isNaN or point.isNaN):
      let key = stationKey(line, point, index)
      station = p.stationIds.findOrAdd(stationHash(key), same(p.stations[id], key),
        p.stations.add key)[0]
    if not (finite(x) and finite(y)): at = Missing
    elif x == 0 and y == 0: at = Zero
    else:
      at = p.points.findOrAdd(pointHash(station, x, y), p.xs[id] == x and p.ys[id] == y and
        p.pointStation[id] == station, (p.xs.add x; p.ys.add y; p.zs.add z;
        p.pointStation.add station))[0]
      if p.zs[at].isNaN: p.zs[at] = z
    p.last = (now.x, now.y, now.line, now.point, index, station, at)
    p.hasLast = true
  if station < 0: inc c.noStation
  case at
  of Missing: inc c.missing
  of Zero: inc c.zero
  else:
    inc c.placed
    if z != b.pending[r].zs[at] and not z.isNaN: b.layer.recorded.otherZ[r].add (int32(t), z)
  b.layer.stationOf[r][t] = station
  b.layer.recorded.pointOf[r][t] = at

func hasCoordinates(k: TraceKeys): bool =
  ## Whether the headers give the trace a source or a receiver position (a pair
  ## of numbers, not both 0).
  for (x, y) in [(k.srcX, k.srcY), (k.rcvX, k.rcvY)]:
    if finite(x) and finite(y) and not (x == 0 and y == 0): return true

proc skip(b: var TraceLayerBuilder; t: int) =
  ## Trace `t` has neither a position nor a station.
  for r in PointRole:
    b.layer.recorded.pointOf[r][t] = Missing
    b.layer.stationOf[r][t] = -1

proc checkRoom(b: TraceLayerBuilder; count: int) =
  if b.next + count > b.layer.traces:
    raise newException(ValueError, "more keys than the file has traces")

proc add*(b: var TraceLayerBuilder; keys: openArray[TraceKeys]) =
  ## Takes the next `keys.len` traces: their positions, which must be the headers' own, and
  ## their stations. Raises `ValueError` past the file's last trace.
  b.checkRoom(keys.len)
  for k in keys:
    let t = b.next
    inc b.next
    if k.isSeismic:
      b.place(prSource, t, k.srcX, k.srcY, k.srcZ, k.srcLine, k.srcPoint, k.srcIndex)
      b.place(prReceiver, t, k.rcvX, k.rcvY, k.rcvZ, k.rcvLine, k.rcvPoint, k.rcvIndex)
    else:
      inc b.layer.auxiliary
      if hasCoordinates(k): inc b.layer.recorded.auxLocated
      b.skip(t)

func taken(b: var TraceLayerBuilder; p: RecordedPositions; r: PointRole; t: int):
    tuple[x, y, z: float64] =
  ## The position `p` holds for trace `t`, asked in trace order.
  let at = p.pointOf[r][t]
  if at >= 0:
    result = (p.points[r].index.x(at), p.points[r].index.y(at), p.points[r].z[at])
    if b.zAt[r] < p.otherZ[r].len:
      let other = p.otherZ[r][b.zAt[r]]
      if other.trace == t:
        result.z = other.z
        inc b.zAt[r]
  elif at == Zero: result = (0.0, 0.0, NaN)
  else: result = (NaN, NaN, NaN)

proc addLinks*(b: var TraceLayerBuilder; keys: openArray[TraceKeys]; p: RecordedPositions) =
  ## Takes the next `keys.len` traces: their stations from `keys` and their positions from `p`,
  ## those of the same file's earlier layer. Raises `ValueError` past the file's last trace.
  b.checkRoom(keys.len)
  b.layer.recorded.auxLocated = p.auxLocated
  for k in keys:
    let t = b.next
    inc b.next
    if k.isSeismic:
      let source = b.taken(p, prSource, t)
      b.place(prSource, t, source.x, source.y, source.z, k.srcLine, k.srcPoint, k.srcIndex)
      let receiver = b.taken(p, prReceiver, t)
      b.place(prReceiver, t, receiver.x, receiver.y, receiver.z, k.rcvLine, k.rcvPoint,
        k.rcvIndex)
    else:
      inc b.layer.auxiliary
      b.skip(t)

proc finish*(b: var TraceLayerBuilder): SurveyLayer =
  ## The layer: its points indexed, each point's and station's traces.
  ## Traces never given (`add`) have no position.
  for t in b.next ..< b.layer.traces: b.skip(t)
  result = move b.layer
  for r in PointRole:
    template p: untyped = b.pending[r]
    var stations = newSeq[Station](p.xs.len)
    for i, s in p.pointStation:
      stations[i] = if s >= 0: asStation(p.stations[s]) else: noStation()
    var (points, rank) = indexed(p.xs, p.ys, p.zs, stations)
    template rows: untyped = result.recorded.pointOf[r]
    for at in rows.mitems:
      if at >= 0: at = rank[at]
    groups(rows, points.len, points.traceStart, points.traceList)
    result.counts[r].merged = result.counts[r].placed - points.len
    result.bounds.incl points.index.bounds
    result.recorded.points[r] = move points
    var ss = StationSet(keys: move p.stations, ids: move p.stationIds)
    groups(result.stationOf[r], ss.keys.len, ss.traceStart, ss.traceList)
    result.stations[r] = move ss

# -------------------------------------------------------- survey files --

const SeveralCodes* = high(uint16)
  ## `SurveyLayer.receiverCode` of a station whose records are in `codedRows`

type
  FilePending = object
    ## One role's points while a survey file's layer is made.
    xs, ys, zs: seq[float64]
    stations: seq[Station]
    ids: IdTable
    codes: seq[uint16]               ## receivers: each point's code id (`SeveralCodes`: `coded`)
    coded: Table[int, seq[CodedRow]] ## receivers: the records of stations with several codes

  SurveyFileBuilder* = object
    ## Makes a survey file's layer from its records (`addPoint`,
    ## `addRelations`), then `finish`.
    layer: SurveyLayer
    pending: array[PointRole, FilePending]
    codeIds: Table[string, uint16] ## `layer.pointCodes` → id

proc initSurveyFileBuilder*(path: string; kind: FileKind; size: int64;
    modified: Time; lineNames: openArray[(string, float64)] = [];
    trailingDigits = false): SurveyFileBuilder =
  ## A builder for the survey file at `path`, of `kind`, read at `size`
  ## bytes and `modified`, whose text line names (SPS 1.0, P1) are numbers
  ## as parseSEG's join makes them: `lineNames` mapped, else with
  ## `trailingDigits` the digits they end in (`lineOf`).
  let relations = new SurveyGeometry
  relations[] = initSurveyGeometry()
  relations.trailingDigits = trailingDigits
  for (name, line) in lineNames:
    if not name.isEmptyOrWhitespace and not line.isNaN: relations[].mapLine(name, line)
  SurveyFileBuilder(layer: SurveyLayer(origin: loSurveyFile, kind: kind, path: path,
    name: path.extractFilename, size: size, modified: modified, relations: relations))

func lineOf*(b: SurveyFileBuilder; name: string; numeric: float64): float64 =
  ## The line number of a record whose line field reads `name` (`numeric`
  ## when it is a number), as parseSEG's join resolves it (`resolveLine`,
  ## with the builder's line names and trailing digits); NaN for none.
  b.layer.relations[].resolveLine(name, numeric).get(NaN)

func sameLineNames*(l: SurveyLayer; lineNames: openArray[(string, float64)];
    trailingDigits: bool): bool =
  ## Whether survey file layer `l` was read with these line names and
  ## trailing digits (a text line name may be read otherwise with others).
  if l.relations.isNil: return true
  template g: untyped = l.relations[]
  var n = 0
  for (name, line) in lineNames:
    if not name.isEmptyOrWhitespace and not line.isNaN:
      inc n
      if g.lineNames.getOrDefault(name.strip, NaN) != line: return false
  g.trailingDigits == trailingDigits and g.lineNames.len == n

proc codeIdOf(b: var SurveyFileBuilder; code: string): uint16 =
  ## The id of receiver point code `code` in the layer, added when new; 0 for none, and for
  ## a code past the most ids (a point code is two characters: there are fewer).
  if code.len == 0: return 0
  result = b.codeIds.getOrDefault(code)
  if result == 0 and b.layer.pointCodes.len < int(SeveralCodes) - 1:
    b.layer.positions.pointCodes.add code
    result = uint16(b.layer.pointCodes.len)
    b.codeIds[code] = result

proc addPoint*(b: var SurveyFileBuilder; r: PointRole; line, point: float64; index: int16;
    x, y, z: float64; code = "") =
  ## A point record: station (`line`, `point`, `index`; NaN line or point
  ## for none) at (`x`, `y`) with elevation `z` (NaN when not known), and a
  ## receiver's point `code` ("" for none). A station given before moves to these
  ## coordinates on the map. A receiver station given with another code keeps its
  ## records apart (`codedRows`), as parseSEG's join keeps them.
  template p: untyped = b.pending[r]
  template c: untyped = b.layer.counts[r]
  inc c.given
  let known = not (line.isNaN or point.isNaN)
  if not known: inc c.noStation
  if not (finite(x) and finite(y)): inc c.missing
  elif x == 0 and y == 0: inc c.zero
  else:
    inc c.placed
    let codeId = if r == prReceiver: b.codeIdOf(code) else: 0'u16
    var fresh = true
    if known:
      let key = stationKey(line, point, index)
      let (at, found) = p.ids.findOrAdd(stationHash(key), same(p.stations[id], key),
        (p.xs.add x; p.ys.add y; p.zs.add z; p.stations.add asStation(key)))
      fresh = not found
      if found:
        inc c.replaced
        if p.xs[at] != x or p.ys[at] != y: inc c.moved
        if r == prReceiver and p.codes[at] != codeId:
          if p.codes[at] != SeveralCodes:
            # A second code at the station: its records so far count as one, the last.
            p.coded[at] = @[CodedRow(station: p.stations[at], code: p.codes[at],
              x: p.xs[at], y: p.ys[at])]
            p.codes[at] = SeveralCodes
          p.coded[at].add CodedRow(station: p.stations[at], code: codeId, x: x, y: y)
        (p.xs[at], p.ys[at], p.zs[at]) = (x, y, z)
    if fresh and not known:
      # A point of its own: a hash that never matches a station's key.
      discard p.ids.findOrAdd(mix(uint64(p.xs.len) + 0x9E3779B97F4A7C15'u64), false,
        (p.xs.add x; p.ys.add y; p.zs.add z; p.stations.add noStation()))
    if r == prReceiver and p.codes.len < p.xs.len: p.codes.add codeId

func suppliesX*(f: SpsFile; domain: RelationDomain): bool {.inline.} =
  ## Whether this parsed part supplies X records, including unmapped lines.
  domain == rdSource and f.relations.anyIt(it.recordType != 'O')

proc addRelations*(b: var SurveyFileBuilder; f: var SpsFile;
    xDomain = xRecordDomain(f.name)) =
  ## The relation records (X, O) of `f`, part of an SPS file, as parseSEG's
  ## join reads them (its point records are left alone: `addPoint` takes
  ## them; they are out of `f` meanwhile, not copied); and its grid unit,
  ## when it gives one. Its X records are of `xDomain` (by the file's name
  ## unless the caller knows better: the store keeps it).
  ## Records X supply before mapping can drop a relation.
  if f.relations.len > 0:
    b.layer.suppliesX = b.layer.suppliesX or f.suppliesX(xDomain)
    var points = move f.points
    try: b.layer.relations[].addSps(f, xDomain)
    finally: f.points = move points
  if not b.layer.gridUnit.known: b.layer.gridUnit = f.gridUnit

proc reserveRelations*(b: var SurveyFileBuilder; records: int; domain = rdSource) =
  ## Room for about `records` more relation records (a large X file's,
  ## guessed from its size), where parseSEG can make it: the memory of a
  ## list that grows by copies stays with the program.
  when compiles(b.layer.relations[].reserveRelations(records, domain)):
    b.layer.relations[].reserveRelations(records, domain)

func relationsLog*(b: SurveyFileBuilder): lent DiagLog {.inline.} =
  ## What parseSEG's join said of the relations taken so far.
  b.layer.relations[].log

proc finish*(b: var SurveyFileBuilder): SurveyLayer =
  ## The layer: its points indexed and found by station.
  result = move b.layer
  for r in PointRole:
    template p: untyped = b.pending[r]
    var (points, rank) = indexed(p.xs, p.ys, p.zs, p.stations)
    if r == prReceiver and result.pointCodes.len > 0:
      result.positions.receiverCode = newSeq[uint16](rank.len)
      for i, at in rank: result.positions.receiverCode[at] = p.codes[i]
      var several = newSeqOfCap[int](p.coded.len)
      for at in p.coded.keys: several.add at
      several.sort # (the file's order of their stations, whatever the table's)
      for at in several: result.positions.codedRows.add move p.coded[at]
    var hashes = newSeq[uint64](points.len)
    for i, s in points.station:
      hashes[i] = if s.known: stationHash(stationKey(s.line, s.point, s.index))
                  else: mix(uint64(i) + 0x9E3779B97F4A7C15'u64)
    points.ids = fitted(hashes)
    result.bounds.incl points.index.bounds
    result.positions.points[r] = move points
  result.xRuns = result.relations[].relationCount(rdSource) # (a count walks them all)
  result.relationRuns = result.xRuns + result.relations[].relationCount(rdReceiver)
  var records = 0
  for d in RelationDomain:
    var n = 0
    when compiles(result.relations[].recordCount(d)):
      n = result.relations[].recordCount(d)
    else:
      for _ in result.relations[].records(d): inc n # (sorts them)
    records += n
    if d == rdSource: result.xRecords = n else: result.oRecords = n
  result.relationRecords = records

type
  ShotLayerBuilder* = object
    ## Makes the layer of a shot log's shots (sources only), a row at a
    ## time (`addShot`), then `finish`. Every placed row is a point of its
    ## own: two shots at one spot are two points a click can tell apart.
    layer: SurveyLayer
    xs, ys, zs: seq[float64]
    stations: seq[Station]
    rowOf: seq[int32] ## per point: its row, in the order given

proc initShotLayerBuilder*(path, name: string; log: int): ShotLayerBuilder =
  ## A builder for the shots of loaded shot log `log`, read from `path`.
  ShotLayerBuilder(layer: SurveyLayer(origin: loShotLog, kind: fkUnknown, path: path,
    name: name, shotLog: log))

proc addShot*(b: var ShotLayerBuilder; line, point, x, y, z: float64) =
  ## The next row: its source line and shot point (NaN for none) and its
  ## position (`x`, `y`) with elevation `z` (NaN when not known). A row
  ## without finite coordinates, or at (0, 0), is counted and left off.
  template c: untyped = b.layer.counts[prSource]
  let row = b.layer.traces
  inc b.layer.traces
  inc c.given
  if line.isNaN or point.isNaN: inc c.noStation
  if not (finite(x) and finite(y)): inc c.missing
  elif x == 0 and y == 0: inc c.zero
  else:
    inc c.placed
    b.xs.add x
    b.ys.add y
    b.zs.add z
    b.stations.add(if line.isNaN or point.isNaN: noStation()
                   else: Station(line: line, point: point))
    b.rowOf.add int32(row)

proc finish*(b: var ShotLayerBuilder): SurveyLayer =
  ## The layer: its points indexed, each point's row.
  result = move b.layer
  var (points, rank) = indexed(b.xs, b.ys, b.zs, b.stations)
  result.shotPointOf = newSeq[int32](result.traces)
  for row in result.shotPointOf.mitems: row = -1
  for i, row in b.rowOf: result.shotPointOf[row] = rank[i]
  groups(result.shotPointOf, points.len, points.traceStart, points.traceList)
  result.bounds.incl points.index.bounds
  result.positions.points[prSource] = move points

iterator shotRows*(l: SurveyLayer; point: int): int =
  ## Shot log layer `l`: the rows of its log at source point `point`.
  if l.origin == loShotLog and point in 0 ..< l.points[prSource].len:
    let p = addr l.points[prSource]
    for i in p.traceStart[point] ..< p.traceStart[point + 1]: yield int(p.traceList[i])

func shotPoint*(l: SurveyLayer; row: int): int =
  ## Shot log layer `l`: the source point of its log's row `row`; -1 for a row
  ## without a position, one out of range, and another kind of layer.
  if l.origin == loShotLog and row in 0 ..< l.shotPointOf.len: int(l.shotPointOf[row])
  else: -1

proc withLevels*(l: var SurveyLayer) =
  ## Makes the map's levels of detail of each role's points (on the worker
  ## that made the layer: a million points take a few tens of ms).
  for r in PointRole: l.levels[r] = buildLevels(l.points[r].index)

# ------------------------------------------------------- finding points --

func stationPoint*(l: SurveyLayer; r: PointRole; s: Station): int =
  ## The point of station `s` in survey file layer `l`, as parseSEG's join
  ## finds a station: the same index, else one given for any index (0), else
  ## for a station without an index (0), the first position (1). -1 for
  ## none, for a station not known, and in a traces layer.
  result = -1
  if l.origin != loSurveyFile or not s.known: return
  for indexTry in stationIndexTries(s.index):
    let key = stationKey(s.line, s.point, indexTry)
    let at = l.points[r].ids.find(stationHash(key), same(l.points[r].station[id], key))
    if at >= 0: return at

func pointOf*(l: SurveyLayer; r: PointRole; trace: int): int =
  ## Traces layer `l`: the point of its file's trace `trace` (an index in
  ## the file) in role `r`; -1 for none (no coordinates, auxiliary, out of
  ## range, or a survey file's layer).
  result = -1
  if not l.recorded.isNil:
    if trace in 0 ..< l.recorded.pointOf[r].len:
      result = max(int(l.recorded.pointOf[r][trace]), -1)

func stationOf*(l: SurveyLayer; r: PointRole; trace: int): Station =
  ## Traces layer `l`: the station of its file's trace `trace` in role `r`;
  ## not known for none.
  result = noStation()
  if l.origin == loTraces and trace in 0 ..< l.stationOf[r].len:
    let s = l.stationOf[r][trace]
    if s >= 0: result = asStation(l.stations[r].keys[s])

iterator tracesAt*(l: SurveyLayer; r: PointRole; point: int): int =
  ## Traces layer `l`: the traces (indices in its file) at `point` of role
  ## `r`, in file order.
  if l.origin == loTraces and point in 0 ..< l.points[r].len:
    let p = addr l.points[r]
    for i in p.traceStart[point] ..< p.traceStart[point + 1]: yield int(p.traceList[i])

func stationCount*(l: SurveyLayer; r: PointRole): int =
  ## Traces layer `l`: the stations of its traces in role `r`, with
  ## coordinates or not.
  l.stations[r].keys.len

iterator stationTraces*(l: SurveyLayer; r: PointRole; s: Station): int =
  ## Traces layer `l`: the traces (indices in its file) whose station in
  ## role `r` is `s`, as parseSEG's join matches them: the same index; a
  ## station of the first position (1) also takes traces without an index
  ## (0), and one for any index (0) takes every index.
  if l.origin == loTraces and s.known:
    let ss = addr l.stations[r]
    # (an array, not a seq: a box of half a million points asks this for each)
    var indices: array[10, int16]
    var n = 0
    if s.index == 0:
      for i in 0'i16 .. 9'i16: indices[i] = i
      n = 10
    elif s.index == 1: (indices[0], indices[1], n) = (1'i16, 0'i16, 2)
    else: (indices[0], n) = (s.index, 1)
    for index in indices.toOpenArray(0, n - 1):
      let key = stationKey(s.line, s.point, index)
      let at = ss.ids.find(stationHash(key), same(ss.keys[id], key))
      if at >= 0:
        for i in ss.traceStart[at] ..< ss.traceStart[at + 1]: yield int(ss.traceList[i])

# --------------------------------------------------------------- survey --

func layers*(s: Survey): lent seq[SurveyLayer] {.inline.} =
  ## Every layer: survey files in the order they were loaded, and open files' traces.
  s.layers

proc foldSurvey*(s: Survey): FoldSurvey =
  ## Pins the positions and first relation set used by the map fold for a worker.
  ## Survey file positions are immutable once the layer has been built.
  result = FoldSurvey()
  for i in 0..<s.layers.len:
    template layer: untyped = s.layers[i]
    if layer.origin == loSurveyFile:
      result.survey.layers.add SurveyLayer(origin: loSurveyFile, positions: layer.positions,
        relations: layer.relations)
      if result.relations == nil and layer.xRuns > 0:
        result.relations = addr layer.relations[]

func foldLayers*(s: FoldSurveyObj): lent Survey {.inline.} =
  ## View the survey-file positions without copying them.
  s.survey

func foldRelations*(s: FoldSurveyObj): ptr SurveyGeometry {.inline.} =
  ## The pinned X relations, or nil when the survey has none.
  s.relations

func latestGridWays*(layer: SurveyLayer): lent seq[BetterWay] =
  ## The more accurate operations the newest read found to require missing grid files.
  if layer.joinGridWays.isSome: return layer.joinGridWays.get
  layer.placed.better

proc setJoinGridWays*(s: var Survey; i: int; ways: seq[BetterWay]) =
  ## Records the grid report from a join for layer `i` without changing its mapped points.
  s.layers[i].joinGridWays = some(ways)

func find*(s: Survey; id: SurveyLayerId): int =
  ## The index of layer `id` in `layers`; -1 for none.
  for i, l in s.layers:
    if l.id == id: return i
  -1

func findFile*(s: Survey; path: string): int =
  ## The index of the layer of survey file `path`; -1 when it is not loaded.
  for i, l in s.layers:
    if l.origin == loSurveyFile and l.path == path: return i
  -1

func findShotLog*(s: Survey; log: int): int =
  ## The index of the layer of loaded shot log `log`; -1 for none.
  for i, l in s.layers:
    if l.origin == loShotLog and l.shotLog == log: return i
  -1

func findTraces*(s: Survey; session: SessionId): int =
  ## The index of the traces layer of open file `session`; -1 for none.
  for i, l in s.layers:
    if l.origin == loTraces and l.session == session: return i
  -1

func contents*(l: SurveyLayer): set[SurveyContent] =
  ## The kinds of record a survey file's layer holds; empty for any other layer.
  if l.origin != loSurveyFile: return {}
  if l.counts[prReceiver].given > 0: result.incl scReceivers
  if l.counts[prSource].given > 0: result.incl scSources
  if l.xRuns > 0: result.incl scXRecords
  if l.relationRuns > l.xRuns: result.incl scORecords

func kindsText*(c: set[SurveyContent]; joiner = "and"): string =
  ## The kinds in `c` as the messages say them: "R", "R and S", "R, S and X".
  var names: seq[string] = @[]
  for k in c: names.add $k
  if names.len <= 1: return names.join("")
  names[0 ..< names.len - 1].join(", ") & " " & joiner & " " & names[^1]

func held*(s: Survey): set[SurveyContent] =
  ## The kinds of record the loaded survey files hold.
  for i in 0 ..< s.layers.len: result = result + s.layers[i].contents

func clashes*(old, layer: SurveyLayer): bool =
  ## Whether survey file layer `old` goes when `layer` is loaded: the same file, or one
  ## that holds a kind of record `layer` holds (one file of each kind is loaded).
  old.origin == loSurveyFile and not old.projectHeld and
    (old.path == layer.path or (old.contents * layer.contents) != {})

func supersededBy*(s: Survey; layer: SurveyLayer): int =
  ## The index of a loaded survey file's layer that was asked for after `layer` and holds
  ## one of its kinds (or is its file): `layer` is not kept then; -1 for none.
  if layer.origin != loSurveyFile: return -1
  for i in 0 ..< s.layers.len:
    if s.layers[i].order > layer.order and s.layers[i].clashes(layer): return i
  -1

proc add*(s: var Survey; layer: sink SurveyLayer; replaced: var seq[SurveyLayer];
    held = false): SurveyLayerId =
  ## Adds `layer` under a new id, which it returns. It takes the place of the layer of the
  ## same open file's traces, and of every survey file's layer of the same file or holding
  ## a kind of record it holds (whole, whatever else that holds): the first at its place.
  ## The layers it replaces are moved into `replaced` (else empty), to be put back
  ## (`putBack`). Held layers are already disjoint by station and code.
  replaced.setLen 0
  inc s.nextId
  result = SurveyLayerId(s.nextId)
  layer.id = result
  layer.projectHeld = held
  var at = -1
  var k = 0
  while k < s.layers.len:
    let hit = case layer.origin
      of loSurveyFile: not held and s.layers[k].clashes(layer)
      of loTraces: s.layers[k].origin == loTraces and s.layers[k].session == layer.session
      of loShotLog: s.layers[k].origin == loShotLog and s.layers[k].shotLog == layer.shotLog
    if hit:
      if at < 0: at = k
      replaced.add move s.layers[k]
      if at != k: s.layers.delete k else: inc k
    else: inc k
  if at >= 0: s.layers[at] = layer
  else: s.layers.add layer
  inc s.revision

proc add*(s: var Survey; layer: sink SurveyLayer): SurveyLayerId =
  ## As `add`, the layers replaced dropped.
  var replaced: seq[SurveyLayer] = @[]
  s.add(layer, replaced)

func clashIndex*(s: Survey; layer: SurveyLayer): int =
  ## The index of a loaded survey file's layer `layer` would replace; -1 for none.
  if layer.origin != loSurveyFile: return -1
  for i in 0 ..< s.layers.len:
    if s.layers[i].clashes(layer): return i
  -1

proc putBack*(s: var Survey; id: SurveyLayerId; layers: sink seq[SurveyLayer]):
    seq[SurveyLayer] =
  ## Puts `layers` (what `add` replaced, with their own ids) back: the first in the place
  ## of layer `id` (which goes), the others after the last, or all at the end when `id` is
  ## gone. A layer that clashes with one loaded since (not `id`'s) is not put back: those
  ## are returned.
  var at = s.find(id)
  if at >= 0: s.layers.delete at
  for l in layers:
    if s.clashIndex(l) >= 0:
      result.add l
    elif at >= 0:
      s.layers.insert(l, at)
      at = -1
    else: s.layers.add l
  inc s.revision

proc remove*(s: var Survey; id: SurveyLayerId): bool =
  ## Takes layer `id` out; false when there is none.
  let i = s.find(id)
  result = i >= 0
  if result:
    s.layers.delete(i)
    inc s.revision

func bounds*(s: Survey): Bounds =
  ## Of every point of every layer; empty for none.
  result = Bounds() # a result starts zeroed, not at the fields' defaults
  for l in s.layers: result.incl l.bounds

func tracePoints*(s: Survey; trace: int; keys: TraceKeys): seq[PointRef] =
  ## Where survey-wide trace `trace`, whose keys are `keys` (as a tile
  ## carries them), was recorded, in every layer: its own source and
  ## receiver points in its file's traces layer, and the points of its
  ## source and receiver stations in each survey file's layer. Stations the
  ## keys lack are filled from the survey files' relations, as parseSEG's
  ## join fills them (`joinStations`).
  var k = keys
  for l in s.layers:
    if l.relationRuns > 0 and (k.srcLine.isNaN or k.srcPoint.isNaN or k.rcvLine.isNaN or
        k.rcvPoint.isNaN):
      discard joinStations(k, l.relations[])
  let ends = [Station(line: k.srcLine, point: k.srcPoint, index: k.srcIndex),
    Station(line: k.rcvLine, point: k.rcvPoint, index: k.rcvIndex)]
  for l in s.layers:
    for r in PointRole:
      let at = case l.origin
        of loTraces: l.pointOf(r, trace - l.base)
        of loSurveyFile: l.stationPoint(r, ends[ord(r)])
        of loShotLog: -1 # a shot log's shots are not linked to traces
      if at >= 0: result.add PointRef(layer: l.id, role: r, point: at)

func tracePointsOf*(s: Survey; trace: int): seq[PointRef] =
  ## Where survey-wide trace `trace` was recorded, as its own file's traces
  ## layer has it: its source and receiver points there, and the points of
  ## those stations in each survey file's layer. None while its file's
  ## positions are not read. (`tracePoints` also fills stations the keys
  ## lack from the relation files.)
  var own = -1
  for i, l in s.layers:
    if l.origin == loTraces and trace in l.base ..< l.base + l.traces: own = i
  if own < 0: return
  template l: untyped = s.layers[own]
  let t = trace - l.base
  for r in PointRole:
    let at = l.pointOf(r, t)
    if at >= 0: result.add PointRef(layer: l.id, role: r, point: at)
    let st = l.stationOf(r, t)
    if st.known:
      for m in s.layers:
        if m.origin == loSurveyFile:
          let p = m.stationPoint(r, st)
          if p >= 0: result.add PointRef(layer: m.id, role: r, point: p)

proc recordPoints*(s: Survey; base: int; traces: Slice[int];
    domain = rdSource; fixed = StationKey(); hasFixed = false;
    made: ref SurveyGeometry = nil): seq[PointRef] =
  ## Where the traces `traces` (indices in the open file whose trace 0 is
  ## survey-wide `base`: a gather) were recorded, each point once: their
  ## points in the file's traces layer and the points of their stations in
  ## each survey file's layer. Where none of them names a station (headers
  ## with a record and a channel only), the stations the loaded relation
  ## files give the station `fixed` stand in for theirs, when `hasFixed`:
  ## the X records of a source station (`domain` `rdSource`: a shot) or the
  ## O records of a receiver station (`rdReceiver`: a receiver gather). The
  ## records are found by that station only, never by a record number. A run
  ## of such a record whose fixed station is another line or point is not
  ## this station's (a number two sources share). The
  ## records are the first loaded survey file's of `domain`, else `made`
  ## (the O records derived from the X records, as the map's box uses them).
  ## None while the file's positions are not read.
  var own = -1
  for i in 0 ..< s.layers.len:
    if s.layers[i].origin == loTraces and s.layers[i].base == base: own = i
  if own < 0: return
  var seen: IntSet
  var stations: array[PointRole, seq[Station]]
  var named: array[PointRole, IntSet]
  template keep(p: PointRef) =
    if p.key notin seen:
      seen.incl p.key
      result.add p
  block:
    template l: untyped = s.layers[own]
    for t in max(traces.a, 0) .. min(traces.b, l.traces - 1):
      for r in PointRole:
        let at = l.recorded.pointOf[r][t]
        if at >= 0: keep(PointRef(layer: l.id, role: r, point: int(at)))
        let st = l.stationOf[r][t]
        if st >= 0 and st notin named[r]:
          named[r].incl st
          stations[r].add asStation(l.stations[r].keys[st])
  if stations[prSource].len + stations[prReceiver].len == 0 and hasFixed:
    var given: array[PointRole, IntSet] # by station hash: each once
    template plan(r: PointRole; k: StationKey) =
      let h = int(stationHash(k) shr 1)
      if h notin given[r]:
        given[r].incl h
        stations[r].add asStation(k)
    let fixedRole = if domain == rdSource: prSource else: prReceiver
    let plannedRole = if domain == rdSource: prReceiver else: prSource
    var g: ref SurveyGeometry = nil
    for i in 0 ..< s.layers.len:
      template m: untyped = s.layers[i]
      if g.isNil and m.origin == loSurveyFile and
          (if domain == rdSource: m.xRuns > 0 else: m.relationRuns > m.xRuns):
        g = m.relations
    if g.isNil: g = made
    if not g.isNil:
      let here = stationKey(fixed.line, fixed.point, 0)
      for record in g[].recordsAt(fixed, domain):
        for run in g[].relationRuns(record, domain):
          if run.fixed.line == here.line and run.fixed.point == here.point:
            plan(fixedRole, run.fixed)
            for k in 0 ..< run.stations: plan(plannedRole, run.station(k))
  for r in PointRole:
    for st in stations[r]:
      for i in 0 ..< s.layers.len:
        if s.layers[i].origin == loSurveyFile:
          let p = s.layers[i].stationPoint(r, st)
          if p >= 0: keep(PointRef(layer: s.layers[i].id, role: r, point: p))

proc lineRange*(s: Survey; a, b: PointRef): seq[PointRef] =
  ## The points from `a` to `b` along their line: the points of `b`'s layer
  ## and role whose station is on the line of both, its point between
  ## theirs, in the order of the points (what a Shift + click from `a` to
  ## `b` selects). `b` alone when the two are of other layers or roles, not
  ## on one line, or either has no station.
  result = @[b]
  if a.layer != b.layer or a.role != b.role: return
  let i = s.find(b.layer)
  if i < 0: return
  template ps: untyped = s.layers[i].points[b.role]
  if a.point notin 0 ..< ps.len or b.point notin 0 ..< ps.len: return
  let (sa, sb) = (ps.station[a.point], ps.station[b.point])
  if not (sa.known and sb.known) or sa.line != sb.line: return
  let (lo, hi) = (min(sa.point, sb.point), max(sa.point, sb.point))
  var found: seq[(float64, int16, int)]
  for j in 0 ..< ps.len:
    let st = ps.station[j]
    if st.line == sa.line and st.point >= lo and st.point <= hi: found.add (st.point, st.index, j)
  found.sort()
  result.setLen 0
  for (_, _, j) in found: result.add PointRef(layer: b.layer, role: b.role, point: j)

func tracesAt*(s: Survey; at: PointRef): seq[int] =
  ## The survey-wide ids of the open files' traces recorded at point `at`:
  ## a traces layer's point, its traces; a survey file's point, the traces
  ## of every open file whose station it is.
  let i = s.find(at.layer)
  if i < 0 or at.point notin 0 ..< s.layers[i].points[at.role].len: return
  template l: untyped = s.layers[i]
  case l.origin
  of loTraces:
    for t in l.tracesAt(at.role, at.point): result.add l.base + t
  of loSurveyFile:
    let st = l.points[at.role].station[at.point]
    for m in s.layers:
      for t in m.stationTraces(at.role, st): result.add m.base + t
  of loShotLog: discard

func tracesAt*(s: Survey; points: openArray[PointRef]): seq[int] =
  ## The traces recorded at any of `points`, each once (a survey file's
  ## point and a file's own position on one spot have the same), in the
  ## order found: what selecting the points selects.
  var seen = initIntSet()
  var traceLayers = false # (without one, no point has a trace: nothing is looked up)
  for l in s.layers.toOpenArray(0, s.layers.high):
    if l.origin == loTraces: traceLayers = true
  if not traceLayers: return
  var last = (NoSurveyLayer, -1)
  for p in points:
    if p.layer != last[0]: last = (p.layer, s.find(p.layer))
    let i = last[1]
    if i >= 0 and p.point in 0 ..< s.layers[i].points[p.role].len:
      template l: untyped = s.layers[i]
      case l.origin
      of loTraces:
        for t in l.tracesAt(p.role, p.point):
          if not seen.containsOrIncl(l.base + t): result.add l.base + t
      of loSurveyFile:
        let st = l.points[p.role].station[p.point]
        for m in s.layers.toOpenArray(0, s.layers.high):
          if m.origin == loTraces:
            for t in m.stationTraces(p.role, st):
              if not seen.containsOrIncl(m.base + t): result.add m.base + t
      of loShotLog: discard

# -------------------------------------------------------------- in words --

func plural(n: int; one, many: string): string =
  $n & " " & (if n == 1: one else: many)

func problems*(l: SurveyLayer): seq[string] =
  ## What was left off the map, or taken twice, in plain words; none when
  ## every position was placed.
  let what = case l.origin
    of loTraces: ("trace", "traces")
    of loSurveyFile: ("record", "records")
    of loShotLog: ("shot", "shots")
  for r in PointRole:
    let c = l.counts[r]
    let role = $r
    if c.missing > 0:
      result.add plural(c.missing, what[0], what[1]) & " without " & role & " coordinates"
    if c.zero > 0:
      result.add plural(c.zero, what[0], what[1]) & " with the " & role & " at (0, 0)"
    if l.origin == loSurveyFile and c.replaced > 0:
      result.add plural(c.replaced, role & " station", role & " stations") & " given again" &
        (if c.moved > 0: " (" & $c.moved & " at other coordinates: the last is kept)" else: "")

func summary*(l: SurveyLayer): string =
  ## What the layer holds, in plain words: "6385 receiver points",
  ## "72 traces at 3 source and 24 receiver points".
  var parts: seq[string]
  for r in PointRole:
    if l.counts[r].given > 0 or l.points[r].len > 0:
      parts.add plural(l.points[r].len, $r & " point", $r & " points")
  if l.xRuns > 0:
    parts.add plural(l.xRuns, "X record", "X records") & " for " &
      plural(l.xRecords, "field record", "field records")
  if l.relationRuns > l.xRuns:
    parts.add plural(l.relationRuns - l.xRuns, "O record", "O records") & " for " &
      plural(l.oRecords, "receiver gather", "receiver gathers")
  if l.origin == loTraces:
    result = plural(l.traces, "trace", "traces") & " at " &
      (if parts.len == 0: "no point" else: parts.join(" and "))
  elif l.origin == loShotLog:
    result = plural(l.traces, "shot", "shots") & ", " &
      $l.points[prSource].len & " placed on the map"
  elif parts.len == 0: result = "no point and no relation"
  else: result = parts.join(", ")
