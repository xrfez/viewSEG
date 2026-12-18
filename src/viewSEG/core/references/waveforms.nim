## The reference archive's waveforms: stored spans, trace cuts, tapers, the check
## of a generated sweep and its samples. Nothing here reads or writes a file.
## `core/references` re-exports every name.

import std/[math, strutils]
import parseSEG
import processSEG/core/types
import processSEG/vibroseis/[sweep, taper]
import ../reffilter
import refmodel, refwords


func generateSettingsKey*(g: GeneratedReference): string =
  ## The settings a preview is for, so a result is shown only when it is the
  ## latest ask. The name is not part of it.
  $g.law & " " & $g.f1Hz & " " & $g.f2Hz & " " & $g.durationMs & " " & $g.dtMs & " " &
    $g.taperStartMs & " " & $g.taperEndMs & " " & $g.taperShape & " " & $g.taperParam &
    " " & $g.amplitude & " " & $g.boostDb & " " & $g.phaseDeg & " " & filterKey(g.filter)

func sweepTooLong*(g: GeneratedReference): string =
  ## Why `g` is too long for processSEG, in plain words; "" when it is not.
  ## Checked before any sweep is made.
  if not (g.dtMs > 0 and g.dtMs < Inf): return ""
  if not (g.durationMs == g.durationMs): return ""
  let steps = g.durationMs / g.dtMs
  if steps > float64(high(int32)):
    "a sweep of " & numberText(g.durationMs) & " ms at " & numberText(g.dtMs) &
      " ms is over 2³¹ samples"
  else: ""

func previewGenerate*(g: GeneratedReference): GeneratedReference =
  ## The sweep a preview draws: the whole of `g`, so both tapers are in the
  ## picture. A dense sweep is drawn as a min/max envelope (`columnEnvelope`),
  ## not by dropping samples.
  g

func timeStart*(e: ReferenceEntry): float64 =
  ## The first sample's time, from the archive: a stored window's From, or
  ## 0 for a generated sweep.
  if e.origin.generated: 0.0
  elif e.origin.fromMs == e.origin.fromMs: e.origin.fromMs
  else: 0.0

func storedSpan*(e: ReferenceEntry): tuple[fromMs, toMs: float64; where: string] =
  ## The reference's source and the times of its first and last samples. The source is
  ## the original file and trace when available, or the reference name for a generated
  ## sweep or an entry without a source file. A pilot rule, no samples, or no sample
  ## interval has no range (both times NaN). The first sample sits at `timeStart` and the
  ## last is that plus `(samples - 1) × dt`.
  let where =
    if not e.origin.generated and e.origin.fileName.len > 0:
      e.origin.fileName & ", trace " & $e.origin.trace
    else:
      e.name
  if e.isPilot or e.samples <= 0 or not (e.intervalUs > 0 and e.intervalUs < Inf):
    return (NaN, NaN, where)
  let start = timeStart(e)
  let dt = e.intervalUs / 1000.0
  result = (start, start + float64(e.samples - 1) * dt, where)

func indexedSpan*(f: ptr SeismicFile; trace: int): tuple[samples: int; intervalUs,
    sweepMs: float64] =
  ## What the store dialog shows of trace `trace`, from the index already in
  ## memory: the sample count, the sample interval (0 when the keys were not
  ## read), and the SEG-Y binary header's sweep length in ms (0 when the
  ## headers do not give one). Touches no file.
  if f == nil or trace notin 0 ..< f[].index.entries.len: return
  result.samples = int(f[].index.entries[trace].numSamples)
  if trace < f[].index.keys.len: result.intervalUs = f[].index.keys[trace].intervalUs
  if f[].index.kind == skSegy and f[].index.segy.binary.sweepLength > 0:
    result.sweepMs = float64(f[].index.segy.binary.sweepLength)

func cutRange*(count: int; intervalUs, fromMs, toMs: float64): Slice[int] =
  ## The indices `cutSamples` takes of `count` samples: those whose time is in `fromMs` ..
  ## `toMs` (`toMs` below 0: through the last sample). Empty (`a > b`) when none is.
  if count <= 0: return 1 .. 0
  if not (intervalUs > 0 and intervalUs < Inf): return 0 .. count - 1
  let dt = intervalUs / 1000
  let i0 = clamp(int(round(fromMs / dt)), 0, count)
  let i1 = if toMs < 0: count
           else: clamp(int(round(toMs / dt)) + 1, i0, count)
  i0 .. i1 - 1

