## Commits one file's job counts, and takes a file group off, through an open
## `Database`. Each exported proc is one transaction (`BEGIN IMMEDIATE`, then
## `COMMIT`; an exception rolls it back). Do not call one from inside a transaction.
##
## A commit writes the owner and content links, the opposite-side rows, each field
## error, the reached keys (kept until the selection ends or another starts), the
## fold bins and the count revision together. `decide`
## reads the stored file set from `job_owner_file`. Each destination row and bin
## names the owner whose call it is and follows that owner's decision: an owner
## that skips the file credits nothing on the other side. Sending the same
## selection step again writes nothing. A selection continues at the next step not
## yet committed.
##
## A replaced owner's old share comes from that owner's row, including the aggregate
## non-killed count, and is spread over its own calls. Its old bins come off under
## either switch of the other side. A void shot's file leaves receiver rows and fold
## unchanged. A NULL figure is unmeasured. A write stores a
## measured figure, a measured zero included, and leaves a figure this action did
## not measure NULL. A charge or a subtract measures only the figures it changes, so a
## change of 0 leaves a figure and its error NULL.
##
## A remove debits only owners that table attributes the file to, and only their
## calls and bins. One part of a split receiver comes off without the called pairs
## the other part still holds, on the receiver and on each shot it calls: only what
## that part saw is taken off. A moved copy is the same content. Changed bytes and a file that could not be
## read are not debited. A destination reset after the file was counted, and a
## mixed append, are charged as error instead of subtracted.

import std/[math, sets, tables]
import ../store/db
import ../[components, qualityreport]
import ./[jobcounterrors, jobcountrows, jobcountswitches, queries]
from ./jobcountstatus import ResetOwnershipSql

type
  JobFileStatus* = enum
    jfsApplied    ## written, or already committed and left as it was
    jfsUnreadable ## the file could not be read; nothing was debited
    jfsUnknown    ## these bytes are not a counted file; nothing was debited
    jfsRejected   ## not applied; `why` says how

  JobFileResult* = object
    status*: JobFileStatus
    why*: string
    revision*: int64
    again*: bool ## the same selection step was sent again and not counted twice

  JobOwnerAdd* = object
    ## Every file this add holds for one owner. A shot is `shot`; a receiver is
    ## `line` and `point`.
    shot*: int64
    line*, point*: float64
    files*: seq[ContentId]

  JobKeyedRow* = object
    ## One owner row of a file, or one owner's call of a destination row, with the
    ## bin of that call (`bin` negative: the call has none). `owner` is the index
    ## in the file's `owners` of the owner whose call a destination row is; -1
    ## names the one owner of a file that has no other. A destination two owners
    ## call is two rows.
    shot*: int64
    line*, point*: float64
    counts*: JobCountRow
    bin*: int = -1
    owner*: int = -1

  JobBinDelta* = object
    ## One owner's fold in one bin; `owner` as `JobKeyedRow.owner`.
    bin*: int
    fold*: int64
    owner*: int = -1

  JobGridSpec* = object
    ## A fold grid to store with the first file that brings one, when none is stored.
    on*: bool
    projection*: string
    x0*, y0*, azimuthDeg*, binAlong*, binAcross*: float64
    firstInline*, firstCrossline*: float64
    inlines*, crosslines*: int
    madeAt*: int64

  JobFileCommit* = object
    ## One file of one selection. `ordinal` counts from 0. `files` is the
    ## selection's length. `shotRevision` is the shot table's revision
    ## (`job_meta.shot_revision`) the file's rows were keyed against. `generation`
    ## is the job-count generation (`job_meta.generation`) those rows were read at.
    ## `failAfter` 1 raises after the owner side, before the fold, so a test can see
    ## the rollback.
    token*: int64
    shotRevision*: int64
    generation*: int64
    ordinal*: int
    files*: int
    kind*: JobGatherKind
    switches*: JobSwitches
    content*: ContentId
    freshFold*: bool
    grid*: int64
    gridSpec*: JobGridSpec
    adding*: seq[JobOwnerAdd]
    owners*: seq[JobKeyedRow]
    destinations*: seq[JobKeyedRow]
    bins*: seq[JobBinDelta]
    failAfter*: int

  JobRemoveFile* = object
    ## One file of a group to take off. `path` is not its identity: a moved copy
    ## keeps `content`. `readable` false debits nothing.
    content*: ContentId
    readable*: bool
    path*: string
    owners*: seq[JobKeyedRow]
    destinations*: seq[JobKeyedRow]
    bins*: seq[JobBinDelta]

  JobFileRemove* = object
    grid*: int64
    files*: seq[JobRemoveFile]

const
  CompKinds = [ckHydrophone, ckVertical, ckInline, ckCrossline]
  Faults = [qfHeaderDead, qfAllZero, qfConstant, qfClipped, qfSpiky, qfDcOffset,
    qfNonFinite]

proc notFinite(x: float64): bool {.inline.} =
  x != x or abs(x) == Inf

proc sideOf(kind: JobGatherKind): int {.inline.} =
  ord(kind)

proc otherSide(kind: JobGatherKind): int {.inline.} =
  1 - ord(kind)

proc tableOf(side: int): string {.inline.} =
  if side == 0: "job_source" else: "job_receiver"

proc partTable(side: int): string {.inline.} =
  if side == 0: "job_source_part" else: "job_receiver_part"

proc idColumn(side: int): string {.inline.} =
  if side == 0: "source_id" else: "receiver_id"

func ownerProblem(owners: int; owner: int): string =
  ## Why a destination row or bin does not name one of `owners`; "" when it does.
  if owner >= owners or owner < -1 or (owner == -1 and owners > 1):
    "a destination names no owner of the file"
  else:
    ""

func jobFileProblem*(file: JobFileCommit): string =
  ## Why `file` is not a whole commit; "" when it is.
  if file.token == 0:
    return "a selection has no token"
  if file.files <= 0 or file.ordinal < 0 or file.ordinal >= file.files:
    return "a selection step is outside its files"
  if int64(file.content) == 0:
    return "a file has no content"
  for row in file.owners:
    if file.kind == jgkReceiver and (notFinite(row.line) or notFinite(row.point)):
      return "an owner station is not finite"
  for row in file.destinations:
    if file.kind == jgkShot and (notFinite(row.line) or notFinite(row.point)):
      return "a destination station is not finite"
    result = ownerProblem(file.owners.len, row.owner)
    if result.len > 0:
      return
  for b in file.bins:
    result = ownerProblem(file.owners.len, b.owner)
    if result.len > 0:
      return

func jobRemoveProblem*(group: JobFileRemove): string =
  ## Why `group` is not a whole remove; "" when it is.
  for file in group.files:
    if file.readable and int64(file.content) == 0:
      return "a file has no content"
    for row in file.owners:
      if notFinite(row.line) or notFinite(row.point):
        return "an owner station is not finite"
    for row in file.destinations:
      if notFinite(row.line) or notFinite(row.point):
        return "a destination station is not finite"
      result = ownerProblem(file.owners.len, row.owner)
      if result.len > 0:
        return
    for b in file.bins:
      result = ownerProblem(file.owners.len, b.owner)
      if result.len > 0:
        return

