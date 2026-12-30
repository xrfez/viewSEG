## The plot model of an analysis window: the views, the settings, the vibrator
## roles and polarity choices, and the result a computation fills.
## `core/analysis` re-exports every name here; the computations stay there.

import std/[math, strutils]
from ../numbertext import toFloatGuarded
import processSEG/vibroseis/vibqc
import ../colourmaps
import ../edits
import ../matchpeak
import ../phaseshow
import ../processing
import ../sigjudge
import ../sigtypes
import ../traceids
import ../vibjudge

const RecordedKey* = "recorded trace"
  ## `TopFrequency.reference` of a unit measured against its own recorded reference

type
  AnalysisView* = enum
    ## What an analysis window shows.
    avSpectrogram = "spectrogram"
    avEnvelope = "envelope"
    avCorrelation = "cross-correlation"
    avVibrator = "vibrator signature"
    avFk = "f-k"
    avOrientation = "node orientation"

  RoleSource* = enum
    ## Where a vibrator signature's roles came from.
    rsPosition = "window order" ## the order Ref, GF, M, B, nothing said otherwise
    rsCodes = "trace identification codes"
      ## the traces carry the SEG-Y vibrator codes (21 reference, 20 ground force,
      ## 18 reaction mass, 19 baseplate), which say who is who
    rsHand = "chosen by hand" ## a choice made in the window (or given by a command)
    rsRemembered = "remembered for this file layout"
      ## a choice made by hand on an earlier file of the same layout (the trace count of
      ## the record and its code sequence), kept in the project or the user's settings

  HundredHow* = enum
    ## How the 100 % force came to be what it is.
    hhTyped = "typed"            ## typed in its box
    hhSweep = "set from a sweep" ## "Set from this sweep" on a sweep
    hhUnknown = "unknown"        ## an older value without a known source

  HundredOrigin* = object
    ## Source of one signal's 100 % force.
    how*: HundredHow = hhTyped ## How the value was given.
    file*: string              ## The file name shown in the source note.
    atPct*: float64 = NaN      ## The target in percent at which the force was set.
    vibrator*: int             ## The source sweep's vibrator for display. Zero when unknown.

  JudgeOn* = enum
    ## The ground force switch: which ground force the window judges and draws as its
    ## ground force when the unit has both.
    joRecorded = "GF" ## "In the record": the trace coded as ground force, as it is
    joWeighted = "GF (M, B)"
      ## "Made from mass and baseplate": the weighted sum formed here, `Mr·a_M + Mb·a_B`, with
      ## the typed masses (a converter's file: its weights), or a signature file's own weights

  VibRoles* = object
    ## A vibrator signature's roles: each one's place among the window's
    ## traces (0: the first), -1 for none; by default the order Ref, GF,
    ## M, B, or, when the traces carry the vibrator codes, as they say
    ## (`withCodeRoles`). M and B each have a polarity. Automatic applies to both
    ## (`accelerometerPolarities`).
    reference*: int = 0 ## the pilot (required)
    groundForce*: int = 1 ## the ground force, recorded
    mass*: int = 2 ## the reaction mass's acceleration
    baseplate*: int = 3 ## the baseplate's acceleration
    groundForcePolarity*: Polarity = poAsRecorded
    massPolarity*: Polarity = poAsRecorded
      ## M's. `poAutomatic` here is M's and B's: it is decided from the force the two make
    baseplatePolarity*: Polarity = poAsRecorded
      ## B's own, as recorded or reversed; it waits while `massPolarity` is `poAutomatic`
    judge*: JudgeOn = joRecorded
      ## the verdict's signal when both ground forces exist (kept with the roles)
    source*: RoleSource = rsPosition ## where the places above came from
    handFile*: string
      ## when `source` is `rsHand`: the file the choice was made on, whose roles it
      ## stays for; on another file the codes decide when the traces have them

  TopFrequency* = object
    ## The top frequency typed for one reference (the sweep's top), kept with it.
    reference*: string ## the project reference's id; `RecordedKey` for the record's own trace
    hz*: float64

  AnalysisParams* = object
    ## An analysis window's settings (each view uses its own).
    windowMs*: float64 = 128.0
      ## spectrogram: a frame's length (a Hann window): the time against
      ## frequency resolution (a frame of W ms resolves about 2/W kHz)
    overlap*: float64 = 75.0 ## spectrogram: how much a frame overlaps the next, %
    floorDb*: float64 = -60.0
      ## spectrogram, f-k: the lowest dB drawn (the colour map's low end)
    colourMap*: ColourMap = cmViridis ## spectrogram's and f-k's colours
    phaseWithinDb*: float64 = 20.0
      ## cross-correlation: frequency comparisons use the reference band within this many
      ## dB of its peak
    phaseShow*: PhaseShow = psFollowed
      ## envelope (against the reference), correlation, vibrator signature: a phase
      ## difference followed point to point, shown as its size (0 to 180), or signed
      ## around its circular mean
    maxLagMs*: float64 = 250.0 ## cross-correlation: the lags shown, either side of 0
    fileReference*: bool = false
      ## envelope (against the reference), correlation: measured against the record's own
      ## reference trace (the SEG-Y vibrator reference, code 21) instead of the project's
      ## chosen reference; never chosen for the user
    fkFromMs*: float64 = NaN ## f-k: the box's first time, ms; NaN: the traces' start
    fkToMs*: float64 = NaN ## f-k: its last time, ms; NaN: the traces' end
    fkRaw*: bool = false
      ## f-k: the plot's filters left out. A trace's own filter still runs.
    roles*: VibRoles ## vibrator signature: which trace is which
    projectReference*: bool = true
      ## vibrator signature: measured against the project's chosen reference when it has
      ## one (the default: what the unit was meant to sweep); false: against the Ref role's
      ## recorded trace (what it says it swept)
    reactionMassKg*: float64 = NaN
      ## vibrator signature: the reaction mass, kg, for the ground force
      ## generated from M and B; NaN: none entered (no generated force)
    baseplateMassKg*: float64 = NaN ## vibrator signature: the baseplate's mass, kg
    harmonics*: int = 5 ## vibrator signature: the highest harmonic drawn with Details (2 to 16)
    forceHundredUnit*: string = ""
      ## the unit `forceHundredPct` was typed in (`HundredUnits`: "counts", "pound-counts",
      ## "N"); "" when not said (a SEG-Y window: the axis's)
    forceHundredSet*: AccelSet = asB
      ## a `.vib`'s window: the accelerometer set a 100 % force in pound-counts was typed on
      ## (each set has its own sensitivity: on the other set it is another force); set when
      ## the value is typed
    forceHundredSetKnown*: bool = true
      ## `forceHundredSet` was stored with the typed force. False: an older project
      ## did not record it, so pound-counts are not judged against a guessed set.
    accelSet*: AccelSet = asB
      ## a `.vib`'s vibrator signature: the accelerometer set judged (B, the set the .dat
      ## records, by default); of this window only, never remembered
    tops*: seq[TopFrequency]
      ## Vibrator signature sweep tops typed per reference (Hz). With none typed, use the
      ## generated reference's top frequency or an estimate from the reference's track.
    qcWindowMs*: float64 = 500.0
      ## vibrator signature: the window of the sweep the QC statistics are of, ms
    qc*: QcLimits ## vibrator signature: the pass or fail limits (NaN: that limit off)
    targetPct*: float64 = 100.0
      ## vibrator signature: the drive level the sweep was set to, % of the full scale
      ## (`forceHundredPct`): the average force is judged against it. NaN: a signature
      ## file's window where none was typed (judged as 100; a `.dat` then gives no 100 %
      ## force of its own)
    targetTyped*: bool = false
      ## the user typed `targetPct`: tells a SEG-Y window's typed 100 from the built-in 100
    forceHundredWeighted*: float64 = NaN
      ## the same for GF (M, B), which is in another unit (kg × counts): each judged signal has
      ## its own full scale, and the box shows the one of the signal judged
    forceHundredPct*: float64 = NaN
      ## vibrator signature: the force that is 100 % (the file's unit), for the force
      ## limits; NaN: not given, the force limits are not judged
    forceHundredWeightedOrigin*: HundredOrigin ## the made ground force's own source
    forceHundredHow*: HundredHow = hhTyped ## how the recorded 100 % force was given
    forceHundredFile*: string ## the file the window showed when it was given; "": unknown
    forceHundredAtPct*: float64 = NaN ## the target force (%) it was given at; NaN: unknown
    forceHundredVibrator*: int
      ## the vibrator of the sweep it was set on; 0: unknown (information only)
    forceHundredFromProfile*: bool
      ## it came from the project's vibrator QC profile, not from this window's own edit
    rolesOpen*: bool = false ## vibrator signature: the roles' table is unfolded
    details*: bool = false
      ## vibrator signature: the other signals, the harmonics and the per-signal table
      ## too (off: the judged signal alone)
    setupOpen*: bool = false
      ## vibrator signature: the set-up controls are unfolded (when `setupSet`)
    setupSet*: bool = false
      ## vibrator signature: the user has folded or unfolded the set-up; until then it is
      ## open while the 100 % force is not set

  CurveStyle* = enum
    ## How a curve is drawn.
    csLine = "line"           ## a line: the data
    csLimit = "limit"         ## a limit: a thin line in the colour of a failure
    csFail = "failing windows" ## the stretches of a curve in windows past a limit, in the error colour
    csReference = "reference" ## the reference's own, drawn dim beside the data

  AnalysisCurve* = object
    ## A curve of a plot: a value per x (NaN where there is none).
    name*: string
    ys*: seq[float64]
    xs*: seq[float64] ## its own xs, ascending (a limit's two ends); empty: the plot's
    brackets*: seq[float64]
      ## a second value the readout adds in brackets, per x (a phase's signed
      ## value); empty or NaN: none
    style*: CurveStyle

  AnalysisPlot* = object
    ## Curves over one x axis.
    title*: string
    xLabel*, xUnit*: string
    yLabel*, yUnit*: string
    xs*: seq[float64]
    curves*: seq[AnalysisCurve]
    yLo*, yHi*: float64 = NaN
      ## the value axis, fixed, when both are numbers (a phase magnitude's
      ## 0 to 180); NaN: the data's
    aside*: string ## appended to the cursor readout (an Envelope's phase against the reference, in words)
    dimmed*: seq[Slice[float64]]
      ## stretches of x drawn dimmed (a vibrator sweep's tapers, left out of its judgement)

  AnalysisImage* = object
    ## Values over a grid: column `i` at x `x0 + i·dx`, row `j` at y `y0 +
    ## j·dy`; `values[i·rows + j]`.
    cols*, rows*: int
    x0*, dx*, y0*, dy*: float64
    xLabel*, xUnit*, yLabel*, yUnit*, unit*: string
    values*: seq[float32]
    lo*, hi*: float32 ## the values the colour map's ends are drawn at
    velocityUnit*: string
      ## an f-k's: the unit of the apparent velocity a point reads, `y / x`
      ## times `velocityScale` ("m/s"); "": it reads none
    velocityScale*: float64 = 1.0

  BandReport* = object
    ## A vibrator signature's sweep top, its source and any warning about it.
    hz*: float64                  ## the sweep top used (Hz), NaN if unavailable
    suggestedHz*: float64         ## top estimated from Ref (Hz), NaN if unavailable
    chordHz*: float64             ## `largestChordHz`: a lower bound of the top; NaN: none
    typed*: bool                  ## the top was typed (else prefilled)
    exact*: bool                  ## prefilled exactly from a generated reference
    warning*: string              ## why the top does not fit Ref or is uncertain, "" for none
    uncertain*: bool              ## the top frequency was read from the reference and is not sure
    uncertaintyHz*: float64 = NaN ## its stated uncertainty (three standard errors), Hz

  AlignReport* = object
    ## How a stored reference was placed against the unit's records.
    kind*: string     ## "none" (the reference is the recorded one), "aligned" (found by
                      ## correlation), "unaligned" (no clear peak), "start" (no recorded
                      ## reference: its own start time honoured)
    shiftMs*: float64 ## the shift applied; NaN for none
    match*: float64   ## the correlation peak; NaN for none
    words*: string

  ForceOwner* = enum
    ## Whose recorded and weighted 100 % forces, provenance and drive a vibrator window holds.
    ## It follows the window's file in two places: where its numbers are asked
    ## of a file (`askPlot`) and where it is left empty and named for a sweep (`blockPlot`).
    ## The project's entry brings it back; closing the file leaves it.
    foUser = "user" ## User options, including an unset force.
    foSignature = "signature" ## A sweep's values, kept apart from user settings.

  PlotPick* = object
    ## What an analysis window's answer is of, with everything the window says of that in
    ## words. A window sends it with each request and the answer brings it back
    ## (`AnalysisResult.pick`), so the title, the lines and an agent's report name the
    ## picture on show and never the traces still being worked out: those are the window's
    ## own fields, and all they add to the words is that an answer is awaited.
    file*: string ## the file's name
    path*: string ## the source file for a saved pick
    record*: string ## the record's FFID, or its place in the file
    missingSelection*: string
      ## which of the traces selected last that record lacks ("station 1 112 is not in
      ## this record"); "" for none, or when the record had a selection of its own
    filters*: string ## the plot's filters asked with, in words; "" for none
    traces*: seq[int] ## survey-wide ids, in the order drawn
    first*: int ## the first one's index in its file
    sweep*: SweepIdentity ## a signature file's sweep
    forces*: ForceOwner ## whose 100 % force and drive `params` holds
    params*: AnalysisParams ## the settings asked with
    processing*: Processing ## the plot's filters asked with
    own*: seq[FilterEntry] ## the traces' own filters then
    shifts*: seq[ShiftEntry] ## their time shifts
    reversed*: seq[int] ## file indices effectively reversed, ascending
    allReversed*: bool ## reverse-all was on

  AnalysisResult* = object
    ## An answer for an analysis window.
    pick*: PlotPick
      ## what it is of: the request's, handed back by the reader; a window that says a
      ## problem itself gives its own
    gen*: uint64
    id*: int
    view*: AnalysisView
    awaiting*: bool
      ## the window shows no trace yet and `problem` says what to click: an empty
      ## state, not a failure
    plots*: seq[AnalysisPlot]
    image*: AnalysisImage ## a spectrogram's; empty otherwise
    table*: seq[seq[string]]
      ## a vibrator signature's summary per signal, the first row the
      ## columns' names; empty for none. The force columns stay in the
      ## stored unit; `forceUnits` names it so the window can show them.
    forceUnits*: seq[string]
      ## the stored unit of each table row after the header, for the force
      ## columns ("N", "as recorded", "kg × m/s²", ...); empty when the
      ## table has none
    used*: int ## traces it is of
    leftOut*: int ## killed, dead, not decoded, or (Spectrogram) with a non-finite sample
    notNumber*: int ## of `leftOut`, those with a sample that is not a number
    zeroed*: int ## an f-k: traces with a sample that is not a number, taken as zeros
    atOtherInterval*: int ## of those asked about: sampled at another interval, or none
    notDrawn*: int
      ## live traces asked about that were not read at all, because the view draws
      ## no more than `MaxAnalysisCurves` (a correlation's)
    matches*: seq[Match]
      ## a correlation's verdict per drawn trace (the order of its curves): match, shift
      ## between samples, rotation (`core/matchpeak`)
    cancelled*: bool ## given up part way (the caller's `StopCheck` said so): no numbers
    passedBy*: int
      ## the auxiliary traces (the reference included) the plot's filters passed
      ## by because Filters > Filter the Aux traces too is off
    dtMs*: float64
    note*: string
      ## the plot's fixed few numbers, in words with units, whatever the count of traces
      ## or filters (a correlation's lag span and sample interval, and one trace's match,
      ## shift and turn: of several, `table` has each trace's); an envelope's also says
      ## that its reference was not used
    reference*: string ## the reference named by this answer, empty when none
    fileReference*: bool ## the name belongs to this record's own reference
    referenceMethod*: string ## reference length and start assumptions for Explain
    phaseMethod*: string ## how the phase was compared in this result, for Explain
    notUsed*: string
      ## an envelope's: why the reference the window has was not used, as a value of its own
      ## (the note says it too when Phase is against the reference); "" when no reason was held
      ## (the reference was used, or the window has none), though a refused reference whose
      ## name was cleared still keeps its reason
    warning*: string
      ## what did not go as asked, one line each (shown first, in the warning colour): a
      ## trace that cannot be matched to the whole of its reference (shorter than it, or
      ## its signal stops early: `core/signalend`), the plot's filters that did not run,
      ## traces that ran their own filter instead of the plot's; "" for none
    controllerAvgForcePct*: float64 = NaN
      ## a signature file's: the controller's own average force for this sweep, % of the
      ## hold-down weight; NaN: the file has none
    judged*: string ## a vibrator signature's judged signal: "GF" or "GF (M, B)"
    oneReversed*: string
      ## "M reversed" or "B reversed" when just one of the two accelerometers was reversed for
      ## the analysis (the user's choice in Roles); "" when neither or both were
    bothSignals*: bool ## it has both ground forces: the user may choose which is judged
    canMake*: bool
      ## the window has the traces to make the ground force from mass and baseplate (a ground
      ## force, M and B): the switch `roles.judge` is offered, whether or not it can be made
    sameAsRecorded*: bool
      ## a signature file's ground force made from M and B, in the unit of its recorded one:
      ## it is judged against the recorded ground force's 100 % force
    madeNote*: string
      ## a signature file's: what making the ground force from M and B gives there ("both
      ## choices give the same ground force"); "" for another file
    judgeWarning*: string ## the recorded GF does not match M and B with the typed masses; "" none
    judgedAxis*: string ## the judged force's axis label (its unit), for the 100 % box
    qc*: QcReport ## a vibrator signature's verdict, its limits table and window statistics
    band*: BandReport ## a vibrator signature's sweep top, its source and warnings
    alignment*: AlignReport ## a vibrator signature's stored reference alignment
    against*: string
      ## a vibrator signature's reference in one sentence: "Measured against the project
      ## reference X" or "Measured against the recorded reference, trace N"; "" for none
    polarity*: PolarityReport ## a signature file's: the ground force against the reference
    controller*: seq[ControllerRow] ## a signature file's: the controller's QC beside this one's
    controllerNote*: string ## where those numbers are from
    hundredWords*: string
      ## a signature file's: where the 100 % force came from when none was typed ("from the
      ## file's hold-down weight"); "" when it was typed or there is none
    hundredHint*: string
      ## a signature file's: what to type for the file to give the 100 % force ("" for none)
    hundredProblem*: string
      ## a signature file's: a typed 100 % force not applied (typed in another unit)
    gfToN*: float64 = NaN
      ## Factor for converting a signature file's ground force to newtons at request time.
      ## NaN when no scale applies.
    scaleWords*: string ## a signature file's force scale ("8 counts per lbf"); "" for none
    problem*: string ## why there is none; "" when there is one