func clampedTo*(toMs, lastMs, dtMs: float64): tuple[toMs: float64; clamped: bool] =
  ## A typed "to" time for a trace whose last sample is at `lastMs`: past that sample it
  ## becomes the last sample's time (`clamped`); a negative one (the trace's end) stays.
  if toMs > lastMs + dtMs / 2: (lastMs, true) else: (toMs, false)

proc cutSamples*(samples: openArray[float32]; intervalUs, fromMs, toMs: float64): seq[float32] =
  ## The samples whose time is in `fromMs` .. `toMs` (both ends kept when
  ## they fall on a sample). `toMs` below 0 keeps through the last sample.
  ## `intervalUs` must be positive; otherwise the samples are returned whole.
  let r = cutRange(samples.len, intervalUs, fromMs, toMs)
  result = newSeq[float32](max(r.b - r.a + 1, 0))
  for i in 0 ..< result.len: result[i] = samples[r.a + i]

func pilotStartIndex*(startMs, dtMs: float64): int {.inline.} =
  ## The index of the first sample of a pilot window that starts at `startMs`: the sample
  ## nearest that time (0 for a start before the trace).
  if not (dtMs > 0 and dtMs < Inf) or startMs.isNaN or startMs <= 0: 0
  elif startMs / dtMs > float64(high(int32)): high(int32)
  else: int(round(startMs / dtMs))

func placedPilot*(cut: seq[float32]; startMs, dtMs: float64): seq[float32] =
  ## A cut pilot at its place in time: zeros for the samples before its first one, which
  ## `cutPilot` took at `pilotStartIndex`, so the trace's time axis is the pilot's.
  result = newSeq[float32](pilotStartIndex(startMs, dtMs))
  result.add cut

func sweepStoreToMs*(sweepMs, dtMs: float64): float64 =
  ## The "To" the store dialog starts at for a file whose headers give a sweep of `sweepMs`:
  ## the time of the sweep's last sample, `(samples - 1) x dt` of `samplesInLength`, so that a
  ## sweep that is not a whole number of intervals (12 001 ms at 2 ms) never takes more than
  ## the header's length. 0 when the sweep is under one interval.
  max(float64(samplesInLength(sweepMs, dtMs) - 1) * dtMs, 0.0)

func turnedOver*(samples: openArray[float32]; r: PilotRule): seq[float32] =
  ## The samples of a cut pilot with the rule's phase applied: negated for 180 degrees (the
  ## polarity reversed, after the trace's own reversal and the cut), else copied.
  result = @samples
  if r.phaseDeg == 180:
    for v in result.mitems: v = -v

proc cutPilot*(samples: openArray[float32]; dtMs: float64; r: PilotRule; record: string):
    tuple[samples: seq[float32]; problem: string] =
  ## The window of a pilot trace `r` names: `r.spanMs / dtMs` samples (a length is N × dt:
  ## 12 000 ms at 1 ms is 12 000 samples, the last 11 999 ms after the first), from the
  ## sample nearest the start. A length that is not a whole multiple of `dtMs` is cut down
  ## to whole samples. Clipped to the trace's end; a window ending within one interval of the
  ## last sample (an old rule's length of 11 999 ms on 12 000 samples at 1 ms) takes the trace
  ## to its end. A start past the end, or nothing left,
  ## is a `problem` naming `record`; the samples are copied, not changed.
  let bad = pilotProblem(r)
  if bad.len > 0: return (@[], bad)
  let who = recordSentence(record) & "'s " & pilotWords(r.aux, r.trace)
  if samples.len == 0: return (@[], who & " has no sample.")
  if not (dtMs > 0 and dtMs < Inf): return (@[], who & " has no sample interval.")
  let lastMs = float64(samples.len - 1) * dtMs
  if r.startMs > lastMs + dtMs / 2:
    return (@[], who & " ends at " & numberText(lastMs) & " ms, so a window from " &
      numberText(r.startMs) & " ms is past its end.")
  let first = pilotStartIndex(r.startMs, dtMs)
  # a length past the trace is the trace's end: clamp before the sample arithmetic
  # a window that ends within one interval of the last sample takes the trace to its end: a rule
  # saved by an earlier version stored the trace's last-sample time (11 999 ms of 12 000
  # samples at 1 ms) as its length, and means the whole trace
  let toEnd = r.spanMs >= float64(samples.len) * dtMs or
    r.startMs + r.spanMs > lastMs - dtMs * (1 - 1e-9)
  let wanted = if toEnd: samples.len - first
               else: samplesInLength(r.spanMs, dtMs)
  let stop = min(first + wanted, samples.len)
  result.samples = newSeq[float32](max(stop - first, 0))
  for i in 0 ..< result.samples.len: result.samples[i] = samples[first + i]
  if result.samples.len == 0:
    result.problem = who & " has no sample from " & numberText(r.startMs) & " ms" &
      (if wanted == 0: " (a length of " & numberText(r.spanMs) & " ms is under one sample of " &
        numberText(dtMs) & " ms)" else: "") & "."

