## How a panel's view moves: zoom about a point (both axes or one), pan,
## drag, box zoom, the limits every view is kept within, and back to the
## view before a gesture. Zooming changes what is read: zooming in asks for
## fewer traces, zooming out for more, but never more than the plot has
## columns.
##
## Narrow views stay within the record's bounds. Views as wide as the
## bounds or wider are centred on them. At the widest view, a few traces
## stand in the middle at `MaxFitPixels` each. A new plot size keeps the
## scale and the top-left corner where the limits allow. The scroll bars'
## thumbs show the share in view and move the view with them.
##
## In the wiggle modes no view is wider than the plot has pixel columns
## (one pixel a trace), under any gesture, a new plot size included: a
## record of more traces than that opens at the limit from its first trace,
## a change from density to a wiggle mode narrows the view keeping its left
## edge, and back keeps to the limit; density still zooms out to the whole
## record.
##
## The wiggle modes reach past the first and last trace by the swing the
## overlap allows beyond their cells, so their lobes show whole (a record of
## one trace too); density has no such margin; a new mode or overlap keeps
## the view, or shows the whole record again where it did.
##
## Seen to fail: with `viewLimits` widening the bounds, the 500- and 24-trace
## carries put trace 0 off-centre, the 500-trace carry requested zero samples,
## and a box, pan or scroll put the zoomed view in the blank. With `showsAll`
## requiring the fitted padding, `oneTraceStaysInView` returned -1 .. 3.
## With `whole` widening for rounding alone, `manyTraceFit` moved the left edge.
## With `viewLimits` adding no blank positions beside few
## traces, the one-trace record's fit was -1 .. 1, not -5 .. 5; with them
## added whether or not there is room, `wiggleMargin` lost its margins; with
## the narrowest view widened too, a one-trace record could be zoomed no
## further than 4 positions. With `resized` keeping the whole record along an axis that
## showed it (as it did), `resizeKeepsTheScale` found 0 .. 4000 ms on a plot
## half as tall. With no margin (`traceMargin` 0, as before), `wiggleMargin`
## found 0 for overlap 1; with `relimited` keeping every span where it was,
## `relimitedKeepsTheView` found the fit at overlap 1 kept at overlap 2.
## With `relimited` refitting at equal limits too, `oneTraceStaysInView`
## found the zoomed -5 .. 5 back at the fit's -7.5 .. 7.5.
## With `viewLimits` giving the wiggle modes no widest view
## (as before), `wiggleLimit` found the wiggle mode's widest view 10 000
## traces on 800 columns; with `ckDisplay` not narrowing the view to the
## new mode's limit, `wiggleLimitInTheState` found the 200 traces of the
## density view still in view after the change to wiggles; with `keptFrom`
## keeping the centre (as `kept` does), `wiggleLimit` found 1999.5 .. 5999.5
## narrowed about its centre, not from its left edge.
## Earlier: with the limits 5 % past the data on each side, as they
## were, `neverPastTheData` found a pan of the whole gather showing up to
## position 10 499.5 where the data ends at 9999.5; with `resized` keeping
## the spans (stretching the view), `resizeKeepsTheScale` found the trace
## width unchanged; with the thumb's length taken from the view's width
## over the track instead of over the data, `scrollBarThumbs` found a thumb
## of 1000 pixels where 200 are due;
## with `scrolled` turning pixels into data over the whole track instead of
## the thumb's room, the thumb did not stay under the pointer.
## Earlier: with `zoomed` holding the anchor at the middle of the span,
## `zoomKeepsTheAnchor` found it drawn at (410, 320) instead of (210, 470);
## with `kept` recentring every span, `validViewsAreLeftAlone` found 0.1 ..
## 0.7 moved; with `remember` keeping a view equal to the last one kept,
## `backGoesToTheViewBeforeAGesture` kept 4 views where 3 differ; with the
## read-ahead cap removed from `requestFor`, `zoomChangesTheTracesRead`
## asked for 1205 traces on 800 columns.
## With a text change always keeping scale, a fitted record was cropped.
## Always keeping spans instead changed the scale of a zoomed axis.
## Checking against the new bounds lost the old span when the margin grew.

import std/[assertions, math, random]
import viewSEG/core/[geometry, scales, viewport, zoom]
import viewSEG/core/state {.all.}
import utils/[fixtures, waiting]

const layout = PanelLayout(traces: 10_000, samples: 4001, dtMs: 1, t0Ms: 0)

func near(a, b: float64; eps = 1e-9): bool = abs(a - b) <= eps * max(1.0, abs(b))

func inside(v: Viewport; lay: PanelLayout): bool =
  ## Whether `v` shows nothing past the data of `lay` (as `fitAll` shows
  ## it, not as the limits say).
  let all = fitAll(lay, 1, 1)
  result = true
  for (s, d) in [(v.traces, all.traces), (v.timeMs, all.timeMs)]:
    let eps = 1e-9 * d.width
    if not (s.lo >= d.lo - eps and s.hi <= d.hi + eps and s.width > 0):
      result = false

proc laidOut(st: var AppState; layout: PanelLayout) =
  ## The main panel as a reader would leave it once it has looked at a
  ## gather of `layout`.
  st.mailbox.post Msg(job: NoJob, kind: mkLayout, panel: MainPanel,
    sourceGen: st.panel(MainPanel).sourceGen, layout: layout)
  discard st.drainInbox()

proc view(st: var AppState; v: Viewport; remember = false) =
  st.apply Command(kind: ckView, panel: MainPanel, view: v, remember: remember)

proc density(st: var AppState) =
  ## Shows the main panel in density: its views may hold more traces than
  ## the plot has columns (a wiggle mode stops at one pixel a trace).
  var d = st.panel(MainPanel).layers[0].display
  d.mode = dmDensity
  st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)

