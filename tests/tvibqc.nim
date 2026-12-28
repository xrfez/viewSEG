## The vibrator signature's verdict (`core/vibjudge`, `core/vibalign`, and `vibratorOf`'s
## window statistics) on synthetic sweeps of known phase, amplitude, harmonics and delay
## (`utils/vibsynth`: a linear sweep, 6 to 100 Hz in 8 s, 0.1 s tapers). Each number the
## window shows is compared with one worked out here:
##
## - a good sweep passes all six limits; the phase is the phase put in, the force the
##   amplitude put in, % of the 100 % force typed, the distortion the level of the harmonics
##   put in that lie in band (2nd up to 100 Hz, 3rd up to about 66.7 Hz with a 200 Hz limit);
## - each limit fails alone, by a sweep made to fail that one (the other five hold): a phase
##   offset, a bad stretch of phase, a 2nd harmonic all along or in one stretch, a low
##   amplitude, a stretch of high amplitude;
## - the verdict line names the worst failing value and its time, `not judged` when there
##   is no 100 % force (the force limits) or no window;
## - the window's length is the one typed;
## - a trace cut short is judged to its end (D3), and says so;
## - at 2 ms and 4 ms sampling the fundamental is not measured above 80 % of Nyquist, and
##   that is no "signal ends" warning (D4);
## - force numbers keep four significant digits whatever their size (D8), the note says what
##   sets the judged part (D9);
## - the top frequency: typed, exact (a generated reference), or estimated; a warning when it
##   is 2 % off the largest frequency seen;
## - a stored reference is aligned to the recorded one by correlation, by the lead-in found
##   (D1); against none, it starts at its own stored time.
##
## Seen to fail: with `toMs` not set for a trace shorter than its reference, "a cut trace is
## judged to its end" read an average force of 60 % for 100 %; with the fundamental's cut
## ignored (the reference's own last measured point not used), "no false signal end at 2 and
## 4 ms" read "signal ends at about 9 010 ms; the reference runs to 9 9..."; the alignment
## block's unaligned half (the stored reference as it comes) shows what the shift cures: the
## recorded reference measures over 45 degrees to it. With the early exit left out, a 2050 ms
## lead-in still failed on average phase (93.5°) and said "the last 2.0 s ... lie past the end"
## after the no-match sentence. Restoring the old accelerometer wording failed with "the
## accelerometer paragraph should explain project storage and reuse on the next .vib".
## Restoring "Empty keeps the default, 1 %" failed with "Same sweep should explain that empty
## keeps its value".
## The old fixed "newtons" warning failed the Imperial 100 % force finding.
## Replacing every "N" in the warning changed the stored unit in "typed in N".
##
## Peak values read a little higher or lower with processSEG 0.8.0's 16-tap peak
## interpolator; the tolerances below (1 %) are its error, not the old 8-tap one.
## Taking B's polarity from M left the force at 500 %. With only the signals present
## counted, a shared reversal was called M alone when B was missing.
## With the sweep top used as the distortion limit, the 8-110 Hz sweep loses THD at
## 60 and 95 Hz, and its average falls below the verdict's limit. With a 220 Hz minimum,
## the same sweep still counts the 2nd harmonic at 105 Hz and its average is too high.

import std/[assertions, math, os, random, strutils]
import viewSEG/core/units
import viewSEG/core/[analysis, jobs, plotoptions, project, sweepinfo, threads, vibalign,
  vibfolderjobs, vibfolderqc, vibjudge, vibprofile]
import viewSEG/core/vibanalysis
import viewSEG/core/signatures except QcLimit
from viewSEG/core/command import Command, ckSettings
from viewSEG/core/reads/settings import settings
from viewSEG/core/sigjudge import FleetWeights, SignatureAsk
from viewSEG/core/state import AppState, apply, initAppState, shutdown
from viewSEG/core/vibdocs import vibFindingLines, vibSettingTip, vsSameSweep
import processSEG/core/shift
import processSEG/vibroseis/[sweepshape, vibqc]
from processSEG/vibroseis/sweepedge import lineTopHz
from processSEG/vibroseis/sweeptrack import SweepExtent, SweepTrack
import parseSSDAT/types
import utils/[sigfiles, vibsynth, waiting]

const
  Hundred = 1000.0 ## the 100 % force, in the traces' own unit
  Unmatched = "the recorded reference does not match the project's reference within " &
    "2 s: the sweep did not start at the planned time, or it is not the planned sweep"

func good(): SynthSweep =
  SynthSweep(amp: 1000, phaseDeg: 1, h2: 0.02, h3: 0.0)

proc judgeOf(gf: SynthSweep; p = AnalysisParams();
    topHz = 100.0; exactTopHz = NaN): AnalysisResult =
  ## The window's numbers for a unit of Ref, GF (no M and B), top frequency `topHz`.
  let ref0 = gf.referenceOf
  let rows = @[ref0.sweepRow, gf.sweepRow]
  var q = p
  if q.forceHundredPct.isNaN: q.forceHundredPct = Hundred
  result = vibratorOf(rows, @["R", "GF"], [vsReference: 0, vsGroundForce: 1,
    vsMass: -1,
    vsBaseplate: -1], gf.dtMs, q, -1, topHz, exactTopHz)
  doAssert result.problem == "", result.problem

func row(r: AnalysisResult; l: QcLimit): QcRow = r.qc.rows[ord(l)]

func failing(r: AnalysisResult): seq[QcLimit] =
  for x in r.qc.rows:
    if x.status == qsFail: result.add x.limit

func near(a, b, tol: float64): bool = abs(a - b) <= tol

proc distortionBand() =
  let both = hypot(12.0, 8.0)
  var p = AnalysisParams(details: true)
  p.qc.avgDistortionPct = 10
  p.qc.peakDistortionPct = 13
  var failures: seq[string] = @[]
  for (f0, f1, dt, typed, exact) in [(8.0, 110.0, 1.0, 110.0, NaN),
      (8.0, 110.0, 1.0, NaN, NaN), (8.0, 110.0, 1.0, NaN, 110.0),
      (110.0, 8.0, 1.0, NaN, NaN), (8.0, 110.0, 2.0, 110.0, NaN),
      (8.0, 110.0, 4.0, 110.0, NaN), (6.0, 220.0, 1.0, 220.0, NaN),
      (6.0, 300.0, 1.0, 300.0, NaN)]:
    let spec = SynthSweep(f0: f0, f1: f1, dtMs: dt, h2: 0.12, h3: 0.08,
      seconds: 12, taperS: 0.2)
    let tag = $f0 & "-" & $f1 & " Hz, " & $dt & " ms, typed " & $typed & ", exact " & $exact
    let r = judgeOf(spec, p, typed, exact)
    let top = max(f0, f1)
    doAssert r.band.hz == top, tag & ": " & $r.band.hz
    doAssert r.band.typed == (not typed.isNaN) and r.band.exact == (not exact.isNaN), tag
    doAssert "does not fit" notin r.band.warning, tag & ": " & r.band.warning
    doAssert near(r.band.suggestedHz, top, 0.02 * top), tag & ": " & $r.band.suggestedHz
    let plot = r.plots[^1]
    doAssert plot.title == "Distortion" and plot.curves[0].name == "GF THD", tag
    var h2Idx, h3Idx = -1
    for i, curve in plot.curves:
      if curve.name == "GF H2": h2Idx = i
      if curve.name == "GF H3": h3Idx = i
    doAssert h2Idx >= 0 and h3Idx >= 0, tag
    let points =
      if top == 110: [(30.0, both), (60.0, both), (95.0, 12.0), (105.0, 0.0)]
      elif top == 220: [(30.0, both), (60.0, both), (105.0, 12.0), (130.0, 0.0)]
      else: [(30.0, both), (60.0, both), (98.0, both), (130.0, 12.0)]
    for (hz, expected) in points:
      if hz < top:
        let time = 1000 * spec.seconds * (hz - f0) / (f1 - f0)
        var i = 0
        while i < plot.xs.high and plot.xs[i] < time: inc i
        let thd = plot.curves[0].ys[i]
        if dt == 1 or hz == 30 or (dt == 2 and hz <= 95):
          let matches = if expected == 0: thd == 0 else: near(thd, expected, 0.4)
          if not matches:
            failures.add tag & ": THD at " & $hz & " Hz was " & $thd & ", expected " & $expected
          if hz <= 105: doAssert near(plot.curves[h2Idx].ys[i], 12, 0.4), tag
          if hz <= 60: doAssert near(plot.curves[h3Idx].ys[i], 8, 0.4), tag
        else:
          doAssert plot.curves[h2Idx].ys[i].isNaN, tag & ": H2 above the sampling limit"
    if dt == 1 and not typed.isNaN and top <= 220:
      doAssert r.band.warning.len == 0, tag & ": " & r.band.warning
      let wrong = judgeOf(spec, p, 0.9 * top)
      doAssert wrong.band.hz == 0.9 * top and "does not fit" in wrong.band.warning,
        tag & ": " & wrong.band.warning
    if dt == 1 and top == 110:
      let thirdTime = spec.seconds * (200 / 3 - 8) / (110 - 8) - spec.taperS
      let secondTime = spec.seconds * (200 / 2 - 8) / (110 - 8) - spec.taperS
      let expected = (both * thirdTime + 12 * (secondTime - thirdTime)) /
        (spec.seconds - 2 * spec.taperS)
      let average = r.qc.stats.avgDistortionPct
      if not near(average, expected, 0.4):
        failures.add tag & ": average distortion was " & $average & ", expected " & $expected
      let gf = r.table[2]
      doAssert gf[0] == "GF", $r.table
      if not near(parseFloat(gf[5]), expected, 0.4):
        failures.add tag & ": table THD was " & gf[5]
      if r.row(qlAvgDistortion).status != qsFail or r.row(qlPeakDistortion).status != qsFail:
        failures.add tag & ": expected both distortion limits to fail: " & r.qc.line
  doAssert failures.len == 0, failures.join("\n")