proc sourceId(db: Database; time: int64): int64 =
  let st = db.prepare("SELECT id FROM job_source WHERE time_utc_us = ?1")
  st.bindInt(1, time)
  if st.step():
    result = st.columnInt(0)

proc receiverId(db: Database; line, point: float64): int64 =
  let st = db.prepare("SELECT id FROM job_receiver WHERE line = ?1 AND point = ?2")
  st.bindFloat(1, line)
  st.bindFloat(2, point)
  if st.step():
    result = st.columnInt(0)

proc ownerId(db: Database; side: int; row: JobKeyedRow): int64 =
  if side == 0: db.sourceId(row.shot) else: db.receiverId(row.line, row.point)

proc storedFiles(db: Database; side, owner: int64): seq[ContentId] =
  let st = db.prepare("SELECT content_id FROM job_owner_file WHERE side = ?1 AND " &
    "owner_id = ?2 ORDER BY content_id")
  st.bindInt(1, side)
  st.bindInt(2, owner)
  while st.step():
    result.add ContentId(st.columnInt(0))

proc nOr0(st: Statement; i: int): int64 =
  if st.columnIsNull(i): 0 else: st.columnInt(i)

proc fOr0(st: Statement; i: int): float64 =
  if st.columnIsNull(i): 0.0 else: st.columnFloat(i)

type
  FieldNulls = object
    traces, unusable, nonKilled: bool
    faults: array[Finding, bool]
    rmsSum, rmsCount: bool
    snrSum, snrCount: bool

  SideNulls = object
    expected, loaded: bool
    all: FieldNulls
    components: array[ckHydrophone .. ckCrossline, FieldNulls]

  PartNulls = object
    counts, errors: FieldNulls

  RowNulls = object
    ## A true field was NULL: unmeasured. A false field is a stored number, 0 included.
    counts, errors: SideNulls
    parts: array[ckHydrophone .. ckCrossline, PartNulls]

  StoredRead = object
    row: JobStoredRow
    missing: RowNulls

func missingFields(): FieldNulls =
  result.traces = true
  result.unusable = true
  result.nonKilled = true
  for f in Faults:
    result.faults[f] = true
  result.rmsSum = true
  result.rmsCount = true
  result.snrSum = true
  result.snrCount = true

proc takeInt(st: Statement; at: var int; missing: var bool): int64 =
  missing = st.columnIsNull(at)
  result = if missing: 0 else: st.columnInt(at)
  inc at

proc takeFloat(st: Statement; at: var int; missing: var bool): float64 =
  missing = st.columnIsNull(at)
  result = if missing: 0.0 else: st.columnFloat(at)
  inc at

proc readFaults(st: Statement; at: var int; missing: var array[Finding, bool]):
    array[Finding, int64] =
  for f in Faults:
    result[f] = st.takeInt(at, missing[f])

proc readFaultErr(st: Statement; at: var int; missing: var array[Finding, bool]):
    array[Finding, float64] =
  for f in Faults:
    result[f] = st.takeFloat(at, missing[f])

const SnrColumns = "snr_sum, snr_count, error_snr_sum, error_snr_count"

proc readSnr(st: Statement; at: var int; counts: var JobTraceCounts; errors: var JobTraceErrors;
    nc, ne: var FieldNulls) =
  counts.snrSum = st.takeFloat(at, nc.snrSum)
  counts.snrCount = st.takeInt(at, nc.snrCount)
  errors.snrSum = st.takeFloat(at, ne.snrSum)
  errors.snrCount = st.takeFloat(at, ne.snrCount)

proc readRow(db: Database; side, id: int64): StoredRead =
  let expected = if side == 0: "expected_receivers" else: "expected_sources"
  let loaded = if side == 0: "loaded_receivers" else: "loaded_sources"
  let st = db.prepare("SELECT " & expected & ", " & loaded & ", traces, unusable, " &
    "comp_hydrophone, comp_vertical, comp_inline, comp_crossline, " &
    "fault_header_dead, fault_all_zero, fault_constant, fault_clipped, fault_spiky, " &
    "fault_dc_offset, fault_non_finite, rms_sum, rms_count, error_expected, " &
    "error_loaded, error_traces, error_unusable, error_hydrophone, error_vertical, " &
    "error_inline, error_crossline, error_header_dead, error_all_zero, error_constant, " &
    "error_clipped, error_spiky, error_dc_offset, error_non_finite, error_rms_sum, " &
    "error_rms_count, non_killed, error_non_killed, " & SnrColumns & " FROM " &
    tableOf(side) & " WHERE id = ?1")
  st.bindInt(1, id)
  if not st.step():
    return
  var at = 0
  result.row.counts.expected = st.takeInt(at, result.missing.counts.expected)
  result.row.counts.loaded = st.takeInt(at, result.missing.counts.loaded)
  result.row.counts.all.traces = st.takeInt(at, result.missing.counts.all.traces)
  result.row.counts.all.unusable = st.takeInt(at, result.missing.counts.all.unusable)
  for kind in CompKinds:
    result.row.counts.components[kind].nonKilled =
      st.takeInt(at, result.missing.counts.components[kind].nonKilled)
  result.row.counts.all.faults = st.readFaults(at, result.missing.counts.all.faults)
  result.row.counts.all.rmsSum = st.takeFloat(at, result.missing.counts.all.rmsSum)
  result.row.counts.all.rmsCount = st.takeInt(at, result.missing.counts.all.rmsCount)
  result.row.errors.expected = st.takeFloat(at, result.missing.errors.expected)
  result.row.errors.loaded = st.takeFloat(at, result.missing.errors.loaded)
  result.row.errors.all.traces = st.takeFloat(at, result.missing.errors.all.traces)
  result.row.errors.all.unusable = st.takeFloat(at, result.missing.errors.all.unusable)
  for kind in CompKinds:
    result.row.errors.components[kind].nonKilled =
      st.takeFloat(at, result.missing.errors.components[kind].nonKilled)
  result.row.errors.all.faults = st.readFaultErr(at, result.missing.errors.all.faults)
  result.row.errors.all.rmsSum = st.takeFloat(at, result.missing.errors.all.rmsSum)
  result.row.errors.all.rmsCount = st.takeFloat(at, result.missing.errors.all.rmsCount)
  result.row.counts.all.nonKilled = st.takeInt(at, result.missing.counts.all.nonKilled)
  result.row.errors.all.nonKilled = st.takeFloat(at, result.missing.errors.all.nonKilled)
  st.readSnr(at, result.row.counts.all, result.row.errors.all,
    result.missing.counts.all, result.missing.errors.all)
  let parts = db.prepare("SELECT component, traces, unusable, fault_header_dead, " &
    "fault_all_zero, fault_constant, fault_clipped, fault_spiky, fault_dc_offset, " &
    "fault_non_finite, rms_sum, rms_count, error_traces, error_unusable, " &
    "error_header_dead, error_all_zero, error_constant, error_clipped, error_spiky, " &
    "error_dc_offset, error_non_finite, error_rms_sum, error_rms_count, " & SnrColumns & " FROM " &
    partTable(side) & " WHERE " & idColumn(side) & " = ?1")
  parts.bindInt(1, id)
  var seen: array[4, bool]
  while parts.step():
    let comp = parts.columnInt(0)
    if comp < 0 or comp > 3:
      continue
    seen[comp] = true
    let kind = CompKinds[comp]
    var p = 1
    result.row.counts.components[kind].traces =
      parts.takeInt(p, result.missing.parts[kind].counts.traces)
    result.row.counts.components[kind].unusable =
      parts.takeInt(p, result.missing.parts[kind].counts.unusable)
    result.row.counts.components[kind].faults =
      parts.readFaults(p, result.missing.parts[kind].counts.faults)
    result.row.counts.components[kind].rmsSum =
      parts.takeFloat(p, result.missing.parts[kind].counts.rmsSum)
    result.row.counts.components[kind].rmsCount =
      parts.takeInt(p, result.missing.parts[kind].counts.rmsCount)
    result.row.errors.components[kind].traces =
      parts.takeFloat(p, result.missing.parts[kind].errors.traces)
    result.row.errors.components[kind].unusable =
      parts.takeFloat(p, result.missing.parts[kind].errors.unusable)
    result.row.errors.components[kind].faults =
      parts.readFaultErr(p, result.missing.parts[kind].errors.faults)
    result.row.errors.components[kind].rmsSum =
      parts.takeFloat(p, result.missing.parts[kind].errors.rmsSum)
    result.row.errors.components[kind].rmsCount =
      parts.takeFloat(p, result.missing.parts[kind].errors.rmsCount)
    parts.readSnr(p, result.row.counts.components[kind], result.row.errors.components[kind],
      result.missing.parts[kind].counts, result.missing.parts[kind].errors)
  for i, kind in CompKinds:
    if not seen[i]:
      result.missing.parts[kind].counts = missingFields()
      result.missing.parts[kind].errors = missingFields()

