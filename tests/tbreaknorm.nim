## The display scope "each trace, around the first break" (`core/breaknorm`, `refreshAround`
## in `core/state`, the reader's `scaleRowsToWindows`), headless:
##
## - the centre of a trace's window: its model time; else interpolated from the nearest
##   modelled neighbours in the order shown when both lie within 5 places; else none (the
##   whole trace); gaps of 9 and 10 traces and those at either end show the 5 and the 6;
## - the window: clamped to the samples held, none under 8 samples, in the time base of the
##   plot (sample 0 at the axis' start, a block that starts at a later sample); a statistic of
##   zero leaves the trace as it is;
## - on a synthetic shot with a weak onset and a burst 20 times stronger 60 ms later (four
##   traces with no offset): with "each trace" the onset's excursion is under a tenth of the
##   burst's; with the scope, over a window that holds the onset only, the onset is drawn at
##   the normalised level (1) on every modelled trace, on the traces with no offset that have
##   neighbours both sides (interpolated), and on traces that start 40 ms later on their own
##   axis (the window sits where the model bar is drawn); the last trace has no neighbour on
##   one side and is scaled on the whole trace; the record's count says 1 of 60;
## - a model that changes (a given one) moves the windows with it; a pan makes no new
##   windows;
## - no offsets, no model: each trace, and the label says so in words.
##
## Seen to fail: with the centre rule not interpolating, "trace 10: the onset is drawn at
## 0.05"; with the window not clamped to the held samples, the clamp checks; with the
## alignment shift left out of a centre (`refreshAround`), "a later-starting trace: the onset
## is drawn at 0.04"; with the model's revision left out of the windows' signature, "the
## windows did not follow the model"; with the whole-trace fallback left out for a window of
## fewer than 8 samples, the span checks; with the label not saying the fallback, "no model:
## the label"; with the gap 4 or 6 places instead of 5, "the gaps: (mode: on, traces: 60,
## whole: 30" and "whole: 25"; with the picker's origin (`shiftOf`) instead of the plot's
## (`plotShift`) in a centre, "first trace at 40.0 ms, killed and hidden, trace 3: drawn at 0.11"
## (11.1 when it starts 40 ms earlier) and "fitted, trace 3: the window is at 108.1 ms, the model
## bar at 68.1".

import std/[math, options, os, sequtils, strutils]
import parseSEG
import processSEG/core/workspace
import processSEG/gain/gain
from processSEG/qc/breakline import fillGaps
import viewSEG/core/[breakmodel, breaknorm, firstbreakjobs, firstbreaks, gainlabel, geometry,
  jobs, orientation, panels, sorting]
import viewSEG/core/state
from viewSEG/core/flows/panelviews import aroundSpecOf
import utils/[aroundfiles, fixtures, waiting, tilefixtures]
from utils/breakfiles import customShot

var
  holdBreaks, breaksHeld: Gate

