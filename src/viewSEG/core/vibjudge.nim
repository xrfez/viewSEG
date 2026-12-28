## The verdict of a vibrator sweep, judged the way a vibrator controller's own QC
## reports it: statistics per window of the sweep (500 ms by default, `windowStats`
## of processSEG), then the average and the worst window of them against six limits.
##
## | Limit | Measured | Default |
## |---|---|---|
## | Average phase | mean of the windows' mean \|phase\| | at most 5° |
## | Peak phase | the largest window's mean \|phase\| | at most 10° |
## | Average distortion | mean of the windows' mean in-band THD | at most 30 % |
## | Peak distortion | the largest window's mean in-band THD | at most 60 % |
## | Average force | mean of the windows' mean fundamental, % of the target | at least 90 % |
## | Peak force | the largest \|force\| of a window, % of the 100 % force | at most 120 % |
##
## - The force is in percent of "100 % force =", a number in the file's own unit that
##   the user types; without it the two force limits are not judged, and the report
##   says why (the others are).
## - The sweep's tapers are left out of the judgement (`judgedPart`): the statistics
##   are over the flat part only.
## - A limit is a failure only when it is measured: a value that is not a number (no
##   window had one) is "not judged", never a pass.
## - The verdict is `qvFail` when any limit fails, `qvPass` when at least one was judged
##   and none failed, else `qvNotJudged`. Its line names the worst failing value
##   (the one furthest past its limit, in proportion) and the time of its window.
## - Against the project's stored reference (the plan), the file's recorded reference is judged
##   too, with the same two phase limits (`judgePlan`): a recorded reference that is not the planned sweep
##   fails the file. A measured delay over the threshold leads the verdict when the sweeps
##   are the same; when they differ, the recorded reference is not the plan first and the delay is not a
##   failure. A judged part shorter than the reference
##   sweep is a pass "on the part recorded" only, and holding less than half of it
##   (`LeastSweepShare`) no pass at all: not judged; a file judged against the recorded reference says
##   that this shows the vibrator followed the recorded reference, not that the recorded reference is the plan.
##
## Pure: numbers in, a report out.

import std/[math, strutils]
import processSEG/vibroseis/vibqc

const
  SweepMatchPct* = 1.0
    ## The recorded reference matches the stored reference when the RMS of their difference is at
    ## most this percent of the signal. Rounding to int16 is about 0.001 %; a taper twice as
    ## long, a 10° phase offset, or an end 1 Hz off are all larger.
  SweepDelaySamples* = 0.0
    ## the largest late or early start that is matched, in samples, when the setting is not a
    ## number. 0 accepts none: any measured delay fails. The user raises it for files known to
    ## start late. One threshold for every file type.
  DelayResolutionSamples* = 0.01
    ## A measured delay smaller than this, in samples, is said and judged as 0, so an on-time
    ## sweep never fails on measuring noise. Measured on identical chirps (8-80 Hz, 10 s,
    ## 1 ms, `alignStored`): offset 0 erred by 0.00000368 samples; a half sample and the whole
    ## samples 1, 2 and 10 were exact. At a delay of 115 samples the error reached 0.016
    ## samples (0.01615 on a reference shifted by -115 with a sinc, 0.0109 on a pure chirp,
    ## -0.0028 at +115): above this resolution, but only on a delay that is said in whole
    ## milliseconds anyway. 0.01 sits above the on-time error and below a start a person
    ## would call late.

