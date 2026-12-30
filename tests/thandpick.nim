## Removing the user branch in staleOf makes "a hand pick became stale" fail.
## Ignoring the edit shift fails the pixel round trip. With the bars left at the picker's own
## origin, "the program's bar is not where the plot draws its sample". Hiding weak picks
## unconditionally loses the comparison in both modes. Reusing the verdict refusal told the
## user to call wait. Removing the source restriction from DELETE removes the agent's row.
## Dropping the disk stamp accepts a write after replacement.
## With the hand picks gated on finished picks again, "with waiting picks no hand pick is drawn";
## with the picker's shift used for them, "with waiting picks the hand picks moved"; with an
## agent's verdict or override drawn then, "drew a mark that needs the program's picks"; without
## the look whether the trace's start is held, an IndexDefect, or "a hand pick was drawn on a trace
## whose start is not held"; with a NaN start kept, "an unknown start does not count as 0".
## Removing an availability guard loses its refusal, and removing the trace bounds, kill
## or sample checks loses the reason the pick was skipped. Without the check of an unknown
## start, "a trace with no known start is said to end before the pick".
## With a hand pick's dot as thick as a line in line mode, "the dot of a pick by hand is 1.8 px
## in radius at 0.3 px a trace". With bars only at three pixels a trace or more, with bars only for
## the picks without a dot near them, or with a bar drawn under the program's marks of the traces
## after it, "is not covered by the ink of a pick by hand". With a line between picks on
## neighbouring traces, "a run that steps 8 ms covers". With bars as thick as the program's, "the
## bar of a pick by hand is 3.2 px thick".
## With a least width that leaves out the interface's scale, "the bar of a pick by hand is 5.0 px
## long"; with none, "is not covered" again. With dot spacing removed, "a straight run covers";
## with it at 1.25 dot widths, "1 dots for two picks 8 traces and 8 ms apart"; at one, without the
## interface's scale, or with the larger of the distances across traces and time, "dots for two
## picks"; with only the latest dot checked, "a dot overlaps an earlier dot".
## With a removal taken for a new file, "a removal made a content for a file with none"; with it
## left out while a pick waits, "a removal after a waiting pick was lost". With a pick that waits
## for the project being opened, "a pick was kept for the project being opened".

import std/[assertions, importutils, json, math, options, os, random, sequtils, strutils, times]
from parseSEG import initTraceKeys, TraceKeys
import viewSEG/core/[agentlevel, edits, firstbreaks, geometry, identity, inbox, log,
  orientation, panels, session, viewport]
from viewSEG/core/pick import Pick
import viewSEG/core/state {.all.}
from viewSEG/core/appstate import Remembered
from viewSEG/core/flows/base import NoContent
from viewSEG/core/pathlist import `[]`
from viewSEG/core/reads/files import rememberedAt
import viewSEG/core/app/[gathersources, pickstate]
import viewSEG/core/records/[pickstore, queries, schema, storeprotocol, storethread]
import viewSEG/remote/schema as commandSchema
from viewSEG/remote/tools import Frontend, runCommand
import viewSEG/view/[breakbars, breakpaint]
import utils/[breakfiles, fixtures, gatherfiles, waiting]

privateAccess(Session)
privateAccess(AppState)
privateAccess(ProjectState)
privateAccess(Remembered)

const WaitMs = 30_000

func starting(ms: varargs[float64]): seq[TraceKeys] =
  ## A file's keys whose traces 0, 1, ... start at `ms`.
  for start in ms:
    var keys = initTraceKeys()
    keys.t0Ms = start
    result.add keys

