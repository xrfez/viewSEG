## The reference archive's preview: the envelope and band a plot draws, the
## spectrum, and the assembly of a Generate preview. Nothing here reads or
## writes a file. `core/references` re-exports every name.

import std/math
import processSEG/fft/spectrum
import processSEG/core/workspace
import ../wiggle
import ../reffilter
import refmodel, waveforms


proc amplitudeOf*(samples: openArray[float32]; dtMs: float64): tuple[hz, amp: seq[float64]]
    {.gcsafe.} =
  ## The amplitude spectrum of `samples`, from processSEG. Empty when there
  ## is nothing to transform.
  if samples.len < 2 or not (dtMs > 0 and dtMs < Inf): return
  let sp = initSpectrumPlan(float32, dtMs, samples.len)
  var ws = workspace.initWorkspace()
  ws.reserve(sp.workspaceSize)
  var amp = newSeq[float32](sp.bins)
  var phase = newSeq[float32](sp.bins)
  sp.amplitudeInto(samples, amp, phase, ws)
  result.hz = newSeq[float64](sp.bins)
  result.amp = newSeq[float64](sp.bins)
  for k in 0 ..< sp.bins:
    result.hz[k] = sp.binHz(k)
    result.amp[k] = float64(amp[k])

proc columnEnvelope*(values: openArray[float32]; x0, dx: float64; columns: int):
    tuple[xs, ys: seq[float64]] =
  ## The whole series as a line that keeps every peak. Point `i` is at
  ## `x0 + i·dx`. At most `columns` points: every one of them. More: the
  ## minimum and maximum of each column (`minMaxInto`), in the order they
  ## occur, placed inside the column, and the true samples at the two ends.
  ## A later extreme is not moved to t=0 or t=end. Nothing is skipped.
  ## Empty when there is nothing to draw.
  if values.len == 0 or not (dx > 0 and dx < Inf): return
  let cols = max(columns, 1)
  if values.len <= cols:
    result.xs = newSeq[float64](values.len)
    result.ys = newSeq[float64](values.len)
    for i, v in values:
      result.xs[i] = x0 + float64(i) * dx
      result.ys[i] = float64(v)
    return
  let n = max(1, (values.len + cols - 1) div cols)
  let bins = (values.len + n - 1) div n
  var dst = newSeq[float32](bins * 2)
  minMaxInto(values, n, dst)
  let endX = x0 + float64(values.len - 1) * dx
  result.xs = newSeq[float64](dst.len + 2)
  result.ys = newSeq[float64](dst.len + 2)
  result.xs[0] = x0
  result.ys[0] = float64(values[0])
  for b in 0 ..< bins:
    let i0 = b * n
    let i1 = min(values.len - 1, i0 + n - 1)
    let xA = x0 + float64(i0) * dx
    let span = max(x0 + float64(i1) * dx - xA, dx)
    var a = xA + span * 0.25
    var c = xA + span * 0.75
    if a <= x0: a = x0 + dx * 0.25
    if c >= endX: c = endX - dx * 0.25
    if c <= a: c = a + dx * 0.25
    result.xs[1 + b * 2] = a
    result.xs[2 + b * 2] = c
    result.ys[1 + b * 2] = float64(dst[b * 2])
    result.ys[2 + b * 2] = float64(dst[b * 2 + 1])
  result.xs[^1] = endX
  result.ys[^1] = float64(values[^1])
  for i in 1 ..< result.xs.high:
    if result.xs[i] <= result.xs[i - 1]:
      result.xs[i] = result.xs[i - 1] + dx * 0.01
  if result.xs[^1] <= result.xs[^2]:
    result.xs[^2] = result.xs[^1] - dx * 0.25

type SignalBand* = object
  ## A signal prepared for the pixel columns of a plot (`signalBand`).
  exact*: bool
    ## the true samples (one value each: `lo` equals `hi`), because the range
    ## holds about one sample per column or fewer; else the extremes per column
  xs*: seq[float64] ## each column's first sample time (an exact band: each sample's)
  lo*, hi*: seq[float64] ## each column's smallest and largest sample