type
  QcLimit* = enum
    qlAvgPhase = "average phase"
    qlPeakPhase = "peak phase"
    qlAvgDistortion = "average distortion"
    qlPeakDistortion = "peak distortion"
    qlAvgForce = "average force"
    qlPeakForce = "peak force"

  QcStatus* = enum
    qsPass = "pass"
    qsFail = "fail"
    qsNotJudged = "not judged"

  QcVerdict* = enum
    qvNotJudged = "not judged"
    qvPass = "pass"
    qvFail = "fail"

  QcLimits* = object
    ## The six limits (NaN: that limit is off). The two phases are in degrees, the two
    ## distortions in %, the average force in % of the target force, the peak force in % of the
    ## 100 % force (`measureUnit`).
    avgPhaseDeg*: float64 = 5
    peakPhaseDeg*: float64 = 10
    avgDistortionPct*: float64 = 30
    peakDistortionPct*: float64 = 60
    avgForcePct*: float64 = 90 ## at least
    peakForcePct*: float64 = 120 ## at most
    sweepMatchPct*: float64 = SweepMatchPct
      ## the recorded reference against the stored reference: the RMS of their difference, % of the
      ## signal, at most this (`SweepMatchPct` when not a number). Not one of the six rows
    sweepDelaySamples*: float64 = SweepDelaySamples
      ## the largest late or early start that is matched, in samples. 0, the default, accepts
      ## none (`SweepDelaySamples` when not a number). Not one of the six rows

  QcRow* = object
    ## One limit against what was measured.
    limit*: QcLimit
    measured*: float64 ## NaN: none
    bound*: float64    ## the limit; NaN: off
    atMs*: float64     ## the start of the worst window (a peak's); NaN for an average
    status*: QcStatus
    why*: string       ## when not judged

  QcStats* = object
    ## The window statistics, as measured (the forces in the file's unit, and with a 100 % force
    ## the average and minimum in % of the target, the peak in % of the 100 % force; each with
    ## the start of its window).
    windows*: int
    windowMs*: float64
    avgPhaseDeg*, peakPhaseDeg*, peakPhaseAtMs*: float64
    avgDistortionPct*, peakDistortionPct*, peakDistortionAtMs*: float64
    avgForce*, minForce*, minForceAtMs*, peakForce*, peakForceAtMs*: float64
    avgForcePct*, minForcePct*, peakForcePct*: float64
    fundamentalPeak*, fundamentalPeakPct*: float64
      ## the largest window mean of the fundamental and its % of the 100 % force: shown beside
      ## the peak force (the raw envelope's, with the harmonics), never judged

  PlanCheck* = object
    ## The file's recorded reference (what the vibrator was told to do) against the project's
    ## stored reference (the plan, what it should do), judged with the ground force's own two
    ## phase limits after the same alignment.
    compared*: bool ## a recorded reference was measured against a stored reference
    aux*: bool
      ## the reference measured is the aux reference of a seismic record; false: the recorded
      ## reference of a vibrator's record (the words `refWords` gives)
    rows*: seq[QcRow] ## its average and peak phase (`qlAvgPhase`, `qlPeakPhase`)
    verdict*: QcVerdict
      ## those two rows' verdict, a fail too when the sweeps differ (`sweepFails`);
      ## `qvNotJudged` when not compared
    shiftMs*: float64 = NaN
      ## how far the stored reference was moved to the recorded reference (`alignStored`); NaN:
      ## not aligned
    sweep*: string
      ## how the two sweeps differ, in words with numbers ("the project reference sweeps
      ## 8-80 Hz in 12.0 s; the recorded reference sweeps 8-80 Hz in 10.0 s"), or why they could
      ## not be compared ("sweeps not compared: ..."); "" when they are the same sweep
    sameSweep*: bool
      ## the recorded reference is the stored reference: the same count and rate, and the
      ## difference within `sweepMatchPct`
    sweepFails*: bool
      ## the recorded reference is not that reference (count, rate, or the difference over the
      ## limit): a row of its own in the limits table
    delayFails*: bool
      ## the delay is over its limit, or it could not be measured: the file fails, and
      ## `sweep` says why. Not another sweep (`sweepFails`)
    diffFails*: bool
      ## the recorded reference is not the project's reference sweep because the difference is
      ## over the limit, or the polarity is reversed: the delay is measured, not said
    sweepAs*: tuple[plan, pilot: string]
      ## that row: the limit and what was measured ("≤ 1 %", "9.1 %"), or the two counts
    sweepMeasured*: float64 = NaN
    sweepBound*: float64 = NaN
    opposite*: bool
      ## the recorded reference is the plan's sweep with opposite polarity: its average phase to it
      ## lies within the average phase limit of 180°. A finding, said; nothing is reversed
    fileRows*: seq[QcRow]
      ## the judged ground force's average and peak phase against the file's own reference
      ## trace, beside the judged ones against the plan: shown, never judged

  QcReport* = object
    verdict*: QcVerdict
    line*: string        ## "FAIL: peak force 157 % > 120 % of 100 % at 9.5 s"
    rows*: seq[QcRow]    ## one per limit, in `QcLimit`'s order
    worst*: int          ## the failing row furthest past its limit; -1 for none
    stats*: QcStats
    hundredPct*: float64 ## "100 % force =" in the file's unit; NaN: not given
    forceNote*: string   ## why the force limits are not judged; "" when they are
    plan*: PlanCheck     ## the recorded reference against the plan (`withBasis`)
    recordedPct*: float64 = NaN
      ## the share of the reference sweep the judged part covers, % (below 100); NaN: all of it
    lengthWords*: string
      ## what of a sweep lies past the other's end and was not judged; "" for nothing
    ownPilot*: bool
      ## judged against the recorded reference: it shows the vibrator followed the recorded reference, not
      ## that the recorded reference is the planned sweep
    forceLine*: string
      ## the ground force's own line, as `judge` wrote it, before `withBasis` added the plan's

