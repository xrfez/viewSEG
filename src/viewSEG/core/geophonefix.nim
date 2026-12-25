## Restores the low frequencies a geophone lost, on the traces a plot draws.
##
## A geophone answers less and less below its natural frequency, and turns the phase there.
## `GeophoneFix` is a plot's choice to undo that, kept with its filters: on or off, the
## lowest frequency to restore from and the most any frequency is raised by. It is resolved
## (`resolve`) with the constants typed per component (`core/sensors`) and the reference in
## force into a `GeophoneRun`, or into the reason why it cannot run. `restorePipeline`
## makes the processSEG operation (`geophoneOp`) that the plot's reader and the Headers
## window run on whole traces, as a stage of its own before the filters.
##
## Which traces it reaches (`fitOf`) follows from each trace's own headers and component: a
## hydrophone, an accelerometer, an auxiliary or dead trace, and one whose component has not
## both constants typed, stay as recorded. Nothing is guessed: without a typed lowest
## frequency only a generated reference gives one.
##
## While a plot waits for its reader to say what traces it shows, whether the choice runs on
## them is not known yet: its run is `pending`, and `waits` says so to all who ask.

import std/[math, strformat, strutils]
import parseSEG
import processSEG/pipeline
import processSEG/filter/geophone
import components, sensors

type
  GeophoneFix* = object
    ## A plot's choice to restore the low frequencies its geophones lost.
    on*: bool
    lowestHz*: float64       ## restored from here up, Hz; 0: the reference's lowest frequency
    limitDb*: float64 = 40.0 ## no frequency is raised by more than this

  LowestKnown* = enum
    ## What the reference in force says of the sweep's lowest frequency.
    lkNone      ## no reference is chosen
    lkGenerated ## a generated sweep: `ReferenceLowest.hz`
    lkRecorded  ## a recorded trace, which does not state it
    lkReading   ## the archive is still being read
    lkGone      ## the archive no longer holds the reference

  ReferenceLowest* = object
    ## The lowest frequency the reference in force gives.
    known*: LowestKnown
    hz*: float64 ## when `lkGenerated`

  GeophoneFit* = enum
    ## Whether a trace is restored, or why it stays as recorded.
    gfRestored = "restored"
    gfHydrophone = "hydrophone"
    gfAccelerometer = "accelerometer"
    gfAuxiliary = "auxiliary"
    gfDead = "dead"
    gfNoConstants = "noConstants" ## its component has neither constant typed
    gfIncomplete = "incomplete"   ## its component has one constant, not both

  GeophoneCounts* = array[GeophoneFit, int]
    ## How many traces are restored, and how many are left for each reason.

  GeophoneConstant* = enum
    ## One of the two constants typed for a component.
    gcNaturalHz = "natural frequency"
    gcDamping = "damping"

  GeophoneTally* = object
    ## What a walk over a plot's traces found: how many are restored or left, the components
    ## restored, and the constants missing where a component has only one typed.
    counts*: GeophoneCounts
    restored*: set[uint8]
    missing*: set[GeophoneConstant]

  Constants = object
    component: uint8
    naturalHz, damping: float64 ## 0 for one not typed

  GeophoneRun* = object
    ## A `GeophoneFix` resolved for one plot: what it runs with, or why it cannot.
    on, fromReference: bool
    lowest, limit: float64
    constants: seq[Constants]
    problem: string
    lacksConstants: bool ## `problem` is about constants to type
    waits: bool          ## the traces it is for are not known yet

const
  MinLowestHz* = 0.1         ## the lowest frequency restored from, at least
  MaxLowestHz* = 1000.0      ## the lowest frequency restored from, at most
  MaxGeophoneLimitDb* = 60.0 ## the largest limit on the lift, dB
  LowEndNotHere* = "The low end is not restored here."
    ## What a window or an output that does not follow the choice says while it is on.
  PickedAsRecorded* = "picked as recorded"
    ## What the first-break overlay says while the traces it stands on are restored.
  SensorsPlace = "Project > Project settings... > Sensors."
  NoConstantsTyped = "Type the geophone's natural frequency and damping first: " & SensorsPlace
  NoTraceFits = "No trace shown has a geophone with a natural frequency typed."
  NoInterval = "The headers of this file give no sample interval."
  TypeLowest = "Type the lowest frequency of the sweep: "