proc baseTests() =
  block good_sweep_passes:
    var spec = good()
    spec.phaseDeg = 2
    spec.h2 = 0.05
    spec.h3 = 0.02
    let r = judgeOf(spec)
    doAssert r.qc.verdict == qvPass, r.qc.line
    doAssert r.qc.rows.len == 6 and r.failing.len == 0, r.qc.line
    let s = r.qc.stats
    doAssert near(s.avgPhaseDeg, 2, 0.2) and near(s.peakPhaseDeg, 2, 0.3),
      "phase " & $s.avgPhaseDeg & " " & $s.peakPhaseDeg
    # the force is the amplitude put in: 100 % of 1000
    doAssert near(s.avgForcePct, 100, 1), "average force " & $s.avgForcePct
    # The 2nd (5 %) is in band all along, the 3rd (2 %) up to about 66.7 Hz. The flat part
    # is 0.1 .. 7.9 s and the frequency is 6 + 94 t / 8 Hz.
    let early = sqrt(0.05 ^ 2 + 0.02 ^ 2) * 100
    let thirdEnd = (200 / 3 - 6) * 8 / 94
    let expected = 5 + (early - 5) * (thirdEnd - 0.1) / (7.9 - 0.1)
    doAssert near(s.avgDistortionPct, expected, 0.4), "average distortion " &
      $s.avgDistortionPct & " not " & $expected
    doAssert near(s.peakDistortionPct, early, 0.4), "peak distortion " &
        $s.peakDistortionPct
    doAssert s.peakDistortionAtMs < 1000 * thirdEnd, "worst distortion at " &
        $s.peakDistortionAtMs
    # peak force: the waveform's largest |sample| of the flat part, within the interpolator's 1 %
    let row = spec.sweepRow
    var top = 0.0
    for j in 100 ..< 7900: top = max(top, abs(float64(row[j])))
    doAssert near(s.peakForce, top, 0.01 * top), "peak force " & $s.peakForce &
        " not " & $top
    doAssert near(s.peakForcePct, 100 * top / Hundred, 1)
    doAssert r.qc.line.startsWith("✓ PASS"), r.qc.line
    # the table has a mark as text on every row
    for x in r.qc.tableOf[1 .. ^1]: doAssert x[0] == "✓", $x
    # the tapers are dimmed on every plot and left out of the judged part
    for p in r.plots:
      doAssert p.dimmed.len == 2, p.title & ": " & $p.dimmed
    doAssert "judged from" in r.note and "the sweep less its tapers" in r.note, r.note

  block peak_force_shows_the_fundamental_beside:
    # a 2nd harmonic of 40 % lifts the waveform's envelope peak to about 120 % of the 100 %
    # force while the fundamental holds 100 %: the peak force verdict stays on the envelope's
    # peak (it exposes distortion), the fundamental's peak is shown beside it and decides nothing
    var spec = good()
    spec.h2 = 0.4
    let r = judgeOf(spec, topHz = 200)
    let s = r.qc.stats
    doAssert near(s.fundamentalPeakPct, 100, 1.5), "fundamental peak " & $s.fundamentalPeakPct
    doAssert s.peakForcePct > 115, "peak force " & $s.peakForcePct
    doAssert near(r.row(qlPeakForce).measured, s.peakForcePct, 1e-9)
    doAssert "peak fundamental force 100" in r.note and "peak force (with harmonics)" in r.note,
      r.note
    doAssert "points at distortion or decoupling" in r.note
    doAssert "counts harmonics (to the 16th) up to 200.0 Hz" in r.note, r.note

  block phase_limits:
    var spec = good()
    spec.phaseDeg = 8
    let r = judgeOf(spec)
    doAssert r.failing == @[qlAvgPhase], $r.failing
    doAssert near(r.row(qlAvgPhase).measured, 8, 0.3)
    doAssert r.qc.verdict == qvFail and "average phase" in r.qc.line and
        "8°" in r.qc.line,
      r.qc.line
    # a stretch of 25 degrees from 3 to 4 s: a window of its own (the mean 26 the peak), the
    # average about 4.4
    spec = good()
    spec.burstAtS = 3.0
    spec.burstLenS = 1.0
    spec.burstPhaseDeg = 25
    let b = judgeOf(spec)
    doAssert b.failing == @[qlPeakPhase], $b.failing
    let peak = b.row(qlPeakPhase)
    doAssert peak.measured > 22 and peak.measured <= 26.5, "peak phase " & $peak.measured
    doAssert peak.atMs >= 2400 and peak.atMs <= 4000, "worst at " & $peak.atMs
    doAssert near(b.row(qlAvgPhase).measured, 1 + 25 * 1.0 / 7.8, 0.8),
      "average phase " & $b.row(qlAvgPhase).measured
    doAssert "peak phase" in b.qc.line and "at " in b.qc.line and " s" in
        b.qc.line, b.qc.line

  block distortion_limits:
    # A 2nd harmonic of 40 % all along is within the 200 Hz distortion band.
    # (the harmonic makes the waveform's peak high: the peak force limit is off here)
    var noPeak = AnalysisParams()
    noPeak.qc.peakForcePct = NaN
    var spec = good()
    spec.h2 = 0.4
    let r = judgeOf(spec, noPeak, topHz = 200)
    doAssert r.failing == @[qlAvgDistortion], $r.failing
    doAssert near(r.row(qlAvgDistortion).measured, 40, 1)
    doAssert near(r.row(qlPeakDistortion).measured, 40, 1)
    # Typing the sweep's own top keeps the same harmonic limit and average.
    let narrow = judgeOf(spec, noPeak, topHz = 100)
    doAssert narrow.failing == @[qlAvgDistortion], $narrow.failing
    doAssert narrow.row(qlAvgDistortion).measured == r.row(qlAvgDistortion).measured
    # a stretch of 90 %: its window is over the peak limit, the average is not over its own
    spec = good()
    spec.burstAtS = 3.0
    spec.burstLenS = 1.0
    spec.burstH2 = 0.9
    let b = judgeOf(spec, noPeak, topHz = 200)
    doAssert b.failing == @[qlPeakDistortion], $b.failing
    doAssert b.row(qlPeakDistortion).measured > 75 and b.row(
        qlPeakDistortion).measured < 91
    doAssert near(b.row(qlAvgDistortion).measured, (90 * 1.0 + 2 * 6.8) / 7.8, 2.5)

  block force_limits:
    var spec = good()
    spec.amp = 800
    let r = judgeOf(spec)
    doAssert r.failing == @[qlAvgForce], $r.failing
    doAssert near(r.row(qlAvgForce).measured, 80, 1), $r.row(
        qlAvgForce).measured
    doAssert "average force" in r.qc.line and " % < 90 % of target" in r.qc.line, r.qc.line
    spec = good()
    spec.burstAtS = 3.0
    spec.burstLenS = 1.0
    spec.burstGain = 1.6
    let b = judgeOf(spec)
    doAssert b.failing == @[qlPeakForce], $b.failing
    doAssert b.row(qlPeakForce).measured > 155 and b.row(qlPeakForce).measured < 165,
      $b.row(qlPeakForce).measured
    doAssert near(b.row(qlAvgForce).measured, (1000 * 6.8 + 1600 * 1.0) / 7.8 /
        10, 2.5)
    doAssert b.row(qlPeakForce).atMs >= 2400 and b.row(qlPeakForce).atMs <= 4000
    doAssert b.qc.line.startsWith("✗ FAIL: peak force") and
      " % > 120 % of 100 % at " in b.qc.line, b.qc.line
    # the force at its own scale: the same sweep, 100 % = 2000, is 50 % and 80 %: fails the average
    var p = AnalysisParams()
    p.forceHundredPct = 2000
    let half = judgeOf(good(), p)
    doAssert near(half.row(qlAvgForce).measured, 50, 1) and half.failing == @[
        qlAvgForce],
      $half.failing

  block worst_failing_value_is_the_furthest_past_its_limit:
    var spec = good()
    spec.phaseDeg = 8 # 160 % of the 5 degree limit
    spec.amp = 500 # average force 50 %: 180 % of the 90 % bound, the worse
    let r = judgeOf(spec)
    doAssert r.failing.len == 2 and r.qc.rows[r.qc.worst].limit == qlAvgForce, $r.qc.line
    doAssert "(and 1 more)" in r.qc.line, r.qc.line

  block no_force_scale_is_said:
    var p = AnalysisParams()
    let rows = @[good().referenceOf.sweepRow, good().sweepRow]
    var q = p
    q.forceHundredPct = NaN
    let r = vibratorOf(rows, @["R", "GF"], [vsReference: 0, vsGroundForce: 1,
      vsMass: -1,
      vsBaseplate: -1], 1.0, q, -1, 100.0)
    doAssert r.qc.verdict == qvPass, r.qc.line
    for l in [qlAvgForce, qlPeakForce]:
      doAssert r.row(l).status == qsNotJudged and "100 % force" in r.row(l).why,
          r.row(l).why
    doAssert "not judged" in r.qc.line and "100 % force" in r.qc.line, r.qc.line
    doAssert r.qc.forceNote.len > 0

  block limits_off_and_not_judged:
    var p = AnalysisParams()
    p.qc.avgPhaseDeg = NaN
    var spec = good()
    spec.phaseDeg = 8
    let r = judgeOf(spec, p)
    doAssert r.row(qlAvgPhase).status == qsNotJudged and r.row(
        qlAvgPhase).why == "limit off"
    doAssert r.qc.verdict == qvPass, r.qc.line

  block the_window_is_the_one_typed:
    var p = AnalysisParams()
    let w500 = judgeOf(good(), p)
    p.qcWindowMs = 250
    let w250 = judgeOf(good(), p)
    doAssert w500.qc.stats.windowMs == 500 and w250.qc.stats.windowMs == 250
    doAssert w500.qc.stats.windows in 14 .. 16, $w500.qc.stats.windows
    doAssert w250.qc.stats.windows in 29 .. 32, $w250.qc.stats.windows

  block a_cut_trace_is_judged_to_its_end:
    # D3: the GF stops at 5 s of an 8 s reference: its zero-padded rest is no measurement
    var spec = good()
    spec.cutAtS = 5.0
    let r = judgeOf(spec)
    doAssert near(r.row(qlAvgForce).measured, 100, 2), "average force " &
      $r.row(qlAvgForce).measured
    doAssert r.qc.stats.minForce > 0.9 * 1000, "minimum force " &
        $r.qc.stats.minForce
    doAssert r.qc.verdict == qvPass, r.qc.line
    doAssert "judged to the trace's end" in r.note, r.note
    doAssert "the last 3 500 ms of the reference have no data" in r.warning, r.warning

  block force_numbers_keep_four_digits:
    doAssert forceNumber(1e-30) == "1.000e-30" and forceNumber(1e30) == "1.000e+30"
    doAssert forceNumber(0.0012) == "0.001200", forceNumber(0.0012)
    doAssert forceNumber(13202.4) == "13202" and forceNumber(662.93) == "662.9"
    doAssert forceNumber(0) == "0" and forceNumber(NaN) == "–"
    # the table says the same of a force in volts and one in counts
    let volts = judgeOf(SynthSweep(amp: 0.0012, phaseDeg: 1, h2: 0.02),
      AnalysisParams(forceHundredPct: 0.0012))
    var found = false
    for x in volts.table[1 .. ^1]:
      if x[0] == "GF":
        found = true
        doAssert x[7] == "0.001200", "mean force " & x[7]
    doAssert found

  block the_note_says_what_sets_the_judged_part:
    # the judged part is the sweep less its tapers, and the note says so (there is no other
    # judged span: the point limits and their skips are gone)
    let tapers = judgeOf(good())
    doAssert "less its tapers" in tapers.note, tapers.note
    doAssert "judged from " in tapers.note, tapers.note

  block no_false_signal_end_at_2_and_4_ms:
    # D4: the fundamental is measured to 80 % of Nyquist only (200 Hz at 2 ms, 100 Hz at 4 ms)
    for (dt, f1, seconds) in [(2.0, 220.0, 10.0), (4.0, 120.0, 10.0), (1.0,
        100.0, 8.0)]:
      var spec = good()
      (spec.dtMs, spec.f0, spec.f1, spec.seconds) = (dt, 6.0, f1, seconds)
      let r = judgeOf(spec, topHz = f1)
      doAssert "signal ends" notin r.warning,
        $dt & " ms: a false warning: " & r.warning
      if dt > 1:
        doAssert "below 80 % of Nyquist" in r.note, r.note
    # a signal that really stops early still says so
    var spec = good()
    spec.dtMs = 2
    spec.f1 = 220
    spec.seconds = 10
    var row = spec.sweepRow
    for j in 3500 ..< row.len: row[j] = 0
    let rows = @[spec.referenceOf.sweepRow, row]
    let r = vibratorOf(rows, @["R", "GF"], [vsReference: 0, vsGroundForce: 1,
      vsMass: -1,
      vsBaseplate: -1], 2.0, AnalysisParams(forceHundredPct: Hundred), -1, 220.0)
    doAssert "signal ends" in r.warning, "a stopped GF said nothing: " & r.warning

  block the_top_frequency:
    let spec = good()
    # the estimate: the chord fit of the reference, within 2 % of the sweep's 100 Hz
    let own = judgeOf(spec, topHz = NaN)
    doAssert not own.band.typed and not own.band.exact
    doAssert near(own.band.hz, 100, 2), "estimated top " & $own.band.hz
    doAssert near(own.band.suggestedHz, 100, 2) and not own.band.chordHz.isNaN
    # (the chord reads a little under the top, by the rate over the end taper: not a warning)
    doAssert own.band.warning.len == 0, own.band.warning
    var slow = good()
    slow.seconds = 20
    doAssert judgeOf(slow, topHz = 100).band.warning.len == 0
    doAssert judgeOf(slow, topHz = 99).band.warning.len == 0
    # typed
    let typed = judgeOf(spec, topHz = 100)
    doAssert typed.band.typed and typed.band.hz == 100
    # exact, as a generated reference gives it
    let rows = @[spec.referenceOf.sweepRow, spec.sweepRow]
    let exact = vibratorOf(rows, @["R", "GF"], [vsReference: 0,
      vsGroundForce: 1, vsMass: -1,
      vsBaseplate: -1], 1.0, AnalysisParams(forceHundredPct: Hundred), -1, NaN, 100.0)
    doAssert exact.band.exact and exact.band.hz == 100 and not exact.band.typed
    # a typed edge more than 2 % from the largest frequency seen is warned about
    let off = judgeOf(spec, topHz = 150)
    doAssert "does not fit the largest frequency measured" in off.band.warning,
        off.band.warning
    # the note says the distortion is the in-band one
    doAssert "in-band" in own.note and "top frequency" in own.note, own.note

  block stored_reference_is_aligned_to_the_recorded_one:
    # D1: the recorded reference and the force begin 115 ms into the record; the stored
    # reference is the sweep from its own start
    var late = good()
    late.delayMs = 115
    let stored = good().referenceOf.sweepRow
    let recorded = late.referenceOf.sweepRow
    let al = alignStored(recorded, stored, 1.0)
    doAssert al.found and near(al.shiftMs, 115, 1), "shift " & $al.shiftMs
    doAssert al.words == "the project's reference aligned to the recorded reference: +115 ms",
      al.words
    # the other way: the recorded reference starts before the stored one's start
    let before = alignStored(stored, late.referenceOf.sweepRow, 1.0)
    doAssert before.found and near(before.shiftMs, -115, 1), "shift " &
        $before.shiftMs
    let moved = stored.placedWhole(int(round(al.shiftMs)))
    doAssert moved.len == stored.len + 115 and moved[114] == 0 and moved[115] ==
        stored[0]
    # aligned: the recorded reference measures 0 degrees to it (mean |phase| of Ref (recorded)),
    # the force the 1 degree put in; unaligned, about 90
    let gf = late.sweepRow
    func recordedPhase(r: AnalysisResult): float64 =
      for x in r.table[1 .. ^1]:
        if x[0] == RecordedRef: return parseFloat(x[3])
      NaN
    proc measured(ref0: seq[float32]): AnalysisResult =
      vibratorOf(@[recorded, gf, ref0], @["R", "GF", "stored"], [vsReference: 2,
        vsGroundForce: 1, vsMass: -1, vsBaseplate: -1], 1.0,
        AnalysisParams(forceHundredPct: Hundred), 0, 100.0)
    let aligned = measured(moved)
    doAssert aligned.problem == "", aligned.problem
    doAssert recordedPhase(aligned) < 1, "aligned recorded phase " &
        $recordedPhase(aligned)
    doAssert aligned.qc.verdict == qvPass, aligned.qc.line
    let unaligned = measured(stored)
    doAssert recordedPhase(unaligned) > 45, "unaligned recorded phase " &
      $recordedPhase(unaligned)
    # no clear peak (noise against a sweep): not aligned, said
    var noise = newSeq[float32](stored.len)
    var seed = 12345'u32
    for v in noise.mitems:
      seed = seed * 1664525'u32 + 1013904223'u32
      v = float32(int(seed shr 8) mod 2000 - 1000)
    let none = alignStored(noise, stored, 1.0)
    doAssert not none.found and "taken to start together" in none.words, none.words
    # no recorded reference: the stored one at its own start time
    doAssert stored.startedAt(100, 1.0).len == stored.len + 100
    doAssert startsTogether(0).len > 0 and "start together" in startsTogether(0)
    doAssert "+100 ms" in startsTogether(100), startsTogether(100)

proc fourRows(gf, m, b: SynthSweep; p: AnalysisParams; topHz = 100.0): AnalysisResult =
  ## Ref, GF, M and B with the masses 3000 and 1000 kg typed: GF (M, B) = 3000·M + 1000·B.
  let rows = @[gf.referenceOf.sweepRow, gf.sweepRow, m.sweepRow, b.sweepRow]
  var q = p
  (q.reactionMassKg, q.baseplateMassKg) = (3000.0, 1000.0)
  if q.forceHundredPct.isNaN: q.forceHundredPct = Hundred
  if q.forceHundredWeighted.isNaN: q.forceHundredWeighted = Hundred
  result = vibratorOf(rows, @["R", "GF", "M", "B"], [vsReference: 0, vsGroundForce: 1,
    vsMass: 2, vsBaseplate: 3], gf.dtMs, q, -1, topHz)
  doAssert result.problem == "", result.problem

proc madeCell(r: AnalysisResult): string =
  ## The Polarity cell of the made ground force's row of the table.
  for row in r.table:
    if row[0] == "GF (M, B)": result = row[2]

proc massesFor(phaseDeg: float64): (SynthSweep, SynthSweep)

proc oneAccelerometerReversed() =
  # The baseplate's accelerometer wired the other way round: B reads in phase with M, and the
  # force the two make is 3000·1 + 1000·2, five times the 1000 it is.
  # Seen to fail: with B's polarity taken from M's (`unit.polarity[vsBaseplate] = m`), "B
  # reversed alone must give the force back"; with the made force's cell from the library's
  # set alone, it said "as recorded".
  var (m, b) = massesFor(1)
  b.phaseDeg -= 180
  var p = AnalysisParams()
  p.roles.judge = joWeighted
  let wired = fourRows(good(), m, b, p)
  doAssert wired.qc.stats.avgForcePct > 400, $wired.qc.stats.avgForcePct
  doAssert wired.oneReversed == "" and wired.madeCell == "as recorded"
  p.roles.baseplatePolarity = poReversed
  let fixed = fourRows(good(), m, b, p)
  doAssert near(fixed.qc.stats.avgForcePct, 100, 1.5),
    "B reversed alone must give the force back: " & $fixed.qc.stats.avgForcePct
  doAssert fixed.oneReversed == "B reversed" and fixed.madeCell == "B reversed",
    "a force made with B reversed alone must say so: " & fixed.madeCell
  doAssert "B reversed for the analysis, alone" in fixed.note, fixed.note
  for row in fixed.table:
    if row[0] == "M": doAssert row[2] == "as recorded", $row
    if row[0] == "B": doAssert row[2] == "reversed", $row
  # M alone on the same record: the same force, the other way up
  (p.roles.massPolarity, p.roles.baseplatePolarity) = (poReversed, poAsRecorded)
  let other = fourRows(good(), m, b, p)
  doAssert near(other.qc.stats.avgForcePct, 100, 1.5) and other.oneReversed == "M reversed" and
    other.madeCell == "M reversed", other.madeCell
  # both: what the one polarity M and B had did, in the same words
  p.roles.baseplatePolarity = poReversed
  let both = fourRows(good(), m, b, p)
  doAssert both.oneReversed == "" and both.madeCell == "reversed" and
    "for the analysis, alone" notin both.note, both.note
  doAssert both.qc.stats.avgForcePct == wired.qc.stats.avgForcePct
  # With B missing, the library lists only M as reversed even for the shared choice.
  let gf = good()
  let partial = vibratorOf(@[gf.referenceOf.sweepRow, gf.sweepRow, m.sweepRow],
    @["R", "GF", "M"], [vsReference: 0, vsGroundForce: 1, vsMass: 2, vsBaseplate: -1],
    gf.dtMs, p, -1, 100.0)
  doAssert partial.problem == "", partial.problem
  doAssert partial.oneReversed == "" and "for the analysis, alone" notin partial.note,
    "both reversed was reported as M alone when B was missing"
  # Automatic is the pair's: B's own polarity waits, and is not one accelerometer reversed
  p.roles.massPolarity = poAutomatic
  let auto = fourRows(good(), m, b, p)
  p.roles.baseplatePolarity = poAsRecorded
  let plain = fourRows(good(), m, b, p)
  doAssert auto.oneReversed == "" and auto.table == plain.table and auto.note == plain.note,
    "Automatic took B's own polarity: " & auto.note
  # Automatic in B's field alone is as recorded
  (p.roles.massPolarity, p.roles.baseplatePolarity) = (poAsRecorded, poAutomatic)
  let alone = fourRows(good(), m, b, p)
  doAssert alone.table == wired.table and alone.note == wired.note, alone.note

proc massesFor(phaseDeg: float64): (SynthSweep, SynthSweep) =
  ## M of amplitude 1 and B of amplitude 2 against it: 3000·1 − 1000·2 = 1000 at `phaseDeg`.
  var m = good()
  (m.amp, m.phaseDeg, m.h2) = (1.0, phaseDeg, 0.0)
  var b = m
  (b.amp, b.phaseDeg) = (2.0, phaseDeg + 180)
  (m, b)

