## Places completed record findings in display order and combines traces that share a pixel.

import std/[algorithm, math]
import ../core/[mapkinds, optiondocs, viewport]

type
  FlagMark* = object         ## The representative trace and colour of a marked column.
    centre*: float32         ## Pixels from the low end of the trace span.
    trace*: int              ## Survey-wide trace ID.
    flag*: MapFilter         ## The first enabled finding in the map's order.
    reasons*: set[MapFilter] ## All enabled findings on that trace.

  FlagRow* = object
    ## Indexes the findings in display order and caches their projection onto the trace axis.
    first: int
    reasons: seq[set[MapFilter]]
    present, remaining: set[MapFilter]
    nextHit, nextPosition: int
    positions: array[MapFilter, seq[int]]
    traces: seq[int]
    ready: bool
    span: Span
    pixels: int
    marks: seq[FlagMark]

func initFlagRow*(first, count: int; enabled: set[MapFilter];
    hits: array[MapFilter, FilterHits]): FlagRow =
  ## Starts an index for `count` traces beginning at survey-wide ID `first`.
  result = FlagRow(first: first)
  for f in enabled:
    if hits[f].state == fsDone and hits[f].traces.len > 0:
      result.remaining.incl f
  result.ready = result.remaining == {}
  if not result.ready:
    result.reasons = newSeq[set[MapFilter]](count)

proc advance*(row: var FlagRow; hits: array[MapFilter, FilterHits]; shown: openArray[int];
    base: int): bool =
  ## Indexes a bounded batch of findings or displayed positions. Returns true when complete.
  ## Keep `hits`, `shown` and `base` fixed until then. Each shown index is relative to `base`.
  if not row.ready:
    const Batch = 2048
    var room = Batch
    for f in row.remaining:
      let last = min(hits[f].traces.len, row.nextHit + room)
      for i in row.nextHit ..< last:
        let i = hits[f].traces[i] - row.first
        if i in 0 ..< row.reasons.len:
          row.reasons[i].incl f
      room -= last - row.nextHit
      row.nextHit = last
      if last == hits[f].traces.len:
        row.remaining.excl f
        row.nextHit = 0
      if room == 0: break
    if row.remaining == {}:
      let last = min(shown.len, row.nextPosition + room)
      for p in row.nextPosition ..< last:
        let id = base + shown[p]
        let i = id - row.first
        if i in 0 ..< row.reasons.len:
          let reasons = row.reasons[i]
          if reasons != {}:
            for f in FilterOrder:
              if f in reasons:
                row.positions[f].add p
                row.present.incl f
                break
        row.traces.add id
      row.nextPosition = last
      row.ready = last == shown.len
  result = row.ready

proc project*(row: var FlagRow; span: Span; pixels: int): lent seq[FlagMark] =
  ## Gives the marks for trace centres in `span` (upper end excluded), one per pixel.
  ## An unfinished index has no marks. Ties take the first shown position.
  if row.ready and row.present != {} and pixels > 0 and span.width > 0:
    if span != row.span or pixels != row.pixels:
      row.span = span
      row.pixels = pixels
      row.marks.setLen 0
      let perPixel = span.width / float64(pixels)
      let endPos = clamp(int(ceil(span.hi)), 0, row.traces.len)
      for x in 0 ..< pixels:
        let first = clamp(int(ceil(span.lo + float64(x) * perPixel)), 0, endPos)
        let last = clamp(int(ceil(span.lo + float64(x + 1) * perPixel)), first, endPos)
        if first < last:
          for f in FilterOrder:
            if f in row.present:
              let i = row.positions[f].lowerBound(first)
              if i < row.positions[f].len:
                let p = row.positions[f][i]
                if p < last:
                  let trace = row.traces[p]
                  let centre =
                    if perPixel > 1: float64(x) + 0.5
                    else: (float64(p) - span.lo) / perPixel
                  row.marks.add FlagMark(centre: float32(centre), trace: trace, flag: f,
                    reasons: row.reasons[trace - row.first])
                  break
  else:
    row.marks.setLen 0
    row.pixels = 0
  result = row.marks
