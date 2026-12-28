## A geophone's lost low frequencies, restored in the plot (`core/geophonefix`): the choice in
## the plot's filters, which traces it reaches, what the reader and the Headers window's
## samples hold, and where it is kept. The answers are known: the traces are made by a
## geophone's response computed here, `H = -r^2 / (1 - r^2 + 2ihr)`, `r = f / f0`.
##
## - A 2-80 Hz sweep through 15 Hz and 0.70, correlated, then restored: the peak within 1 %
##   of the unfiltered one and at its time; not restored, 0.70 of it and 2 ms early.
## - Lift and phase at 2, 5, 15 and 30 Hz within 0.2 dB and 1 degree.
## - Hydrophone, accelerometer, auxiliary and dead traces, and components with no constants
##   or with one, bit for bit as before; so is every trace while it is off or shown raw.
## - Also with a trace's own filter (after, instead), one left out of the plot's filters, a
##   reversal, a time shift and "Filter the Aux traces too".
## - A zoom shows the samples of the whole trace; so do the Headers window's samples.
## - Constants, the reference and the project's choice change it while it is on.
## - Receiver and CMP gathers of several components: each trace by its own; the Aux window: none.
## - Kept in the project, for the session only by an agent.
## - While the reader is held (the next record, a new order) an agent reads that it is not
##   known whether the choice runs, and the reader is still asked for the same restoration.
## - The lines of the lift against the formula at a limit of 40 and 20 dB; the constant a
##   component lacks is named; Explain, the agent's count and Compare go by what is restored.
##
## Seen to fail, each with the one thing named taken out:
## - in `fitOf` the test of an auxiliary, a dead, a hydrophone or an accelerometer trace, or of
##   both constants typed: "restored, not auxiliary", "restored, not dead" and so on;
## - in `resolve` the test of the constants, the interval, Nyquist or a reference below
##   0.1 Hz: the assertion of that reason; `runs` without `on`: "off, it runs";
## - Raw left out of `geophoneShown`: "raw is not as recorded";
## - whole traces not asked for (`requestView`): "wiggle: not the whole trace's"; the same in
##   the Headers window (`readSamples`): "the part kept was restored alone";
## - `followGeophone` never asking: "another constant left the plot as it was"; a changed
##   choice not asked for by its command: "a change of the choice was not asked for at once";
## - the choice left in a trace's own filter: "a trace's own filter took the plot's choice";
## - a document that writes it at its default: "a project that never used it holds it";
## - Raw offered for filters alone: "Raw cannot be chosen"; an option that is on refused while
##   it cannot run: "it cannot be turned off";
## - the limit left out of the line (`liftLine`): the line "is not" the formula's; the names of
##   the missing constants (`why`): "No trace shown has ... natural frequency typed";
##   Explain without the count: "explained as restored with no trace that is"; the agent's
##   count not gated: "traces counted as restored"; Compare's note without the trace's fit:
##   "said of a trace that is not restored";
## - `tracesKnown` without the layout, or without the order: "known before the layout",
##   "known before the order"; `geophoneShown` waiting for the order too: "the order changed
##   what the reader is asked for"; the agent's nulls: "runs is not null";
## - the constant a half-typed component lacks (`constantsProblem`): "Type the geophone's
##   natural frequency and damping first" is said; `lacksConstants`: "no way to Sensors";
## - using `gathers` for settings made `Gathers` nonempty on Windows, so New was refused;
## - the floor of the approximate time: "its first 0 s".

import std/[complex, json, math, options, os, sequtils, strutils]
import parseSEG
import processSEG/fft/plan
import processSEG/core/workspace
import processSEG/stack/binning
import processSEG/vibroseis/sweep
import viewSEG/core/[explain, geophonefix, nif, optiondocs, receivergather, seismicdocs, sensors,
    settingsnif, spectra, state]
import viewSEG/core/inspector {.all.}
from viewSEG/core/analysis/plotnames import AnalysisWindow, headLine
from viewSEG/core/app/plotchoices import PlotChoices, editProcessing, effectiveProcessing
from viewSEG/core/foldjobs import surveyFoldGrid
from viewSEG/core/outputjobs import processingSentence
import viewSEG/remote/[stateparts, tools]
import utils/[chosenref, faultyfs, fixtures, records, waiting, tilefixtures]

