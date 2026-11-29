## A synthetic receiver gather for the first-break tests: one receiver recorded by shots at
## known offsets (the half space of `utils/breakfiles`), each trace with its own known first
## break, in memory as the gather job makes it (`core/receivergather`): one SEG-Y file in bytes
## holding the traces in the order given, a session marked as a gather that names the file and
## the trace each came from.

import std/[os, strutils]
import parseSEG
import parseSEG/model/traceindex
import processSEG/synth
import viewSEG/core/[receivergather, session]
import breakfiles

const Receiver* = (line: 100.0, point: 105.0)

func shotName*(shot: int): string = "shot-" & align($(shot + 1), 2, '0') & ".sgy"
  ## The file shot `shot` (0-based: the offset `offsetOf(shot)`) was recorded in.

func shotTrace*(shot: int): int = 2 + shot mod 9
  ## Its trace number there.

func shotTime*(shot: int): float64 = 1_700_000_000.0 + 60.0 * float64(shot)

proc shotKeys*(shot: int; intervalUs = Dt * 1000): TraceKeys =
  ## The keys of the receiver's trace of shot `shot`: its station, the shot's own source
  ## station and time, and the offset in the header.
  result = initTraceKeys()
  (result.record, result.channel, result.t0Ms, result.intervalUs, result.status) =
    (float64(shot + 1), 5.0, 0.0, intervalUs, tsLive)
  (result.srcLine, result.srcPoint) = (1.0, 1000.0 + float64(shot))
  (result.rcvLine, result.rcvPoint) = (Receiver.line, Receiver.point)
  result.offset = offsetOf(shot)
  result.time = shotTime(shot)

proc shotSamples*(shot: int; lateMs = 0.0): seq[float32] =
  ## The trace of shot `shot`: its Ricker at the true first break (`arrivalMs`), `lateMs` later
  ## when the shot's data are late, in a little noise of its own.
  result = newSeq[float32](Samples)
  result.addRicker(Dt, arrivalMs(offsetOf(shot)) + lateMs + 25, 30, 1.0)
  result.addNoise(0.03, int64(shot + 1))

proc gatherSession*(order: openArray[int]; late: openArray[(int, float64)] = [];
    odd: openArray[(int, float64)] = []): Session =
  ## A gather of the shots in `order` (0-based), as the gather job builds one. `late` gives the
  ## shots whose data arrive late (ms); `odd` the shots whose trace has another sample interval.
  let key = freshGatherKey("receiver 100/105")
  var w = openSeismicWriterBytes(SegyOutputOptions(traceSorting: 6), key)
  var keys: seq[TraceKeys] = @[]
  var paths: seq[string] = @[]
  var fileOf, traceOf: seq[int32] = @[]
  for shot in order:
    var k = shotKeys(shot)
    var lateMs = 0.0
    for (s, ms) in late:
      if s == shot: lateMs = ms
    for (s, us) in odd:
      if s == shot: k.intervalUs = us
    w.writeTrace(k, shotSamples(shot, lateMs))
    keys.add k
    paths.add "/shots" / shotName(shot)
    fileOf.add int32(keys.high)
    traceOf.add int32(shotTrace(shot))
  var bytes = w.finishBytes()
  let size = int64(bytes.len)
  var opened = openSeismicBytes(move bytes, key, keys = true)
  for i, k in keys: opened.mindex.keys[i] = k
  result = newSession(key, opened, size)
  result.asGathered("receiver 100/105", paths, fileOf, traceOf)

type PlacedShot* = tuple[keys: TraceKeys; atMs: float64]
  ## A trace of a gather made to order: its keys and where its first break is.

proc gatherSessionOf*(shots: openArray[PlacedShot]; unitOff: seq[int] = @[]): Session =
  ## A gather of `shots` in the order given, each from a file of its own (`shotName` of its
  ## index in `shots`, record `keys.record`), as the gather job builds one.
  let key = freshGatherKey("receiver 100/105")
  var w = openSeismicWriterBytes(SegyOutputOptions(traceSorting: 6), key)
  var paths: seq[string] = @[]
  var fileOf, traceOf: seq[int32] = @[]
  for i, (k, at) in shots:
    var samples = newSeq[float32](Samples)
    samples.addRicker(Dt, at + 25, 30, 1.0)
    samples.addNoise(0.03, int64(i + 1))
    w.writeTrace(k, samples)
    paths.add "/shots" / shotName(i)
    fileOf.add int32(i)
    traceOf.add int32(shotTrace(i))
  var bytes = w.finishBytes()
  let size = int64(bytes.len)
  var opened = openSeismicBytes(move bytes, key, keys = true)
  for i, shot in shots: opened.mindex.keys[i] = shot.keys
  result = newSession(key, opened, size)
  result.asGathered("receiver 100/105", paths, fileOf, traceOf, unitOff)