proc judgeChoice() =
  block the_judged_ground_force_is_named_and_chosen:
    # the recorded GF and the sum of M and B with the typed masses agree: no warning, the
    # recorded GF judged, named in the line; the choice moves the verdict to the other
    let (m, b) = massesFor(1)
    var p = AnalysisParams()
    let r = fourRows(good(), m, b, p)
    doAssert r.bothSignals and r.judged == "GF" and r.judgeWarning.len == 0, r.judgeWarning
    doAssert r.qc.line.startsWith("✓ PASS on GF as recorded:"), r.qc.line
    p.roles.judge = joWeighted
    let w = fourRows(good(), m, b, p)
    doAssert w.judged == "GF (M, B)" and w.qc.line.startsWith("✓ PASS on GF from M and B:"),
      w.qc.line
    doAssert near(w.qc.stats.avgPhaseDeg, 1, 0.3), $w.qc.stats.avgPhaseDeg
    doAssert near(w.qc.stats.avgForcePct, 100, 1.5), $w.qc.stats.avgForcePct
    # a recorded GF that does not match the masses: one warning, the default kept
    let (m2, b2) = massesFor(40)
    let off = fourRows(good(), m2, b2, AnalysisParams())
    doAssert off.judged == "GF" and off.qc.verdict == qvPass, off.qc.line
    doAssert "the recorded GF does not match M and B with the typed masses (" in
      off.judgeWarning and "or judge GF from M and B" in off.judgeWarning, off.judgeWarning
    doAssert "phase differs by up to 39 degrees" in off.judgeWarning or
      "phase differs by up to 40 degrees" in off.judgeWarning, off.judgeWarning
    # chosen by the user: judged on the sum, no warning
    var q = AnalysisParams()
    q.roles.judge = joWeighted
    let chosen = fourRows(good(), m2, b2, q)
    doAssert chosen.judgeWarning.len == 0 and chosen.judged == "GF (M, B)"
    doAssert near(chosen.qc.stats.avgPhaseDeg, 40, 0.5), $chosen.qc.stats.avgPhaseDeg
    # a phase that swings either way (+15 degrees for a second against a flat sum) is a
    # mismatch by window though the averages agree; a constant gain offset alone is none
    var swing = good()
    swing.burstAtS = 3.0
    swing.burstLenS = 1.0
    swing.burstPhaseDeg = 15
    let sw = fourRows(swing, m, b, AnalysisParams())
    doAssert "phase differs by up to" in sw.judgeWarning, "no warning: " & sw.judgeWarning
    var half = good()
    half.amp = 500 # the sum is 1000: a factor of two everywhere
    let gain = fourRows(half, m, b, AnalysisParams())
    doAssert gain.judgeWarning.len == 0, gain.judgeWarning
    # one ground force only: no choice, no name in the line
    let single = judgeOf(good())
    doAssert not single.bothSignals and single.qc.line.startsWith("✓ PASS:")

proc fullScalePerSignal() =
  block each_judged_signal_has_its_own_full_scale:
    let (m, b) = massesFor(1)
    # only the recorded GF's full scale typed: judging GF (M, B) leaves the force rows not
    # judged (not 2000 % of a number in another unit)
    let rows = @[good().referenceOf.sweepRow, good().sweepRow, m.sweepRow, b.sweepRow]
    var p = AnalysisParams(reactionMassKg: 3000, baseplateMassKg: 1000, forceHundredPct: 500)
    p.roles.judge = joWeighted
    let at = [vsReference: 0, vsGroundForce: 1, vsMass: 2, vsBaseplate: 3]
    let none = vibratorOf(rows, @["R", "GF", "M", "B"], at, 1.0, p, -1, 100.0)
    doAssert none.judged == "GF (M, B)"
    for l in [qlAvgForce, qlPeakForce]:
      doAssert none.row(l).status == qsNotJudged, $l & ": " & $none.row(l).measured
    # its own typed: judged on it; the recorded GF's 500 is used when that is judged
    p.forceHundredWeighted = 1000
    let weighted = vibratorOf(rows, @["R", "GF", "M", "B"], at, 1.0, p, -1, 100.0)
    doAssert near(weighted.row(qlAvgForce).measured, 100, 1.5), $weighted.row(qlAvgForce).measured
    p.roles.judge = joRecorded
    let recorded = vibratorOf(rows, @["R", "GF", "M", "B"], at, 1.0, p, -1, 100.0)
    doAssert near(recorded.row(qlAvgForce).measured, 200, 3), $recorded.row(qlAvgForce).measured

proc hundredForceUnits() =
  let spec = good()
  let rows = @[spec.referenceOf.sweepRow, spec.sweepRow]
  let at = [vsReference: 0, vsGroundForce: 1, vsMass: -1, vsBaseplate: -1]
  var st = initAppState()
  defer: st.shutdown()
  var cfg = st.settings
  block the_force_finding_names_the_display_unit:
    let p = AnalysisParams(forceHundredPct: Hundred, forceHundredUnit: "counts")
    # A force typed on an unscaled .dat follows the window to a scaled .vib.
    let sig = SignatureAsk(given: true, gfToN: 0.5)
    let r = vibratorOf(rows, ["R", "GF"], at, spec.dtMs, p, topHz = 100.0,
      forceNote = "computed ground force", sig = sig)
    let w = AnalysisWindow(result: r)
    for (units, name) in [(usImperial, "lbf"), (usMetric, "N")]:
      cfg.units = units
      st.apply(Command(kind: ckSettings, settings: cfg))
      let findings = st.vibFindingLines(w, -1, FleetWeights())
      doAssert findings == @["typed in counts; the axis is now in " & name & ": type it again"],
        $findings
  block a_raw_axis_keeps_its_own_unit:
    let p = AnalysisParams(forceHundredPct: Hundred, forceHundredUnit: "N")
    cfg.units = usImperial
    st.apply(Command(kind: ckSettings, settings: cfg))
    for (isDat, name) in [(true, "counts"), (false, "pound-counts")]:
      let r = vibratorOf(rows, ["R", "GF"], at, spec.dtMs, p, topHz = 100.0,
        forceNote = "recorded ground force", sig = SignatureAsk(given: true, isDat: isDat))
      let findings = st.vibFindingLines(AnalysisWindow(result: r), -1, FleetWeights())
      doAssert findings == @["typed in N; the axis is now in " & name & ": type it again"],
        $findings

proc targetForce() =
  block the_target_force_is_the_drive_level:
    # a 60 % drive: full scale 1000 typed, target 60, the amplitude 600: the average force is
    # 100 % of the target
    var spec = good()
    spec.amp = 600
    var p = AnalysisParams()
    p.targetPct = 60
    let r = judgeOf(spec, p)
    doAssert r.failing.len == 0, r.qc.line
    doAssert near(r.row(qlAvgForce).measured, 100, 1.5), $r.row(qlAvgForce).measured
    doAssert near(r.row(qlPeakForce).measured, 60, 1.5), $r.row(qlPeakForce).measured
    doAssert "of target" in r.row(qlAvgForce).boundText and
      "of 100 %" in r.row(qlPeakForce).boundText
    # with the target at 100 the same sweep is 60 % of it
    p.targetPct = 100
    doAssert judgeOf(spec, p).failing == @[qlAvgForce]
    # a peak of 125 % of full scale fails the peak whatever the target
    spec.burstAtS = 3.0
    spec.burstLenS = 1.0
    spec.burstGain = 2.1
    p.targetPct = 60
    let hi = judgeOf(spec, p)
    doAssert hi.failing == @[qlPeakForce], $hi.failing
    doAssert hi.row(qlPeakForce).measured > 120 and hi.row(qlPeakForce).measured < 135,
      $hi.row(qlPeakForce).measured

proc bandWarnings() =
  block the_top_frequency_warning_fits_the_sweeps_it_sees:
    # a correct top never warns, whatever the sweep: the chord reads under the top by the
    # rate over the end taper; a top 10 % low or 10 % high does
    for (f0, f1, seconds, taper, dt) in [(6.0, 220.0, 12.0, 0.2, 1.0), (10.0, 100.0, 8.0, 0.1, 1.0),
        (8.0, 80.0, 8.0, 0.1, 1.0), (2.0, 96.0, 30.0, 0.5, 1.0), (1.0, 300.0, 10.0, 0.1, 1.0),
        (220.0, 6.0, 12.0, 0.2, 1.0)]:
      var spec = good()
      (spec.f0, spec.f1, spec.seconds, spec.taperS, spec.dtMs) = (f0, f1, seconds, taper, dt)
      let top = max(f0, f1)
      let tag = $f0 & "-" & $f1 & " Hz in " & $seconds & " s"
      doAssert judgeOf(spec, topHz = top).band.warning.len == 0, tag & ": " &
        judgeOf(spec, topHz = top).band.warning
      doAssert judgeOf(spec, topHz = 0.9 * top).band.warning.len > 0, tag & ": 10 % low"
      doAssert judgeOf(spec, topHz = 1.1 * top).band.warning.len > 0, tag & ": 10 % high"

proc downSweepBand() =
  block a_down_sweeps_top_is_at_its_start:
    for (taper, expo, seconds) in [(0.5, false, 12.0), (1.0, false, 12.0), (0.5, true, 12.0)]:
      var spec = good()
      (spec.f0, spec.f1, spec.seconds, spec.taperS, spec.expo) = (220.0, 6.0, seconds, taper,
        expo)
      let tag = "220-6 Hz " & (if expo: "exponential" else: "linear") & ", taper " & $taper
      doAssert judgeOf(spec, topHz = 220).band.warning.len == 0, tag & ": " &
        judgeOf(spec, topHz = 220).band.warning
      # (an exponential sweep's chord reads 14 % under its top: the rate over the taper is
      # large, so only a top further off than that can be told wrong)
      let (low, high) = if expo: (0.8, 1.15) else: (0.9, 1.1)
      doAssert judgeOf(spec, topHz = 220 * low).band.warning.len > 0, tag & ": too low"
      doAssert judgeOf(spec, topHz = 220 * high).band.warning.len > 0, tag & ": too high"

proc topFromTheReference() =
  block with_no_top_typed_the_reference_gives_its_own:
    # the top frequency comes from the reference's frequency track alone (a line to the sweep's
    # end, in f or in ln f, rounded to a whole hertz within 0.5 % of one): the designed top
    # comes back, up or down, linear or exponential, and is the same for every record; a
    # typed one still wins
    # Seen to fail: with the library's own estimate (220.4 Hz on a linear 6-220 Hz sweep with
    # tapers), "6.0-220.0 Hz ... 220.4".
    for (f0, f1, seconds, taper, expo) in [(6.0, 220.0, 12.0, 0.2, false),
        (6.0, 220.0, 12.0, 0.5, false), (220.0, 6.0, 12.0, 0.5, false),
        (8.0, 80.0, 8.0, 0.1, false), (6.0, 220.0, 12.0, 0.5, true)]:
      var spec = good()
      (spec.f0, spec.f1, spec.seconds, spec.taperS, spec.expo) = (f0, f1, seconds, taper, expo)
      let tag = $f0 & "-" & $f1 & " Hz, taper " & $taper & (if expo: ", exponential" else: "")
      let r = judgeOf(spec, topHz = NaN)
      let top = max(f0, f1)
      doAssert r.band.hz == top and r.band.suggestedHz == top and not r.band.typed and
        not r.band.exact, tag & ": the band is " & $r.band.hz & " (" & $r.band.suggestedHz & ")"
      let again = judgeOf(spec, topHz = NaN)
      doAssert again.band.hz == r.band.hz, tag & ": not the same twice"
      doAssert judgeOf(spec, topHz = 150).band.hz == 150, tag & ": a typed top is not used"

proc noisyBandOf(spec: SynthSweep; noise: float64; spikeAtMs = -1.0): float64 =
  ## The band the reference's own track gives with no top typed, for a reference with
  ## pseudo-random noise of standard deviation `noise` (of the sweep's amplitude 1) all over
  ## the record, and a spike of 0.1 at `spikeAtMs` (when not negative).
  var x = spec.referenceOf.sweepRow
  var seed = 12345'u32
  func next(s: var uint32): float64 =
    s = s * 1664525'u32 + 1013904223'u32
    float64(s shr 8) / 16777216.0
  for j in 0 ..< x.len:
    var g = -6.0
    for k in 0 ..< 12: g += seed.next
    x[j] += float32(noise * g)
  if spikeAtMs >= 0: x[int(spikeAtMs / spec.dtMs)] += 0.1
  let r = vibratorOf(@[x, x], @["R", "GF"], [vsReference: 0, vsGroundForce: 1, vsMass: -1,
    vsBaseplate: -1], spec.dtMs, AnalysisParams(forceHundredPct: 1.0), -1, NaN)
  doAssert r.problem == "", r.problem
  r.band.hz

proc topInNoise() =
  block noise_or_a_spike_outside_the_sweep_does_not_stretch_its_end_taper:
    # Seen to fail: with the extrapolation to the last sample above -40 dB anywhere, a
    # 120 Hz sweep with listen-time noise read 130 Hz, a 220 Hz one 277 Hz, a spike 1.5 s
    # after the sweep 249 Hz, a down sweep with noise before it 130 Hz.
    var up = SynthSweep(f0: 6, f1: 120, seconds: 12, dtMs: 2, taperS: 0.3, tailS: 3)
    doAssert near(noisyBandOf(up, 0.007), 120, 0.5), "120 Hz: " & $noisyBandOf(up, 0.007)
    var high = SynthSweep(f0: 6, f1: 220, seconds: 12, dtMs: 1, taperS: 0.3, tailS: 3)
    doAssert near(noisyBandOf(high, 0.007), 220, 0.5), "220 Hz: " & $noisyBandOf(high, 0.007)
    doAssert near(noisyBandOf(high, 0.0, 13500), 220, 0.5), "spike: " & $noisyBandOf(high, 0.0, 13500)
    var down = SynthSweep(f0: 120, f1: 6, seconds: 12, dtMs: 2, taperS: 0.3, delayMs: 1000,
      tailS: 0)
    doAssert near(noisyBandOf(down, 0.007), 120, 0.5), "down: " & $noisyBandOf(down, 0.007)

    # a clean sweep's end is the reference's own: the top reads as designed (Seen to fail: with
    # the end taken 5 to 8 ms short, these read 149, 149, 199, 99, 99 and 79.5)
    for (f0, f1, seconds, expo, want) in [(5.0, 150.0, 8.0, true, 150.0),
        (150.0, 5.0, 8.0, true, 150.0), (3.0, 200.0, 6.0, true, 200.0),
        (2.0, 100.0, 4.0, true, 100.0), (6.0, 100.0, 0.5, false, 100.0),
        (8.0, 79.6, 8.0, false, 79.6)]:
      var spec = SynthSweep(f0: f0, f1: f1, seconds: seconds, dtMs: 1, taperS: seconds / 10,
        expo: expo)
      # (a sweep of half a second is read to a hundredth, not a thousandth, of its top)
      doAssert near(noisyBandOf(spec, 0.0), want, if seconds < 1: 1.1 else: 0.05),
        $f0 & "-" & $f1 & " Hz: " & $noisyBandOf(spec, 0.0)

proc failingStretchStaysInTheJudgedPart() =
  block the_failing_window_is_not_painted_over_the_taper:
    # Seen to fail: with the whole last window painted, the error-colour curve had points past
    # the judged part's end (7 900 ms) in the taper.
    var spec = good()
    (spec.burstAtS, spec.burstLenS, spec.burstPhaseDeg) = (7.0, 0.8, 30.0)
    let r = judgeOf(spec)
    var painted = 0
    for plot in r.plots:
      for c in plot.curves:
        if c.style == csFail:
          for m in 0 ..< c.ys.len:
            if not c.ys[m].isNaN:
              inc painted
              doAssert plot.xs[m] >= 100 and plot.xs[m] <= 7900, plot.title & ": painted at " &
                $plot.xs[m]
    doAssert painted > 0, "no failing stretch drawn"

proc bandWarningOnCleanSweeps() =
  block clean_sweeps_raise_no_false_top_frequency_warning:
    for (f0, f1, dt) in [(8.0, 110.0, 2.0), (8.0, 110.0, 4.0), (110.0, 8.0, 2.0)]:
      for taper in [0.1, 0.5]:
        var spec = good()
        (spec.f0, spec.f1, spec.dtMs, spec.taperS) = (f0, f1, dt, taper)
        let r = judgeOf(spec, topHz = max(f0, f1))
        doAssert r.band.warning.len == 0, $f0 & "-" & $f1 & " Hz at " & $dt & " ms, taper " &
          $taper & ": " & r.band.warning

