## The job that finds a record's first breaks for the overlay (`core/firstbreaks`):
## it reads the record a chunk of traces at a time and picks in two passes with
## processSEG's `qc/firstbreak`, fitting the model with `qc/shotfit`'s `fitShot`.
##
## 1. **First pass**: the picker's defaults over each whole trace. A trace with no visible
##    break gets a pick on noise, anywhere in the record.
## 2. **A model without the noise picks** (processSEG's `trimmedModel`, `qc/breakfit`): the fit is
##    made again on the picks that stay near it (a robust start, then the picks within 3
##    sigmas, at least 12 ms, of the last fit, up to five rounds), at least 10 picks. Its
##    segments are one line unless the second has 15 picks and a clearly better fit, or the
##    two segments hold at least 15 more of all the confident picks than the line does.
## 3. **Second pass**: every trace of the fitted sensor is picked again with the picker's own
##    guide (`guideVelocity`, `guideT0Ms`). `beforeMs` and `afterMs` are `guideWindowMs` of
##    that fit's scatter (four sigmas, at least 20 ms, at most 100 ms; 100 ms when the scatter
##    is not known), one guide line per segment. A model the user gave is a third pass, with
##    the same width from the scatter of the fit in use. A pick on the first or last sample of
##    any guided pass's search window is not a guided pick (it is the window clamping, not an
##    arrival): it is dropped, and the first pass decides. The passes read a zero-phase high-cut
##    copy of each chunk (`PickBasis`, `pickCutHz`: the loaded samples are never changed) and
##    pick with a 40 ms window (`GuidedWindowMs`):
##    a wavelet that builds over some 50 ms is picked too late, or not confidently, on the
##    samples as loaded. The picker's own band-pass is causal and delays the picks, so it is
##    not used. The fit "Use this record's fit" copies is the second pass's; the picks shown
##    are the third pass's when the user gave a model (`BreakKey.guide`).
## 4. The model is fitted again, trimmed the same way, to the second pass's picks; its
##    times are `ShotFit.modelMs` (or the one line's), and `FirstBreaks.setRule` decides
##    which traces are off with processSEG's rule (`qc/breakrule`).
##
## 5. **Signal-to-noise**: the reference is the default fit, even for As recorded picks.
##    With a trusted fit the record is read once more a chunk at a
##    time, only the columns the windows about each trace's fit time span (a view's listen traces
##    whole), and each trace's ratio is measured on the samples as loaded with processSEG's
##    `windowPowersInto` and `unitSnrDb` (`core/snrwindows`: the windows, one value for an
##    unrotated node, the reasons for none). Every caller (the overlay, the record's check, the
##    folder scan) gets it from here.
##
## When the first pass gives no model to trust, its picks stand, and `passNote` says so.
## The record is taken as one spread for the line (`fitShot`'s own `suspect` flags, which
## are meaningless for a 3D record, are not used); the stations are compared along their
## receiver lines by the rule.
##
## **Offsets.** Use the distance between two surveyed positions in a length unit.
## Otherwise use the file's offset. A trace whose join derived an offset in angles
## gets no pick. `FirstBreaks.source` says where the usable offsets came from.
##
## **A receiver gather** (`gather`, `core/receivergather`) is read as a record: its in-memory file
## is read a chunk at a time like any file (the samples are never copied whole), its traces are
## all of one sample interval (the gather left others out when it was made), and the rule's
## neighbours are the adjacent shot points along each source line (the reciprocal of a shot's
## receiver lines), whatever the order the gather is in. Each trace is from another shot: shot
## statics are not removed (`GatherShotNote`).
##
## **Killed traces** (`BreakKey.killed`) and traces that cannot be decoded are
## not live for the picker and the fit: they get no pick, and the model
## ignores them.
##
## **Threads.** The job's own thread reads each chunk, and a `ProcessPool` of its own (half the
## cores, at most `MaxBreakWorkers`, made for the run and ended with it) filters and picks the
## chunk's rows (`pool.apply`, `pool.pickInto`): the picks are the single thread's, bit for bit,
## whatever the number of workers. The fits and the trimmed model run on the job's thread; a
## set of picks the trimmed model has fitted is not fitted again (`trimOf`). Progress and
## cancellation are as before: the job's thread reports after each chunk, and a stop asked for
## ends the run there, the pool's threads joined.
##
## The job is posted as `mkFirstBreaks`; the state drops an answer whose job
## it no longer waits for.

import std/[algorithm, cpuinfo, math, options, os, sequtils, tables]
import parseSEG
from join import angularOffset, suNotGiven, suMetres, suFeet, suUsFeet
import processSEG/core/[pool, rows, types, workspace]
import processSEG/pipeline
import processSEG/filter/[design, iir]
import processSEG/qc/[exclusion, firstbreak, shotfit, snr]
import processSEG/stack/stack
import breakmodel, correlateread, cutfile, filesystem, firstbreaks, inbox, jobs, relationside, session,
  threads

const
  BreakChunk* = 512    ## traces read and picked at a time
  MaxBreakWorkers* = 8 ## the most threads the picking uses
  BendSigmaShare = 1.1
    ## a second segment kept for its support may leave at most this share of the line's sigma

