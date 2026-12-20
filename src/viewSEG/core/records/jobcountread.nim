## The project's stored job counts read back as pages (`schema.nim` step 4): the
## receiver rows (`job_receiver`) or the shot rows (`job_source`), filtered, sorted
## and cut into bounded pages, each bound to the revision of the tables it was read
## at. The Missing traces and Trace quality reports, their CSV and the agent read
## through here, on the store thread (`rqJobCountRead`), never on the UI thread.
##
## - One page is one read snapshot: its revision, its rows and its summary agree.
## - A page goes on from a cursor (`CountCursor`): the sort value, station and row id
##   of the last row given. Rows with the same sort value come in row-id order, so a
##   page never repeats or skips a row while the revision stands. A cursor of another
##   revision is not followed: the page says `cpStale`, with the revision now, and the
##   reader starts again from the first page.
## - Before the first add, and after Clear job counts, there are no counts: the page
##   says `cpEmpty` and holds no rows.
## - A NULL count is unmeasured and stays `none`; a measured 0 is `some(0)`.
## - Missing is the counted expectation less the loaded count, for a valid shot or a
##   receiver with both measured; an invalid shot has none. It is not clamped.
## - The summary (first page only, and a summary-only read) adds the whole filtered
##   table. For shots every figure counts valid shots only: an invalid shot is left
##   out. Counts are checked 64-bit sums (an overflow fails the read). The missing
##   percentage is from the summed valid
##   opportunities (NaN when there are none), and the RMS mean is the summed RMS over
##   the summed count (NaN at a zero count), never a mean of means. The mean SNR is
##   the summed dB over the summed measured units, using only rows with a positive
##   SNR count. With no such rows, the mean is NaN. Individual rows keep their stored balances.
## - A component group (0 hydrophone, 1 vertical, 2 inline, 3 crossline) reads the
##   quality figures of that group (`job_*_part`); the missing figures are the row's.
##
## The map's Colour by reads stations, not rows (`readStationAttrs`): one figure per
## receiver station, and per source station the valid shots there added. Source SNR sums,
## counts and errors pool only shots with a positive SNR count. A page is at most
## `MaxStationPage` stations, continued from an `AttrCursor`.

import std/[math, options, strutils]
import ../store/db

type
  CountSide* = enum
    cnReceivers = "receivers" ## `job_receiver`: one row per receiver station
    cnSources = "sources"     ## `job_source`: one row per shot time

  CountRows* = enum
    ## Which rows a page keeps.
    crMissing = "missing" ## a positive missing count only
    crAll = "all"         ## every row

  CountSort* = enum
    ## The order of the rows. Ties go by row id.
    byStation = "station"   ## receivers by line and point, shots by time
    byMissing = "missing"   ## the most missing first
    byFaults = "faults"     ## the most faults (the seven categories added) first
    byUnusable = "unusable" ## the most unusable traces first

  CountFault* = enum
    ## The seven fault categories, in the order of the stored columns.
    cfHeaderDead = "headerDead", cfAllZero = "allZero", cfConstant = "constant",
    cfClipped = "clipped", cfSpiky = "spiky", cfDcOffset = "dcOffset",
    cfNonFinite = "nonFinite"

  CountState* = enum
    cpEmpty = "empty" ## no counts yet: nothing was added, or the counts were cleared
    cpPage = "page"   ## the rows asked for
    cpStale = "stale" ## the cursor's revision is gone: read again from the first page

  CountRevision* = object
    ## The revision of the job tables a page was read at.
    counts*: int64 ## `job_meta.count_revision`
    shots*: int64  ## `job_meta.shot_revision`

  CountCursor* = object
    ## Where the next page starts: after the row given last. The default is the first page.
    started*: bool         ## false: the first page
    revision*: CountRevision
    value*: int64          ## the last row's sort value (`byMissing`, `byFaults`, `byUnusable`)
    line*, point*: float64 ## the last receiver's station (`byStation`)
    time*: int64           ## the last shot's time (`byStation`)
    id*: int64             ## the last row's id

  CountAsk* = object
    ## A page to read.
    side*: CountSide
    rows*: CountRows
    sort*: CountSort
    component*: int = -1 ## -1: all traces; 0..3: one component group
    limit*: int = 200    ## rows at most; clamped to 1..`MaxCountPage`
    after*: CountCursor
    summaryOnly*: bool   ## the summary only, no rows (the all-parts overview)
    metaOnly*: bool      ## the state, revision and gather kind only: no row is read

  CountRow* = object
    ## One receiver station or one shot, as stored.
    id*: int64
    line*, point*: float64   ## NaN for a shot whose station is not known
    time*: int64             ## a shot's time, UTC microseconds (0 for a receiver)
    valid*: bool             ## a shot's validity (true for a receiver)
    status*: string          ## a shot's status text
    planned*, expected*, loaded*, missing*: Option[int64]
    errorPlanned*, errorExpected*, errorLoaded*: Option[float64]
    traces*, unusable*: Option[int64]
    errorTraces*, errorUnusable*: Option[float64]
    faults*: array[CountFault, Option[int64]]
    errorFaults*: array[CountFault, Option[float64]]
    rmsSum*: Option[float64]
    rmsCount*: Option[int64]
    errorRmsSum*, errorRmsCount*: Option[float64]
    snrSum*: Option[float64] ## Stored signed sum in dB, including any balance at zero count.
    snrCount*: Option[int64] ## Stored measured-unit count, including any debits.
    errorSnrSum*: Option[float64]
      ## Stored sum error in dB, or none if absent.
    errorSnrCount*: Option[float64]
      ## Stored count error in measured units, or none if absent.

  CountSummary* = object
    ## The whole filtered table, added up. For shots, every figure counts valid
    ## shots only (an invalid shot is left out of the summary; the page still lists it).
    rows*: int64 ## rows that pass the filter; valid shots only, when the side is shots
    expected*, loaded*, missing*: int64
      ## over the valid rows with both counts measured
    traces*, unusable*: int64 ## valid shots only, when the side is shots
    faults*: array[CountFault, int64]
    rmsSum*: float64
    rmsCount*: int64
    snrSum*: float64 ## Signed dB of the measured units; 0 when none were measured.
    snrCount*: int64 ## Measured units in `snrSum`.

  CountPage* = object
    ## One page, bound to `revision`.
    state*: CountState
    revision*: CountRevision
    kind*: string                  ## the gathers counted, "shot" or "receiver"; "" when none is set
    rows*: seq[CountRow]
    summary*: Option[CountSummary] ## the first page only
    next*: Option[CountCursor]     ## none: the last page