func plain*(x: float64; digits = 1): string =
  ## A number for a sentence: up to `digits` decimals, none when it is whole.
  if x.isNaN: return "-"
  if abs(x) == Inf: return (if x < 0: "-" else: "") & "inf"
  result = formatFloat(x, ffDecimal, digits)
  if '.' in result:
    result = result.strip(leading = false, chars = {'0'}).strip(leading = false,
        chars = {'.'})
  if result == "-0": result = "0"

func forceNumber*(x: float64): string =
  ## A force for a table: four significant digits whatever its size (13202, 662.9,
  ## 0.001200), scientific outside 0.001 to 10 million; "–" for none.
  if x.isNaN or abs(x) == Inf: "–"
  elif x == 0: "0"
  elif abs(x) >= 1e-3 and abs(x) < 1e7:
    let decimals = clamp(3 - int(floor(log10(abs(x)))), 0, 6)
    if decimals == 0: $int64(round(x)) else: formatFloat(x, ffDecimal, decimals)
  else: formatFloat(x, ffScientific, 3)

func seconds*(ms: float64): string =
  ## "9.5 s"; "-" for none.
  if ms.isNaN: "-" else: formatFloat(ms / 1000, ffDecimal, 1) & " s"

func unitOf*(l: QcLimit): string =
  case l
  of qlAvgPhase, qlPeakPhase: "°"
  of qlAvgDistortion, qlPeakDistortion, qlAvgForce, qlPeakForce: " %"

func measureUnit*(l: QcLimit): string =
  ## What the numbers of `l` are in, and for a force what they are a percent of. Every place
  ## that names a measure or its limit reads it here.
  case l
  of qlAvgPhase, qlPeakPhase: "°"
  of qlAvgDistortion, qlPeakDistortion: "%"
  of qlAvgForce: "% of target"
  of qlPeakForce: "% of 100 %"

func measureName*(l: QcLimit): string =
  ## The measure as a head names it: "Average phase (°)", "Average force (% of target)".
  ($l).capitalizeAscii & " (" & l.measureUnit & ")"

func isLowerBound(l: QcLimit): bool {.inline.} = l == qlAvgForce

func limitText(r: QcRow): string =
  ## The limit with its unit: "5°", "90 % of target".
  plain(r.bound) & (if r.limit in {qlAvgPhase, qlPeakPhase}: "" else: " ") & r.limit.measureUnit