proc putInt(st: Statement; at: var int; value: int64; missing: bool) =
  if missing: st.bindNull(at) else: st.bindInt(at, value)
  inc at

proc putFloat(st: Statement; at: var int; value: float64; missing: bool) =
  if missing: st.bindNull(at) else: st.bindFloat(at, value)
  inc at

proc putSnr(st: Statement; at: var int; counts: JobTraceCounts; errors: JobTraceErrors;
    nc, ne: FieldNulls) =
  st.putFloat(at, counts.snrSum, nc.snrSum)
  st.putInt(at, counts.snrCount, nc.snrCount)
  st.putFloat(at, errors.snrSum, ne.snrSum)
  st.putFloat(at, errors.snrCount, ne.snrCount)

proc putFaults(st: Statement; at: var int; faults: array[Finding, int64];
    missing: array[Finding, bool]) =
  for f in Faults:
    st.putInt(at, faults[f], missing[f])

proc putFaultErr(st: Statement; at: var int; faults: array[Finding, float64];
    missing: array[Finding, bool]) =
  for f in Faults:
    st.putFloat(at, faults[f], missing[f])

func measuredOf(missing: RowNulls; action: JobRowAction; share: JobShare): RowNulls =
  ## What stays unmeasured after `action`. A set or an add measures every figure.
  ## A part add measures every figure but `expected`, and `error_expected` only
  ## when the share charges it.
  case action
  of jraKeep:
    result = missing
  of jraSet, jraAdd:
    discard
  of jraAddPart:
    result.counts.expected = missing.counts.expected
    if share.errors.expected == 0.0:
      result.errors.expected = missing.errors.expected

func unchangedFields[T: JobTraceCounts | JobTraceErrors](missing: FieldNulls;
    before, after: T): FieldNulls =
  ## A field stays NULL while the write leaves its figure as it was.
  result.traces = missing.traces and before.traces == after.traces
  result.unusable = missing.unusable and before.unusable == after.unusable
  result.nonKilled = missing.nonKilled and before.nonKilled == after.nonKilled
  result.rmsSum = missing.rmsSum and before.rmsSum == after.rmsSum
  result.rmsCount = missing.rmsCount and before.rmsCount == after.rmsCount
  result.snrSum = missing.snrSum and before.snrSum == after.snrSum
  result.snrCount = missing.snrCount and before.snrCount == after.snrCount
  for f in Faults:
    result.faults[f] = missing.faults[f] and before.faults[f] == after.faults[f]

func unchangedSide[T: JobCountRow | JobRowErrors](missing: SideNulls;
    before, after: T): SideNulls =
  result.expected = missing.expected and before.expected == after.expected
  result.loaded = missing.loaded and before.loaded == after.loaded
  result.all = unchangedFields(missing.all, before.all, after.all)
  for kind in CompKinds:
    result.components[kind] = unchangedFields(missing.components[kind],
      before.components[kind], after.components[kind])

func unchangedNulls(missing: RowNulls; before, after: JobStoredRow): RowNulls =
  ## What stays unmeasured after a charge or a subtract. It measures the figures and
  ## errors it changes; one it changes by 0 keeps its NULL.
  result = missing
  result.counts = unchangedSide(missing.counts, before.counts, after.counts)
  result.errors = unchangedSide(missing.errors, before.errors, after.errors)
  for kind in CompKinds:
    result.parts[kind].counts = unchangedFields(missing.parts[kind].counts,
      before.counts.components[kind], after.counts.components[kind])
    result.parts[kind].errors = unchangedFields(missing.parts[kind].errors,
      before.errors.components[kind], after.errors.components[kind])

func partClear[T: JobTraceCounts | JobTraceErrors](c: T): bool =
  if c.traces != 0 or c.unusable != 0 or c.rmsCount != 0 or c.rmsSum != 0: return false
  if c.snrCount != 0 or c.snrSum != 0: return false
  for f in Faults:
    if c.faults[f] != 0: return false
  result = true