const
  MaxCountPage* = 2000 ## the most rows one page holds
  FaultColumns: array[CountFault, string] = ["fault_header_dead", "fault_all_zero",
    "fault_constant", "fault_clipped", "fault_spiky", "fault_dc_offset", "fault_non_finite"]
  MetaSql = "SELECT counts_started, count_revision, shot_revision, gather_kind " &
    "FROM job_meta WHERE id = 1"

func `==`*(a, b: CountRevision): bool =
  a.counts == b.counts and a.shots == b.shots

func missingPercent*(s: CountSummary): float64 =
  ## The missing share of the summed valid opportunities, in percent; NaN for none.
  if s.expected == 0: NaN else: 100.0 * float64(s.missing) / float64(s.expected)

func rmsMean*(sum: float64; count: int64): float64 =
  ## The mean RMS of a summed RMS and its count; NaN at a zero count.
  if count == 0: NaN else: sum / float64(count)

func rmsMean*(r: CountRow): float64 =
  ## The row's mean RMS; NaN when unmeasured or counted zero times.
  if r.rmsSum.isNone or r.rmsCount.isNone: NaN else: rmsMean(r.rmsSum.get, r.rmsCount.get)

func snrMean*(sum: float64; count: int64): float64 =
  ## The mean SNR (dB) of a summed dB and its measured-unit count; NaN at a
  ## nonpositive count.
  if count <= 0: NaN else: sum / float64(count)

func snrMean*(r: CountRow): float64 =
  ## The row's mean SNR; NaN when unmeasured or counted zero times.
  if r.snrSum.isNone or r.snrCount.isNone: NaN else: snrMean(r.snrSum.get, r.snrCount.get)

# --------------------------------------------------------------- the SQL ---

