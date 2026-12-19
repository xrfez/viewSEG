## A shot's status change on the stored job counts (D308, D321, D325, D440).
##
## The R rows and the fold count valid shots only. A measured shot (its S row has a
## counted expectation) that a shot-table write turns void or removes is taken off
## them, and one that turns valid again is put back, in the same transaction as the
## write (`mergeShotLog`, `editShotCell`). The shot's S row keeps its figures
## whatever its status: the S summaries filter on the current validity when read.
## Clearing the shot table drops every shot's credit (`dropShotCredit`).
##
## What a shot calls is found on a worker (`callsFor`): the receivers its template
## names at its station, by the X records for a shot-gather job and by the O records
## for a receiver-gather job. The worker gives each call its bin on the job's stored
## fold grid, at the position the survey join gives the shot's stored station and
## index (`app/shotcalls`). The store names the measured shots a write moves
## (`flipsOf`); a write that does not carry calls for each of them writes nothing and
## names them (`missingCalls`).
##
## A move is exact where the shot's own totals determine it; otherwise the count
## stays and the called receivers carry the estimate in their errors (D323, D324):
##
## - expected: one opportunity off (or on) each called receiver. When the calls differ
##   in number from the shot's counted expectation, each call carries that difference
##   spread over the calls in `error_expected`.
## - loaded: exact when the shot was present at all of its calls or at none. Otherwise
##   each called receiver's own totals decide (`jobcounterrors.statusChange`): exact where
##   it saw every shot or none and carries no error, else its present share is charged:
##   a receiver missing on every shot is not affected, one missing on half of them half
##   as much as one missing on none (D323).
## - traces, unusable, non-killed, components, faults, RMS and SNR, and each component's
##   part row: a figure the shot did not have (0) moves nothing, and a shot with one
##   call moves its whole figure there. Otherwise each called receiver carries its
##   own share per opportunity in that figure's error. For the signed SNR sum, the
##   exposure is the stored sum of absolute dB. If a void takes more than the row
##   holds, this exposure stops at zero and the deficit adds to the SNR sum's error.
##   A part row left all zeros is not stored (a read of it is NULL). The source's
##   part rows stay.
## - fold (D440): exact when the shot supplied its whole template (every call present,
##   each named component it has on every call, no other trace); a shot without a
##   non-killed trace moves nothing. Otherwise the template's plan moves in each of its
##   bins and the difference from the shot's estimated share goes to the bin's signed
##   `balance`, which the inverse change takes back; the bin's error follows the
##   balance's size, so a void and then a restore leave fold, error and balance as they
##   were. A bin that holds less than a void takes stays at zero and its balance keeps
##   the deficit; a restore onto a bin at zero leaves that deficit off, so it gives back
##   what the void took. (The balance is one figure a bin: a restore of another shot
##   onto a bin at zero whose balance holds a whole unit of partial shots' shares is
##   held back by it, and the bin's error says so.)
##
## The SNR sum stays signed. A count that would go below zero stays at zero and the
## deficit goes to its error (a fold bin's to its balance). A figure no move changes
## is not written, so an unmeasured one stays NULL. A receiver row never credited (its
## expected count NULL,
## as a survey fill leaves it) takes nothing of a void and gives nothing of a restore:
## the next count fills it.

import std/[math, options, sets, tables]
import parseSEG
import ../store/db
import ./jobcounterrors