type StopCheck* = proc (): bool {.closure, gcsafe.}
  ## Asked between the steps of a long computation: true to give it up now.

func fitFollowedPhase*(p: var AnalysisPlot; halfHeight: float64) =
  ## Fits the phase axis to zero and every drawn value, with at least `halfHeight`
  ## degrees on either side of zero. Gaps do not contribute to the range.
  var lo, hi = 0.0
  for c in p.curves:
    for v in c.ys:
      lo = min(lo, v)
      hi = max(hi, v)
  let pad = (hi - lo) / 20
  (p.yLo, p.yHi) = (min(-halfHeight, lo - pad), max(halfHeight, hi + pad))

func topText*(reference: string; hz: float64): string =
  ## A typed top frequency as one text for the project's document: "220.0 reference-id".
  $hz & " " & reference

func topsOf*(texts: openArray[string]): seq[TopFrequency] =
  ## The top frequencies `topText` wrote (an entry that does not read is left out).
  for t in texts:
    let at = t.find(' ')
    if at > 0 and at + 1 < t.len:
      try:
        let hz = toFloatGuarded(t[0 ..< at])
        # (an entry for "the recorded trace" alone is from before tops were kept per file
        # layout: dropped, not migrated)
        if hz > 0 and hz < Inf and t[at + 1 .. ^1] != RecordedKey:
          result.add TopFrequency(reference: t[at + 1 .. ^1], hz: hz)
      except ValueError: discard

