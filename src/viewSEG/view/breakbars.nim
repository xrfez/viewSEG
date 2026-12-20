## The first-break overlay as geometry: for each trace in view, a short bar
## across the trace's column at the time the model expects the first break,
## and another at the time it was picked (`core/firstbreaks`), in the plot's
## screen coordinates, whatever the orientation of the plot. A frontend draws
## the marks; nothing here knows a toolkit.
##
## - The bars follow the traces as the plot shows them: a position of the
##   plot is the trace the reader put there (`shown`: the sort order and the
##   filter), so a sorted or filtered plot has its bars on the right traces.
## - Only the traces in view are looked at.
## - Where the traces are closer than `LineBelow` pixels, a bar would be
##   narrower than its own thickness: the bars become a line through the
##   times of the traces, the model's and the pick's: for each pixel column
##   from the earliest to the latest time of the traces in it, so no trace's
##   time is dropped; a flagged trace is drawn on its own as well, and so is
##   a trace with a stored mark (up to `MaxLineMarks` of each).
## - A pick the fit finds off the model (`mismatched`) has a link along time
##   between the two bars and a heavier pick bar.
## - Times are drawn where the plot draws that sample: each trace's own time
##   axis moved to the layout's (`shiftOf`), and a pick also by the trace's
##   edit shift (`displayShiftMs`). The model is not moved by an edit.
## - A stored mark (`core/records/pickstore`, read as `PickMark`) of a trace in view is
##   drawn on that trace's live pick, in a third ink: kept (`bmKept`) two ticks along time at
##   the ends of the pick's bar, refused (`bmRefused`) one across its centre, cannot judge
##   (`bmUnjudged`) a half-length one there, and an override (`bmOverride`) its own bar at
##   the stored time, moved as the pick is, joined to the live pick in the stored ink
##   (drawn with the picks, whether or not the model is). An override is not drawn on a
##   killed trace; a verdict on one stays. A mark is drawn in dimmed stored ink when
##   `staleOf` says it is stale against `basis`. In line mode the stored marks follow the
##   pick's lines in draw order.
##   Without a live pick a verdict sits at the time it judged, stale. Polarity is never
##   drawn.
## - A pick not compared with the model (`faintOf`: low confidence, or no break found) is
##   `faint`.

import std/[algorithm, math, options]
import ../core/[edits, firstbreaks, geometry, orientation, panels, pickstrip, viewport]
import ../core/app/pickstate
import ../core/records/pickstore

export pickstrip.screenOf

const
  LineBelow* = 3.0     ## pixels a trace, under which the marks are lines
  MaxLineMarks* = 2000 ## the most flagged traces drawn on their own in a line

type
  MarkKind* = enum
    bmModel    ## the model's bar or line
    bmPick     ## the pick's
    bmLink     ## joins the two of a mismatched trace
    bmKept     ## a stored verdict "good": two ticks along time at the ends of the pick's bar
    bmRefused  ## "bad": a tick along time across the bar's centre
    bmUnjudged ## "cannot judge": a half-length tick at the centre
    bmOverride ## a stored override: a bar at its time, linked to the live pick

  BreakMark* = object
    ## A segment, in screen pixels.
    kind*: MarkKind
    a*, b*: Vec2
    position*: int ## the plot's position of the trace (a line's: of its first end)
    trace*: int    ## the trace's number in its file (-1 for a line)
    faint*: bool   ## a pick of low confidence
    heavy*: bool   ## a pick that disagrees with the model
    stale*: bool   ## a stored mark that no longer matches the shown picks

  BreakGeometry* = object
    marks*: seq[BreakMark]
    lines*: bool          ## the marks are lines through the traces, not a bar each
    perPosition*: float32 ## the pixels between two traces

func barWidth*(size: BreakSize; perPos, ui: float32): float32 =
  ## How long the model's bar is, in pixels, for traces `perPos` pixels apart on a screen
  ## whose interface scale is `ui` (1 = 100 %): a share of one trace's width, kept between
  ## a least (so it shows on a dense record) and a most. Small is the overlay's first size,
  ## with no least.
  case size
  of bzSmall: min(perPos * 0.8, 40 * ui)
  of bzMedium: clamp(perPos * 0.8, 7 * ui, 40 * ui)
  of bzLarge: clamp(perPos, 10 * ui, 60 * ui)