type
  StatusMove* = object
    ## One shot a shot-table write touches: whether it counted on the R rows and the
    ## fold before (in the table and valid) and whether it counts after.
    time*: int64
    wasValid*, isValid*: bool

  ShotFlip* = object
    ## A measured shot a write turns void or removes (`toValid` false), or turns
    ## valid (true), with its stored source station (NaN when it has none) and that
    ## station's index (0 when the shot table has none).
    time*: int64
    line*, point*: float64
    index*: int16
    toValid*: bool

  CalledStation* = object
    ## A receiver station a shot calls, with its bin on the calls' grid.
    line*, point*: float64
    bin*: int = -1 ## negative: no bin (no grid, no position, or outside the grid)

  ShotCalls* = object
    ## What one shot calls at its station `line`, `point`: by the X records (`viaX`,
    ## a shot-gather job's calls) and by the O records (`viaO`, a receiver-gather
    ## job's), each station once.
    time*: int64
    line*, point*: float64
    viaX*, viaO*: seq[CalledStation]

  ShotCallSet* = object
    ## The calls a shot-table write carries. `grid` is the job grid (`job_grid.id`)
    ## the bins are on, 0 for none: the fold moves only when it is the job's grid.
    ## `failAfter` 1 raises after the R rows, before the fold, so a test can see
    ## the rollback.
    grid*: int64
    shots*: seq[ShotCalls]
    failAfter*: int

  Moved* = object
    ## A measured figure of a row: its S column, R column and error column (the
    ## same name on both sides).
    s*, r*, err*: string
    real*: bool ## Bind the figure as a REAL.
    signed: bool
    parentOnly: bool

const
  CallRounds* = 3
    ## How many times a worker asks a write, the later times with the calls the
    ## store named (`needCalls`), before it gives up.
  MovedFigures* = [ ## Figures moved or charged on a shot status or template change.
    Moved(s: "traces", r: "traces", err: "error_traces"),
    Moved(s: "unusable", r: "unusable", err: "error_unusable"),
    Moved(s: "non_killed", r: "non_killed", err: "error_non_killed", parentOnly: true),
    Moved(s: "comp_hydrophone", r: "comp_hydrophone", err: "error_hydrophone", parentOnly: true),
    Moved(s: "comp_vertical", r: "comp_vertical", err: "error_vertical", parentOnly: true),
    Moved(s: "comp_inline", r: "comp_inline", err: "error_inline", parentOnly: true),
    Moved(s: "comp_crossline", r: "comp_crossline", err: "error_crossline", parentOnly: true),
    Moved(s: "fault_header_dead", r: "fault_header_dead", err: "error_header_dead"),
    Moved(s: "fault_all_zero", r: "fault_all_zero", err: "error_all_zero"),
    Moved(s: "fault_constant", r: "fault_constant", err: "error_constant"),
    Moved(s: "fault_clipped", r: "fault_clipped", err: "error_clipped"),
    Moved(s: "fault_spiky", r: "fault_spiky", err: "error_spiky"),
    Moved(s: "fault_dc_offset", r: "fault_dc_offset", err: "error_dc_offset"),
    Moved(s: "fault_non_finite", r: "fault_non_finite", err: "error_non_finite"),
    Moved(s: "rms_sum", r: "rms_sum", err: "error_rms_sum", real: true),
    Moved(s: "rms_count", r: "rms_count", err: "error_rms_count"),
    Moved(s: "snr_sum", r: "snr_sum", err: "error_snr_sum", real: true, signed: true),
    Moved(s: "snr_count", r: "snr_count", err: "error_snr_count")]
  PartFigures = block:
    var figures: seq[Moved] = @[]
    for m in MovedFigures:
      if not m.parentOnly: figures.add m
    figures
  Traces = 0 ## `MovedFigures` index of traces
  NonKilled = 2 ## of non_killed
  FirstComponent = 3 ## of comp_hydrophone; four in a row
  SnrAbsSumColumn = "snr_abs_sum"

func chargeColumn*(m: Moved): string {.inline.} =
  ## The column that measures the magnitude used to charge this figure's error.
  if m.signed: SnrAbsSumColumn else: m.r

func hasFigure(m: Moved; value, snrCount: float64): bool {.inline.} =
  value != 0 or (m.signed and snrCount != 0)

func keyOf(line, point: float64): (float64, float64) {.inline.} =
  let k = stationKey(line, point, 0)
  (k.line, k.point)

func hasStation(line, point: float64): bool {.inline.} =
  abs(line) < Inf and abs(point) < Inf

func sameCoordinate(a, b: float64): bool {.inline.} =
  a == b or (a != a and b != b)

# ---------------------------------------------------------------- worker ---

