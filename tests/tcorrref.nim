## A cross-correlation uses only the reference chosen in References.
##
## A known delay against the stored pilot peaks at that lag. None chosen,
## a deleted choice, and a different sample interval each say so and draw
## no curve. An old window state that still names a `reference` trace loads;
## the field is ignored. Changing the choice redraws an open correlation
## that is not frozen, and a frozen one keeps what it showed.
##
## The wording scan reads refgenerate.nim: a string literal such as "the pilot probe"
## added there makes it fail (seen failing with it, passing with the file removed from
## the list); the exact strings the scan exempts by key still pass.
##
## The correlation's words (titles, a line per trace, the reference's own trace said so
## and not drawn, a table of several traces, the shift in words) are checked in
## `says_what_it_shows` and `shift_in_words`; with the sign of the shift's words
## swapped, "trace 2: best match 1.00 at +10.0 ms (arrives 10.0 ms after the
## reference)" was not in the note.
##
## The words scan walks `core/references/` as well as the facade: with a string literal
## naming a pilot added to `core/references/refmodel.nim`,
## `no_pilot_for_a_reference_in_what_is_read` failed with
## "core/references/refmodel.nim says pilot".
## The words scan walks `core/analysis/` as well as the facade: with a string literal
## naming a pilot added to `core/analysis/plotmodel.nim`,
## `no_pilot_for_a_reference_in_what_is_read` failed with
## "core/analysis/plotmodel.nim says pilot in \"the pilot\"".
##
## Following another reference or None after close erased the correlation with "the pilot".
## Seen to fail: with no refusal when none is chosen (`correlationBlock`
## returned no problem), `askPlot` indexed the archive at -1
## ("index -1 not in 0 .. 0"). With the interval gate reading `traces[0]` though it was
## killed or dead, "a killed first trace was refused" and "a dead first
## trace was refused". With the deletion log saying the choice is the
## recorded reference, "the deletion log still claims the recorded reference". With
## the none sentence still "No reference is chosen.", "none does not say to
## choose one". With the none row's label set to "From the file", "the none row
## is not None: From the file". With the none tip replaced, "the none tip is not
## the choice tip". With a row's tip or label set to "From the file",
## "reference.radio tip still says From the file" or "reference.radio label still
## says From the file". With `carryOver` asking a frozen correlation again,
## "a frozen correlation was asked again". With `carryOver` dropping an ask when the old
## file's close was queued, "reopen did not ask the unfrozen correlation again".
## With unconditional retries, "the correlation was asked twice when opened".
## Without cancelling the deferred ask at freeze, "a frozen correlation was still
## waiting for the close". With the carry-over using the provisional trace order,
## "the following correlation was not asked exactly once".
## Without restoring the deferred ask on unfreeze, "the following correlation was
## not asked exactly once". Without deferring the options change,
## "changing deferred correlation options warned that the file was busy".
## Without checking if the ask was deferred, "unfreezing an answered correlation
## marked it as waiting". Without checking the replacement trace, "unfreezing after
## closing the replacement file marked the correlation as waiting".
## Without handling an empty trace list, unfreezing an empty correlation indexed it.
## With the literal "the pilot is gone" in `core/reads/files.nim` and that folder
## not walked, the scan stays quiet;
## walking `core/reads/` names the file. The same with the literal in
## `core/flows/base.nim`: only walking `core/flows/` names it.

## Without the usable length check the Envelope called a single reference sample usable.
## Without recording filters before a missing-reference answer, "the correlation report lost
## the plot filter".
## Without carrying the displayed pick on reread, "the report names the original file's ids".
## Without the pick on the missing-file answer, "closing the file erased the correlation title".

import std/[assertions, importutils, json, math, options, os, sequtils, strutils]
import parseSEG
import viewSEG/core/[analysis, processing, refdocs, references, state]
import viewSEG/core/jobs
import viewSEG/remote/schema
from viewSEG/remote/tools import Frontend, stateReport
import utils/[chosenref, fixtures, waiting]

const
  DtMs = 2.0
  Samples = 400
  Delay = 10.0

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); cond))

proc answered(st: AppState; w: int): bool =
  st.plots.len > w and st.plots[w].result.gen > 0 and not st.plots[w].waiting

func sweep(i: int): float32 =
  let t = float64(i) * DtMs / 1000
  if t > 0.6: return 0
  float32(sin(2 * PI * 25 * t))

