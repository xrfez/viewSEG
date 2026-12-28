## The flag row follows completed findings, the shown order and the trace viewport.
## A negative shown index is a gap: it must not mark another trace.
## Seen to fail with the row empty and with completion, filter, visibility and priority
## checks removed independently.
## Remembering only enabled flags lost a completed finding, and removing the pointer's
## bounds and distance checks independently gave invalid hits.

import std/assertions
import viewSEG/core/[mapkinds, viewport]
import viewSEG/view/flagrow

proc main*() =
  var hits: array[MapFilter, FilterHits]
  hits[mfDead] = FilterHits(state: fsDone, traces: @[110, 113])
  hits[mfWeak] = FilterHits(state: fsDone, traces: @[111, 113])
  hits[mfClipped] = FilterHits(state: fsDone, traces: @[112])
  let shown = @[3, 1, 0, 2]
  let span = Span(lo: -0.5, hi: 3.5)
  let on = {mfDead, mfWeak, mfClipped}

  block fileFindings:
    var file: FlagHistory
    let other = FlagHistory()
    var findings: array[MapFilter, FilterHits]
    findings[mfDead] = FilterHits(state: fsComputing, traces: @[110])
    file.remember(0, {mfDead}, findings)
    doAssert not file.hasFindings({mfDead}), "an unfinished finding cannot reserve space"
    findings[mfDead].state = fsNotChecked
    file.remember(0, {mfDead}, findings)
    doAssert not file.hasFindings({mfDead}), "a failed check cannot reserve space"
    findings[mfDead].state = fsDone
    file.remember(0, {mfWeak}, findings)
    doAssert file.hasFindings({mfDead}), "a newly enabled filter can show an already found flag"
    file.remember(0, {mfDead}, findings)
    file.remember(1, {mfDead}, findings)
    doAssert file.hasFindings({mfDead}) and not file.hasFindings({mfWeak}),
      "only an enabled finding reserves the file's row"
    doAssert not other.hasFindings({mfDead}), "a different file starts with no findings"
    findings[mfDead].traces.setLen(0)
    file.remember(0, {mfDead}, findings)
    doAssert file.hasFindings({mfDead}), "a clean record must leave other records' findings"
    file.remember(1, {mfWeak}, findings)
    doAssert file.hasFindings({mfDead}), "a disabled filter's empty result must keep its finding"
    file.remember(1, {mfDead}, findings)
    doAssert not file.hasFindings({mfDead}), "a fresh clean finding replaces the previous one"

  block hit:
    let marks = [FlagMark(centre: 10), FlagMark(centre: 14)]
    doAssert nearestMark(marks, 6, 4) == 0, "the first mark is reachable four pixels away"
    doAssert nearestMark(marks, 18, 4) == 1, "the last mark is reachable four pixels away"
    doAssert nearestMark(marks, 5, 4) == -1, "the first mark has a bounded reach"
    doAssert nearestMark(marks, 19, 4) == -1, "the last mark has a bounded reach"
    doAssert nearestMark(marks, 12, 4) == 0, "an equal distance takes the first mark"
    doAssert nearestMark(marks, 13, 4) == 1, "the nearest overlapping mark wins"
    doAssert nearestMark([], 10, 4) == -1, "an empty row has no hit"

  block sorted:
    var row = initFlagRow(110, 4, on, hits)
    while not row.advance(hits, shown, 110): discard
    let marks = row.project(span, 40)
    doAssert marks.len == 4, "each shown flagged trace needs a mark"
    doAssert marks[0].trace == 113 and marks[1].trace == 111 and marks[2].trace == 110 and
      marks[3].trace == 112, "marks must follow the shown order"
    doAssert marks[0].flag == mfDead and marks[0].reasons == {mfDead, mfWeak},
      "the first filter supplies the colour and both reasons are retained"
    let zoomed = row.project(Span(lo: 0.5, hi: 1.5), 40)
    doAssert zoomed.len == 1 and zoomed[0].trace == 111,
      "a zoom excludes the other trace centres"

  block filterAndState:
    hits[mfDead].state = fsComputing
    hits[mfClipped].state = fsNotChecked
    var row = initFlagRow(110, 4, on, hits)
    while not row.advance(hits, shown, 110): discard
    doAssert row.project(span, 40).len == 2, "only completed findings draw"
    hits[mfDead].state = fsDone
    var weakOnly = initFlagRow(110, 4, {mfWeak}, hits)
    while not weakOnly.advance(hits, shown, 110): discard
    doAssert weakOnly.project(span, 40).len == 2, "disabled filters must stay hidden"
    var none = initFlagRow(110, 4, {}, hits)
    while not none.advance(hits, shown, 110): discard
    doAssert none.project(span, 40).len == 0
    hits[mfDead].traces.setLen 0
    var empty = initFlagRow(0, 100_000, {mfDead}, hits)
    doAssert empty.advance(hits, newSeq[int](100_000), 0),
      "empty completed findings need no index"
    hits[mfDead].traces = @[110, 113]
    hits[mfClipped].state = fsDone

  block sharedPixel:
    var row = initFlagRow(110, 4, on, hits)
    let shown = @[1, 3, 0, 2]
    while not row.advance(hits, shown, 110): discard
    let marks = row.project(span, 1)
    doAssert marks.len == 1 and marks[0].trace == 113 and marks[0].flag == mfDead,
      "a shared pixel takes the worst flag, then the first position"
    doAssert row.project(span, 4).len == 4, "a resize separates flags into their new columns"
    doAssert row.project(Span(lo: -2, hi: -1), 1).len == 0, "blank space has no marks"
    doAssert row.project(span, 0).len == 0, "no screen columns means no marks"
    doAssert row.project(Span(lo: 0, hi: 0), 1).len == 0, "an empty viewport has no marks"

  block eachFilter:
    for f in TraceFilters:
      var hits: array[MapFilter, FilterHits]
      hits[f] = FilterHits(state: fsDone, traces: @[15])
      var row = initFlagRow(15, 1, {f}, hits)
      while not row.advance(hits, @[5], 10): discard
      let marks = row.project(Span(lo: -0.5, hi: 0.5), 40)
      doAssert marks.len == 1 and marks[0].trace == 15 and marks[0].flag == f,
        "a flag must draw on its own: " & $f

  block unrelated:
    var hits: array[MapFilter, FilterHits]
    hits[mfDead] = FilterHits(state: fsDone, traces: @[8, 15, 99])
    var row = initFlagRow(15, 1, {mfDead}, hits)
    while not row.advance(hits, @[0, 5], 10): discard
    let marks = row.project(Span(lo: -0.5, hi: 1.5), 40)
    doAssert marks.len == 1 and marks[0].trace == 15, "hits outside the record must be ignored"

  block gap:
    var hits: array[MapFilter, FilterHits]
    hits[mfDead] = FilterHits(state: fsDone, traces: @[110, 113])
    var row = initFlagRow(110, 4, {mfDead}, hits)
    while not row.advance(hits, @[0, -2, 1], 112): discard
    let marks = row.project(Span(lo: -0.5, hi: 2.5), 30)
    doAssert marks.len == 1 and marks[0].trace == 113,
      "a position nothing draws must not take another trace's finding"

  block large:
    for n in [1, 40, 1000, 100_000]:
      var hits: array[MapFilter, FilterHits]
      hits[mfDead] = FilterHits(state: fsDone, traces: @[n - 1])
      var shown = newSeq[int](n)
      for i in 0..<n: shown[i] = n - 1 - i
      var row = initFlagRow(0, n, {mfDead}, hits)
      if n == 100_000:
        doAssert not row.advance(hits, shown, 0), "the index must be built in batches"
        doAssert row.project(Span(lo: -0.5, hi: float64(n) - 0.5), 1000).len == 0,
          "an incomplete index must stay hidden"
      while not row.advance(hits, shown, 0): discard
      let marks = row.project(Span(lo: -0.5, hi: float64(n) - 0.5), 1000)
      doAssert marks.len == 1 and marks[0].trace == n - 1,
        "all view sizes include the flagged trace at the first shown position"

when isMainModule: main()