func onSearchEdge(col: int; offset, t0Ms, dt: float64; n, firstSample, liveA, liveB: int;
    pr: FirstBreakParams): bool =
  ## Whether `col` is the first or last sample of the picker's guided search window, as
  ## `stretchOf` cuts it (`qc/firstbreak`). An unguided window, or none, is not an edge.
  if col < 0 or pr.guideVelocity.isNaN or offset.isNaN or not (dt > 0) or n < 2:
    return false
  var tLo = if pr.searchStartMs.isNaN: -Inf else: pr.searchStartMs
  var tHi = if pr.searchEndMs.isNaN: Inf else: pr.searchEndMs
  let tl = pr.guideT0Ms + 1000 * abs(offset) / pr.guideVelocity
  tLo = max(tLo, tl - pr.beforeMs)
  tHi = min(tHi, tl + pr.afterMs)
  let origin = t0Ms + float64(firstSample) * dt
  if origin.classify in {fcInf, fcNegInf, fcNan}: return false
  let cLo = (tLo - origin) / dt
  let cHi = (tHi - origin) / dt
  let lo = max(liveA, if cLo <= 0: 0 elif cLo >= float64(n): n else: int(ceil(cLo)))
  let hi = min(liveB + 1, if cHi < 0: 0 elif cHi >= float64(n - 1): n
    else: int(floor(cHi)) + 1)
  lo < hi and (col == lo or col == hi - 1)

func trustNote(what: string; used: int; then: string): string =
  ## Why a pass gave no model to trust, in words.
  if used < MinTrimmedPicks:
    what & " left too few confident picks that hold together (" & $used & ", at least " &
      $MinTrimmedPicks & " are needed): " & then
  else: what & " gave picks no model could be fitted to (they share one offset): " & then

proc defaultBreakWorkers*(): int =
  ## The threads the passes pick on: half the cores, at most `MaxBreakWorkers`, as the reader's
  ## pool takes its share (the interface keeps the rest).
  clamp(countProcessors() div 2, 1, MaxBreakWorkers)

type BreakProgress* = proc (done, total: int): bool {.closure, gcsafe.}
  ## Called after each chunk; false asks the work to stop (`JobCancelledError`).

proc hasNonFinite*(samples: Tensor[float32]; row, count: int): bool =
  ## Whether one of the first `count` samples of `row` is NaN or infinite.
  let n = min(count, samples.shape[1])
  if n <= 0: return false
  let x = cast[ptr UncheckedArray[uint32]](rowBlock(samples).rowPtr(row))
  const Exponent = 0x7f800000'u32 # all of a float32's exponent bits set: NaN or infinity
  var top = 0'u32
  for c in 0 ..< n: # the largest exponent: no early exit, so that the loop is vectorized
    top = max(top, x[c] and Exponent)
  top == Exponent

proc smoothedCopy*(samples: Tensor[float32]; meta: ChunkMeta; plan: IirPlan[float32];
    ws: var Workspace): Tensor[float32] =
  ## A copy of the chunk `samples` with each live row of `meta` filtered by `plan` (zero phase,
  ## whole rows); `samples` is not changed. `ws` must hold `plan.workspaceSize`.
  result = samples.clone()
  plan.applyFilter(result, meta, ws)

func snrStart(why: openArray[SkipReason]; keys: openArray[TraceKeys]): seq[SnrReason] =
  ## Each trace's reason for no signal-to-noise ratio before it is measured: why the picker
  ## left it out, dead in the headers, else no model time (`measureSnr` measures those that have
  ## one).
  result = newSeq[SnrReason](keys.len)
  for i in 0 ..< keys.len:
    result[i] = case why[i]
      of srKilled: snKilled
      of srInterval: snInterval
      of srUnreadable: snUnreadable
      of srUnit: snUnit
      of srNone: (if keys[i].status == tsDead: snDead else: snNoModel)

proc rotatedOf(f: SeismicFile; traces: Slice[int]; keys: openArray[TraceKeys]): seq[bool] =
  ## Whether each trace's orientation header says rotation was applied (`traceRolesInto`).
  result = newSeq[bool](keys.len)
  for i in 0 ..< keys.len:
    if keys[i].isSeismic:
      try:
        let o = f.traceOrientation(traces.a + i)
        result[i] = o.isSome and o.get.rotationApplied != 0
      except ValueError, SegTruncatedError:
        result[i] = false # no orientation to read: taken as not rotated