proc signalBand*(values: openArray[float32]; x0, dx, xLo, xHi: float64; columns: int):
    SignalBand =
  ## The samples of `values` (sample `i` at `x0 + i·dx`) from `xLo` to `xHi`
  ## (one sample beyond each end, so a line enters the view) for a plot
  ## `columns` pixels wide. At most `columns` samples: every one, `exact`.
  ## More: the smallest and largest sample of each column (`minMaxInto`), so
  ## no sample is skipped, and the last point repeats the final column at the
  ## last sample's time. Empty when there is nothing in range.
  if values.len == 0 or not (dx > 0 and dx < Inf) or xLo.isNaN or xHi.isNaN: return
  let cols = max(columns, 1)
  let first = clamp(int(floor((min(xLo, xHi) - x0) / dx)) - 1, 0, values.high)
  let last = clamp(int(ceil((max(xLo, xHi) - x0) / dx)) + 1, 0, values.high)
  if last < first: return
  let m = last - first + 1
  if m <= cols:
    result.exact = true
    result.xs = newSeq[float64](m)
    result.lo = newSeq[float64](m)
    result.hi = newSeq[float64](m)
    for i in 0 ..< m:
      result.xs[i] = x0 + float64(first + i) * dx
      result.lo[i] = float64(values[first + i])
      result.hi[i] = result.lo[i]
    return
  let step = (m + cols - 1) div cols
  let bins = (m + step - 1) div step
  var dst = newSeq[float32](bins * 2)
  minMaxInto(values.toOpenArray(first, last), step, dst)
  result.xs = newSeq[float64](bins + 1)
  result.lo = newSeq[float64](bins + 1)
  result.hi = newSeq[float64](bins + 1)
  for b in 0 ..< bins:
    result.xs[b] = x0 + float64(first + b * step) * dx
    result.lo[b] = float64(min(dst[b * 2], dst[b * 2 + 1]))
    result.hi[b] = float64(max(dst[b * 2], dst[b * 2 + 1]))
  result.xs[bins] = x0 + float64(last) * dx
  result.lo[bins] = result.lo[bins - 1]
  result.hi[bins] = result.hi[bins - 1]

func spectrumAxis*(f1, f2, nyquist: float64): tuple[lo, hi: float64] =
  ## The spectrum plot's frequency axis for a sweep from `f1` to `f2`: the
  ## band plus a quarter of it on each side, held within 0 .. Nyquist. A
  ## band of no width is a short span about that frequency, so the axis is
  ## not a point. A Nyquist that is not a positive number is not a clamp.
  if f1.isNaN or f2.isNaN:
    return (lo: 0.0, hi: (if nyquist > 0 and nyquist < Inf: nyquist else: 1.0))
  let loF = min(f1, f2)
  let hiF = max(f1, f2)
  let band = hiF - loF
  let margin = 0.25 * band
  result.lo = loF - margin
  result.hi = hiF + margin
  if result.lo < 0: result.lo = 0
  if nyquist > 0 and nyquist < Inf:
    if result.lo > nyquist: result.lo = nyquist
    if result.hi > nyquist: result.hi = nyquist
  if result.hi <= result.lo:
    let pad = max(band, 1.0)
    result.lo = max(0.0, loF - pad)
    result.hi = loF + pad
    if nyquist > 0 and nyquist < Inf and result.hi > nyquist: result.hi = nyquist
    if result.hi <= result.lo: result.hi = result.lo + 1

func spectrumFitKey*(gen: int; f1, f2, nyquist: float64): string =
  ## Changes when the frequencies change, so the spectrum plot fits again.
  let axis = spectrumAxis(f1, f2, nyquist)
  "s" & $gen & " " & $axis.lo & " " & $axis.hi

proc previewSpectrum*(samples: openArray[float32]; dtMs: float64):
    tuple[hz, db: seq[float64]] {.gcsafe.} =
  ## The amplitude spectrum of `samples` in dB, peak at 0, from the same
  ## processSEG call a stored reference's window uses (`amplitudeOf`), then
  ## `toDbInto`. Empty when there is nothing to transform.
  let spec = amplitudeOf(samples, dtMs)
  result.hz = spec.hz
  result.db = newSeq[float64](spec.amp.len)
  if spec.amp.len > 0:
    toDbInto(spec.amp, result.db)

proc buildGeneratePreview*(g: GeneratedReference): tuple[samples: seq[float32];
    hz, db: seq[float64]; problem: string; delay: float64] {.gcsafe.} =
  ## The whole sweep `g` names (through its recording filter and shift) and its
  ## amplitude spectrum in dB, or processSEG's reason it cannot be made (then no
  ## samples). `delay` is the filter's bulk delay over the sweep's band in samples
  ## (NaN: no filter), a suggestion for the dialog.
  result.samples = @[]
  result.hz = @[]
  result.db = @[]
  result.delay = NaN
  result.problem = generateProblem(g)
  if result.problem.len > 0: return
  result.samples = generateSamples(g)
  result.delay = suggestedDelay(g.filter, g.dtMs, g.f1Hz, g.f2Hz)
  let spec = previewSpectrum(result.samples, g.dtMs)
  result.hz = spec.hz
  result.db = spec.db