func boundText*(r: QcRow): string =
  ## "≤ 5°", "≥ 90 % of target", "≤ 120 % of 100 %"; "off" without a limit.
  if r.bound.isNaN: "off"
  else: (if r.limit.isLowerBound: "≥ " else: "≤ ") & r.limitText

func measuredText*(r: QcRow): string =
  ## "7.2°"; "-" for none. With decimals added (up to 4, none stripped at the last) when
  ## fewer would read the same as the limit ("5.0001° > 5°", not "5° > 5°").
  if r.measured.isNaN: return "-"
  var digits = 1
  if not r.bound.isNaN:
    while digits < 4 and plain(r.measured, digits) == plain(r.bound): inc digits
  let text = if digits == 4 and plain(r.measured, 4) == plain(r.bound):
               formatFloat(r.measured, ffDecimal, 4)
             else: plain(r.measured, digits)
  text & r.limit.unitOf

func markText*(r: QcRow): string =
  ## The mark as text, never colour alone: "✓", "✗", or "–" (not judged).
  case r.status
  of qsPass: "✓"
  of qsFail: "✗"
  of qsNotJudged: "–"

func atText*(r: QcRow): string =
  ## Where the worst window starts: "at 9.5 s"; "" for an average or none.
  if r.atMs.isNaN: "" else: "at " & seconds(r.atMs)

func excess(r: QcRow): float64 =
  ## How far past its limit, as a ratio (1 at the limit).
  if r.bound.isNaN or r.measured.isNaN: 0.0
  elif r.limit.isLowerBound: (if r.measured > 0: r.bound / r.measured else: Inf)
  elif r.bound > 0: r.measured / r.bound
  else: Inf

func rowOf(l: QcLimit; measured, bound, atMs: float64; why: string): QcRow =
  result = QcRow(limit: l, measured: measured, bound: bound, atMs: atMs,
    status: qsNotJudged, why: why)
  if bound.isNaN:
    result.why = "limit off"
  elif result.why.len == 0 and measured.isNaN:
    result.why = "no measurement in the judged part"
  elif result.why.len == 0:
    let failed = if l.isLowerBound: measured < bound else: measured > bound
    result.status = if failed: qsFail else: qsPass

func percent(x, hundred: float64): float64 {.inline.} =
  if hundred.isNaN or not (hundred > 0): NaN else: 100 * x / hundred

func finishLine(q: var QcReport; on: string)