proc measureSnr(file: ptr SeismicFile; path: string; traces: Slice[int];
    keys: openArray[TraceKeys]; modelMs: openArray[float64]; view: CorrelateView;
    viewWs: var CorrelateWorkspace; cols: int; rotated: openArray[bool];
    progress: BreakProgress; total: int; b: var FirstBreaks): string =
  ## Measures the signal-to-noise ratio (`core/snrwindows`) of each trace of `b` that has a model
  ## time and no reason set yet (`snrStart`), the record read once more a chunk at a time, only
  ## the columns the chunk's windows span (a view's listen traces whole), on the samples as
  ## loaded. A complete unrotated node, including one of three unnamed components
  ## (`incompleteOf`), gets one value from its summed powers. Each component must be measured.
  ## Each measured row's `snrCarry` says whether it carries its unit's value (`carriesOf`).
  ## Returns the file's words when it is found cut short ("" otherwise); raises
  ## `JobCancelledError` when `progress` says stop.
  template f: untyped = file[]
  let n = traces.len
  let params = snrParams(b.snrGapMs)
  var powers = newSeq[WindowPowers](n)
  var wanted = newSeq[bool](n)
  for i in 0 ..< n:
    powers[i] = WindowPowers(signal: NaN, noise: NaN)
    if b.snrWhy[i] == snNoModel and not modelMs[i].isNaN:
      (wanted[i], b.snrWhy[i]) = (true, snMeasured)
  var first = traces.a
  while first <= traces.b:
    let part = first .. min(traces.b, first + BreakChunk - 1)
    var span = 1 .. 0
    if view == nil:
      for t in part:
        let i = t - traces.a
        if wanted[i]:
          let s = readSpan(modelMs[i], keys[i].t0Ms, b.dtMs, b.snrGapMs, cols)
          if s.len > 0: span = (if span.len == 0: s else: min(span.a, s.a) .. max(span.b, s.b))
    else:
      span = 0 .. cols - 1
    var any = false
    for t in part: any = any or wanted[t - traces.a]
    if any and span.len > 0:
      var samples: Tensor[float32]
      var failed: seq[int] = @[] # rows of this chunk (0-based in it) that could not be read
      if view == nil:
        if not f.inMemory: fs.mappedRead(path)
        var log: DiagLog
        samples = f.readTraces(part, span, log)
        for d in log:
          if d.loc.trace in part: failed.add d.loc.trace - part.a
      else:
        samples = readListenChunk(view, file, part, viewWs)
        failed = viewWs.failed
      let cut = cutWhy(f)
      if cut.len > 0: return extractFilename(path) & ": " & cut
      let own = if view == nil: f.rowsOf(part) else: default(typeof(f.rowsOf(part)))
      var chunkKeys: seq[TraceKeys] = @[]
      var counts, skip: seq[int] = @[]
      var refMs = newSeq[float64](part.len)
      for r in 0 ..< part.len:
        let i = part.a - traces.a + r
        chunkKeys.add keys[i]
        counts.add (if view == nil: own.numSamples(r) else: cols)
        refMs[r] = modelMs[i]
        if wanted[i] and r in failed:
          (wanted[i], b.snrWhy[i]) = (false, snUnreadable)
        if not wanted[i]: skip.add r
      let chunkMeta = initChunkMeta(rowsOf(chunkKeys, counts), b.dtMs, span.a, skip)
      var got = newSeq[WindowPowers](part.len)
      windowPowersInto(samples, chunkMeta, params, refMs, got)
      for r in 0 ..< part.len:
        let i = part.a - traces.a + r
        if wanted[i]:
          powers[i] = got[r]
          if reasonOf(got[r]) != snMeasured:
            # processSEG returns NaN for both a short window and a bad sample. Repeat only
            # this row on finite data to distinguish them using the same window boundaries.
            var clean: array[1, WindowPowers]
            windowPowersInto(zeros[float32](1, samples.shape[1]), chunkMeta.sub(r..r),
              params, [refMs[r]], clean)
            if got[r].signal.isNaN != clean[0].signal.isNaN or
                got[r].noise.isNaN != clean[0].noise.isNaN:
              b.snrWhy[i] = snNotFinite
    first = part.b + 1
    if progress != nil and not progress(total, total):
      raise newException(JobCancelledError, "cancelled")
  let all = initChunkMeta(rowsOf(keys, newSeq[int](n)), b.dtMs) # a killed trace is in its node
  var roles = newSeq[TraceRole](n)
  all.traceRolesInto(gatherDomainOf(all), rotated, roles)
  let units = unitsOf(roles)
  let incomplete = incompleteOf(units, roles, keys)
  let carries = carriesOf(units, roles, keys)
  for u, unit in units:
    var whole = incomplete[u] == snMeasured
    if roles[unit[0]].withoutNode and b.snrWhy[unit[0]] == snMeasured:
      (whole, b.snrWhy[unit[0]]) = (false, snNoStation)
    for r in unit:
      if b.snrWhy[r] != snMeasured or reasonOf(powers[r]) != snMeasured: whole = false
    if whole:
      let db = unitSnrDb(powers, unit, params.estimator, floorDb = -Inf)
      for r in unit:
        if db.isNaN: b.snrWhy[r] = snFlat
        elif db == -Inf: b.snrWhy[r] = snFlatAfter
        else: (b.snrDb[r], b.snrCarry[r]) = (db, carries[r])
    else:
      for r in unit:
        if b.snrWhy[r] == snMeasured:
          let own = reasonOf(powers[r])
          b.snrWhy[r] = if own != snMeasured: own
            elif incomplete[u] != snMeasured: incomplete[u]
            else: snNodePart
  ""