proc fractionalShift() =
  block the_stored_reference_is_placed_to_a_fraction_of_a_sample:
    for (delay, dt) in [(100.3, 1.0), (100.5, 1.0), (145.2, 0.5)]:
      var late = good()
      (late.delayMs, late.dtMs, late.phaseDeg) = (delay, dt, 10.0)
      let recorded = late.referenceOf.sweepRow
      let stored = (block:
        var o = late.referenceOf
        o.delayMs = 0
        o.sweepRow)
      let al = alignStored(recorded, stored, dt)
      doAssert al.found and near(al.shiftMs, delay, 0.2), $delay & ": shift " & $al.shiftMs
      let moved = placedSinc(stored, al.shiftMs, dt)
      let r = vibratorOf(@[recorded, late.sweepRow, moved], @["R", "GF", "stored"],
        [vsReference: 2, vsGroundForce: 1, vsMass: -1, vsBaseplate: -1], dt,
        AnalysisParams(forceHundredPct: Hundred), 0, 100.0)
      doAssert r.problem == "", r.problem
      var recordedPhase, gfPhase = NaN
      for x in r.table[1 .. ^1]:
        if x[0] == RecordedRef: recordedPhase = parseFloat(x[3])
        if x[0] == "GF": gfPhase = parseFloat(x[3])
      doAssert recordedPhase < 0.5, $delay & " ms at " & $dt & ": recorded " & $recordedPhase
      doAssert near(gfPhase, 10, 0.5), $delay & " ms at " & $dt & ": GF " & $gfPhase

proc zeroPhaseIsClearOfTheBorder() =
  block a_trace_against_itself_is_a_line_at_zero_above_the_floor:
    let x = good().sweepRow
    let e = envelopeOf(x, "t", 1.0, 0.0, AnalysisParams(phaseShow: psAbsolute), x, "itself")
    doAssert e.problem == "", e.problem
    var found = false
    for plot in e.plots:
      if plot.title == "Phase against the reference":
        found = true
        doAssert plot.yLo < 0 and plot.yLo > -10, "floor " & $plot.yLo
    doAssert found

proc verdictWords() =
  block a_value_that_reads_as_its_limit_shows_two_decimals:
    let s = WindowSummary(windows: 3, meanAbsPhaseDeg: 5.04, maxAbsPhaseDeg: 5.04,
      maxAbsPhaseAtMs: 1000, meanThdPct: 1, maxThdPct: 1, meanForce: 1000, minForce: 1000,
      maxPeak: 1000)
    let r = judge(s, 500, QcLimits(), 1000)
    doAssert "5.04° > 5°" in r.line, r.line
    # a value that rounds to its limit however long it is cut shows its digits
    let tiny = judge(WindowSummary(windows: 3, meanAbsPhaseDeg: 5.0001, maxAbsPhaseDeg: 5.0001,
      maxAbsPhaseAtMs: 1000, meanThdPct: 1, maxThdPct: 1, meanForce: 1000, minForce: 1000,
      maxPeak: 1000), 500, QcLimits(), 1000)
    doAssert "5.0001° > 5°" in tiny.line, tiny.line
    let low = judge(WindowSummary(windows: 3, meanAbsPhaseDeg: 1, maxAbsPhaseDeg: 1,
      maxAbsPhaseAtMs: 1000, meanThdPct: 1, maxThdPct: 1, meanForce: 899.99, minForce: 899.99,
      maxPeak: 1000), 500, QcLimits(), 1000)
    doAssert "89.999 % < 90 %" in low.line, low.line

proc plotsShowWhatIsJudged() =
  block the_phase_plot_holds_the_judged_signal:
    # the judged signal's curve alone (no limit lines, no window means), the axis fitted to it;
    # with Details the others too, B off the scale and said so
    var spec = good()
    spec.phaseDeg = 2
    var m = good()
    (m.amp, m.phaseDeg) = (1.0, 10.0)
    var b = m
    b.phaseDeg = -170
    let r = fourRows(spec, m, b, AnalysisParams(phaseShow: psAbsolute))
    let phase = r.plots[0]
    # (the floor is a little under 0: a line at 0 is not on the plot's border)
    doAssert phase.yLo < 0 and phase.yLo > -3 and phase.yHi >= 13 and phase.yHi < 40,
      $[phase.yLo, phase.yHi]
    var names: seq[string] = @[]
    for c in phase.curves: names.add c.name
    doAssert names == @["GF " & AgainstFile], $names
    var dist: seq[string] = @[]
    for c in r.plots[^1].curves: dist.add c.name
    doAssert dist == @["GF THD"], $dist
    var detailed = AnalysisParams(details: true, phaseShow: psAbsolute)
    let all = fourRows(spec, m, b, detailed)
    names = @[]
    for c in all.plots[0].curves: names.add c.name
    doAssert "GF as recorded " & AgainstFile in names and "M" in names and "B" in names and
        "B off scale" in names,
      $names
    for c in all.plots[0].curves: doAssert c.style != csLimit, c.name

func planSweep(seconds = 10.0; f1 = 80.0; tailS = 0.001; delayMs = 0.0; f0 = 8.0;
    taperS = 0.1): SynthSweep =
  ## The file's sweep for the plan tests: `f0` (8) to `f1` Hz in `seconds`, the ground force 1°
  ## off its own pilot.
  SynthSweep(f0: f0, f1: f1, seconds: seconds, tailS: tailS, delayMs: delayMs, amp: 1000,
    phaseDeg: 1, h2: 0.02, taperS: taperS)

proc againstPlan(file: SynthSweep; stored: seq[float32]; p = AnalysisParams();
    pilot: seq[float32] = @[]; aux = false): AnalysisResult =
  ## The file's ground force against the stored reference `stored` as the window reads it:
  ## the stored samples aligned to the file's recorded reference (`pilot`, else the file's own
  ## reference), that pilot judged against them.
  let recorded = if pilot.len > 0: pilot else: file.referenceOf.sweepRow
  let al = alignStored(recorded, stored, file.dtMs)
  let lined = delayMeasured(al)
  let placed = if lined: placedSinc(stored, al.shiftMs, file.dtMs) else: stored
  var q = p
  if q.forceHundredPct.isNaN: q.forceHundredPct = Hundred
  result = vibratorOf(@[recorded, file.sweepRow, placed], @["R", "GF", "stored"],
    [vsReference: 2, vsGroundForce: 1, vsMass: -1, vsBaseplate: -1], file.dtMs, q, 0, 80.0,
    plan = PlanAsk(stored: true, shiftMs: (if lined: al.shiftMs else: NaN),
      storedRow: stored, aux: aux))
  doAssert result.problem == "", result.problem

proc shownWords(r: AnalysisResult): string =
  ## Every sentence the vibrator window shows for `r`: the verdict, the limits table, the
  ## notes, the table of signals and the names of the plots and their lines.
  result = [r.problem, r.note, r.warning, r.judgeWarning, r.qc.line, r.qc.lengthWords,
    r.qc.plan.sweep, r.qc.forceLine].join("\n")
  for row in tableOf(r.qc): result.add "\n" & row.join("|")
  for row in r.table: result.add "\n" & row.join("|")
  for p in r.plots:
    result.add "\n" & p.title
    for c in p.curves: result.add "\n" & c.name
  result = result.toLowerAscii

proc noisy(x: seq[float32]; share: float64; seed: int64): seq[float32] =
  ## `x` with uniform noise of `share` of its peak (1) added, from `seed`.
  var g = initRand(seed)
  result = x
  for v in result.mitems: v += float32(share * (g.rand(2.0) - 1.0))

func curveOf(r: AnalysisResult; plot: int; name: string): seq[float64] =
  for c in r.plots[plot].curves:
    if c.name == name: return c.ys
  doAssert false, "no curve " & name & " in " & r.plots[plot].title & ": " &
    $r.plots[plot].curves.len

func meanAbs(r: AnalysisResult; ys: seq[float64]): float64 =
  ## The mean |value| of `ys` over the judged part (not dimmed).
  var (sum, n) = (0.0, 0)
  let p = r.plots[0]
  for m in 0 ..< min(p.xs.len, ys.len):
    var dim = false
    for d in p.dimmed:
      if p.xs[m] >= d.a and p.xs[m] <= d.b: dim = true
    if not dim and not ys[m].isNaN:
      sum += abs(ys[m])
      inc n
  if n == 0: NaN else: sum / float64(n)

proc unmatchedWindow(r: AnalysisResult) =
  ## A lineup miss: one sentence, no rows, no numbers against the project's reference.
  doAssert r.qc.verdict == qvFail and r.qc.plan.verdict == qvFail, r.qc.line
  doAssert r.qc.line == "✗ FAIL: " & Unmatched, r.qc.line
  doAssert r.qc.plan.sweep == Unmatched, r.qc.plan.sweep
  doAssert r.qc.plan.delayFails and not r.qc.plan.sweepFails and r.qc.plan.compared
  doAssert r.qc.plan.shiftMs.isNaN
  doAssert r.qc.rows.len == 0 and r.qc.plan.rows.len == 0 and r.qc.plan.fileRows.len == 0,
    $r.qc.rows.len
  doAssert r.qc.lengthWords.len == 0 and r.qc.recordedPct.isNaN, r.qc.lengthWords
  doAssert "the last" notin r.qc.line and "lie past" notin r.qc.line, r.qc.line
  doAssert "average phase" notin r.qc.line and "peak force" notin r.qc.line, r.qc.line
  doAssert "judged from" notin r.note and "verdict: windows" notin r.note and
    "peak force" notin r.note, r.note
  let table = tableOf(r.qc)
  doAssert table.len == 2 and table[1][2] == "" and table[1][3] == "", $table
  doAssert r.plots.len > 0
  for plot in r.plots:
    for c in plot.curves:
      doAssert AgainstStored notin c.name and c.name != StoredRefName, c.name
  for i in 1 ..< r.table.len:
    for c in 3 ..< r.table[i].len:
      doAssert r.table[i][c] == "—", r.table[i][c]
  for row in r.controller:
    doAssert row.viewseg == "—", row.viewseg

proc againstThePlan() =
  ## The vibrator window answers whether the vibrator did what it should (the project's
  ## stored reference, the plan), not only what its recorded reference said.
  ## Seen to fail: with the recorded reference never judged, "a longer planned sweep fails" read
  ## "✗ FAIL: average phase ..." with no word on the pilot; with the plan's verdict not
  ## applied (`withBasis` keeping the ground force's), "another end frequency" passed the pilot;
  ## with the listen-time test left out, the listen tail warned "the last 2 000 ms of the
  ## reference have no data"; with `recordedPct` not read, "traces shorter than the sweep"
  ## read a clean "✓ PASS"; with the file's reference unit dropped, the phase plot had one line;
  ## with the share taken to the traces' last sample, not the judged part's end, "traces
  ## shorter than the sweep" read 80 % (8 s of 10) where 7.95 s was judged; with every gap
  ## in tenths of a second, "a short gap is said in ms" read "the last 0.0 s"; a pilot of
  ## opposite polarity read "the two are the same sweep ... but not in step: they start
  ## together and still differ in phase".
  block same_sweep_longer_listen_tail_fails_the_count:
    ## 12 001 samples stored, the same 10 s sweep and 2 s of listen time: the length is the
    ## reference's, so the count fails. The ground-force note still says only listen time
    ## was past the traces.
    ## Seen to fail: the same-sweep row passed, the listen tail not counted.
    let file = planSweep()
    let stored = planSweep(tailS = 2.001).referenceOf.sweepRow
    doAssert stored.len == 12001 and file.sweepRow.len == 10001
    let r = againstPlan(file, stored)
    doAssert r.qc.verdict == qvFail, r.qc.line
    doAssert r.qc.plan.compared and r.qc.plan.verdict == qvFail and not r.qc.plan.sameSweep,
      r.qc.plan.sweep
    doAssert "ends before it" in r.qc.plan.sweep and "12 001" in r.qc.plan.sweep and
      "10 001" in r.qc.plan.sweep, r.qc.plan.sweep
    doAssert "part recorded" notin r.qc.line and OwnPilotWords notin r.qc.line, r.qc.line
    doAssert r.qc.line.startsWith("✗ FAIL"), r.qc.line
    doAssert "have no data" notin r.warning, r.warning
    doAssert "only by time after its sweep" in r.note, r.note
    # both phase lines lie together (the file's reference and the stored one are the same)
    let mine = r.curveOf(0, "GF " & AgainstFile)
    let theirs = r.curveOf(0, "GF " & AgainstStored)
    doAssert abs(r.meanAbs(mine) - r.meanAbs(theirs)) < 0.3,
      $(r.meanAbs(mine), r.meanAbs(theirs))
    doAssert r.qc.plan.fileRows.len == 2 and r.qc.plan.fileRows[0].status == qsPass
  block a_longer_planned_sweep_fails:
    # 12 s plan, 10 s file: the two do not line up, so the record fails in one sentence.
    # Nothing is computed against the project's reference.
    let r = againstPlan(planSweep(), planSweep(seconds = 12).referenceOf.sweepRow)
    unmatchedWindow(r)
    doAssert "12 001" notin r.qc.line and "10 001" notin r.qc.line, r.qc.line
  block another_end_frequency:
    # was: a pass when the ends agreed within 0.5 Hz; an end 20 Hz off now fails the
    # sample compare, and the old frequency sentence is kept after the difference
    let r = againstPlan(planSweep(), planSweep(f1 = 60).referenceOf.sweepRow)
    doAssert r.qc.plan.verdict == qvFail and r.qc.verdict == qvFail, r.qc.line
    doAssert r.qc.plan.sweep == Unmatched, r.qc.plan.sweep
    doAssert "8-60" notin r.qc.plan.sweep and "8-80" notin r.qc.line, r.qc.line
    doAssert r.qc.plan.delayFails and not r.qc.plan.sweepFails, r.qc.line
    doAssert tableOf(r.qc)[^1] == @["✗", PlanRowPrefix & SameSweepLimit, "", "", ""],
      $tableOf(r.qc)[^1]
  block another_start_within_the_alignment_range:
    # the file's sweep begins 500 ms into its record. Lined up, the samples agree, and the
    # delay is 500 samples, over 0, so the row fails on the delay and the verdict leads
    # with it. The phase passes, so the line does not open with "is not the project's
    # reference sweep".
    let r = againstPlan(planSweep(delayMs = 500), planSweep().referenceOf.sweepRow)
    doAssert r.qc.verdict == qvFail and r.qc.plan.verdict == qvFail, r.qc.line
    doAssert r.qc.plan.delayFails and not r.qc.plan.sweepFails and not r.qc.plan.sameSweep,
      r.qc.line
    doAssert near(r.qc.plan.shiftMs, 500, 1), $r.qc.plan.shiftMs
    doAssert r.qc.plan.sweep == "the sweep started 500 ms late; the recorded reference is " &
      "500 ms later than the project's reference; 500 samples at the end are left out; " &
      "the delay is 500 samples (limit 0 samples); after lining up by 500 ms",
      r.qc.plan.sweep
    doAssert r.qc.line.startsWith("✗ FAIL: " & r.qc.plan.sweep), r.qc.line
    doAssert "is not the project's reference sweep" notin r.qc.line, r.qc.line
    var sweepRow: seq[string] = @[]
    for row in tableOf(r.qc):
      if SameSweepLimit in row[1]: sweepRow = row
    doAssert sweepRow == @["✗", PlanRowPrefix & SameSweepLimit, "500 samples",
      "0 samples", ""], $sweepRow
  block another_start_beyond_the_alignment_range:
    # 2 600 ms: past the search. A sidelobe under NoClearMatch is not the delay.
    # Was "1986.1 ms later" from that sidelobe, and before that "not in step".
    let r = againstPlan(planSweep(delayMs = 2600), planSweep().referenceOf.sweepRow)
    doAssert r.qc.plan.verdict == qvFail and r.qc.verdict == qvFail, r.qc.line
    doAssert r.qc.plan.sweep == Unmatched, r.qc.plan.sweep
    doAssert "later" notin r.qc.plan.sweep and "1986" notin r.qc.plan.sweep, r.qc.plan.sweep
    doAssert "alignment looks no further than 2.0 s either way" notin r.qc.line, r.qc.line
  block traces_shorter_than_the_sweep_pass_on_the_part_recorded:
    # the force traces end at 8 s of a 10 s sweep (the pilot and the plan the whole sweep)
    var file = planSweep()
    file.cutAtS = 8
    let r = againstPlan(file, planSweep().referenceOf.sweepRow)
    doAssert r.qc.verdict == qvPass and r.qc.plan.verdict == qvPass, r.qc.line
    # the judged part ends where the last window still lies in the traces (half a 100 ms
    # window before 8 s): 7.95 s of a 10 s sweep
    doAssert near(r.qc.recordedPct, 79.5, 0.2), $r.qc.recordedPct
    doAssert r.qc.line.startsWith("✓ pass on the part recorded (79 % of the reference " &
      "sweep): "), r.qc.line
    doAssert "the last 2.0 s of the project's reference sweep lie past the end of this file's " &
      "traces: not judged" in r.qc.line, r.qc.line
  block a_pilot_of_opposite_polarity_is_said:
    # the recorded reference is the plan's sweep negated and 1 sample later: a finding, said as it
    # is, nothing flipped; the file still fails. Opposite polarity is another sweep, so the
    # measured delay is not said.
    let base = planSweep().referenceOf.sweepRow
    var pilot = base
    for v in pilot.mitems: v = -v
    var late = newSeq[float32](pilot.len)
    sincInto(pilot, late, 0, -1.0)
    let r = againstPlan(planSweep(), base, pilot = late)
    doAssert r.qc.verdict == qvFail and r.qc.plan.verdict == qvFail and r.qc.plan.opposite,
      r.qc.line
    # a reversed pilot is not the same sweep: the delay does not lead, and is not said
    doAssert r.qc.line.startsWith("✗ FAIL: the recorded reference is the project's reference " &
      "sweep with opposite polarity"), r.qc.line
    doAssert "the sweep started" notin r.qc.line, r.qc.line
    doAssert "opposite polarity" in r.qc.line, r.qc.line
    doAssert "ground force " in r.qc.line, r.qc.line
    # Seen to fail: a reversed recorded reference still said "the recorded reference is
    # 1 ms later" and "after lining up". The delay is measured, neither signal flipped, and
    # the row names the opposite polarity only.
    doAssert "opposite polarity" in r.qc.plan.sweep, r.qc.plan.sweep
    doAssert "the recorded reference is" notin r.qc.plan.sweep and
      "the delay is" notin r.qc.plan.sweep and "left out" notin r.qc.plan.sweep and
      "lining up" notin r.qc.line, r.qc.line
    doAssert "not in step" notin r.qc.line and "is not the project's" notin r.qc.line,
      r.qc.line
    doAssert r.qc.plan.rows[ord(qlAvgPhase)].measured > 170, $r.qc.plan.rows[0].measured
    # the limits row still shows the measured difference against the limit.
    # Seen to fail: clearing sweepAs on opposite polarity left (plan: "", pilot: "").
    doAssert r.qc.plan.sweepFails and not r.qc.plan.delayFails and
      r.qc.plan.sweepAs.pilot.len > 0 and
      r.qc.plan.sweepAs.plan.startsWith("≤"), $r.qc.plan.sweepAs
    var sweepRow: seq[string] = @[]
    for row in tableOf(r.qc):
      if SameSweepLimit in row[1]: sweepRow = row
    doAssert sweepRow.len == 5 and sweepRow[0] == "✗" and "%" in sweepRow[2], $sweepRow
  block a_short_gap_is_said_in_ms:
    # the traces end 30 ms before the reference sweep: more than one tracked step (10 ms), so
    # part recorded, said in ms ("0.0 s" before)
    var file = planSweep()
    file.cutAtS = 9.97
    let r = againstPlan(file, planSweep().referenceOf.sweepRow)
    doAssert r.qc.verdict == qvPass and not r.qc.recordedPct.isNaN, r.qc.line
    doAssert " ms of the project's reference sweep lie past the end of this file's traces" in
        r.qc.line,
      r.qc.line
    doAssert "0.0 s" notin r.qc.line, r.qc.line
  block a_gap_under_one_step_is_whole:
    # 5 ms short of the sweep's end: under one tracked step, the whole sweep
    var file = planSweep()
    file.cutAtS = 9.995
    let r = againstPlan(file, planSweep().referenceOf.sweepRow)
    doAssert r.qc.verdict == qvPass and r.qc.recordedPct.isNaN, r.qc.line
    doAssert r.qc.line.startsWith("✓ PASS") and "part recorded" notin r.qc.line, r.qc.line
  block judged_against_the_files_own_pilot:
    let r = judgeOf(good())
    doAssert r.qc.ownPilot and r.qc.line.endsWith("; " & OwnPilotWords), r.qc.line
    doAssert not r.qc.plan.compared and r.qc.plan.rows.len == 0
    var names: seq[string] = @[]
    for c in r.plots[2].curves: names.add c.name
    doAssert names == @[FileRefName, "GF"], $names