proc breaksHook(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  ## Holds the first-break job at its phase: the model changes while the picks are made.
  discard id
  if phase != "picking and fitting the first breaks" or back: return
  breaksHeld.open()
  var n = 0
  while not holdBreaks.isOpen and n < 30000:
    sleep 1
    inc n

const
  Nan = NaN
  TrueModel = BreakModel(source: bmGiven, v1: 2500, interceptMs: 20)
    ## the shot's own: 20 ms and 0.4 ms a metre

proc pure() =
  block centreRule:
    # positions 0 .. 11: a model time at 0 .. 3, then a gap of 3 (1 .. 3 near both sides),
    # a gap of 7 (too far for either side), and the last two with none to their right
    var own = newSeq[float64](12)
    for i in 0 ..< 12: own[i] = Nan
    for i in [0, 1, 5, 6, 7]: own[i] = 100.0 + 10 * float64(i)
    let (c, n) = fillGaps(own, MaxNeighbourGap)
    doAssert c[0] == 100 and c[5] == 150, "a trace's own model time is its centre"
    doAssert c[2] == 120 and c[3] == 130 and c[4] == 140 and n == 3,
      "interpolated by position: " & $c[2 .. 4] & ", " & $n
    for i in 8 .. 11: doAssert c[i].isNaN, "trace " & $i & " has a neighbour only to its left"
    var far = newSeq[float64](20)
    for i in 0 ..< 20: far[i] = Nan
    (far[0], far[19]) = (10.0, 20.0)
    let (c2, n2) = fillGaps(far, MaxNeighbourGap)
    for i in 1 .. 18: doAssert c2[i].isNaN, "neighbours more than 5 places off: trace " & $i
    doAssert n2 == 0
    let six = fillGaps([0.0, Nan, Nan, Nan, Nan, Nan, Nan, 70.0], MaxNeighbourGap).times
    doAssert abs(six[2] - 20) < 1e-9 and abs(six[5] - 50) < 1e-9,
      "both neighbours 5 places off or less"
    doAssert six[1].isNaN and six[6].isNaN, "a neighbour 6 places off is too far"
    let endless = fillGaps([10.0, Inf, 30, -Inf, Nan, 60], MaxNeighbourGap)
    doAssert endless.times == [10.0, 20, 30, 40, 50, 60] and endless.filled == 3,
      "an infinite time is a gap: " & $endless
    # the entries: ascending by trace, whatever the order shown
    let shown = [7, 3, 5]
    let e = entriesAround(shown, [70.0, Nan, 50.0])
    doAssert e.len == 2 and e[0].trace == 5 and e[1].trace == 7, $e
    doAssert e.centreOf(7) == 70 and e.centreOf(3).isNaN and e.centreOf(99).isNaN

  block theWindowIsClampedAndInThePlotsTimeBase:
    # sample 0 at 0 ms, 2 ms apart, 1000 samples held: 20 ms before and 100 ms after 400 ms
    let w = windowSpan(400, 20, 100, 0, 2, 0, 1000)
    doAssert w == 190 .. 250, $w
    # the plot's axis starts at -100 ms: the same time is 250 samples in
    doAssert windowSpan(400, 20, 100, -100, 2, 0, 1000) == 240 .. 300
    # a block that starts at sample 100: column 0 is sample 100
    doAssert windowSpan(400, 20, 100, 0, 2, 100, 600) == 90 .. 150
    # clamped to the block
    doAssert windowSpan(10, 20, 100, 0, 2, 0, 1000) == 0 .. 55, $windowSpan(10, 20, 100, 0, 2, 0, 1000)
    doAssert windowSpan(1990, 20, 100, 0, 2, 0, 1000) == 985 .. 999
    # under 8 samples: none (the whole trace)
    doAssert windowSpan(400, 4, 4, 0, 2, 0, 1000).a > windowSpan(400, 4, 4, 0, 2, 0, 1000).b
    doAssert windowSpan(2010, 20, 100, 0, 2, 0, 1000).a >
      windowSpan(2010, 20, 100, 0, 2, 0, 1000).b, "a window of 5 samples after clamping"
    doAssert windowSpan(5000, 20, 100, 0, 2, 0, 1000).a > windowSpan(5000, 20, 100, 0, 2, 0,
      1000).b, "a window past the trace"
    doAssert windowSpan(Nan, 20, 100, 0, 2, 0, 1000).a > 0
    # 0 before and 10 ms after, at 2 ms: 6 samples, too few
    let tiny = windowSpan(400, 0, 10, 0, 2, 0, 1000)
    doAssert tiny.a > tiny.b, "a window of 6 samples is none: " & $tiny
    # past the record's end: none
    let late = windowSpan(5000, 20, 40, 0, 2, 0, 1000)
    doAssert late.a > late.b
    doAssert windowSpan(400, 20, 100, 0, 0, 0, 1000).a > 0

  block theScaleAndItsFallbacks:
    var ws = initWorkspace()
    var x = newSeq[float32](100)
    for i in 40 ..< 60: x[i] = 0.5 * (if i mod 2 == 0: 1 else: -1)
    x[90] = 10
    doAssert x.scaleToWindow(30 .. 70, normMax, 99, ws)
    doAssert abs(abs(x[41].float64) - 1) < 1e-6 and abs(x[90].float64 - 20) < 1e-5,
      "the whole trace is scaled by the window's statistic: " & $x[41]
    var y = newSeq[float32](100)
    y[90] = 5
    doAssert not y.scaleToWindow(10 .. 50, normRms, 99, ws) and y[90] == 5,
      "a window of zeros leaves the trace"
    y[20] = Inf
    doAssert not y.scaleToWindow(10 .. 50, normMax, 99, ws) and y[90] == 5, "a level of Inf"
    doAssert not y.scaleToWindow(10 .. 200, normMax, 99, ws), "a window past the trace"
    for stat in [normMax, normRms, normPercentile]:
      var z = newSeq[float32](100)
      for i in 30 ..< 50: z[i] = float32(i - 29) * (if i mod 2 == 0: 1 else: -1)
      z[80] = 1000
      doAssert z.scaleToWindow(25 .. 55, stat, 90, ws)
      var level = 0.0
      var sum = 0.0
      var mags: seq[float64]
      for i in 25 .. 55:
        level = max(level, abs(z[i].float64))
        sum += z[i].float64 * z[i].float64
        mags.add abs(z[i].float64)
      case stat
      of normMax: doAssert abs(level - 1) < 1e-5, "peak " & $level
      of normRms: doAssert abs(sqrt(sum / 31) - 1) < 1e-5, "rms " & $sqrt(sum / 31)
      of normPercentile: doAssert level >= 1 and level < 1.3, "percentile " & $level

proc main(st: AppState): lent Panel = st.panel(MainPanel)

proc shown(st: AppState): lent seq[Tile] = st.tiles(st.findPanel(MainPanel))

proc answered(st: AppState): bool =
  st.shown.len > 0 and st.shown.lastTile.request == st.main.pending and
    st.main.pending.gen == st.main.requestGen

proc rowOf(t: Tile; trace: int): int =
  for r, x in t.traces:
    if x == trace: return r
  -1

proc peak(t: Tile; trace: int; fromMs, toMs: float64): float64 =
  ## The largest |x| of trace `trace`'s row of the tile between the times.
  let row = t.rowOf(trace)
  for i in 0 ..< t.columns:
    let ms = t.timeOf(float64(i))
    if ms >= fromMs and ms < toMs:
      result = max(result, abs(float64(t.data[row * t.columns + i])))

proc rms(t: Tile; trace: int; fromMs, toMs: float64): float64 =
  ## The RMS of trace `trace`'s row between the times.
  let row = t.rowOf(trace)
  var n = 0
  for i in 0 ..< t.columns:
    let ms = t.timeOf(float64(i))
    if ms >= fromMs and ms < toMs:
      result += float64(t.data[row * t.columns + i]) ^ 2
      inc n
  sqrt(result / float64(max(n, 1)))

proc onset(st: AppState; row: int; aligned = false): float64 =
  ## How far trace `row`'s onset swings, drawn, where the onset is drawn.
  let at = arrivalMs(row) - (if aligned and row in LaterStart: LaterMs else: 0.0)
  st.shown.lastTile.peak(row, at - 5, at + 50)

proc burst(st: AppState; row: int; aligned = false): float64 =
  let at = arrivalMs(row) - (if aligned and row in LaterStart: LaterMs else: 0.0)
  st.shown.lastTile.peak(row, at + 60, at + 120)

proc scope(st: var AppState; around: bool; before = DefaultAroundBeforeMs;
    after = DefaultAroundAfterMs; model = TrueModel; stat = normMax) =
  ## The scope at the defaults (20 ms before, 40 ms after) unless a test says otherwise.
  var d = st.main.layers[0].display
  d.gain = dgNormalized
  d.normScope = perTrace
  d.normStat = stat
  d.normAround = around
  d.normBeforeMs = before
  d.normAfterMs = after
  d.gainDb = 0
  # the record's own fit lands on the burst, which the picker finds first: the model is given
  if around: d.breakModel = model
  st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)