proc breaksOfRecord*(file: ptr SeismicFile; path: string; traces: Slice[int];
    killed: openArray[int]; progress: BreakProgress = nil;
    off: openArray[uint8] = []; guide: BreakModel = BreakModel();
    pick: PickBasis = pbSmoothed; workers = 0; view: CorrelateView = CorrelateView();
    shared: ptr ProcessPool = nil; gather = false; unitOff: openArray[int] = [];
    positionUnit = suNotGiven): FirstBreaks =
  ## The first breaks of the record `traces` of `file` (at `path`), the
  ## traces in `killed` (file trace numbers, ascending) left out. Reads
  ## the record in place; raises `JobCancelledError` when `progress` says stop.
  ## A file cut short while it is open (`cutShort`) is `bkFailed`: `why` names
  ## the file in the shared words, and no pick is kept.
  ##
  ## - The sample interval is the first seismic trace's that has one, as
  ##   the plot's reader takes it; a trace with another interval is not live.
  ##   Without one the result is `bkFailed`.
  ## - A trace's times are on its own axis (`t0Ms`; one without a `t0Ms` is
  ##   taken to start where the plot's axis does); `shiftMs` moves them to the plot's.
  ## - The model is fitted from the traces `fitMask` says (all, unless the
  ##   record has several components; `off` are those the panel switches off);
  ##   every live trace gets its time from it. A header offset of 0 is unset.
  ## - `pick` says what the guided passes read (`pickedOn`, `highCutHz` and `pickNote` of the
  ##   result say what they did): smoothing is skipped, and said, when the interval leaves
  ##   the cut under `PickMinCutHz` or the longest trace is no longer than twice the filter's
  ##   margin. The filter runs on whole traces (each to its live length) of a copy of each chunk.
  ## - SNR always uses the default fit and its gap. With As recorded picks this takes a
  ##   separate smoothed guided pass when smoothing is available. Measured values have no
  ##   dB floor. Zero total power in either window leaves the unit out of the median.
  ## - With `view`, the samples are that view's listen time, each trace read whole through
  ##   `readListenTraces` (so the picks are those of the correlated file), and `path` is not
  ##   mapped; the traces keep the keys of the raw file, each its own `t0Ms`.
  ## - With `gather`, the record is a receiver gather (`core/receivergather`): one receiver's
  ##   traces, each from another shot, read from the in-memory file like any record. The rule's
  ##   neighbours of a trace are the adjacent shot points along its source line (the reciprocal
  ##   of a shot's receiver lines: `stationLines` of the source stations), whatever order the
  ##   gather is shown in; a trace with no source station is in one line with the traces on its
  ##   side of the receiver, in order of offset. Shot statics are not removed (`GatherShotNote`).
  ## - `positionUnit` is the unit of the joined survey positions, including angles.
  ## - `unitOff` are file trace numbers left out with `srUnit`: a gather's traces whose offset
  ##   is in another unit than the rest's (`core/receivergather`).
  ## - `workers` is the number of threads the filtering and picking of a chunk are shared among
  ##   (0: `defaultBreakWorkers`); the result does not depend on it.
  ## - With `shared`, those threads are that pool's (a caller that judges many records makes
  ##   one pool and passes it to each call; `workers` is then not used). The pool is not
  ##   used by another thread meanwhile.
  template f: untyped = file[]
  let n = traces.len
  result = FirstBreaks(state: bkDone, first: traces.a, pickMs: newSeq[float64](n),
    modelMs: newSeq[float64](n), confidence: newSeq[float64](n), shiftMs: newSeq[float64](n),
    flagged: newSeq[bool](n), dtMs: NaN, thresholdMs: NaN, receiverGather: gather,
    snrDb: newSeq[float64](n), snrWhy: newSeq[SnrReason](n), snrCarry: newSeq[SnrCarry](n),
    snrGapMs: NaN)
  for i in 0 ..< n:
    result.pickMs[i] = NaN
    result.modelMs[i] = NaN
    result.snrDb[i] = NaN
  if n == 0: return
  var keys = newSeq[TraceKeys](n)
  var dt = NaN
  var layoutT0 = 0.0
  var firstUs = NaN
  for i in 0 ..< n:
    keys[i] = f.index.keys[traces.a + i]
    let k = keys[i]
    if dt.isNaN and k.isSeismic and k.intervalUs > 0 and k.intervalUs < Inf:
      (dt, firstUs) = (k.intervalUs / 1000, k.intervalUs)
      if k.t0Ms.classify notin {fcNan, fcInf, fcNegInf}: layoutT0 = k.t0Ms
  if dt.isNaN:
    result.state = bkFailed
    result.why = "the sample interval is not known"
    return
  result.dtMs = dt
  var dead: seq[int] # rows of the record that are not live: killed, other interval, undecodable
  var why = newSeq[SkipReason](n) # the first reason a row was left out
  proc leave(row: int; reason: SkipReason) =
    dead.add row
    if row in 0 ..< n and why[row] == srNone: why[row] = reason
  for t in killed:
    if t in traces: leave(t - traces.a, srKilled)
  for t in unitOff:
    if t in traces: leave(t - traces.a, srUnit)
  var fixT0 = false
  for i in 0 ..< n:
    let k = keys[i]
    if k.angularOffset(f.index.joinedGroups(traces.a + i), positionUnit):
      leave(i, srUnit)
      keys[i].offset = NaN
    if k.isSeismic and k.intervalUs > 0 and k.intervalUs < Inf and
        abs(k.intervalUs - firstUs) > 1e-9 * firstUs:
      leave(i, srInterval)
    if keys[i].t0Ms.classify in {fcNan, fcInf, fcNegInf}:
      keys[i].t0Ms = layoutT0
      fixT0 = true
    result.shiftMs[i] = layoutT0 - keys[i].t0Ms
  let cols = if view == nil: max(1, f.maxSamples(traces)) else: max(1, view.listenSamples)
  var viewWs: CorrelateWorkspace
  if view != nil: viewWs = newWorkspace(view)
  # the smoothing of the guided passes: a plan, or why there is none
  var smoothing: IirPlan[float32]
  var smoothingFlow: PipelinePlan[float32] # the same filter, for the pool
  var smoothed = false
  var cutHz = 0.0
  proc prepareSmoothing(): string =
    result = ""
    let cut = pickCutHz(dt)
    if cut == 0:
      result = "The picks are made on the samples as recorded: the sample interval (" &
        $dt & " ms) leaves less than " & $int(PickMinCutHz) & " Hz for a high cut."
    else:
      try:
        smoothing = initIirPlan(float32, butterHighCut(cut, PickHighCutSlope), dt, cols, ipZero)
        if cols > 2 * smoothing.requiredMargin:
          smoothingFlow = initPipeline([iirOp(butterHighCut(cut, PickHighCutSlope))]).compile(
            float32, dt, cols)
          (smoothed, cutHz) = (true, cut)
        else:
          result = "The picks are made on the samples as recorded: the traces (" &
            $cols & " samples) are too short for the high cut's margin (" &
            $smoothing.requiredMargin & " samples on each side)."
      except ValueError as e:
        result = "The picks are made on the samples as recorded: " & e.msg
  if pick == pbSmoothed: result.pickNote = prepareSmoothing()
  var own: ProcessPool # (made only when the caller gave none: the threads start here)
  if shared == nil: own = newProcessPool(if workers > 0: workers else: defaultBreakWorkers())
  let pool = if shared == nil: addr own else: shared
  # As recorded picks may take one more pass, the smoothed one of the SNR's reference: the last
  let passes = (if guide.given: 3 else: 2) + (if pick == pbAsRecorded: 1 else: 0)
  let total = n * passes
  var cutStop = ""
  type Guided = tuple[params: FirstBreakParams; rows: seq[bool]]
  template stopIfCut() =
    ## A file cut short while open: no pick is kept, and the result names the file.
    if cutStop.len > 0:
      result.state = bkFailed
      result.why = cutStop
      result.picked = 0
      for i in 0 ..< n:
        result.pickMs[i] = NaN
        result.modelMs[i] = NaN
        result.confidence[i] = NaN
      return
  proc runPass(guides: seq[Guided]; dst: var seq[FirstBreakPick]; doneBefore: int;
      smooth: bool) =
    ## Picks the rows each guide names with its parameters into `dst` (the others stay), the
    ## record read a chunk at a time; with `smooth`, on a zero-phase high-cut copy of the chunk.
    ## A guided pick on the first or last sample of its search window is no pick: that is the
    ## window clamping, not an arrival.
    var plans: seq[FirstBreakPlan[float32]] = @[]
    for g in guides:
      plans.add initFirstBreakPlan(float32, g.params, dt, cols)
    var first = traces.a
    while first <= traces.b:
      let part = first .. min(traces.b, first + BreakChunk - 1)
      var samples: Tensor[float32]
      var failed: seq[int] # rows of this chunk (0-based in it): undecodable, then the others
      if view == nil:
        if not f.inMemory: fs.mappedRead(path)
        var log: DiagLog
        samples = f.readTraces(part, 0 ..< cols, log)
        for d in log:
          if d.loc.trace in part:
            failed.add d.loc.trace - part.a
            leave(d.loc.trace - traces.a, srUnreadable)
      else:
        samples = readListenChunk(view, file, part, viewWs)
        for r in viewWs.failed:
          failed.add r
          leave(part.a + r - traces.a, srUnreadable)
      # The first read past a cut returns a zero tail and no error.
      let cut = cutWhy(f)
      if cut.len > 0:
        cutStop = extractFilename(path) & ": " & cut
        return
      for r in dead:
        if r + traces.a in part: failed.add r + traces.a - part.a
      let own = if view == nil: f.rowsOf(part) else: default(typeof(f.rowsOf(part)))
      var chunkKeys: seq[TraceKeys] = @[]
      var counts: seq[int] = @[]
      for r in 0 ..< part.len:
        chunkKeys.add keys[part.a - traces.a + r]
        counts.add (if view == nil: own.numSamples(r) else: cols)
      var picked = samples # what the picker reads: the chunk, or a smoothed copy of it
      if smooth:
        var skipSmooth = failed
        for r in 0 ..< part.len:
          var wanted = false
          for g in guides:
            if g.rows[part.a - traces.a + r]: wanted = true
          # a non-finite sample would turn the whole filtered trace to NaN (the filter runs
          # forward and backward): such a trace is picked as recorded
          if not wanted or samples.hasNonFinite(r, counts[r]): skipSmooth.add r
        skipSmooth.sort()
        skipSmooth = deduplicate(skipSmooth, isSorted = true)
        if skipSmooth.len < part.len:
          # (the rows not filtered are copied as loaded)
          picked = newTensorUninit[float32](samples.shape[0], samples.shape[1])
          pool[].apply(smoothingFlow, samples, picked, initChunkMeta(rowsOf(chunkKeys, counts),
            dt, 0, skipSmooth))
      for gi in 0 ..< plans.len:
        var skip = failed
        for r in 0 ..< part.len:
          if not guides[gi].rows[part.a - traces.a + r]: skip.add r
        skip.sort()
        skip = deduplicate(skip, isSorted = true)
        let meta = initChunkMeta(rowsOf(chunkKeys, counts), dt, 0, skip)
        var got = newSeq[FirstBreakPick](part.len)
        pool[].pickInto(plans[gi], picked, meta, got)
        let pickedRows = rowBlock(picked)
        let guided = not guides[gi].params.guideVelocity.isNaN
        for r in 0 ..< part.len:
          let row = part.a - traces.a + r
          if guides[gi].rows[row]:
            var pick = got[r]
            if guided and pick.col >= 0:
              let nSamp = meta.liveSamples(r, pickedRows.cols)
              if nSamp >= 2:
                let src = pickedRows.rowPtr(r)
                let live = liveSpan(src.toOpenArray(0, nSamp - 1))
                if live.len >= 2 and onSearchEdge(pick.col, chunkKeys[r].offset,
                    chunkKeys[r].t0Ms, dt, nSamp, meta.firstSample, live.a, live.b,
                    guides[gi].params):
                  pick = noPick()
            dst[row] = pick
      first = part.b + 1
      if progress != nil and not progress(doneBefore + part.b - traces.a + 1, total):
        raise newException(JobCancelledError, "cancelled")
  # The first pass: the picker's defaults over each whole trace.
  var picks = newSeq[FirstBreakPick](n)
  var everyRow = newSeq[bool](n)
  for i in 0 ..< n: everyRow[i] = true
  runPass(@[(FirstBreakParams(windowMs: FirstPassWindowMs), everyRow)], picks, 0, false)
  stopIfCut()
  dead.sort()
  dead = deduplicate(dead, isSorted = true)
  for i in 0 ..< n:
    result.pickMs[i] = picks[i].timeMs
    result.confidence[i] = picks[i].confidence
    if not picks[i].timeMs.isNaN: inc result.picked
  # Where a join set both ends in a length unit, take the distance between the survey's
  # positions (a header offset the join kept is not trusted over them: it may be scaled);
  # else the keys': the headers' (as the layout the file was opened with reads them) or
  # derived from the file's coordinates. A header offset of exactly 0 is one left unset.
  var any = false
  var surveyed = false
  for i in 0 ..< n:
    let ends = if positionUnit in {suMetres, suFeet, suUsFeet}: f.index.joinedGroups(traces.a + i)
      else: {}
    var positions = false
    if {jgSourceXy, jgReceiverXy} <= ends and keys[i].hasSourceXY and keys[i].hasReceiverXY:
      let header = keys[i].offset
      keys[i].offset = hypot(keys[i].rcvX - keys[i].srcX, keys[i].rcvY - keys[i].srcY)
      positions = true
      if not header.isNaN and header != 0 and
          abs(header - keys[i].offset) > 0.005 * abs(keys[i].offset):
        result.headerDiffers = true
    let x = keys[i].offset
    if x == 0: keys[i].offset = NaN
    elif keys[i].isSeismic and not x.isNaN:
      any = true
      inc result.withOffset
      if positions or jgDerived in ends:
        inc result.fromPositions
        surveyed = true
  result.offsetAbs = newSeq[float64](n)
  for i in 0 ..< n:
    result.offsetAbs[i] = if keys[i].isSeismic and not keys[i].offset.isNaN: abs(keys[i].offset)
                          else: NaN
  for r in dead:
    if r in 0 ..< n: result.offsetAbs[r] = NaN # a killed trace has no bars
  result.picks = picks
  result.skipped = why
  result.source = if not any: bsNone elif surveyed: bsSurvey else: bsFile
  if not any:
    (result.snrWhy, result.snr) = (snrStart(why, keys), snrSummary(result.snrDb))
    return
  # one kind of sensor is fitted (a node record's components are not comparable);
  # the others are given the model's time
  let (mask, what) = fitMask(keys, off)
  result.fittedFrom = what
  let offs = result.offsetAbs
  var eligible = newSeq[bool](n)
  var lineKey, pointKey, azimuth = newSeq[float64](n)
  for i in 0 ..< n:
    eligible[i] = mask[i] and not offs[i].isNaN
    (lineKey[i], pointKey[i]) = (keys[i].rcvLine, keys[i].rcvPoint)
    azimuth[i] = NaN
    let (dx, dy) = (keys[i].rcvX - keys[i].srcX, keys[i].rcvY - keys[i].srcY)
    if not (dx.isNaN or dy.isNaN) and (dx != 0 or dy != 0): azimuth[i] = arctan2(dy, dx)
  result.geometry = RuleGeometry(eligible: eligible, lines: stationLines(lineKey, pointKey,
    eligible), azimuth: azimuth)
  if gather:
    # One receiver, a shot for each trace: the reciprocal of a shot's receiver lines is the
    # source lines, the adjacent shot points along each being the neighbours. A trace with no
    # source station is in one of two lines, one for each side of the receiver, in offset order.
    var srcLine, srcPoint = newSeq[float64](n)
    var placed, loose = newSeq[bool](n)
    var sumX, sumY = 0.0
    for i in 0 ..< n:
      (srcLine[i], srcPoint[i]) = (keys[i].srcLine, keys[i].srcPoint)
      placed[i] = eligible[i] and hasStation(srcLine[i], srcPoint[i])
      loose[i] = eligible[i] and not placed[i]
      if loose[i] and not (keys[i].srcX.isNaN or keys[i].rcvX.isNaN):
        sumX += abs(keys[i].srcX - keys[i].rcvX)
        sumY += abs(keys[i].srcY - keys[i].rcvY)
    var lines = stationLines(srcLine, srcPoint, placed)
    var sides: array[2, seq[int]]
    for i in 0 ..< n:
      if loose[i]:
        let (dx, dy) = (keys[i].srcX - keys[i].rcvX, keys[i].srcY - keys[i].rcvY)
        let along = if dx.isNaN or dy.isNaN: keys[i].offset
                    elif sumX >= sumY: dx
                    else: dy
        sides[if along < 0: 1 else: 0].add i
    for side in sides.mitems:
      side.sort(proc (a, b: int): int =
        result = cmp(offs[a], offs[b])
        if result == 0: result = cmp(a, b))
      if side.len > 0: lines.add side
    result.geometry.lines = lines
  let zeros = newSeq[int](n)
  let meta = initChunkMeta(rowsOf(keys, zeros), dt, 0, dead)

  proc trimOf(src: seq[FirstBreakPick]): tuple[tr: Trimmed; fit: ShotFit] =
    ## The model of `src`'s picks that noise picks do not set (`trimmedModel`): processSEG's
    ## fit of the picks still in, whose second segment stays only when it is supported.
    var pm, cf = newSeq[float64](n)
    for i in 0 ..< n:
      pm[i] = src[i].timeMs
      cf[i] = if mask[i]: src[i].confidence else: 0.0
    var last: ShotFit
    # What `fn` gave for each set of picks: a trim asks again for a set it has fitted (the end of
    # `trimmedModel` fits the first trim's set again), and a fit is the job's slowest step.
    var fitted = initTable[seq[bool], tuple[model: seq[float64]; fit: ShotFit; ok: bool]]()
    let fn = proc (use: openArray[bool]): seq[float64] =
      if @use in fitted:
        let e = fitted[@use]
        if e.ok: last = e.fit
        return e.model
      var fp = src
      for i in 0 ..< n:
        if not use[i]: fp[i].confidence = 0
      var fit: ShotFit
      try:
        fitShot(meta, fp, ShotFitParams(), fit)
      except ValueError:
        fitted[@use] = (@[], fit, false)
        return @[]
      if fit.used < 3 or not (fit.v1 > 0 and fit.v1 < Inf):
        fitted[@use] = (@[], fit, false)
        return @[]
      let one = lineFit(offs, pm, use)
      if one.ok:
        let two = fit.v2 > 0 and fit.v2 < Inf and fit.crossover > 0 and fit.crossover < Inf
        var keep = false
        if two:
          var r1, r2: seq[float64]
          var beyond = 0
          for i in 0 ..< n:
            if use[i] and not offs[i].isNaN and not fit.modelMs[i].isNaN:
              r1.add pm[i] - (one.interceptMs + one.msPerUnit * offs[i])
              r2.add pm[i] - fit.modelMs[i]
              if offs[i] > fit.crossover: inc beyond
          let (s1, s2) = (robustSigma(r1), robustSigma(r2))
          keep = keepSecond(beyond, s1, s2)
          if not keep and beyond >= MinSecondPicks and not (s1.isNaN or s2.isNaN):
            # the support over ALL confident picks, not only those kept: when most picks lie on
            # the second segment, the trimming starts there, and the few bent picks it lets back
            # do not move the kept set's sigma, while the confident picks the two segments hold
            # show the bend
            let (cut1, cut2) = (max(TrimFloorMs, TrimSigmas * s1), max(TrimFloorMs,
              TrimSigmas * s2))
            var sup1, sup2 = 0
            for i in 0 ..< n:
              if cf[i] >= ConfidentPick and not pm[i].isNaN and not offs[i].isNaN and
                  not fit.modelMs[i].isNaN:
                if abs(pm[i] - (one.interceptMs + one.msPerUnit * offs[i])) <= cut1: inc sup1
                if abs(pm[i] - fit.modelMs[i]) <= cut2: inc sup2
            keep = sup2 >= sup1 + MinSecondPicks and s2 <= BendSigmaShare * s1
        if not keep:
          fit.interceptMs = one.interceptMs
          fit.v1 = 1000 / one.msPerUnit
          fit.v2 = NaN
          fit.crossover = Inf
          for i in 0 ..< n:
            if not fit.modelMs[i].isNaN:
              fit.modelMs[i] = one.interceptMs + one.msPerUnit * offs[i]
      last = fit
      fitted[@use] = (fit.modelMs, fit, true)
      fit.modelMs
    result.tr = trimmedModel(offs, pm, cf, fn)
    result.fit = last

  proc guidedBy(m: BreakModel; src: seq[FirstBreakPick]; doneBefore: int;
      halfMs: float64): seq[FirstBreakPick] =
    ## `src` with each eligible trace picked again within `halfMs` of `m`'s time (the search
    ## interval is centred on `m`); a pick on the first or last sample of that interval is none.
    var guides: seq[Guided] = @[]
    for gl in guideLines(m):
      var rows = newSeq[bool](n)
      for i in 0 ..< n:
        rows[i] = eligible[i] and offs[i] > gl.above and offs[i] <= gl.upTo
      guides.add (FirstBreakParams(guideVelocity: gl.velocity, guideT0Ms: gl.t0Ms,
        windowMs: GuidedWindowMs, beforeMs: halfMs, afterMs: halfMs), rows)
    result = src
    runPass(guides, result, doneBefore, smoothed)

  # The second pass: a model from the first pass's picks (without the noise ones), then every
  # trace picked again near it. The half-window follows that fit's scatter. Its search interval
  # is centred on that first-trim model; the picks are judged against the model fitted again to
  # them (`final`), with the same half-width. The two need not agree, which is why a pick on the
  # search's edge is dropped: a pick is comparable only strictly inside the interval searched
  # and strictly inside the band of the model it is judged against (else the trace is judged by
  # its first-pass pick, `applyRule`). The first-trim model lies some 4 to 6 ms later than the
  # refit one on the tests' synthetic records (the first pass picks the samples as recorded,
  # later than the guided pass on the smoothed copy), so a 20 ms search reaches only 14 to 16 ms
  # before the refit model; the search is left centred where it is.
  let firstTrim = trimOf(picks)
  let firstW = guideWindowMs(firstTrim.tr.sigmaMs)
  var fitted = picks
  var final = firstTrim
  if firstTrim.tr.trusted:
    let again = guidedBy(firstTrim.fit.fitModel, picks, n, firstW)
    stopIfCut()
    let secondTrim = trimOf(again)
    if secondTrim.tr.trusted:
      (fitted, final) = (again, secondTrim)
      result.twoPass = true
    else:
      result.passNote = trustNote("The second, guided pass", secondTrim.tr.used,
        "the first-pass picks are shown")
  else:
    result.passNote = trustNote("The first pass", firstTrim.tr.used,
      "no second pass was made: the first-pass picks are shown")
  var shown = fitted
  # a given model guides a third pass; its window is the scatter of the fit in use. Its search
  # interval is centred on the given model, and `withModel` judges its picks against the same
  # model with the same half-width
  var shownW = firstW
  if guide.given:
    shownW = guideWindowMs(final.tr.sigmaMs)
    shown = guidedBy(guide, picks, 2 * n, shownW)
    stopIfCut()
    result.twoPass = true
  if result.twoPass: # the picks shown are the guided passes'
    result.pickWindowMs = GuidedWindowMs
    if smoothed: (result.pickedOn, result.highCutHz) = (pbSmoothed, cutHz)
  result.picks = fitted
  result.picked = 0
  for i in 0 ..< n:
    result.pickMs[i] = shown[i].timeMs
    result.confidence[i] = shown[i].confidence
    if not shown[i].timeMs.isNaN: inc result.picked
  result.used = final.tr.used
  if final.tr.trusted:
    result.fit = final.fit
    result.hasFit = true
    for i in 0 ..< n:
      result.modelMs[i] = final.fit.modelMs[i]
      if not result.modelMs[i].isNaN: inc result.modelled
    # where a break is expected: out to the farthest offsets where enough traces have a guided
    # pick comparable with the record's fit (the rule's own test, against the same model and
    # band), across any stretch where few have, and not past most of the picks both passes agree
    # on. A guided pick alone may be noise the window held
    result.geometry.guideWindowMs = firstW
    var seenNear, supported = newSeq[bool](n)
    for i in 0 ..< n:
      let m = final.fit.modelMs[i]
      seenNear[i] = isComparable(fitted[i].timeMs, fitted[i].confidence, m, firstW)
      supported[i] = isSupported(picks[i].timeMs, picks[i].confidence, m,
        final.tr.kept[i], final.tr.sigmaMs)
    result.geometry.rangeMax = expectedRange(offs, eligible, seenNear, supported)
    result.geometry.offsetAbs = offs
    result.geometry.firstMs = newSeq[float64](n)
    result.geometry.firstConf = newSeq[float64](n)
    for i in 0 ..< n:
      result.geometry.firstMs[i] = picks[i].timeMs
      result.geometry.firstConf[i] = picks[i].confidence
    # the picks' own scatter about the record's fit, and how many it compares within the range:
    # the rule's limits, and a given model's match, are measured against these
    var fp, fc = newSeq[float64](n)
    for i in 0 ..< n: (fp[i], fc[i]) = (fitted[i].timeMs, fitted[i].confidence)
    let own = applyRule(fp, fc, final.fit.modelMs, result.geometry)
    result.geometry.ownSigmaMs = own.misfitSigmaMs
    result.geometry.ownComparable = own.nComparable
    result.geometry.guideWindowMs = shownW
    result.setRule()
  # The scan uses the default fit. For As recorded, keep the picks and rule above and
  # obtain that same fit for SNR only, with the same fallback to the trusted first pass.
  result.snrWhy = snrStart(why, keys)
  if final.tr.trusted:
    var reference = final
    if pick == pbAsRecorded and prepareSmoothing().len == 0:
      let smooth = guidedBy(firstTrim.fit.fitModel, picks, total - n, firstW)
      stopIfCut()
      let refit = trimOf(smooth)
      reference = if refit.tr.trusted: refit else: firstTrim
    result.snrGapMs = guideWindowMs(reference.tr.sigmaMs)
    let rotated = if result.fittedFrom.len > 0: rotatedOf(f, traces, keys) else: @[]
    cutStop = measureSnr(file, path, traces, keys, reference.fit.modelMs, view, viewWs, cols,
      rotated, progress, total, result)
    stopIfCut()
  result.snr = snrSummary(result.snrDb)

proc firstBreaksWork*(file: ptr SeismicFile; path: string; key: BreakKey;
    traces: Slice[int]; to: Poster; gather = false; unitOff: seq[int] = @[];
    view: CorrelateView = CorrelateView(); positionUnit = suNotGiven): JobWork {.jobMaker.} =
  ## The work of a job that finds the first breaks of record `key.gather`
  ## (`traces`) of open file `key.file` (`file`, at `path`) and posts them
  ## (`mkFirstBreaks`). Submitted with the file in `reads`. For a correlated `view` the
  ## worker reads listen-time traces from the raw file. `positionUnit` includes angles.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var found: FirstBreaks
    {.cast(gcsafe).}:
      ctx.setPhase "picking and fitting the first breaks"
      found = breaksOfRecord(file, path, traces, key.killed,
        proc (done, total: int): bool = ctx.progress(done, total), key.off, key.guide,
        key.pick, view = view, gather = gather, unitOff = unitOff,
        positionUnit = positionUnit)
      found.key = key
    discard ctx.progress(1, 1)
    clearCycleRoots()
    to.post Msg(job: ctx.id, kind: mkFirstBreaks, breaks: move found)