proc addCall(into: var seq[CalledStation]; seen: var HashSet[(float64, float64)];
    line, point: float64) =
  if hasStation(line, point):
    let k = keyOf(line, point)
    if not seen.containsOrIncl(k): into.add CalledStation(line: k[0], point: k[1])

proc callsFor*(x, o: ptr SurveyGeometry; flips: openArray[ShotFlip]): ShotCallSet =
  ## The calls of each of `flips` at its station, in the order of `flips`, on the worker:
  ## the union of the receivers the X records of `x` name there (index dropped, as the
  ## template totals count them), and the receivers whose O records in `o` call that
  ## station (nil: none). No call has a bin and the set names no grid. A flip without a
  ## station finds no call.
  var at = initTable[(float64, float64), seq[int]]()
  var seenX, seenO: seq[HashSet[(float64, float64)]] = @[]
  for f in flips:
    result.shots.add ShotCalls(time: f.time, line: f.line, point: f.point)
    seenX.add initHashSet[(float64, float64)]()
    seenO.add initHashSet[(float64, float64)]()
    if hasStation(f.line, f.point):
      at.mgetOrPut(keyOf(f.line, f.point), @[]).add result.shots.high
  if at.len == 0: return
  if x != nil:
    for rec in x[].records(rdSource):
      for run in x[].relationRuns(rec, rdSource):
        let shots = at.getOrDefault(keyOf(run.fixed.line, run.fixed.point))
        for i in shots:
          for n in 0 ..< run.stations:
            let st = run.station(n)
            result.shots[i].viaX.addCall(seenX[i], st.line, st.point)
  if o != nil:
    for rec in o[].records(rdReceiver):
      for run in o[].relationRuns(rec, rdReceiver):
        for n in 0 ..< run.stations:
          let st = run.station(n)
          if hasStation(st.line, st.point):
            for i in at.getOrDefault(keyOf(st.line, st.point)):
              result.shots[i].viaO.addCall(seenO[i], run.fixed.line, run.fixed.point)

# ----------------------------------------------------------------- store ---

proc gatherKind(db: Database): string =
  let st = db.prepare("SELECT gather_kind FROM job_meta WHERE id = 1")
  if st.step() and not st.columnIsNull(0): result = st.columnText(0)