func judge*(s: WindowSummary; windowMs: float64; limits: QcLimits;
    hundredPct: float64; targetPct = 100.0; on = ""; madeForce = false): QcReport =
  ## The report of the window statistics `s` (of windows of `windowMs`) against
  ## `limits`, the forces turned to % of `hundredPct` (the file's unit; NaN or not above
  ## 0: not given, the force limits not judged). The average and the minimum force are
  ## % of the target, `hundredPct` times `targetPct` / 100 (the drive level the vibrator
  ## was set to: 60 % of full scale, say); the peak force is % of `hundredPct` itself (the
  ## hold-down's full scale). `on` names the signal judged when there is a choice
  ## ("GF (M, B)"): the verdict line says so. `madeForce` names the ground force made
  ## from M and B in the missing full-scale note when it uses a separate scale.
  let hundred = if hundredPct.isNaN or not (hundredPct >
      0): NaN else: hundredPct
  let target = if targetPct.isNaN or not (targetPct > 0): 100.0 else: targetPct
  let st = QcStats(windows: s.windows, windowMs: windowMs,
    avgPhaseDeg: s.meanAbsPhaseDeg,
    peakPhaseDeg: s.maxAbsPhaseDeg, peakPhaseAtMs: s.maxAbsPhaseAtMs,
    avgDistortionPct: s.meanThdPct, peakDistortionPct: s.maxThdPct,
    peakDistortionAtMs: s.maxThdAtMs, avgForce: s.meanForce,
    minForce: s.minForce,
    minForceAtMs: s.minForceAtMs, peakForce: s.maxPeak,
    peakForceAtMs: s.maxPeakAtMs, fundamentalPeak: s.maxForce,
    fundamentalPeakPct: percent(s.maxForce, hundred),
    avgForcePct: percent(s.meanForce, hundred * target / 100),
    minForcePct: percent(s.minForce, hundred * target / 100),
    peakForcePct: percent(s.maxPeak, hundred))
  let noScale =
    if hundred.isNaN and not (limits.avgForcePct.isNaN and limits.peakForcePct.isNaN):
      if madeForce: "set the 100 % force for ground force made from M and B"
      else: "type the force that is 100 % in the \"100 % force =\" " &
        "box (the file's unit) to judge the force"
    else: ""
  # (the rows' reason is short, so the table's cell holds it: `forceNote` has the whole one)
  let noScaleShort = if noScale.len > 0: "fill in \"100 % force =\"" else: ""
  result = QcReport(verdict: qvNotJudged, worst: -1, stats: st,
    hundredPct: hundred,
    forceNote: noScale)
  result.rows = @[
    rowOf(qlAvgPhase, st.avgPhaseDeg, limits.avgPhaseDeg, NaN, ""),
    rowOf(qlPeakPhase, st.peakPhaseDeg, limits.peakPhaseDeg, st.peakPhaseAtMs, ""),
    rowOf(qlAvgDistortion, st.avgDistortionPct, limits.avgDistortionPct, NaN, ""),
    rowOf(qlPeakDistortion, st.peakDistortionPct, limits.peakDistortionPct,
      st.peakDistortionAtMs, ""),
    rowOf(qlAvgForce, st.avgForcePct, limits.avgForcePct, NaN, noScaleShort),
    rowOf(qlPeakForce, st.peakForcePct, limits.peakForcePct, st.peakForceAtMs,
      noScaleShort)]
  result.finishLine(on)

func finishLine(q: var QcReport; on: string) =
  ## The ground-force line from the rows as they stand. `on` names the signal judged
  ## when there is a choice; "" names none. A row marked not judged after `judge` is
  ## left out of the count, so a later withholding rebuilds the line.
  let onWords = if on.len > 0: " on " & on else: ""
  let noScale = q.forceNote
  var failed, passed = 0
  var worst = 0.0
  q.worst = -1
  for i, r in q.rows:
    case r.status
    of qsFail:
      inc failed
      if q.worst < 0 or r.excess > worst: (q.worst, worst) = (i, r.excess)
    of qsPass: inc passed
    of qsNotJudged: discard
  if q.stats.windows == 0:
    q.line = "NOT JUDGED: no window of the sweep's flat part has a measurement"
  elif failed > 0:
    q.verdict = qvFail
    let w = q.rows[q.worst]
    let cmp = if w.limit.isLowerBound: " < " else: " > "
    let at = w.atText
    q.line = "✗ FAIL" & onWords & ": " & $w.limit & " " & w.measuredText & cmp &
      w.limitText & (if at.len > 0: " " & at else: "") &
      (if failed > 1: " (and " & $(failed - 1) & " more)" else: "")
  elif passed > 0:
    q.verdict = qvPass
    q.line = "✓ PASS" & onWords & ": " & $passed & " of " & $q.rows.len &
        " limits met" &
      (if passed < q.rows.len: " (" & $(q.rows.len - passed) &
          " not judged" &
       (if noScale.len > 0 and q.hundredPct.isNaN: ": " & noScale else: "") & ")" else: "")
  else:
    q.verdict = qvNotJudged
    q.line = "NOT JUDGED: no limit could be judged" &
      (if noScale.len > 0: " (" & noScale & ")" else: "")