func pickShare*(size: BreakSize): float32 =
  ## The pick's bar's length as a share of the model's (a little shorter, so a pick on the
  ## model leaves its ends showing).
  if size == bzSmall: 0.7 else: 0.8

func barThickness*(size: BreakSize; kind: MarkKind; heavy, lines: bool): float32 =
  ## A mark's thickness in interface units (a pixel at 100 %; the frontend scales it): at
  ## least 3 for a bar, a pick that disagrees with the model heavier, a line thinner.
  if kind == bmLink: return 1.4
  if kind in bmKept .. bmUnjudged: return (if lines: 1.8 else: 4.4)
  if lines: return (if size == bzLarge: 2.2 else: 1.8)
  case size
  of bzSmall: (if kind == bmModel: 2.6 elif heavy: 4.0 else: 3.2)
  of bzMedium: (if kind == bmPick and heavy: 5.0 else: 3.4)
  of bzLarge: (if kind == bmPick and heavy: 6.5 else: 4.6)

func isStored*(k: MarkKind): bool {.inline.} =
  ## Whether `k` is a stored mark's kind (a third ink), not the model's, the pick's or a link.
  k in bmKept .. bmOverride

func markOpacity*(m: BreakMark): float32 {.inline.} =
  ## The opacity of a mark's ink in both renderers. A stale stored mark keeps its shape.
  case m.kind
  of bmLink: 0.55'f32
  of bmPick: (if m.faint: 0.45'f32 else: 1'f32)
  of bmModel: 1'f32
  of bmKept, bmRefused, bmUnjudged, bmOverride: (if m.stale: 0.7'f32 else: 1'f32)

func staleIn*(b: FirstBreaks; rows: openArray[PickMark]; traces: Slice[int]; basis: uint64): bool =
  ## Whether any mark in the record's `traces` differs from the completed picks `b`.
  ## `rows` are in file trace order and `basis` is the basis of `b`.
  result = false
  if b.state == bkDone:
    var i = rows.lowerBound(int64(traces.a), proc (mark: PickMark; key: int64): int =
      cmp(mark.trace, key))
    while i < rows.len and rows[i].trace <= int64(traces.b):
      let mark {.cursor.} = rows[i]
      if mark.staleOf(basis, b.pickOf(int(mark.trace))) != msCurrent:
        return true
      inc i

func shows*(k: MarkKind; picks, model: bool): bool {.inline.} =
  ## Whether a mark of kind `k` is drawn when the picks are shown (`picks`) and the model is
  ## (`model`): each bar by its own switch, the joining line only when both are; a stored
  ## mark is a mark on the pick, so with the picks.
  case k
  of bmModel: model
  of bmPick: picks
  of bmLink: picks and model
  of bmKept, bmRefused, bmUnjudged, bmOverride: picks

func along*(p: Vec2; s: ScreenAxis): float32 {.inline.} =
  if s == saX: p.x else: p.y

func at*(s: ScreenAxis; a, b: float32): Vec2 {.inline.} =
  ## The point `a` along screen axis `s` and `b` along the other.
  if s == saX: Vec2(x: a, y: b) else: Vec2(x: b, y: a)

func other*(s: ScreenAxis): ScreenAxis {.inline.} = (if s == saX: saY else: saX)