proc flipsOf*(db: Database; moves: openArray[StatusMove]): seq[ShotFlip] =
  ## The measured shots among `moves` whose credit changes, read from their stored
  ## rows (station and index). Caller holds the transaction and asks before writing
  ## the moves.
  let st = db.prepare("SELECT source_line, shot_point, point_index FROM job_source " &
    "WHERE time_utc_us = ?1 AND expected_receivers IS NOT NULL")
  for m in moves:
    if m.wasValid != m.isValid:
      st.bindInt(1, m.time)
      if st.step():
        let line = if st.columnIsNull(0): NaN else: st.columnFloat(0)
        let point = if st.columnIsNull(1): NaN else: st.columnFloat(1)
        let index = if st.columnIsNull(2): 0'i64 else: st.columnInt(2)
        result.add ShotFlip(time: m.time, line: line, point: point,
          index: int16(clamp(index, 0'i64, int64(high(int16)))), toValid: m.isValid)
      st.reset()

func callsAt(calls: ShotCallSet; f: ShotFlip): int =
  ## Where `calls` holds `f`'s calls, found at its stored station; -1 when it does not.
  result = -1
  for i, c in calls.shots:
    if c.time == f.time and sameCoordinate(c.line, f.line) and sameCoordinate(c.point, f.point):
      return i

func missingCalls*(flips: openArray[ShotFlip]; calls: ShotCallSet): seq[ShotFlip] =
  ## The flips `calls` has no calls for (or has them for another station).
  for f in flips:
    if calls.callsAt(f) < 0: result.add f

type
  ShotFigures = object
    expected, loaded: float64
    figures: array[MovedFigures.len, float64]
    snrAbsSum: float64

  Put = object
    column: string
    real: bool
    value: float64

proc optFloat(st: Statement; i: int): float64 {.inline.} =
  if st.columnIsNull(i): 0.0 else: st.columnFloat(i)

proc shotFigures(db: Database; time: int64): ShotFigures =
  var sql = "SELECT expected_receivers, loaded_receivers"
  for m in MovedFigures: sql.add ", " & m.s
  let st = db.prepare(sql & ", " & SnrAbsSumColumn & " FROM job_source WHERE time_utc_us = ?1")
  st.bindInt(1, time)
  doAssert st.step(), "a measured shot is gone"
  result.expected = st.optFloat(0)
  result.loaded = st.optFloat(1)
  for i in 0 ..< MovedFigures.len: result.figures[i] = st.optFloat(2 + i)
  result.snrAbsSum = st.optFloat(2 + MovedFigures.len)

proc write(db: Database; id: int64; puts: openArray[Put]) =
  if puts.len == 0: return
  var sql = "UPDATE job_receiver SET "
  for i, p in puts:
    if i > 0: sql.add ", "
    sql.add p.column & " = ?" & $(i + 1)
  sql.add " WHERE id = ?" & $(puts.len + 1)
  let st = db.prepare(sql)
  for i, p in puts:
    if p.real: st.bindFloat(i + 1, p.value)
    else: st.bindInt(i + 1, int64(p.value))
  st.bindInt(puts.len + 1, id)
  discard st.step()

proc moveCount(puts: var seq[Put]; column, err: string; real: bool;
    value, error, delta: float64; signed = false) =
  # A deficit on a nonnegative figure goes to its error.
  let after = value + delta
  if signed or after >= 0:
    puts.add Put(column: column, real: real, value: after)
  else:
    puts.add Put(column: column, real: real, value: 0)
    puts.add Put(column: err, real: true, value: error - after)

func fullTemplate(shot: ShotFigures; calls: int): int =
  ## The named components each call gave when the shot supplied its whole template:
  ## every call present, each component it has on every call, no other non-killed
  ## trace. -1 when it did not.
  let n = calls.float64
  if calls == 0 or shot.loaded != shot.expected or shot.expected != n: return -1
  var full = 0
  for k in 0 ..< 4:
    let c = shot.figures[FirstComponent + k]
    if c == n: inc full
    elif c != 0: return -1
  result = if full.float64 * n == shot.figures[NonKilled]: full else: -1

func exactShare(shot: ShotFigures; figure, perCall: int; calls: int): float64 =
  ## What one call gave of `figure` when the whole template says it; NaN when not.
  result = NaN
  if perCall >= 0:
    if figure == NonKilled: result = perCall.float64
    elif figure == Traces and shot.figures[Traces] == shot.figures[NonKilled]:
      result = perCall.float64
    elif figure in FirstComponent ..< FirstComponent + 4: result = 1
  if shot.expected == 1 and calls == 1: result = shot.figures[figure]

proc moveReceiver(db: Database; id: int64; shot: ShotFigures; sign: float64;
    calls, perCall: int) =
  ## One called receiver's move for one shot; see the module's rules.
  var sql = "SELECT expected_sources, loaded_sources, error_expected, error_loaded"
  for m in MovedFigures: sql.add ", " & m.r & ", " & m.err
  let st = db.prepare(sql & ", " & SnrAbsSumColumn & " FROM job_receiver WHERE id = ?1")
  st.bindInt(1, id)
  doAssert st.step()
  # a receiver never credited (NULL) has nothing of this shot to give back, and the void
  # took none; the restore leaves it NULL for the next count to fill
  if st.columnIsNull(0): return
  var puts: seq[Put] = @[]
  let expected = st.optFloat(0)
  let counted = if sign < 0: expected else: expected + 1       # the shot counted in
  var errExpected = st.optFloat(2)
  if calls.float64 != shot.expected:
    errExpected += abs(shot.expected - calls.float64) / max(calls, 1).float64
  puts.moveCount("expected_sources", "error_expected", false, expected, errExpected, sign)
  if puts[^1].column != "error_expected" and errExpected != st.optFloat(2):
    puts.add Put(column: "error_expected", real: true, value: errExpected)
  let loaded = st.optFloat(1)
  let snrAbsSum = st.optFloat(4 + 2 * MovedFigures.len)
  if shot.loaded > 0:
    if shot.loaded == shot.expected:
      puts.moveCount("loaded_sources", "error_loaded", false, loaded, st.optFloat(3), sign)
    else:
      # the receiver's own totals: exact at its ends, else charged (`statusChange`)
      let c = statusChange(int64(loaded), int64(expected), int64(sign),
        st.optFloat(2) + st.optFloat(3))
      if c.delta != 0:
        puts.moveCount("loaded_sources", "error_loaded", false, loaded, st.optFloat(3),
          c.delta.float64)
      elif c.error > 0:
        puts.add Put(column: "error_loaded", real: true, value: st.optFloat(3) + c.error)
  for i, m in MovedFigures:
    let had = shot.figures[i]
    let hasValue = m.hasFigure(had, shot.figures[^1])
    if hasValue or (m.signed and shot.snrAbsSum != 0):
      let (at, err) = (4 + 2 * i, 5 + 2 * i)
      let value = st.optFloat(at)
      let share = shot.exactShare(i, perCall, calls)
      if share == share:
        if hasValue:
          puts.moveCount(m.r, m.err, m.real, value, st.optFloat(err), sign * share, m.signed)
        if m.signed:
          puts.moveCount(SnrAbsSumColumn, m.err, true, snrAbsSum, st.optFloat(err),
            sign * shot.snrAbsSum)
      elif counted > 0:
        let magnitude = abs(if m.signed: snrAbsSum else: value)
        if magnitude != 0:
          puts.add Put(column: m.err, real: true, value: st.optFloat(err) + magnitude / counted)
  st.reset()
  db.write(id, puts)

proc receiverIdAt(db: Database; line, point: float64): int64 =
  let st = db.prepare("SELECT id FROM job_receiver WHERE line = ?1 AND point = ?2")
  st.bindFloat(1, line)
  st.bindFloat(2, point)
  result = if st.step(): st.columnInt(0) else: -1

type JobGrid = object
  ## The job's stored grid: how a bin index becomes the line numbers its row is keyed by.
  id: int64
  firstInline, firstCrossline: int64
  crosslines: int

proc jobGrid(db: Database): JobGrid =
  let st = db.prepare("SELECT g.id, g.first_inline, g.first_crossline, g.crosslines " &
    "FROM job_meta m JOIN job_grid g ON g.id = m.grid_id WHERE m.id = 1")
  if st.step():
    result = JobGrid(id: st.columnInt(0), firstInline: int64(round(st.columnFloat(1))),
      firstCrossline: int64(round(st.columnFloat(2))), crosslines: int(st.columnInt(3)))

const WholeSlack = 1e-6 ## what a balance may lack of a whole unit and still hold it

proc moveBins(db: Database; grid: JobGrid; shot: ShotFigures; sign: float64;
    calls: openArray[CalledStation]; perCall: int) =
  ## The shot's template fold off (or on) its bins, each bin's row found by the grid's
  ## line numbers as the add writes them; see the module's rules.
  let nonKilled = shot.figures[NonKilled]
  let crosslines = grid.crosslines
  if nonKilled == 0 or calls.len == 0 or crosslines <= 0: return
  var perBin = initTable[int, int]()
  for c in calls:
    if c.bin >= 0: inc perBin.mgetOrPut(c.bin, 0)
  var named = 0
  for k in 0 ..< 4:
    if shot.figures[FirstComponent + k] > 0: inc named
  let exact = perCall >= 0
  let plan = if exact: perCall else: max(named, 1)
  let share = nonKilled / calls.len.float64 # each call's estimated traces
  let read = db.prepare("SELECT fold, error_fold, balance FROM job_bin " &
    "WHERE grid_id = (SELECT grid_id FROM job_meta WHERE id = 1) " &
    "AND inline = ?1 AND crossline = ?2")
  let put = db.prepare("INSERT INTO job_bin(grid_id, inline, crossline, fold, error_fold, " &
    "balance) VALUES((SELECT grid_id FROM job_meta WHERE id = 1), ?1, ?2, ?3, ?4, ?5) " &
    "ON CONFLICT(grid_id, inline, crossline) DO UPDATE SET fold = excluded.fold, " &
    "error_fold = excluded.error_fold, balance = excluded.balance")
  for bin, receivers in perBin:
    let inline = grid.firstInline + int64(bin div crosslines)
    let crossline = grid.firstCrossline + int64(bin mod crosslines)
    read.bindInt(1, inline)
    read.bindInt(2, crossline)
    var (fold, error, balance) = (0'i64, 0.0, 0.0)
    if read.step():
      (fold, error, balance) = (read.columnInt(0), read.columnFloat(1), read.columnFloat(2))
    read.reset()
    let moved = int64(plan * receivers)
    var after = if exact: balance
                else: balance - sign * (plan.float64 - share) * receivers.float64
    var count = fold + int64(sign) * moved
    if count < 0:
      # the bin holds less than the void takes: it stays at zero, the balance keeps the rest
      after -= count.float64
      count = 0
    elif sign > 0 and fold == 0 and after > 0:
      # a restore onto a bin at zero: the deficit a void left in the balance stays off
      let kept = min(moved, int64(floor(after + WholeSlack)))
      count -= kept
      after -= kept.float64
    put.bindInt(1, inline)
    put.bindInt(2, crossline)
    put.bindInt(3, count)
    put.bindFloat(4, max(0.0, error + abs(after) - abs(balance)))
    put.bindFloat(5, after)
    discard put.step()
    put.reset()

const PartN = PartFigures.len

type
  PartRow = object
    found: bool
    component: int
    count: array[PartN, float64]
    countSet: array[PartN, bool]
    err: array[PartN, float64]
    errSet: array[PartN, bool]
    snrAbsSum: Option[float64]

proc partList(prefix: string): string =
  result = prefix
  for m in PartFigures: result.add ", " & m.r
  for m in PartFigures: result.add ", " & m.err
  result.add ", " & SnrAbsSumColumn

func partEmpty(p: PartRow): bool =
  if p.snrAbsSum.get(0.0) != 0: return false
  result = true
  for i in 0 ..< PartN:
    if p.count[i] != 0 or p.err[i] != 0: return false

proc takePart(st: Statement): PartRow =
  result.found = true
  result.component = int(st.columnInt(0))
  for i in 0 ..< PartN:
    if not st.columnIsNull(1 + i):
      result.count[i] = st.columnFloat(1 + i)
      result.countSet[i] = true
    if not st.columnIsNull(1 + PartN + i):
      result.err[i] = st.columnFloat(1 + PartN + i)
      result.errSet[i] = true
  let magnitude = 1 + 2 * PartN
  if not st.columnIsNull(magnitude):
    result.snrAbsSum = some(st.columnFloat(magnitude))

proc readParts(db: Database; table, idCol: string; id: int64): seq[PartRow] =
  let st = db.prepare("SELECT " & partList("component") & " FROM " & table &
    " WHERE " & idCol & " = ?1")
  st.bindInt(1, id)
  while st.step(): result.add st.takePart()
  st.reset()

proc bindCount(st: Statement; at, i: int; row: PartRow) =
  if not row.countSet[i]: st.bindNull(at)
  elif PartFigures[i].real: st.bindFloat(at, row.count[i])
  else: st.bindInt(at, int64(row.count[i]))

proc bindErr(st: Statement; at, i: int; row: PartRow) =
  if not row.errSet[i]: st.bindNull(at)
  else: st.bindFloat(at, row.err[i])

proc writePart(db: Database; id: int64; row: PartRow) =
  ## Stores `row`, or deletes it when every figure and error is zero: a measured-zero
  ## part is not stored, so a later read is NULL.
  if row.partEmpty:
    if row.found:
      let st = db.prepare("DELETE FROM job_receiver_part WHERE receiver_id = ?1 " &
        "AND component = ?2")
      st.bindInt(1, id)
      st.bindInt(2, int64(row.component))
      discard st.step()
    return
  let st =
    if row.found:
      var sql = "UPDATE job_receiver_part SET "
      for i, m in PartFigures:
        if i > 0: sql.add ", "
        sql.add m.r & " = ?" & $(i + 1)
      for i, m in PartFigures: sql.add ", " & m.err & " = ?" & $(PartN + i + 1)
      sql.add ", " & SnrAbsSumColumn & " = ?" & $(2 * PartN + 1)
      sql.add " WHERE receiver_id = ?" & $(2 * PartN + 2) & " AND component = ?" &
        $(2 * PartN + 3)
      db.prepare(sql)
    else:
      var sql = "INSERT INTO job_receiver_part(receiver_id, component"
      for m in PartFigures: sql.add ", " & m.r
      for m in PartFigures: sql.add ", " & m.err
      sql.add ", " & SnrAbsSumColumn & ") VALUES(?1, ?2"
      for i in 0 ..< 2 * PartN + 1: sql.add ", ?" & $(i + 3)
      sql.add ")"
      db.prepare(sql)
  var at = 1
  if not row.found:
    st.bindInt(at, id)
    inc at
    st.bindInt(at, int64(row.component))
    inc at
  for i in 0 ..< PartN:
    st.bindCount(at, i, row)
    inc at
  for i in 0 ..< PartN:
    st.bindErr(at, i, row)
    inc at
  if row.snrAbsSum.isSome: st.bindFloat(at, row.snrAbsSum.get)
  else: st.bindNull(at)
  inc at
  if row.found:
    st.bindInt(at, id)
    inc at
    st.bindInt(at, int64(row.component))
  discard st.step()

proc sharePart(shot: PartRow; row: var PartRow; sign, calls, expected, counted: float64): bool =
  ## The parent rule on one component: one call moves the whole figure, otherwise the
  ## receiver's own figure is charged. A figure the shot's part does not have stays.
  let exact = expected == 1.0 and calls == 1.0
  let snrAbsSum = row.snrAbsSum.get(0.0)
  let shotSnrAbsSum = shot.snrAbsSum.get(0.0)
  for i, m in PartFigures:
    let hasValue = m.hasFigure(shot.count[i], shot.count[^1])
    if hasValue or (m.signed and shotSnrAbsSum != 0):
      if exact:
        if hasValue:
          let after = row.count[i] + sign * shot.count[i]
          if m.signed or after >= 0: row.count[i] = after
          else:
            row.count[i] = 0
            row.err[i] = row.err[i] - after
            row.errSet[i] = true
          row.countSet[i] = true
        if m.signed:
          var after = snrAbsSum + sign * shotSnrAbsSum
          if after < 0:
            row.err[i] -= after
            row.errSet[i] = true
            after = 0
          row.snrAbsSum = some(after)
        result = true
      elif counted > 0:
        let magnitude = abs(if m.signed: snrAbsSum else: row.count[i])
        if magnitude != 0:
          row.err[i] += magnitude / counted
          row.errSet[i] = true
          result = true

proc moveParts(db: Database; time: int64; ids: openArray[int64]; sign: float64;
    calls: int; expected: float64) =
  ## Moves `time`'s source parts onto each called receiver's part rows. Source parts
  ## stay. No source part: the receiver parts do not move.
  let idOf = db.prepare("SELECT id FROM job_source WHERE time_utc_us = ?1")
  idOf.bindInt(1, time)
  if not idOf.step():
    idOf.reset()
    return
  let source = idOf.columnInt(0)
  idOf.reset()
  let shots = db.readParts("job_source_part", "source_id", source)
  if shots.len == 0: return
  for id in ids:
    let credit = db.prepare("SELECT expected_sources FROM job_receiver WHERE id = ?1")
    credit.bindInt(1, id)
    let stepped = credit.step()
    let known = stepped and not credit.columnIsNull(0)
    let counted = if not known: 0.0
                  elif sign < 0: credit.columnFloat(0)
                  else: credit.columnFloat(0) + 1
    credit.reset()
    if not known: discard # never credited: the void took nothing, the restore gives nothing
    else:
      var have = initTable[int, PartRow]()
      for p in db.readParts("job_receiver_part", "receiver_id", id):
        have[p.component] = p
      for shot in shots:
        var row = have.getOrDefault(shot.component)
        if sign < 0 and not row.found: discard
        else:
          row.component = shot.component
          if sharePart(shot, row, sign, calls.float64, expected, counted):
            db.writePart(id, row)

proc applyFlips*(db: Database; flips: openArray[ShotFlip]; calls: ShotCallSet) =
  ## Moves each of `flips` on the R rows and the fold, with its calls from `calls`
  ## (the project's gather kind chooses X or O calls), and moves the count revision.
  ## The signed SNR sum moves in full on a single call. Any deficit in the sum
  ## of absolute dB goes to the SNR sum's error on the receiver and its parts.
  ## Caller holds the transaction, has checked `missingCalls`, and writes the status
  ## change after, so a removed shot's figures are still there to read.
  if flips.len == 0: return
  let receiverKind = db.gatherKind == "receiver"
  var moved: seq[(ShotFigures, float64, seq[CalledStation], int)] = @[]
  for f in flips:
    let at = calls.callsAt(f)
    doAssert at >= 0, "a flip without its calls"
    let shot = db.shotFigures(f.time)
    let sign = if f.toValid: 1.0 else: -1.0
    let called = if receiverKind: calls.shots[at].viaO else: calls.shots[at].viaX
    var ids: seq[int64] = @[]
    for c in called:
      let id = db.receiverIdAt(c.line, c.point)
      if id >= 0: ids.add id
    let perCall = shot.fullTemplate(ids.len)
    db.moveParts(f.time, ids, sign, ids.len, shot.expected)
    for id in ids: db.moveReceiver(id, shot, sign, ids.len, perCall)
    # The add stored this shot's fold from its row and the file's bins, not from a
    # receiver row. The fold moves with every call the template placed.
    moved.add (shot, sign, called, shot.fullTemplate(called.len))
  if calls.failAfter == 1: raise newException(StoreError, "failing after the receivers")
  let grid = db.jobGrid
  if grid.id > 0 and grid.id == calls.grid:
    for (shot, sign, called, perCall) in moved:
      db.moveBins(grid, shot, sign, called, perCall)
  db.exec "UPDATE job_meta SET count_revision = count_revision + 1 WHERE id = 1"

const ResetOwnershipSql = "content_id = NULL, owned = 0, mixed_append = 0, " &
  "contribution_rev = NULL, reset_rev = NULL"

func resetCreditSql(expected, loaded: string; source: bool): string =
  result = expected & " = NULL, " & loaded & " = NULL, " &
    "error_expected = NULL, error_loaded = NULL, " & ResetOwnershipSql
  for m in MovedFigures:
    let column = if source: m.s else: m.r
    result.add ", " & column & " = NULL, " & m.err & " = NULL"
  result.add ", " & SnrAbsSumColumn & " = NULL"

const
  ResetSourceCreditSql* = resetCreditSql("expected_receivers", "loaded_receivers", true)
    ## Reset a source row's figures and ownership, keeping its plan.
  ResetReceiverCreditSql* = resetCreditSql("expected_sources", "loaded_sources", false)
    ## Reset a receiver row's figures and ownership, keeping its plan.

proc dropShotCredit*(db: Database) =
  ## Every shot leaves the table: the R rows' figures, which count valid shots only,
  ## SNR totals included, become unmeasured with their errors, and the fold bins go.
  ## The plans (`template_sources`) stay. Each receiver loses its file links and mixed-append
  ## history, so a new add starts fresh. Moves the count revision. Caller
  ## holds the transaction.
  db.exec "UPDATE job_receiver SET " & ResetReceiverCreditSql
  db.exec "DELETE FROM job_receiver_part"
  db.exec "DELETE FROM job_bin"
  db.exec "DELETE FROM job_owner_file"
  db.exec "UPDATE job_meta SET count_revision = count_revision + 1 WHERE id = 1"