func frequencyText*(x: float64): string {.inline.} =
  ## A frequency or a limit as the choice's words write it: "2", "2.5".
  &"{x:g}"

func number(x: float64): string {.inline.} = frequencyText(x)

func bounded*(fix: GeophoneFix): GeophoneFix =
  ## `fix` with its numbers within what the restoration takes: a lowest frequency from
  ## `MinLowestHz` to `MaxLowestHz` (0, a negative or no number: not typed), a limit from
  ## 0 to `MaxGeophoneLimitDb`.
  result = fix
  result.lowestHz = if fix.lowestHz > 0: clamp(fix.lowestHz, MinLowestHz, MaxLowestHz) else: 0.0
  result.limitDb = if fix.limitDb.isNaN: GeophoneFix().limitDb
                   else: clamp(fix.limitDb, 0, MaxGeophoneLimitDb)

func referenceProblem(reference: ReferenceLowest): string =
  # Why the reference gives no lowest frequency; "" when it gives one.
  case reference.known
  of lkGenerated:
    if reference.hz >= MinLowestHz: ""
    else: TypeLowest & "the reference starts below " & number(MinLowestHz) & " Hz."
  of lkRecorded:
    TypeLowest & "the reference is a recorded trace, which does not state it."
  of lkNone: TypeLowest & "no reference is chosen."
  of lkReading: TypeLowest & "the reference archive is still being read."
  of lkGone: TypeLowest & "the reference is no longer in the archive."

func componentWords(code: uint8): string =
  # A component inside a sentence: its letter, or what a code without one stands for.
  if kindOf(code) == ckOther: sensorName(code) else: letterOf(code)

func constantsProblem(sensors: SensorTable): string =
  # What to type when no component has both constants: the ones missing where a component
  # has the other.
  var lacking: array[GeophoneConstant, seq[string]]
  for row in sensors:
    if row.incomplete:
      let missing = if row.naturalHz == 0: gcNaturalHz else: gcDamping
      lacking[missing].add componentWords(row.component)
  var parts: seq[string]
  for c, names in lacking:
    if names.len > 0: parts.add "the " & $c & " of " & names.join(" and ")
  if parts.len == 0: result = NoConstantsTyped
  else: result = "Type " & parts.join(" and ") & " too: " & SensorsPlace

func resolve*(fix: GeophoneFix; sensors: SensorTable; reference: ReferenceLowest;
    dtMs: float64): GeophoneRun =
  ## What `fix` runs with on traces `dtMs` apart (0 when the headers give no interval).
  ## `why` says what is missing, also while `fix` is off.
  let fix = fix.bounded
  result = GeophoneRun(on: fix.on, lowest: fix.lowestHz, limit: fix.limitDb)
  var complete = false
  for row in sensors:
    if row.naturalHz != 0 or row.damping != 0:
      result.constants.add Constants(component: row.component, naturalHz: row.naturalHz,
        damping: row.damping)
      if not row.incomplete: complete = true
  if fix.lowestHz == 0:
    result.problem = reference.referenceProblem
    if result.problem.len == 0:
      result.lowest = reference.hz
      result.fromReference = true
  if not complete:
    result.problem = sensors.constantsProblem
    result.lacksConstants = true
  elif not (dtMs > 0 and dtMs < Inf): result.problem = NoInterval
  elif result.problem.len == 0 and result.lowest >= 500 / dtMs:
    result.problem = "The lowest frequency (" & number(result.lowest) &
      " Hz) is not below Nyquist (" & number(500 / dtMs) & " Hz)."

func pending*(run: GeophoneRun): GeophoneRun =
  ## `run` for traces that are not known yet: it does not run and gives no reason.
  GeophoneRun(on: run.on, fromReference: run.fromReference, lowest: run.lowest,
    limit: run.limit, constants: run.constants, waits: true)

func waits*(run: GeophoneRun): bool {.inline.} = run.waits
  ## Whether it is not known yet if the choice runs: neither `runs` nor `why` says then.

func sameChoice*(a, b: GeophoneRun): bool =
  ## Whether `a` and `b` are of the same choice, constants and lowest frequency, whatever
  ## is known of the traces.
  a.on == b.on and a.fromReference == b.fromReference and a.lowest == b.lowest and
    a.limit == b.limit and a.constants == b.constants

func runs*(run: GeophoneRun): bool {.inline.} =
  ## Whether the traces that fit are restored.
  run.on and not run.waits and run.problem.len == 0