proc main*() =

  let lim = limitsOf(layout)

  block limits:
    # the data itself: the traces' outer edges, the record's start and end
    doAssert lim[axTraces].bounds == Span(lo: -0.5, hi: 9999.5)
    doAssert lim[axTraces].least == MinTraces and lim[axTraces].most == 10_000
    doAssert lim[axTime].bounds == Span(lo: 0, hi: 4000)
    doAssert lim[axTime].least == 8 and lim[axTime].most == 4000
    let fit = fitAll(layout, 800, 600)
    doAssert fit.traces == lim[axTraces].bounds and fit.timeMs == lim[axTime].bounds
    # one trace of one sample: the limits still have a width
    let tiny = limitsOf(PanelLayout(traces: 1, samples: 1, dtMs: 2))
    doAssert tiny[axTraces].least == 1 and tiny[axTime].least == 2 and tiny[axTime].most > 0
    let empty = limitsOf(PanelLayout())
    doAssert empty[axTraces].most > 0 and empty[axTime].most > 0

  block validViewsAreLeftAlone:
    let fit = fitAll(layout, 800, 600)
    doAssert kept(fit, lim) == fit
    let v = Viewport(traces: Span(lo: 0.25, hi: 23.5), timeMs: Span(lo: 100, hi: 300),
      columns: 800, rows: 600)
    doAssert kept(v, lim) == v, $kept(v, lim)
    doAssert kept(Span(lo: 0.1, hi: 0.7), Limits(bounds: Span(lo: 0, hi: 1), least: 0.1,
      most: 1)) == Span(lo: 0.1, hi: 0.7)

  block keptClampsAndMoves:
    # too narrow: widened about its centre
    let narrow = kept(Span(lo: 100, hi: 101), lim[axTraces])
    doAssert narrow == Span(lo: 98.5, hi: 102.5), $narrow
    # too wide: the whole data
    let wide = kept(Span(lo: -9000, hi: 30_000), lim[axTraces])
    doAssert wide == lim[axTraces].bounds, $wide
    # past an edge: moved back inside, width kept
    let past = kept(Span(lo: 10_400, hi: 10_600), lim[axTraces])
    doAssert past == Span(lo: 9799.5, hi: 9999.5), $past
    let before = kept(Span(lo: -900, hi: -100), lim[axTraces])
    doAssert before == Span(lo: -0.5, hi: 799.5), $before
    let nan = kept(Span(lo: NaN, hi: 5), lim[axTraces])
    doAssert nan == lim[axTraces].bounds

  block zoomKeepsTheAnchor:
    let v = fitAll(layout, 800, 600)
    let at = DataPoint(x: 2500, tMs: 3000)
    let z = v.zoomed(2, at, BothAxes, lim)
    doAssert near(z.traces.width, v.traces.width / 2) and near(z.timeMs.width,
      v.timeMs.width / 2)
    # the anchor keeps its place on the screen
    let plot = Rect(pos: vec2(10, 20), size: vec2(800, 600))
    let before = v.screenAt(plot, at)
    let after = z.screenAt(plot, at)
    doAssert abs(before.x - after.x) < 1e-3 and abs(before.y - after.y) < 1e-3,
      $before & " became " & $after
    # in and out again comes back
    let back = z.zoomed(0.5, at, BothAxes, lim)
    doAssert near(back.traces.lo, v.traces.lo, 1e-6) and near(back.traces.hi, v.traces.hi, 1e-6)
    doAssert near(back.timeMs.lo, v.timeMs.lo, 1e-6) and near(back.timeMs.hi, v.timeMs.hi, 1e-6)
    # an anchor that is not a number zooms about the centre
    let c = v.zoomed(4, DataPoint(x: NaN, tMs: NaN), BothAxes, lim)
    doAssert near(c.centre.x, v.centre.x) and near(c.centre.tMs, v.centre.tMs)
    doAssertRaises ValueError: discard v.zoomed(0, at, BothAxes, lim)
    doAssertRaises ValueError: discard v.zoomed(NaN, at, BothAxes, lim)

  block zoomAlongOneAxis:
    let v = fitAll(layout, 800, 600)
    let at = DataPoint(x: 100, tMs: 500)
    let t = v.zoomed(WheelStep, at, {axTime}, lim)
    doAssert t.traces == v.traces and near(t.timeMs.width, v.timeMs.width / WheelStep)
    let x = v.zoomed(WheelStep, at, {axTraces}, lim)
    doAssert x.timeMs == v.timeMs and near(x.traces.width, v.traces.width / WheelStep)

  block zoomStopsAtTheLimits:
    var v = fitAll(layout, 800, 600)
    for _ in 0 ..< 100: v = v.zoomed(KeyStep, DataPoint(x: 9999, tMs: 4000), BothAxes, lim)
    doAssert v.traces.width == MinTraces and v.timeMs.width == 8, $v
    doAssert v.traces.hi <= lim[axTraces].bounds.hi and v.timeMs.hi <= lim[axTime].bounds.hi
    for _ in 0 ..< 100: v = v.zoomed(1 / KeyStep, DataPoint(x: 0, tMs: 0), BothAxes, lim)
    doAssert v.traces == lim[axTraces].bounds and v.timeMs == lim[axTime].bounds, $v

  block panAndDrag:
    let v = Viewport(traces: Span(lo: 100, hi: 200), timeMs: Span(lo: 1000, hi: 2000),
      columns: 400, rows: 500)
    let p = v.panned(10, -100, lim)
    doAssert p.traces == Span(lo: 110, hi: 210) and p.timeMs == Span(lo: 900, hi: 1900)
    let s = v.stepped(PanStep, PanStep, lim)
    doAssert near(s.traces.lo, 110) and near(s.timeMs.lo, 1100), $s
    doAssert v.panned(-1e6, 1e6, lim).traces.lo == lim[axTraces].bounds.lo
    doAssert v.panned(-1e6, 1e6, lim).timeMs.hi == lim[axTime].bounds.hi
    # dragging right by a quarter of the plot shows a quarter of the view earlier
    let plot = Rect(pos: vec2(50, 40), size: vec2(400, 500))
    let d = v.dragged(plot, vec2(100, -125), lim)
    doAssert d.traces == Span(lo: 75, hi: 175) and d.timeMs == Span(lo: 1250, hi: 2250), $d
    # the data point under the pointer stays under it
    let press = vec2(150, 300)
    let grabbed = v.dataAt(plot, press)
    let moved = v.dragged(plot, vec2(37, 51), lim)
    let now = moved.dataAt(plot, vec2(press.x + 37, press.y + 51))
    doAssert near(now.x, grabbed.x, 1e-6) and near(now.tMs, grabbed.tMs, 1e-6)

  block screenAndData:
    let v = Viewport(traces: Span(lo: -0.5, hi: 99.5), timeMs: Span(lo: 0, hi: 1000),
      columns: 200, rows: 100)
    let plot = Rect(pos: vec2(10, 10), size: vec2(200, 100))
    doAssert v.dataAt(plot, vec2(10, 10)) == DataPoint(x: -0.5, tMs: 0)
    doAssert v.dataAt(plot, vec2(210, 110)) == DataPoint(x: 99.5, tMs: 1000)
    let q = DataPoint(x: 42.25, tMs: 333)
    let back = v.dataAt(plot, v.screenAt(plot, q))
    doAssert near(back.x, q.x, 1e-5) and near(back.tMs, q.tMs, 1e-5)

  block boxZoom:
    let v = fitAll(layout, 800, 600)
    let b = v.boxed(DataPoint(x: 300, tMs: 900), DataPoint(x: 200, tMs: 400), BothAxes, lim)
    doAssert b.traces == Span(lo: 200, hi: 300) and b.timeMs == Span(lo: 400, hi: 900), $b
    let t = v.boxed(DataPoint(x: 300, tMs: 900), DataPoint(x: 200, tMs: 400), {axTime}, lim)
    doAssert t.traces == v.traces and t.timeMs == Span(lo: 400, hi: 900)
    # a box narrower than the limits is widened about its centre
    let thin = v.boxed(DataPoint(x: 10, tMs: 0), DataPoint(x: 11, tMs: 2), BothAxes, lim)
    doAssert thin.traces.width == MinTraces and thin.timeMs.width == 8, $thin

  block zoomChangesTheTracesRead:
    # Wheel turns about one point, from the whole gather down to the narrowest
    # view and back, on 800 columns: the traces asked for fall as the view
    # narrows and stay within visible + read-ahead; zoomed out past a trace
    # per column, never more than the columns.
    let at = DataPoint(x: 6000, tMs: 2000)
    var v = fitAll(layout, 800, 600)
    var counts: seq[int]
    var strides: seq[int]
    for _ in 0 ..< 60:
      let r = requestFor(layout, v)
      let vis = visiblePositions(layout, v)
      # zoomed out past a trace per column: every `stride`-th (a view as wide
      # as the columns touches one trace more, and reads it at stride 1:
      # twiggle, wigglesReadEveryTrace)
      if r.stride > 1:
        doAssert r.count <= v.columns, $r.count & " traces read on " & $v.columns & " columns"
      else:
        doAssert r.stride == 1 and r.count <= vis.len + 2 * int(ceil(vis.len.float * ReadAhead))
      counts.add r.count
      strides.add r.stride
      v = v.zoomed(WheelStep, at, BothAxes, lim)
    doAssert strides[0] == 16 and strides[^1] == 1, $strides
    # four positions wide covers five at most, plus the read-ahead on each side
    doAssert counts[^1] <= 5 + 2 * int(ceil(5 * ReadAhead)), "narrowest view: " & $counts[^1] &
      " traces"
    for i in 1 ..< counts.len:
      doAssert strides[i] <= strides[i - 1]
      if strides[i] == 1 and strides[i - 1] == 1:
        doAssert counts[i] <= counts[i - 1], "zooming in read more: " & $counts
    # zooming out again reads more, up to the columns
    var outCounts: seq[int]
    for _ in 0 ..< 60:
      v = v.zoomed(1 / WheelStep, at, BothAxes, lim)
      outCounts.add requestFor(layout, v).count
    doAssert outCounts[^1] == counts[0] and outCounts[^1] <= 800, $outCounts[^1] & " traces"
    # one axis: a time zoom leaves the traces read alone
    let f = fitAll(layout, 800, 600)
    doAssert requestFor(layout, f.zoomed(8, at, {axTime}, lim)).count ==
      requestFor(layout, f).count
    # in traces: first the stride falls (the count stays near the columns),
    # then, at one trace per column or fewer, the count falls with the view
    doAssert requestFor(layout, f.zoomed(8, at, {axTraces}, lim)).count <= 800
    let in128 = requestFor(layout, f.zoomed(128, at, {axTraces}, lim)).count
    let in256 = requestFor(layout, f.zoomed(256, at, {axTraces}, lim)).count
    doAssert in128 < requestFor(layout, f).count and in256 < in128, $in128 & ", " & $in256

  block neverPastTheData:
    # Gestures of every kind, at random, on a large gather, on one narrower
    # than the narrowest view and on a record that starts late (a SEG-D
    # delay): after each, nothing past the data is in view.
    var rng = initRand(20261114)
    for lay in [layout, PanelLayout(traces: 3, samples: 1501, dtMs: 2, t0Ms: 0),
        PanelLayout(traces: 480, samples: 2001, dtMs: 0.5, t0Ms: 120)]:
      let l = limitsOf(lay)
      let plot = Rect(pos: vec2(40, 30), size: vec2(800, 600))
      var v = fitAll(lay, 800, 600)
      proc anywhere(lay: PanelLayout): DataPoint =
        # also past the data, where a pointer or a box corner may be
        # `lay` is a parameter: the loop variable is lent and a closure cannot capture it
        DataPoint(x: rng.rand(-2.0 .. 2.0) * float64(lay.traces),
          tMs: lay.t0Ms + rng.rand(-1.0 .. 2.0) * float64(lay.samples) * lay.dtMs)
      for i in 0 ..< 3000:
        let what = rng.rand(9)
        let was = v
        case what
        of 0: v = v.zoomed(pow(WheelStep, rng.rand(-8.0 .. 8.0)), anywhere(lay), BothAxes, l)
        of 1: v = v.zoomed(KeyStep, anywhere(lay), {[axTraces, axTime][rng.rand(1)]}, l)
        of 2: v = v.zoomed(1 / KeyStep, anywhere(lay), BothAxes, l)
        of 3: v = v.panned(rng.rand(-3.0 .. 3.0) * v.traces.width,
          rng.rand(-3.0 .. 3.0) * v.timeMs.width, l)
        of 4: v = v.stepped(float64(rng.rand(-1 .. 1)), float64(rng.rand(-1 .. 1)), l)
        of 5: v = v.dragged(plot, vec2(float32(rng.rand(-3000 .. 3000)),
          float32(rng.rand(-3000 .. 3000))), l)
        of 6: v = v.boxed(anywhere(lay), anywhere(lay), BothAxes, l)
        of 7:
          let value = pow(10.0, rng.rand(-3.0 .. 6.0))
          v = if rng.rand(1) == 0: withTraceScale(v, value, 96, ScaleUnits(), l)
              else: withTimeScale(v, value, 96, ScaleUnits(), l)
        of 8: v = v.resized(rng.rand(1 .. 3000), rng.rand(1 .. 2000), l)
        else:
          let a = [axTraces, axTime][rng.rand(1)]
          v = if rng.rand(1) == 0: v.paged(a, float64(rng.rand(-3 .. 3)), l)
              else: v.scrolled(a, l, 800, 20, float64(rng.rand(-1000 .. 1000)))
        doAssert v.inside(lay), "gesture " & $what & " on " & $lay & " from " & $was & " showed " & $v
      # zoomed out as far as it goes, by any way, the data fills the plot exactly
      for _ in 0 ..< 60: v = v.zoomed(1 / WheelStep, anywhere(lay), BothAxes, l)
      doAssert v.traces == l[axTraces].bounds and v.timeMs == l[axTime].bounds, $v
      let wide = withTimeScale(withTraceScale(v.zoomed(9, v.centre, BothAxes, l), 1e9, 96,
        ScaleUnits(), l), 1e9, 96, ScaleUnits(), l)
      doAssert wide.traces == l[axTraces].bounds and wide.timeMs == l[axTime].bounds, $wide
      doAssert v.resized(3000, 2000, l).traces == l[axTraces].bounds

  block widestIsTheBoundsExactly:
    # Zoomed out as far as it goes from anywhere, about any point, the view is
    # the data's extent to the last bit, and a pan, a page or a scroll of it
    # leaves it so, in debug, release and danger builds alike. Seen to fail:
    # with the zoom's span made as `lo .. lo + w` and its width taken back
    # from it (the old code), 493 of these 10 000 zooms stopped about 1e-13
    # short of the record's start in a debug build (618 in release, where a
    # fused multiply-add rounds otherwise; `neverPastTheData` caught it there).
    var rng = initRand(7)
    let lay = PanelLayout(traces: 10000, samples: 2001, dtMs: 2, t0Ms: 0)
    let l = limitsOf(lay)
    let whole = Viewport(traces: l[axTraces].bounds, timeMs: l[axTime].bounds, columns: 800,
      rows: 600)
    for i in 0 ..< 10_000:
      let a = rng.rand(0.0 .. 3000.0)
      let s = Span(lo: a, hi: a + rng.rand(10.0 .. 900.0))
      doAssert zoomed(s, 1 / 1000, rng.rand(-100.0 .. 4100.0), l[axTime]) == l[axTime].bounds,
        $s
      let t = Span(lo: a, hi: a + rng.rand(4.0 .. 900.0))
      doAssert zoomed(t, 1e-6, rng.rand(-100.0 .. 11000.0), l[axTraces]) ==
        l[axTraces].bounds, $t
      let p = whole.panned(rng.rand(-50.0 .. 50.0), rng.rand(-50.0 .. 50.0), l)
      doAssert p.sameSpans(whole), $p
      doAssert whole.paged(axTime, float64(rng.rand(-3 .. 3)), l).sameSpans(whole)
      doAssert keptFrom(rng.rand(-10.0 .. 10.0), 1e9, l[axTime]) == l[axTime].bounds

  block wiggleLimit:
    # one pixel a trace at the most, on 800 columns; density has no such limit
    let wl = limitsOf(layout, widest = 800)
    doAssert wl[axTraces].most == 800 and wl[axTraces].bounds == lim[axTraces].bounds
    doAssert wl[axTime] == lim[axTime], "the time axis has no such limit"
    doAssert limitsOf(layout, widest = NaN) == lim and limitsOf(layout, widest = 0) == lim
    let fit = fitted(wl, 800, 600)
    doAssert fit.traces == Span(lo: -0.5, hi: 799.5) and fit.timeMs == lim[axTime].bounds, $fit
    doAssert fitted(lim, 800, 600) == fitAll(layout, 800, 600)
    # the modes: density, wiggle, wiggle over density on 800 columns
    for (mode, most) in [(dmDensity, 10_000.0), (dmWiggle, 800.0), (dmWiggleDensity, 800.0)]:
      let vl = viewLimits(layout, DisplaySettings(mode: mode), 800)
      doAssert vl[axTraces].most == most, $mode & ": " & $vl[axTraces]
      let unsized = viewLimits(layout, DisplaySettings(mode: mode), 0)[axTraces]
      doAssert unsized.most == unsized.bounds.width, "a plot of no known size has no limit"
    # fewer traces than columns: all of them
    let few = PanelLayout(traces: 300, samples: 100, dtMs: 2)
    let fewLimits = viewLimits(few, DisplaySettings(), 800)
    doAssert fitted(fewLimits, 800, 600).traces == fewLimits[axTraces].bounds # margins: below
    # zooming out stops at the limit, about the pointer; a narrower view is
    # widened from its left edge by `keptFrom`, about its centre by `kept`
    var v = fit.zoomed(4, DataPoint(x: 5000, tMs: 100), BothAxes, wl)
    for _ in 0 ..< 40: v = v.zoomed(1 / WheelStep, DataPoint(x: 5000, tMs: 100), BothAxes, wl)
    doAssert near(v.traces.width, 800) and v.timeMs == lim[axTime].bounds, $v
    let wide = Viewport(traces: Span(lo: 1999.5, hi: 5999.5), timeMs: lim[axTime].bounds,
      columns: 800, rows: 600)
    doAssert keptFrom(wide, wl).traces == Span(lo: 1999.5, hi: 2799.5)
    doAssert kept(wide, wl).traces == Span(lo: 3599.5, hi: 4399.5)
    doAssert keptFrom(Span(lo: 9900, hi: 9999.5), wl[axTraces]) == Span(lo: 9900, hi: 9999.5)
    doAssert keptFrom(Span(lo: 9900, hi: 9901), wl[axTraces]) == Span(lo: 9900, hi: 9904)
    doAssert keptFrom(Span(lo: 9900, hi: 12_000), wl[axTraces]) == Span(lo: 9199.5, hi: 9999.5)

  block wiggleMargin:
    # the wiggle modes reach past the first and last trace by the swing the
    # overlap allows beyond their cells (overlap - 0.5), so their outer lobes
    # show whole; density does not, nor an overlap that stays in the cells
    for (mode, overlap, m) in [(dmWiggle, 1.0, 0.5), (dmWiggleDensity, 3.0, 2.5),
        (dmWiggle, 0.3, 0.0), (dmWiggle, 0.5, 0.0), (dmDensity, 3.0, 0.0), (dmWiggle, NaN, 0.5),
        (dmWiggle, 100.0, 9.5)]:
      let d = DisplaySettings(mode: mode, overlap: overlap)
      doAssert d.traceMargin == m, $mode & " " & $overlap & ": " & $d.traceMargin
      let vl = viewLimits(layout, d, 0)
      doAssert vl[axTraces].bounds == Span(lo: -0.5 - m, hi: 9999.5 + m), $vl[axTraces]
      doAssert vl[axTraces].most == 10_000 + 2 * m and vl[axTime] == lim[axTime]
      # fit shows it all, margins included
      doAssert fitted(vl, 800, 600).traces == vl[axTraces].bounds
    # The overlap leaves room on both sides for the trace's swing.
    let one = PanelLayout(traces: 1, samples: 200, dtMs: 2)
    let ol = viewLimits(one, DisplaySettings(), 800)
    doAssert fitted(ol, 800, 600).traces == Span(lo: -5, hi: 5)
    doAssert ol[axTraces].bounds == Span(lo: -1, hi: 1)
    doAssert ol[axTraces].least == 2, "zooming in goes down to the trace's swing: " & $ol[axTraces]
    # the margin counts towards the widest view (the plot's columns)
    let wide = viewLimits(layout, DisplaySettings(overlap: 2), 800)
    doAssert wide[axTraces].bounds.lo == -2 and wide[axTraces].most == 800
    doAssert fitted(wide, 800, 600).traces == Span(lo: -2, hi: 798)

  block fewTracesStandInTheMiddle:
    # a fitted view draws a trace at most `MaxFitPixels` wide: the traces in
    # the middle, blank plot on both sides; many traces are fitted as ever
    for mode in DisplayMode:
      let d = DisplaySettings(mode: mode)
      for (traces, width) in [(1, 12.5), (4, 12.5), (500, 500.0 + 2 * d.traceMargin)]:
        let few = PanelLayout(traces: traces, samples: 200, dtMs: 2)
        let fit = fitted(viewLimits(few, d, 1000), 1000, 600).traces
        doAssert fit.width == width and fit.lo + fit.hi == float64(traces - 1),
          $mode & ", " & $traces & " traces: " & $fit
      # zooming in by hand goes as far as ever, and a plot of no known size has
      # no such limit
      let one = PanelLayout(traces: 1, samples: 200, dtMs: 2)
      let extent = 1 + 2 * d.traceMargin
      doAssert viewLimits(one, d, 1000)[axTraces].least == extent, $mode
      doAssert viewLimits(one, d, 0)[axTraces].bounds.width == extent, $mode
    # a plot that grows or shrinks keeps the trace in the middle
    let one = PanelLayout(traces: 1, samples: 200, dtMs: 2)
    let d = DisplaySettings()
    let fit = fitted(viewLimits(one, d, 1000), 1000, 600)
    for columns in [2000, 600]:
      let now = fit.resized(columns, 600, viewLimits(one, d, columns)).traces
      doAssert now.width == float64(columns) / MaxFitPixels and now.lo + now.hi == 0,
        $columns & " columns: " & $now
    let across = viewLimits(one, d, 267)
    let down = viewLimits(one, d, 691)
    let acrossFit = fitted(across, 267, 691)
    let turned = acrossFit.relimited(across, down)
    doAssert turned.traces == fitted(down, 691, 267).traces, $turned
    doAssert turned.relimited(down, across).traces == acrossFit.traces, $turned

  block manyTraceFit:
    let many = PanelLayout(traces: 48, samples: 200, dtMs: 2)
    let d = DisplaySettings(overlap: 1.3)
    let lim = viewLimits(many, d, 578)
    let fit = fitted(lim, 578, 600)
    doAssert fit.traces == Span(lo: -1.3, hi: 48.3), "48-trace fit changed: " & $fit.traces
    for hidden in [Span(lo: 0, hi: fit.traces.hi), Span(lo: fit.traces.lo, hi: 47)]:
      var partial = fit
      partial.traces = hidden
      doAssert not partial.showsAll(axTraces, lim), "edge excluded from view: " & $hidden

  block oneTraceStaysInView:
    let one = PanelLayout(traces: 1, samples: 200, dtMs: 2)
    let d = DisplaySettings()
    for (traces, first, columns) in [(500, 100.0, 1200), (24, 12.0, 691)]:
      let many = PanelLayout(traces: traces, samples: one.samples, dtMs: one.dtMs)
      let large = viewLimits(many, d, columns)
      let small = viewLimits(one, d, columns)
      var v = fitted(large, columns, 267)
      v.traces = Span(lo: first, hi: first + 4)
      let onOne = carried(v, large, small)
      doAssert onOne.traces == Span(lo: -2, hi: 2),
        $traces & " to one: trace 0 should be centred, got " & $onOne.traces
      let r = requestFor(one, onOne, wiggles = true)
      doAssert r.first == 0 and r.count == 1 and r.samples > 0,
        $traces & " to one: trace 0 samples should be requested, got " & $r
      let back = carried(onOne, small, large)
      doAssert back.traces == large[axTraces].bounds,
        $traces & " back: expected the whole record, got " & $back.traces
      let fit = fitted(small, columns, 267)
      doAssert carried(fit, small, large).traces == large[axTraces].bounds, $fit
      doAssert carried(fitted(large, columns, 267), large, small).traces == fit.traces, $fit
    let small = viewLimits(one, d, 1200)
    let full = fitted(small, 1200, 267)
    let box = full.boxed(DataPoint(x: 3), DataPoint(x: 5), {axTraces}, small)
    doAssert box.traces == Span(lo: -1, hi: 1),
      "box in blank: trace 0 should stay in view, got " & $box.traces
    let zoomed = full.zoomed(KeyStep, full.centre, {axTraces}, small)
    let widerOverlap = viewLimits(one, DisplaySettings(overlap: 1.5), 1200)
    doAssert zoomed.relimited(small, widerOverlap).traces ==
      fitted(widerOverlap, 1200, 267).traces, "overlap change should refit the whole trace"
    doAssert zoomed.relimited(small, small) == zoomed,
      "equal limits should keep the zoom, got " & $zoomed.relimited(small, small).traces
    let smaller = viewLimits(one, d, 900)
    doAssert zoomed.resized(900, 267, smaller).showsAll(axTraces, smaller),
      "resize should keep the whole trace in view"
    let narrow = full.zoomed(100, full.centre, {axTraces}, small)
    doAssert narrow.showsAll(axTraces, small), "the record bounds are all in view"
    doAssert narrow.thumbOf(axTraces, small, 1200, 20) == Thumb(start: 0, length: 1200)
    for delta in [-100.0, 100.0]:
      let pan = narrow.panned(delta, 0, small)
      let scroll = narrow.scrolled(axTraces, small, 1200, 20, delta)
      doAssert pan.traces == Span(lo: -1, hi: 1), "zoomed pan: " & $pan.traces
      doAssert scroll.traces == Span(lo: -1, hi: 1), "zoomed scroll: " & $scroll.traces

  block relimitedKeepsTheView:
    # a new mode or overlap: the view stays where it is, unless it showed the
    # whole record (then all of it, margins included), or the new limits
    # leave it no room
    let few = PanelLayout(traces: 48, samples: 500, dtMs: 2)
    let w1 = viewLimits(few, DisplaySettings(overlap: 1), 800)
    let w2 = viewLimits(few, DisplaySettings(overlap: 2), 800)
    let dn = viewLimits(few, DisplaySettings(mode: dmDensity), 800)
    let fit = fitted(w1, 800, 600)
    doAssert relimited(fit, w1, w2).traces == Span(lo: -2, hi: 49)
    doAssert relimited(fit, w1, dn).traces == Span(lo: -0.5, hi: 47.5)
    doAssert relimited(fitted(dn, 800, 600), dn, w1).traces == Span(lo: -1, hi: 48)
    let zoomed = Viewport(traces: Span(lo: 9.5, hi: 19.5), timeMs: Span(lo: 100, hi: 300),
      columns: 800, rows: 600)
    for (a, b) in [(w1, w2), (w2, w1), (w1, dn), (dn, w1)]:
      doAssert relimited(zoomed, a, b) == zoomed
    # at the first trace's margin, a smaller one moves the view inside
    let edge = Viewport(traces: Span(lo: -2, hi: 8), timeMs: zoomed.timeMs, columns: 800, rows: 600)
    doAssert relimited(edge, w2, w1).traces == Span(lo: -1, hi: 9)
    # the time axis showed all of the record: it still does
    var t = zoomed
    t.timeMs = w1[axTime].bounds
    doAssert relimited(t, w1, w2).timeMs == w1[axTime].bounds

  block wiggleLimitUnderEveryGesture:
    # gestures of every kind, at random, on a plot whose size changes too:
    # never more traces in view than the plot has columns, never past the
    # data; density, on the same gestures, reaches the whole record
    var rng = initRand(20261115)
    let d = DisplaySettings(mode: dmWiggle)
    let plot = Rect(pos: vec2(40, 30), size: vec2(800, 600))
    var v = fitted(viewLimits(layout, d, 800), 800, 600)
    for i in 0 ..< 3000:
      let l = viewLimits(layout, d, v.columns)
      let what = rng.rand(9)
      let at = DataPoint(x: rng.rand(-1.0 .. 2.0) * 10_000, tMs: rng.rand(-1.0 .. 2.0) * 4000)
      case what
      of 0: v = v.zoomed(pow(WheelStep, rng.rand(-8.0 .. 8.0)), at, BothAxes, l)
      of 1: v = v.zoomed(1 / KeyStep, at, {axTraces}, l)
      of 2: v = v.panned(rng.rand(-3.0 .. 3.0) * v.traces.width, 0, l)
      of 3: v = v.dragged(plot, vec2(float32(rng.rand(-3000 .. 3000)), 0), l)
      of 4: v = v.boxed(at, DataPoint(x: rng.rand(-1.0 .. 2.0) * 10_000, tMs: 0), BothAxes, l)
      of 5: v = withTraceScale(v, pow(10.0, rng.rand(-3.0 .. 6.0)), 96, ScaleUnits(), l)
      of 6:
        let (c, r) = (rng.rand(1 .. 3000), rng.rand(1 .. 2000))
        v = v.resized(c, r, viewLimits(layout, d, c))
      of 7: v = v.paged(axTraces, float64(rng.rand(-3 .. 3)), l)
      of 8: v = v.scrolled(axTraces, l, 800, 20, float64(rng.rand(-1000 .. 1000)))
      else: v = fitted(l, v.columns, v.rows)
      doAssert v.traces.width <= float64(v.columns) * (1 + 1e-9),
        "gesture " & $what & ": " & $v.traces.width & " traces on " & $v.columns & " columns"
      # nothing past the data but the margin of the edge traces' lobes
      let b = viewLimits(layout, d, v.columns)
      doAssert v.traces.lo >= b[axTraces].bounds.lo and v.traces.hi <= b[axTraces].bounds.hi and
        v.timeMs.lo >= b[axTime].bounds.lo and v.timeMs.hi <= b[axTime].bounds.hi,
        "gesture " & $what & " showed " & $v
    let dl = viewLimits(layout, DisplaySettings(mode: dmDensity), v.columns)
    for _ in 0 ..< 60: v = v.zoomed(1 / WheelStep, v.centre, BothAxes, dl)
    doAssert v.traces == lim[axTraces].bounds, "density: " & $v

  block resizeKeepsTheScale:
    let fit = fitAll(layout, 800, 600)
    let v = Viewport(traces: Span(lo: 100, hi: 300), timeMs: Span(lo: 1000, hi: 1600),
      columns: 800, rows: 600)
    # bigger: more of the data at the same scale, from the same top-left corner
    let big = v.resized(1000, 900, lim)
    doAssert big.columns == 1000 and big.rows == 900
    doAssert big.traces == Span(lo: 100, hi: 350) and big.timeMs == Span(lo: 1000, hi: 1900), $big
    # smaller: less of it
    let less = v.resized(400, 300, lim)
    doAssert less.traces == Span(lo: 100, hi: 200) and less.timeMs == Span(lo: 1000, hi: 1300)
    # an axis that shows all the data keeps its scale too (the user: "i would
    # rather the plot scale stays the same and scroll bars apear"): smaller,
    # it shows part of it, from its start; larger than all the data at that
    # scale, it shows all of it, the scale grown as far as fills the plot
    var oneAxis = fit
    oneAxis.traces = v.traces
    let r = oneAxis.resized(1200, 300, lim)
    doAssert r.timeMs == Span(lo: 0, hi: 2000) and r.traces == Span(lo: 100, hi: 400), $r
    doAssert not r.showsAll(axTime, lim) and r.showsAll(axTraces, lim) == false
    doAssert fit.resized(1600, 1200, lim).traces == fit.traces
    doAssert fit.resized(1600, 1200, lim).timeMs == fit.timeMs
    let small = fit.resized(200, 100, lim)
    doAssert small.timeMs == Span(lo: 0, hi: 4000 / 6) and small.traces == Span(lo: -0.5,
      hi: 2499.5), $small
    # and back: all of it again, at the same scale
    doAssert small.resized(800, 600, lim) == fit
    # growing past the data: it stops there, moved back inside
    let late = Viewport(traces: Span(lo: 9900, hi: 9999.5), timeMs: v.timeMs, columns: 800,
      rows: 600)
    let grown = late.resized(1600, 600, lim)
    doAssert grown.traces == Span(lo: 9800.5, hi: 9999.5), $grown
    # a size not known yet (0): the spans as they are
    var unsized = v
    unsized.columns = 0
    doAssert unsized.resized(800, 600, lim).traces == v.traces

  block textSizeKeepsWholeAxes:
    let fit = fitted(lim, 800, 600)
    let zoom = Viewport(traces: Span(lo: 100, hi: 300), timeMs: Span(lo: 1000, hi: 1600),
      columns: 800, rows: 600)
    let small = zoom.resized(400, 300, lim)
    for (traces, newTraces) in [(fit.traces, fit.traces), (zoom.traces, small.traces)]:
      for (time, newTime) in [(fit.timeMs, fit.timeMs), (zoom.timeMs, small.timeMs)]:
        let v = Viewport(traces: traces, timeMs: time, columns: 800, rows: 600)
        let expected = Viewport(traces: newTraces, timeMs: newTime, columns: 400, rows: 300)
        doAssert v.resizedForText(400, 300, lim, lim) == expected, "text resize of " & $v
    let wider = limitsOf(layout, margin = 1)
    doAssert fit.resizedForText(400, 300, lim, wider).traces == fit.traces

  block scrollBarThumbs:
    let fit = fitAll(layout, 800, 600)
    doAssert fit.showsAll(axTraces, lim) and fit.showsAll(axTime, lim)
    doAssert fit.thumbOf(axTraces, lim, 2000, 20) == Thumb(start: 0, length: 2000)
    # a tenth of the traces in view, a third of the way in: the thumb is a
    # tenth of the track, a third of the way along the room it has
    let v = Viewport(traces: Span(lo: 2999.5, hi: 3999.5), timeMs: Span(lo: 0, hi: 4000),
      columns: 800, rows: 600)
    doAssert not v.showsAll(axTraces, lim) and v.showsAll(axTime, lim)
    let th = v.thumbOf(axTraces, lim, 2000, 20)
    doAssert near(th.length, 200) and near(th.start, 1800 * 3000 / 9000), $th
    # at least `least` pixels, so it can be grabbed
    let narrow = Viewport(traces: Span(lo: 0, hi: 4), timeMs: v.timeMs)
    doAssert narrow.thumbOf(axTraces, lim, 2000, 20).length == 20
    # dragged: the thumb stays under the pointer, and stops at the track's ends
    for moved in [-50.0, 37.5, 400.0]:
      let s = v.scrolled(axTraces, lim, 2000, 20, moved)
      doAssert near(s.thumbOf(axTraces, lim, 2000, 20).start, th.start + moved, 1e-6), $moved
      doAssert s.timeMs == v.timeMs and near(s.traces.width, v.traces.width)
    doAssert v.scrolled(axTraces, lim, 2000, 20, -1e6).traces.lo == -0.5
    doAssert v.scrolled(axTraces, lim, 2000, 20, 1e6).traces.hi == 9999.5
    # nothing to scroll: nothing moves
    doAssert fit.scrolled(axTime, lim, 600, 20, 100) == fit
    # a click on the track: a whole view towards it, stopping at the end
    doAssert v.paged(axTraces, 1, lim).traces == Span(lo: 3999.5, hi: 4999.5)
    doAssert v.paged(axTraces, -1, lim).traces == Span(lo: 1999.5, hi: 2999.5)
    doAssert v.paged(axTraces, 10, lim).traces == Span(lo: 8999.5, hi: 9999.5)

  block backGoesToTheViewBeforeAGesture:
    # the main panel shows no file (no layer), so only the data limits it
    var st = initAppState()
    st.laidOut(layout)
    let p = st.panel(MainPanel)
    doAssert p.laidOut and p.jumps == 1 and p.back.len == 0
    let fit = fitAll(layout, 800, 600)
    st.view(fit) # the plot's size arrives: no gesture
    let a = fit.zoomed(2, DataPoint(x: 100, tMs: 100), BothAxes, lim)
    st.view(a, remember = true) # a wheel burst starts
    let a2 = a.zoomed(2, DataPoint(x: 100, tMs: 100), BothAxes, lim)
    st.view(a2) # ... and goes on
    let b = a2.panned(10, 10, lim)
    st.view(b, remember = true) # a drag
    st.view(b, remember = true) # the same view again: nothing new to keep
    doAssert st.panel(MainPanel).back.len == 2, $st.panel(MainPanel).back.len
    # a drag away and back to `b`, then a new gesture: `b` is kept once
    st.view(b.panned(5, 0, lim), remember = true)
    st.view(b)
    st.view(b.panned(0, 5, lim), remember = true)
    doAssert st.panel(MainPanel).back.len == 3, $st.panel(MainPanel).back.len & " views kept"
    st.apply Command(kind: ckBack, panel: MainPanel)
    doAssert st.panel(MainPanel).view.sameSpans(b)
    # back: the view before the drag, with the plot's current size
    var resized = b
    resized.columns = 640
    st.view(resized)
    st.apply Command(kind: ckBack, panel: MainPanel)
    let q = st.panel(MainPanel)
    doAssert q.view.sameSpans(a2) and q.view.columns == 640 and q.jumps == 3, $q.view
    st.apply Command(kind: ckBack, panel: MainPanel)
    doAssert st.panel(MainPanel).view.sameSpans(fit) and st.panel(MainPanel).jumps == 4
    # nothing left: back does nothing and says nothing
    let logged = st.log.len
    st.apply Command(kind: ckBack, panel: MainPanel)
    doAssert st.panel(MainPanel).view.sameSpans(fit) and st.panel(MainPanel).jumps == 4
    doAssert st.log.len == logged
    # a bounded history
    let z = fit.zoomed(4, fit.centre, BothAxes, lim)
    for i in 0 ..< MaxBack + 10:
      st.view(z.panned(float64(i + 1), 0, lim), remember = true)
    doAssert st.panel(MainPanel).back.len == MaxBack
    # an unknown panel is ignored, with a warning
    st.apply Command(kind: ckBack, panel: PanelId(99))
    doAssert st.log.count(sevWarning) == 1
    st.shutdown()

  block nothingToRememberBeforeALayout:
    var st = initAppState()
    st.view(fitAll(layout, 800, 600), remember = true)
    st.view(fitAll(layout, 400, 600), remember = true)
    doAssert st.panel(MainPanel).back.len == 0
    st.shutdown()

  block wiggleLimitInTheState:
    # the long spread (400 traces) on a plot of 100 columns: the record opens
    # at the limit, from the first trace, all of its time
    withFixtures fx:
      var st = initAppState()
      st.view(Viewport(traces: Span(lo: 0, hi: 1), timeMs: Span(lo: 0, hi: 1), columns: 100,
        rows: 300)) # the plot's size, before a file
      st.apply Command(kind: ckOpen, paths: @[fx.longSpreadSegy()])
      doAssert waitUntil((discard st.drainInbox(); st.panel(MainPanel).laidOut))
      let ll = limitsOf(st.panel(MainPanel).layout)
      doAssert st.panel(MainPanel).layers[0].display.mode == dmWiggle
      var v = st.panel(MainPanel).view
      # (from the first trace's margin: half a spacing at overlap 1, wiggleMargin)
      doAssert v.traces == Span(lo: -1, hi: 99) and v.timeMs == ll[axTime].bounds, $v
      # a view wider than the limit, from whoever sends it, is narrowed to it
      st.view(Viewport(traces: Span(lo: 99.5, hi: 299.5), timeMs: v.timeMs, columns: 100,
        rows: 300))
      doAssert st.panel(MainPanel).view.traces.width == 100, $st.panel(MainPanel).view
      # density reaches further; back to wiggles narrows it, keeping its left edge
      st.density()
      st.view(Viewport(traces: Span(lo: 159.5, hi: 359.5), timeMs: v.timeMs, columns: 100,
        rows: 300), remember = true)
      doAssert st.panel(MainPanel).view.traces.width == 200
      let jumps = st.panel(MainPanel).jumps
      var d = st.panel(MainPanel).layers[0].display
      d.mode = dmWiggle
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      v = st.panel(MainPanel).view
      doAssert v.traces == Span(lo: 159.5, hi: 259.5) and st.panel(MainPanel).jumps == jumps + 1,
        $v
      # back to the density view before: kept to the wiggle limit
      st.view(v.panned(10, 0, ll), remember = true)
      st.apply Command(kind: ckBack, panel: MainPanel)
      doAssert st.panel(MainPanel).view.traces.width == 100
      # density: the whole record, by fit
      st.density()
      st.view(fitted(st.panel(MainPanel).viewLimits(100), 100, 300))
      doAssert st.panel(MainPanel).view.traces == ll[axTraces].bounds
      st.shutdown()

  block coreKeepsViewsInside:
    # a view past the data, from whoever sends it, is kept inside
    var st = initAppState()
    st.laidOut(layout)
    var past = fitAll(layout, 800, 600)
    past.traces = Span(lo: -100, hi: 50)
    past.timeMs = Span(lo: 3900, hi: 4500)
    st.view(past)
    let v = st.panel(MainPanel).view
    doAssert v.traces == Span(lo: -0.5, hi: 149.5) and v.timeMs == Span(lo: 3400, hi: 4000), $v
    st.shutdown()

when isMainModule:
  main()