func rowSql(side: CountSide; component: int): string =
  ## Every figure of a row with its missing count and sort values, as one sub-select.
  let (table, alias, part, fk, noun) =
    if side == cnReceivers: ("job_receiver", "r", "job_receiver_part", "receiver_id", "sources")
    else: ("job_source", "r", "job_source_part", "source_id", "receivers")
  let q = if component < 0: alias else: "p"
  var faults, errors, faultSum: seq[string]
  for c in FaultColumns:
    faults.add q & "." & c
    errors.add q & ".error_" & c.substr(6)
    faultSum.add "COALESCE(" & q & "." & c & ", 0)"
  let valid = if side == cnReceivers: "1" else: "r.valid"
  let missing = "CASE WHEN " & valid & " = 1 AND r.expected_" & noun &
    " IS NOT NULL AND r.loaded_" & noun & " IS NOT NULL THEN r.expected_" & noun &
    " - r.loaded_" & noun & " END"
  let station =
    if side == cnReceivers: "r.line, r.point, 0, 1, ''"
    else: "r.source_line, r.shot_point, r.time_utc_us, r.valid AS valid, r.status_text"
  result = "SELECT r.id AS id, " & station & ", r.template_" & noun & ", r.expected_" & noun &
    ", r.loaded_" & noun & ", r.error_template, r.error_expected, r.error_loaded, " &
    q & ".traces, " & q & ".unusable, " & faults.join(", ") & ", " & q & ".rms_sum, " & q &
    ".rms_count, " & q & ".error_traces, " & q & ".error_unusable, " & errors.join(", ") &
    ", " & q & ".error_rms_sum, " & q & ".error_rms_count, " & missing & " AS missing, " &
    "COALESCE(" & missing & ", -9223372036854775808) AS by_missing, " &
    "CASE WHEN " & q & ".fault_header_dead IS NULL THEN -9223372036854775808 ELSE " &
    faultSum.join(" + ") & " END AS by_faults, " &
    "COALESCE(" & q & ".unusable, -9223372036854775808) AS by_unusable, " &
    (if side == cnReceivers: "r.line AS k_line, r.point AS k_point, 0 AS k_time"
      else: "0 AS k_line, 0 AS k_point, r.time_utc_us AS k_time") &
    ", " & q & ".snr_sum, " & q & ".snr_count, " & q & ".error_snr_sum, " &
    q & ".error_snr_count FROM " & table & " r"
  if component >= 0:
    result.add " LEFT JOIN " & part & " p ON p." & fk & " = r.id AND p.component = " &
      $component

func filterSql(rows: CountRows): string =
  case rows
  of crMissing: " WHERE missing > 0"
  of crAll: " WHERE 1"

func orderSql(ask: CountAsk): tuple[after, order: string] =
  ## The cursor's condition and the order, for the sort asked and the side.
  case ask.sort
  of byStation:
    if ask.side == cnReceivers:
      (" AND (k_line, k_point, id) > (?1, ?2, ?4)", " ORDER BY k_line, k_point, id")
    else:
      (" AND (k_time, id) > (?3, ?4)", " ORDER BY k_time, id")
  of byMissing, byFaults, byUnusable:
    let v = "by_" & $ask.sort
    (" AND (" & v & " < ?5 OR (" & v & " = ?5 AND id > ?4))",
      " ORDER BY " & v & " DESC, id")

func sortValueAt(sort: CountSort): int =
  ## The column of the sub-select that holds the sort value.
  case sort
  of byMissing: 35
  of byFaults: 36
  of byUnusable: 37
  of byStation: 40

func pageSql(ask: CountAsk): string =
  let (after, order) = orderSql(ask)
  "SELECT * FROM (" & rowSql(ask.side, ask.component) & ")" & filterSql(ask.rows) &
    (if ask.after.started: after else: "") & order & " LIMIT ?6"

func snrPoolSql(aggregate, prefix: string; columns: varargs[string]): string =
  ## Aggregate SNR only where a row has measured units.
  let measured = " FILTER (WHERE " & prefix & "snr_count > 0)"
  var sums: seq[string]
  for column in columns:
    sums.add aggregate & "(" & prefix & column & ")" & measured
  result = sums.join(", ")

func summarySql(ask: CountAsk): string =
  ## The filtered table added up. For shots, only valid rows: an invalid shot is
  ## left out of every figure.
  var faults: seq[string]
  for c in FaultColumns: faults.add "SUM(" & c & ")"
  result = "SELECT COUNT(*), SUM(CASE WHEN missing IS NOT NULL THEN expected_n END), " &
    "SUM(CASE WHEN missing IS NOT NULL THEN loaded_n END), SUM(missing), SUM(traces), " &
    "SUM(unusable), " & faults.join(", ") & ", TOTAL(rms_sum), SUM(rms_count), " &
    snrPoolSql("TOTAL", "", "snr_sum") & ", " & snrPoolSql("SUM", "", "snr_count") & " FROM (" &
    rowSql(ask.side, ask.component) & ")" & filterSql(ask.rows)
  if ask.side == cnSources: result.add " AND valid = 1"

# --------------------------------------------------------------- reading ---