proc twoIntervals(fx: Fixtures; deadFirst: bool): string =
  ## Trace 1 at 4 ms (dead, or live so a test can kill it) and trace 2 at
  ## 2 ms. The reference is stored from trace 2.
  result = fx.dir / (if deadFirst: "dead-first.sgy" else: "kill-first.sgy")
  var w = openSeismicWriter(result, SegyOutputOptions(traceSorting: 1,
    text: @["C01 viewSEG test: 4 ms then 2 ms"]))
  var buf4 = newSeq[float32](80)
  var buf2 = newSeq[float32](160)
  for i in 0 ..< buf2.len:
    let t = float64(i) * 2.0 / 1000
    buf2[i] = if t > 0.25: 0'f32 else: float32(sin(2 * PI * 30 * t))
  var k = initTraceKeys()
  (k.record, k.channel, k.t0Ms, k.intervalUs) = (1.0, 1.0, 0.0, 4000.0)
  k.status = if deadFirst: tsDead else: tsLive
  w.writeTrace(k, buf4)
  (k.record, k.channel, k.t0Ms, k.intervalUs) = (1.0, 2.0, 0.0, 2000.0)
  k.status = tsLive
  w.writeTrace(k, buf2)
  doAssert w.close().len == 0

proc delayed(fx: Fixtures): string =
  ## A pilot and four copies, each `Delay` ms later than the one before.
  result = fx.dir / "delayed.sgy"
  var w = openSeismicWriter(result, SegyOutputOptions(traceSorting: 1,
    text: @["C01 viewSEG test: a pilot and delayed copies"]))
  var buf = newSeq[float32](Samples)
  for c in 0 .. 4:
    let shift = int(round(float64(c) * Delay / DtMs))
    for i in 0 ..< Samples:
      buf[i] = if i < shift: 0'f32 else: sweep(i - shift)
    var k = initTraceKeys()
    (k.record, k.channel, k.t0Ms, k.intervalUs) = (1.0, float64(c + 1), 0.0, DtMs * 1000)
    if c == 0: (k.traceCode, k.status) = (6'i16, tsAuxiliary)
    else: k.status = tsLive
    w.writeTrace(k, buf)
  doAssert w.close().len == 0

proc openCorr(st: var AppState; traces: seq[int]): int =
  st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: traces)
  result = st.plots.high
  doAssert st.plots[result].asks <= 1, "the correlation was asked twice when opened"
  doAssert st.settle(st.answered(result)), "no answer: " & st.plots[result].result.problem

proc stringLiterals(path: string): seq[string] =
  ## The text inside the double quotes of each source line, comments left out.
  for line in readFile(path).splitLines:
    var text = ""
    var inString = false
    var i = 0
    while i < line.len:
      let c = line[i]
      if inString:
        if c == '\\' and i + 1 < line.len:
          text.add line[i + 1]
          inc i
        elif c == '"':
          inString = false
          result.add text
          text = ""
        else:
          text.add c
      elif c == '"':
        inString = true
      elif c == '#':
        break
      inc i

