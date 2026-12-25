## The UTC instant of a record's time zero, worked out from the keys of one
## trace: the header time the library decoded and the delay recording time;
## the clock rules and moves "from this record on" go by (`shotTime`); and the
## one place that gives a trace another start (`moveStart`).
##
## SEG-Y and SEG-D give the keys' instant of sample 0 to the microsecond
## (`firstSampleUs`); the time zero is that instant less the delay. A SEG-D
## channel set the headers do not describe has no delay, so the header clock
## itself is the time zero: whole seconds for a general-header clock, and
## `time` rounded once to the microsecond for the Rev 3 time zero. A float64
## in UTC POSIX seconds resolves 2.4e-7 s at present-day values, so that one
## rounding is exact to the microsecond.

import std/[math, options]
import parseSEG
from ./shotlog/cellnumbers import toPosixSeconds
from ./unknownstart import readTraceKeys

proc timeZeroOfRecord*(k: TraceKeys; kind: SeismicKind): Option[int64] =
  ## The UTC microsecond instant of time zero of the record of the trace
  ## with keys `k`, or none for a file without a time, for SEG-2 and other
  ## formats, and for SEG-Y whose delay is unknown. A first sample's clock
  ## with an unknown delay (NaN) is itself the time zero: an unknown delay
  ## counts as zero, as in an open session (`core/unknownstart`).
  if kind notin {skSegd, skSegy}: return none(int64)
  let first = k.firstSampleUs
  if first.isSome:
    let delay = if k.t0Ms.isNaN: 0'i64 else: int64(round(k.t0Ms * 1000.0))
    return some(first.get - delay)
  if kind == skSegd and k.timeOrigin in {toHeaderSeconds, toRecordTimeZero} and
      not k.time.isNaN:
    return some(int64(round(k.time * 1e6)))
  none(int64)

func shotTime*(k: TraceKeys): float64 =
  ## The time zero of the record of the trace with keys `k` in UTC POSIX seconds: what a time
  ## within the record is added to, and the clock a trace rule or a station move "from this
  ## record on" starts at and is compared with. A clock that times the first sample
  ## (`toFirstSample`) is taken back by the delay, as in `timeZeroOfRecord`, so it is the same
  ## number before and after `moveStart`. Any other time is `k.time` itself, unrounded; so is
  ## one without a recorded origin (SEG-2). NaN when the headers give no time.
  let us = if k.timeOrigin == toFirstSample: timeZeroOfRecord(k, skSegd) else: none(int64)
  result = if us.isSome: toPosixSeconds(us.get) else: k.time

proc moveStart*(k: var TraceKeys; t0Ms: float64) =
  ## Gives the trace with keys `k` another start: its sample 0 is now at `t0Ms` ms (finite)
  ## of its record. A clock that times the first sample (`toFirstSample`) moves by the same
  ## amount, so `timeZeroOfRecord` stays the same to the microsecond; any other clock is kept.
  ## An unknown start (NaN) counts as zero.
  if k.timeOrigin == toFirstSample:
    let first = k.firstSampleUs
    if first.isSome:
      let held = if k.t0Ms.isNaN: 0.0 else: k.t0Ms
      let us = first.get - int64(round(held * 1000.0)) + int64(round(t0Ms * 1000.0))
      k.time = toPosixSeconds(us)
      k.noteRecordedTime(toFirstSample, us)
  k.t0Ms = t0Ms

proc timeZeroOfRecord*(f: SeismicFile; trace: int): Option[int64] =
  ## `timeZeroOfRecord` of trace `trace` of an open file. Raises `ValueError`
  ## for a trace out of range, and as `traceKeysInto` does for a file it cannot
  ## read. An unknown trace delay counts as zero.
  var ks: array[1, TraceKeys]
  f.readTraceKeys([trace], ks)
  timeZeroOfRecord(ks[0], f.kind)