func breakGeometry*(b: FirstBreaks; shown: openArray[int]; layout: PanelLayout;
    view: Viewport; m: Turn; plot: Rect; size = bzMedium; ui = 1'f32;
    showWeak = true; edits = FileEdits(); killed: seq[int] = @[];
    stored: openArray[PickMark]; basis = 0'u64): BreakGeometry =
  ## The marks of the traces of `layout` in `view`, in `plot` (pixels),
  ## turned as `m` says, bars of `size` (`barWidth`; `ui`: the interface
  ## scale). `shown[position]` is the file trace at each position. Without
  ## `showWeak` a pick that is `faint` has no mark. Empty unless `b` is done.
  ## `modelOf` and `pickOf` are file time. Both are drawn on the layout's axis
  ## (header alignment, `shiftOf`). The pick, including a far-off first-pass
  ## marker (`pickOf`), is then moved by the trace's edit shift
  ## (`displayShiftMs`): display time, the same move the plot applies to the
  ## samples. The model is not moved by an edit. A killed trace is not moved
  ## (`killed`: the traces a project rule kills too, ascending).
  ## A reversal changes no time. `stored` are the record's stored marks in file trace order
  ## (`markRows`) and `basis` what the shown picks were made with (`basisOf`): each mark of
  ## a trace in view is placed as the module's page says, `stale` by `staleOf`. Stored marks
  ## follow the pick lines in line mode. An empty `stored` adds no marks.
  result = BreakGeometry()
  if b.state != bkDone or shown.len == 0 or layout.traces <= 0: return
  let ta = m.along[axTraces]
  let tb = m.along[axTime]
  let perPos = plot.size.along(ta) / max(float32(view.traces.hi - view.traces.lo), 1e-9)
  result.perPosition = perPos
  let vis = visiblePositions(layout, view)
  if vis.b < vis.a: return
  let (t0, t1) = (plot.pos.along(tb), plot.pos.along(tb) + plot.size.along(tb))
  func inside(y: float32): bool = y >= t0 - 2 and y <= t1 + 2
  func centre(p: int): float32 = screenOf(view, m, plot, axTraces, float64(p))
  result.lines = perPos < LineBelow
  func times(trace: int): (float64, float64) =
    let sh = b.shiftOf(trace)
    (b.modelOf(trace) + sh, b.pickOf(trace) + sh + displayShiftMs(edits, trace, layout.dtMs,
      killed.binarySearch(trace) >= 0))
  let tick = 3 * ui ## half the length of a verdict's tick along time
  proc addStored(o: var seq[BreakMark]; rows: openArray[PickMark]; trace, p: int;
      c, h: float32) {.nimcall.} =
    ## The stored marks of file trace `trace` at position `p`, centre `c`, a bar of half
    ## length `h`. `rows` is passed in: the proc does not capture the record's marks.
    var i = rows.lowerBound(int64(trace), proc (mark: PickMark; key: int64): int =
      cmp(mark.trace, key))
    if i >= rows.len or rows[i].trace != trace: return
    let dead = killed.binarySearch(trace) >= 0 or edits.has(teKilled, trace)
    let live = b.pickOf(trace)
    let move = b.shiftOf(trace) + displayShiftMs(edits, trace, layout.dtMs, dead)
    func timeY(t: float64): float32 =
      (if t.isNaN: NaN.float32 else: screenOf(view, m, plot, axTime, t + move))
    template put(which: MarkKind; x0, x1, y0, y1: float32; old: bool) =
      o.add BreakMark(kind: which, a: tb.other.at(x0, y0), b: tb.other.at(x1, y1),
        position: p, trace: trace, stale: old)
    while i < rows.len and rows[i].trace == trace:
      let mk = rows[i]
      inc i
      let stale = mk.staleOf(basis, live) != msCurrent
      if mk.verdict != pvNone:
        var y = timeY(live)
        var late = stale
        if y.isNaN and mk.algorithmMs.isSome:
          (y, late) = (timeY(mk.algorithmMs.get), true)
        if not y.isNaN and inside(y):
          case mk.verdict
          of pvGood:
            put(bmKept, c - h, c - h, y - tick, y + tick, late)
            put(bmKept, c + h, c + h, y - tick, y + tick, late)
          of pvBad: put(bmRefused, c, c, y - tick, y + tick, late)
          else: put(bmUnjudged, c, c, y - tick / 2, y + tick / 2, late)
      if mk.pickMs.isSome and not dead:
        let y = timeY(mk.pickMs.get)
        let liveY = timeY(live)
        if not y.isNaN and inside(y): put(bmOverride, c - h, c + h, y, y, stale)
        if not y.isNaN and not liveY.isNaN and liveY != y and (inside(y) or inside(liveY)):
          put(bmOverride, c, c, liveY, y, stale)
  if not result.lines:
    let half = barWidth(size, perPos, ui) / 2
    for p in vis.a .. min(vis.b, shown.high):
      let trace = shown[p]
      let (model, pick) = times(trace)
      let c = centre(p)
      let off = b.mismatched(trace)
      var ym, yp = NaN.float32
      if not model.isNaN: ym = screenOf(view, m, plot, axTime, model)
      if not pick.isNaN: yp = screenOf(view, m, plot, axTime, pick)
      if not ym.isNaN and inside(ym):
        result.marks.add BreakMark(kind: bmModel, a: tb.other.at(c - half, ym),
          b: tb.other.at(c + half, ym), position: p, trace: trace)
      if not yp.isNaN and inside(yp) and (showWeak or not b.faintOf(trace)):
        let h = half * pickShare(size)
        result.marks.add BreakMark(kind: bmPick, a: tb.other.at(c - h, yp),
          b: tb.other.at(c + h, yp), position: p, trace: trace,
          faint: b.faintOf(trace), heavy: off)
      if off and not ym.isNaN and not yp.isNaN and (inside(ym) or inside(yp)):
        result.marks.add BreakMark(kind: bmLink, a: tb.other.at(c, ym), b: tb.other.at(c, yp),
          position: p, trace: trace)
      if stored.len > 0: result.marks.addStored(stored, trace, p, c, half * pickShare(size))
  else:
    # a line through the times, drawn per pixel column from the earliest to the
    # latest time any trace of the column has (so no trace's time is dropped when
    # several share a pixel), and each flagged trace on its own
    let width = int(ceil(plot.size.along(ta))) + 1
    var lo, hi: array[bmModel .. bmPick, seq[float32]]
    for k in bmModel .. bmPick:
      lo[k] = newSeq[float32](width)
      hi[k] = newSeq[float32](width)
      for i in 0 ..< width:
        lo[k][i] = Inf
        hi[k][i] = -Inf
    var flagged = 0
    for p in vis.a .. min(vis.b, shown.high):
      let trace = shown[p]
      let (model, pick) = times(trace)
      let c = centre(p)
      let col = clamp(int(floor(c - plot.pos.along(ta))), 0, width - 1)
      var ys: array[bmModel .. bmPick, float32]
      for (kind, value) in [(bmModel, model), (bmPick, pick)]:
        ys[kind] = NaN.float32
        if not value.isNaN and (showWeak or kind == bmModel or not b.faintOf(trace)):
          ys[kind] = screenOf(view, m, plot, axTime, value)
          if inside(ys[kind]):
            lo[kind][col] = min(lo[kind][col], ys[kind])
            hi[kind][col] = max(hi[kind][col], ys[kind])
      if b.mismatched(trace) and flagged < MaxLineMarks and not ys[bmModel].isNaN and
          not ys[bmPick].isNaN:
        inc flagged
        result.marks.add BreakMark(kind: bmLink, a: tb.other.at(c, ys[bmModel]),
          b: tb.other.at(c, ys[bmPick]), position: p, trace: trace)
        result.marks.add BreakMark(kind: bmPick, a: tb.other.at(c - 2, ys[bmPick]),
          b: tb.other.at(c + 2, ys[bmPick]), position: p, trace: trace, heavy: true)
    for kind in bmModel .. bmPick:
      for col in 0 ..< width:
        if hi[kind][col] >= lo[kind][col]:
          # at least a pixel long, so a column of one time shows
          let (y0, y1) = (lo[kind][col] - 0.6, hi[kind][col] + 0.6)
          let x = plot.pos.along(ta) + float32(col) + 0.5
          result.marks.add BreakMark(kind: kind, a: tb.other.at(x, y0), b: tb.other.at(x, y1),
            position: -1, trace: -1)
    if stored.len > 0:
      var marked = 0
      for p in vis.a .. min(vis.b, shown.high):
        let before = result.marks.len
        result.marks.addStored(stored, shown[p], p, centre(p), 2)
        if result.marks.len > before: inc marked
        if marked == MaxLineMarks: break

proc breakGeometry*(b: FirstBreaks; shown: openArray[int]; layout: PanelLayout;
    view: Viewport; m: Turn; plot: Rect; size = bzMedium; ui = 1'f32;
    showWeak = true; edits = FileEdits(); killed: seq[int] = @[]): BreakGeometry =
  ## As above, with no stored marks.
  const none: seq[PickMark] = @[]
  breakGeometry(b, shown, layout, view, m, plot, size, ui, showWeak, edits, killed, none, 0)