proc sweepTolerances() =
  ## `sweepDifference` on both sides of each tolerance: for the length the most of one tracked
  ## step, 1 % of the planned length and 50 ms; for each end the most of one step's change of
  ## frequency, 0.5 Hz and 1 % of the band.
  ## Seen to fail: with `>=` for `>`, a length 100 ms off read as another sweep; with the
  ## floors left out, a length 11 ms off and a start 0.08 Hz off read as another sweep.
  let plan = SweepShape(why: srNone, startHz: 8, endHz: 80, lengthMs: 10000, startStepHz: 0.072,
    endStepHz: 0.072, stepMs: 10)
  block lengths:
    var pilot = plan
    pilot.lengthMs = 10100
    doAssert sweepDifference(plan, pilot).same
    pilot.lengthMs = 10101
    let d = sweepDifference(plan, pilot)
    doAssert not d.same and d.words == "the project's reference sweeps 8-80 Hz in 10.0 s; " &
      "the recorded reference sweeps 8-80 Hz in 10.1 s", d.words
    doAssert d.readAs == "sweeps read as 8-80 Hz in 10.0 s (the project's reference) and " &
      "8-80 Hz in 10.1 s (the recorded reference)", d.readAs
  block short_sweep_floor:
    # a 2 s sweep: 1 % is 20 ms, the floor 50 ms
    var short = plan
    short.lengthMs = 2000
    var pilot = short
    pilot.lengthMs = 2050
    doAssert sweepDifference(short, pilot).same
    pilot.lengthMs = 2051
    doAssert not sweepDifference(short, pilot).same
  block frequencies:
    # 8-80 Hz: 1 % of the band is 0.72 Hz, more than 0.5 Hz and a step's 0.072 Hz
    var pilot = plan
    pilot.startHz = 8.71
    doAssert sweepDifference(plan, pilot).same
    pilot.startHz = 8.73
    doAssert not sweepDifference(plan, pilot).same
    pilot = plan
    pilot.endHz = 79.29
    doAssert sweepDifference(plan, pilot).same
    pilot.endHz = 79.2
    let d = sweepDifference(plan, pilot)
    doAssert not d.same and "8-79.2 Hz" in d.words, d.words
  block narrow_band_floor:
    # 8-20 Hz: 1 % is 0.12 Hz, the floor 0.5 Hz
    var narrow = plan
    narrow.endHz = 20
    var pilot = narrow
    pilot.endHz = 20.5
    doAssert sweepDifference(narrow, pilot).same
    pilot.endHz = 20.51
    doAssert not sweepDifference(narrow, pilot).same
  block not_compared:
    let d = sweepDifference(SweepShape(why: srFewPoints), plan)
    doAssert not d.same and d.words.startsWith("sweeps not compared: the project's " &
      "reference's sweep cannot be read"), d.words

proc sweepFailsOneQuantity() =
  ## `compareShapes` (the verdict on the recorded pilot's sweep against the plan's): one
  ## quantity off at a time, each on both sides of its tolerance, and each read or not read.
  ## Plan: 8-80 Hz in 10 s read from 0 to 10 000 ms, tracked every 10 ms.
  ## Seen to fail: with `startRead` dropped from the length's and the start's term, "a start
  ## off alone but not read" failed; with `endRead` dropped, "an end cut by the traces"; with
  ## the length's term left out, "a length off alone"; with the start's, the end's, "a start
  ## off alone", "an end off alone".
  let plan = SweepShape(why: srNone, startHz: 8, endHz: 80, lengthMs: 10000, firstMs: 0,
    lastMs: 10000, startStepHz: 0.072, endStepHz: 0.072, stepMs: 10)
  let traceEnd = 10000.0
  block a_pilot_the_plan:
    doAssert not compareShapes(plan, plan, traceEnd).fails
  block a_length_off_alone:
    var pilot = plan
    pilot.lengthMs = 10200 # 100 ms is the most it may differ by
    doAssert compareShapes(plan, pilot, traceEnd).fails
    pilot.lengthMs = 10050
    doAssert not compareShapes(plan, pilot, traceEnd).fails
    pilot.lengthMs = 9800
    doAssert compareShapes(plan, pilot, traceEnd).fails
  block a_start_off_alone:
    var pilot = plan
    pilot.startHz = 12 # 0.72 Hz is the most it may differ by
    doAssert compareShapes(plan, pilot, traceEnd).fails
    pilot.startHz = 8.4
    doAssert not compareShapes(plan, pilot, traceEnd).fails
    pilot.startHz = 4
    doAssert compareShapes(plan, pilot, traceEnd).fails
  block an_end_off_alone:
    var pilot = plan
    pilot.endHz = 75
    doAssert compareShapes(plan, pilot, traceEnd).fails
    pilot.endHz = 79.6
    doAssert not compareShapes(plan, pilot, traceEnd).fails
    pilot.endHz = 85
    doAssert compareShapes(plan, pilot, traceEnd).fails
  block a_start_off_alone_but_not_read:
    # the pilot's start taken on to before the row's first sample, beyond one step (10 ms):
    # its start is no reading of the sweep's, nor its length; the end is still compared
    var pilot = plan
    pilot.startHz = 12
    pilot.firstMs = -5
    doAssert compareShapes(plan, pilot, traceEnd).fails
    pilot.firstMs = -20
    doAssert not compareShapes(plan, pilot, traceEnd).fails
    pilot.endHz = 70
    doAssert compareShapes(plan, pilot, traceEnd).fails
    pilot = plan
    pilot.lengthMs = 10500
    pilot.firstMs = -20
    doAssert not compareShapes(plan, pilot, traceEnd).fails
  block an_end_cut_by_the_traces:
    # the envelope still up within one step of the traces' end: the sweep runs on past them,
    # so neither its end frequency nor its length is a reading
    var pilot = plan
    pilot.endHz = 70
    pilot.lastCut = true
    pilot.lastMs = 9985 # 15 ms short of the traces' end: read
    doAssert compareShapes(plan, pilot, traceEnd).fails
    pilot.lastMs = 9995 # 5 ms short: not read
    doAssert not compareShapes(plan, pilot, traceEnd).fails
    pilot.lastCut = false # a sweep that ended there with its taper is read
    doAssert compareShapes(plan, pilot, traceEnd).fails
    pilot = plan
    pilot.lengthMs = 9500
    pilot.lastCut = true
    pilot.lastMs = 9995
    doAssert not compareShapes(plan, pilot, traceEnd).fails
    pilot.startHz = 12 # the start is still compared
    doAssert compareShapes(plan, pilot, traceEnd).fails
  block an_unread_sweep_never_fails:
    var pilot = plan
    pilot.startHz = 12
    pilot.why = srFewPoints
    doAssert not compareShapes(plan, pilot, traceEnd).fails
    pilot.why = srNone
    var other = plan
    other.why = srNoPhase
    doAssert not compareShapes(other, pilot, traceEnd).fails

proc forceAgreementLimits() =
  ## The recorded GF against GF from M and B (masses 3000 and 1000 kg): the warning when the
  ## level ratio's range along the sweep is over 3 dB, or the phase differs by over 10 degrees,
  ## each seen from both sides. The recorded GF is 1 degree off its reference.
  ## Seen to fail: 4 dB suppressed the 3.5 dB warning and 2 dB warned at 2.5 dB.
  ## A 7.5 degree limit warned at 8 degrees and a 13 degree limit suppressed the 12 degree warning.
  proc warns(phaseDeg, gain: float64): string {.nimcall.} =
    let (m, b) = massesFor(phaseDeg)
    var gf = good() # one second of it at `gain` times its amplitude: the ratio moves by that
    gf.burstAtS = 3.0
    gf.burstLenS = 1.0
    gf.burstGain = gain
    fourRows(gf, m, b, AnalysisParams()).judgeWarning
  const Said = "the recorded GF does not match M and B with the typed masses ("
  doAssert warns(1, 1.0).len == 0
  doAssert warns(1, 1.334).len == 0, "2.5 dB" # 20·log10(1.334)
  let level = warns(1, 1.496) # 3.5 dB
  doAssert Said in level and "level ratio varies by 3.5 dB" in level, level
  let under = warns(9, 1.0)
  doAssert under.len == 0, "8 degrees should pass: " & under
  let over = warns(13, 1.0)
  doAssert Said in over and "phase differs by up to 12 degrees" in over,
    "12 degrees should warn: " & over

proc recordedShareMargin() =
  ## A trace that ends within one tracked step (10 ms) of the reference sweep's end is the
  ## whole sweep; one that ends further short is judged on the part recorded.
  ## Seen to fail: with the margin taken out of `traceEnd + SweepTimeSteps * stepMs <
  ## e0.endMs`, traces 15 ms short read "pass on the part recorded".
  for (cutS, partial) in [(9.995, false), (9.985, false), (9.975, true), (9.96, true)]:
    var file = planSweep()
    file.cutAtS = cutS
    let r = againstPlan(file, planSweep().referenceOf.sweepRow)
    doAssert r.qc.verdict == qvPass, r.qc.line
    doAssert r.qc.recordedPct.isNaN != partial, $cutS & ": " & $r.qc.recordedPct
    doAssert ("part recorded" in r.qc.line) == partial, $cutS & ": " & r.qc.line

proc roundedTopStep() =
  ## `roundedTop`: a whole hertz within 0.5 % of one, else a tenth. At 50.2 Hz the step is
  ## 0.251 Hz: a reading 0.24 Hz off a whole hertz is that hertz, 0.27 off is not.
  ## Seen to fail: with 0.004 for 0.005, 50.24 read 50.2; with 0.006, 50.27 read 50.
  doAssert roundedTop(50.24) == 50.0
  doAssert roundedTop(49.76) == 50.0
  doAssert roundedTop(50.27) == 50.3
  doAssert roundedTop(49.73) == 49.7
  doAssert roundedTop(120.0) == 120.0
  doAssert roundedTop(220.4) == 220.0 # beyond 100 Hz a half hertz is within 0.5 %