func topTexts*(tops: openArray[TopFrequency]): seq[string] =
  ## `tops` as the project's document keeps them.
  for t in tops: result.add topText(t.reference, t.hz)

func forceAxisLabel*(plots: openArray[AnalysisPlot]): string =
  ## The y label of the plot the force limits are drawn on; "" when there is
  ## none yet. With a recorded ground force that plot is "Force"; without one
  ## it is "Force from M and B".
  var fromMasses = ""
  for p in plots:
    if p.title == "Force": return p.yLabel
    if p.title == "Force from M and B": fromMasses = p.yLabel
  fromMasses

func `==`*(a, b: HundredOrigin): bool =
  ## Compares sources, including an unset target.
  a.how == b.how and a.file == b.file and
    (a.atPct == b.atPct or (a.atPct.isNaN and b.atPct.isNaN)) and a.vibrator == b.vibrator

func hundredOrigin*(p: AnalysisParams; weighted: bool): HundredOrigin =
  ## The source of the requested ground force's full scale.
  if weighted: p.forceHundredWeightedOrigin
  else: HundredOrigin(how: p.forceHundredHow, file: p.forceHundredFile,
    atPct: p.forceHundredAtPct, vibrator: p.forceHundredVibrator)

func setRecordedOrigin*(p: var AnalysisParams; source: HundredOrigin) =
  ## Sets the recorded force's provenance as a unit.
  (p.forceHundredHow, p.forceHundredFile, p.forceHundredAtPct, p.forceHundredVibrator) =
    (source.how, source.file, source.atPct, source.vibrator)

