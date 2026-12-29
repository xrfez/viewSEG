## The first-break overlay's geometry (`view/breakbars`) without a window: a line
## through the times where the traces are closer than a few pixels draws, in each
## pixel column, from the earliest to the latest time of its traces, so no trace's
## pick is dropped (2000 traces in 600 pixels) and a flagged trace is linked on its
## own; the bars of a trace whose time axis starts elsewhere than the plot's are
## where the plot draws its samples (its times moved by `shiftMs`).
##
## Seen to fail: with the line keeping one trace in four (as it first did),
## "trace 1 at 100.3 ms has no mark in its column"; with the shift left out,
## "trace 5's pick bar is at 24.0 px, the plot draws its sample at 14.0";
## with the edit shift left out of the pick bar, "trace 5's pick bar is at
## 20.3 px, the shifted trace is drawn at 21.9"; with the first-pass pick gated
## on a confidence (`firstConf`) the stimulus does not set, "the far-off marker
## did not move" and "the first-pass marker did not move". With the override join
## left out, "an override is not joined to its live pick". With stale marks drawn
## in outline, "a stale line-mode override has no dimmed ink".
## With stored marks added before the pick lines, "a pick line covers a stored mark".
## With the old cap of 2000 marked traces put back in line mode,
## "line mode draws 4000 ticks, wanted every mark".
## Using the picker's origin after filtering failed "model-to-pick link misses 120–148 ms"
## and displaced the verdict and the override in bar and line modes.
## With the far end of a flagged pick's bar left out in line mode, "the bar of flagged trace 0
## is not 4 px long at its own time" and "the picture zoomed out is not the one before hand picks".

import std/[assertions, math, strutils]
import viewSEG/core/[breakmodel, edits, firstbreaks, geometry, orientation, panels, session,
  viewport]
import std/options
import viewSEG/view/[breakbars, breakpaint]
import viewSEG/core/records/pickstore
from parseSEG import TraceKeys