proc lineTopLimits() =
  ## Use a known reference track and extent so the band selection cannot mask the fit.
  ## Seen to fail: 2 % kept the 1.1 % point, 0.30 slack accepted the 396 ms end,
  ## and minimums of 19 and 21 fitted 19 points and rejected 20 points, respectively.
  ## On the falling sweep, adding reach at the start made the 1.1 % case too short.
  ## At 50 Hz the shortest even-period window of at least 100 ms is six periods (120 ms).
  ## The -40 dB cosine-squared taper has 2/π·asin(0.1) of its length left at the cutoff.
  ## Expected frequencies extend the 1 Hz per 10 ms line by that share of the whole taper.
  ## Use 22 flat points for the taper cases so they do not depend on the count edge.
  block keep_within_one_percent:
    let inside = lineTopTrack(22, 380, [51.0 / 0.991, 52.0, 53.0])
    let outside = lineTopTrack(22, 380, [51.0 / 0.989, 52.0, 53.0])
    # At 0.9 % off the first taper point is kept, and 320 ms + 60 ms reaches the end.
    # At 1.1 % off it loses the line at once, so the fit extends only to 290 ms + 60 ms.
    let kept = lineTopHz(inside, inside.extent)
    let lost = lineTopHz(outside, outside.extent)
    doAssert near(kept, 59.613, 0.001), "0.9 % off should keep the taper: " & $kept
    doAssert near(lost, 56.409, 0.001), "1.1 % off should lose the taper: " & $lost

  block end_within_a_quarter_of_slack:
    let inside = lineTopTrack(22, 394, [51.0, 52.0, 53.0])
    let outside = lineTopTrack(22, 396, [51.0, 52.0, 53.0])
    # The last point is at 320 ms. The end is 14 or 16 ms away from 320 + 60 ms,
    # on either side of the 15 ms limit. With no clean end, use the last point.
    let clean = lineTopHz(inside, inside.extent)
    let short = lineTopHz(outside, outside.extent)
    doAssert near(clean, 61.108, 0.001), "14 ms off should use the sweep end: " & $clean
    doAssert near(short, 53.204, 0.001), "16 ms off should use the last point: " & $short

  block falling_sweep:
    # Mirror the rising inputs around 450 ms, so the measured line reaches toward the start.
    func fallingLineTopTrack(endMs: float64; taperHz: array[3, float64]): SweepTrack =
      let rising = lineTopTrack(22, endMs, taperHz)
      result = SweepTrack(extent: SweepExtent(startMs: 450 - endMs, endMs: 450,
        flatStartMs: 450 - rising.extent.flatEndMs, flatEndMs: 450 - rising.extent.flatStartMs))
      for i in countdown(rising.timeMs.high, 0):
        result.timeMs.add 450 - rising.timeMs[i]
        result.referenceHz.add rising.referenceHz[i]

    let kept = fallingLineTopTrack(380, [51.0 / 0.991, 52, 53])
    let lost = fallingLineTopTrack(380, [51.0 / 0.989, 52, 53])
    let keptHz = lineTopHz(kept, kept.extent)
    let lostHz = lineTopHz(lost, lost.extent)
    doAssert near(keptHz, 59.613, 0.001), "falling: 0.9 % off should keep the taper: " & $keptHz
    doAssert near(lostHz, 56.409, 0.001), "falling: 1.1 % off should lose the taper: " & $lostHz

    let clean = fallingLineTopTrack(394, [51.0, 52, 53])
    let short = fallingLineTopTrack(396, [51.0, 52, 53])
    let cleanHz = lineTopHz(clean, clean.extent)
    let shortHz = lineTopHz(short, short.extent)
    doAssert near(cleanHz, 61.108, 0.001), "falling: 14 ms off should use the sweep start: " &
      $cleanHz
    doAssert near(shortHz, 53.204, 0.001), "falling: 16 ms off should use the first point: " &
      $shortHz

  block at_least_twenty_flat_points:
    let short = lineTopTrack(19, 380, [])
    let enough = lineTopTrack(20, 380, [])
    let noTop = lineTopHz(short, short.extent)
    let top = lineTopHz(enough, enough.extent)
    doAssert noTop.isNaN, "19 flat points should have no fit: " & $noTop
    doAssert near(top, 50.0, 0.001), "20 flat points should have a fit: " & $top

proc sameSweepReadsTheSame() =
  ## Noise under the difference limit is still the plan; noise over it, another taper, or a
  ## linear fade-in is not. A sweep 2 s longer, 2 Hz higher at its end or 1 Hz higher at its
  ## start still differs, now by its sample count as well as the old frequency sentence.
  ## Was: 1 %, 5 % and 20 % noise, and tapers of 0.25 s, 0.5 s and none, all passed; a linear
  ## fade-in passed in phase and put "sweeps read as" in the note only.
  ## Seen to fail: with the ends read at -40 dB (in the noise), the fit through every tracked
  ## point and one step's frequency (0.07 Hz) the tolerance, 1 % noise on the pilot read
  ## "the recorded reference sweeps 7.8-80.1 Hz in 10.0 s", 20 % "15.7-81 Hz", and a 0.5 s taper
  ## against 0.1 s "7.7-80 Hz in 10.04 s"; with a difference put in the verdict whatever the
  ## pilot's phase, the linear fade-in read "✓ PASS: 6 of 6 limits met; the project reference
  ## sweeps ..."; with the plan's sweep read off the stored samples as moved to the pilot,
    ## "the plan is read as stored" read "8.4-80 Hz in 9.9 s", a 2 Hz higher end "7.9-82 Hz".
    ## Seen to fail: a different sweep still said its delay ("64.3 ms earlier", "samples
    ## left out", "the delay is 0", "after lining up by 64.3 ms").
  let base = planSweep().referenceOf.sweepRow
  block noise_under_the_limit_passes:
    let r = againstPlan(planSweep(), base, pilot = noisy(base, 0.01, 7))
    doAssert r.qc.plan.verdict == qvPass and r.qc.plan.sameSweep and not r.qc.plan.delayFails,
      r.qc.plan.sweep
    doAssert r.qc.plan.sweep == "the delay is 0", r.qc.plan.sweep
  block noise_over_the_limit_fails:
    let five = againstPlan(planSweep(), base, pilot = noisy(base, 0.05, 8))
    doAssert five.qc.plan.sweep == "the difference is 4.1 % of the signal (limit 1 %)",
      five.qc.plan.sweep
    let twenty = againstPlan(planSweep(), base, pilot = noisy(base, 0.2, 9))
    doAssert twenty.qc.plan.sweep == "the difference is 16.3 % of the signal (limit 1 %)",
      twenty.qc.plan.sweep
    doAssert "the sweep started" notin twenty.qc.line, twenty.qc.line
  block another_taper_fails:
    let quarter = againstPlan(planSweep(taperS = 0.25), base)
    doAssert quarter.qc.plan.sweep == "the difference is 8.6 % of the signal (limit 1 %); " &
      "the phase differs by 7° across the band", quarter.qc.plan.sweep
    let half = againstPlan(planSweep(taperS = 0.5), base)
    doAssert half.qc.plan.sweep == "the difference is 16 % of the signal (limit 1 %); " &
      "the phase differs by 9° across the band", half.qc.plan.sweep
    let none = againstPlan(planSweep(taperS = 0.0001), base)
    doAssert none.qc.plan.sweep == "the difference is 8.7 % of the signal (limit 1 %)",
      none.qc.plan.sweep
  block a_linear_fade_in_fails:
    # was a pass in phase, the ends only in the note ("sweeps read as")
    var pilot = base
    for i in 0 ..< 2000: pilot[i] *= float32(i / 2000)
    let r = againstPlan(planSweep(), base, pilot = pilot)
    doAssert r.qc.plan.verdict == qvFail and r.qc.plan.sweep == "the difference is 24.7 % " &
      "of the signal (limit 1 %); the phase differs by 2° across the band; the project's " &
      "reference sweeps 8-80 Hz in 10.0 s; the recorded reference sweeps 5.5-80 Hz in 10.4 s",
      r.qc.plan.sweep
    doAssert "sweeps read as" notin r.note, r.note
  block longer:
    let r = againstPlan(planSweep(), planSweep(seconds = 12).referenceOf.sweepRow)
    unmatchedWindow(r)
  block higher_end:
    let r = againstPlan(planSweep(), planSweep(f1 = 82).referenceOf.sweepRow)
    doAssert r.qc.plan.verdict == qvFail and not r.qc.plan.sameSweep, r.qc.line
    doAssert r.qc.plan.sweep == Unmatched, r.qc.plan.sweep
    doAssert "8-82" notin r.qc.plan.sweep and "8-80" notin r.qc.line, r.qc.line
    doAssert r.qc.plan.sweep in r.qc.line, r.qc.line
  block the_plan_is_read_as_stored_not_as_moved:
    # the file sweeps 8-88 Hz in 11 s; the alignment still moves the plan earlier, and the
    # plan read off the stored samples is still 8-80 Hz in 10 s
    let r = againstPlan(planSweep(seconds = 11, f1 = 88), base)
    doAssert r.qc.plan.shiftMs < -50, $r.qc.plan.shiftMs
    doAssert r.qc.plan.sweep == "the difference is 117.3 % of the signal (limit 1 %); " &
      "the project's reference sweeps 8-80 Hz in 10.0 s; the recorded reference sweeps 8-88 Hz " &
      "in 11.0 s", r.qc.plan.sweep
    doAssert "lining up" notin r.qc.line and "ms earlier" notin r.qc.line and
      "ms later" notin r.qc.line and "left out" notin r.qc.line and
      "the delay is" notin r.qc.line, r.qc.line
  block higher_start:
    let r = againstPlan(planSweep(), planSweep(f0 = 9).referenceOf.sweepRow)
    doAssert r.qc.plan.verdict == qvFail and not r.qc.plan.sameSweep, r.qc.line
    doAssert r.qc.plan.sweep == "the difference is 166.8 % of the signal (limit 1 %); " &
      "the project's reference sweeps 9-80 Hz in 10.0 s; the recorded reference sweeps 8-80 Hz " &
      "in 10.0 s", r.qc.plan.sweep
    doAssert "lining up" notin r.qc.line and "ms later" notin r.qc.line and
      "left out" notin r.qc.line, r.qc.line

proc anotherSweepFailsWhateverItsPhase() =
  ## A recorded reference that stops early, or sweeps on past the plan's end, is not the plan
  ## even where its phase passes: the file fails, the difference first, the old frequency
  ## sentence after it, a row of its own in the limits table. A pilot cut to 8 s of a 10 s
  ## plan fails the count (was a pass on the part recorded). A sweep 170° off fails the
  ## difference; it is not opposite polarity (the correlation peak is not -1).
    ## Was: the frequency sentence alone opened the verdict, and the 8 s cut passed.
    ## Seen to fail: a different sweep still said "0.02 ms earlier", "1 sample at the start
    ## is left out", "the delay is 0" and "after lining up by 0.02 ms".
  let base = planSweep().referenceOf.sweepRow
  for (file, measured, sweep) in [
      (planSweep(seconds = 5, f1 = 44, tailS = 5.001), "76.9 %",
        "the difference is 76.9 % of the signal (limit 1 %); the project's reference " &
        "sweeps 8-80 Hz in 10.0 s; the recorded reference sweeps 8-44 Hz in 5.0 s"),
      (planSweep(seconds = 9, f1 = 72.8, tailS = 1.001), "31.8 %",
        "the difference is 31.8 % of the signal (limit 1 %); the phase differs by 163° " &
        "across the band; the project's reference sweeps 8-80 Hz in 10.0 s; the recorded " &
        "reference sweeps 8-72.8 Hz in 9.0 s"),
      (planSweep(seconds = 11, f1 = 87.2), "6.1 %",
        "the difference is 6.1 % of the signal (limit 1 %); the phase differs by 0° " &
        "across the band; the project's reference sweeps 8-80 Hz in 10.0 s; the recorded " &
        "reference sweeps 8-87.2 Hz in 11.0 s"),
      (planSweep(seconds = 20, f1 = 152), "6.1 %",
        "the difference is 6.1 % of the signal (limit 1 %); the phase differs by 0° " &
        "across the band; the project's reference sweeps 8-80 Hz in 10.0 s; the recorded " &
        "reference sweeps 8-152 Hz in 20.0 s"),
      (planSweep(seconds = 8, f1 = 65.6, tailS = 2.001), "45.9 %",
        "the difference is 45.9 % of the signal (limit 1 %); the project's reference " &
        "sweeps 8-80 Hz in 10.0 s; the recorded reference sweeps 8-65.6 Hz in 8.0 s")]:
    let r = againstPlan(file, base)
    doAssert r.qc.verdict == qvFail and r.qc.plan.verdict == qvFail and
      r.qc.plan.sweepFails, r.qc.line
    doAssert r.qc.plan.rows[ord(qlAvgPhase)].status == qsPass, $r.qc.plan.rows
    doAssert r.qc.plan.sweep == sweep, r.qc.plan.sweep
    doAssert not r.qc.plan.delayFails, r.qc.line
    doAssert "the sweep started" notin r.qc.line, r.qc.line
    doAssert r.qc.line.startsWith("✗ FAIL: the recorded reference is not the project's " &
      "reference sweep: " & sweep), r.qc.line
    let table = tableOf(r.qc)
    doAssert table[9] == @["✗", PlanRowPrefix & SameSweepLimit, measured, "≤ 1 %", ""],
      $table[9]
    doAssert allRows(r.qc).len == table.len - 1 and allRows(r.qc)[8].status == qsFail
  block traces_cut_while_the_sweep_runs:
    # was a pass on the part recorded (11 rows); the pilot is 8 000 samples of a 10 001
    # sample plan, so the count fails and the table gains the sweep row
    var file = planSweep()
    file.cutAtS = 8
    var pilot = file.referenceOf
    pilot.cutAtS = 8
    let r = againstPlan(file, base, pilot = pilot.sweepRow)
    doAssert r.qc.verdict == qvFail and r.qc.plan.sweepFails, r.qc.line
    doAssert r.qc.plan.sweep == "the project's reference has 10 001 samples " &
      "(the project's reference); the recorded reference ends before it, with 8 000 samples " &
      "in that range (the recorded reference); the project's reference sweeps 8-80 Hz in 10.0 s; " &
      "the recorded reference sweeps 8-65.6 Hz in 8.0 s", r.qc.plan.sweep
    doAssert tableOf(r.qc).len == 1 + 6 + 3 + 2, $tableOf(r.qc).len
  block the_same_sweep_out_of_phase:
    # 170° is not a clean inversion (correlation peak -0.987, not -1): the difference
    # fails. Was "the same sweep, in step, but the phase differs", and sweepFails was false
    let pilot = SynthSweep(f0: 8, f1: 80, seconds: 10, tailS: 0.001, amp: 1,
      phaseDeg: 170).sweepRow
    let r = againstPlan(planSweep(), base, pilot = pilot)
    doAssert r.qc.verdict == qvFail and r.qc.plan.sweepFails and not r.qc.plan.opposite,
      r.qc.line
    doAssert r.qc.plan.sweep == "the difference is 199.2 % of the signal (limit 1 %)",
      r.qc.plan.sweep

proc noiseOutsideTheSweepIsNoSweep() =
  ## Noise in the pilot's listen time, or before a lead-in, is no sweep: the verdict of a file
  ## that is the plan says nothing of a part of its pilot's sweep past the plan's end or before
  ## its start; a pilot that really runs past, or traces cut short, still say it.
  ## Seen to fail: with the gaps read off the tracker's extent (-40 dB), 1 % and 1.5 % noise in
  ## a 3 s listen time read "PASS: 6 of 6 limits met; the last 3.0 s of this file's pilot sweep
  ## lie past the end of the reference sweep: not judged", 2 % noise before a 1 s lead-in "the
  ## first 0.8 s of this file's pilot sweep lie before the start ...".
  let base = planSweep().referenceOf.sweepRow
  let tailFile = planSweep(tailS = 3.001)
  for (level, seed) in [(0.005, 3'i64), (0.01, 4'i64), (0.015, 5'i64), (0.02, 6'i64)]:
    var g = initRand(seed)
    var pilot = tailFile.referenceOf.sweepRow
    for j in 10050 ..< pilot.len: pilot[j] = float32(level * (g.rand(2.0) - 1.0))
    let r = againstPlan(tailFile, base, pilot = pilot)
    doAssert r.qc.verdict == qvPass and r.qc.line.startsWith("✓ PASS: 6 of 6 limits met"),
      r.qc.line
    doAssert "past the end" notin r.qc.line and "before the start" notin r.qc.line, r.qc.line
  block before_a_lead_in:
    var g = initRand(8)
    let file = planSweep(tailS = 3.001, delayMs = 1000)
    var pilot = file.referenceOf.sweepRow
    for j in 0 ..< 950: pilot[j] = float32(0.02 * (g.rand(2.0) - 1.0))
    let r = againstPlan(file, base, pilot = pilot)
    # a 1 000 ms lead-in is a delay over the limit: the file fails on that, and the noise
    # in the lead-in is still not read as a sweep before the plan's start
    doAssert r.qc.verdict == qvFail and r.qc.plan.delayFails, r.qc.line
    doAssert "1000 ms later" in r.qc.line, r.qc.line
    doAssert "past the end" notin r.qc.line and "before the start" notin r.qc.line, r.qc.line
  block a_pilot_that_runs_past_still_says_so:
    # 12 s pilot against a 10 s plan: no measured delay, so one sentence and no count words
    let r = againstPlan(planSweep(seconds = 12), base)
    unmatchedWindow(r)
    doAssert "lie past" notin r.qc.line, r.qc.line

