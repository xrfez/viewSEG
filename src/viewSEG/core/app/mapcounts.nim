## The map's copy of stored station figures (`readStationAttrs`), filled by asks to the
## store thread. Colour by faults, mean RMS or mean SNR draws
## from here. A change of metric, side, component or store drops the copy and asks again. A commit
## to the job tables (`noteChanged`), another connection's or one of this program's own
## job-table writes (a shot-log merge, a clear, a survey fill), reads it again; the
## colours drawn stay until the new read is complete.

import std/[math, options, strutils, tables]
import ../[geometry, mapkinds]
import ../records/[jobcountread, storeprotocol, storethread]

export ColourBy

type
  StationLook* = object
    ## What Colour by says of one station.
    found*: bool
    measured*: bool
    value*: float64
    samples*: int64 ## Number of RMS samples or SNR measured units.
    shots*: int
    tip*: string

  SnrRange* = object
    ## The lowest and highest measured station means in dB.
    low: float64 = Inf
    high: float64 = -Inf

  MapCounts* = ref object
    by: ColourBy
    side: int
    component: int
    store: StoreId
    revision: CountRevision
    rows: Table[(int64, int64), StationAttr]     ## the copy drawn, of the last complete read
    published: bool                              ## `rows` is a complete read of this question
    incoming: Table[(int64, int64), StationAttr] ## the pages of the read in hand
    incomingMax: float64
    incomingSnr: SnrRange
    publishedSnr: SnrRange
    gen: int
    complete: bool                               ## no read is in hand
    pending: RequestId
    cursor: AttrCursor
    dirty, again: bool
    failed: string
    maxValue: float64

const
  ColourLow* = Rgba(r: 37, g: 99, b: 235, a: 255)
    ## Zero for faults and RMS, the minimum for SNR.
  ColourHigh* = Rgba(r: 250, g: 204, b: 21, a: 255)  ## the highest value drawn
  ColourNone* = Rgba(r: 148, g: 130, b: 168, a: 255) ## unmeasured, or not in the copy

func finished*(c: MapCounts): bool =
  ## The copy is of a Colour by that is on, and the last page has been read.
  not c.isNil and c.by != cbOff and c.complete and c.failed.len == 0 and c.pending == NoRequest

func generation*(c: MapCounts): int =
  ## Bumped whenever the copy the map draws from changes. 0 before the first.
  if c.isNil: 0 else: c.gen

func failed*(c: MapCounts): string =
  ## Why the last read failed; "" when it did not.
  if c.isNil: "" else: c.failed

func status*(c: MapCounts): string =
  ## What the Layers list says under Colour by; "" when there is nothing to say.
  if c.isNil or c.by == cbOff: return ""
  if c.failed.len > 0: return c.failed
  if not c.complete: return (if c.published: "reading again..." else: "reading...")
  ""

func maxValue*(c: MapCounts): float64 =
  ## The highest faults or RMS value in the copy, starting at zero.
  if c.isNil: 0 else: c.maxValue

func low*(limits: SnrRange): float64 {.inline.} =
  ## Lowest measured mean in dB.
  limits.low

func high*(limits: SnrRange): float64 {.inline.} =
  ## Highest measured mean in dB.
  limits.high

func snrRange*(c: MapCounts): Option[SnrRange] =
  ## The last complete Mean SNR copy's measured endpoints. None when it has no measured station.
  let limits = c.publishedSnr
  result = if limits.low <= limits.high: some(limits) else: none(SnrRange)

func readyFor*(c: MapCounts; by: ColourBy; side, component: int): bool =
  ## Whether the copy is of this Colour by question and a read of it is complete (it
  ## stays while it is read again).
  not c.isNil and c.by == by and c.side == side and c.component == component and c.published

func stationAttrKey(line, point: float64): (int64, int64) =
  (int64(round(line * 1e6)), int64(round(point * 1e6)))