func whole(x: float64): string =
  ## Show up to two decimal places so a change of a hundredth is visible.
  if x == round(x): result = $int64(x)
  else:
    result = formatFloat(x, ffDecimal, 2)
    result.trimZeros()

func hundredSource*(p: AnalysisParams; weighted = false): string =
  ## Where the 100 % force box's value came from, for the note beside it: "typed", "set on
  ## a.dat (vibrator 12) at target 60 %", "from the project's QC profile, set on a.dat
  ## (vibrator 12) at target 60 %"; the file and the vibrator are those of the sweep it was
  ## set on, whatever the window shows now. "" when no value is given for the requested
  ## signal or its source is unknown.
  result = ""
  let value = if weighted: p.forceHundredWeighted else: p.forceHundredPct
  if not value.isNaN:
    let source = p.hundredOrigin(weighted)
    case source.how
    of hhUnknown: discard
    of hhTyped: result = "typed"
    of hhSweep:
      result = "set " & (if source.file.len > 0: "on " & source.file else: "from a sweep")
      if source.vibrator > 0: result.add " (vibrator " & $source.vibrator & ")"
      if not source.atPct.isNaN: result.add " at target " & whole(source.atPct) & " %"
    if result.len > 0 and not weighted and p.forceHundredFromProfile:
      result = "from the project's QC profile, " & result