proc aPassNeedsHalfTheSweep() =
  ## A file whose traces hold less than half the reference sweep (`LeastSweepShare`) is not
  ## judged, its limits still listed; from half up it passes on the part recorded; a fail on
  ## any part is a fail.
  ## Seen to fail: with no floor, traces cut at 4 s of a 10 s sweep read "✓ pass on the part
  ## recorded (39 % of the reference sweep)".
  proc basis(pct: float64; verdict = qvPass): QcReport =
    result = QcReport(verdict: verdict, recordedPct: pct, line: (if verdict == qvPass:
      "✓ PASS: 6 of 6 limits met" else: "✗ FAIL: peak distortion 70 % > 60 %"))
    result.withBasis()
  block forty:
    let q = basis(40)
    doAssert q.verdict == qvNotJudged, q.line
    doAssert q.line == "not judged: only 40 % of the reference sweep is in this file's " &
      "traces (a pass needs half of it); on that part 6 of 6 limits met", q.line
  block fifty:
    let q = basis(50)
    doAssert q.verdict == qvPass and q.line == "✓ pass on the part recorded (50 % of the " &
      "reference sweep): 6 of 6 limits met", q.line
  block sixty:
    let q = basis(60)
    doAssert q.verdict == qvPass and q.line.startsWith("✓ pass on the part recorded (60 % "),
      q.line
  block a_fail_on_a_small_part_is_a_fail:
    let q = basis(30, qvFail)
    doAssert q.verdict == qvFail and q.line.startsWith("✗ FAIL: peak distortion"), q.line
  block in_the_window:
    var file = planSweep()
    file.cutAtS = 4
    let r = againstPlan(file, planSweep().referenceOf.sweepRow)
    doAssert r.qc.verdict == qvNotJudged, r.qc.line
    doAssert r.qc.line.startsWith("not judged: only 39 % of the reference sweep is in this " &
      "file's traces (a pass needs half of it); on that part 6 of 6 limits met"), r.qc.line
    doAssert r.qc.rows[ord(qlAvgPhase)].status == qsPass and r.qc.rows.len == 6
    file.cutAtS = 6
    let six = againstPlan(file, planSweep().referenceOf.sweepRow)
    doAssert six.qc.verdict == qvPass and six.qc.line.startsWith("✓ pass on the part " &
      "recorded (59 % of the reference sweep)"), six.qc.line

func askOf(plan, pilot: seq[float32]; planDt = 1.0; pilotDt = 1.0; fromMs = NaN;
    toMs = NaN; limit = SweepMatchPct): PilotPlan =
  PilotPlan(plan: plan, pilot: pilot, planDtMs: planDt, pilotDtMs: pilotDt,
    fromMs: fromMs, toMs: toMs, limitPct: limit,
    planWhere: "plan.sgy, trace 1", pilotWhere: "rec.sgy, trace 2")

proc pilotMatchIsExact() =
  ## The recorded reference is the stored reference only when the count, the rate and the
  ## samples agree. Rounding to int16 passes; a phase, a taper, an end frequency, a sample
  ## or a rate that is not the plan's fails.
  let plan = SynthSweep(f0: 8, f1: 80, seconds: 10, tailS: 0.001, taperS: 0.1,
    amp: 1).sweepRow
  block the_same_samples_pass:
    let r = pilotMatchesPlan(askOf(plan, plan))
    doAssert r.same and r.words == "the delay is 0", r.words
  block int16_rounding_passes:
    var q = plan
    for i, v in q:
      q[i] = float32(int16(round(float64(v) * 32767))) / 32767'f32
    let r = pilotMatchesPlan(askOf(plan, q))
    doAssert r.same and r.measured < 0.01, $r.measured
  block a_phase_of_10_degrees_fails:
    let pilot = SynthSweep(f0: 8, f1: 80, seconds: 10, tailS: 0.001, taperS: 0.1,
      amp: 1, phaseDeg: 10).sweepRow
    let r = pilotMatchesPlan(askOf(plan, pilot))
    doAssert not r.same and r.measured > 10 and "difference" in r.words, r.words
  block twice_the_taper_fails:
    let pilot = SynthSweep(f0: 8, f1: 80, seconds: 10, tailS: 0.001, taperS: 0.2,
      amp: 1).sweepRow
    let r = pilotMatchesPlan(askOf(plan, pilot))
    doAssert not r.same and r.measured > 1, $r.measured
  block an_end_1_hz_off_fails:
    let pilot = SynthSweep(f0: 8, f1: 81, seconds: 10, tailS: 0.001, taperS: 0.1,
      amp: 1).sweepRow
    let r = pilotMatchesPlan(askOf(plan, pilot))
    doAssert not r.same, r.words
  block one_sample_short_either_way:
    let toMs = float64(plan.len - 1)
    let short = plan[0 .. plan.len - 2]
    let shortPilot = pilotMatchesPlan(askOf(plan, short, 1.0, 1.0, 0, toMs))
    doAssert shortPilot.words == "the project's reference has 10 001 samples " &
      "(plan.sgy, trace 1); the recorded reference ends before it, with 10 000 " &
      "samples in that range (rec.sgy, trace 2)", shortPilot.words
    let shortPlan = pilotMatchesPlan(askOf(short, plan, 1.0, 1.0, 0, toMs))
    doAssert shortPlan.words == "the project's reference has 10 000 samples " &
      "(plan.sgy, trace 1); the recorded reference cut to the same range has 10 001 " &
      "samples (rec.sgy, trace 2)", shortPlan.words
  block a_16_s_sweep_150_ms_short_fails:
    let long = SynthSweep(f0: 8, f1: 80, seconds: 16, tailS: 0.001, taperS: 0.1,
      amp: 1).sweepRow
    let short = SynthSweep(f0: 8, f1: 80, seconds: 15.85, tailS: 0.001, taperS: 0.1,
      amp: 1).sweepRow
    let r = pilotMatchesPlan(askOf(long, short))
    doAssert not r.same and "ends before it" in r.words, r.words
  block a_different_rate_is_said:
    let r = pilotMatchesPlan(askOf(plan, plan, 1.0, 2.0))
    doAssert not r.same and r.words == "the project's reference is sampled every 1 ms " &
      "(plan.sgy, trace 1); the recorded reference every 2 ms (rec.sgy, trace 2)", r.words
  block opposite_polarity_fails_and_the_row_shows_it:
    var pilot = plan
    for v in pilot.mitems: v = -v
    let r = pilotMatchesPlan(askOf(plan, pilot))
    doAssert not r.same and r.opposite and r.measured > 100, r.words
    doAssert "opposite polarity" in r.words and r.measuredText.len > 0 and
      r.boundText.startsWith("≤"), r.words & " | " & r.measuredText & " / " & r.boundText
  block a_missing_limit_is_the_default:
    let pilot = SynthSweep(f0: 8, f1: 80, seconds: 10, tailS: 0.001, taperS: 0.1,
      amp: 1, phaseDeg: 10).sweepRow
    let r = pilotMatchesPlan(askOf(plan, pilot, 1.0, 1.0, NaN, NaN, NaN))
    doAssert not r.same and "limit 1 %" in r.words, r.words
  block an_end_2_hz_off_shows_the_difference_not_a_false_count:
    ## Seen to fail: 8-80 against 8-82 of the same length read "ends before it, with
    ## 9 947 samples" where the plan has 10 000. A peak under NoClearMatch is not a delay.
    let other = SynthSweep(f0: 8, f1: 82, seconds: 10, tailS: 0.001, taperS: 0.1,
      amp: 1).sweepRow
    doAssert other.len == plan.len, $(other.len, plan.len)
    let r = pilotMatchesPlan(askOf(plan, other))
    doAssert not r.same and r.delayFails and r.words == Unmatched, r.words
    doAssert "ends before it" notin r.words and "9 947" notin r.words, r.words
  block a_louder_pilot_of_the_same_sweep_passes:
    ## Seen to fail: a pilot 1000 times the reference read "the difference is 99900 %".
    var loud = plan
    for i, v in loud: loud[i] = v * 1000
    let r = pilotMatchesPlan(askOf(plan, loud))
    doAssert r.same and r.measured < 0.01, r.words & " " & $r.measured
  block an_all_zero_side_fails_in_words:
    ## Seen to fail: both sides zero, amplitudes matched, read as the same sweep.
    let zeros = newSeq[float32](plan.len)
    let one = pilotMatchesPlan(askOf(plan, zeros))
    doAssert not one.same and one.words.len > 0, one.words
    let both = pilotMatchesPlan(askOf(zeros, zeros))
    doAssert not both.same and both.words.len > 0, both.words
  block a_limit_not_above_zero_is_not_taken:
    ## Seen to fail: identical sweeps at limit -1 failed "the difference is 0 % (limit -1 %)".
    let pilot = SynthSweep(f0: 8, f1: 80, seconds: 10, tailS: 0.001, taperS: 0.1,
      amp: 1, phaseDeg: 10).sweepRow
    for bad in [0.0, -1.0, NaN, Inf]:
      let r = pilotMatchesPlan(askOf(plan, pilot, 1.0, 1.0, NaN, NaN, bad))
      doAssert not r.same and "limit 1 %" in r.words, $bad & " " & r.words
    let same = pilotMatchesPlan(askOf(plan, plan, 1.0, 1.0, NaN, NaN, -1.0))
    doAssert same.same, same.words

proc shiftedBy(src: seq[float32]; samples: float64): seq[float32] =
  ## `src` moved later by `samples` (the opposite sign from `sincInto`).
  result = newSeq[float32](src.len)
  sincInto(src, result, 0, -samples)

proc theDelayIsSaid() =
  ## The recorded reference is lined up by the delay the program measures, then compared.
  ## A known shift is the number the row must show. One just inside the limit passes, one
  ## just outside fails. A delay past the search, or a match under NoClearMatch, is not said
  ## as a delay: there is no clear match within the search range.
  ## Seen to fail: before that lining up, +1 sample failed on the difference and -1 sample
  ## was not tried; 0.2 of a sample was rounded to zero and then failed on the difference.
  let plan = SynthSweep(f0: 8, f1: 80, seconds: 10, tailS: 0.001, taperS: 0.1,
    amp: 1).sweepRow
  block one_sample_later:
    let r = pilotMatchesPlan(askOf(plan, shiftedBy(plan, 1)))
    doAssert not r.same and r.delayFails and not r.diffFails and r.judged, r.words
    doAssert abs(r.delaySamples - 1.0) < 1e-6, $r.delaySamples
    doAssert r.measuredText == "1 sample" and r.boundText == "0 samples",
      r.measuredText & " / " & r.boundText
    doAssert r.words == "the recorded reference is 1 ms later than the project's " &
      "reference; 1 sample at the end is left out; the delay is 1 sample (limit 0 samples)",
      r.words
  block one_sample_earlier:
    let r = pilotMatchesPlan(askOf(plan, shiftedBy(plan, -1)))
    doAssert not r.same and r.delayFails and not r.diffFails, r.words
    doAssert abs(r.delaySamples - -1.0) < 1e-4, $r.delaySamples
    doAssert r.words == "the recorded reference is 1 ms earlier than the project's " &
      "reference; 1 sample at the start is left out; the delay is 1 sample (limit 0 samples)",
      r.words
  block a_fraction_inside_a_raised_limit_passes:
    for samples in [0.2, 0.4, 0.5]:
      var ask = askOf(plan, shiftedBy(plan, samples))
      ask.delayLimitSamples = 0.5
      let r = pilotMatchesPlan(ask)
      doAssert r.same and r.judged and not r.delayFails and not r.diffFails,
        $samples & " " & r.words
      doAssert abs(r.delayMs - samples) < 0.01, $samples & " measured " & $r.delayMs
      doAssert ("is " & plain(samples, 1) & " ms later") in r.words, r.words
  block just_outside_the_default_fails:
    let r = pilotMatchesPlan(askOf(plan, shiftedBy(plan, 0.6)))
    doAssert not r.same and r.delayFails and not r.diffFails, r.words
    doAssert abs(r.delaySamples - 0.6) < 0.01, $r.delaySamples
    doAssert r.measuredText == "0.6 samples" and r.boundText == "0 samples",
      r.measuredText & " / " & r.boundText
  block past_the_search_is_said:
    let r = pilotMatchesPlan(askOf(plan, shiftedBy(plan, 2100)))
    doAssert not r.same and r.delayFails and r.judged, r.words
    doAssert r.words == Unmatched, r.words
    doAssert "1986" notin r.words and "1995" notin r.words and "later" notin r.words, r.words
  block a_sidelobe_is_not_the_delay:
    ## Seen to fail: an 8-80 Hz, 10 s sweep starting 2600 ms late was said "1986.1 ms later"
    ## from an interior sidelobe (match under NoClearMatch). 2000, 2100 and 3000 ms said a
    ## different sentence. A delay is said only when measured: no clear match within the
    ## search range, the same words, and a fail, for all four.
    let stored = planSweep().referenceOf.sweepRow
    var said: seq[string] = @[]
    for ms in [2600.0, 2000.0, 2100.0, 3000.0]:
      let r = againstPlan(planSweep(delayMs = ms), stored)
      doAssert r.qc.plan.verdict == qvFail and r.qc.verdict == qvFail, $ms & " " & r.qc.line
      doAssert r.qc.plan.sweep == Unmatched, $ms & " " & r.qc.plan.sweep
      doAssert "later" notin r.qc.plan.sweep and "earlier" notin r.qc.plan.sweep,
        $ms & " " & r.qc.plan.sweep
      said.add r.qc.plan.sweep
    doAssert said[0] == said[1] and said[0] == said[2] and said[0] == said[3], $said
  block a_bad_delay_limit_is_the_default:
    let late = shiftedBy(plan, 1)
    for bad in [-1.0, NaN, Inf]:
      var ask = askOf(plan, late)
      ask.delayLimitSamples = bad
      let r = pilotMatchesPlan(ask)
      doAssert "limit 0 samples" in r.words, $bad & " " & r.words
    var zero = askOf(plan, late)
    zero.delayLimitSamples = 0
    doAssert "limit 0 samples" in pilotMatchesPlan(zero).words
    var p = AnalysisParams()
    doAssert settingProblem(p, avVibrator) == "", settingProblem(p, avVibrator)
    p.qc.sweepDelaySamples = 0
    doAssert settingProblem(p, avVibrator) == "", settingProblem(p, avVibrator)
    for bad in [-1.0, NaN]:
      p.qc.sweepDelaySamples = bad
      let why = settingProblem(p, avVibrator)
      doAssert "sweepDelaySamples" in why, $bad & " " & why
  block the_window_says_a_fraction_of_a_sample:
    let stored = planSweep().referenceOf.sweepRow
    var p = AnalysisParams()
    p.qc.sweepDelaySamples = 1
    let r = againstPlan(planSweep(), stored, p, pilot = shiftedBy(stored, 0.2))
    doAssert r.qc.verdict == qvPass and r.qc.plan.sameSweep and not r.qc.plan.delayFails,
      r.qc.line
    doAssert "the recorded reference is 0.2 ms later than the project's reference" in
      r.qc.line, r.qc.line
    doAssert "after lining up by 0.2 ms" in r.qc.line, r.qc.line
    doAssert "is not the project's reference sweep" notin r.qc.line, r.qc.line

proc countsOf(ys: seq[float32]): seq[int32] =
  result = newSeq[int32](ys.len)
  for i, y in ys: result[i] = int32(round(y))

proc listedDat(path: string): FolderListed =
  var head: seq[byte] = @[]
  let size = readHead(path, head)
  FolderListed(path: path, info: readSweepInfo(path, signatureKindOf(head), size))

proc folderRow(path: string; reference: string; delayLimit = SweepDelaySamples): FolderRow =
  let files = @[listedDat(path)]
  let ask = VibQcAsk(options: VibratorOptions(forceHundredPct: 1000, qcWindowMs: 500,
    targetPct: 100, qc: QcLimits(sweepDelaySamples: delayLimit)),
    forceHundredUnit: "counts", topHz: 80)
  let jobs = initJobs()
  let sink = FolderQcSink()
  let id = jobs.submit(folderQcSpec(files), folderQcWork(ask, VibJobWeights(), files, addr sink[],
      usMetric,
    reference = FolderReference(path: reference, name: "plan", exactTopHz: 80)))
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
  doAssert jobs.info(id).get.state == jsDone, jobs.info(id).get.error
  doAssert sink.result.rows.len == 1, $sink.result.rows.len
  sink.result.rows[0]

proc unmatchedFolder(row: FolderRow) =
  doAssert row.outcome == foJudged, row.problem
  doAssert row.sentence == "✗ FAIL: " & Unmatched, row.sentence
  doAssert row.measures.len == 0 and row.plan.len == 0, $row.measures.len
  doAssert row.forceWhy.len == 0, row.forceWhy
  doAssert not row.sweepFails
  let said = row.warnings.join(" ")
  doAssert "Measured against the project reference" notin said, said
  doAssert "aligned" notin said and "1995" notin said, said
  doAssert "the last" notin row.sentence and "lie past" notin row.sentence, row.sentence