const
  RecordedRefNoun = "recorded reference"
  AuxRefNoun = "aux reference"
  RecordedRefWords* = "the " & RecordedRefNoun
    ## what a vibrator's own record (a signature file, a converter SEG-Y) calls the reference
    ## it holds
  AuxRefWords* = "the " & AuxRefNoun
    ## what a seismic record calls the reference on one of its auxiliary traces
  OwnPilotWords* = "judged against the recorded reference: this shows the vibrator followed " &
    "the recorded reference, not that the recorded reference is the planned sweep"
    ## said in every verdict judged against the recorded reference (no project reference, the
    ## switch off, or a reference that is a trace of each record)
  PlanRowPrefix* = "recorded reference to the plan: "
    ## the limits table's label of a plan row, before the limit ("recorded reference to the plan:
    ## average phase")
  SameSweepLimit* = "the same sweep"
    ## the limits table's row of a recorded reference whose sweep is not the plan's, after
    ## `PlanRowPrefix`
  LeastSweepShare* = 0.5
    ## the least share of the reference sweep a file's judged part holds for the file to pass:
    ## below it the file is not judged (its limits still listed), never a pass; from it up it
    ## passes "on the part recorded"
  FileRowPrefix* = "ground force to the recorded reference (not judged): "
    ## the limits table's label of a row of the ground force against the file's own reference
    ## trace, shown beside the judged one against the plan
  ProjectReferencePrefix* = "Project's reference: "
    ## the label before a project's chosen reference, used by the settings, the plot rows,
    ## the reader, the plot flow and the folder wording, including the "none" fallback

func refWords*(aux: bool): string =
  ## The name of the reference a record holds: "the aux reference" on a seismic record's
  ## auxiliary trace, else "the recorded reference" (a signature file or a converter SEG-Y).
  if aux: AuxRefWords else: RecordedRefWords

func refNoun*(aux: bool): string =
  ## `refWords` without its article, for a sentence that brings its own: "aux reference" or
  ## "recorded reference".
  if aux: AuxRefNoun else: RecordedRefNoun

func ownWords*(aux: bool): string =
  ## `OwnPilotWords` for the reference the record holds (`refWords`).
  if aux:
    "judged against the aux reference: this shows the vibrator followed the aux reference, " &
      "not that the aux reference is the planned sweep"
  else: OwnPilotWords

func planRowPrefix*(aux: bool): string =
  ## `PlanRowPrefix` for the reference the record holds.
  if aux: "aux reference to the plan: " else: PlanRowPrefix

func fileRowPrefix*(aux: bool): string =
  ## `FileRowPrefix` for the reference the record holds.
  if aux: "ground force to the aux reference (not judged): " else: FileRowPrefix

func judgePlan*(s: WindowSummary; windowMs: float64; limits: QcLimits;
    shiftMs = NaN; aux = false): PlanCheck =
  ## The recorded reference's window statistics `s` (measured against the stored reference) judged
  ## with the phase limits of `limits` alone, the ground force's: no limit of its own.
  let phases = QcLimits(avgPhaseDeg: limits.avgPhaseDeg, peakPhaseDeg: limits.peakPhaseDeg,
    avgDistortionPct: NaN, peakDistortionPct: NaN, avgForcePct: NaN, peakForcePct: NaN)
  let q = judge(s, windowMs, phases, NaN)
  PlanCheck(compared: true, rows: q.rows[ord(qlAvgPhase) .. ord(qlPeakPhase)],
    verdict: q.verdict, shiftMs: shiftMs, aux: aux)

