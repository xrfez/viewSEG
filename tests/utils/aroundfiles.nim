## A synthetic shot for the display scope "each trace, around the first break": each trace
## holds a weak onset (a 30 Hz Ricker, amplitude 1) at its first break over a half space, and
## a burst `BurstGapMs` later that is `BurstGain` times stronger, in a little noise. A few
## traces have no offset (`NoOffset`: their onset is where their place in the spread puts
## it), and `LaterStart` traces start 40 ms later on their own time axis (a header
## alignment, so the model bar is drawn 40 ms earlier than the file's time).

import std/[math, options, os]
import parseSEG
import processSEG/synth
import fixtures

const
  Traces* = 60
  Samples* = 1000
  Dt* = 2.0
  BurstGapMs* = 60.0           ## the burst's centre this long after the onset's
  BurstGain* = 20.0
  NoOffset* = [10, 11, 30, 59] ## 10, 11 and 30 have neighbours on both sides; 59 has none
  LaterStart* = [3, 4, 5, 20]
  LaterMs* = 40.0
  FirstComponent* = 12         ## the trace code of trace 0 in a shot with a `firstStart`
  ShortEndMs* = 205.0          ## where the short trace ends: inside the window around its break

func offsetOf*(i: int): float64 = 100.0 + 40.0 * float64(i)

func arrivalMs*(i: int): float64 =
  ## The true first break of trace `i`: 20 ms plus 0.4 ms a metre.
  20.0 + 0.4 * offsetOf(i)

func startOf*(i: int): float64 =
  ## The time of trace `i`'s first sample on its own axis.
  if i in LaterStart: LaterMs else: 0.0

proc aroundShot*(fx: Fixtures; name: string; offsets = true; alignment = false;
    flat: openArray[int] = []; shortTrace = -1; noOffset: openArray[int] = NoOffset;
    firstStart = none(float64)): string =
  ## The shot in file `name`; `offsets` false leaves every offset unset (no model),
  ## else those of the traces in `noOffset`;
  ## `alignment` makes `LaterStart` traces start later; the traces in `flat` hold zeros only (a
  ## window around their break has a level of zero);
  ## trace `shortTrace` ends at `ShortEndMs`;
  ## `firstStart` puts trace 0 on `FirstComponent`, the others on 13, and starts it at that
  ## time in ms.
  result = fx.dir / name
  var w = openSeismicWriter(result, SegyOutputOptions(traceSorting: 1,
    text: @["C01 normalising around the first break: a weak onset, then a burst"]))
  var buf = newSeq[float32](Samples)
  for i in 0 ..< Traces:
    var k = initTraceKeys()
    (k.record, k.channel, k.intervalUs, k.status) = (1.0, float64(i + 1), Dt * 1000, tsLive)
    k.t0Ms = if alignment: startOf(i) else: 0.0
    if firstStart.isSome:
      k.traceCode = if i == 0: FirstComponent else: 13
      if i == 0: k.t0Ms = firstStart.get
    if offsets and i notin noOffset: k.offset = offsetOf(i)
    for j in 0 ..< Samples: buf[j] = 0
    # the onset's peak is 25 ms after its first motion, as a 30 Hz Ricker's is
    if i notin flat: buf.addRicker(Dt, arrivalMs(i) + 25, 30, 1.0, t0Ms = k.t0Ms)
    if i notin flat:
      buf.addRicker(Dt, arrivalMs(i) + 25 + BurstGapMs, 30, BurstGain, t0Ms = k.t0Ms)
    if i notin flat: buf.addNoise(0.03, int64(i + 1))
    if i == shortTrace: w.writeTrace(k, buf.toOpenArray(0, int(ShortEndMs / Dt) - 1))
    else: w.writeTrace(k, buf)
  let log = w.close()
  doAssert log.len == 0, $log
