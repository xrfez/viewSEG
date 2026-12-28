## The traces selected last, by what identifies them, and where they are in another record.
##
## A selection belongs to the record it was made in, and the edits read it alone. What is kept
## here beside it is only what a window that follows needs to stay on the same traces when the
## plot shows another record or file: each selected trace's receiver station, shot point and
## channel, copied when the user or an agent selects. Nothing found in a record is written
## back, so the answer for one record never depends on the records shown before it, and a
## record without a trace, or without stations, changes nothing here.
##
## In a record with stations a trace is the same by its receiver station (line, point, index,
## component); with none, or when the trace selected had none, by its channel and channel
## set; an auxiliary trace by its auxiliary channel, never a seismic one; in a receiver
## gather, where every trace has one station, by its shot point and its component.
##
## Seismic and Aux share one record. Windows search it in plot order first so the
## visible trace wins when a hidden trace has the same identity.
##
## `findIn` is the search, pure. `LastTraces` also remembers the answer for each plot, with
## what it was worked out from (`RecordStamp`), so a record is searched when it or the
## selection changes and never per frame.

import std/[bitops, hashes, math, tables]
import parseSEG
import ../[channelsets, components, valuetext]

const MaxKept* = 4096
  ## identities kept at most: no window that follows takes more traces (the Spectrum
  ## window's `MaxSpectrumTraces`), and a box over a whole receiver line must not copy keys
  ## for a second on the thread that draws

type
  KeyKind = enum
    kkNone, kkStation, kkShot, kkChannel, kkAuxiliary

  MatchKey = object
    line, point: float64
    index: int32
    component: uint8 ## the station's component; a SEG-D channel's scan type
    kind: KeyKind

  TraceIdentity* = object
    ## What makes a trace the same trace in another record, read from its keys.
    station, shot, channel: MatchKey

  Found* = tuple[traces: seq[int]; missing: string]
    ## Where the traces selected last are in a record: their indices in the file, those a
    ## plot shows in its order, then those it does not show, and which of them the record
    ## lacks ("station 1 112 is not in this record", "... and 2 more are not in this
    ## record"; "" when every one is there, or none was asked for).

  RecordStamp* = object
    ## What a plot's answer was worked out from; two that are equal need one search.
    panel, session, gather, shown, selected: int
    order, source: uint64

  Answer = object
    stamp: RecordStamp
    revision: int ## `LastTraces.revision` when it was worked out
    found: Found

  LastTraces* = object
    ## The identities of the traces selected last; none after Esc. And where each plot's
    ## record has them, as last worked out.
    ids: seq[TraceIdentity]
    revision: int
    answers: seq[Answer] ## by the plot's place among the panels
    asked: int

func hash(key: MatchKey): Hash {.inline.} =
  # `+ 0.0` makes one bit pattern of both zeros, which compare equal
  let line = cast[uint64](key.line + 0.0)
  let point = cast[uint64](key.point + 0.0)
  let tag = (int64(key.index) shl 12) or (int64(key.component) shl 4) or int64(key.kind)
  hash(rotateLeftBits(line, 17) xor point xor cast[uint64](tag))

func `==`(a, b: MatchKey): bool {.inline.} =
  a.kind == b.kind and a.line == b.line and a.point == b.point and a.index == b.index and
    a.component == b.component

func hasStation(keys: TraceKeys): bool {.inline.} =
  keys.isSeismic and not (keys.rcvLine.isNaN or keys.rcvPoint.isNaN)