func planWords*(p: PlanCheck): string =
  ## "the recorded reference is not the project's reference sweep (average phase N°)": the
  ## sentence a failing plan check opens the verdict with; for a recorded reference of opposite polarity
  ## (`opposite`) "the recorded reference is the project's reference sweep with opposite polarity
  ## (average phase N°)"; for one whose phase passes but whose sweep is another
  ## (`sweepFails`), no phase.
  let avg = p.rows[ord(qlAvgPhase)]
  if p.sweepFails and avg.status != qsFail:
    return refWords(p.aux) & " is not the project's reference sweep"
  if p.delayFails and not p.sweepFails and avg.status != qsFail:
    return ""
  let phase = "(average phase " &
    (if avg.measured.isNaN: "not measured" else: plain(avg.measured) & "°") & ")"
  if p.opposite: refWords(p.aux) & " is the project's reference sweep with opposite polarity " &
    phase
  else: refWords(p.aux) & " is not the project's reference sweep " & phase

func delayMsText*(ms: float64): string =
  ## Enough decimals that a delay that is not zero is not written "0".
  var digits = 1
  while digits < 4 and plain(abs(ms), digits) == "0": inc digits
  plain(abs(ms), digits)

func startedLate*(ms: float64): string =
  ## "the sweep started 115 ms late" / "early"; "" when the delay is 0 or not a number.
  if ms.isNaN or ms == 0: ""
  else: "the sweep started " & delayMsText(ms) & " ms " & (if ms > 0: "late" else: "early")

func liningBy*(ms: float64): string =
  ## "after lining up by 115 ms"; "" when the delay is 0 or not a number.
  if ms.isNaN or ms == 0: ""
  else: "after lining up by " & delayMsText(ms) & " ms"

func unsigned(line: string): string =
  ## `line` without the sign `judge` opens it with ("✓ ", "✗ ").
  for sign in ["✓ ", "✗ "]:
    if line.startsWith(sign): return line[sign.len .. ^1]
  line

func withBasis*(q: var QcReport) =
  ## The verdict and its line with what the reference is: a measured delay over the threshold
  ## fails the file and leads the verdict ("the sweep started 115 ms late" / "early") before
  ## any other reason when the sweeps are the same (`delayFails`); a recorded reference that is
  ## not the plan fails the file, its sentence first, and does not fail on the delay. A
  ## non-zero delay says "after lining up by 115 ms" once, except when the sweeps differ
  ## (`diffFails`): a delay between two different sweeps is not a start time, and is not
  ## said. A judged part
  ## shorter than the reference sweep
  ## passes only "on the part recorded", and is not judged under `LeastSweepShare` of it; how
  ## the sweeps differ, and what was not judged, is
  ## said; a file judged against the recorded reference says what that shows. Call once, after `judge`.
  q.forceLine = q.line
  var parts: seq[string] = @[]
  let failed = q.plan.compared and q.plan.verdict == qvFail
  let cannot = q.plan.compared and q.plan.sweep.startsWith("cannot be judged")
  let late = q.plan.delayFails and not q.plan.shiftMs.isNaN and q.plan.shiftMs != 0
  if failed and late:
    # the late or early start is the first reason, before the phase or the difference
    q.verdict = qvFail
    let lead = startedLate(q.plan.shiftMs)
    let other = planWords(q.plan)
    if q.plan.sweep.len > 0 and q.plan.sweep.startsWith(lead):
      parts.add "✗ FAIL: " & q.plan.sweep
    elif q.plan.sweep.len > 0:
      parts.add "✗ FAIL: " & lead & "; " & q.plan.sweep
    else: parts.add "✗ FAIL: " & lead
    if other.len > 0 and other notin q.plan.sweep: parts.add other
    parts.add "ground force " & unsigned(q.line)
  elif failed:
    q.verdict = qvFail
    let head = planWords(q.plan)
    if head.len == 0: parts.add "✗ FAIL: " & q.plan.sweep
    else:
      parts.add "✗ FAIL: " & head & (if q.plan.sweep.len > 0: ": " & q.plan.sweep else: "")
    parts.add "ground force " & unsigned(q.line)
  elif cannot:
    q.verdict = qvNotJudged
    parts.add q.plan.sweep
    parts.add "ground force " & unsigned(q.line)
  elif q.verdict == qvPass and not q.recordedPct.isNaN:
    let rest = if q.line.startsWith("✓ PASS"): q.line["✓ PASS".len .. ^1] else: ""
    let pct = plain(floor(q.recordedPct), 0)
    if q.recordedPct < 100 * LeastSweepShare:
      # too little of the sweep to stand for it: no pass, the limits measured still listed
      q.verdict = qvNotJudged
      parts.add "not judged: only " & pct & " % of the reference sweep is in this file's " &
        "traces (a pass needs half of it)" &
        (if rest.startsWith(": "): "; on that part " & rest[2 .. ^1] else: "")
    else:
      parts.add "✓ pass on the part recorded (" & pct & " % of the reference sweep)" & rest
  else: parts.add q.line
  if q.plan.sweep.len > 0 and not failed and not cannot: parts.add q.plan.sweep
  if q.lengthWords.len > 0: parts.add q.lengthWords
  if q.ownPilot: parts.add ownWords(q.plan.aux)
  let note = if q.plan.diffFails: "" else: liningBy(q.plan.shiftMs)
  if note.len > 0:
    var has = false
    for p in parts:
      if note in p: has = true
    if not has: parts.add note
  q.line = parts.join("; ")