func hundredRetarget*(p: AnalysisParams; target: float64; weighted = false): string =
  ## What to say under the 100 % force box when its value was set from a sweep at another
  ## target than the `target` typed now (NaN: none): the value stays as it was set, and the
  ## button sets it for the new target. "" when there is nothing to say. Words only: no value
  ## is worked out from a source.
  let value = if weighted: p.forceHundredWeighted else: p.forceHundredPct
  let source = p.hundredOrigin(weighted)
  if not value.isNaN and source.how == hhSweep and not source.atPct.isNaN and
      not target.isNaN and target != source.atPct:
    "The 100 % force was set at target " & whole(source.atPct) & " % and stays as it is. " &
      "For the " & whole(target) & " % typed now, press Set from this sweep again."
  else: ""

func hundredGuard*(controllerPct, targetPct: float64): string =
  ## Warn when the controller's average differs from the target used to set the force
  ## by more than 10 percentage points. Return "" within that margin or if either is unknown.
  if controllerPct.isNaN or targetPct.isNaN or abs(controllerPct - targetPct) <= 10: return ""
  func whole(x: float64): string = $int64(round(x))
  "The controller reports about " & whole(controllerPct) & " % average force (% of hold-down) " &
    "for this sweep. The 100 % force is set at target " & whole(targetPct) & " %. That makes a " &
    whole(targetPct) & " % sweep read about " & whole(targetPct * targetPct / controllerPct) &
    " %."