proc writeRow(db: Database; side, id: int64; row: JobStoredRow; missing: RowNulls) =
  let expected = if side == 0: "expected_receivers" else: "expected_sources"
  let loaded = if side == 0: "loaded_receivers" else: "loaded_sources"
  let st = db.prepare("UPDATE " & tableOf(side) & " SET " & expected & "=?1, " &
    loaded & "=?2, traces=?3, unusable=?4, comp_hydrophone=?5, comp_vertical=?6, " &
    "comp_inline=?7, comp_crossline=?8, fault_header_dead=?9, fault_all_zero=?10, " &
    "fault_constant=?11, fault_clipped=?12, fault_spiky=?13, fault_dc_offset=?14, " &
    "fault_non_finite=?15, rms_sum=?16, rms_count=?17, error_expected=?18, " &
    "error_loaded=?19, error_traces=?20, error_unusable=?21, error_hydrophone=?22, " &
    "error_vertical=?23, error_inline=?24, error_crossline=?25, error_header_dead=?26, " &
    "error_all_zero=?27, error_constant=?28, error_clipped=?29, error_spiky=?30, " &
    "error_dc_offset=?31, error_non_finite=?32, error_rms_sum=?33, error_rms_count=?34, " &
    "non_killed=?35, error_non_killed=?36, snr_sum=?37, snr_count=?38, " &
    "error_snr_sum=?39, error_snr_count=?40 WHERE id=?41")
  var at = 1
  st.putInt(at, row.counts.expected, missing.counts.expected)
  st.putInt(at, row.counts.loaded, missing.counts.loaded)
  st.putInt(at, row.counts.all.traces, missing.counts.all.traces)
  st.putInt(at, row.counts.all.unusable, missing.counts.all.unusable)
  for kind in CompKinds:
    st.putInt(at, row.counts.components[kind].nonKilled,
      missing.counts.components[kind].nonKilled)
  st.putFaults(at, row.counts.all.faults, missing.counts.all.faults)
  st.putFloat(at, row.counts.all.rmsSum, missing.counts.all.rmsSum)
  st.putInt(at, row.counts.all.rmsCount, missing.counts.all.rmsCount)
  st.putFloat(at, row.errors.expected, missing.errors.expected)
  st.putFloat(at, row.errors.loaded, missing.errors.loaded)
  st.putFloat(at, row.errors.all.traces, missing.errors.all.traces)
  st.putFloat(at, row.errors.all.unusable, missing.errors.all.unusable)
  for kind in CompKinds:
    st.putFloat(at, row.errors.components[kind].nonKilled,
      missing.errors.components[kind].nonKilled)
  st.putFaultErr(at, row.errors.all.faults, missing.errors.all.faults)
  st.putFloat(at, row.errors.all.rmsSum, missing.errors.all.rmsSum)
  st.putFloat(at, row.errors.all.rmsCount, missing.errors.all.rmsCount)
  st.putInt(at, row.counts.all.nonKilled, missing.counts.all.nonKilled)
  st.putFloat(at, row.errors.all.nonKilled, missing.errors.all.nonKilled)
  st.putSnr(at, row.counts.all, row.errors.all, missing.counts.all, missing.errors.all)
  st.bindInt(at, id)
  discard st.step()
  let del = db.prepare("DELETE FROM " & partTable(side) & " WHERE " & idColumn(side) &
    " = ?1")
  del.bindInt(1, id)
  discard del.step()
  let ins = db.prepare("INSERT INTO " & partTable(side) & "(" & idColumn(side) &
    ", component, traces, unusable, fault_header_dead, fault_all_zero, fault_constant, " &
    "fault_clipped, fault_spiky, fault_dc_offset, fault_non_finite, rms_sum, rms_count, " &
    "error_traces, error_unusable, error_header_dead, error_all_zero, error_constant, " &
    "error_clipped, error_spiky, error_dc_offset, error_non_finite, error_rms_sum, " &
    "error_rms_count, " & SnrColumns & ") VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12," &
    "?13,?14,?15,?16,?17,?18,?19,?20,?21,?22,?23,?24,?25,?26,?27,?28)")
  for i, kind in CompKinds:
    let c = row.counts.components[kind]
    let e = row.errors.components[kind]
    if partClear(c) and partClear(e):
      continue
    let nc = missing.parts[kind].counts
    let ne = missing.parts[kind].errors
    ins.reset()
    var p = 1
    ins.bindInt(p, id); inc p
    ins.bindInt(p, int64(i)); inc p
    ins.putInt(p, c.traces, nc.traces)
    ins.putInt(p, c.unusable, nc.unusable)
    ins.putFaults(p, c.faults, nc.faults)
    ins.putFloat(p, c.rmsSum, nc.rmsSum)
    ins.putInt(p, c.rmsCount, nc.rmsCount)
    ins.putFloat(p, e.traces, ne.traces)
    ins.putFloat(p, e.unusable, ne.unusable)
    ins.putFaultErr(p, e.faults, ne.faults)
    ins.putFloat(p, e.rmsSum, ne.rmsSum)
    ins.putFloat(p, e.rmsCount, ne.rmsCount)
    ins.putSnr(p, c, e, nc, ne)
    discard ins.step()

proc flagOf(db: Database; side, id: int64; column: string): int64 =
  let st = db.prepare("SELECT " & column & " FROM " & tableOf(side) & " WHERE id = ?1")
  st.bindInt(1, id)
  if st.step():
    result = st.nOr0(0)

proc setFlag(db: Database; side, id: int64; column: string; value: int64) =
  let st = db.prepare("UPDATE " & tableOf(side) & " SET " & column & " = ?1 WHERE id = ?2")
  st.bindInt(1, value)
  st.bindInt(2, id)
  discard st.step()

proc setContent(db: Database; side, id, content: int64) =
  let st = db.prepare("UPDATE " & tableOf(side) & " SET content_id = ?1 WHERE id = ?2")
  if content == 0: st.bindNull(1) else: st.bindInt(1, content)
  st.bindInt(2, id)
  discard st.step()

proc replaceLinks(db: Database; side, owner, content, rev: int64) =
  let del = db.prepare("DELETE FROM job_owner_file WHERE side = ?1 AND owner_id = ?2")
  del.bindInt(1, side)
  del.bindInt(2, owner)
  discard del.step()
  let ins = db.prepare("INSERT INTO job_owner_file(side, owner_id, content_id, " &
    "contribution_rev) VALUES(?1, ?2, ?3, ?4)")
  ins.bindInt(1, side)
  ins.bindInt(2, owner)
  ins.bindInt(3, content)
  ins.bindInt(4, rev)
  discard ins.step()

proc addLink(db: Database; side, owner, content, rev: int64) =
  let st = db.prepare("INSERT INTO job_owner_file(side, owner_id, content_id, " &
    "contribution_rev) VALUES(?1, ?2, ?3, ?4) ON CONFLICT(side, owner_id, content_id) " &
    "DO UPDATE SET contribution_rev = excluded.contribution_rev")
  st.bindInt(1, side)
  st.bindInt(2, owner)
  st.bindInt(3, content)
  st.bindInt(4, rev)
  discard st.step()

proc dropLink(db: Database; side, owner, content: int64) =
  let st = db.prepare("DELETE FROM job_owner_file WHERE side = ?1 AND owner_id = ?2 " &
    "AND content_id = ?3")
  st.bindInt(1, side)
  st.bindInt(2, owner)
  st.bindInt(3, content)
  discard st.step()

proc markReached(db: Database; token: int64; side, owner: int64) =
  let st = db.prepare("INSERT OR IGNORE INTO job_reached(token, side, owner_id) " &
    "VALUES(?1, ?2, ?3)")
  st.bindInt(1, token)
  st.bindInt(2, side)
  st.bindInt(3, owner)
  discard st.step()