proc optInt(st: Statement; i: int): Option[int64] =
  if st.columnIsNull(i): none(int64) else: some(st.columnInt(i))

proc optReal(st: Statement; i: int): Option[float64] =
  if st.columnIsNull(i): none(float64) else: some(st.columnFloat(i))

proc realOrNaN(st: Statement; i: int): float64 =
  if st.columnIsNull(i): NaN else: st.columnFloat(i)

proc rowOf(st: Statement): CountRow =
  result = CountRow(id: st.columnInt(0), line: st.realOrNaN(1), point: st.realOrNaN(2),
    time: st.columnInt(3), valid: st.columnInt(4) == 1, status: st.columnText(5),
    planned: st.optInt(6), expected: st.optInt(7), loaded: st.optInt(8),
    errorPlanned: st.optReal(9), errorExpected: st.optReal(10), errorLoaded: st.optReal(11),
    traces: st.optInt(12), unusable: st.optInt(13), rmsSum: st.optReal(21),
    rmsCount: st.optInt(22), errorTraces: st.optReal(23), errorUnusable: st.optReal(24),
    errorRmsSum: st.optReal(32), errorRmsCount: st.optReal(33), missing: st.optInt(34),
    snrSum: st.optReal(41), snrCount: st.optInt(42), errorSnrSum: st.optReal(43),
    errorSnrCount: st.optReal(44))
  for f in CountFault:
    result.faults[f] = st.optInt(14 + ord(f))
    result.errorFaults[f] = st.optReal(25 + ord(f))

proc cursorOf(st: Statement; ask: CountAsk; revision: CountRevision): CountCursor =
  result = CountCursor(started: true, revision: revision, id: st.columnInt(0))
  if ask.sort == byStation:
    result.line = st.columnFloat(38)
    result.point = st.columnFloat(39)
    result.time = st.columnInt(40)
  else:
    result.value = st.columnInt(sortValueAt(ask.sort))