const
  DtMs = 2.0
  SweepMs = 6000.0
  ArrivalMs = 1000.0
  RecordSamples = 5000 # 10 s: 4 s of listen time
  Z = 0                # 15 Hz, 0.70 geophone, through the sweep
  Y = 1                # the same ground motion, not filtered; no constants typed
  Hydro = 2
  Aux = 3
  Dead = 4
  X = 5                # another geophone, 10 Hz and 0.60
  Unnamed = 6          # names no component
  Codes = [12'i16, 13, 11, 5, 2, 14, 1]

func response(hz, f0, h: float64): Complex64 =
  ## The geophone's answer to velocity at `hz`.
  let r = hz / f0
  complex64(-r * r) / complex64(1 - r * r, 2 * h * r)

proc throughGeophone(x: openArray[float64]; f0, h: float64): seq[float32] =
  ## `x`, sampled every `DtMs`, as the geophone records it.
  let n = nextFastLen(x.len + 4000)
  let fft = initFftPlan(float64, n)
  var ws = initWorkspace()
  ws.reserve(fft.workspaceSize(batched = false))
  var buf = newSeq[float64](n)
  for i, v in x: buf[i] = v
  var re, im = newSeq[float64](fft.bins)
  fft.forward(buf, re, im, ws)
  for k in 0 ..< fft.bins:
    let v = complex64(re[k], im[k]) * response(float64(k) * 1000 / (float64(n) * DtMs), f0, h)
    (re[k], im[k]) = (v.re, v.im)
  fft.inverse(re, im, buf, ws)
  for i in 0 ..< x.len: result.add float32(buf[i])

func noise(seed, i: int): float32 =
  float32(sin(float64(i * (seed + 3)) * 0.37) + 0.5 * cos(float64(i * i mod 977)))

proc writeRecord(path: string; traces: openArray[seq[float32]]; codes: openArray[int16]) =
  var w = openSeismicWriter(path, SegyOutputOptions(revision: SegyRevision(major: 1, minor: 0),
    format: st5, measurementSystem: 1, text: @["C01 geophone response"]))
  for i, x in traces:
    var k = initTraceKeys()
    (k.record, k.channel, k.t0Ms, k.intervalUs) = (1.0, float64(i + 1), 0.0, DtMs * 1000)
    k.traceCode = codes[i]
    k.status = case codes[i]
      of 2: tsDead
      of 5: tsAuxiliary
      else: tsLive
    if codes[i] in 11'i16 .. 17'i16: k.component = uint8(codes[i])
    w.writeTrace(k, x)
  doAssert w.close().len == 0, "the record did not close"

proc sweepRecord(path: string) =
  ## The sweep arriving at `ArrivalMs` on every seismic trace, each as its sensor has it.
  let sweep = linearSweep(2, 80, SweepMs, DtMs, initSweepTaper(300, 300)).sweepSamples
  var ground = newSeq[float64](RecordSamples)
  for i, v in sweep: ground[int(ArrivalMs / DtMs) + i] = v
  var traces = newSeq[seq[float32]](Codes.len)
  for i in 0 ..< Codes.len:
    traces[i] = newSeqOfCap[float32](RecordSamples)
    for j in 0 ..< RecordSamples: traces[i].add noise(i, j)
  traces[Z] = ground.throughGeophone(15, 0.70)
  traces[Y] = ground.mapIt(float32(it))
  traces[X] = ground.throughGeophone(10, 0.60)
  traces[Unnamed] = ground.throughGeophone(15, 0.70)
  writeRecord(path, traces, Codes)

proc panel0(st: AppState): lent Panel = st.panel(MainPanel)

proc answered(st: AppState): bool =
  let p = st.panel0
  p.laidOut and not p.pending.isEmpty and p.pending.gen == p.requestGen and
    st.tiles(0).len > 0 and st.tiles(0).lastTile.request == p.pending and
    p.geophone == st.geophoneShown(p)

proc whole(st: var AppState): Tile =
  ## Every sample of every trace the plot shows.
  let lay = st.panel0.layout
  var view = fitAll(lay, 800, 2 * lay.samples)
  st.apply Command(kind: ckView, panel: MainPanel, view: view)
  doAssert st.settle(st.answered), "no tile came"
  result = st.tiles(0).lastTile.copyTile
  doAssert result.request.decimation == 1 and result.columns >= lay.samples, $result.request

proc rowOf(t: Tile; trace: int): seq[float32] =
  let r = t.traces.find(trace)
  doAssert r >= 0, "trace " & $trace & " is not in the tile"
  t.data[r * t.columns ..< (r + 1) * t.columns]

proc start(dir, path: string): AppState =
  ## A run that shows every trace of `path` with no gain.
  result = initAppState()
  result.readyArchive(dir)
  result.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  # what is remembered of the file is known too: an edit waits for it
  doAssert result.settle(result.sessions.len == 1 and result.panel0.laidOut and
    result.decided(path) and not result.remembering(path).looking)
  result.apply Command(kind: ckFilter, panel: MainPanel,
    filter: TraceFilter(seismic: true, auxiliary: true))
  var d = result.panel0.layers[0].display
  d.gain = dgNone
  result.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
  doAssert result.settle(result.panel0.laidOut and result.panel0.layout.traces > 0)

proc report(st: AppState): JsonNode =
  ## What an agent reads of the choice.
  let answer = parseJson(st.stateReport(Frontend(), """{"parts":["panels"]}"""))
  parseJson(answer["content"][0]["text"].getStr)["panels"][0]["geophone"]

proc constants(st: var AppState; component: int; hz, damping: float64) =
  st.apply Command(kind: ckSensor, sensorComponent: component, sensorNaturalHz: hz,
    sensorDamping: damping)

proc filters(st: var AppState; pr: Processing; origin = coWindow) =
  st.apply Command(kind: ckProcessing, panel: MainPanel, processing: pr, origin: origin)

proc generated(st: var AppState; name: string; f1, f2, lengthMs: float64) =
  ## Generates a reference and chooses it.
  st.apply Command(kind: ckGenerateReference, refGenerate: GeneratedReference(name: name,
    law: rlLinear, f1Hz: f1, f2Hz: f2, durationMs: lengthMs, dtMs: DtMs, taperStartMs: 300,
    taperEndMs: 300, amplitude: 1))
  doAssert st.settle(st.references.entries.anyIt(it.name == name)), "no reference " & name
  for e in st.references.entries:
    if e.name == name: st.apply Command(kind: ckSelectReference, refId: e.id)

func restoring(lowestHz = 0.0; limitDb = 40.0): Processing =
  Processing(geophone: GeophoneFix(on: true, lowestHz: lowestHz, limitDb: limitDb))

proc keysOf(code: int16; sensorType = 0'u8; component = 0'u8; status = tsLive): TraceKeys =
  result = initTraceKeys()
  (result.traceCode, result.sensorType, result.component, result.status) =
    (code, sensorType, component, status)

proc table(rows: openArray[(int, float64, float64)]): SensorTable =
  for (c, hz, damping) in rows:
    doAssert result.put(SensorRow(component: uint8(c), naturalHz: hz, damping: damping))

const FromTwo = ReferenceLowest(known: lkGenerated, hz: 2)

proc liftsSaid() =
  ## The drop-down's live line against the design's formula: the lift at a frequency is what
  ## the response lost there, `-20 log10 |H|`, but no more than the limit.
  proc expected(hz, limitDb: float64): string =
    let db = int(round(min(limitDb, -20 * log10(abs(response(hz, 15, 0.70))))))
    (if db < 0: "" else: "+") & $db & " dB"
  proc tallyOf(run: GeophoneRun; codes: openArray[int16]): GeophoneTally =
    for c in codes:
      var k = keysOf(c)
      k.component = uint8(c)
      result.add(run, k)
  let sensors = table([(12, 15.0, 0.70)])
  for limit in [40.0, 20.0]:
    let run = GeophoneFix(on: true, lowestHz: 2, limitDb: limit).resolve(sensors, FromTwo, 2)
    let lines = run.liftLines(run.tallyOf([12'i16]))
    doAssert lines.len == 1, $lines
    let head = "15 Hz, damping 0.70: " & expected(2, limit) & " at 2 Hz, " &
      expected(5, limit) & " at 5 Hz, " & expected(15, limit) & " at 15 Hz"
    doAssert lines[0].startsWith(head), lines[0] & " is not " & head
    let held = "; not fully restored below "
    doAssert (held in lines[0]) == (-20 * log10(abs(response(2, 15, 0.70))) > limit), lines[0]
    if held in lines[0]:
      let hz = parseFloat(lines[0].split(held)[1].split(" ")[0])
      doAssert abs(-20 * log10(abs(response(hz, 15, 0.70))) - limit) < 0.5, lines[0]
  # one line a geophone when they differ, one for those alike, named by component
  let two = GeophoneFix(on: true, lowestHz: 2).resolve(table([(12, 15.0, 0.70),
    (13, 15.0, 0.70), (14, 10.0, 0.60)]), FromTwo, 2)
  let tally = two.tallyOf([12'i16, 13, 14, 11])
  let lines = two.liftLines(tally)
  doAssert lines.len == 2 and lines[0].startsWith("Z, Y: 15 Hz") and
    lines[1].startsWith("X: 10 Hz"), $lines
  doAssert two.lowEndLabel(tally) ==
    "low end from 2 Hz (15 Hz, 0.70; 10 Hz, 0.60, at most 40 dB)", two.lowEndLabel(tally)
  doAssert tally.leftWords == "1 trace is left as recorded: 1 hydrophone."

proc choices() =
  block lowest:
    let sensors = table([(12, 15.0, 0.7)])
    let fix = GeophoneFix(on: true)
    template why(reference: ReferenceLowest; typed = 0.0): string =
      GeophoneFix(on: true, lowestHz: typed).resolve(sensors, reference, 2).why
    let own = fix.resolve(sensors, FromTwo, 2)
    doAssert own.runs and own.lowestHz == 2 and own.fromReference
    let typed = GeophoneFix(on: true, lowestHz: 3).resolve(sensors, FromTwo, 2)
    doAssert typed.runs and typed.lowestHz == 3 and not typed.fromReference, "typed wins"
    doAssert why(ReferenceLowest(known: lkRecorded)) == "Type the lowest frequency of the " &
      "sweep: the reference is a recorded trace, which does not state it."
    doAssert why(ReferenceLowest()) ==
      "Type the lowest frequency of the sweep: no reference is chosen."
    doAssert "still being read" in why(ReferenceLowest(known: lkReading))
    doAssert "no longer in the archive" in why(ReferenceLowest(known: lkGone))
    doAssert "below 0.1 Hz" in why(ReferenceLowest(known: lkGenerated, hz: 0)), "0 Hz ran"
    doAssert why(ReferenceLowest(), 250) == "The lowest frequency (250 Hz) is not below " &
      "Nyquist (250 Hz).", why(ReferenceLowest(), 250)
    doAssert not GeophoneFix(lowestHz: 2).resolve(sensors, FromTwo, 2).runs, "off, it runs"
    doAssert fix.resolve(sensors, FromTwo, 0).why ==
      "The headers of this file give no sample interval."
    const Place = "Project > Project settings... > Sensors."
    for (sensors, said) in [
        (SensorTable(), "Type the geophone's natural frequency and damping first: "),
        (table([(12, 15.0, 0.0)]), "Type the damping of Z too: "),
        (table([(12, 0.0, 0.7)]), "Type the natural frequency of Z too: "),
        (table([(12, 15.0, 0.0), (14, 10.0, 0.0)]), "Type the damping of Z and X too: "),
        (table([(12, 15.0, 0.0), (14, 0.0, 0.6)]),
          "Type the natural frequency of X and the damping of Z too: "),
        (table([(0, 15.0, 0.0)]), "Type the damping of traces that name no component too: ")]:
      let run = fix.resolve(sensors, FromTwo, 2)
      doAssert not run.runs and run.why == said & Place, run.why
      doAssert run.sensorsHelp(GeophoneTally()), "no way to Sensors: " & run.why

  block notKnownYet:
    let run = GeophoneFix(on: true).resolve(table([(12, 15.0, 0.7)]), FromTwo, 0)
    let waiting = run.pending
    doAssert waiting.waits and not waiting.runs and waiting.why == "", waiting.why
    doAssert waiting.sameChoice(run) and waiting.lowestHz == 2 and waiting.fromReference
    doAssert not waiting.sameChoice(GeophoneFix(on: true, lowestHz: 3).resolve(
      table([(12, 15.0, 0.7)]), FromTwo, 0)), "another frequency is the same choice"

  block firstMoments:
    for (hz, said) in [(3.0, "0.33 s"), (2.0, "0.5 s"), (1.0, "1 s"), (0.1, "10 s"),
        (1000.0, "0.01 s")]:
      let note = GeophoneFix(on: true, lowestHz: hz).resolve(SensorTable(), FromTwo, 2)
        .firstMomentsNote(correlated = true)
      doAssert note.endsWith("its first " & said & " are approximate."), note

  block fits:
    let run = GeophoneFix(on: true).resolve(
      table([(0, 5.0, 0.7), (2, 15.0, 0.7), (6, 15.0, 0.7), (12, 15.0, 0.7), (13, 10.0, 0.0)]),
      FromTwo, 2)
    for (keys, fit) in [(keysOf(12), gfRestored), (keysOf(1), gfRestored),
        (keysOf(0, 2, 2), gfRestored), (keysOf(13), gfIncomplete), (keysOf(14), gfNoConstants),
        (keysOf(11), gfHydrophone), (keysOf(0, 1, 2), gfHydrophone),
        (keysOf(0, 6, 2), gfAccelerometer), (keysOf(0, 9, 6), gfAccelerometer),
        (keysOf(5, status = tsAuxiliary), gfAuxiliary),
        (keysOf(12, status = tsDead), gfDead)]:
      var k = keys
      if k.traceCode in 12'i16 .. 14'i16: k.component = uint8(k.traceCode)
      doAssert run.fitOf(k) == fit, $run.fitOf(k) & ", not " & $fit & ": code " &
        $k.traceCode & ", sensor type " & $k.sensorType

  block nothingFits:
    let run = GeophoneFix(on: true).resolve(table([(12, 15.0, 0.7)]), FromTwo, 2)
    var tally: GeophoneTally
    doAssert run.why(tally) == "", "no trace counted: " & run.why(tally)
    tally.counts[gfHydrophone] = 3
    doAssert run.why(tally) == "No trace shown has a geophone with a natural frequency typed."
    doAssert not run.sensorsHelp(tally), "constants would not help a hydrophone"
    inc tally.counts[gfRestored]
    doAssert run.why(tally) == ""

  block oneConstant:
    # the sentence names the constant a component lacks
    let run = GeophoneFix(on: true).resolve(table([(12, 15.0, 0.7), (13, 10.0, 0.0),
      (14, 0.0, 0.6)]), FromTwo, 2)
    proc said(codes: openArray[int16]): string =
      var tally: GeophoneTally
      for c in codes:
        var k = keysOf(c)
        k.component = uint8(c)
        tally.add(run, k)
      doAssert run.sensorsHelp(tally)
      run.why(tally)
    const Lead = "No trace shown has a geophone with both constants typed: "
    doAssert said([13'i16]) == Lead & "the damping is missing.", said([13'i16])
    doAssert said([14'i16]) == Lead & "the natural frequency is missing."
    doAssert said([13'i16, 14]) == Lead &
      "the natural frequency or the damping is missing."

  block bounds:
    let p = Processing(geophone: GeophoneFix(on: true, lowestHz: -1, limitDb: 99)).bounded
    doAssert p.geophone == GeophoneFix(on: true, limitDb: 60), $p.geophone
    doAssert Processing(geophone: GeophoneFix(lowestHz: 0.01, limitDb: NaN)).bounded.geophone ==
      GeophoneFix(lowestHz: 0.1)
    doAssert bounded(OwnFilter(spec: restoring(2))).spec.geophone == GeophoneFix(),
      "a trace's own filter took the plot's choice"

  block kept:
    proc read(p: Processing): Processing =
      var w = initNifWriter()
      w.writeProcessing(p)
      var problems: seq[string]
      for n in parseNif(w.finish, "test"):
        if n.isTree("processing"): result = readProcessing(n, "test", Processing(), problems)
      doAssert problems.len == 0, $problems
    for fix in [GeophoneFix(), GeophoneFix(on: true), GeophoneFix(on: true, lowestHz: 1.5,
        limitDb: 28), GeophoneFix(lowestHz: 3)]:
      doAssert read(Processing(geophone: fix)).geophone == fix, $fix
    var w = initNifWriter()
    w.writeProcessing(Processing())
    doAssert "geophone" notin w.finish, "a project that never used it holds it"
    # an edit replays the choice alone on what the project keeps
    var choice = PlotChoices()
    var stored = Processing(dc: dcMean)
    doAssert choice.editProcessing(stored, Processing(), restoring(2), keep = true)
    doAssert stored == Processing(dc: dcMean, geophone: restoring(2).geophone), $stored
    doAssert not choice.editProcessing(stored, stored, Processing(dc: dcMean), keep = false)
    doAssert stored.geophone.on and not choice.effectiveProcessing(stored).geophone.on

proc words() =
  let on = restoring(2)
  doAssert processingSentence(on).endsWith(LowEndNotHere)
  doAssert LowEndNotHere notin processingSentence(Processing(dc: dcMean))
  # (the words are of the answer on show: the filters it was asked with)
  var sw = SpectrumWindow(processing: on)
  sw.spectrum.raw = @[1.0]
  sw.spectrum.pick = sw.pickOf
  doAssert sw.filterText.endsWith(LowEndNotHere), sw.filterText
  sw.spectrum.pick.processing = Processing()
  doAssert LowEndNotHere notin sw.filterText
  func shown(view: AnalysisView; pr: Processing): AnalysisWindow =
    result = AnalysisWindow(view: view, processing: pr)
    result.result.pick = result.pickOf
  for view in [avSpectrogram, avFk]:
    doAssert LowEndNotHere in shown(view, on).headLine, $view
    doAssert LowEndNotHere notin shown(view, Processing()).headLine, $view
    doAssert LowEndNotHere notin AnalysisWindow(view: view, processing: on).headLine,
      "the line names filters not on show"
  doAssert LowEndNotHere notin shown(avVibrator, on).headLine
  doAssert filterLabel(on) == "Filters: restore low frequencies"
  doAssert filterLabel(Processing()) == "Filters: none"

proc peakOf(x: openArray[float32]): (int, float64) =
  ## Where `x` is largest, its sign kept, and how large.
  for i, v in x:
    if float64(v) > result[1]: result = (i, float64(v))

proc correlated(dir: string; path: string; asView: bool) =
  ## The sweep correlated by the program, as a view of the raw record or a copy in memory.
  var st = start(dir / ("corr" & $asView), path)
  if asView: st.setCorrelateLimit(1)
  st.generated("sweep", 2, 80, SweepMs)
  st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
  doAssert st.settle(st.sessions[st.shownFile(0)].derived and st.panel0.laidOut and
    not st.correlating and st.panel0.layout.samples in 1 ..< RecordSamples), "not correlated"
  doAssert st.sessions[st.shownFile(0)].isCorrelatedView == asView
  let off = st.whole
  let arrival = int(ArrivalMs / DtMs)
  let (at, peak) = off.rowOf(Y).peakOf
  let (lostAt, lost) = off.rowOf(Z).peakOf
  doAssert at == arrival, "the peak is at " & $at & " of " & $off.request & ", " &
    $st.panel0.layout
  doAssert lostAt == arrival - 1 and abs(lost / peak - 0.70) < 0.02,
    "unrestored " & $(lost / peak) & " at " & $(lostAt - arrival)
  st.constants(12, 15, 0.70)
  st.filters(restoring())
  let on = st.whole
  let (backAt, back) = on.rowOf(Z).peakOf
  doAssert backAt == arrival and abs(back / peak - 1) < 0.01,
    "restored " & $(back / peak) & " at " & $(backAt - arrival)
  for t in [Y, Hydro, Aux, Dead, X, Unnamed]:
    doAssert on.rowOf(t) == off.rowOf(t), "trace " & $t & " changed"
  doAssert "after it was correlated" in $st.report["note"], $st.report
  # the same request again, at a zoom: not from the buffers kept for a plain view
  st.filters(Processing())
  doAssert st.whole.rowOf(Z) == off.rowOf(Z), "off, the view is not as before"
  st.filters(restoring())
  doAssert st.whole.rowOf(Z) == on.rowOf(Z), "on again, the view is not restored"
  st.shutdown()

proc tones(dir: string) =
  ## Each tone through the geophone and back: what the restoration does to it, by itself.
  const
    Hz = [2.0, 5.0, 15.0, 30.0]
    Samples = 8000 # 16 s, measured over 4 s in the middle
  let path = dir / "tones.sgy"
  var traces: seq[seq[float32]]
  for hz in Hz:
    var x = newSeq[float32](Samples)
    for i in 0 ..< Samples: x[i] = float32(cos(2 * PI * hz * float64(i) * DtMs / 1000))
    traces.add x
  writeRecord(path, traces, [12'i16, 12, 12, 12])
  var st = start(dir / "tones", path)
  st.constants(12, 15, 0.70)
  st.filters(restoring(1.0))
  let t = st.whole
  for i, hz in Hz:
    let y = t.rowOf(i)
    var sum: Complex64
    for j in 3000 ..< 5000:
      sum += float64(y[j]) * exp(complex64(0, -2 * PI * hz * float64(j) * DtMs / 1000))
    let got = sum / 1000.0
    let want = inv(response(hz, 15, 0.70))
    let db = 20 * log10(abs(got) / abs(want))
    let degrees = radToDeg(phase(got / want))
    doAssert abs(db) < 0.2 and abs(degrees) < 1, $hz & " Hz is off by " & $db & " dB and " &
      $degrees & " degrees"
  st.shutdown()

proc plot(dir, path: string) =
  var st = start(dir / "plot", path)
  let base = st.sessions[0].base
  let off = st.whole
  st.constants(12, 15, 0.70)
  st.constants(14, 10, 0.60)
  st.apply Command(kind: ckSensor, sensorComponent: 0, sensorNaturalHz: 15, sensorDamping: NaN)
  doAssert st.whole.data == off.data, "constants alone changed the plot"

  block noLowest:
    st.filters(restoring())
    doAssert st.whole.data == off.data
    let r = st.report
    doAssert r["on"].getBool and not r["runs"].getBool and r["lowestHz"].kind == JNull, $r
    doAssert r["why"].getStr == "Type the lowest frequency of the sweep: no reference is chosen."
    doAssert r["traces"].getInt == 0, "traces counted as restored: " & $r
  doAssert "low end" notin st.explainSeismic(0), "explained as restored"
  st.filters(restoring(2))
  doAssert st.panel0.geophone.runs, "a change of the choice was not asked for at once"
  let on = st.whole

  block whichTraces:
    for t in [Y, Hydro, Aux, Dead, Unnamed]:
      doAssert on.rowOf(t) == off.rowOf(t), "trace " & $t & " changed"
    for t in [Z, X]:
      # the sweep as the ground had it, away from the ends
      var worst = 0.0
      for i in 1000 ..< 3000:
        worst = max(worst, abs(float64(on.rowOf(t)[i]) - float64(off.rowOf(Y)[i])))
      doAssert worst < 0.05, "trace " & $t & " is off by " & $worst
    let r = st.report
    doAssert r["runs"].getBool and r["traces"].getInt == 2 and
      r["lowestFrom"].getStr == "typed", $r
    doAssert r["leftAsRecorded"] == %*{"hydrophone": 1, "auxiliary": 1, "dead": 1,
      "noConstants": 1, "incomplete": 1}, $r
    doAssert "why" notin r and "was correlated before" in r["note"].getStr, $r
    doAssert "low end restored from 2 Hz (at most 40 dB)" in st.explainSeismic(0)
    doAssert on.raw == off.raw

  block raw:
    var pr = restoring(2)
    pr.raw = true
    st.filters(pr)
    doAssert st.whole.data == off.data, "raw is not as recorded"
    doAssert not st.report["runs"].getBool
    st.apply Command(kind: ckProcessing, panel: MainPanel, processingToggleRaw: true)
    doAssert st.whole.data == on.data, "back from raw it is not restored"

  block filtersToo:
    # one filter for all: restored first, then as the filter alone makes of the restored trace
    var pr = Processing(aux: true, dc: dcMean)
    st.filters(pr)
    let filtered = st.whole
    doAssert filtered.rowOf(Aux) != off.rowOf(Aux), "the auxiliary trace was not filtered"
    pr.geophone = restoring(2).geophone
    st.filters(pr)
    let both = st.whole
    for t in [Y, Hydro, Aux, Dead, Unnamed]:
      doAssert both.rowOf(t) == filtered.rowOf(t), "with Aux filtered, trace " & $t & " changed"
    doAssert both.rowOf(Z) != filtered.rowOf(Z)
    # left out of the plot's filters: restored all the same, and not filtered
    st.apply Command(kind: ckEdit, panel: MainPanel, edited: @[base + Z], edit: teExcluded,
      on: true)
    doAssert st.whole.rowOf(Z) == on.rowOf(Z), "a trace left out of the filters"
    st.apply Command(kind: ckEdit, panel: MainPanel, edited: @[base + Z], edit: teExcluded,
      on: false)

  block ownFilters:
    let own = Processing(dc: dcMean)
    st.filters(restoring(2))
    for place in FilterPlace:
      st.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[base + Z, base + Y],
        on: true, processing: own, filterPlace: place)
      let t = st.whole
      var want = on.rowOf(Z)
      let mean = sum(want.mapIt(float64(it))) / float64(want.len)
      for i, v in t.rowOf(Z):
        doAssert abs(float64(v) - (float64(want[i]) - mean)) < 1e-5, $place & " sample " & $i
      doAssert t.rowOf(X) == on.rowOf(X)
    st.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[base + Z, base + Y],
      on: false)

  block editsToo:
    st.apply Command(kind: ckEdit, panel: MainPanel, edited: @[base + Z], edit: teReversed,
      on: true)
    doAssert st.whole.rowOf(Z) == on.rowOf(Z).mapIt(-it), "reversed"
    st.apply Command(kind: ckEdit, panel: MainPanel, edited: @[base + Z], edit: teReversed,
      on: false)
    # shifted after it was restored: a shift brings in zeros, and no swing from their edge
    st.apply Command(kind: ckTimeShift, panel: MainPanel, edited: @[base + Z], on: true, ms: 40)
    let shifted = st.whole.rowOf(Z)
    doAssert shifted[0 ..< 20].allIt(it == 0) and
      shifted[20 .. ^1] == on.rowOf(Z)[0 ..< ^20], "shifted"
    st.apply Command(kind: ckTimeShift, panel: MainPanel, edited: @[base + Z], on: false)
    doAssert st.whole.data == on.data

  block zoom:
    # a fresh plot, so that no whole trace is at hand from before
    for mode in [dmWiggle, dmDensity]:
      var zoomed = start(dir / ("zoom" & $mode), path)
      var d = zoomed.panel0.layers[0].display
      d.mode = mode
      zoomed.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      zoomed.constants(12, 15, 0.70)
      let lay = zoomed.panel0.layout
      var view = fitAll(lay, 200, 200)
      view.timeMs = Span(lo: 3000, hi: 3400)
      zoomed.apply Command(kind: ckView, panel: MainPanel, view: view)
      zoomed.filters(restoring(2))
      doAssert zoomed.settle(zoomed.answered)
      template t: untyped = zoomed.tiles(0).lastTile
      doAssert t.request.decimation == 1 and t.columns < lay.samples, $t.request
      let a = t.request.firstSample
      doAssert t.rowOf(Z) == on.rowOf(Z)[a ..< a + t.columns], $mode & ": not the whole trace's"
      # resampled: the peaks of the same samples
      view.timeMs = Span(lo: 0, hi: 10_000)
      zoomed.apply Command(kind: ckView, panel: MainPanel, view: view)
      doAssert zoomed.settle(zoomed.answered)
      template far: untyped = zoomed.tiles(0).lastTile
      doAssert far.request.decimation > 1
      let every = far.request.decimation
      for c in 0 ..< min(far.columns, lay.samples div every):
        doAssert far.rowOf(Z)[c] in on.rowOf(Z)[c * every ..< (c + 1) * every], $mode
      zoomed.shutdown()

  block headers:
    var settings = st.settings
    settings.headers.asDisplayed = true
    st.apply Command(kind: ckSettings, settings: settings)
    st.apply Command(kind: ckInspect, inspect: {ipTraceSamples})
    st.apply Command(kind: ckSelect, traces: @[base + Z, base + Hydro])
    template samples(n: int): seq[float32] = st.inspection.answer.traces[n].samples
    proc read(st: AppState): bool =
      not st.inspection.waiting and st.inspection.answer.traces.len == 2 and
        st.inspection.answer.traces[0].displayed
    doAssert st.settle(st.read and samples(0) == on.rowOf(Z)), "Headers are not the plot's"
    doAssert samples(1) == on.rowOf(Hydro)
    st.filters(Processing())
    doAssert st.settle(st.read and samples(0) == off.rowOf(Z)), "Headers did not follow"
    st.filters(restoring(2))
    st.apply Command(kind: ckInspect, inspect: {})
    discard st.whole
    # a trace cut to what an answer keeps is restored whole first
    var f = openSeismic(path, keys = true)
    var d = TraceDetail(keys: f.traceKeys(Z), dtMs: DtMs)
    var ws = initWorkspace()
    readSamples(d, addr f, InspectTrace(id: Z, trace: Z, displayed: true), InspectRequest(
      samples: true, geophone: st.geophoneShown(st.panel0)), 700, ws)
    doAssert d.samples == on.rowOf(Z)[0 ..< 700], "the part kept was restored alone"
    # nothing to run for traces that do not fit
    doAssert st.geophoneShown(st.panel0).restorePipeline(f, [Hydro, Aux]).len == 0
    let off = GeophoneFix(lowestHz: 2).resolve(st.sensors, ReferenceLowest(), DtMs)
    doAssert off.restorePipeline(f, [Z]).len == 0, "off, it has something to run"
    f.close()

  block changesWhileOn:
    st.constants(12, 10, 0.60)
    doAssert st.settle(st.answered and st.tiles(0).lastTile.rowOf(Z) != on.rowOf(Z)),
      "another constant left the plot as it was"
    st.apply Command(kind: ckSensor, sensorComponent: 12, sensorForget: true)
    doAssert st.settle(st.answered and st.tiles(0).lastTile.rowOf(Z) == off.rowOf(Z)), "forgotten"
    st.constants(12, 15, 0.70)
    doAssert st.settle(st.answered and st.tiles(0).lastTile.data == on.data)
    # none typed: the lower frequency of the generated reference, a downsweep's end
    st.filters(restoring())
    doAssert st.whole.data == off.data
    st.generated("down", 80, 2, 4000)
    doAssert st.settle(st.answered and st.tiles(0).lastTile.data == on.data), "the downsweep's 2 Hz"
    doAssert st.report["lowestFrom"].getStr == "reference"
    st.apply Command(kind: ckSelectReference, refId: "")
    doAssert st.settle(st.answered and st.tiles(0).lastTile.data == off.data), "no reference"
    discard st.chooseStored(dir / "plot", base + Y)
    doAssert "a recorded trace" in st.report["why"].getStr, $st.report

  block auxWindow:
    # the second plot: its traces are auxiliary, so its choice changes none
    st.filters(restoring(2))
    st.apply Command(kind: ckAuxWindow, onScreen: true)
    doAssert st.panels.len == 2 and st.settle(st.panels[1].laidOut)
    let id = st.panels[1].id
    var d = st.panels[1].layers[0].display
    d.gain = dgNone
    st.apply Command(kind: ckDisplay, panel: id, display: d)
    proc data(st: var AppState): seq[float32] =
      let lay = st.panels[1].layout
      st.apply Command(kind: ckView, panel: id, view: fitAll(lay, 800, 2 * lay.samples))
      doAssert st.settle(st.tiles(1).len > 0 and st.tiles(1).lastTile.request == st.panels[1].pending)
      st.tiles(1).lastTile.data
    let plain = st.data
    st.apply Command(kind: ckProcessing, panel: id, processing: restoring(2))
    doAssert plain.len > 0 and st.data == plain, "the Aux window changed"
    st.apply Command(kind: ckAuxWindow, onScreen: false)

  block options:
    proc row(st: AppState; id: string): OptionDoc =
      for r in st.seismicDocs:
        if r.id == id: return r
      doAssert false, "no row " & id
    st.filters(Processing())
    let dim = st.row("seismic.filter.geophone")
    doAssert dim.value == "off" and not dim.available and "a recorded trace" in dim.whyNot
    st.filters(restoring())
    let stuck = st.row("seismic.filter.geophone")
    doAssert stuck.available and "a recorded trace" in stuck.explain, "it cannot be turned off"
    st.filters(restoring(2, 28))
    let lit = st.row("seismic.filter.geophone")
    doAssert lit.value == "on" and lit.available
    doAssert st.row("seismic.filter.geophone.lowest").value == "2.0"
    doAssert st.row("seismic.filter.geophone.limit").value == "28.0"
    doAssert st.row("seismic.filter.raw").available, "Raw cannot be chosen"
  st.shutdown()

proc gathers(fx: Fixtures) =
  ## A receiver gather and a CMP gather of several components, each trace by its own.
  let dir = fx.dir / "shots"
  createDir(dir)
  for i, code in [12'i16, 13, 11, 12]:
    var w = openSeismicWriter(dir / ("s" & $i & ".sgy"),
      SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
    var k = initTraceKeys()
    (k.record, k.channel, k.intervalUs, k.status, k.traceCode) = (1.0, 1.0, 2000.0, tsLive, code)
    var x: seq[float32]
    for j in 0 ..< 1500: x.add noise(i, j)
    w.writeTrace(k, x)
    doAssert w.close().len == 0
  let sps = fx.mapSps()
  var st = initAppState()
  st.readyArchive(fx.dir / "gather-settings")
  st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Gathers", dataFolders: @[dir])
  doAssert st.settle(st.inProject and st.projectOpening.len == 0)
  st.apply Command(kind: ckLoadSurvey, paths: @[sps.s, sps.r, fx.mapXps()])
  doAssert st.settle(st.survey.layers.len == 3 and st.jobs.active.len == 0)
  st.apply Command(kind: ckBrowse, paths: @[dir])
  doAssert st.settle(not st.fileList.scanning and st.fileList.folder == dir)
  st.constants(12, 15, 0.70)
  let grid = surveyFoldGrid(st.survey, NaN, NaN).get
  let ((sx, sy), (rx, ry)) = (mapSrc(0, 0), mapRcv(0, 0))
  let bin = grid.location(grid.binAt((sx + rx) / 2, (sy + ry) / 2))
  for cmd in [Command(kind: ckReceiverGather, gatherLine: 100, gatherPoint: 101,
      gatherComponent: -1, gatherFamily: sfSegy),
      Command(kind: ckCmpGather, cmpInline: int(bin.inline), cmpCrossline: int(bin.crossline))]:
    st.filters(Processing())
    let before = if st.shownFile(0) >= 0: st.sessions[st.shownFile(0)].id else: NoSession
    st.apply cmd
    doAssert st.settle(st.jobs.active.len == 0 and st.shownFile(0) >= 0 and
      st.sessions[st.shownFile(0)].id != before and st.sessions[st.shownFile(0)].gathered and
      st.panel0.laidOut and st.panel0.layout.traces == 4), $cmd.kind & " did not come: " &
      st.log[st.log.len - 1].text
    var d = st.panel0.layers[0].display
    d.gain = dgNone
    st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
    let off = st.whole
    st.filters(restoring(2))
    let on = st.whole
    for t in 0 ..< 4:
      let vertical = st.sessions[st.shownFile(0)].filePtr[].traceKeys(t).component == 12
      doAssert (on.rowOf(t) != off.rowOf(t)) == vertical, $cmd.kind & " trace " & $t
    doAssert st.report["traces"].getInt == 2, $st.report
  st.shutdown()

proc agent(dir, path: string) =
  var st = start(dir / "agent", path)
  st.constants(12, 15, 0.70)
  let fe = Frontend()
  var changed = false
  st.agentLevel = alWrite
  discard st.runCommand(fe, """{"kind": "processing", "panel": 1,
    "processing": {"geophone": {"on": true, "lowestHz": 2}}}""", changed)
  doAssert changed
  let pr = st.panel0.layers[0].processing
  doAssert pr.geophone == GeophoneFix(on: true, lowestHz: 2), $pr.geophone
  doAssert st.project.doc.processing == Processing(), "an agent's choice was kept"
  doAssert st.liveProcessing.geophone.on
  discard st.whole
  doAssert st.report["runs"].getBool, $st.report
  st.apply Command(kind: ckSensor, sensorComponent: 12, sensorForget: true)
  st.constants(17, 15, 0.70)
  doAssert not st.report["runs"].getBool and st.report["why"].getStr ==
    "No trace shown has a geophone with a natural frequency typed.", $st.report
  doAssert "low end" notin st.explainSeismic(0), "explained as restored with no trace that is"
  doAssert st.report["traces"].getInt == 0
  # Compare's copy is of the trace as recorded: said while its plot is restored
  st.apply Command(kind: ckSensor, sensorComponent: 17, sensorForget: true)
  st.constants(12, 15, 0.70)
  st.apply Command(kind: ckSetCompare, compareSlot: cwA, compareTrace: st.sessions[0].base + Z)
  st.apply Command(kind: ckSetCompare, compareSlot: cwB, compareTrace: st.sessions[0].base + Y)
  doAssert st.settle(st.compareA.filled and st.compareB.filled)
  proc compared(st: AppState): JsonNode =
    let answer = parseJson(st.stateReport(Frontend(), """{"parts":["compare"]}"""))
    parseJson(answer["content"][0]["text"].getStr)["compare"]
  doAssert compared(st)["slotA"]["note"].getStr == LowEndNotHere, $compared(st)
  doAssert "note" notin compared(st)["slotB"], "said of a trace that is not restored"
  var d = st.panel0.layers[0].display
  d.firstBreaks = true
  st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
  doAssert st.report["picks"].getStr == PickedAsRecorded, $st.report
  var shownRaw = restoring(2)
  shownRaw.raw = true
  st.filters(shownRaw)
  doAssert "note" notin compared(st)["slotA"], "said of a plot shown raw"
  st.filters(Processing())
  doAssert "note" notin compared(st)["slotA"], "said while the plot is not restored"
  st.shutdown()

proc held(dir: string) =
  ## The reader held in a read of the record shown: the next record and a new order wait.
  let path = dir / "held.sgy"
  var w = openSeismicWriter(path, SegyOutputOptions(revision: SegyRevision(major: 1, minor: 0),
    format: st5, measurementSystem: 1, text: @["C01 three records"]))
  for i in 0 ..< 6:
    var k = initTraceKeys()
    (k.record, k.channel, k.t0Ms, k.intervalUs) = (float64(1 + i div 2), float64(1 + i mod 2),
      0.0, DtMs * 1000)
    (k.traceCode, k.component, k.status) = (12'i16, 12'u8, tsLive)
    w.writeTrace(k, newSeq[float32](500))
  doAssert w.close().len == 0, "the record did not close"
  var st = start(dir / "held", path)
  st.constants(12, 15, 0.70)
  st.filters(restoring(2))
  discard st.whole
  doAssert st.report["runs"].getBool, $st.report
  install()
  defer:
    release(path)
    setFsHook(nil)
    setIoHook(nil)
  proc unknown(st: AppState; when0: string) =
    let r = st.report
    doAssert st.geophoneRun(st.panel0).waits, "known before the " & when0
    doAssert r["runs"].kind == JNull and r["traces"].kind == JNull and
      r["leftAsRecorded"].kind == JNull, "runs is not null: " & $r
    doAssert "why" notin r and r["lowestHz"].getFloat == 2, $r
  proc hold(st: var AppState; gather: int) =
    fault(path, fkHang, {foMapped})
    st.apply Command(kind: ckGather, panel: MainPanel, gather: gather)
    doAssert st.settle(hung() > 0 and st.panel0.shown.len == 2), "the reader was not held"

  st.hold(1)
  st.apply Command(kind: ckGather, panel: MainPanel, gather: 2)
  st.unknown("layout")
  release(path)
  doAssert st.settle(st.answered) and st.report["runs"].getBool, $st.report

  st.hold(1)
  let asked = st.geophoneShown(st.panel0)
  doAssert asked.runs
  st.apply Command(kind: ckSort, panel: MainPanel, order: @[SortKey(field: hfChannel,
    descending: true)])
  doAssert st.panel0.laidOut and st.panel0.shown.len == 0
  st.unknown("order")
  doAssert st.geophoneShown(st.panel0) == asked, "the order changed what the reader is asked for"
  release(path)
  doAssert st.settle(st.answered) and st.report["runs"].getBool, $st.report
  st.shutdown()

proc projects(dir, path: string) =
  ## Kept with the project, back when it is opened again, and not in another.
  proc run(): AppState =
    result = initAppState()
    result.readyArchive(dir / "projects")
  proc shows(st: var AppState): seq[float32] =
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.panel0.laidOut and st.panel0.layout.traces > 0)
    var d = st.panel0.layers[0].display
    d.gain = dgNone
    st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
    st.whole.rowOf(Z)
  var st = run()
  st.apply Command(kind: ckNewProject, projectPath: dir / "One")
  doAssert st.settle(st.inProject and st.jobs.active.len == 0)
  let off = st.shows
  st.constants(12, 15, 0.70)
  st.filters(restoring(2, 34))
  let on = st.whole.rowOf(Z)
  doAssert on != off
  st.shutdown()
  st = run()
  st.apply Command(kind: ckOpenProject, projectPath: dir / "One")
  doAssert st.settle(st.inProject and st.jobs.active.len == 0)
  doAssert st.project.doc.processing.geophone == GeophoneFix(on: true, lowestHz: 2, limitDb: 34)
  doAssert st.shows == on, "reopened, it is not restored"
  st.shutdown()
  st = run()
  st.apply Command(kind: ckNewProject, projectPath: dir / "Two")
  doAssert st.settle(st.inProject and st.jobs.active.len == 0)
  doAssert not st.liveProcessing.geophone.on and st.shows == off, "another project has it"
  st.shutdown()

proc main*() =
  liftsSaid()
  choices()
  words()
  withFixtures fx:
    let path = fx.dir / "record.sgy"
    sweepRecord(path)
    tones(fx.dir)
    plot(fx.dir, path)
    for asView in [true, false]: correlated(fx.dir, path, asView)
    agent(fx.dir, path)
    projects(fx.dir, path)
    gathers(fx)
    held(fx.dir)
  echo "tgeophonefix: ok"

when isMainModule:
  main()