proc isReached(db: Database; token: int64; side, owner: int64): bool =
  let st = db.prepare("SELECT 1 FROM job_reached WHERE token = ?1 AND side = ?2 AND " &
    "owner_id = ?3")
  st.bindInt(1, token)
  st.bindInt(2, side)
  st.bindInt(3, owner)
  st.step()

proc pruneReached(db: Database; token: int64; others: bool) =
  ## Drops the reached keys of every selection but `token` (`others`), or of
  ## `token` itself: they last only through their selection.
  let st = db.prepare("DELETE FROM job_reached WHERE token " & (if others: "<>" else: "=") &
    " ?1")
  st.bindInt(1, token)
  discard st.step()

proc appliedContent(db: Database; token: int64; ordinal: int): tuple[found: bool;
    content, revision: int64] =
  let st = db.prepare("SELECT content_id, revision FROM job_applied WHERE token = ?1 " &
    "AND ordinal = ?2")
  st.bindInt(1, token)
  st.bindInt(2, int64(ordinal))
  if st.step():
    result = (true, st.columnInt(0), st.columnInt(1))

proc recordApplied(db: Database; token: int64; ordinal: int; content, rev: int64) =
  let st = db.prepare("INSERT INTO job_applied(token, ordinal, content_id, revision) " &
    "VALUES(?1, ?2, ?3, ?4)")
  st.bindInt(1, token)
  st.bindInt(2, int64(ordinal))
  st.bindInt(3, content)
  st.bindInt(4, rev)
  discard st.step()

proc earlierOf(db: Database; token: int64; adding: seq[ContentId];
    file: ContentId): seq[ContentId] =
  var committed = initHashSet[int64]()
  let st = db.prepare("SELECT content_id FROM job_applied WHERE token = ?1")
  st.bindInt(1, token)
  while st.step():
    committed.incl st.columnInt(0)
  for id in adding:
    if id != file and int64(id) in committed:
      result.add id

proc addingOf(file: JobFileCommit; row: JobKeyedRow): seq[ContentId] =
  for a in file.adding:
    let same =
      if file.kind == jgkShot: a.shot == row.shot
      else: a.line == row.line and a.point == row.point
    if same and a.files.len > 0:
      return a.files
  @[file.content]

type BinLines = object
  ## How a bin index of a stored grid becomes its inline and crossline numbers.
  firstInline, firstCrossline: int64
  crosslines: int

proc linesOf(db: Database; grid: int64): BinLines =
  let st = db.prepare("SELECT first_inline, first_crossline, crosslines FROM job_grid " &
    "WHERE id = ?1")
  st.bindInt(1, grid)
  if st.step():
    result = BinLines(firstInline: int64(round(st.columnFloat(0))),
      firstCrossline: int64(round(st.columnFloat(1))), crosslines: int(st.columnInt(2)))

proc putBins(db: Database; grid: int64; changes: Table[int, JobBinChange]) =
  ## Adds `changes` (bin index -> fold) to `grid`'s bins, keyed by the line numbers the
  ## grid row gives (its first inline and crossline, one number a bin), as the map reads them.
  if grid <= 0 or changes.len == 0:
    return
  let lines = db.linesOf(grid)
  let across = lines.crosslines
  if across <= 0:
    return
  let st = db.prepare("INSERT INTO job_bin(grid_id, inline, crossline, fold, " &
    "error_fold, balance) VALUES(?1, ?2, ?3, ?4, ?5, 0) ON CONFLICT(grid_id, inline, " &
    "crossline) DO UPDATE SET fold = fold + excluded.fold, error_fold = error_fold + " &
    "excluded.error_fold")
  for bin, change in changes:
    if bin < 0:
      continue
    st.reset()
    st.bindInt(1, grid)
    st.bindInt(2, lines.firstInline + int64(bin div across))
    st.bindInt(3, lines.firstCrossline + int64(bin mod across))
    st.bindInt(4, change.fold)
    st.bindFloat(5, change.error)
    discard st.step()

proc merge(into: var Table[int, JobBinChange]; change: Table[int, JobBinChange]) =
  for bin, c in change:
    var sum = into.getOrDefault(bin)
    sum.fold += c.fold
    sum.error += c.error
    if sum.fold == 0 and sum.error == 0:
      into.del bin
    else:
      into[bin] = sum

proc clearBins(db: Database; grid: int64) =
  let st = db.prepare("DELETE FROM job_bin WHERE grid_id = ?1")
  st.bindInt(1, grid)
  discard st.step()

proc selectionRev(db: Database): int64 =
  let st = db.prepare("SELECT count_revision FROM job_meta WHERE id = 1")
  if st.step():
    result = st.columnInt(0)

proc lastOrdinal(db: Database; token: int64): tuple[has: bool; ordinal: int] =
  let st = db.prepare("SELECT selection_token, selection_file FROM job_meta WHERE id = 1")
  if st.step() and not st.columnIsNull(0) and st.columnInt(0) == token and
      not st.columnIsNull(1):
    result = (true, int(st.columnInt(1)))

func kindName(kind: JobGatherKind): string =
  if kind == jgkShot: "shot" else: "receiver"

proc jobGeneration(db: Database): int64 =
  ## The generation Clear advances. A commit read at another one is rejected.
  let st = db.prepare("SELECT generation FROM job_meta WHERE id = 1")
  if st.step():
    result = st.columnInt(0)

proc heldInputs(db: Database): tuple[kind: string; shotRevision: int64] =
  ## The gather kind the project counts ("" before the first commit) and the shot
  ## table's revision.
  let st = db.prepare("SELECT gather_kind, shot_revision FROM job_meta WHERE id = 1")
  if st.step():
    let kind = if st.columnIsNull(0): "" else: st.columnText(0)
    result = (kind, st.columnInt(1))

proc bumpRevision(db: Database): int64 =
  result = db.selectionRev + 1
  let st = db.prepare("UPDATE job_meta SET count_revision = ?1 WHERE id = 1")
  st.bindInt(1, result)
  discard st.step()

proc writeMeta(db: Database; file: JobFileCommit; rev: int64) =
  let kind = kindName(file.kind)
  let done = if file.ordinal + 1 >= file.files: 1 else: 0
  let st = db.prepare("UPDATE job_meta SET gather_kind = ?1, counts_started = 1, " &
    "count_revision = ?2, selection_token = ?3, selection_file = ?4, " &
    "selection_files = ?5, selection_complete = ?6, grid_id = CASE WHEN ?7 = 0 THEN " &
    "grid_id ELSE ?7 END WHERE id = 1")
  st.bindText(1, kind)
  st.bindInt(2, rev)
  st.bindInt(3, file.token)
  st.bindInt(4, int64(file.ordinal))
  st.bindInt(5, int64(file.files))
  st.bindInt(6, int64(done))
  st.bindInt(7, file.grid)
  discard st.step()