func taperShapeTitle*(shape: TaperShape): string =
  ## The ramp shape as the Generate dialog names it.
  case shape
  of tpLinear: "Linear"
  of tpCosine: "Cosine"
  of tpCos2: "Cosine squared"
  of tpHamming: "Hamming"
  of tpBlackman: "Blackman"
  of tpBlackmanHarris: "Blackman-Harris"
  of tpKaiser: "Kaiser"
  of tpGaussian: "Gaussian"
  of tpPower: "Power"

func taperParamLabel*(shape: TaperShape): string =
  ## The extra field's name for a shape that has a parameter; "" for the rest.
  case shape
  of tpKaiser: "Beta"
  of tpGaussian: "Sigma"
  of tpPower: "Exponent"
  of tpLinear, tpCosine, tpCos2, tpHamming, tpBlackman, tpBlackmanHarris: ""

proc taperDefaultParam*(shape: TaperShape): float64 =
  ## processSEG's default parameter for `shape` (NaN when the shape has none).
  initSweepTaper(0.0, 0.0, shape).param

proc sweepSpec(g: GeneratedReference): SweepSpec =
  ## The processSEG sweep `g` names. Raises `ValueError` as `validate`.
  let amp = if g.amplitude > 0 and g.amplitude < Inf: g.amplitude else: 1.0
  let taper = initSweepTaper(g.taperStartMs, g.taperEndMs, g.taperShape, g.taperParam)
  let phase = g.phaseDeg
  case g.law
  of rlLinear:
    linearSweep(g.f1Hz, g.f2Hz, g.durationMs, g.dtMs, taper, startPhaseDeg = phase,
      amplitude = amp)
  of rlExponential:
    exponentialSweep(g.f1Hz, g.f2Hz, g.durationMs, g.dtMs, taper, startPhaseDeg = phase,
      amplitude = amp)
  of rlDbPerOctave:
    dbPerOctaveSweep(g.f1Hz, g.f2Hz, g.durationMs, g.dtMs, g.boostDb, taper,
      startPhaseDeg = phase, amplitude = amp)
  of rlDbPerHz:
    dbPerHzSweep(g.f1Hz, g.f2Hz, g.durationMs, g.dtMs, g.boostDb, taper,
      startPhaseDeg = phase, amplitude = amp)

proc plainGenerateMessage(msg: string): string =
  ## processSEG's refusal, with its field names as the dialog says them.
  result = msg
  result = result.replace("startPhaseDeg", "the phase")
  result = result.replace("f1Hz", "the start frequency")
  result = result.replace("f2Hz", "the end frequency")
  result = result.replace("lengthMs", "the length")
  result = result.replace("dtMs", "the sample interval")
  result = result.replace("boostDb", "the boost")
  result = result.replace("maxNyquistFraction", "the anti-alias fraction")

proc generateProblem*(g: GeneratedReference): string =
  ## Why `g` cannot be made, in processSEG's words; "" when it can. No
  ## samples are made.
  let tooLong = sweepTooLong(g)
  if tooLong.len > 0: return tooLong
  try:
    let spec = sweepSpec(g)
    filterProblem(g.filter, g.dtMs, spec.sweepLen)
  except CatchableError as e:
    plainGenerateMessage(e.msg)

proc generateSamples*(g: GeneratedReference): seq[float32] {.gcsafe.} =
  ## The sweep `g` names, from processSEG. Raises `ValueError` as that
  ## library does (a frequency past the anti-alias limit, a length that is
  ## not a whole number of samples, tapers that overlap, a parameter or a
  ## phase it refuses). No file is read.
  filteredSamples(sweepSpec(g).sweepSamples(float32), g.dtMs, g.filter)
