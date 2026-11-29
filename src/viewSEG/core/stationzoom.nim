## Where the map goes to show stations: `stationView` centres a view on a set of points and
## zooms to a few station spacings around them, never farther out than the view already is
## and never closer than the map allows (`keptMap`).

import std/math
import mapview, spatial, survey

const
  Around* = 4.0    ## station spacings kept round the points
  FarFactor = 50.0 ## no spacing known (one point alone): the survey's extent over this

func spacingAt(ix: SpatialIndex; i: int): float64 =
  ## The distance from point `i` to its nearest neighbour elsewhere; Inf for none.
  result = Inf
  let (x, y) = (ix.x(i), ix.y(i))
  var reach = ix.cellSize * 2
  while result == Inf and reach < ix.bounds.width + ix.bounds.height + 1:
    for j in ix.within(Bounds(minX: x - reach, minY: y - reach, maxX: x + reach,
        maxY: y + reach)):
      let d = hypot(ix.x(j) - x, ix.y(j) - y)
      if j != i and d > 0:
        result = min(result, d)
    reach *= 4

func stationView*(s: Survey; points: openArray[PointRef]; v: MapView; lim: MapLimits): MapView =
  ## `v` moved to centre on `points` and zoomed in to hold them with `Around` spacings of
  ## their layer's points on each side; `v` itself when no point is known or `v` is not set.
  result = v
  if not v.isSet: return
  var box = Bounds(minX: Inf, minY: Inf, maxX: -Inf, maxY: -Inf)
  var spacing = Inf
  for p in points:
    let li = s.find(p.layer)
    if li >= 0 and p.point in 0 ..< s.layers[li].points[p.role].index.len:
      let ix = s.layers[li].points[p.role].index
      box.incl(ix.x(p.point), ix.y(p.point))
      if spacing == Inf: spacing = ix.spacingAt(p.point)
  if box.isEmpty: return
  if spacing == Inf: spacing = max(lim.bounds.width, lim.bounds.height) / FarFactor
  if spacing == Inf or spacing <= 0: return
  let extent = max(box.width, box.height) + 2 * Around * spacing
  let wanted = extent / float64(min(v.columns, v.rows))
  result = keptMap(MapView(centre: mapPoint((box.minX + box.maxX) / 2,
    (box.minY + box.maxY) / 2), perPixel: min(wanted, v.perPixel), columns: v.columns,
    rows: v.rows), lim)