proc charge(stored: var JobStoredRow; incoming: JobCountRow) =
  stored.errors.expected += abs(incoming.expected.float64)
  stored.errors.loaded += abs(incoming.loaded.float64)
  proc one(err: var JobTraceErrors; c: JobTraceCounts) =
    err.traces += abs(c.traces.float64)
    err.unusable += abs(c.unusable.float64)
    err.nonKilled += abs(c.nonKilled.float64)
    for f in Faults:
      err.faults[f] += abs(c.faults[f].float64)
    err.rmsSum += abs(c.rmsSum)
    err.rmsCount += abs(c.rmsCount.float64)
    err.snrSum += abs(c.snrSum)
    err.snrCount += abs(c.snrCount.float64)
  one(stored.errors.all, incoming.all)
  for kind in CompKinds:
    one(stored.errors.components[kind], incoming.components[kind])

proc negated(row: JobCountRow): JobCountRow =
  result = row
  result.expected = -row.expected
  result.loaded = -row.loaded
  proc one(c: var JobTraceCounts) =
    c.traces = -c.traces
    c.unusable = -c.unusable
    c.nonKilled = -c.nonKilled
    for f in Faults:
      c.faults[f] = -c.faults[f]
    c.rmsSum = -c.rmsSum
    c.rmsCount = -c.rmsCount
    c.snrSum = -c.snrSum
    c.snrCount = -c.snrCount
  one(result.all)
  for kind in CompKinds:
    one(result.components[kind])

proc subtractOf(stored: JobStoredRow; incoming: JobCountRow): JobStoredRow =
  applied(stored, rowChange(stored, jraAdd, negated(incoming)))

type OwnerStep = object
  ## What one owner of a file decided: its row (`id` 0: not in the job) and the
  ## row as it was before the file.
  id: int64
  decision: JobDecision
  before: JobStoredRow

func stepOf(steps: openArray[OwnerStep]; owner: int): OwnerStep =
  ## The step of the owner a destination row or bin names; a file with no owner
  ## has none, and a row of it follows nothing.
  let k = max(owner, 0)
  if k < steps.len: steps[k] else: OwnerStep()

proc storedGridId(db: Database): int64 =
  let st = db.prepare("SELECT grid_id FROM job_meta WHERE id = 1")
  if st.step() and not st.columnIsNull(0): result = st.columnInt(0)

proc insertGrid(db: Database; spec: JobGridSpec): int64 =
  let st = db.prepare("INSERT INTO job_grid(projection, x0, y0, azimuth_deg, " &
    "bin_along, bin_across, first_inline, first_crossline, inlines, crosslines, " &
    "made_at) VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)")
  st.bindText(1, spec.projection)
  st.bindFloat(2, spec.x0)
  st.bindFloat(3, spec.y0)
  st.bindFloat(4, spec.azimuthDeg)
  st.bindFloat(5, spec.binAlong)
  st.bindFloat(6, spec.binAcross)
  st.bindFloat(7, spec.firstInline)
  st.bindFloat(8, spec.firstCrossline)
  st.bindInt(9, int64(spec.inlines))
  st.bindInt(10, int64(spec.crosslines))
  st.bindInt(11, if spec.madeAt == 0: 1 else: spec.madeAt)
  discard st.step()
  db.lastInsertRowId

proc ensureGrid(db: Database; file: var JobFileCommit) =
  ## The bins of a file need the grid they were counted on. A stored grid is reused.
  ## The first file that brings a spec stores it and later files of the add use that id.
  if file.grid > 0: return
  let stored = db.storedGridId()
  if stored > 0:
    file.grid = stored
    return
  if file.gridSpec.on and file.gridSpec.binAlong > 0 and file.gridSpec.binAcross > 0 and
      file.gridSpec.inlines > 0 and file.gridSpec.crosslines > 0:
    file.grid = db.insertGrid(file.gridSpec)

proc commitInside(db: Database; given: JobFileCommit): JobFileResult =
  var file = given
  db.ensureGrid(file)
  let prior = db.appliedContent(file.token, file.ordinal)
  if prior.found:
    if prior.content == int64(file.content):
      return JobFileResult(status: jfsApplied, revision: db.selectionRev, again: true)
    return JobFileResult(status: jfsRejected, why: "a selection step holds another file",
      revision: db.selectionRev)
  let last = db.lastOrdinal(file.token)
  if last.has:
    if file.ordinal != last.ordinal + 1:
      return JobFileResult(status: jfsRejected, why: "a selection skipped a file",
        revision: db.selectionRev)
  elif file.ordinal != 0:
    return JobFileResult(status: jfsRejected, why: "a selection starts at its first file",
      revision: db.selectionRev)
  else:
    db.pruneReached(file.token, others = true)
  let held = db.heldInputs
  if held.kind.len > 0 and held.kind != kindName(file.kind):
    return JobFileResult(status: jfsRejected, why: "the project counts " & held.kind &
      " gathers", revision: db.selectionRev)
  if held.shotRevision != file.shotRevision:
    return JobFileResult(status: jfsRejected, why: "the shot table changed since the " &
      "file was read", revision: db.selectionRev)
  if db.jobGeneration != file.generation:
    return JobFileResult(status: jfsRejected, why: "the job counts were cleared since " &
      "the file was read", revision: db.selectionRev)
  let rev = db.selectionRev + 1
  let side = sideOf(file.kind)
  let destSide = otherSide(file.kind)
  var steps = newSeq[OwnerStep](file.owners.len)
  for k, row in file.owners:
    let id = db.ownerId(side, row)
    if id == 0:
      continue
    let storedIds = db.storedFiles(side, id)
    let adding = addingOf(file, row)
    let earlier = db.earlierOf(file.token, adding, file.content)
    var decision = decide(file.kind, file.switches, storedIds, adding, file.content,
      earlier, file.freshFold)
    if file.kind == jgkShot and db.flagOf(side, id, "valid") == 0:
      # Even an empty call would reset its receiver under Overwrite.
      # Voiding a credited shot already took off expected and the known loaded share.
      # Traces, RMS, faults and component parts that cannot be split stay with their errors.
      decision.destinations = false
      decision.fold = jfaSkip
    let read = db.readRow(side, id)
    steps[k] = OwnerStep(id: id, decision: decision, before: read.row)
    if decision.owner != jraKeep:
      let written = applied(read.row, rowChange(read.row, decision.owner, row.counts))
      db.writeRow(side, id, written, measuredOf(read.missing, decision.owner, JobShare()))
      db.setFlag(side, id, "owned", 1)
      db.setContent(side, id, int64(file.content))
      db.setFlag(side, id, "contribution_rev", rev)
      if decision.owner == jraSet:
        db.setFlag(side, id, "reset_rev", rev)
        db.setFlag(side, id, "mixed_append", 0)
        db.replaceLinks(side, id, int64(file.content), rev)
      else:
        let ownedSwitch = ownerSwitch(file.kind, file.switches)
        if ownedSwitch == jswAppend and storedIds.len > 0 and file.content notin storedIds:
          db.setFlag(side, id, "mixed_append", 1)
        db.addLink(side, id, int64(file.content), rev)
    db.markReached(file.token, side, id)
  if file.failAfter == 1:
    raise newException(StoreError, "injected failure after the owner side")
  let destSwitch = destinationSwitch(file.kind, file.switches)
  # Each owner's calls, in file order: its old share is spread over them.
  var oldBins = newSeq[seq[int]](steps.len)
  var position = newSeq[int](file.destinations.len)
  for i, row in file.destinations:
    let k = max(row.owner, 0)
    if k < steps.len:
      position[i] = oldBins[k].len
      oldBins[k].add row.bin
  for i, row in file.destinations:
    let step = steps.stepOf(row.owner)
    # A row follows the decision of the owner that calls it: one that skips the
    # file credits nothing here.
    if step.id == 0 or not step.decision.destinations:
      continue
    let id = db.ownerId(destSide, row)
    if id == 0:
      continue
    let seen = db.isReached(file.token, destSide, id)
    let action = destinationAction(destSwitch, true, seen, step.decision.called)
    if action == jraKeep:
      continue
    let read = db.readRow(destSide, id)
    var share = JobShare()
    if step.decision.debit and action in {jraAdd, jraAddPart}:
      share = oldShare(step.before, oldBins[max(row.owner, 0)].len, position[i])
    db.writeRow(destSide, id, applied(read.row, rowChange(read.row, action, row.counts, share)),
      measuredOf(read.missing, action, share))
    if action == jraSet:
      db.setFlag(destSide, id, "reset_rev", rev)
    db.markReached(file.token, destSide, id)
  if file.freshFold and file.ordinal == 0 and file.grid > 0:
    db.clearBins(file.grid)
  var incoming = newSeq[Table[int, int64]](steps.len)
  for b in file.bins:
    let k = max(b.owner, 0)
    if k < steps.len:
      incoming[k][b.bin] = incoming[k].getOrDefault(b.bin) + b.fold
  var bins = initTable[int, JobBinChange]()
  for k, step in steps:
    if step.id != 0 and step.decision.fold != jfaSkip:
      # An overwrite of the other side resets its rows, not the bins: a replaced
      # owner's old bins come off whatever the switches.
      bins.merge foldChange(step.decision.fold, incoming[k], step.before, oldBins[k])
  db.putBins(file.grid, bins)
  db.writeMeta(file, rev)
  db.recordApplied(file.token, file.ordinal, int64(file.content), rev)
  if file.ordinal + 1 >= file.files:
    db.pruneReached(file.token, others = false)
  JobFileResult(status: jfsApplied, revision: rev)

