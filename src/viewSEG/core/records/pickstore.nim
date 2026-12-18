## First-break judgements and overrides on a file's own time axis.
## A mark belongs to one content, trace and source. An automatic pick is
## recorded only as evidence for a mark. Times do not include edit shifts.

import std/[algorithm, math, options, strutils, tables]
import ../store/db
import ./queries

type
  PickSource* = enum ## Who made a mark, stored as text.
    psUser = "user"
    psAgent = "agent"

  PickVerdict* = enum ## A judgement can be inconclusive or absent.
    pvNone = "none"
    pvGood = "good"
    pvBad = "bad"
    pvCannotJudge = "cannot judge"

  PickMark* = object                        ## One source's mark on a trace of this content.
    trace*: int64                           ## Zero-based ordinal in the file.
    source*: PickSource
    pickMs*: Option[float64]                ## Override in ms, absent for a verdict alone.
    verdict*: PickVerdict
    reason*: string                         ## The evidence and limits used to judge the pick.
    snr*: Option[float64]                   ## Signal-to-noise ratio when available.
    residualMs*: Option[float64]            ## Pick minus model, in ms.
    polarity*: int64                        ## First motion as evidence only, -1 or 1, unknown 0.
    algorithmMs*, modelMs*: Option[float64] ## Times judged against, in ms.
    basis*: uint64                          ## Hash of the picker inputs at the time of judgement.
    madeAt*: int64                          ## Unix nanoseconds.

  PickKey = object
    trace: int64
    source: PickSource

  SessionPicks* = object ## A project's marks while its database is unavailable.
    byContent: Table[int64, Table[PickKey, PickMark]]

func finite(value: Option[float64]): bool {.inline.} =
  value.get(0.0).classify in {fcNormal, fcSubnormal, fcZero, fcNegZero}

proc checkMark(id: ContentId; m: PickMark; traces = 0'i64) =
  if int64(id) <= 0 or m.trace < 0 or (traces > 0 and m.trace >= traces) or
      (m.pickMs.isNone and m.verdict == pvNone) or
      ((m.source == psAgent or m.verdict != pvNone) and m.reason.isEmptyOrWhitespace) or
      m.polarity notin -1..1 or not (m.pickMs.finite and m.snr.finite and
      m.residualMs.finite and m.algorithmMs.finite and m.modelMs.finite):
    raise newException(ValueError, "invalid pick mark for content " & $id & ", trace " & $m.trace)

proc bindNumber(st: Statement; i: int; value: Option[float64]) =
  if value.isSome: st.bindFloat(i, value.get)
  else: st.bindNull(i)

proc number(st: Statement; i: int): Option[float64] =
  if st.columnIsNull(i): none(float64) else: some(st.columnFloat(i))

proc writePicks*(db: Database; id: ContentId; marks: seq[PickMark]) =
  ## Replaces only the supplied trace/source pairs, in order, in one transaction.
  ## Each row needs a pick or verdict. Verdicts and agent picks require a reason.
  ## Numbers must be finite and the trace must be in range when the count is known.
  ## Raises ValueError for invalid marks and StoreError for a missing content.
  db.writing(ch):
    let content = db.prepare("""UPDATE content SET changed_seq=?2 WHERE id=?1
      RETURNING coalesce(traces, 0)""")
    content.bindInt(1, int64(id))
    content.bindInt(2, ch.value)
    if not content.step():
      raise newException(StoreError, "missing content " & $id & " for pick marks")
    let traces = content.columnInt(0)
    discard content.step()
    let st = db.prepare("""INSERT OR REPLACE INTO pick_mark
      (content_id, trace, source, pick_ms, verdict, reason, snr, residual_ms, polarity,
       algorithm_ms, model_ms, basis, made_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)""")
    for m in marks:
      checkMark(id, m, traces)
      st.reset()
      st.bindInt(1, int64(id))
      st.bindInt(2, m.trace)
      st.bindText(3, $m.source)
      st.bindNumber(4, m.pickMs)
      st.bindText(5, $m.verdict)
      st.bindText(6, m.reason)
      st.bindNumber(7, m.snr)
      st.bindNumber(8, m.residualMs)
      st.bindInt(9, m.polarity)
      st.bindNumber(10, m.algorithmMs)
      st.bindNumber(11, m.modelMs)
      st.bindInt(12, cast[int64](m.basis))
      st.bindInt(13, m.madeAt)
      discard st.step()

proc readPicks*(db: Database; id: ContentId): seq[PickMark] =
  ## Reads marks in file order, user before agent. Invalid rows raise ValueError.
  let st = db.prepare("""SELECT trace, source, pick_ms, verdict, reason, snr, residual_ms,
    polarity, algorithm_ms, model_ms, basis, made_at, coalesce(c.traces, 0)
    FROM pick_mark p JOIN content c ON c.id=p.content_id
    WHERE content_id=? ORDER BY trace, source DESC""")
  st.bindInt(1, int64(id))
  result = @[]
  while st.step():
    let m = PickMark(trace: st.columnInt(0), source: parseEnum[PickSource](st.columnText(1)),
      pickMs: st.number(2), verdict: parseEnum[PickVerdict](st.columnText(3)),
      reason: st.columnText(4), snr: st.number(5), residualMs: st.number(6),
      polarity: st.columnInt(7), algorithmMs: st.number(8), modelMs: st.number(9),
      basis: cast[uint64](st.columnInt(10)), madeAt: st.columnInt(11))
    checkMark(id, m, st.columnInt(12))
    result.add m

proc writePicks*(picks: var SessionPicks; id: ContentId; marks: seq[PickMark]) =
  ## Keeps a batch until close. Invalid marks raise ValueError before any change.
  for m in marks:
    checkMark(id, m)
  for m in marks:
    picks.byContent.mgetOrPut(int64(id), default(Table[PickKey, PickMark]))[
      PickKey(trace: m.trace, source: m.source)] = m

proc readPicks*(picks: SessionPicks; id: ContentId): seq[PickMark] =
  ## The marks kept in memory for this content, in the same order as a database read.
  result = @[]
  for m in picks.byContent.getOrDefault(int64(id)).values:
    result.add m
  result.sort(proc(a, b: PickMark): int = cmp((a.trace, a.source), (b.trace, b.source)))