proc theDelayGatesTheJudgment() =
  ## A lead-in past the search is not a measured delay. The record fails in one sentence
  ## and nothing else is computed against the project's reference. 0 ms passes. 1990 ms,
  ## inside the search, still lines up and is judged.
  ## Seen to fail: shifting on alignStored.found alone judged 2100, 2600 and 3000 ms
  ## on a sidelobe (phase and force numbers, "aligned ... +1995 ms") in the window
  ## and in the folder.
  let stored = planSweep().referenceOf.sweepRow
  block a_lead_in_of_zero_passes:
    let r = againstPlan(planSweep(), stored)
    doAssert r.qc.verdict == qvPass and not r.qc.plan.delayFails, r.qc.line
    doAssert r.qc.rows.len == 6, $r.qc.rows.len
  for ms in [2050.0, 2600.0, 3000.0]:
    let r = againstPlan(planSweep(delayMs = ms), stored)
    unmatchedWindow(r)
  block twelve_seconds_against_ten:
    let r = againstPlan(planSweep(seconds = 12), stored)
    unmatchedWindow(r)
  block still_lines_up_at_1990:
    let r = againstPlan(planSweep(delayMs = 1990), stored)
    doAssert "does not match" notin r.qc.line, r.qc.line
    doAssert "1990 ms later" in r.qc.line, r.qc.line
    doAssert r.qc.rows.len == 6, $r.qc.rows.len
    for row in r.qc.rows:
      if row.limit in {qlAvgPhase, qlPeakPhase, qlAvgForce, qlPeakForce}:
        doAssert row.status == qsPass, $row.limit & " " & $row.status & " " & row.why
  block the_folder_says_the_same:
    let dir = getTempDir() / "viewseg-delay-gate"
    createDir(dir)
    defer:
      if dirExists(dir):
        for kind, path in walkDir(dir):
          if kind != pcDir: removeFile(path)
        removeDir(dir)
    let refPath = dir / "plan.sgy"
    writeVibSegy(refPath, [stored], 1.0, [21'i16])
    proc datAt(ms: float64; seconds = 10.0): string =
      let gf = planSweep(delayMs = ms, seconds = seconds).sweepRow
      var pilot = planSweep(delayMs = ms, seconds = seconds)
      pilot.amp = 1000
      pilot.phaseDeg = 0
      pilot.h2 = 0
      var half, rest = newSeq[int32](gf.len)
      let recorded = countsOf(pilot.sweepRow)
      for i, y in gf:
        let c = int32(round(y))
        half[i] = c div 2
        rest[i] = c - half[i]
      var data: array[DatChannel, seq[int32]]
      data[dcReference] = recorded
      data[dcMass] = half
      data[dcBaseplate] = rest
      datFile(dir, $int(ms) & "-" & $int(seconds) & ".dat",
        SynthDat(samples: gf.len, data: data))
    for ms in [2050.0, 2600.0, 3000.0]:
      unmatchedFolder(folderRow(datAt(ms), refPath))
    unmatchedFolder(folderRow(datAt(0, 12), refPath))
    block folder_zero_still_passes:
      let row = folderRow(datAt(0), refPath)
      doAssert row.outcome == foJudged, row.problem
      doAssert row.verdict == qvPass, row.sentence
      doAssert "does not match" notin row.sentence, row.sentence
    block folder_1990_still_judges:
      let row = folderRow(datAt(1990), refPath)
      doAssert row.outcome == foJudged, row.problem
      doAssert "does not match" notin row.sentence, row.sentence
      doAssert "1990 ms later" in row.sentence, row.sentence
      for m in row.measures:
        if m.limit in {qlAvgPhase, qlPeakPhase, qlAvgForce, qlPeakForce}:
          doAssert m.status == qsPass, $m.limit & " " & $m.status & " " & m.why
  block the_same_sweep_box_keeps_the_previous_value:
    let root = currentSourcePath().parentDir.parentDir
    let tip = vibSettingTip(AppState(), AnalysisWindow(), vsSameSweep)
    doAssert "Empty keeps the previous value" in tip and
      "Empty keeps the default, 1 %" notin tip,
      "Same sweep should explain that empty keeps its value"
    let doc = readFile(root / "docs" / "user" / "signature-files.md")
    doAssert "default, 1 %, stays" notin doc
    doAssert "previous value stays" in doc
    doAssert "does not match the project's reference within the search range" in doc
    let page = readFile(root / "docs" / "agent-control.md")
    doAssert "`sweepDelaySamples`" in page
    doAssert "`delayFails`" in page and "`delay`" in page
    doAssert "no clear match" in page
  block the_accelerometer_paragraph_explains_persistence:
    let root = currentSourcePath().parentDir.parentDir
    let doc = readFile(root / "docs" / "user" / "signature-files.md")
    const heading = "- **Accelerometer set (a `.vib`).**"
    let start = doc.find(heading)
    doAssert start >= 0, "the accelerometer paragraph is missing"
    let stop = doc.find("\n- **", start + heading.len)
    doAssert stop >= 0, "the end of the accelerometer paragraph is missing"
    let accel = doc[start..<stop].splitWhitespace().join(" ")
    doAssert "A writable project stores the choice on the vibrator QC profile" in accel and
      "the next `.vib` opens with it" in accel,
      "the accelerometer paragraph should explain project storage and reuse on the next .vib"

proc theDelayThreshold() =
  ## One delay threshold for every file, default 0. A measured delay is always said. Below
  ## what the measurement resolves it is said and judged as 0. Within the threshold the
  ## references are lined up and the note says so once; above it the row and the record fail
  ## and the verdict leads with the late or early start. The folder sentence says the same.
  ## Seen to fail: the default of 0.5 samples treated a half-sample start as a pass and said
  ## nothing about lining up; a 115 ms start failed as "the recorded reference is 115 ms
  ## later" against a limit of 0.5, and the verdict did not lead with "the sweep started
  ## 115 ms late". A different sweep (8-44 Hz in 5 s) led with "the sweep started 0.02 ms
  ## early" and set delayFails; that delay is not a start time.
  let stored = planSweep().referenceOf.sweepRow
  block default_zero_passes_and_does_not_say_lining_up:
    let r = againstPlan(planSweep(), stored)
    doAssert r.qc.verdict == qvPass and not r.qc.plan.delayFails, r.qc.line
    doAssert "after lining up" notin r.qc.line, r.qc.line
    doAssert "after lining up" notin r.note, r.note
    doAssert "the delay is 0" in r.qc.plan.sweep, r.qc.plan.sweep
  block half_a_sample_fails_and_leads:
    let r = againstPlan(planSweep(), stored, pilot = shiftedBy(stored, 0.5))
    doAssert r.qc.verdict == qvFail, r.qc.line
    doAssert r.qc.line.startsWith("✗ FAIL: the sweep started 0.5 ms late"), r.qc.line
    doAssert "after lining up by 0.5 ms" in r.qc.line, r.qc.line
    doAssert "after lining up by 0.5 ms" in r.note, r.note
    doAssert r.qc.rows.len == 6, $r.qc.rows.len
    for row in r.qc.rows:
      if row.limit in {qlAvgPhase, qlAvgForce}:
        doAssert not row.measured.isNaN, $row.limit
  block one_hundred_fifteen_ms_fails_and_leads:
    let r = againstPlan(planSweep(delayMs = 115), stored)
    doAssert r.qc.verdict == qvFail, r.qc.line
    doAssert r.qc.line.startsWith("✗ FAIL: the sweep started 115 ms late"), r.qc.line
    doAssert "after lining up by 115 ms" in r.qc.line, r.qc.line
    doAssert r.qc.rows.len == 6, $r.qc.rows.len
    for row in r.qc.rows:
      if row.limit in {qlAvgPhase, qlAvgForce}:
        doAssert not row.measured.isNaN, $row.limit & " " & row.why
  block a_different_sweep_leads_with_not_the_same_sweep:
    # 8-44 Hz in 5 s against an 8-80 Hz, 10 s plan: the difference fails. A delay of
    # 0.02 sample between two different sweeps is not a start time. Seen to fail: the
    # verdict led with "the sweep started 0.02 ms early" and delayFails was set.
    let r = againstPlan(planSweep(seconds = 5, f1 = 44, tailS = 5.001), stored)
    doAssert r.qc.verdict == qvFail and r.qc.plan.sweepFails and not r.qc.plan.delayFails,
      r.qc.line
    doAssert r.qc.line.startsWith("✗ FAIL: the recorded reference is not the project's " &
      "reference sweep"), r.qc.line
    doAssert "the sweep started" notin r.qc.line, r.qc.line
    doAssert "difference is" in r.qc.line, r.qc.line
  block raised_above_115_passes_and_says_the_delay:
    var p = AnalysisParams()
    p.qc.sweepDelaySamples = 200
    let r = againstPlan(planSweep(delayMs = 115), stored, p)
    doAssert r.qc.verdict == qvPass and not r.qc.plan.delayFails, r.qc.line
    doAssert "115 ms" in r.qc.line, r.qc.line
    doAssert "after lining up by 115 ms" in r.qc.line, r.qc.line
    doAssert "after lining up by 115 ms" in r.note, r.note
    doAssert "the sweep started" notin r.qc.line, r.qc.line
  block an_early_start_says_early:
    let r = againstPlan(planSweep(), stored, pilot = shiftedBy(stored, -115))
    doAssert r.qc.line.startsWith("✗ FAIL: the sweep started 115 ms early"), r.qc.line
  block below_resolution_is_said_as_zero:
    let r = againstPlan(planSweep(), stored, pilot = shiftedBy(stored, 0.005))
    doAssert r.qc.verdict == qvPass and not r.qc.plan.delayFails, r.qc.line
    doAssert "the delay is 0" in r.qc.plan.sweep, r.qc.plan.sweep
    doAssert "after lining up" notin r.qc.line, r.qc.line
  block the_folder_says_the_same:
    let dir = getTempDir() / "viewseg-delay-threshold"
    createDir(dir)
    defer:
      if dirExists(dir):
        for kind, path in walkDir(dir):
          if kind != pcDir: removeFile(path)
        removeDir(dir)
    let refPath = dir / "plan.sgy"
    writeVibSegy(refPath, [stored], 1.0, [21'i16])
    proc datAt(ms: float64): string =
      let gf = planSweep(delayMs = ms).sweepRow
      var pilot = planSweep(delayMs = ms)
      pilot.amp = 1000
      pilot.phaseDeg = 0
      pilot.h2 = 0
      var half, rest = newSeq[int32](gf.len)
      let recorded = countsOf(pilot.sweepRow)
      for i, y in gf:
        let c = int32(round(y))
        half[i] = c div 2
        rest[i] = c - half[i]
      var data: array[DatChannel, seq[int32]]
      data[dcReference] = recorded
      data[dcMass] = half
      data[dcBaseplate] = rest
      datFile(dir, $int(ms) & ".dat", SynthDat(samples: gf.len, data: data))
    let zero = folderRow(datAt(0), refPath)
    doAssert zero.verdict == qvPass, zero.sentence
    doAssert "after lining up" notin zero.sentence, zero.sentence
    doAssert "the delay is 0" in zero.sentence, zero.sentence
    let late = folderRow(datAt(115), refPath)
    doAssert late.verdict == qvFail, late.sentence
    doAssert late.sentence.startsWith("✗ FAIL: the sweep started 115 ms late"), late.sentence
    doAssert "after lining up by 115 ms" in late.sentence, late.sentence
    let raised = folderRow(datAt(115), refPath, 200)
    doAssert raised.verdict == qvPass, raised.sentence
    doAssert "after lining up by 115 ms" in raised.sentence, raised.sentence
    doAssert "the sweep started" notin raised.sentence, raised.sentence

proc noPilotWord() =
  ## The reference the record holds is named for what it is: "the recorded reference" on a
  ## vibrator's own record, "the aux reference" on an auxiliary trace of a seismic record,
  ## "the project's reference" for the plan; the word "pilot" is not shown in either.
  ## Seen to fail: with `refWords` answering "the recorded reference", every case below failed.
  let plan = planSweep().referenceOf.sweepRow
  var cut = planSweep()
  cut.cutAtS = 9.97
  for aux in [false, true]:
    let own = if aux: "the aux reference" else: "the recorded reference"
    for (name, r) in [
        ("a pass", againstPlan(planSweep(), plan, aux = aux)),
        ("a pass on the part recorded", againstPlan(cut, plan, aux = aux)),
        ("a count that differs", againstPlan(planSweep(),
          planSweep(tailS = 2.001).referenceOf.sweepRow, aux = aux)),
        ("another sweep", againstPlan(planSweep(seconds = 5, f1 = 44, tailS = 5.001), plan,
          aux = aux)),
        ("a late start", againstPlan(planSweep(delayMs = 30), plan, aux = aux)),
        ("no clear match", againstPlan(planSweep(delayMs = 2600), plan, aux = aux))]:
      let said = r.shownWords
      doAssert "pilot" notin said, name & ": " & said
      doAssert "stored reference" notin said and "project reference" notin said,
        name & ": " & said
    let rows = @[good().referenceOf.sweepRow, good().sweepRow]
    let ownKind = vibratorOf(rows, @["R", "GF"], [vsReference: 0, vsGroundForce: 1, vsMass: -1,
      vsBaseplate: -1], good().dtMs, AnalysisParams(forceHundredPct: Hundred), -1, 100.0,
      plan = PlanAsk(aux: aux))
    doAssert ownKind.qc.ownPilot and ("judged against " & own) in ownKind.qc.line,
      ownKind.qc.line
    doAssert "pilot" notin ownKind.shownWords, ownKind.shownWords
    let late = againstPlan(planSweep(delayMs = 30), plan, aux = aux)
    doAssert (own & " is 30") in late.qc.plan.sweep, late.qc.plan.sweep
    let silentRef = againstPlan(planSweep(), plan, pilot = newSeq[float32](plan.len), aux = aux)
    doAssert ("the delay between " & own & " and") in silentRef.qc.plan.sweep,
      silentRef.qc.plan.sweep
    if aux:
      for said in [late.qc.plan.sweep, silentRef.qc.plan.sweep]:
        doAssert "recorded reference" notin said, said
    let unmatched = againstPlan(planSweep(delayMs = 2600), plan, aux = aux)
    doAssert unmatched.qc.line.startsWith("✗ FAIL: " & own & " does not match"),
      unmatched.qc.line
    let lined = alignStored(plan, plan, planSweep().dtMs, own)
    doAssert lined.found and lined.words.startsWith("the project's reference aligned to " &
      own & ": "), lined.words
    let noun = refNoun(aux)
    let noAlignment = startsTogether(0, noun)
    doAssert noAlignment.startsWith("no " & noun & " to align"), noAlignment
    let noRef = vibratorOf(rows, @["R", "GF"], [vsReference: -1, vsGroundForce: 1, vsMass: -1,
      vsBaseplate: -1], good().dtMs, AnalysisParams(), -1, 100.0, plan = PlanAsk(aux: aux))
    doAssert noRef.problem == "no Ref: give the trace that holds " & own & " that role",
      noRef.problem
    let other = againstPlan(planSweep(seconds = 5, f1 = 44, tailS = 5.001), plan, aux = aux)
    doAssert own in other.qc.line and (own == "the aux reference") == (
      "the recorded reference" notin other.qc.line), other.qc.line

proc main*() =
  distortionBand()
  hundredForceUnits()
  lineTopLimits()
  forceAgreementLimits()
  noPilotWord()
  theDelayThreshold()
  pilotMatchIsExact()
  theDelayIsSaid()
  theDelayGatesTheJudgment()
  againstThePlan()
  anotherSweepFailsWhateverItsPhase()
  aPassNeedsHalfTheSweep()
  noiseOutsideTheSweepIsNoSweep()
  sameSweepReadsTheSame()
  sweepTolerances()
  sweepFailsOneQuantity()
  recordedShareMargin()
  roundedTopStep()
  baseTests()
  judgeChoice()
  oneAccelerometerReversed()
  fullScalePerSignal()
  targetForce()
  bandWarnings()
  downSweepBand()
  topFromTheReference()
  topInNoise()
  failingStretchStaysInTheJudgedPart()
  bandWarningOnCleanSweeps()
  fractionalShift()
  verdictWords()
  zeroPhaseIsClearOfTheBorder()
  plotsShowWhatIsJudged()

when isMainModule:
  main()