func topOf*(tops: openArray[TopFrequency]; reference: string): float64 =
  ## The top frequency typed for `reference` (`RecordedKey`: the record's own trace); NaN
  ## when none is.
  result = NaN
  for t in tops:
    if t.reference == reference: result = t.hz

func withTop*(tops: seq[TopFrequency]; reference: string; hz: float64): seq[TopFrequency] =
  ## `tops` with the top frequency of `reference` set to `hz`, or dropped when `hz` is NaN
  ## (the reference then takes its sweep's end frequency or its estimated top).
  for t in tops:
    if t.reference != reference: result.add t
  if not hz.isNaN: result.add TopFrequency(reference: reference, hz: hz)

func samePlaces*(a, b: VibRoles): bool =
  ## Whether `a` and `b` give every role the same trace.
  a.reference == b.reference and a.groundForce == b.groundForce and a.mass == b.mass and
    a.baseplate == b.baseplate

func accelerometerPolarities*(roles: VibRoles): tuple[mass, baseplate: Polarity] =
  ## M's and B's polarity as the analysis takes them. `poAutomatic` in `massPolarity` holds
  ## for both, whatever B's own is. `poAutomatic` in `baseplatePolarity` alone is as recorded:
  ## B has no Automatic of its own.
  if roles.massPolarity == poAutomatic: (poAutomatic, poAutomatic)
  elif roles.baseplatePolarity == poAutomatic: (roles.massPolarity, poAsRecorded)
  else: (roles.massPolarity, roles.baseplatePolarity)

proc swapAccelerometers*(roles: var VibRoles) =
  ## Exchanges the M row and the B row whole: each trace keeps its polarity. Under Automatic,
  ## which is the pair's, only the traces change rows.
  let (m, b) = roles.accelerometerPolarities
  swap(roles.mass, roles.baseplate)
  if m != poAutomatic: (roles.massPolarity, roles.baseplatePolarity) = (b, m)

func isConverterLayout*(codes: openArray[int16]): bool =
  ## Whether `codes` are exactly the external converter's SEG-Y from a vibrator signature
  ## file, four traces, as it writes them (a longer record is not taken for it): reference (21), then the two force channels coded 19 and 18, then the
  ## ground force (20). In such a file the trace coded 19 is the converter's second channel,
  ## the reaction mass's, and the one coded 18 the baseplate's: the other way round from the
  ## SEG-Y standard's codes and from a `.dat`'s own traces.
  codes.len == 4 and codes[0] == VibReferenceCode and codes[1] == VibBaseplateCode and
    codes[2] == VibReactionMassCode and codes[3] == VibGroundForceCode

