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

import std/[math, strformat]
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

  Constants = object
    component: uint8
    naturalHz, damping: float64 ## 0 for one not typed

  GeophoneRun* = object
    ## A `GeophoneFix` resolved for one plot: what it runs with, or why it cannot.
    on, fromReference: bool
    lowest, limit: float64
    constants: seq[Constants]
    problem: string

const
  MinLowestHz* = 0.1 ## the lowest frequency restored from, at least
  MaxLowestHz* = 1000.0
  MaxGeophoneLimitDb* = 60.0
  LowEndNotHere* = "The low end is not restored here."
    ## What a window or an output that does not follow the choice says while it is on.
  NoConstantsTyped = "Type the geophone's natural frequency and damping first: " &
    "Project > Project settings... > Sensors."
  NoTraceFits = "No trace shown has a geophone with a natural frequency typed."
  NoInterval = "The headers of this file give no sample interval."
  TypeLowest = "Type the lowest frequency of the sweep: "

func number(x: float64): string {.inline.} = &"{x:g}"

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
  if not complete: result.problem = NoConstantsTyped
  elif not (dtMs > 0 and dtMs < Inf): result.problem = NoInterval
  elif result.problem.len == 0 and result.lowest >= 500 / dtMs:
    result.problem = "The lowest frequency (" & number(result.lowest) &
      " Hz) is not below Nyquist (" & number(500 / dtMs) & " Hz)."

func runs*(run: GeophoneRun): bool {.inline.} =
  ## Whether the traces that fit are restored.
  run.on and run.problem.len == 0

func why*(run: GeophoneRun): lent string {.inline.} =
  ## Why the choice cannot run, as a sentence; "" when it can.
  run.problem

func why*(run: GeophoneRun; counts: GeophoneCounts): string =
  ## Why the choice changes nothing on the traces counted: `why`, or that none of them fits;
  ## "" when some do, or none was counted.
  if run.problem.len > 0: run.problem
  elif counts[gfRestored] == 0 and sum(counts) > 0: NoTraceFits
  else: ""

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

func describe*(run: GeophoneRun): string =
  ## What a run does, in a few words: "low end restored from 2 Hz (at most 40 dB)".
  "low end restored from " & number(run.lowest) & " Hz (at most " & number(run.limit) & " dB)"

func firstMomentsNote*(run: GeophoneRun; correlated: bool): string =
  ## What is approximate on a record correlated before it is restored: its first moments,
  ## for a time that goes with the lowest frequency. `correlated`: the program correlated it.
  let span = number(1 / run.lowest) & " s"
  if correlated:
    "This record is restored after it was correlated: its first " & span & " are approximate."
  else:
    "If this file was correlated before it came here, its first " & span & " are approximate."