proc commitJobFile*(db: Database; file: JobFileCommit): JobFileResult =
  ## Commits `file` in one transaction, including the signed SNR sum, measured
  ## count and their errors per row and component. A failure after the owner side and before
  ## the fold leaves nothing. The same token, step and content sent again does not
  ## count twice. A void shot's file can update its own row and file links
  ## but leaves receiver rows and fold unchanged under both Append and Overwrite.
  ## A file of the other gather kind than the project counts, or read
  ## against another revision of the shot table, or read at another generation of
  ## the job counts, is rejected. Not called from inside a transaction.
  doAssert not db.inTransaction, "commitJobFile: already in a transaction"
  let why = jobFileProblem(file)
  if why.len > 0:
    return JobFileResult(status: jfsRejected, why: why)
  db.transaction:
    result = db.commitInside(file)

type OwnerLink = object
  side, owner, rev: int64

proc linksOf(db: Database; content: int64): seq[OwnerLink] =
  let st = db.prepare("SELECT side, owner_id, contribution_rev FROM job_owner_file " &
    "WHERE content_id = ?1")
  st.bindInt(1, content)
  while st.step():
    result.add OwnerLink(side: st.columnInt(0), owner: st.columnInt(1),
      rev: st.nOr0(2))

proc attributed(db: Database; content, side, owner: int64): tuple[yes: bool; rev: int64] =
  let st = db.prepare("SELECT contribution_rev FROM job_owner_file WHERE content_id = ?1 " &
    "AND side = ?2 AND owner_id = ?3")
  st.bindInt(1, content)
  st.bindInt(2, side)
  st.bindInt(3, owner)
  if st.step():
    (true, st.nOr0(0))
  else:
    (false, 0)

proc partIncoming(incoming: JobCountRow; others: int): JobCountRow =
  result = incoming
  if others > 0:
    result.expected = 0

type RemoveStep = object
  ## What a remove did to one owner of the file: `taken` when the file was
  ## attributed to it, with the files it keeps besides, whether it was a mixed
  ## append and the revision the file was counted at.
  taken, mixed: bool
  kept: int
  rev: int64

func stepOf(steps: openArray[RemoveStep]; owner: int): RemoveStep =
  let k = max(owner, 0)
  if k < steps.len: steps[k] else: RemoveStep()

proc removeInside(db: Database; file: JobRemoveFile; grid: int64): JobFileResult =
  let links = db.linksOf(int64(file.content))
  if links.len == 0:
    return JobFileResult(status: jfsUnknown, why: "the file's bytes are not a counted file")
  let ownerSide = int(links[0].side)
  var debited = false
  var steps = newSeq[RemoveStep](file.owners.len)
  for k, row in file.owners:
    let id = db.ownerId(ownerSide, row)
    if id == 0:
      continue
    let link = db.attributed(int64(file.content), ownerSide, id)
    if not link.yes:
      continue
    debited = true
    let read = db.readRow(ownerSide, id)
    let mixed = db.flagOf(ownerSide, id, "mixed_append") == 1
    let others = db.storedFiles(ownerSide, id).len - 1
    steps[k] = RemoveStep(taken: true, mixed: mixed, kept: others, rev: link.rev)
    if mixed:
      var charged = read.row
      charge(charged, row.counts)
      db.writeRow(ownerSide, id, charged, unchangedNulls(read.missing, read.row, charged))
    else:
      let incoming = partIncoming(row.counts, others)
      let after = subtractOf(read.row, incoming)
      db.writeRow(ownerSide, id, after, unchangedNulls(read.missing, read.row, after))
    db.dropLink(ownerSide, id, int64(file.content))
    if others <= 0:
      db.setFlag(ownerSide, id, "owned", 0)
      db.setContent(ownerSide, id, 0)
    else:
      let left = db.storedFiles(ownerSide, id)
      if left.len > 0:
        db.setContent(ownerSide, id, int64(left[0]))
  if not debited:
    return JobFileResult(status: jfsApplied, revision: db.selectionRev)
  let destSide = 1 - ownerSide
  for row in file.destinations:
    # Only the calls of an owner the file is still attributed to come off: another
    # file that replaced an owner since took this one's share off its calls then.
    let step = steps.stepOf(row.owner)
    if not step.taken:
      continue
    let id = db.ownerId(destSide, row)
    if id == 0:
      continue
    let reset = db.flagOf(destSide, id, "reset_rev")
    let read = db.readRow(destSide, id)
    # While the owner keeps another part, the called pairs stay with it.
    let part = partIncoming(row.counts, step.kept)
    if reset > step.rev or step.mixed:
      var dest = read.row
      charge(dest, part)
      db.writeRow(destSide, id, dest, unchangedNulls(read.missing, read.row, dest))
    else:
      let after = subtractOf(read.row, part)
      db.writeRow(destSide, id, after, unchangedNulls(read.missing, read.row, after))
  if grid > 0:
    var incoming = initTable[int, int64]()
    for b in file.bins:
      if steps.stepOf(b.owner).taken:
        incoming[b.bin] = incoming.getOrDefault(b.bin) - b.fold
    db.putBins(grid, foldChange(jfaAdd, incoming))
  JobFileResult(status: jfsApplied, revision: db.bumpRevision)

