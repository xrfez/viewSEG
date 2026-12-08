## Turns a stored-fold copy (`app/mapfold`) into the `FoldResult` the map already
## draws. Not imported by `state`: that would cycle through the fold job.

import ../foldjobs
import ./mapfold

proc storedResult*(c: MapFold; kind: FoldKind): ref FoldResult =
  ## The stored grid as layer `kind`. Nil until the copy is ready. Difference is
  ## planned less recorded. The levels are made here, once a kind, and only for a
  ## grid the read already bounded.
  if not c.hasGrid: return nil
  let (fold, planned, g) = (c.recorded, c.planned, c.gridOf)
  var r = FoldResult(ok: true, kind: kind, x0: g.x0, y0: g.y0, azimuthDeg: g.azimuthDeg,
    binAlong: g.binAlong, binAcross: g.binAcross, firstInline: g.firstInline,
    firstCrossline: g.firstCrossline, inlines: g.inlines, crosslines: g.crosslines,
    maxCells: CellsCap, planned: planned)
  case kind
  of fkPreplot:
    r.counts = planned
    for v in r.counts: r.maxFold = max(r.maxFold, v)
  of fkActual:
    r.counts = fold
    for v in r.counts: r.maxFold = max(r.maxFold, v)
  of fkDifference:
    r.counts = newSeq[int32](fold.len)
    for i in 0 ..< fold.len:
      r.counts[i] = planned[i] - fold[i]
      r.maxFold = max(r.maxFold, int32(abs(int64(r.counts[i]))))
  r.levels = levelsOf(r, CellsCap)
  result = new FoldResult
  result[] = move r