func forceDetail(r: QcReport; unit: string; divisor: float64): string =
  ## The average force beside its judged value: " (9215 lbf, 69.8 % of 100 %)".
  " (" & forceNumber(r.stats.avgForce / divisor) & (if unit.len > 0: " " else: "") & unit &
    ", " & plain(percent(r.stats.avgForce, r.hundredPct)) & " " & qlPeakForce.measureUnit & ")"

func tableOf*(r: QcReport; force: tuple[unit: string; divisor: float64] = ("", 1.0)):
    seq[seq[string]] =
  ## The limits table: a header, then a row per limit: the mark (first, so a narrow window never
  ## cuts it off), what, measured, limit, where; then the recorded reference's rows against the
  ## plan, when it was compared, with a failed row of `SameSweepLimit` when its sweep is
  ## another (`sweepFails`; `allRows` gives the rows in the same order). The average force's
  ## judged value is followed by the force in `force.unit` (the file's own over `force.divisor`,
  ## `forceLimitOf`) and in % of the 100 % force.
  result = @[@["Met", "Limit", "Measured", "Limit value", "Worst window"]]
  for row in r.rows:
    let detail = if row.limit == qlAvgForce and not row.measured.isNaN:
        r.forceDetail(force.unit, force.divisor)
      else: ""
    result.add @[row.markText, row.limit.measureName, row.measuredText & detail, row.boundText,
      (if row.status == qsNotJudged: row.why else: row.atText)]
  for row in r.plan.rows:
    result.add @[row.markText, planRowPrefix(r.plan.aux) & $row.limit, row.measuredText,
        row.boundText,
      (if row.status == qsNotJudged: row.why else: row.atText)]
  if r.plan.sweepFails or r.plan.delayFails:
    result.add @["✗", planRowPrefix(r.plan.aux) & SameSweepLimit, r.plan.sweepAs.pilot,
      r.plan.sweepAs.plan, ""]
  for row in r.plan.fileRows:
    result.add @[row.markText, fileRowPrefix(r.plan.aux) & $row.limit, row.measuredText,
        row.boundText,
      (if row.status == qsNotJudged: row.why else: row.atText)]

func allRows*(r: QcReport): seq[QcRow] =
  ## The rows of `tableOf` after its header: the limits, then the plan's. The row of a sweep
  ## that is not the plan's (`sweepFails`) has no limit of `QcLimit`'s: only its status, a
  ## fail, is its own.
  result = r.rows & r.plan.rows
  if r.plan.sweepFails or r.plan.delayFails:
    result.add QcRow(limit: qlAvgPhase, measured: r.plan.sweepMeasured,
      bound: r.plan.sweepBound, atMs: NaN, status: qsFail)
  result.add r.plan.fileRows