proc removeJobFiles*(db: Database; group: JobFileRemove): seq[JobFileResult] =
  ## Takes each file of `group` off in its own transaction. A mixed append or
  ## a later destination reset charges the magnitude of the file's SNR figures
  ## to the corresponding errors. Only owners
  ## `job_owner_file` attributes the file to are debited, and a file that debits
  ## one moves the count revision. An unreadable file and
  ## bytes that are not a counted file change nothing. Not called from inside a
  ## transaction.
  doAssert not db.inTransaction, "removeJobFiles: already in a transaction"
  for file in group.files:
    if not file.readable:
      result.add JobFileResult(status: jfsUnreadable, why: "the file could not be read")
      continue
    if int64(file.content) == 0:
      result.add JobFileResult(status: jfsRejected, why: "a file has no content")
      continue
    var one: JobFileResult
    db.transaction:
      one = db.removeInside(file, group.grid)
    result.add one

type
  JobCountClear* = object
    ## One clear of the project's job counts. `setKind` writes `kind` in the same
    ## transaction (a confirmed kind change); otherwise the kind is left. `failAfter`
    ## 1 raises after that write and before the commit, so a test sees the rollback.
    setKind*: bool
    kind*: JobGatherKind
    failAfter*: int

  JobClearResult* = object
    ## What a clear came to: the generation and count revision it advanced to, and
    ## the gather kind left in the project ("" when none).
    generation*: int64
    revision*: int64
    kind*: string

const
  SourceZero = "UPDATE job_source SET template_receivers = NULL, " &
    "expected_receivers = NULL, loaded_receivers = NULL, traces = NULL, " &
    "unusable = NULL, non_killed = NULL, comp_hydrophone = NULL, " &
    "comp_vertical = NULL, comp_inline = NULL, comp_crossline = NULL, " &
    "fault_header_dead = NULL, fault_all_zero = NULL, fault_constant = NULL, " &
    "fault_clipped = NULL, fault_spiky = NULL, fault_dc_offset = NULL, " &
    "fault_non_finite = NULL, rms_sum = NULL, rms_count = NULL, " &
    "snr_sum = NULL, snr_count = NULL, error_snr_sum = NULL, error_snr_count = NULL, " &
    ResetOwnershipSql & ", error_template = NULL, error_expected = NULL, " &
    "error_loaded = NULL, error_traces = NULL, error_unusable = NULL, " &
    "error_non_killed = NULL, error_hydrophone = NULL, error_vertical = NULL, " &
    "error_inline = NULL, error_crossline = NULL, error_header_dead = NULL, " &
    "error_all_zero = NULL, error_constant = NULL, error_clipped = NULL, " &
    "error_spiky = NULL, error_dc_offset = NULL, error_non_finite = NULL, " &
    "error_rms_sum = NULL, error_rms_count = NULL"
  ReceiverZero = "UPDATE job_receiver SET template_sources = NULL, " &
    "loaded_sources = NULL, expected_sources = NULL, traces = NULL, " &
    "unusable = NULL, non_killed = NULL, comp_hydrophone = NULL, " &
    "comp_vertical = NULL, comp_inline = NULL, comp_crossline = NULL, " &
    "fault_header_dead = NULL, fault_all_zero = NULL, fault_constant = NULL, " &
    "fault_clipped = NULL, fault_spiky = NULL, fault_dc_offset = NULL, " &
    "fault_non_finite = NULL, rms_sum = NULL, rms_count = NULL, " &
    "snr_sum = NULL, snr_count = NULL, error_snr_sum = NULL, error_snr_count = NULL, " &
    ResetOwnershipSql & ", error_template = NULL, error_loaded = NULL, " &
    "error_expected = NULL, error_traces = NULL, error_unusable = NULL, " &
    "error_rms_sum = NULL, error_rms_count = NULL, error_non_killed = NULL, " &
    "error_header_dead = NULL, error_all_zero = NULL, error_constant = NULL, " &
    "error_clipped = NULL, error_spiky = NULL, error_dc_offset = NULL, " &
    "error_non_finite = NULL, error_hydrophone = NULL, error_vertical = NULL, " &
    "error_inline = NULL, error_crossline = NULL"

proc clearInside(db: Database; clear: JobCountClear): JobClearResult =
  db.exec SourceZero
  db.exec ReceiverZero
  db.exec "DELETE FROM job_source_part"
  db.exec "DELETE FROM job_receiver_part"
  db.exec "DELETE FROM job_owner_file"
  db.exec "DELETE FROM job_reached"
  db.exec "DELETE FROM job_applied"
  db.exec "DELETE FROM job_bin"
  if clear.setKind:
    let st = db.prepare("UPDATE job_meta SET counts_started = 0, " &
      "count_revision = count_revision + 1, generation = generation + 1, " &
      "selection_token = NULL, selection_file = NULL, selection_files = 0, " &
      "selection_complete = 0, gather_kind = ?1 WHERE id = 1")
    st.bindText(1, kindName(clear.kind))
    discard st.step()
  else:
    db.exec "UPDATE job_meta SET counts_started = 0, count_revision = " &
      "count_revision + 1, generation = generation + 1, selection_token = NULL, " &
      "selection_file = NULL, selection_files = 0, selection_complete = 0 WHERE id = 1"
  if clear.failAfter == 1:
    raise newException(StoreError, "injected failure during the kind change")
  let st = db.prepare("SELECT generation, count_revision, gather_kind FROM job_meta " &
    "WHERE id = 1")
  doAssert st.step(), "job_meta has no row"
  result.generation = st.columnInt(0)
  result.revision = st.columnInt(1)
  if not st.columnIsNull(2):
    result.kind = st.columnText(2)

proc clearJobCounts*(db: Database; clear: JobCountClear): JobClearResult =
  ## Resets stored counts, planned totals, RMS, SNR and their field errors to NULL,
  ## and empties the owned links, the reached keys, the applied steps and the fold
  ## bins, in one transaction. Survey stations, the shot log's rows, text and
  ## validity, and the preplots stay. Counts are unstarted and the generation and
  ## the count revision advance, so a writer that read the old generation is
  ## rejected. With `setKind`, the gather kind becomes `kind` in that same
  ## transaction. A failure before the commit, `failAfter` included, leaves the
  ## counts and the kind as they were. Not called from inside a transaction.
  doAssert not db.inTransaction, "clearJobCounts: already in a transaction"
  db.transaction:
    result = db.clearInside(clear)