func countSide(n: int): CountSide =
  if n == 1: cnSources else: cnReceivers

func trimFloat*(value: float64; precision: range[0..32] = 4): string =
  ## Rounds to `precision` decimal places and trims trailing fractional zeros.
  result = formatFloat(value, ffDecimal, precision)
  result.trimZeros()

func faultOf(a: StationAttr): tuple[known: bool; value: int64; error: float64; err: bool] =
  for f in CountFault:
    if a.faults[f].isSome:
      result.known = true
      result.value += a.faults[f].get
    if a.errorFaults[f].isSome:
      result.err = true
      result.error += a.errorFaults[f].get

func snrOf(a: StationAttr): Option[float64] =
  let mean = snrMean(a.snrSum.get(NaN), a.snrCount.get(0))
  result = if abs(mean) < Inf: some(mean) else: none(float64)

func lookOf(by: ColourBy; a: StationAttr): StationLook =
  result = StationLook(found: true, shots: a.shots)
  case by
  of cbSnr:
    let mean = snrOf(a)
    if mean.isSome:
      result.measured = true
      result.value = mean.get
      result.samples = a.snrCount.get
      let units = if result.samples == 1: " measured unit)" else: " measured units)"
      result.tip = "Mean SNR " & trimFloat(result.value) & " dB (" & $result.samples &
        units
    else:
      result.tip = "Mean SNR not measured"
  of cbFaults:
    let t = faultOf(a)
    if not t.known:
      result.tip = "no stored count"
      return
    result.measured = true
    result.value = float64(t.value)
    result.tip = "faults " & $t.value
    if t.err: result.tip.add " (error " & trimFloat(t.error) & ")"
    if a.shots > 1: result.tip.add ", " & $a.shots & " shots"
  of cbRms, cbOff:
    if a.rmsCount.isNone or a.rmsCount.get <= 0 or a.rmsSum.isNone:
      result.tip = "no stored count"
      return
    result.measured = true
    result.samples = a.rmsCount.get
    result.value = a.rmsSum.get / float64(result.samples)
    let units = if result.samples == 1: " sample)" else: " samples)"
    result.tip = "mean RMS " & trimFloat(result.value) & " (" & $result.samples & units

func mix(a, b: Rgba; t: float64): Rgba =
  func ch(x, y: uint8): uint8 =
    uint8(round(float64(x) + (float64(y) - float64(x)) * t))
  Rgba(r: ch(a.r, b.r), g: ch(a.g, b.g), b: ch(a.b, b.b), a: 255)

func attrColour*(value, peak: float64; measured: bool): Rgba =
  ## Blue at 0, yellow at `peak`. Unmeasured is the no-data colour, not either.
  if not measured: return ColourNone
  let t = if peak <= 0: 0.0 else: clamp(value / peak, 0.0, 1.0)
  mix(ColourLow, ColourHigh, t)

proc restart(c: MapCounts) =
  ## Reads again from the first page. The copy drawn stays until that read is complete.
  c.incoming.clear()
  c.incomingMax = 0
  c.incomingSnr = SnrRange()
  c.complete = false
  c.cursor = AttrCursor()
  c.failed = ""

proc clearRows(c: MapCounts) =
  c.restart()
  c.rows.clear()
  c.published = false
  c.maxValue = 0
  c.publishedSnr = SnrRange()
  inc c.gen

proc publish(c: MapCounts) =
  ## The read in hand is complete: it becomes the copy drawn.
  c.rows = move c.incoming
  c.incoming = initTable[(int64, int64), StationAttr]()
  c.maxValue = c.incomingMax
  c.publishedSnr = c.incomingSnr
  c.incomingMax = 0
  c.incomingSnr = SnrRange()
  c.published = true
  c.complete = true
  c.cursor = AttrCursor()
  inc c.gen