func why*(run: GeophoneRun): lent string {.inline.} =
  ## Why the choice cannot run, as a sentence; "" when it can, and while it `waits`.
  run.problem

func lowestHz*(run: GeophoneRun): float64 {.inline.} =
  ## The frequency restored from, typed or the reference's; 0 when neither gives one.
  run.lowest

func limitDb*(run: GeophoneRun): float64 {.inline.} = run.limit
  ## The most any frequency is raised by.

func fromReference*(run: GeophoneRun): bool {.inline.} = run.fromReference
  ## Whether `lowestHz` is the reference's, not typed.

func find(run: GeophoneRun; component: uint8): int =
  result = -1
  for i, c in run.constants:
    if c.component == component: return i

func complete(c: Constants): bool {.inline.} = c.naturalHz != 0 and c.damping != 0

func fitOf*(run: GeophoneRun; keys: TraceKeys): GeophoneFit =
  ## Whether the trace with `keys` is restored, or why it stays as recorded. The sensor its
  ## headers name comes first: constants typed for a component number do not reach a
  ## hydrophone or an accelerometer recorded under it.
  if keys.status == tsAuxiliary: gfAuxiliary
  elif keys.status == tsDead: gfDead
  elif keys.sensorClass == scHydrophone: gfHydrophone
  elif keys.sensorType in 6'u8 .. 9'u8: gfAccelerometer
  else:
    let at = run.find(componentOf(keys))
    if at < 0: gfNoConstants
    elif run.constants[at].complete: gfRestored
    else: gfIncomplete

func add*(tally: var GeophoneTally; run: GeophoneRun; keys: TraceKeys) =
  ## Counts the trace with `keys` under what `run` does with it (`fitOf`).
  let fit = run.fitOf(keys)
  inc tally.counts[fit]
  if fit == gfRestored:
    tally.restored.incl componentOf(keys)
  elif fit == gfIncomplete:
    let c = run.constants[run.find(componentOf(keys))]
    if c.naturalHz == 0: tally.missing.incl gcNaturalHz
    if c.damping == 0: tally.missing.incl gcDamping

func why*(run: GeophoneRun; tally: GeophoneTally): string =
  ## Why the choice changes nothing on the traces tallied: `why`, or that none of them fits,
  ## naming the constant a component lacks; "" when some do, or none was tallied.
  if run.problem.len > 0:
    result = run.problem
  elif tally.counts[gfRestored] == 0 and sum(tally.counts) > 0:
    if tally.missing == {}:
      result = NoTraceFits
    else:
      var names: seq[string]
      for c in tally.missing: names.add "the " & $c
      result = "No trace shown has a geophone with both constants typed: " &
        names.join(" or ") & " is missing."

func sensorsHelp*(run: GeophoneRun; tally: GeophoneTally): bool =
  ## Whether `why` is about constants to type in the project's Sensors.
  run.lacksConstants or (run.problem.len == 0 and tally.counts[gfRestored] == 0 and
    tally.counts[gfNoConstants] + tally.counts[gfIncomplete] > 0)

proc restorePipeline*(run: GeophoneRun; file: SeismicFile; traces: openArray[int]): Pipeline =
  ## The operation that restores those of `traces` (indices in `file`) that fit; empty when
  ## none does or the choice does not run. It is applied to whole traces of
  ## `file.rowsOf(...)` over any of `traces`: its rules go by the index in the file.
  result = initPipeline()
  if run.runs and traces.len > 0:
    var rules = newSeq[uint8](max(traces) + 1)
    var geophones: seq[Geophone]
    var ruleOf = newSeq[uint8](run.constants.len)
    for i, c in run.constants:
      if c.complete:
        geophones.add initGeophone(c.naturalHz, c.damping)
        ruleOf[i] = uint8(geophones.len)
    var any = false
    for t in traces:
      let keys = file.traceKeys(t)
      if run.fitOf(keys) == gfRestored:
        rules[t] = ruleOf[run.find(componentOf(keys))]
        any = true
    if any: result.add geophoneOp(geophones, rules, run.lowest, run.limit)

func decimals(x: float64): string =
  # A damping as it is typed: two decimals ("0.70"), more only when it has them.
  if abs(x * 100 - round(x * 100)) < 1e-9: formatFloat(x, ffDecimal, 2) else: number(x)

