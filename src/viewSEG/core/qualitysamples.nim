## Sample reads and amplitude measurements on a worker.

import std/[algorithm, sets]
import parseSEG
import processSEG/core/[rows, types, workspace]
import processSEG/qc/amplitude
import filesystem

type
  SampleReadFailure* = object ## A trace whose samples could not be decoded.
    trace*: int               ## Zero-based trace index in the recording.
    message*: string          ## The reader's first error for this trace.

  SampleBlockMeasurement* = object    ## The measurements and read failures for a trace block.
    amplitudes*: seq[TraceAmplitude]  ## In trace order, indexed from the start of the block.
    failures*: seq[SampleReadFailure] ## In diagnostic order, one per failed trace.

func wantsSamples*(k: TraceKeys; killed: bool): bool =
  ## Whether a trace is eligible for amplitude measurement.
  k.isSeismic and k.status != tsDead and not killed

proc liveSpans(f: SeismicFile; part: Slice[int]; killed: HashSet[int]): seq[Slice[int]] =
  var start = -1
  for t in part.a .. part.b:
    let on = wantsSamples(f.index.keys[t], t in killed)
    if on and start < 0: start = t
    elif not on and start >= 0:
      result.add start .. (t - 1)
      start = -1
  if start >= 0: result.add start .. part.b

func msOfUs(us: float64): float64 =
  if us > 0 and us < Inf: us / 1000.0 else: 1.0

proc failedRows(log: DiagLog; part: Slice[int]): seq[int] =
  for d in log:
    if d.severity >= sevError and d.loc.trace in part:
      let row = d.loc.trace - part.a
      if row notin result: result.add row
  result.sort(system.cmp[int])

proc measureSampleBlock*(f: SeismicFile; path: string; part: Slice[int];
    killed: HashSet[int]; amplitude: AmplitudeParams): SampleBlockMeasurement {.gcsafe.} =
  ## Measure a valid inclusive slice of traces in an already-open recording. The caller
  ## keeps the recording open for the call. Amplitudes are defaulted for traces skipped
  ## by `wantsSamples`. Decode failures are reported with their recording trace indices.
  result.amplitudes = newSeq[TraceAmplitude](part.len)
  for span in liveSpans(f, part, killed):
    if not f.inMemory: fs.mappedRead(path)
    let cols = f.maxSamples(span)
    if cols <= 0: continue
    var log: DiagLog
    {.cast(gcsafe).}:
      let samples = f.readTraces(span, 0 ..< cols, log)
      let failed = failedRows(log, span)
      var ws = initWorkspace()
      ws.reserve(traceAmplitudeWorkspace(cols))
      let read = rowBlock(samples)
      var runAmps: seq[TraceAmplitude] = @[]
      for run in f.uniformRuns(span):
        let rows = (run.a - span.a) .. (run.b - span.a)
        var runFailed: seq[int] = @[]
        for row in failed:
          if row >= rows.a and row <= rows.b: runFailed.add row - rows.a
        let meta = initChunkMeta(f.rowsOf(run),
          msOfUs(f.index.keys[run.a].intervalUs), 0, runFailed)
        let piece = read.sub(rows)
        runAmps.setLen piece.len
        traceAmplitudeInto(piece, meta, amplitude, runAmps, ws)
        let at = run.a - part.a
        for row, a in runAmps: result.amplitudes[at + row] = a
    var reported: HashSet[int]
    for d in log:
      if d.severity >= sevError and d.loc.trace in span and d.loc.trace notin reported:
        reported.incl d.loc.trace
        result.failures.add SampleReadFailure(trace: d.loc.trace, message: d.msg)