proc breakGeometry(b: FirstBreaks; shown: openArray[int]; layout: PanelLayout; view: Viewport;
    m: Turn; plot: Rect; edits = FileEdits(); killed: seq[int] = @[];
    stored: openArray[PickMark]; basis = 0'u64): BreakGeometry =
  ## The marks with an agent's stored ones: they need no trace's start (`keys`), which only a
  ## hand pick is drawn from (tests/thandpick.nim).
  const noKeys: seq[TraceKeys] = @[]
  breakbars.breakGeometry(b, shown, layout, view, m, plot, edits = edits, killed = killed,
    stored = stored, keys = noKeys, basis = basis)

proc markY(g: BreakGeometry; kind: MarkKind; position: int): float32 =
  result = NaN
  for m in g.marks:
    if m.kind == kind and m.position == position: return m.a.y

proc overlayKey(e: FileEdits; traces: Slice[int]): BreakKey =
  ## What the overlay's job key stores from the edits: killed traces only.
  (SessionId(1), 0, 1, e.listIn(teKilled, traces), newSeq[uint8](), BreakModel(), pbAsRecorded)

proc made(n: int): FirstBreaks =
  result = FirstBreaks(state: bkDone, first: 0, dtMs: 2.0, modelled: n, used: n,
    pickMs: newSeq[float64](n), modelMs: newSeq[float64](n), confidence: newSeq[float64](n),
    shiftMs: newSeq[float64](n), flagged: newSeq[bool](n))
  for i in 0 ..< n:
    result.pickMs[i] = 100 + 0.3 * float64(i)
    result.modelMs[i] = result.pickMs[i]
    result.confidence[i] = 1

func mixed(h: var uint64; x: uint64) =
  ## FNV-1a over whole words.
  h = (h xor x) * 0x100000001b3'u64

proc main*() =
  let plot = Rect(pos: vec2(0, 0), size: vec2(600, 400))

  block filteredMarksAndLinks:
    var b = made(3)
    b.shiftMs = @[0.0, -50.0, -54.0]
    b.modelMs[1] = 120
    b.pickMs[1] = 140
    b.flagged[1] = true
    let shown = @[2, 1]
    let layout = PanelLayout(traces: 2, samples: 200, dtMs: 2, t0Ms: 50)
    let view = Viewport(traces: Span(lo: -0.5, hi: 1.5), timeMs: Span(lo: 0, hi: 400))
    var edits: FileEdits
    discard edits.setTimeShifts([1], 8.0, 2.0)
    let stored = @[PickMark(trace: 1, source: psAgent, verdict: pvBad,
      algorithmMs: some(140.0), pickMs: some(155.0))]
    var reversed = turnOf(orTimeAcross, firstAtTop = false)
    reversed.reversed[axTime] = true
    var misses: seq[string]
    for turn in [TimeDown, reversed]:
      let dense = turn.orientation == orTimeAcross
      let area = if dense: Rect(size: vec2(400, 4)) else: plot
      let g = breakGeometry(b, shown, layout, view, turn, area, edits = edits, stored = stored)
      doAssert g.lines == dense
      var links, overrides, verdicts = 0
      for mark in g.marks:
        if mark.trace == 1:
          let a = view.dataAt(area, mark.a, turn).tMs
          let z = view.dataAt(area, mark.b, turn).tMs
          case mark.kind
          of bmLink:
            inc links
            if abs(a - 120) > 0.01 or abs(z - 148) > 0.01:
              misses.add($turn.orientation & " model-to-pick link misses 120–148 ms")
          of bmRefused:
            inc verdicts
            if abs((a + z) / 2 - 148) > 0.01:
              misses.add($turn.orientation & " verdict misses the pick at 148 ms")
          of bmOverride:
            inc overrides
            if abs(z - 163) > 0.01 or min(abs(a - 163), abs(a - 148)) > 0.01:
              misses.add($turn.orientation & " override or its link misses its plot time")
          else: discard
      doAssert (links, overrides, verdicts) == (1, 2, 1)
    doAssert misses.len == 0, misses.join("\n")

  block lineKeepsEveryTrace:
    const n = 2000
    var b = made(n)
    b.pickMs[1001] += 400 # the planted trace, and the fit says so
    b.flagged[1001] = true
    var shown = newSeq[int](n)
    for i in 0 ..< n: shown[i] = i
    let layout = PanelLayout(traces: n, samples: 1000, dtMs: 2, t0Ms: 0)
    let view = Viewport(traces: Span(lo: -0.5, hi: n.float64 - 0.5),
      timeMs: Span(lo: 0, hi: 2000), columns: 600, rows: 400)
    let g = breakGeometry(b, shown, layout, view, TimeDown, plot)
    doAssert g.lines, "the traces are 0.3 px apart"
    var spans: array[600, (float32, float32)]
    for c in 0 ..< 600: spans[c] = (Inf.float32, -Inf.float32)
    var linked = false
    for m in g.marks:
      if m.kind == bmPick and m.position == -1:
        let c = int(m.a.x)
        spans[c] = (min(spans[c][0], min(m.a.y, m.b.y)), max(spans[c][1], max(m.a.y, m.b.y)))
      if m.kind == bmLink and m.trace == 1001: linked = true
    doAssert linked, "the flagged trace has no link"
    for t in 0 ..< n:
      let c = int(float32(t) * 600 / 2000)
      let y = float32(b.pickOf(t) * 400 / 2000)
      doAssert spans[c][0] - 0.7 <= y and y <= spans[c][1] + 0.7, "trace " & $t & " at " &
        $b.pickOf(t) & " ms has no mark in its column"

  block weakPicksAreLeftOutUnlessAsked:
    # Seen to fail: with the weak picks always drawn, "a weak pick has a bar" and "a weak pick
    # is in a line".
    for n in [40, 2000]:
      var b = made(n)
      var weak: seq[int]
      for i in 0 ..< n:
        if (n == 40 and i mod 4 == 0) or (n == 2000 and i in 1000 ..< 1500):
          b.confidence[i] = 0.1
          weak.add i
      var shown = newSeq[int](n)
      for i in 0 ..< n: shown[i] = i
      let layout = PanelLayout(traces: n, samples: 1000, dtMs: 2, t0Ms: 0)
      let view = Viewport(traces: Span(lo: -0.5, hi: n.float64 - 0.5),
        timeMs: Span(lo: 0, hi: 2000), columns: 600, rows: 400)
      let all = breakGeometry(b, shown, layout, view, TimeDown, plot)
      let some = breakGeometry(b, shown, layout, view, TimeDown, plot, showWeak = false)
      doAssert b.faintOf(weak[0]) and not b.faintOf(1)
      var (faintAll, faintSome, picksAll, picksSome) = (0, 0, 0, 0)
      for m in all.marks:
        if m.kind == bmPick:
          inc picksAll
          if m.faint: inc faintAll
      for m in some.marks:
        if m.kind == bmPick:
          inc picksSome
          if m.faint: inc faintSome
      if n == 40:
        doAssert all.lines == false and faintAll == 10 and picksAll == 40, $faintAll
        doAssert faintSome == 0 and picksSome == 30, "a weak pick has a bar: " & $picksSome
      else:
        doAssert all.lines and some.lines
        # a line through the strong picks only: it lacks the pixel columns the weak ones filled
        # (a quarter of the record, whose columns have no other pick)
        doAssert picksSome > 0 and picksSome < picksAll,
          "a weak pick is in a line: " & $picksSome & " of " & $picksAll
      # the models and the strong picks are the same
      var modelsAll, modelsSome = 0
      for m in all.marks:
        if m.kind == bmModel: inc modelsAll
      for m in some.marks:
        if m.kind == bmModel: inc modelsSome
      doAssert modelsAll == modelsSome

  block hiddenKindsDrawNothing:
    # Seen to fail: with the link drawn whenever the pick is, "a link with the model hidden".
    for k in [bmModel, bmPick]:
      doAssert k.shows(true, true)
    doAssert bmModel.shows(false, true) and not bmModel.shows(true, false)
    doAssert bmPick.shows(true, false) and not bmPick.shows(false, true)
    doAssert bmLink.shows(true, true), "no link with both shown"
    doAssert not bmLink.shows(true, false), "a link with the model hidden"
    doAssert not bmLink.shows(false, true), "a link with the picks hidden"
    for k in MarkKind:
      doAssert not k.shows(false, false), "a mark with both hidden"

  block barsWhereThePlotDrawsTheSample:
    var b = made(60)
    b.shiftMs[5] = -50 # its time axis starts 50 ms later than the plot's
    var shown = newSeq[int](60)
    for i in 0 ..< 60: shown[i] = i
    let layout = PanelLayout(traces: 60, samples: 1000, dtMs: 2, t0Ms: 0)
    let view = Viewport(traces: Span(lo: -0.5, hi: 59.5), timeMs: Span(lo: 0, hi: 2000),
      columns: 600, rows: 400)
    let g = breakGeometry(b, shown, layout, view, TimeDown, plot)
    doAssert not g.lines
    var got = NaN
    for m in g.marks:
      if m.kind == bmPick and m.position == 5: got = m.a.y
    let want = float32((b.pickMs[5] - 50) * 400 / 2000)
    doAssert abs(got - want) < 0.5, "trace 5's pick bar is at " & $got & " px, the plot " &
      "draws its sample at " & $want

  block barSizes:
    # Seen to fail: with the least left out of Medium, "a bar is 2.4 px on a dense record".
    for ui in [1'f32, 2]:
      doAssert barWidth(bzMedium, 3.2, ui) == 7 * ui, "a bar is " & $barWidth(bzMedium, 3.2, ui)
      doAssert barWidth(bzMedium, 20, ui) == 16, $barWidth(bzMedium, 20, ui)
      doAssert barWidth(bzMedium, 500, ui) == 40 * ui
      doAssert barWidth(bzSmall, 3.2, ui) < 3 and barWidth(bzLarge, 3.2, ui) == 10 * ui
    for k in [bmModel, bmPick]:
      doAssert barThickness(bzMedium, k, false, false) >= 3
      doAssert barThickness(bzSmall, k, false, false) < barThickness(bzLarge, k, false, false)
    var b = made(60)
    var shown = newSeq[int](60)
    for i in 0 ..< 60: shown[i] = i
    let layout = PanelLayout(traces: 60, samples: 1000, dtMs: 2, t0Ms: 0)
    let view = Viewport(traces: Span(lo: -0.5, hi: 59.5), timeMs: Span(lo: 0, hi: 2000),
      columns: 600, rows: 400)
    for size in BreakSize:
      let g = breakGeometry(b, shown, layout, view, TimeDown, plot, size)
      for m in g.marks:
        if m.kind == bmModel:
          doAssert abs((m.b.x - m.a.x) - barWidth(size, 10, 1)) < 0.01, $size
    let dense = breakGeometry(b, shown, layout, Viewport(traces: Span(lo: -0.5, hi: 59.5),
      timeMs: Span(lo: 0, hi: 2000), columns: 600, rows: 400), TimeDown,
      Rect(pos: vec2(0, 0), size: vec2(150, 400)))
    doAssert dense.lines, "2.5 px a trace: two lines, not dashes"

  block anEditShiftMovesThePickNotTheModel:
    # A +8 ms edit (4 samples at 2 ms) draws the pick 8 ms later. The stored
    # pick, the model, a zero shift, a reversal and a killed trace stay put.
    # Undo puts the bar back; the job key, which stores killed traces only, does not change.
    # Trace 4 is far off (first pass 80 ms, guided 200). Trace 9 is compared on its
    # first-pass pick (60 ms, guided 180). Neither sets `firstConf`: the shown pick
    # is `firstMs`, and the marker is that time plus the edit.
    var b = made(60)
    b.rule.farOff = newSeq[bool](60)
    b.rule.farOff[4] = true
    b.rule.firstPick = newSeq[bool](60)
    b.rule.firstPick[9] = true
    b.geometry.firstMs = newSeq[float64](60)
    for i in 0 ..< 60: b.geometry.firstMs[i] = b.pickMs[i]
    b.geometry.firstMs[4] = 80.0
    b.pickMs[4] = 200.0
    b.geometry.firstMs[9] = 60.0
    b.pickMs[9] = 180.0
    let stored = b.pickMs[5]
    var shown = newSeq[int](60)
    for i in 0 ..< 60: shown[i] = i
    let layout = PanelLayout(traces: 60, samples: 1000, dtMs: 2, t0Ms: 0)
    let view = Viewport(traces: Span(lo: -0.5, hi: 59.5), timeMs: Span(lo: 0, hi: 2000),
      columns: 600, rows: 400)
    let today = breakGeometry(b, shown, layout, view, TimeDown, plot)
    var e: FileEdits
    let traces = 0 .. 59
    let key0 = overlayKey(e, traces)
    discard e.setTimeShifts([5], 8.0, 2.0)
    doAssert e.shiftOf(5) == 8.0 and b.pickMs[5] == stored, "the stored pick moved"
    doAssert b.pickOf(5) == stored, "file-time pickOf took the edit"
    doAssert overlayKey(e, traces) == key0, "a shift changed the pick key"
    let g = breakGeometry(b, shown, layout, view, TimeDown, plot, edits = e)
    let want = float32((stored + 8.0) * 400 / 2000)
    let got = markY(g, bmPick, 5)
    doAssert abs(got - want) < 0.5, "trace 5's pick bar is at " & $got &
      " px, the shifted trace is drawn at " & $want
    doAssert abs(markY(g, bmModel, 5) - markY(today, bmModel, 5)) < 0.5, "the model moved"
    doAssert "pick 109.5 ms" in b.readoutText(5, e), b.readoutText(5, e)
    doAssert "model 101.5 ms" in b.readoutText(5, e), b.readoutText(5, e)
    discard e.undo()
    doAssert e.shiftOf(5) == 0.0 and overlayKey(e, traces) == key0, "undo changed the key"
    let back = breakGeometry(b, shown, layout, view, TimeDown, plot, edits = e)
    doAssert abs(markY(back, bmPick, 5) - markY(today, bmPick, 5)) < 0.5,
      "undo did not move the bar back"
    doAssert "pick 101.5 ms" in b.readoutText(5, e), b.readoutText(5, e)
    discard e.setTimeShifts([6], 0.0, 2.0)
    discard e.change(teReversed, [7], true)
    discard e.change(teKilled, [8], true)
    discard e.setTimeShifts([8], 8.0, 2.0)
    discard e.setTimeShifts([4], 8.0, 2.0)
    discard e.setTimeShifts([9], 8.0, 2.0)
    let later = breakGeometry(b, shown, layout, view, TimeDown, plot, edits = e)
    doAssert abs(markY(later, bmPick, 6) - markY(today, bmPick, 6)) < 0.5, "shift 0 moved"
    doAssert abs(markY(later, bmPick, 7) - markY(today, bmPick, 7)) < 0.5, "a reversal moved"
    doAssert abs(markY(later, bmPick, 8) - markY(today, bmPick, 8)) < 0.5,
      "a killed trace moved"
    # a trace a project rule kills (its list is `killed`) is not moved either
    let ruled = breakGeometry(b, shown, layout, view, TimeDown, plot, edits = e, killed = @[9])
    doAssert abs(markY(ruled, bmPick, 9) - markY(today, bmPick, 9)) < 0.5,
      "a rule-killed trace moved"
    doAssert abs(markY(later, bmPick, 9) - markY(today, bmPick, 9)) > 0.5, "the shift is no test"
    doAssert displayShiftMs(e, 9, 2.0, ruleKilled = true) == 0.0 and
      displayShiftMs(e, 9, 2.0) != 0.0, "the readout's shift ignores a rule's kill"
    let far = float32((80.0 + 8.0) * 400 / 2000)
    doAssert abs(markY(later, bmPick, 4) - far) < 0.5, "the far-off marker did not move"
    doAssert b.pickOf(4) == 80.0 and b.pickMs[4] == 200.0, "the stored far-off pick changed"
    doAssert abs(b.differenceMs(4) - (b.pickOf(4) - b.modelOf(4))) < 1e-9
    doAssert "pick 88.0 ms" in b.readoutText(4, e), b.readoutText(4, e)
    let passed = float32((60.0 + 8.0) * 400 / 2000)
    doAssert abs(markY(later, bmPick, 9) - passed) < 0.5, "the first-pass marker did not move"
    doAssert b.pickOf(9) == 60.0 and b.pickMs[9] == 180.0, "the stored first-pass pick changed"
    doAssert "pick 68.0 ms" in b.readoutText(9, e), b.readoutText(9, e)
    doAssert overlayKey(e, traces).killed == @[8], "the key stored more than the kill"

  block storedMarks:
    ## A stored mark sits on its trace's live pick (a verdict) or at its own time (an
    ## override), both moved as the pick is, in outline when `staleOf` says so.
    var b = made(60)
    var shown = newSeq[int](60)
    for i in 0 ..< 60: shown[i] = i
    let layout = PanelLayout(traces: 60, samples: 1000, dtMs: 2, t0Ms: 0)
    let view = Viewport(traces: Span(lo: -0.5, hi: 59.5), timeMs: Span(lo: 0, hi: 2000),
      columns: 600, rows: 400)
    const basis = 7'u64
    func mark(trace: int; verdict: PickVerdict; b: FirstBreaks; pickMs = none(float64);
        basis = basis; algo = float64.low): PickMark =
      PickMark(trace: int64(trace), source: psAgent, verdict: verdict, pickMs: pickMs,
        reason: "r", basis: basis,
        algorithmMs: some(if algo == float64.low: b.pickOf(trace) else: algo))
    func ofKind(g: BreakGeometry; kind: MarkKind; position: int): seq[BreakMark] =
      for m in g.marks:
        if m.kind == kind and m.position == position: result.add m
    let plain = breakGeometry(b, shown, layout, view, TimeDown, plot)
    for m in plain.marks: doAssert not m.kind.isStored, "a stored kind without stored marks"
    # kept: two ticks along time at the ends of the pick's bar; refused one across its
    # centre; cannot judge a half-length one
    let rows = @[mark(3, pvGood, b), mark(4, pvBad, b), mark(5, pvCannotJudge, b)]
    let g = breakGeometry(b, shown, layout, view, TimeDown, plot, stored = rows, basis = basis)
    let pickBar = g.ofKind(bmPick, 3)[0]
    let kept = g.ofKind(bmKept, 3)
    doAssert kept.len == 2 and not kept[0].stale, "a kept mark is two ticks: " & $kept.len
    doAssert abs(kept[0].a.x - pickBar.a.x) < 0.01 and abs(kept[1].a.x - pickBar.b.x) < 0.01,
      "the ticks are not at the ends of the pick's bar"
    doAssert abs((kept[0].a.y + kept[0].b.y) / 2 - pickBar.a.y) < 0.01, "not on the pick"
    doAssert kept[0].a.x == kept[0].b.x, "a tick runs along time"
    let refused = g.ofKind(bmRefused, 4)
    doAssert refused.len == 1 and abs(refused[0].a.x - (g.ofKind(bmPick, 4)[0].a.x +
      g.ofKind(bmPick, 4)[0].b.x) / 2) < 0.01, "a refusal is one tick across the centre"
    let unjudged = g.ofKind(bmUnjudged, 5)
    doAssert unjudged.len == 1 and abs(abs(unjudged[0].b.y - unjudged[0].a.y) * 2 -
      abs(refused[0].b.y - refused[0].a.y)) < 0.01, "cannot judge is half a refusal's length"
    # stale: another basis, or another live pick
    let other = breakGeometry(b, shown, layout, view, TimeDown, plot, stored = rows,
      basis = basis + 1)
    doAssert other.ofKind(bmKept, 3)[0].stale, "another basis is not stale"
    let moved = @[mark(3, pvGood, b, algo = 5000.0)]
    doAssert breakGeometry(b, shown, layout, view, TimeDown, plot, stored = moved,
      basis = basis).ofKind(bmKept, 3)[0].stale, "another live pick is not stale"
    let mixed = @[rows[0], rows[1], mark(5, pvCannotJudge, b, basis = basis + 1)]
    doAssert b.staleIn(mixed, 3..5, basis), "the key misses a stale mark at the record's end"
    doAssert not b.staleIn(mixed, 3..4, basis), "the key sees a stale mark after this record"
    doAssert not b.staleIn(mixed, 6..9, basis), "the key sees a stale mark before this record"
    doAssert not FirstBreaks().staleIn(mixed, 3..5, basis), "the key judges unfinished picks"
    doAssert b.staleIn(moved, 3..3, basis), "the key misses a changed live pick"
    # no live pick: the verdict sits at the time it judged, stale
    var noPick = made(60)
    noPick.pickMs[3] = NaN
    let lost = @[mark(3, pvBad, b)]
    let gl = breakGeometry(noPick, shown, layout, view, TimeDown, plot, stored = lost,
      basis = basis)
    doAssert gl.ofKind(bmRefused, 3).len == 1 and gl.ofKind(bmRefused, 3)[0].stale,
      "a verdict without a live pick is not drawn stale"
    # an override: its own bar, moved by the edit shift as the pick is, none on a killed trace
    var e: FileEdits
    discard e.setTimeShifts([5, 8, 9], 8.0, 2.0)
    discard e.change(teKilled, [8], true)
    let over = @[mark(5, pvGood, b, some(150.0)), mark(6, pvNone, b, some(150.0)),
      mark(8, pvNone, b, some(150.0)), mark(9, pvNone, b, some(150.0))]
    let go = breakGeometry(b, shown, layout, view, TimeDown, plot, edits = e, killed = @[9],
      stored = over, basis = basis)
    doAssert abs(go.ofKind(bmOverride, 5)[0].a.y - float32((150.0 + 8.0) * 400 / 2000)) < 0.5,
      "the override is not moved by the shift"
    doAssert abs(go.ofKind(bmOverride, 6)[0].a.y - float32(150.0 * 400 / 2000)) < 0.5,
      "an unshifted override is not at its own time"
    doAssert go.ofKind(bmOverride, 8).len == 0, "an override on a killed trace"
    doAssert go.ofKind(bmOverride, 9).len == 0, "an override on a trace a rule kills"
    # a live pick at 100.3 ms and an override at 350 ms are joined in the stored ink
    let joined = @[mark(1, pvNone, b, some(350.0))]
    let gj = breakGeometry(b, shown, layout, view, TimeDown, plot, stored = joined,
      basis = basis)
    var link = false
    for m in gj.marks:
      if m.kind == bmOverride and abs(m.a.y - m.b.y) > 1 and abs(m.a.x - m.b.x) < 0.01:
        link = true
    doAssert link, "an override is not joined to its live pick"
    doAssert bmOverride.shows(true, false), "the join is hidden when the model is"
    var gone = made(60)
    gone.pickMs[1] = NaN
    let gn = breakGeometry(gone, shown, layout, view, TimeDown, plot, stored = joined,
      basis = basis)
    var dangling = false
    for m in gn.marks:
      if m.kind == bmOverride and abs(m.a.y - m.b.y) > 1: dangling = true
    doAssert not dangling, "an override with no live pick is joined"
    # picks hidden: no stored kind is shown; the overlay's other switches leave them be
    for k in bmKept .. bmOverride:
      doAssert not k.shows(false, true) and k.shows(true, false), "a stored mark and the picks"
    # a line (3000 traces in 600 pixels) draws every marked trace on its own
    const n = 3000
    let big = made(n)
    var all = newSeq[int](n)
    for i in 0 ..< n: all[i] = i
    var many: seq[PickMark]
    for i in 0 ..< n: many.add mark(i, pvGood, big)
    let lay = PanelLayout(traces: n, samples: 1000, dtMs: 2, t0Ms: 0)
    let vw = Viewport(traces: Span(lo: -0.5, hi: n.float64 - 0.5),
      timeMs: Span(lo: 0, hi: 2000), columns: 600, rows: 400)
    let gm = breakGeometry(big, all, lay, vw, TimeDown, plot, stored = many, basis = basis)
    doAssert gm.lines
    var ticks = 0
    for m in gm.marks:
      if m.kind == bmKept: inc ticks
      elif m.kind == bmPick:
        doAssert ticks == 0, "a pick line covers a stored mark"
    doAssert ticks == 2 * n, "line mode draws " & $ticks & " ticks, wanted every mark"
    # 10,000 keptRows verdicts on a 12,000-trace record: all 20,000 ticks are seen
    const nBig = 12000
    var huge = made(nBig)
    for i in 0 ..< nBig: # every pick inside the 2000 ms window
      huge.pickMs[i] = 100 + 0.1 * float64(i)
      huge.modelMs[i] = huge.pickMs[i]
    var allBig = newSeq[int](nBig)
    for i in 0 ..< nBig: allBig[i] = i
    var keptRows: seq[PickMark]
    for i in 0 ..< 10000: keptRows.add mark(i, pvGood, huge)
    let layBig = PanelLayout(traces: nBig, samples: 1000, dtMs: 2, t0Ms: 0)
    let vwBig = Viewport(traces: Span(lo: -0.5, hi: nBig.float64 - 0.5),
      timeMs: Span(lo: 0, hi: 2000), columns: 600, rows: 400)
    let gBig = breakGeometry(huge, allBig, layBig, vwBig, TimeDown, plot, stored = keptRows,
      basis = basis)
    ticks = 0
    for m in gBig.marks:
      if m.kind == bmKept: inc ticks
    doAssert gBig.lines and ticks == 20000, "line mode draws " & $ticks & " of 20000 ticks"
    let verdicts = rows & @[mark(6, pvNone, b, some(350.0))]
    for lines in [false, true]:
      let (picks, order, layout, view) = if lines: (big, all, lay, vw) else: (b, shown, layout, view)
      let current = breakGeometry(picks, order, layout, view, TimeDown, plot, stored = verdicts,
        basis = basis)
      let stale = breakGeometry(picks, order, layout, view, TimeDown, plot, stored = verdicts,
        basis = basis + 1)
      doAssert current.lines == lines and stale.lines == lines
      var kinds: set[MarkKind]
      var overrides = 0
      for i, m in current.marks:
        if m.kind.isStored:
          kinds.incl m.kind
          if m.kind == bmOverride: inc overrides
          let old = stale.marks[i]
          doAssert old.a == m.a and old.b == m.b, $m.kind & " changes shape when stale"
          doAssert m.markOpacity == 1'f32 and old.markOpacity == 0.7'f32,
            $m.kind & " does not use the stale shade"
      doAssert kinds == {bmKept .. bmOverride} and overrides == 2,
        "the verdicts, override and join must all be present"
    # Real line-mode size: a 1.8 px override and its join, scale 1.
    let one = @[mark(1, pvNone, big, some(350.0))]
    let cur = breakGeometry(big, all, lay, vw, TimeDown, plot, stored = one, basis = basis)
    let old = breakGeometry(big, all, lay, vw, TimeDown, plot, stored = one, basis = basis + 1)
    doAssert cur.lines and old.lines, "3000 traces in 600 px is not line mode"
    proc picture(g: BreakGeometry): seq[Rgba] =
      result = newSeq[Rgba](600 * 400)
      let paper = Rgba(r: 255, g: 255, b: 255, a: 255)
      for p in result.mitems: p = paper
      result.paintMarks(600, 400, g, bzMedium, 1, true, false,
        Rgba(r: 0, g: 0, b: 0, a: 255), Rgba(r: 0, g: 0, b: 255, a: 255),
        Rgba(r: 0, g: 255, b: 0, a: 255))
    let now = cur.picture
    let was = old.picture
    let green = Rgba(r: 0, g: 255, b: 0, a: 255)
    var dimmed = false
    for i in 0 ..< now.len:
      if now[i] == green and was[i].g == 255 and was[i].r in 1'u8..254'u8:
        dimmed = true
    doAssert dimmed, "a stale line-mode override has no dimmed ink"

  echo "tbreakbars: ok"

  block sameAsBeforeHandPicks:
    ## Without a hand pick the bars, the marks and the picture are the ones drawn before the
    ## program had hand picks: `want` was printed by this block on the code of 7e1953b16.
    ## Every position is a whole number of quarter pixels, or 0.6 px or a bar's half away from
    ## one, so rounding to an eighth gives one number on every machine.
    const n = 1600
    const basis = 7'u64
    var b = made(n)
    var shown = newSeq[int](n)
    for i in 0 ..< n:
      shown[i] = i
      b.modelMs[i] = 100 + 0.25 * float64(i div 2)
      b.pickMs[i] = b.modelMs[i] + 0.25 * float64(i mod 5)
      if i mod 100 == 0: # 16 off the model
        b.pickMs[i] += 80
        b.flagged[i] = true
      elif i mod 7 == 0: b.confidence[i] = 0.1
    var e: FileEdits
    discard e.setTimeShifts([410, 510], 8.0, 2.0)
    discard e.change(teKilled, [420], true)
    var rows: seq[PickMark]
    for i in countup(402, 440, 6):
      rows.add PickMark(trace: int64(i), source: psAgent, reason: "r", basis: basis,
        verdict: [pvGood, pvBad, pvCannotJudge][i div 6 mod 3], algorithmMs: some(b.pickOf(i)),
        pickMs: if i mod 4 == 0: some(300.0) else: none(float64))
    let layout = PanelLayout(traces: n, samples: 1000, dtMs: 1, t0Ms: 0)
    let plot = Rect(pos: vec2(0, 0), size: vec2(800, 512))
    for (name, traces, want) in [
        ("zoomed out", Span(lo: -0.5, hi: 1599.5),
          (1645, 519312505082184837'u64, 3000426104042033591'u64)),
        ("zoomed in", Span(lo: 399.5, hi: 439.5),
          (94, 12919254942967027377'u64, 14978982793081267609'u64))]:
      let view = Viewport(traces: traces, timeMs: Span(lo: 0, hi: 512), columns: 800, rows: 512)
      let g = breakGeometry(b, shown, layout, view, TimeDown, plot, edits = e, stored = rows,
        basis = basis)
      doAssert g.lines == (name == "zoomed out")
      if g.lines:
        for m in g.marks:
          if m.kind == bmPick and m.position >= 0:
            doAssert abs(m.b.x - m.a.x - 4) < 0.01 and m.a.y == m.b.y and
              abs(m.a.y - float32(b.pickOf(m.trace))) < 0.01,
              "the bar of flagged trace " & $m.trace & " is not 4 px long at its own time"
      var marks, picture = 0xcbf29ce484222325'u64
      for m in g.marks:
        marks.mixed uint64(ord(m.kind) * 8 + ord(m.faint) * 4 + ord(m.heavy) * 2 + ord(m.stale))
        for x in [m.position, m.trace]: marks.mixed cast[uint64](int64(x))
        for x in [m.a.x, m.a.y, m.b.x, m.b.y]: marks.mixed cast[uint64](int64(round(x * 8)))
      var pixels = newSeq[Rgba](800 * 512)
      for p in pixels.mitems: p = Rgba(r: 255, g: 255, b: 255, a: 255)
      pixels.paintMarks(800, 512, g, bzMedium, 1, true, true, Rgba(r: 0, g: 0, b: 0, a: 255),
        Rgba(r: 0, g: 0, b: 255, a: 255), Rgba(r: 0, g: 255, b: 0, a: 255))
      for p in pixels:
        picture.mixed (uint64(p.r) shl 16) or (uint64(p.g) shl 8) or uint64(p.b)
      let got = (g.marks.len, marks, picture)
      doAssert got[0] == want[0] and marks == want[1],
        "the marks " & name & " are not the ones before hand picks: " & $got
      doAssert picture == want[2],
        "the picture " & name & " is not the one before hand picks: " & $got

when isMainModule:
  main()