func restoredConstants(run: GeophoneRun; tally: GeophoneTally):
    seq[tuple[names: string; naturalHz, damping: float64]] =
  # The constants of the components restored, those with the same ones together.
  result = @[]
  for c in run.constants:
    if c.component in tally.restored:
      var at = -1
      for i, r in result:
        if r.naturalHz == c.naturalHz and r.damping == c.damping: at = i
      if at < 0: result.add (letterOf(c.component), c.naturalHz, c.damping)
      else: result[at].names.add ", " & letterOf(c.component)

func lowEndLabel*(run: GeophoneRun; tally: GeophoneTally): string =
  ## A run in the words of the filters' tooltip: "low end from 2 Hz (15 Hz, 0.70, at most
  ## 40 dB)", with every geophone when the components restored differ.
  result = "low end from " & number(run.lowest) & " Hz ("
  for r in run.restoredConstants(tally):
    result.add number(r.naturalHz) & " Hz, " & decimals(r.damping) & "; "
  if result.endsWith("; "): result[^2 .. ^1] = ", "
  result.add "at most " & number(run.limit) & " dB)"

func liftWords(db: float64): string =
  let v = int(round(db))
  (if v < 0: "" else: "+") & $v & " dB"

func liftLine(run: GeophoneRun; naturalHz, damping: float64): string =
  # "15 Hz, damping 0.70: +35 dB at 2 Hz, ...", the lift as the limit leaves it.
  let g = initGeophone(naturalHz, damping)
  var at = @[run.lowest]
  for hz in [5.0, naturalHz]:
    if hz > at[^1] and hz <= naturalHz: at.add hz
  var parts: seq[string]
  for hz in at:
    parts.add liftWords(g.correctionLiftDb(hz, run.lowest, run.limit)) & " at " &
      number(hz) & " Hz"
  result = number(naturalHz) & " Hz, damping " & decimals(damping) & ": " & parts.join(", ")
  template held(hz: float64): bool = g.correctionLiftDb(hz, run.lowest, Inf) > run.limit
  if held(run.lowest):
    var (lo, hi) = (run.lowest, run.lowest)
    while held(hi) and hi < 100 * naturalHz: hi *= 2
    if not held(hi):
      for i in 1 .. 50:
        let mid = (lo + hi) / 2
        if held(mid): lo = mid
        else: hi = mid
      result.add "; not fully restored below " & formatFloat(hi, ffDecimal, 1) & " Hz"
  result.add "."

func liftLines*(run: GeophoneRun; tally: GeophoneTally): seq[string] =
  ## What each geophone restored is raised by, one line for those with the same constants,
  ## named by component when there is more than one; empty when the choice cannot run.
  result = @[]
  if run.problem.len == 0:
    let all = run.restoredConstants(tally)
    for r in all:
      let line = run.liftLine(r.naturalHz, r.damping)
      result.add(if all.len > 1: r.names & ": " & line else: line)

func leftWords*(tally: GeophoneTally): string =
  ## The traces left as recorded, in one line with the count for each reason; "" for none.
  const Reasons: array[GeophoneFit, string] = ["", "hydrophone", "accelerometer",
    "auxiliary", "dead", "with no natural frequency typed",
    "with only one of natural frequency and damping typed"]
  var parts: seq[string]
  var total = 0
  for fit in GeophoneFit:
    if fit != gfRestored and tally.counts[fit] > 0:
      parts.add $tally.counts[fit] & " " & Reasons[fit]
      total += tally.counts[fit]
  if total > 0:
    result = $total & (if total == 1: " trace is" else: " traces are") &
      " left as recorded: " & parts.join(", ") & "."

func describe*(run: GeophoneRun): string =
  ## What a run does, in a few words: "low end restored from 2 Hz (at most 40 dB)".
  "low end restored from " & number(run.lowest) & " Hz (at most " & number(run.limit) & " dB)"

func firstMomentsNote*(run: GeophoneRun; correlated: bool): string =
  ## What is approximate on a record correlated before it is restored: its first moments,
  ## for one period of the lowest frequency, to 0.01 s. `correlated`: the program correlated it.
  var span = formatFloat(max(1 / run.lowest, 0.01), ffDecimal, 2)
  span.trimZeros
  span.add " s"
  if correlated:
    "This record is restored after it was correlated: its first " & span & " are approximate."
  else:
    "If this file was correlated before it came here, its first " & span & " are approximate."