proc openShot(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.main.laidOut and st.jobs.active.len == 0),
    "not opened"
  let v = fitAll(st.main.layout, 1000, 600)
  st.apply Command(kind: ckView, panel: MainPanel, view: v)
  doAssert st.settle(st.answered)
  doAssert st.main.layout.traces == Traces

proc main*() =
  pure()

  block theOnsetAgainstTheBurst:
    withFixtures fx:
      var st = initAppState()
      let path = fx.aroundShot("shot.sgy")
      st.openShot(path)
      st.scope(false)
      doAssert st.settle(st.answered and st.main.layers[0].display.gain == dgNormalized), "each trace"
      for row in [0, 7, 25, 45]:
        doAssert st.onset(row) < 0.1 * st.burst(row) and st.burst(row) > 0.9,
          "each trace, trace " & $row & ": onset " & $st.onset(row) & ", burst " & $st.burst(row)
      doAssert st.aroundBuilt(MainPanel) == 0, "no windows are made for each trace"
      doAssert st.firstBreaks.len == 0, "the first breaks are not made for each trace"

      st.scope(true)
      doAssert st.settle(st.main.around.mode == amOn and st.answered and
        st.main.around.traces == Traces and st.jobs.active.len == 0), "the windows: " &
        $st.main.around
      doAssert st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone,
        "the model is made without the overlay"
      doAssert not st.main.layers[0].display.firstBreaks
      let info = st.main.around
      doAssert info.whole == 1 and info.interpolated == 3 and info.traces == Traces,
        "the count: " & $info
      for row in [0, 7, 25, 45, 10, 11, 30]:
        let o = st.onset(row)
        doAssert o > 0.85 and o < 1.15, "trace " & $row & ": the onset is drawn at " & $o &
          ", want 1 (the burst " & $st.burst(row) & ")"
        doAssert st.burst(row) > 10, "the burst keeps its size relative to the onset"
      let last = Traces - 1
      doAssert st.onset(last) < 0.1 * st.burst(last), "the trace with no neighbour on one " &
        "side is scaled on the whole trace: onset " & $st.onset(last)
      # the picks are made on the file's samples, not the display's: the record's own fit
      # (the first result) is what the picker finds on the file read directly
      var direct = openSeismic(path, keys = true)
      let picked = breaksOfRecord(addr direct, path, 0 ..< direct.len, [])
      direct.close()
      for t in 0 ..< Traces:
        let (a, b) = (st.firstBreaks[0].pickMs[t], picked.pickMs[t])
        doAssert a == b or (a.isNaN and b.isNaN), "trace " & $t & ": pick " & $a & " against " & $b
      let label = gainBarLabel(st.main.layers[0].display, st.main.kind, st.main.around)
      doAssert label == "Gain: normalized, around first break (-20/+40 ms)", label

      # a pan makes no windows again
      let built = st.aroundBuilt(MainPanel)
      var v = st.main.view
      v.timeMs = Span(lo: 100, hi: 800)
      st.apply Command(kind: ckView, panel: MainPanel, view: v)
      doAssert st.settle(st.answered)
      doAssert st.aroundBuilt(MainPanel) == built, "a pan made the windows again"

      # a new model moves the windows, while the picks for it are still being made: the given
      # model is 80 ms late, the onset leaves the windows
      holdBreaks.close()
      breaksHeld.close()
      setJobHook(breaksHook)
      var d = st.main.layers[0].display
      d.breakModel = BreakModel(source: bmGiven, v1: 2500, interceptMs: 100)
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert waitUntil(breaksHeld.isOpen), "the guided picking was not asked for"
      doAssert st.settle(st.aroundBuilt(MainPanel) > built and st.answered and
        st.onset(7) < 0.3), "the windows did not follow the model: " & $st.onset(7)
      doAssert st.firstBreaks[^1].state == bkComputing, "the picks were not still being made"
      holdBreaks.open()
      setJobHook(nil)
      doAssert st.settle(st.jobs.active.len == 0)
      st.shutdown()

  block theDefaultsKeepTheOnsetAndLeaveTheBurstOut:
    doAssert DefaultAroundBeforeMs == 20 and DefaultAroundAfterMs == 40
    doAssert DisplaySettings().normBeforeMs == 20 and DisplaySettings().normAfterMs == 40
    # the burst's centre is 85 ms after the break and its first motion 60 ms: outside 40 ms

  block aWindowTheReaderCannotMakeIsCountedAndSaidInWords:
    withFixtures fx:
      var st = initAppState()
      st.openShot(fx.aroundShot("nowindow.sgy"))
      for (name, model, before, after) in [("the model past the record's end",
          BreakModel(source: bmGiven, v1: 2500, interceptMs: 5000), 20.0, 40.0),
          ("a window of 0 and 10 ms at 2 ms", TrueModel, 0.0, 10.0)]:
        st.scope(true, before, after, model)
        doAssert st.settle(st.main.around.effective == amNoWindow and st.answered and
          st.jobs.active.len == 0), name & ": " & $st.main.around
        let info = st.main.around
        doAssert info.traces == Traces and info.wholeCount == Traces and info.whole == Traces,
          name & ": " & $info
        let label = gainBarLabel(st.main.layers[0].display, st.main.kind, info)
        doAssert label == "Gain: normalized, each trace (no trace has a usable first-break " &
          "window)", name & ": " & label
        doAssert st.onset(7) < 0.1 * st.burst(7), name & ": the whole trace's scale"
      st.shutdown()

  block aWindowOfZerosIsReportedByTheReader:
    withFixtures fx:
      var st = initAppState()
      st.openShot(fx.aroundShot("flat.sgy", flat = [5, 6, 40]))
      st.scope(true)
      doAssert st.settle(st.main.around.mode == amOn and st.main.around.flat == 3 and
        st.answered and st.jobs.active.len == 0), "the reader's count: " & $st.main.around
      let info = st.main.around
      doAssert info.whole == 1 and info.wholeCount == 4 and info.effective == amOn, $info
      doAssert st.onset(7) > 0.85 and st.onset(7) < 1.15
      st.shutdown()

  block aSortKeepsTheWindowsAndNeverSaysNoModel:
    withFixtures fx:
      var st = initAppState()
      st.openShot(fx.aroundShot("sorted.sgy"))
      st.scope(true)
      doAssert st.settle(st.main.around.mode == amOn and st.answered and st.jobs.active.len == 0)
      st.apply Command(kind: ckSort, panel: MainPanel,
        order: @[SortKey(field: hfOffset, descending: true)])
      var seen = ""
      proc sorted(): bool =
        discard st.drainInbox()
        if st.main.around.mode != amOn: seen.add $st.main.around.mode & " "
        st.answered and st.shown.lastTile.traces.len > 0 and st.shown.lastTile.traces[0] != 0
      doAssert waitUntil(sorted()), "the sort was not drawn"
      doAssert seen.len == 0, "during the sort the scope said: " & seen
      doAssert st.settle(st.answered and st.jobs.active.len == 0)
      for t in [0, 7, 25, 45]:
        doAssert st.onset(t) > 0.85 and st.onset(t) < 1.15, "sorted, trace " & $t &
          ": the onset is drawn at " & $st.onset(t)
      # the four traces with no offset lie together in that order: none has a modelled
      # neighbour on both sides, so all four are scaled on the whole trace
      doAssert st.main.around.mode == amOn and st.main.around.traces == Traces and
        st.main.around.whole == 4, $st.main.around
      st.shutdown()

  block gapsOfFiveAndSixPlaces:
    # no offset on the first 5 traces and the last 6 (a neighbour on one side only), on 9 traces
    # after 19 (trace 24 alone is 5 places from both sides) and on 10 after 38 (none is)
    withFixtures fx:
      var st = initAppState()
      let without = toSeq(0..4) & toSeq(20..28) & toSeq(39..48) & toSeq(54..59)
      st.openShot(fx.aroundShot("gaps.sgy", noOffset = without))
      st.scope(true)
      doAssert st.settle(st.main.around.mode == amOn and st.answered and st.jobs.active.len == 0)
      let info = st.main.around
      doAssert info.interpolated == 1 and info.whole == without.len - 1, "the gaps: " & $info
      let o = st.onset(24)
      doAssert o > 0.85 and o < 1.15, "trace 24, 5 places from both: the onset is drawn at " & $o
      for row in [4, 23, 25, 43, 44, 54]:
        doAssert st.onset(row) < 0.1, "trace " & $row & " is scaled on a window: " & $st.onset(row)
      st.shutdown()

  block aShortTraceHasItsWindowCutToItsOwnSamples:
    withFixtures fx:
      var st = initAppState()
      st.openShot(fx.aroundShot("short.sgy", shortTrace = 7))
      st.scope(true, stat = normRms)
      doAssert st.settle(st.main.around.mode == amOn and st.answered and st.jobs.active.len == 0)
      # the window 152 .. 212 ms reaches past the trace's end at 205 ms: the RMS is over what
      # the trace has, not the zeros after it
      let level = st.shown.lastTile.rms(7, arrivalMs(7) - 20, ShortEndMs)
      doAssert level > 0.95 and level < 1.05, "the short trace's RMS over its window: " & $level
      let long = st.shown.lastTile.rms(8, arrivalMs(8) - 20, arrivalMs(8) + 40)
      doAssert long > 0.95 and long < 1.05, "a whole trace's: " & $long
      st.shutdown()

  block aHeaderAlignmentMovesTheWindowWithTheModelBar:
    withFixtures fx:
      var st = initAppState()
      st.openShot(fx.aroundShot("aligned.sgy", alignment = true))
      st.scope(true, before = 10, after = 40)
      doAssert st.settle(st.main.around.mode == amOn and st.answered and st.jobs.active.len == 0)
      for row in [0, 3, 4, 5, 20, 40]:
        let o = st.onset(row, aligned = true)
        doAssert o > 0.85 and o < 1.15, "trace " & $row & (if row in LaterStart:
          " (a later-starting trace)" else: "") & ": the onset is drawn at " & $o
      # time running across the plot changes nothing in the samples
      var d = st.main.layers[0].display
      d.orientation = orTimeAcross
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert st.settle(st.answered and st.main.layers[0].display.orientation == orTimeAcross)
      doAssert st.main.around.mode == amOn
      for row in [0, 3, 20]:
        let o = st.onset(row, aligned = true)
        doAssert o > 0.85 and o < 1.15, "time across, trace " & $row & ": " & $o
      st.shutdown()

  block hidingTheFirstTraceKeepsTheWindowsAtTheModelBar:
    var misses: seq[string]
    for start in [-LaterMs, 0.0, LaterMs]:
      let first = start # a loop variable over an array cannot be captured
      withFixtures fx:
        var st = initAppState()
        defer: st.shutdown()
        var settings = st.settings
        settings.hideKilled = true
        st.apply Command(kind: ckSettings, settings: settings)
        st.openShot(fx.aroundShot("first.sgy", alignment = true, firstStart = some(first)))
        let all = st.main.layers[0].filter
        var filtered = all
        filtered.components = {uint8(FirstComponent)}

        proc check(name: string; hidden: bool) =
          let label = "first trace at " & $first & " ms, " & name
          let origin = if hidden: 0.0 else: first
          doAssert st.settle(st.main.shown.len == Traces - ord(hidden) and
            st.main.layout.t0Ms == origin and st.main.around.mode == amOn and st.answered and
            st.jobs.active.len == 0 and not st.sorting(0)), label & ": " & $st.main.around
          doAssert (0 notin st.main.shown) == hidden, label
          for row in [3, 7, 25, 40]:
            let at = arrivalMs(row) - startOf(row) + origin
            let level = st.shown.lastTile.peak(row, at - 5, at + 50)
            if level < 0.85 or level > 1.15:
              misses.add label & ", trace " & $row & ": drawn at " & $level

        # the first trace is filtered out while the picks are being made
        holdBreaks.close()
        breaksHeld.close()
        setJobHook(breaksHook)
        defer:
          holdBreaks.open()
          setJobHook(nil)
        st.scope(true, before = 10, after = 40)
        doAssert waitUntil(breaksHeld.isOpen), "the first-break job did not start"
        st.apply Command(kind: ckFilter, panel: MainPanel, filter: filtered)
        holdBreaks.open()
        setJobHook(nil)
        check("filtered out during the picking", hidden = true)
        st.apply Command(kind: ckFilter, panel: MainPanel, filter: all)
        check("shown", hidden = false)
        st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, on: true,
          edited: @[st.sessions[0].base])
        check("killed and hidden", hidden = true)
        st.apply Command(kind: ckSort, panel: MainPanel,
          order: @[SortKey(field: hfChannel, descending: true)])
        check("killed and hidden, sorted", hidden = true)
        doAssert st.main.shown[0] == Traces - 1, "the sort was not drawn"
    doAssert misses.len == 0, misses.join("\n")

  block aFittedModelsWindowsFollowThePlotsStart:
    # one arrival a trace: the burst of the other shot leaves no confident pick to fit
    proc keys(i: int; k: var TraceKeys): float64 =
      k.offset = offsetOf(i)
      k.t0Ms = if i == 0: LaterMs else: startOf(i)
      result = arrivalMs(i)
    withFixtures fx:
      var st = initAppState()
      var settings = st.settings
      settings.hideKilled = true
      st.apply Command(kind: ckSettings, settings: settings)
      st.openShot(fx.customShot("fitted.sgy", Traces, keys))
      st.scope(true, model = BreakModel())
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, on: true,
        edited: @[st.sessions[0].base])
      doAssert st.settle(st.main.shown.len == Traces - 1 and
        st.main.layout.t0Ms == 0 and st.main.around.mode == amOn and st.answered and
        st.jobs.active.len == 0), "fitted: " & $st.main.around
      let b = st.shownBreaks(0)
      doAssert b.hasFit and not b.isGiven
      let windows = st.aroundSpecOf(0).entries
      for row in [3, 7, 25, 40]:
        let (centre, want) = (windows.centreOf(row), b.modelOf(row) - startOf(row))
        doAssert abs(centre - want) < 1e-6, "fitted, trace " & $row & ": the window is at " &
          $centre & " ms, the model bar at " & $want
      st.shutdown()

  block noModelFallsBackToEachTraceInWords:
    withFixtures fx:
      var st = initAppState()
      st.openShot(fx.aroundShot("none.sgy", offsets = false))
      st.scope(true)
      doAssert st.settle(st.main.around.mode == amNoModel and st.answered and
        st.jobs.active.len == 0), "no model: " & $st.main.around
      let label = gainBarLabel(st.main.layers[0].display, st.main.kind, st.main.around)
      doAssert "each trace" in label and "no first-break model" in label, "no model: the label " &
        label
      doAssert st.onset(7) < 0.1 * st.burst(7), "each trace without a model"
      doAssert st.main.around.wholeCount == Traces
      st.shutdown()

  echo "tbreaknorm: ok"

when isMainModule:
  main()