proc main*() =
  withFixtures fx:
    var st = initAppState()
    let path = fx.delayed()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let base = st.sessions[0].base
    let id = st.chooseStored(fx.dir / "refs", base, "the pilot")

    block known_delay:
      let w = st.openCorr(@[base + 1, base + 2, base + 3, base + 4])
      let r = st.plots[w].result
      doAssert r.problem == "" and r.plots.len > 0, r.problem
      doAssert st.plots[w].reference == "the pilot", st.plots[w].reference
      for c in 0 .. 3:
        let lag = r.peakLagMs(c)
        doAssert abs(lag - Delay * float64(c + 1)) < 1e-2, "trace " & $(c + 2) &
          " peaks at " & $lag & " ms"

    block says_what_it_shows:
      # The words: titles that say what is compared, a best match, shift and
      # rotation per trace, the reference's own trace said so and not
      # drawn beside others, a table of several traces.
      let w = st.openCorr(@[base, base + 1, base + 2, base + 3])
      let r = st.plots[w].result
      doAssert r.problem == "", r.problem
      doAssert r.plots[0].title.startsWith("How well each trace matches ") and
        r.plots[0].title.endsWith(", by time shift"), r.plots[0].title
      doAssert r.plots[0].xLabel == "Time shift (ms)" and
        r.plots[0].yLabel == "Match, 1 = identical shape"
      doAssert r.plots[1].title == "Amplitude compared with the reference, by frequency"
      doAssert r.plots[2].title == "Phase compared with the reference, by frequency"
      doAssert r.plots[0].curves.len == 6, "the reference's own trace is drawn beside others: " &
        $r.plots[0].curves.len
      doAssert CorrelationHelp notin r.note
      doAssert r.note.splitLines.len == 1 and r.note.startsWith("Time shifts shown: ±"),
        "a line per trace: " & r.note
      doAssert "peaks at" notin r.note and "autocorrelation" notin r.note
      doAssert r.table.len == 5 and r.table[0] == @["Trace", "Best match", "Shift (ms)",
        "Amplitude (dB)", "Mean |phase| (°)", "Rotation (°)"], $r.table
      doAssert r.table[1][0] == "trace 1 (the reference)" and r.table[1][3] == "not drawn" and
        r.table[1][4] == "not drawn", $r.table[1]
      doAssert r.table[2][0] == "trace 2" and r.table[2][2] == "+10.0", $r.table[2]
      # the reference alone is drawn
      let alone = st.openCorr(@[base])
      doAssert st.plots[alone].result.plots[0].curves.len == 2
      doAssert "trace 1 is the reference" in st.plots[alone].result.note

    block rotated_and_reversed:
      # a trace rotated 90° has its envelope peak at 0 ms, the shift it reads;
      # a mirror image is said to be reversed. A phase near ±180 means 180.
      var reference, rot, rev: seq[float32] = @[]
      for i in 0 ..< Samples:
        let t = float64(i) * DtMs / 1000
        reference.add float32(sin(2 * PI * (10 * t + 20 * t * t)))
        rot.add float32(sin(2 * PI * (10 * t + 20 * t * t) + PI / 2))
        rev.add -reference[^1]
      let r = correlationOf([("rot", rot), ("rev", rev)], reference, "ref", DtMs,
        AnalysisParams(maxLagMs: 100))
      doAssert abs(r.peakLagMs(0)) < 0.5
      # the match is the envelope's peak (a quarter turn leaves it near 1, with the turn said);
      # the mirror image is 1.00 at 0 ms, reversed
      doAssert r.note == "Time shifts shown: ±100.0 ms; sample interval " &
        formatFloat(DtMs, ffDecimal, 1) & " ms.", r.note
      doAssert r.table[1][1] == "0.99" and r.table[1][2] == "-0.3" and r.table[1][5] == "87",
        $r.table
      doAssert r.table[2][2] == "0.0" and r.table[2][1] == "1.00 (reversed polarity)" and
        r.table[2][5] == "180", $r.table
      doAssert r.table[2][4] in ["180.0", "-180.0", "+180.0"], "mean phase of a mirror image: " &
        r.table[2][4]
      doAssert "-0.0" notin r.note

    block shift_in_words:
      # in step whatever the amplitude, and ahead of the reference by 10 ms; the sweep is
      # tapered and padded with quiet at both ends, so no sample is lost and the peak is exact
      func chirp(i: int): float32 =
        let n = i - 50 # 50 samples of quiet at the start; the sweep runs 250 samples
        if n < 0 or n >= 250: return 0
        let w = sin(PI * float64(n) / 250) ^ 2
        let t = float64(n) * DtMs / 1000
        float32(w * sin(2 * PI * (10 * t + 20 * t * t)))
      var reference, early, loud: seq[float32] = @[]
      for i in 0 ..< Samples:
        reference.add chirp(i)
        early.add chirp(i + 5)
        loud.add 3 * reference[^1]
      let r = correlationOf([("loud", loud), ("early", early)], reference, "ref", DtMs,
        AnalysisParams())
      doAssert r.problem == "", r.problem
      doAssert r.note.splitLines.len == 1, "a line per trace: " & r.note
      doAssert r.table[1][1 .. 2] == @["1.00", "0.0"] and
        r.table[2][1 .. 2] == @["1.00", "-10.0"], $r.table

    block none_chosen:
      st.apply Command(kind: ckSelectReference, refId: "")
      let w = st.openCorr(@[base + 1])
      doAssert st.plots[w].result.problem == NoReferenceChosen, st.plots[w].result.problem
      doAssert st.plots[w].result.plots.len == 0, "none chosen still drew a curve"
      st.apply Command(kind: ckSelectReference, refId: id)

    block no_reference_reports_the_plots_filter:
      st.apply Command(kind: ckSelectReference, refId: "")
      let w = st.openCorr(@[base + 1])
      st.apply Command(kind: ckProcessing, panel: MainPanel,
        processing: Processing(band: pbBandPass, f1: 5, f2: 8, f3: 40, f4: 50))
      let report = parseJson(st.stateReport(Frontend(), """{"parts": ["plots"]}"""))
      let plots = parseJson(report["content"][0]["text"].getStr)["plots"]
      doAssert plots[w]["problem"].getStr == NoReferenceChosen
      doAssert plots[w]["filters"].getStr == "5-8-40-50 Hz",
        "the correlation report lost the plot filter: " & $plots[w]["filters"]
      st.apply Command(kind: ckClosePlot, plot: st.plots[w].id)
      st.apply Command(kind: ckProcessing, panel: MainPanel, processing: Processing())
      st.apply Command(kind: ckSelectReference, refId: id)

    block deleted:
      let free = st.openCorr(@[base + 1])
      let held = st.openCorr(@[base + 2])
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[held].id,
        plotParams: st.plots[held].params, plotFrozen: true)
      doAssert st.settle(not st.plots[held].waiting)
      let heldCurve = st.plots[held].result.plots[0].curves[0].ys
      let heldAsks = st.plots[held].asks
      st.apply Command(kind: ckDeleteReference, refId: id)
      doAssert st.settle(st.chosenReference.len == 0 and st.plots[free].result.problem ==
        referenceGone("the pilot")), st.plots[free].result.problem
      doAssert st.plots[free].result.plots.len == 0, "a deleted reference still drew"
      doAssert st.plots[held].asks == heldAsks, "a frozen correlation followed the deletion"
      doAssert st.plots[held].result.plots[0].curves[0].ys == heldCurve,
        "a frozen correlation changed its curve"

    block other_interval:
      var g = GeneratedReference(name: "other interval", law: rlLinear, f1Hz: 8, f2Hz: 40,
        durationMs: 200, dtMs: DtMs * 2, amplitude: 1)
      st.apply Command(kind: ckGenerateReference, refGenerate: g)
      doAssert st.settle(st.references.entries.len >= 1), st.log[st.log.len - 1].text
      var other = ""
      for e in st.references.entries:
        if e.name == "other interval": other = e.id
      doAssert other.len > 0
      st.apply Command(kind: ckSelectReference, refId: other)
      let w = st.openCorr(@[base + 1])
      doAssert st.plots[w].result.problem.find("the project's reference is ") >= 0 and
        st.plots[w].result.problem.find("this file is ") >= 0, st.plots[w].result.problem
      doAssert st.plots[w].result.plots.len == 0, "a different interval was drawn"

    block envelope_takes_the_same_reference:
      # An envelope window uses the reference the correlation does: a trace
      # against the pilot it was stored from is 0; with none chosen, or one at
      # another interval (said), amplitude and frequency.
      let again = st.chooseStored(fx.dir / "refs", base, "the pilot again")
      proc openEnvelope(st: var AppState; trace: int): int =
        st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[trace])
        result = st.plots.high
        doAssert st.settle(st.answered(result)), "no answer: " & st.plots[result].result.problem
      let w = st.openEnvelope(base)
      doAssert st.plots[w].reference == "the pilot again", st.plots[w].reference
      doAssert st.plots[w].result.plots[1].title == "Phase against the reference"
      for y in st.plots[w].result.plots[1].curves[0].ys:
        doAssert y.isNaN or y == 0.0, "the pilot against itself is " & $y
      let moved = st.openEnvelope(base + 2)
      doAssert st.plots[moved].result.plots[1].title == "Phase against the reference"
      # A copy delayed from the pilot has a phase difference.
      let difference = st.plots[moved].result.plots[1].curves[0].ys
      var nonZero = 0
      for y in difference:
        if not y.isNaN and y != 0.0: inc nonZero
      doAssert nonZero > 10, "a delayed copy against the pilot is 0 everywhere"
      # With no chosen reference the comparison pane goes away.
      st.apply Command(kind: ckSelectReference, refId: "")
      doAssert st.settle(st.answered(w)), "no answer"
      doAssert st.plots[w].result.plots.len == 2
      doAssert st.plots[w].result.phaseMethod == ChooseReference
      doAssert st.plots[w].result.plots[1].title == "Instantaneous frequency"
      doAssert "not used" notin st.plots[w].result.note, st.plots[w].result.note
      doAssert st.plots[w].result.problem == "" and st.plots[w].reference == ""
      # Another interval gives the same reason as the correlation.
      var g = GeneratedReference(name: "envelope interval", law: rlLinear, f1Hz: 8, f2Hz: 40,
        durationMs: 200, dtMs: DtMs * 2, amplitude: 1)
      st.apply Command(kind: ckGenerateReference, refGenerate: g)
      doAssert st.settle(st.references.entries.anyIt(it.name == "envelope interval"))
      var other = ""
      for e in st.references.entries:
        if e.name == "envelope interval": other = e.id
      st.apply Command(kind: ckSelectReference, refId: other)
      doAssert st.settle(st.answered(w) and "not used" in st.plots[w].result.note),
        st.plots[w].result.note
      doAssert "the project's reference is " in st.plots[w].result.note and
        "this file is " in st.plots[w].result.note, st.plots[w].result.note
      doAssert st.plots[w].result.plots.len == 2
      doAssert st.plots[w].result.phaseMethod == ChooseReference
      doAssert st.plots[w].result.plots[1].title == "Instantaneous frequency"
      # A single archived sample is readable but cannot give a phase or frequency.
      let one = "one reference sample"
      st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: one, trace: base,
        fromMs: 0, toMs: 0))
      doAssert st.settle(st.references.entries.anyIt(it.name == one))
      let oneId = st.references.entries.filterIt(it.name == one)[0].id
      st.apply Command(kind: ckSelectReference, refId: oneId)
      doAssert st.settle(st.answered(w))
      doAssert st.plots[w].result.plots.len == 2 and
        st.plots[w].result.notUsed == "the reference has fewer than two samples",
        "the Envelope called a single reference sample usable"
      st.apply Command(kind: ckSelectReference, refId: again)

    block old_window_state:
      var problems: seq[string] = @[]
      var c = newCommand(ckPlotDisplay)
      decodeFields(parseJson("""{"kind":"plot display","plot":1,"plotParams":{
        "maxLagMs":120,"reference":7,"roles":{"reference":1}}}"""), c, problems)
      doAssert problems.len == 0, $problems
      doAssert c.plotParams.maxLagMs == 120 and c.plotParams.roles.reference == 1
      let params = toJson(c.plotParams)
      doAssert "reference" notin params, $params
    discard st.shutdown()

  block closed_file_keeps_the_old_curves:
    # A closed file's correlation keeps its result through another reference and None.
    # Showing the file again draws with the new choice in the unfrozen window.
    withFixtures fx:
      var st = initAppState()
      let path = fx.delayed()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let base = st.sessions[0].base
      let id = st.chooseStored(fx.dir / "refs", base, "the pilot")
      var g = GeneratedReference(name: "other pilot", law: rlLinear, f1Hz: 8, f2Hz: 40,
        durationMs: 200, dtMs: DtMs, amplitude: 1)
      st.apply Command(kind: ckGenerateReference, refGenerate: g)
      doAssert st.settle(st.references.entries.len >= 2), st.log[st.log.len - 1].text
      var other = ""
      for e in st.references.entries:
        if e.name == "other pilot": other = e.id
      doAssert other.len > 0, "the second reference was not stored"
      st.apply Command(kind: ckSelectReference, refId: id)
      let free = st.openCorr(@[base + 1])
      let held = st.openCorr(@[base + 2])
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[held].id,
        plotParams: st.plots[held].params, plotFrozen: true)
      doAssert st.settle(not st.plots[held].waiting and st.plots[free].result.plots.len > 0)
      let freeCurve = st.plots[free].result.plots[0].curves[0].ys
      let heldCurve = st.plots[held].result.plots[0].curves[0].ys
      let heldAsks = st.plots[held].asks
      st.apply Command(kind: ckClose, file: st.sessions[0].id)
      doAssert st.sessions.len == 0, "the file did not close"
      for choice in [other, ""]:
        st.apply Command(kind: ckSelectReference, refId: choice)
        doAssert st.plots[free].result.plots.len > 0, "a choice erased the closed correlation"
        doAssert st.plots[free].result.plots[0].curves[0].ys == freeCurve
        doAssert st.plots[free].reference == "the pilot", st.plots[free].reference
        doAssert st.plots[held].asks == heldAsks, "a frozen window followed a closed file"
        doAssert st.plots[held].result.plots[0].curves[0].ys == heldCurve
        doAssert st.plots[held].reference == "the pilot", st.plots[held].reference
      st.apply Command(kind: ckSelectReference, refId: other)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.answered(free) and
        st.plots[free].result.plots.len > 0 and st.plots[free].reference == "other pilot"),
        "showing the file again did not draw with the new choice"
      discard st.shutdown()

  block first_kept_trace_sets_the_interval:
    # The reader skips a killed or dead trace and uses the next one's
    # interval. The gate must do the same, or a live trace at the
    # reference's interval is refused.
    proc check(deadFirst: bool; why: string) =
      withFixtures fx:
        var st = initAppState()
        let path = fx.twoIntervals(deadFirst)
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut), why
        let base = st.sessions[0].base
        discard st.chooseStored(fx.dir / "refs", base + 1, "two ms")
        if not deadFirst:
          st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
            edited: @[base], on: true)
        let w = st.openCorr(@[base, base + 1])
        doAssert "the reference is " notin st.plots[w].result.problem, why & ": " &
          st.plots[w].result.problem
        doAssert st.plots[w].result.plots.len > 0, why & " drew nothing"
        doAssert st.plots[w].result.leftOut == 1, why & ": left out " &
          $st.plots[w].result.leftOut
        let lag = st.plots[w].result.peakLagMs(0)
        doAssert abs(lag) < 1e-2, why & " peaks at " & $lag & " ms"
        discard st.shutdown()
    check(false, "a killed first trace was refused")
    check(true, "a dead first trace was refused")

  block deleted_choice_does_not_claim_the_pilot:
    # Deleting the choice must not say a correlation then uses the file's
    # pilot. The log uses the none sentence. A vibrator note may keep the
    # pilot clause.
    withFixtures fx:
      var st = initAppState()
      let path = fx.delayed()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let base = st.sessions[0].base
      let id = st.chooseStored(fx.dir / "refs", base, "the pilot")
      let free = st.openCorr(@[base + 1])
      st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[base])
      let vib = st.plots.high
      doAssert st.plots[vib].view == avVibrator
      st.apply Command(kind: ckDeleteReference, refId: id)
      doAssert st.settle(st.chosenReference.len == 0 and st.plots[free].result.plots.len == 0),
        st.plots[free].result.problem
      var said = false
      for e in st.log:
        if "\"the pilot\"" in e.text and "no longer in the archive" in e.text:
          said = true
          doAssert "No reference is chosen. Choose one in References." in e.text, e.text
          doAssert "The choice is the recorded reference, or the aux reference." notin e.text,
            "the deletion log still claims the recorded reference: " & e.text
      doAssert said, "the deletion was not logged"
      doAssert "The choice is the recorded reference, or the aux reference." in
        st.plots[vib].goneNote, st.plots[vib].goneNote
      discard st.shutdown()

  block none_says_choose_one:
    # None is the choice's name. A correlation says to choose one in
    # References, and so does the log and the guide.
    const ChooseOne = "No reference is chosen. Choose one in References."
    doAssert NoReferenceChosen == ChooseOne, "none does not say to choose one: " &
      NoReferenceChosen
    doAssert NoneChoiceLabel == "None", NoneChoiceLabel
    doAssert "Vibrator plots then use the recorded reference, or the aux reference" in
      NoneChoiceTip, NoneChoiceTip
    doAssert "A correlation needs the project's reference" in NoneChoiceTip, NoneChoiceTip
    let root = currentSourcePath().parentDir.parentDir
    let guide = readFile(root / "docs/user/references.md")
    doAssert ChooseOne in guide, "the guide does not say to choose one"
    doAssert "**None**" in guide, "the guide still calls none From the file"
    doAssert "From the file" notin guide
    doAssert "Vibrator plots then use the recorded reference, or the aux reference" in guide
    let plotDoc = readFile(root / "docs/plot-window.md")
    doAssert ChooseOne in plotDoc, "the plot guide does not say to choose one"
    withFixtures fx:
      var st = initAppState()
      let rows = st.referenceDocs
      doAssert rows[roNone].label == NoneChoiceLabel,
        "the none row is not None: " & rows[roNone].label
      doAssert rows[roNone].explain == NoneChoiceTip, "the none tip is not the choice tip"
      for row in rows:
        doAssert "From the file" notin row.label, row.id & " label still says From the file"
        doAssert "From the file" notin row.explain, row.id & " tip still says From the file"
      st.readyArchive(fx.dir / "refs")
      doAssert st.settle(st.referencesLoaded)
      st.apply Command(kind: ckSelectReference, refId: "")
      var said = false
      for e in st.log:
        if e.text == ChooseOne: said = true
      doAssert said, "choosing none did not say to choose one"
      discard st.shutdown()

  block record_reference_close_keeps_its_title:
    withFixtures fx:
      var st = initAppState()
      defer: discard st.shutdown()
      st.readyArchive(fx.dir / "refs")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.delayed())
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.referencesLoaded)
      let base = st.sessions[0].base
      st.apply Command(kind: ckPilotReference, refFromRecord: PilotRule(name: "record reference",
        aux: true, trace: 1, startMs: 0, spanMs: 500))
      doAssert st.settle(st.references.entries.len == 1)
      st.apply Command(kind: ckSelectReference, refId: st.references.entries[0].id)
      let w = st.openCorr(@[base + 1])
      doAssert st.plots[w].result.plots.len > 0, st.plots[w].result.problem
      let title = st.plots[w].title
      st.apply Command(kind: ckClose, file: st.sessions[0].id)
      doAssert st.plots[w].result.problem == NoFilePilot, st.plots[w].result.problem
      doAssert st.plots[w].title == title, "closing the file erased the correlation title"

  block frozen_reopen_keeps_the_picture:
    # Reopen with options shifts the trace ids. A frozen correlation keeps
    # the picture it had; one that is not frozen is asked again.
    withFixtures fx:
      privateAccess(AppState)
      var st = initAppState()
      let path = fx.delayed()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1)
      st.apply Command(kind: ckFilter, panel: MainPanel, filter: TraceFilter(seismic: true))
      doAssert st.settle(st.panel(MainPanel).laidOut and st.panel(MainPanel).shown.len == 4)
      let base = st.sessions[0].base
      discard st.chooseStored(fx.dir / "refs", base, "the pilot")
      let free = st.openCorr(@[base + 2])
      # Detach the window from its seismic panel so a follow cannot ask for it.
      st.plots[free].panel = NoPanel
      let held = st.openCorr(@[base + 1])
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[held].id,
        plotParams: st.plots[held].params, plotFrozen: true)
      let freezing = st.openCorr(@[base + 2])
      st.plots[freezing].panel = NoPanel
      let following = st.openCorr(@[base + 1, base + 2, base + 3, base + 4])
      doAssert st.settle(not st.plots[held].waiting and st.plots[held].result.plots.len > 0 and
        st.plots[free].result.plots.len > 0)
      let heldCurve = st.plots[held].result.plots[0].curves[0].ys
      let heldAsks = st.plots[held].asks
      let heldGen = st.plots[held].result.gen
      let freeAsks = st.plots[free].asks
      let freeGen = st.plots[free].result.gen
      let freezingAsks = st.plots[freezing].asks
      let followingAsks = st.plots[following].asks
      let maxLag = if st.plots[free].params.maxLagMs == 40: 60.0 else: 40.0
      var warned = false
      # A reader's hold keeps the old close queued through adoption and carry-over.
      doAssert st.jobs.hold(path), "could not hold the open file"
      try:
        st.apply Command(kind: ckReopen, reopenPath: path,
          openChoice: OpenChoice(verifyAll: true))
        doAssert st.settle(st.sessions.len == 1 and st.sessions[0].base != base), "not reopened"
        doAssert st.jobs.list.anyIt(it.state == jsQueued and path in it.spec.exclusive),
          "the old close was not queued during carry-over"
        doAssert st.plots[free].asks == freeAsks, "the plot read through the queued close"
        doAssert not st.plots[held].waiting, "a frozen correlation was marked for another ask"
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[freezing].id,
          plotParams: st.plots[freezing].params, plotFrozen: true)
        doAssert not st.plots[freezing].waiting,
          "a frozen correlation was still waiting for the close"
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[following].id,
          plotParams: st.plots[following].params, plotFrozen: true)
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[following].id,
          plotParams: st.plots[following].params, plotFrozen: false)
        var params = st.plots[free].params
        params.maxLagMs = maxLag
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[free].id, plotParams: params)
        warned = st.log.anyIt("is not open any more, or busy: it shows what it had." in it.text)
      finally:
        doAssert st.jobs.release(path), "the test lost its reader's hold"
      doAssert st.settle(st.closing.len == 0 and not st.plots[free].waiting and
        not st.plots[following].waiting and
        st.panel(MainPanel).laidOut and st.panel(MainPanel).shown.len == 4),
        "the reopened file did not settle"
      doAssert st.plots[free].asks == freeAsks + 1,
        "reopen did not ask the unfrozen correlation again"
      doAssert st.plots[free].result.gen > freeGen and st.plots[free].result.plots.len > 0,
        "the unfrozen correlation did not draw the reopened file"
      doAssert st.plots[free].result.plots[0].xs[^1] == maxLag,
        "the deferred request did not use the new lag limit"
      doAssert st.plots[free].traces == @[st.sessions[0].base + 2]
      doAssert st.plots[following].asks == followingAsks + 1,
        "the following correlation was not asked exactly once"
      doAssert not warned,
        "changing deferred correlation options warned that the file was busy"
      doAssert st.plots[freezing].asks == freezingAsks, "a frozen correlation was asked again"
      doAssert st.plots[held].frozen
      doAssert st.plots[held].asks == heldAsks, "a frozen correlation was asked again"
      doAssert st.plots[held].result.gen == heldGen, "a frozen correlation was answered again"
      doAssert st.plots[held].result.plots[0].curves[0].ys == heldCurve,
        "a frozen correlation changed its curve"
      doAssert st.plots[held].traces[0] == st.sessions[0].base + 1,
        "the frozen window kept the old ids: " & $st.plots[held].traces
      template reportedTraces: JsonNode =
        parseJson(parseJson(st.stateReport(Frontend(),
          """{"parts": ["plots"]}"""))["content"][0]["text"].getStr)["plots"][held]["traces"]
      let reopenedTraces = %(@[st.sessions[0].base + 1])
      doAssert reportedTraces == reopenedTraces, "the report names the original file's ids"
      st.plots[held].panel = NoPanel
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[held].id,
        plotParams: st.plots[held].params, plotFrozen: false)
      doAssert not st.plots[held].waiting, "unfreezing an answered correlation marked it as waiting"
      doAssert reportedTraces == reopenedTraces, "unfreezing brought back the original file's ids"
      st.apply Command(kind: ckClose, file: st.sessions[0].id)
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[freezing].id,
        plotParams: st.plots[freezing].params, plotFrozen: false)
      doAssert not st.plots[freezing].waiting,
        "unfreezing after closing the replacement file marked the correlation as waiting"
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckOpenPlot, plotView: avCorrelation)
      let empty = st.plots.high
      doAssert st.plots[empty].result.awaiting, "the correlation should open without traces"
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[empty].id,
        plotParams: st.plots[empty].params, plotFrozen: true)
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[empty].id,
        plotParams: st.plots[empty].params, plotFrozen: false)
      doAssert not st.plots[empty].waiting, "an empty correlation was marked as waiting"
      discard st.shutdown()

  block length_and_interval_name_the_reference_they_mean:
    # The sentences say the reference they are about: the project's by default, the record's
    # own when the caller names it. Seen to fail with "the project's reference" in all of them.
    doAssert lengthRule(5, 10) == "the project's reference is shorter than the trace: it is " &
      "zero-padded (the same rule as the recorded reference, or the aux reference)"
    doAssert lengthRule(5, 10, "the aux reference") == "the aux reference is shorter than " &
      "the trace: it is zero-padded (the same rule as the project's reference)"
    doAssert lengthRule(10, 5, "the recorded reference") == "the recorded reference is " &
      "longer than the trace and is not cut (the same rule as the project's reference: the " &
      "shorter side is zero-padded)"
    doAssert lengthRule(5, 5, "the aux reference") == ""
    doAssert intervalRefusal(2.0, 4.0) == "the project's reference is 2 ms, this file is 4 ms"
    doAssert intervalRefusal(2.0, 4.0, "the aux reference") ==
      "the aux reference is 2 ms, this file is 4 ms"

  block no_pilot_for_a_reference_in_what_is_read:
    # A person or an agent never reads "pilot" for a reference: the agent's command kinds,
    # its documented parameters and the quoted words of the references window, the reference
    # chooser, the correlation labels, the output, slice and aux words. Allowed: the archive's
    # own stored keys "pilot" and "pilotAux" (a stored file's keys are not renamed) and the
    # format word of a SEG-D header (core/headers.nim, not scanned). Seen to fail with the
    # word back in `NoFilePilot` ("the pilot is taken from the record"), and with the literal
    # "the pilot is gone" in `core/reads/files.nim`, `core/flows/base.nim`, or
    # `core/flows/references.nim`, all reached by the folder scan below.
    for k in CommandKind:
      doAssert "pilot" notin ($k).toLowerAscii, "a command kind says pilot: " & $k
    let root = currentSourcePath().parentDir.parentDir
    for doc in ["docs/agent-control.md", "docs/plot-window.md", "docs/user/references.md"]:
      doAssert "pilot" notin readFile(root / doc).toLowerAscii, doc & " says pilot"
    for text in [NoFilePilot, NoneChoiceTip, referenceGone("x"), lengthRule(10, 5),
        lengthRule(5, 10), defaultPilotName(PilotRule(aux: true, trace: 1, spanMs: 100)),
        $raPilotShown]:
      doAssert "pilot" notin text.toLowerAscii, text
    var files = @[
      "core/references.nim", "core/state.nim", "core/appstate.nim", "core/command.nim",
      "core/analysisreader.nim", "core/analysis.nim", "core/vibdocs.nim",
      "core/outputdocs.nim", "core/outputtextdocs.nim", "core/outputbinarydocs.nim",
      "core/outputjobs.nim",
      "core/referencejobs.nim", "core/optiondocs.nim",
      "view/outputwords.nim", "view/cutwords.nim", "ui/imgui/references.nim",
      "ui/imgui/refoutput.nim", "ui/imgui/refstore.nim", "ui/imgui/refarchive.nim",
      "ui/imgui/refgenerate.nim",
      "ui/imgui/plotwindows.nim", "ui/imgui/vibsettings.nim", "ui/imgui/plotoutput.nim",
      "ui/imgui/plotfilters.nim",
      "ui/imgui/auxmarkmenu.nim",
      "ui/imgui/menus.nim"]
    for folder in ["reads", "flows", "references", "analysis"]:
      for path in walkDirRec(root / "src/viewSEG" / "core" / folder):
        if path.endsWith(".nim"):
          files.add path.relativePath(root / "src/viewSEG").replace('\\', '/')
    for file in files:
      for text in stringLiterals(root / "src/viewSEG" / file):
        if text.toLowerAscii.contains("pilot") and text notin ["pilot", "pilotAux"]:
          doAssert false, file & " says pilot in \"" & text & "\""
  echo "tcorrref: ok"

when isMainModule: main()