func stationKey(keys: TraceKeys): MatchKey {.inline.} =
  MatchKey(kind: kkStation, line: keys.rcvLine, point: keys.rcvPoint,
    index: int32(keys.rcvIndex),
    component: (if keys.component == 0: 0'u8 else: componentOf(keys)))

func shotKey(keys: TraceKeys): MatchKey {.inline.} =
  MatchKey(kind: kkShot, line: (if keys.srcLine.isNaN: 0.0 else: keys.srcLine),
    point: keys.srcPoint, index: int32(keys.srcIndex),
    component: (if keys.component == 0: 0'u8 else: componentOf(keys)))

func channelKey(f: SeismicFile; trace: int; keys: TraceKeys): MatchKey {.inline.} =
  if not keys.isSeismic:
    MatchKey(kind: kkAuxiliary, point: keys.channel)
  elif f.kind == skSegd:
    MatchKey(kind: kkChannel, point: keys.channel, index: int32(f.channelSetNumberOf(trace)),
      component: cast[uint8](f.index.entries[trace].scanType))
  else:
    MatchKey(kind: kkChannel, point: keys.channel)

func identityOf*(f: SeismicFile; trace: int): TraceIdentity =
  ## What identifies trace `trace` of `f`, from the keys its index holds in memory (nothing
  ## is read from the file). `trace` must be one the index holds (`addIdentity` checks), and
  ## no job may be writing those keys.
  let keys = f.index.keys[trace]
  result = TraceIdentity()
  if keys.hasStation: result.station = keys.stationKey()
  if keys.isSeismic and not keys.srcPoint.isNaN: result.shot = keys.shotKey()
  if not keys.channel.isNaN: result.channel = f.channelKey(trace, keys)

func addIdentity*(ids: var seq[TraceIdentity]; f: SeismicFile; trace: int) =
  ## Adds what identifies trace `trace` of `f` to `ids`; nothing for a trace its index does
  ## not hold.
  if trace in 0..f.index.keys.high: ids.add identityOf(f, trace)

func keyFor(id: TraceIdentity; receiver, stations: bool): MatchKey {.inline.} =
  if id.channel.kind == kkAuxiliary: id.channel
  elif receiver: id.shot
  elif stations and id.station.kind == kkStation: id.station
  else: id.channel

func inOtherScanType(key: MatchKey; f: SeismicFile; record: Slice[int]): bool =
  ## Whether `record` has the channel and set of `key` in other scan types only.
  result = false
  for t in record:
    let keys = f.index.keys[t]
    if keys.isSeismic and keys.channel == key.point:
      var other = f.channelKey(t, keys)
      if other == key: return false
      other.component = key.component
      if other == key: result = true

func words(key: MatchKey; f: SeismicFile; record: Slice[int]): string =
  ## "station 1 112", "shot 2 1001", "channel 12 in set 2", "auxiliary channel 1"; a
  ## channel that `record` of `f` has in another scan type only is named with its own
  ## ("channel 12 in set 2 of scan type 1", counted from 1).
  case key.kind
  of kkStation, kkShot:
    result = if key.kind == kkShot: "shot " else: "station "
    if key.kind == kkStation or key.line != 0: result.add valueText(key.line) & " "
    result.add valueText(key.point)
    if key.index > 1: result.add " index " & $key.index
    if key.component != 0: result.add " component " & $key.component
  of kkChannel, kkAuxiliary:
    result = if key.kind == kkAuxiliary: "auxiliary channel " else: "channel "
    result.add valueText(key.point)
    if key.index > 0: result.add " in set " & $key.index
    if key.kind == kkChannel and key.inOtherScanType(f, record):
      result.add " of scan type " & $(int(key.component) + 1)
  of kkNone:
    result = "the selected trace"

func keep*(last: var LastTraces; ids: sink seq[TraceIdentity]) =
  ## The traces now selected are `ids` (`MaxKept` of them at most are kept); none forgets.
  last.ids = ids
  if last.ids.len > MaxKept: last.ids.setLen MaxKept
  inc last.revision

func clear*(last: var LastTraces) =
  ## Forgets them (Esc): no trace is looked for in the next record.
  if last.ids.len > 0:
    last.ids.setLen 0
    inc last.revision

func len*(last: LastTraces): int {.inline.} =
  ## How many traces are looked for.
  last.ids.len

func revision*(last: LastTraces): int {.inline.} =
  ## Bumped when what is looked for changes: a window that follows asks again.
  last.revision

iterator candidates(shown: openArray[int]; whole: Slice[int]): int =
  for t in shown:
    if t in whole: yield t
  # Shown traces cannot match again because their keys have already been answered.
  for t in whole: yield t

func findIn*(last: LastTraces; f: SeismicFile; record: Slice[int]; shown: openArray[int];
    receiver: bool): Found =
  ## Find the traces selected last in `record`. Take the first match for each identity,
  ## searching `shown` in plot order, then the whole record in file order. Name the first
  ## missing identity and count the rest, including those of the other plot.
  ## A single seismic station makes this a record with stations. In a receiver gather
  ## (`receiver`), the shot point distinguishes the seismic traces.
  result = (traces: @[], missing: "")
  if last.ids.len > 0:
    let whole = max(record.a, 0)..min(record.b, f.index.keys.high)
    var stations = false
    if not receiver:
      for t in whole:
        if f.index.keys[t].hasStation:
          stations = true
          break
    # each key looked for, and whether a trace has answered it
    var asked = initTable[MatchKey, bool](last.ids.len)
    var kinds: set[KeyKind] = {}
    for id in last.ids:
      let key = id.keyFor(receiver, stations)
      asked[key] = false
      kinds.incl key.kind
    var left = asked.len
    for t in candidates(shown, whole):
      if left == 0: break
      let keys = f.index.keys[t]
      var hit = false
      template take(candidate: MatchKey) =
        asked.withValue(candidate, answered):
          if not answered[]:
            answered[] = true
            hit = true
            dec left
      if keys.isSeismic:
        if kkStation in kinds and keys.hasStation: take(keys.stationKey())
        if kkShot in kinds and not keys.srcPoint.isNaN: take(keys.shotKey())
        if kkChannel in kinds and not keys.channel.isNaN: take(f.channelKey(t, keys))
      elif kkAuxiliary in kinds and not keys.channel.isNaN:
        take(f.channelKey(t, keys))
      if hit: result.traces.add t
    if left > 0:
      # named in the order selected, so the words do not change from record to record
      var first = ""
      for id in last.ids:
        let key = id.keyFor(receiver, stations)
        if not asked[key]:
          first = key.words(f, whole)
          break
      result.missing = first &
        (if left == 1: " is not in this record"
          else: " and " & $(left - 1) & " more are not in this record")

func initRecordStamp*(panel, session, gather, shown, selected: int;
    order, source: uint64): RecordStamp =
  ## The stamp of the record a plot shows: the plot (`panel`), its file (`session`) and
  ## record (`gather`), how many traces its order holds (`shown`, -1 while pending), its
  ## sort and source generations (`order`, `source`), and the selection revision (`selected`).
  RecordStamp(panel: panel, session: session, gather: gather, shown: shown,
    selected: selected, order: order, source: source)

func answered*(last: LastTraces; slot: int; stamp: RecordStamp): bool =
  ## Whether the answer kept for plot `slot` is of `stamp` and of the traces now looked for.
  result = false
  if slot in 0..last.answers.high:
    result = last.answers[slot].revision == last.revision and last.answers[slot].stamp == stamp

proc answer*(last: var LastTraces; slot: Natural; stamp: RecordStamp; found: sink Found) =
  ## Keeps `found` as the answer for plot `slot`, worked out from `stamp`.
  # a slot never answered reads as an answer of revision 0, when nothing was looked for yet:
  # no trace found and none lacking, which is true
  if slot > last.answers.high: last.answers.setLen slot + 1
  last.answers[slot] = Answer(stamp: stamp, revision: last.revision, found: found)
  inc last.asked

func found*(last: LastTraces; slot: int): Found =
  ## The answer kept for plot `slot`; none found and none lacking when there is none.
  result = (traces: @[], missing: "")
  if slot in 0..last.answers.high: result = last.answers[slot].found

func asked*(last: LastTraces): int {.inline.} =
  ## How many answers were kept so far: bumped whenever one may have changed.
  last.asked