func withCodeRoles*(roles: VibRoles; codes: openArray[int16]; file: string): VibRoles =
  ## `roles` for a window whose traces have the trace identification `codes`
  ## (in the window's order) and are of `file`. A choice made by hand on this
  ## same file stays. Else, when the traces carry the vibrator reference code (21)
  ## and at least one of the ground force (20), reaction mass (18) and
  ## baseplate (19) codes, each role is the first trace with its code (-1: none
  ## has it), and `source` says so. Otherwise `roles` stand as they were.
  result = roles
  if roles.source == rsHand and roles.handFile == file: return
  var places = VibRoles(reference: -1, groundForce: -1, mass: -1, baseplate: -1)
  for i, c in codes:
    if c == VibReferenceCode and places.reference < 0: places.reference = i
    elif c == VibGroundForceCode and places.groundForce < 0: places.groundForce = i
    elif c == VibReactionMassCode and places.mass < 0: places.mass = i
    elif c == VibBaseplateCode and places.baseplate < 0: places.baseplate = i
  if places.reference >= 0 and (places.groundForce >= 0 or places.mass >= 0 or
      places.baseplate >= 0):
    result.reference = places.reference
    result.groundForce = places.groundForce
    result.mass = places.mass
    result.baseplate = places.baseplate
    if codes.isConverterLayout:
      # the converter's trace coded 19 is the reaction mass's channel and the one coded 18 the
      # baseplate's (the other way round from the codes' standard meaning): the reaction mass
      # takes the one coded 19, so the typed weights multiply the channels they belong to
      swap(result.mass, result.baseplate)
    result.source = rsCodes
    result.handFile = ""

const MaxLayoutKeyCodes = 64

func layoutKey*(codes: openArray[int16]; count = -1): string =
  ## A file layout: how many traces the record has (`count`; default `codes.len`) and
  ## their identification codes in order ("4/21.19.18.20"; the first 64 codes of a longer
  ## record).
  result = $(if count >= 0: count else: codes.len) & "/"
  for i, c in codes:
    if i >= MaxLayoutKeyCodes: break
    if i > 0: result.add '.'
    result.add $c

func recordedTopKey*(codes: openArray[int16]; count = -1): string =
  ## What a top frequency typed against the recorded reference is kept under: `RecordedKey`
  ## and the file layout (`layoutKey`), so a file of another layout never takes it.
  RecordedKey & " " & layoutKey(codes, count)

type ChosenPolarity* = object
  ## What a hand choice keeps with its roles: the polarity of GF, of M and of B, as
  ## `VibRoles` holds them, and the ground force the verdict judges
  gf*, mass*, baseplate*: Polarity
  judge*: JudgeOn

const Recorded* = ChosenPolarity()
  ## what a choice kept before polarities were has (and one left as it was)

func chosenPolarity*(roles: VibRoles): ChosenPolarity {.inline.} =
  ## What a hand choice keeps of `roles` beside the places.
  ChosenPolarity(gf: roles.groundForcePolarity, mass: roles.massPolarity,
    baseplate: roles.baseplatePolarity, judge: roles.judge)

func polarityLetter(p: Polarity): char =
  case p
  of poAsRecorded: 'a'
  of poReversed: 'r'
  of poAutomatic: 'u'

func polarityOfLetter(c: char; p: var Polarity): bool =
  result = true
  case c
  of 'a': p = poAsRecorded
  of 'r': p = poReversed
  of 'u': p = poAutomatic
  else: result = false

func pairedBaseplate(mass: Polarity): Polarity =
  ## With one letter for both, B shares M's polarity. Under Automatic, B has no
  ## separate choice to restore and defaults to as recorded.
  if mass == poAutomatic: poAsRecorded else: mass

func choiceText*(layout: string; places: array[4, int];
    polarity: ChosenPolarity = Recorded): string =
  ## A hand choice of roles kept for `layout`, as text: the layout, then the record's
  ## trace (from 0, -1 none) of Ref, GF, M and B: "4/21.19.18.20 0.3.1.2"; then, when a
  ## polarity differs from as recorded or the made force is judged, the letters for GF
  ## and M (a, r or u). A third letter gives B's choice when it differs from
  ## `pairedBaseplate` ("... 0.3.1.2 a.a.r" reverses B alone). A final ".m" selects
  ## the made ground force.
  result = layout & " "
  for i, p in places:
    if i > 0: result.add '.'
    result.add $p
  if polarity != Recorded:
    result.add " " & polarityLetter(polarity.gf) & "." & polarityLetter(polarity.mass)
    if polarity.baseplate != pairedBaseplate(polarity.mass):
      result.add "." & polarityLetter(polarity.baseplate)
    if polarity.judge == joWeighted: result.add ".m"

