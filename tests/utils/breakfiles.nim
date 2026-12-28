## A synthetic shot over a half space for the first-break overlay's tests: 48
## traces of 2000 ms at 2 ms, the offsets 100 m to 2450 m, a first break at
## 20 ms plus 0.4 ms a metre (2500 m/s) as a Ricker wavelet whose centre lies 25 ms later (a
## 30 Hz Ricker's first motion, as a picker sees it, is some 25 ms before its peak) in a
## little noise, and one trace (`PlantedTrace`) whose data arrive `PlantedMs` late: its
## header is wrong. The offsets are in the headers, or derived from the
## coordinates, or not given (`Geometry`).

import std/[math, os]
import parseSEG
import processSEG/synth
import fixtures

const
  Traces* = 48
  Samples* = 1000
  Dt* = 2.0
  PlantedTrace* = 20 ## its data arrive late by `PlantedMs`: its header is wrong
  PlantedMs* = 80.0

type Geometry* = enum
  gHeaderOffset, gCoordinates, gNothing

func offsetOf*(i: int): float64 = 100.0 + 50.0 * float64(i)

func arrivalMs*(x: float64): float64 =
  ## The true first break: 20 ms plus 0.4 ms a metre (2500 m/s).
  20.0 + 0.4 * x

proc shotSegy*(fx: Fixtures; name: string; geometry: Geometry): string =
  result = fx.dir / name
  var w = openSeismicWriter(result, SegyOutputOptions(traceSorting: 1,
    text: @["C01 first-break overlay test: a shot over a 2500 m/s half space"]))
  var buf = newSeq[float32](Samples)
  for i in 0 ..< Traces:
    for j in 0 ..< Samples: buf[j] = 0
    let late = if i == PlantedTrace: PlantedMs else: 0.0
    buf.addRicker(Dt, arrivalMs(offsetOf(i)) + late + 25, 30, 1.0)
    buf.addNoise(0.03, int64(i + 1))
    var k = initTraceKeys()
    (k.record, k.channel, k.t0Ms, k.intervalUs, k.status) = (1.0, float64(i + 1), 0.0,
      Dt * 1000, tsLive)
    case geometry
    of gHeaderOffset: k.offset = offsetOf(i)
    of gCoordinates:
      # (a source at (0, 0) counts as a header left empty)
      (k.srcX, k.srcY, k.rcvX, k.rcvY) = (1000.0, 500.0, 1000.0 + offsetOf(i), 500.0)
    of gNothing: discard
    w.writeTrace(k, buf)
  let log = w.close()
  doAssert log.len == 0, $log

type Tweak* = proc (i: int; k: var TraceKeys): float64
  ## Sets the keys of trace `i` of `customShot` (they start as `shotSegy`'s: record 1, channel
  ## `i + 1`, the interval `Dt`, the offset `offsetOf(i)`) and returns its first break in ms.

proc earlierShot*(fx: Fixtures; traces = 3; offset = NaN): string =
  ## A record of repeating groups of three traces: a stronger arrival after a detectable
  ## earlier onset, only the earlier arrival, and steady weak noise. Times are in file ms.
  result = fx.dir / "earlier.sgy"
  var w = openSeismicWriter(result, SegyOutputOptions(traceSorting: 1))
  for i in 0 ..< traces:
    let row = i mod 3
    var buf = newSeq[float32](Samples)
    if row < 2: buf.addRicker(Dt, 437, 30, 1.0)
    if row == 0: buf.addRicker(Dt, 505, 30, 20.0)
    buf.addNoise(0.05, int64(row + 1))
    var k = initTraceKeys()
    (k.record, k.channel, k.t0Ms, k.intervalUs, k.status) = (1.0, float64(i + 1), 0.0,
      Dt * 1000, tsLive)
    k.offset = offset
    w.writeTrace(k, buf)
  doAssert w.close().len == 0

proc customShot*(fx: Fixtures; name: string; traces: int; tweak: Tweak; dtMs = Dt): string =
  ## A shot of `traces` traces whose keys and first breaks `tweak` chooses; each trace's data
  ## start at its own `t0Ms`, and carry its wavelet where `tweak` says, in a little noise (a
  ## NaN break: noise alone). The traces are 2000 ms long at `dtMs`.
  result = fx.dir / name
  var w = openSeismicWriter(result, SegyOutputOptions(traceSorting: 1,
    text: @["C01 first-break overlay test: " & name]))
  let samples = int(round(float64(Samples) * Dt / dtMs))
  var buf = newSeq[float32](samples)
  for i in 0 ..< traces:
    var k = initTraceKeys()
    (k.record, k.channel, k.t0Ms, k.intervalUs, k.status) = (1.0, float64(i + 1), 0.0,
      dtMs * 1000, tsLive)
    k.offset = offsetOf(i mod Traces)
    let at = tweak(i, k)
    for j in 0 ..< samples: buf[j] = 0
    if not at.isNaN: buf.addRicker(dtMs, at + 25, 30, 1.0, t0Ms = k.t0Ms)
    buf.addNoise(0.03, int64(i + 1))
    w.writeTrace(k, buf)
  let log = w.close()
  doAssert log.len == 0, $log