proc main*() =
  block userTime:
    let mark = PickMark(source: psUser, pickMs: some(120.5), basis: 7)
    doAssert mark.staleOf(8, 131.0) == msCurrent, "a hand pick became stale"
    doAssert PickMark(source: psAgent, basis: 7).staleOf(8, 131.0) == msBasisChanged

  block pixelRoundTrip:
    let breaks = FirstBreaks(state: bkDone, first: 3, dtMs: 2, shiftMs: @[-50.0, 0.0],
      pickMs: @[131.0, 140.0], modelMs: @[122.0, 125.0])
    var edits = FileEdits()
    doAssert edits.setTimeShifts(@[3], 8, 2) == 1
    let layout = PanelLayout(traces: 2, samples: 100, dtMs: 2)
    let view = Viewport(traces: Span(lo: -0.5, hi: 1.5), timeMs: Span(lo: 0, hi: 200))
    let plot = Rect(size: vec2(200, 200))
    let at = view.dataAt(plot, vec2(150, 82), TimeDown)
    # Trace 3 starts 50 ms after the plot does: what the hover says of it.
    let fileMs = Pick(at: at, trace: 3, laterMs: 50).fileTime(edits, layout.dtMs)
    doAssert abs(fileMs - 124) < 0.001, "the press did not undo both shifts"
    let rows = @[PickMark(trace: 3, source: psUser, pickMs: some(fileMs))]
    let keys = starting(0.0, 0.0, 0.0, 50.0, 0.0)
    let g = breakGeometry(breaks, @[4, 3], layout, view, TimeDown, plot,
      edits = edits, stored = rows, keys = keys)
    var dots = 0
    for mark in g.marks:
      if mark.kind == bmHandDot:
        inc dots
        doAssert mark.trace == 3 and abs(mark.a.x - 150) < 0.01 and abs(mark.a.y - 82) < 0.01,
          "the hand pick did not return to the clicked pixel"
      if mark.kind == bmPick and mark.trace == 3:
        doAssert mark.faint, "the program's pick was not faint"
    doAssert dots == 1, "the hand pick has no filled centre"
    let zoomed = Rect(size: vec2(4, 200))
    let pair = @[rows[0], PickMark(trace: 4, source: psUser, pickMs: some(140.0))]
    let line = breakGeometry(breaks, @[4, 3], layout, view, TimeDown, zoomed,
      edits = edits, stored = pair, keys = keys)
    doAssert line.lines and line.marks.countIt(it.kind == bmHandDot) == 2,
      "two hand picks far apart in time are not two dots in line mode"
    let killed = breakGeometry(breaks, @[4, 3], layout, view, TimeDown, plot,
      edits = edits, killed = @[3], stored = rows, keys = keys)
    for mark in killed.marks:
      doAssert mark.kind notin {bmHand, bmHandDot}, "a killed trace drew its hand pick"

  block everyZoom:
    ## Every pick has a bar at its own time, on the plot and in the picture of an agent's strip,
    ## and a dot of the same pixels at every zoom. Nearby dots are thinned in screen space.
    const n = 4000
    const middle = n div 2
    let layout = PanelLayout(traces: n, samples: 400, dtMs: 1)
    let shown = toSeq(0 ..< n)
    let zeros = newSeq[float64](n)
    let keys = starting(zeros)
    var made = FirstBreaks(state: bkDone, dtMs: 1, shiftMs: zeros, modelMs: newSeqWith(n, 300.0),
      pickMs: newSeqWith(n, 300.0), confidence: newSeqWith(n, 1.0), flagged: newSeq[bool](n))
    # The program's pick on the middle trace is flagged, and an agent has an override there.
    made.pickMs[middle] = 250
    made.flagged[middle] = true
    let override = PickMark(trace: middle, source: psAgent, reason: "r", pickMs: some(120.0))
    let plot = Rect(size: vec2(400, 400))
    proc user(trace: int; ms: float64): PickMark =
      PickMark(trace: int64(trace), source: psUser, pickMs: some(ms))
    proc drawn(b: FirstBreaks; rows: seq[PickMark]; perTrace: float64; m = TimeDown;
        ui = 1'f32; size = bzMedium; timeMs = Span(lo: 0, hi: 400)): BreakGeometry =
      let half = 200 / perTrace
      let view = Viewport(traces: Span(lo: middle.float64 - half, hi: middle.float64 + half),
        timeMs: timeMs)
      breakGeometry(b, shown, layout, view, m, plot, size, ui, stored = rows, keys = keys)
    proc dots(g: BreakGeometry): seq[BreakMark] = g.marks.filterIt(it.kind == bmHandDot)
    proc painted(g: BreakGeometry; ui: float32; size = bzMedium): seq[Rgba] =
      let white = Rgba(r: 255, g: 255, b: 255, a: 255)
      let ink = Rgba(a: 255)
      result = newSeqWith(400 * 400, white)
      result.paintMarks(400, 400, g, size, ui, true, true, white, white, ink)
    proc inked(g: BreakGeometry; ui: float32): Rect =
      ## Where the picture has the ink of the picks by hand.
      var (lo, hi) = (vec2(400, 400), vec2(-1, -1))
      for i, p in g.painted(ui):
        if p.r == 0:
          let (x, y) = (float32(i mod 400), float32(i div 400))
          (lo, hi) = (vec2(min(lo.x, x), min(lo.y, y)), vec2(max(hi.x, x), max(hi.y, y)))
      Rect(pos: lo, size: vec2(hi.x - lo.x, hi.y - lo.y))
    let waiting = FirstBreaks(state: bkComputing)
    block coveredPixels:
      # The most a dot on every pick covers of these runs: at 3 px a trace, and at 0.3 px.
      const (EveryStraight, EverySteps) = (2400, 4800)
      let straight = toSeq(0 ..< n).mapIt(user(it, 200))
      let steps = toSeq(0 ..< n).mapIt(user(it, 200 + 8 * float64(it mod 2)))
      for perTrace in [0.3, 1.0, 2.0, 3.0, 5.0, 60.0]:
        let flat = waiting.drawn(straight, perTrace).painted(1).countIt(it.r < 255)
        let stepped = waiting.drawn(steps, perTrace).painted(1).countIt(it.r < 255)
        doAssert flat < EveryStraight, "a straight run covers " & $flat & " pixels at " &
          $perTrace & " px a trace, not under " & $EveryStraight
        doAssert stepped < EverySteps, "a run that steps 8 ms covers " & $stepped &
          " pixels at " & $perTrace & " px a trace, not under " & $EverySteps
    block everyPickInked:
      # Clusters of picks around the program's, which the painting draws in the paper's colour.
      var r = initRand(20261230)
      for round in 1 .. 300:
        let perTrace = 0.3 * pow(200.0, r.rand(1.0)) # 0.3 to 60
        let m = [TimeDown, turnOf(orTimeAcross)][r.rand(1)]
        let ui = [1'f32, 2'f32][r.rand(1)]
        let size = r.sample([bzSmall, bzMedium, bzLarge])
        let span = r.sample([Span(lo: 0, hi: 400), Span(lo: 270, hi: 330), Span(lo: 0, hi: 1600)])
        let gap = r.rand(1 .. 40)
        var rows: seq[PickMark] = @[]
        var trace = middle - r.rand(0 .. 200)
        for _ in 1 .. r.rand(2 .. 200):
          rows.add user(trace, 300 + r.sample([0.0, 8.0, r.rand(-30.0 .. 30.0)]))
          trace += r.rand(1 .. gap)
        let half = 200 / perTrace
        let view = Viewport(traces: Span(lo: middle.float64 - half, hi: middle.float64 + half),
          timeMs: span)
        for b in [waiting, made]:
          let picture = b.drawn(rows, perTrace, m, ui, size, span).painted(ui, size)
          for row in rows:
            let point = view.screenAt(plot, DataPoint(x: float64(row.trace), tMs: row.pickMs.get),
              m)
            if point.x >= 0 and point.x < 400 and point.y >= 0 and point.y < 400:
              doAssert picture[int(point.y) * 400 + int(point.x)].r < 255, "round " & $round &
                ": the pick on trace " & $row.trace & " at " & $row.pickMs.get &
                " ms is not covered by the ink of a pick by hand at " & $perTrace &
                " px a trace (" & $rows.len & " picks, " & $b.state & ")"
    for perTrace in [0.3, 1.0, 2.0, 3.0, 5.0, 60.0]:
      let at = " at " & $perTrace & " px a trace"
      for size in BreakSize:
        let g = made.drawn(@[user(middle, 200)], perTrace, size = size)
        doAssert barThickness(size, bmHandDot, false, g.lines) ==
          barThickness(size, bmHandDot, false, false), "the dot of a pick by hand is " &
          $barThickness(size, bmHandDot, false, g.lines) & " px in radius" & at
        doAssert barThickness(size, bmHand, false, g.lines) ==
          barThickness(size, bmHand, false, true), "the bar of a pick by hand is " &
          $barThickness(size, bmHand, false, g.lines) & " px thick" & at
      for m in [TimeDown, turnOf(orTimeAcross)]:
        let time = m.along[axTime]
        for ui in [1'f32, 2'f32]:
          for (b, rows) in [(FirstBreaks(state: bkComputing), @[user(middle, 200)]),
              (made, @[user(middle, 200)]), (made, @[user(middle, 200), override])]:
            let g = b.drawn(rows, perTrace, m, ui)
            let own = g.dots
            doAssert own.len == 1, $own.len & " dots for one pick" & at
            doAssert abs(own[0].a.along(time) - 200) < 0.01 and
              abs(own[0].a.along(time.other) - 200) < 0.01, "the dot is not at the pick" & at
          let ink = FirstBreaks().drawn(@[user(middle, 200)], perTrace, m, ui).inked(ui)
          let wide = 2 * 3.4'f32 * ui
          doAssert abs(ink.size.along(time) - wide) <= 2 and
            ink.size.along(time.other) >= wide - 2, "the painted dot is " & $ink.size & at
          for span in [Span(lo: 0, hi: 400), Span(lo: 0, hi: 800)]:
            let g = waiting.drawn(@[user(middle - 2, 200), user(middle - 1, 208),
              user(middle + 1, 200), user(middle + 2, 260)], perTrace, m, ui, timeMs = span)
            doAssert g.dots.anyIt(it.position == middle + 2),
              "a pick 60 ms off the run has no dot" & at
            let bars = g.marks.filterIt(it.kind == bmHand)
            doAssert bars.mapIt(it.position) == @[middle - 2, middle - 1, middle + 1, middle + 2],
              "not one bar for each pick" & at
            for bar in bars:
              let long = bar.b.along(time.other) - bar.a.along(time.other)
              doAssert bar.a.along(time) == bar.b.along(time) and
                abs(long - max(perTrace, 5 * ui)) < 0.01, "the bar of a pick by hand is " &
                $long & " px long" & at
      for step in [1, 2]:
        let pair = waiting.drawn(@[user(middle, 200), user(middle + step, 202)], perTrace)
        let expected = if hypot(perTrace * float64(step), 2) < 7.14: @[middle]
          else: @[middle, middle + step]
        doAssert pair.dots.mapIt(it.position) == expected, "a pair has the wrong dots" & at
    # A dot is 6.8 px wide: 7 px apart, the second pick has its own dot only when it is also later.
    for m in [TimeDown, turnOf(orTimeAcross)]:
      # Two picks 8 traces and 8 ms apart on a wide plot of 1500 traces: 7.4 px as a density
      # picture, 8.3 px as wiggles.
      for perTrace in [0.89, 1.0]:
        let pair = waiting.drawn(@[user(middle, 200), user(middle + 8, 208)], perTrace, m,
          timeMs = Span(lo: 0, hi: 1600))
        doAssert pair.dots.mapIt(it.position) == @[middle, middle + 8], $pair.dots.len &
          " dots for two picks 8 traces and 8 ms apart at " & $perTrace & " px a trace"
      for ui in [1, 2]:
        for (traces, later, count) in [(7, 0, 1), (7, 3, 2), (8, 0, 2)]:
          let pair = waiting.drawn(@[user(middle, 200),
            user(middle + traces * ui, float64(200 + later * ui))], 1, m, float32(ui))
          doAssert pair.dots.len == count, $pair.dots.len & " dots for two picks " & $traces &
            " px and " & $later & " ms apart at scale " & $ui
    let separated = waiting.drawn(@[user(middle, 200), user(middle + 1, 205.5)], 5)
    doAssert separated.dots.len == 2, "diagonal distance between dots was lost"
    let earlier = waiting.drawn(@[user(middle, 200), user(middle + 1, 222),
      user(middle + 2, 202)], 3)
    doAssert earlier.dots.mapIt(it.position) == @[middle, middle + 1], "a dot overlaps an earlier dot"

  block weakComparison:
    let b = FirstBreaks(state: bkDone, pickMs: @[480.0, 418.0], confidence: @[0.0, 0.0])
    let layout = PanelLayout(traces: 2, samples: 500, dtMs: 2)
    let view = Viewport(traces: Span(lo: -0.5, hi: 1.5), timeMs: Span(lo: 0, hi: 600))
    for width in [4, 200]:
      let plot = Rect(size: vec2(width.float32, 600))
      let g = breakGeometry(b, @[0, 1], layout, view, TimeDown, plot, showWeak = false,
        stored = @[PickMark(trace: 0, source: psUser, pickMs: some(400.0))],
        keys = starting(0.0, 0.0))
      var seen = false
      for m in g.marks:
        if m.kind == bmPick:
          doAssert m.trace == 0 and m.faint, "only the comparison should be visible and faint"
          seen = true
      doAssert seen, "missing weak comparison at width " & $width

  block oneOrigin:
    ## The record's first trace (2) starts 50 ms after the others and is filtered out: the
    ## picker's origin is 50, the plot's 0, and each sample of traces 3 and 4 is drawn at its
    ## own file time.
    let breaks = FirstBreaks(state: bkDone, first: 2, dtMs: 2, originMs: 50,
      shiftMs: @[0.0, 50.0, 50.0], pickMs: @[60.0, 131.0, 140.0], modelMs: @[55.0, 122.0, 125.0])
    let layout = PanelLayout(traces: 2, samples: 100, dtMs: 2)
    let view = Viewport(traces: Span(lo: -0.5, hi: 1.5), timeMs: Span(lo: 0, hi: 200))
    let plot = Rect(size: vec2(200, 200))
    let at = view.dataAt(plot, vec2(50, 120), TimeDown)
    let fileMs = Pick(at: at, trace: 3).fileTime(FileEdits(), layout.dtMs)
    doAssert abs(fileMs - 120) < 0.001, "the click is not at the time under the pointer"
    let g = breakGeometry(breaks, @[3, 4], layout, view, TimeDown, plot,
      stored = @[PickMark(trace: 3, source: psUser, pickMs: some(fileMs))],
      keys = starting(0.0, 0.0, 50.0, 0.0, 0.0))
    var seen: set[MarkKind]
    for mark in g.marks:
      if mark.trace == 3 and mark.kind in {bmModel, bmPick, bmHandDot}:
        seen.incl mark.kind
        let want = case mark.kind
          of bmModel: 122.0
          of bmPick: 131.0
          else: 120.0
        doAssert abs(mark.a.y - want) < 0.01,
          "the program's bar is not where the plot draws its sample: " & $mark.kind & " at " &
            $mark.a.y
    doAssert seen == {bmModel, bmPick, bmHandDot}, $seen

  block noResult:
    ## The same record, with one more hand pick on a shifted trace and an agent's override:
    ## his picks stand at one pixel whatever the program's picks are doing, as bars and as a
    ## line; the program's bars, his link to them and the agent's marks come with the result.
    let made = FirstBreaks(state: bkDone, first: 2, dtMs: 2, originMs: 50,
      shiftMs: @[0.0, 50.0, 50.0], pickMs: @[60.0, 131.0, 140.0], modelMs: @[55.0, 122.0, 125.0])
    var waiting, failed = made
    waiting.state = bkComputing
    failed.state = bkFailed
    var edits = FileEdits()
    doAssert edits.setTimeShifts(@[4], 8, 2) == 1
    let layout = PanelLayout(traces: 2, samples: 100, dtMs: 2)
    let view = Viewport(traces: Span(lo: -0.5, hi: 1.5), timeMs: Span(lo: 0, hi: 200))
    let keys = starting(0.0, 0.0, 50.0, 0.0, 0.0)
    let rows = @[PickMark(trace: 3, source: psUser, pickMs: some(120.0)),
      PickMark(trace: 3, source: psAgent, verdict: pvBad, reason: "r", pickMs: some(90.0),
        algorithmMs: some(131.0)),
      PickMark(trace: 4, source: psUser, pickMs: some(150.0))]
    proc hand(b: FirstBreaks; what: string; width: int; killed: seq[int] = @[]): seq[BreakMark] =
      ## The hand-pick marks of `b` in a plot `width` pixels wide. Any other mark needs `b` done.
      let plot = Rect(size: vec2(width.float32, 200))
      let g = breakGeometry(b, @[3, 4], layout, view, TimeDown, plot, edits = edits,
        killed = killed, stored = rows, keys = keys)
      for mark in g.marks:
        if mark.kind in {bmHand, bmHandDot}: result.add mark
        else:
          doAssert b.state == bkDone, what & " drew a mark that needs the program's picks: " &
            $mark.kind & " at width " & $width
    for width in [200, 4]:
      let want = hand(made, "the made picks", width)
      var places: seq[float32]
      for mark in want:
        if mark.a == mark.b or width == 4: places.add mark.b.y
      doAssert places.anyIt(abs(it - 120) < 0.01) and places.anyIt(abs(it - 158) < 0.01),
        "the hand picks are not at their file time and edit shift: " & $places
      for (b, what) in [(waiting, "waiting picks"), (failed, "failed picks"),
          (FirstBreaks(), "no result")]:
        let got = hand(b, what, width)
        var same = want
        # his link to the program's pick comes with the result
        same.keepItIf(it.kind == bmHandDot or it.a.y == it.b.y or width == 4)
        doAssert got.len > 0, "with " & what & " no hand pick is drawn at width " & $width
        doAssert got == same, "with " & what & " the hand picks moved at width " & $width &
          ": " & $got & " for " & $same
      doAssert hand(waiting, "a kill", width, @[3, 4]).len == 0, "a killed trace drew its hand pick"
      for b in [waiting, made]:
        for mark in breakGeometry(b, @[3, 4], layout, view, TimeDown,
            Rect(size: vec2(width.float32, 200)), edits = edits, stored = rows,
            keys = starting(0.0, 0.0, 50.0)).marks:
          doAssert mark.kind notin {bmHand, bmHandDot},
            "a hand pick was drawn on a trace whose start is not held"
    doAssert ownShift(starting(NaN), 0, 50) == 50, "an unknown start does not count as 0"

  block access:
    var st = initAppState()
    defer: st.shutdown()
    for level in AgentLevel:
      doAssert doorWords(ckHandPick, level, needOf(Command(kind: ckHandPick))).len > 0,
        "a control level admitted a hand pick"
      st.useLiveAgentLevel(level)
      var applied = false
      let reply = parseJson(st.runCommand(Frontend(), """{"kind":"hand pick"}""", applied))
      doAssert reply["isError"].getBool and not applied, "an agent reached the hand-pick command"
    var kind: CommandKind
    doAssert commandSchema.kindOf(%*{"kind": "hand pick"}, kind).len > 0
    st.apply Command(kind: ckHandPick, pickPanel: MainPanel, origin: coAgent)
    doAssert "Only the user" in st.log[st.log.len - 1].text, "the origin bypassed the window"
    st.apply Command(kind: ckHandPick, pickPanel: MainPanel)
    doAssert "No project" in st.log[st.log.len - 1].text, "an absent project allowed a pick"
    st.project.job = JobId(9)
    st.apply Command(kind: ckHandPick, pickPanel: MainPanel)
    st.project.job = NoJob
    doAssert "is opening" in st.log[st.log.len - 1].text,
      "a pick was kept for the project being opened"
    doAssert "read-only" in handWhy(true, StoreId(1), ssReadOnly, "", StoreThread(), nil)

  block stored:
    withFixtures fx:
      let box = initInbox()
      let th = newStoreThread(box.poster())
      defer: th.stop()
      let store = th.openStore(fx.dir / RecordsFile, skProject)
      let source = fx.dir / "source.sgy"
      writeFile(source, "first source content")
      var modified: Time
      let identity = quickIdentity(source, modified)
      let stamp = Stamp(size: identity.size, quick: identity.quick, modified: nsOf(modified))
      let made = th.ask(writeRequest(store, @[contentOp(stamp.size, stamp.quick, none(uint64),
        4, 10, source, "source.sgy", 10)]), WaitMs)
      doAssert made.kind == akOk and made.results[0].failed.len == 0, made.why
      let content = made.results[0].id
      let shot = Session(path: source)
      let correlated = Session(path: source, origin: source)
      doAssert "correlated record" in handWhy(true, store, ssReady, "", th, correlated)
      doAssert "Show a seismic record" in handWhy(true, store, ssReady, "", th, nil)
      doAssert "thread has stopped" in handWhy(true, store, ssReady, "", StoreThread(), shot)
      doAssert handWhy(true, store, ssReady, "", th, shot) == ""
      let valid = gatherSession([0, 1])
      doAssert handTraceWhy(valid, 0, 0..1, some(100.0), true) == "The trace is killed."
      doAssert handTraceWhy(shot, 4, 0..3, none(float64), false) ==
        "The trace is not in the record shown."
      let unknown = gatherSession([0])
      for start in [NaN, 0.0]: # the second with no known interval
        unknown.gatherSpans = @[start .. NaN]
        doAssert "start time" in handTraceWhy(unknown, 0, 0..0, some(100.0), false),
          "a trace with no known start is said to end before the pick"
      let agent = PickMark(source: psAgent, trace: 1, verdict: pvBad, reason: "late")
      let user = PickMark(source: psUser, trace: 1, pickMs: some(124.0))
      let sent = th.ask(picksWriteRequest(store, content, @[agent, user]), WaitMs)
      doAssert sent.kind == akOk, sent.why
      let remove = th.ask(picksWriteRequest(store, content, @[], @[1'i64]), WaitMs)
      doAssert remove.kind == akOk, remove.why
      let read = th.ask(picksReadRequest(store, content), WaitMs)
      doAssert read.picks.len == 1 and read.picks[0].source == psAgent,
        "removal did not leave exactly the agent's row"
      writeFile(source, "changed source content")
      let late = th.ask(picksWriteRequest(store, content, @[user],
        sources = @[LookupItem(path: source, stamp: stamp)]), WaitMs)
      doAssert late.kind == akFailed and "has changed on disk" in late.why,
        "a changed source took a hand pick"
      doAssert th.ask(picksReadRequest(store, content), WaitMs).picks == read.picks

  block gathers:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
      doAssert st.settle(st.inProject and st.recordsState == ssReady and st.projectOpening.len == 0)
      let store = st.recordsStore
      var looks: seq[SourceLook] = @[]
      for i in 0 .. 1:
        let path = fx.customShot("source" & $i & ".sgy", Traces,
          proc (j: int; k: var TraceKeys): float64 = arrivalMs(k.offset) + float64(i))
        var modified: Time
        let id = quickIdentity(path, modified)
        let made = st.records.ask(writeRequest(store, @[contentOp(id.size, id.quick,
          none(uint64), Traces, 10, path, path.extractFilename, 10)]), WaitMs)
        doAssert made.kind == akOk and made.results[0].failed.len == 0, made.why
        looks.add SourceLook(path: path, standing: ssRemembered, identity: id,
          content: made.results[0].id, modified: modified, traces: Traces)
      for cmp in [false, true]:
        let gather = gatherSession([0, 1])
        if cmp: gather.markCmpGather()
        for i, look in looks: gather.gatherPaths[i] = look.path
        st.takeGathered(Msg(kind: mkGathered, gathered: gather, gatherLooks: looks))
        let panel = st.findPanel(MainPanel)
        doAssert st.settle(st.shownFile(panel) >= 0 and
          st.sessions[st.shownFile(panel)].id == gather.id and st.panels[panel].laidOut)
        st.apply Command(kind: ckHandPick, pickPanel: MainPanel,
          handPicks: @[HandPick(trace: gather.base, fileMs: some(220.5)),
                       HandPick(trace: gather.base + 1, fileMs: some(310.0)),
                       HandPick(trace: gather.base + 1, fileMs: some(1e9))])
        doAssert st.settle(st.pickWritesOut.len == 0)
        doAssert "outside the trace's samples" in st.log[st.log.len - 1].text
        for i, look in looks:
          let read = st.records.ask(picksReadRequest(store, look.content), WaitMs)
          let ms = if i == 0: 220.5 else: 310.0
          doAssert read.picks.len == 1 and read.picks[0].source == psUser and
            read.picks[0].trace == shotTrace(i) and read.picks[0].pickMs == some(ms),
            "receiver or CMP gather did not keep each source trace"
        st.apply Command(kind: ckHandPick, pickPanel: MainPanel,
          handPicks: @[HandPick(trace: gather.base), HandPick(trace: gather.base + 1)])
        doAssert st.settle(st.pickWritesOut.len == 0)
        for look in looks:
          doAssert st.records.ask(picksReadRequest(store, look.content), WaitMs).picks.len == 0

        var unknown = looks
        for standing in [ssUnconfirmed, ssNothing, ssChanged]:
          unknown[0].standing = standing
          st.gatherSources.bindGather(gather.path, unknown)
          st.apply Command(kind: ckHandPick, pickPanel: MainPanel,
            handPicks: @[HandPick(trace: gather.base, fileMs: some(220.5))])
          let message = st.log[st.log.len - 1].text
          doAssert "Open source0.sgy and try again." in message, message

  block words:
    for (count, want) in [(1, "1 hand-pick change on a.sgy was not kept: gone."),
        (2, "2 hand-pick changes on a.sgy were not kept: gone.")]:
      var picks = PickState()
      var log = initMessageLog()
      var batch = HandBatch()
      for trace in 0 ..< count: batch.add(trace, some(100.0), 0, LookupItem())
      picks.queueHand("a.sgy", "a.sgy", batch)
      picks.dropPending("a.sgy", "gone", log)
      doAssert log[log.len - 1].text == want, log[log.len - 1].text

  block removals:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
      doAssert st.settle(st.inProject and st.recordsState == ssReady and st.projectOpening.len == 0)
      let path = fx.customShot("two.sgy", Traces, proc (i: int; k: var TraceKeys): float64 =
        k.record = if i < Traces div 2: 1 else: 2
        arrivalMs(k.offset))
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.rememberedAt(path) >= 0 and
        st.remembered[st.rememberedAt(path)].state == rsNew and st.sessions.len == 1 and
        st.panels[st.findPanel(MainPanel)].laidOut)
      let base = st.sessions[0].base
      template held: untyped = st.remembered[st.rememberedAt(path)]
      proc change(st: var AppState; time: Option[float64]; traces: varargs[int]) =
        var cmd = Command(kind: ckHandPick, pickPanel: MainPanel)
        for trace in traces: cmd.handPicks.add HandPick(trace: base + trace, fileMs: time)
        st.apply cmd
      let said = st.log.len
      st.change(none(float64), 1)
      doAssert held.making == NoRequest and held.content == NoContent and
        st.pickWritesOut.len == 0, "a removal made a content for a file with none"
      doAssert st.log.len == said, "a removal with nothing to remove was said"
      st.change(none(float64), 1, Traces - 1)
      doAssert "1 of 2 not removed." in st.log[st.log.len - 1].text, st.log[st.log.len - 1].text
      # The pick waits for the file's content; the removal after it waits behind it.
      st.change(some(100.0), 1, 2)
      doAssert held.making != NoRequest and st.pickWritesOut.len > 0
      st.change(none(float64), 1)
      doAssert st.settle(st.pickWritesOut.len == 0) and held.content != NoContent
      let read = st.records.ask(picksReadRequest(st.recordsStore, held.content), WaitMs)
      doAssert read.picks.len == 1 and read.picks[0].trace == 2,
        "a removal after a waiting pick was lost"

when isMainModule:
  main()