proc noteClosed*(c: MapCounts) =
  ## The project store is gone: drop the copy and ask nothing.
  if c.isNil: return
  if c.by != cbOff or c.rows.len > 0 or c.gen > 0:
    c.by = cbOff
    c.pending = NoRequest
    c.dirty = false
    c.again = false
    c.clearRows()

proc noteChanged*(c: MapCounts; store: StoreId) =
  ## The job tables of `store` changed: another connection committed, or one of this
  ## program's own job-table writes did. The next `follow` reads again when this is
  ## that store.
  if c.isNil or c.by == cbOff or store != c.store: return
  c.dirty = true
  if c.pending != NoRequest: c.again = true

proc follow*(c: MapCounts; th: StoreThread; store: StoreId; by: ColourBy; side,
    component: int) =
  ## Asks for the next page when the copy is not of `by` / `side` / `component`, or not
  ## finished, or another connection has committed. Does not wait.
  if c.isNil: return
  let changed = c.by != by or c.side != side or c.component != component or c.store != store
  if changed:
    c.by = by
    c.side = side
    c.component = component
    c.store = store
    c.pending = NoRequest
    c.dirty = false
    c.again = false
    c.clearRows()
  if by == cbOff or th.isNone or store == NoStore: return
  if c.dirty and c.pending == NoRequest:
    c.dirty = false
    c.again = false
    c.restart()
  if c.complete or c.pending != NoRequest or c.failed.len > 0: return
  c.pending = th.send(stationAttrRequest(store, AttrAsk(side: countSide(side),
    component: component, limit: MaxStationPage, after: c.cursor)))

proc take*(c: MapCounts; ans: Answer): bool =
  ## Folds a `mkRecordsPage` into the copy when it is the page asked for. False for
  ## another request.
  if c.isNil or ans.request == NoRequest or ans.request != c.pending: return false
  result = true
  c.pending = NoRequest
  if c.again or c.dirty:
    c.again = false
    c.dirty = false
    c.restart()
    return
  if ans.kind != akOk:
    if ans.kind == akFailed:
      c.clearRows()
      c.failed = ans.why
    return
  let page = ans.stationPage
  if page.state == cpStale:
    c.restart()
    return
  c.revision = page.revision
  if page.state == cpEmpty:
    c.restart()
    c.publish()
    return
  for row in page.rows:
    if not (row.line.isNaN or row.point.isNaN):
      c.incoming[stationAttrKey(row.line, row.point)] = row
      case c.by
      of cbSnr:
        let mean = snrOf(row)
        if mean.isSome:
          c.incomingSnr.low = min(c.incomingSnr.low, mean.get)
          c.incomingSnr.high = max(c.incomingSnr.high, mean.get)
      of cbOff, cbFaults, cbRms:
        let look = lookOf(c.by, row)
        if look.measured and look.value > c.incomingMax: c.incomingMax = look.value
  if page.next.isSome: c.cursor = page.next.get
  else: c.publish()

proc stationAt*(c: MapCounts; line, point: float64): StationLook =
  ## What the copy says of the station. An absent station has no stored count or measured SNR.
  if c.isNil or c.by == cbOff: return StationLook(tip: "no stored count")
  let key = stationAttrKey(line, point)
  if key in c.rows:
    result = lookOf(c.by, c.rows[key])
  else:
    result.tip = if c.by == cbSnr: "Mean SNR not measured" else: "no stored count"

proc inkAt*(c: MapCounts; line, point: float64): Rgba =
  ## The disc colour of the station: no-data when it is not measured.
  let look = c.stationAt(line, point)
  if c.by == cbSnr and look.measured:
    let limits = c.publishedSnr
    let fraction = if limits.low == limits.high: 0.5
                   else: (look.value - limits.low) / (limits.high - limits.low)
    result = attrColour(fraction, 1, true)
  else:
    result = attrColour(look.value, c.maxValue, look.measured)

proc tipAt*(c: MapCounts; line, point: float64): string =
  ## The station tooltip, including the count when RMS or SNR was measured.
  c.stationAt(line, point).tip