func parsePolarities(text: string; polarity: var ChosenPolarity): bool =
  ## Reads the last part of a choice: two or three letters, then "m" or nothing.
  var letters = text.split('.')
  if letters[^1] == "m":
    polarity.judge = joWeighted
    letters.setLen letters.len - 1
  var read: array[3, Polarity]
  result = letters.len in 2..3
  if result:
    for i, letter in letters:
      if letter.len == 1:
        if not polarityOfLetter(letter[0], read[i]): result = false
      else: result = false
    polarity.gf = read[0]
    polarity.mass = read[1]
    polarity.baseplate = if letters.len == 3: read[2] else: pairedBaseplate(read[1])

func parseChoice*(text: string; layout: var string; places: var array[4, int];
    polarity: var ChosenPolarity): bool =
  ## Reads what `choiceText` wrote; a choice with no polarity is as recorded.
  let parts = text.split(' ')
  if parts.len notin 2 .. 3 or parts[0].len == 0: return false
  let ps = parts[1].split('.')
  if ps.len != 4: return false
  var got: array[4, int]
  for i, x in ps:
    try: got[i] = parseInt(x)
    except ValueError: return false
    if got[i] notin -1 .. 100_000_000: return false
  var pol = Recorded
  result = true
  if parts.len == 3: result = parsePolarities(parts[2], pol)
  if result: (layout, places, polarity) = (parts[0], got, pol)

func parseChoice*(text: string; layout: var string; places: var array[4, int]): bool =
  ## Reads what `choiceText` wrote, the polarity apart.
  var pol: ChosenPolarity
  parseChoice(text, layout, places, pol)

func choiceFor*(choices: openArray[string]; layout: string; places: var array[4, int];
    polarity: var ChosenPolarity): bool =
  ## Whether `choices` hold one for `layout`, and its places and polarity.
  for c in choices:
    var l = ""
    var p: array[4, int]
    var q: ChosenPolarity
    if parseChoice(c, l, p, q) and l == layout:
      places = p
      polarity = q
      return true

func choiceFor*(choices: openArray[string]; layout: string; places: var array[4, int]): bool =
  ## Whether `choices` hold one for `layout`, and its places.
  var pol: ChosenPolarity
  choiceFor(choices, layout, places, pol)

func withChoice*(choices: seq[string]; layout: string; places: array[4, int];
    polarity: ChosenPolarity = Recorded): seq[string] =
  ## `choices` with the one for `layout` set (the newest last; the oldest of 256 goes).
  for c in choices:
    var l = ""
    var p: array[4, int]
    if parseChoice(c, l, p) and l != layout: result.add c
  result.add choiceText(layout, places, polarity)
  if result.len > 256: result.delete 0

func withoutChoice*(choices: seq[string]; layout: string): seq[string] =
  ## `choices` without the one for `layout`.
  for c in choices:
    var l = ""
    var p: array[4, int]
    if parseChoice(c, l, p) and l != layout: result.add c

template stopped*(stop: StopCheck): bool =
  not stop.isNil and stop()

const RawAgainstReference* = "the plot's and the traces' own filters are not applied here: " &
  "raw trace against the raw reference"

const AuxFilterOff* = "Filters > Filter the Aux traces too is off"
  ## where the plot's Aux toggle is, as the words name it

func passedWords*(n: int): string =
  ## What `n` auxiliary traces the filters passed by are told as: "the 2
  ## auxiliary traces are not filtered: Filters > Filter the Aux traces too is
  ## off"; "" for none.
  if n <= 0: ""
  elif n == 1: "the auxiliary trace is not filtered: " & AuxFilterOff
  else: "the " & $n & " auxiliary traces are not filtered: " & AuxFilterOff

func `==`*(a, b: AnalysisParams): bool =
  ## Whether two settings are the same, a NaN (a limit or a mass not set)
  ## equal to a NaN.
  func same(x, y: float64): bool {.inline.} = x == y or (x.isNaN and y.isNaN)
  for x, y in fields(a, b):
    when x is float64:
      if not same(x, y): return false
    elif x is VibLimits or x is QcLimits:
      for u, v in fields(x, y):
        if not same(u, v): return false
    elif x is seq[TopFrequency]:
      if x.len != y.len: return false
      for i in 0 ..< x.len:
        if x[i].reference != y[i].reference or not same(x[i].hz, y[
            i].hz): return false
    else:
      if x != y: return false
  true

const
  MinFkTraces* = 4       ## an f-k needs at least these many traces
  MaxAnalysisCurves* = 8 ## traces a curve view draws at most (the first ones)

func isEmpty*(img: AnalysisImage): bool {.inline.} = img.cols == 0 or img.rows == 0

func valueAt*(img: AnalysisImage; col, row: int): float32 {.inline.} =
  ## The value at column `col` and row `row`.
  img.values[col * img.rows + row]