proc summaryOf(db: Database; ask: CountAsk): CountSummary =
  let noun = if ask.side == cnReceivers: "sources" else: "receivers"
  let st = db.prepare(summarySql(ask).replace("expected_n", "expected_" & noun).replace(
    "loaded_n", "loaded_" & noun))
  doAssert st.step(), "an aggregate gives one row"
  template sum(i: int): int64 = (if st.columnIsNull(i): 0'i64 else: st.columnInt(i))
  result = CountSummary(rows: sum(0), expected: sum(1), loaded: sum(2), missing: sum(3),
    traces: sum(4), unusable: sum(5), rmsSum: st.columnFloat(13), rmsCount: sum(14),
    snrSum: st.columnFloat(15), snrCount: sum(16))
  for f in CountFault: result.faults[f] = sum(6 + ord(f))

proc readJobCounts*(db: Database; ask: CountAsk): CountPage =
  ## One page of the stored counts, in one read snapshot. Not called inside a
  ## transaction. A component outside -1..3 is a `ValueError`; a sum past 64 bits or a
  ## failed read is a `StoreError`.
  ## The summary pools SNR only from rows with a positive SNR count.
  if ask.component notin -1..3:
    raise newException(ValueError, "a component group is -1 (all) or 0..3, not " &
      $ask.component)
  doAssert not db.inTransaction, "readJobCounts: already in a transaction"
  db.exec "BEGIN"
  try:
    let meta = db.prepare(MetaSql)
    doAssert meta.step(), "job_meta has no row"
    result.revision = CountRevision(counts: meta.columnInt(1), shots: meta.columnInt(2))
    if not meta.columnIsNull(3): result.kind = meta.columnText(3)
    if meta.columnInt(0) == 0:
      result.state = cpEmpty
    elif ask.metaOnly:
      result.state = cpPage
    elif ask.after.started and ask.after.revision != result.revision:
      result.state = cpStale
    elif ask.summaryOnly:
      result.state = cpPage
      result.summary = some(summaryOf(db, ask))
    else:
      result.state = cpPage
      let limit = clamp(ask.limit, 1, MaxCountPage)
      let st = db.prepare(pageSql(ask))
      st.bindFloat(1, ask.after.line)
      st.bindFloat(2, ask.after.point)
      st.bindInt(3, ask.after.time)
      st.bindInt(4, ask.after.id)
      st.bindInt(5, ask.after.value)
      st.bindInt(6, limit + 1)
      var last = CountCursor()
      while result.rows.len < limit and st.step():
        result.rows.add rowOf(st)
        last = cursorOf(st, ask, result.revision)
      if result.rows.len == limit and st.step():
        result.next = some(last)
      if not ask.after.started:
        result.summary = some(summaryOf(db, ask))
  finally:
    db.rollbackQuietly()

# ------------------------------------------------------------------- CSV ---

func cell(x: Option[int64]): string =
  if x.isSome: $x.get else: ""

func cell(x: Option[float64]): string =
  if x.isSome: $x.get else: ""

func cell(x: float64): string =
  if x.classify in {fcNan, fcInf, fcNegInf}: "" else: $x

func quoted(text: string): string =
  ## A CSV field: quoted when it holds a comma, a quote or a line break.
  if text.contains({',', '"', '\n', '\r'}): "\"" & text.replace("\"", "\"\"") & "\""
  else: text

func csvHeader*(side: CountSide): string =
  ## The CSV column names of a page's rows (`csvLine`), without a line break.
  var names = if side == cnSources: @["timeUtcUs", "valid", "status"] else: @[]
  names.add ["line", "point", "planned", "expected", "loaded", "missing", "errorPlanned",
    "errorExpected", "errorLoaded", "traces", "unusable"]
  for f in CountFault: names.add $f
  names.add ["rmsSum", "rmsCount", "rmsMean", "errorTraces", "errorUnusable"]
  for f in CountFault: names.add "error" & capitalizeAscii($f)
  names.add ["errorRmsSum", "errorRmsCount", "snrSum", "snrCount", "snrMean",
    "errorSnrSum", "errorSnrCount"]
  names.join(",")

func csvLine*(side: CountSide; r: CountRow): string =
  ## One row as CSV, the columns of `csvHeader`, without a line break: an unmeasured
  ## value is an empty field, a number is written as stored, to full precision.
  var cells = if side == cnSources: @[$r.time, (if r.valid: "1" else: "0"), quoted(r.status)]
    else: @[]
  cells.add [cell(r.line), cell(r.point), cell(r.planned), cell(r.expected), cell(r.loaded),
    cell(r.missing), cell(r.errorPlanned), cell(r.errorExpected), cell(r.errorLoaded),
    cell(r.traces), cell(r.unusable)]
  for f in CountFault: cells.add cell(r.faults[f])
  cells.add [cell(r.rmsSum), cell(r.rmsCount), cell(rmsMean(r)), cell(r.errorTraces),
    cell(r.errorUnusable)]
  for f in CountFault: cells.add cell(r.errorFaults[f])
  cells.add [cell(r.errorRmsSum), cell(r.errorRmsCount), cell(r.snrSum), cell(r.snrCount),
    cell(snrMean(r)), cell(r.errorSnrSum), cell(r.errorSnrCount)]
  cells.join(",")

# ------------------------------------------------------- stations for the map ---

type
  AttrCursor* = object
    ## Where the next station page starts: after the station given last.
    started*: bool
    revision*: CountRevision
    line*, point*: float64

  StationAttr* = object
    ## One receiver station, or the valid shots at one source station, added up.
    line*, point*: float64
    shots*: int
    faults*: array[CountFault, Option[int64]]
    errorFaults*: array[CountFault, Option[float64]]
    rmsSum*: Option[float64]
    rmsCount*: Option[int64]
    errorRmsSum*, errorRmsCount*: Option[float64]
    snrSum*: Option[float64] ## Stored receiver balance or pooled signed source sum in dB.
    snrCount*: Option[int64] ## Stored receiver count or pooled count of measured source units.
    errorSnrSum*: Option[float64]
      ## Sum error in dB, or none when no contributing error is stored.
    errorSnrCount*: Option[float64]
      ## Count error in measured units, or none when no contributing error is stored.

  StationPage* = object
    ## One page of stations, bound to `revision`.
    state*: CountState
    revision*: CountRevision
    rows*: seq[StationAttr]
    next*: Option[AttrCursor]

  AttrAsk* = object
    ## A page of stations to read.
    side*: CountSide
    component*: int = -1 ## -1: all traces; 0..3: one component group
    limit*: int = 2000
    after*: AttrCursor

const MaxStationPage* = 8192 ## the most stations one page holds

func stationSql(ask: AttrAsk): string =
  ## One row per station, ordered by line and point. Sources are the valid shots
  ## at a station, added; a shot with no station is left out.
  let q = if ask.component < 0: "r" else: "p"
  var faults, errors: seq[string]
  for c in FaultColumns:
    let col = q & "." & c
    let err = q & ".error_" & c.substr(6)
    if ask.side == cnReceivers:
      faults.add col
      errors.add err
    else:
      faults.add "SUM(" & col & ")"
      errors.add "SUM(" & err & ")"
  let rms = if ask.side == cnReceivers: q & ".rms_sum, " & q & ".rms_count, "
            else: "SUM(" & q & ".rms_sum), SUM(" & q & ".rms_count), "
  let rmsErr = if ask.side == cnReceivers: q & ".error_rms_sum, " & q & ".error_rms_count"
               else: "SUM(" & q & ".error_rms_sum), SUM(" & q & ".error_rms_count)"
  let snr =
    if ask.side == cnReceivers:
      q & ".snr_sum, " & q & ".snr_count, " & q & ".error_snr_sum, " & q & ".error_snr_count"
    else:
      snrPoolSql("SUM", q & ".", "snr_sum", "snr_count", "error_snr_sum", "error_snr_count")
  let shots = if ask.side == cnReceivers: "1" else: "COUNT(*)"
  let station = if ask.side == cnReceivers: "r.line, r.point" else: "r.source_line, r.shot_point"
  result = "SELECT " & station & ", " & shots & ", " & faults.join(", ") & ", " & rms &
    errors.join(", ") & ", " & rmsErr & ", " & snr & " FROM " &
    (if ask.side == cnReceivers: "job_receiver" else: "job_source") & " r"
  if ask.component >= 0:
    let part = if ask.side == cnReceivers: "job_receiver_part" else: "job_source_part"
    let fk = if ask.side == cnReceivers: "receiver_id" else: "source_id"
    result.add " LEFT JOIN " & part & " p ON p." & fk & " = r.id AND p.component = " &
      $ask.component
  if ask.side == cnSources:
    result.add " WHERE r.valid = 1 AND r.source_line IS NOT NULL AND r.shot_point IS NOT NULL"
    result.add " GROUP BY r.source_line, r.shot_point"
    if ask.after.started: result.add " HAVING (r.source_line, r.shot_point) > (?1, ?2)"
  elif ask.after.started:
    result.add " WHERE (r.line, r.point) > (?1, ?2)"
  result.add " ORDER BY " & station & " LIMIT ?3"

proc stationOf(st: Statement): StationAttr =
  result = StationAttr(line: st.columnFloat(0), point: st.columnFloat(1),
    shots: int(st.columnInt(2)), rmsSum: st.optReal(10), rmsCount: st.optInt(11),
    errorRmsSum: st.optReal(19), errorRmsCount: st.optReal(20),
    snrSum: st.optReal(21), snrCount: st.optInt(22), errorSnrSum: st.optReal(23),
    errorSnrCount: st.optReal(24))
  for f in CountFault:
    result.faults[f] = st.optInt(3 + ord(f))
    result.errorFaults[f] = st.optReal(12 + ord(f))

proc readStationAttrs*(db: Database; ask: AttrAsk): StationPage =
  ## One page of stored station figures, in one read snapshot. Not called inside a
  ## transaction. A component outside -1..3 is a `ValueError`; a failed read is a
  ## `StoreError`. Sources count valid shots only. A cursor of another revision is
  ## `cpStale`. Before the first add the page is `cpEmpty`.
  ## Source stations pool SNR sums, counts and errors only from shots with positive SNR counts.
  if ask.component notin -1..3:
    raise newException(ValueError, "a component group is -1 (all) or 0..3, not " &
      $ask.component)
  doAssert not db.inTransaction, "readStationAttrs: already in a transaction"
  db.exec "BEGIN"
  try:
    let meta = db.prepare(MetaSql)
    doAssert meta.step(), "job_meta has no row"
    result.revision = CountRevision(counts: meta.columnInt(1), shots: meta.columnInt(2))
    if meta.columnInt(0) == 0:
      result.state = cpEmpty
    elif ask.after.started and ask.after.revision != result.revision:
      result.state = cpStale
    else:
      result.state = cpPage
      let limit = clamp(ask.limit, 1, MaxStationPage)
      let st = db.prepare(stationSql(ask))
      st.bindFloat(1, ask.after.line)
      st.bindFloat(2, ask.after.point)
      st.bindInt(3, limit + 1)
      var last = AttrCursor()
      while result.rows.len < limit and st.step():
        result.rows.add stationOf(st)
        last = AttrCursor(started: true, revision: result.revision,
          line: result.rows[^1].line, point: result.rows[^1].point)
      if result.rows.len == limit and st.step():
        result.next = some(last)
  finally:
    db.rollbackQuietly()
