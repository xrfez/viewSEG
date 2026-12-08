## An accepted relation change on the stored job counts (D438). Replacing the X or O
## records re-judges nothing already counted: every count, expectation, RMS and fold
## keeps its value, and only the errors beside them grow (D323, D324). Files added
## afterwards count against the relations then in force.
##
## The survey worker compares the old calls with the new ones while both plans are in
## memory (`jobsurvey.relationChangeOf`): what each station lost is the old calls the
## new relations no longer make, so a swap of A,B for B,C loses one. When the old plans
## are not in memory (the project was reopened), every old call of a counted row may
## be affected, and its stored plan total is taken. A side's identity is its relation
## records' content: identical content changes nothing.
##
## The store charges a side once per identity, and only the side the project counts
## by (X for shot gathers, O for receiver gathers) once counts have started. The
## identities it has accepted are remembered (`meta`), so the same survey restored
## again, or an older identity arriving late, charges nothing; the first identity of
## a side is accepted without a charge, as nothing was counted against another.

import ../store/db
import ./[jobcounterrors, jobcountstatus]

type
  StationChange* = object
    ## The called opportunities one station lost to a relation change.
    line*, point*: float64
    removed*: int64

  RelationSide* = object
    ## One side's change: `identity` is the content identity of its relation records
    ## ("" for none: the side is left as it is). With `compared`, `sources` and
    ## `receivers` hold what each station lost; without, the old plans were not in
    ## memory.
    identity*: string
    compared*: bool
    sources*, receivers*: seq[StationChange]

  RelationChange* = object
    ## An accepted survey's X (`x`) and O (`o`) relation change.
    x*, o*: RelationSide

func metaKey(side: char; identity: string): string =
  "relations-" & side & ":" & identity

proc accepted(db: Database; side: char; identity: string): bool =
  let st = db.prepare("SELECT 1 FROM meta WHERE key = ?1")
  st.bindText(1, metaKey(side, identity))
  st.step()

proc chargeRow(db: Database; table, expected, where: string; line, point: float64;
    removed: int64; whole: string) =
  ## Charges every measured row of `table` at `line`, `point` for `removed` lost calls;
  ## when `removed` is negative, every measured row of `table`, for its plan total in
  ## column `whole`.
  var cols = "id, " & expected & ", " & whole & ", " & (if table == "job_source":
    "loaded_receivers, error_loaded" else: "loaded_sources, error_loaded") &
    ", error_expected"
  for m in MovedFigures: cols.add ", " & m.r & ", " & m.err
  let rows = db.prepare("SELECT " & cols & " FROM " & table & " WHERE " & where &
    " AND " & expected & " IS NOT NULL")
  if removed >= 0:
    rows.bindFloat(1, line)
    rows.bindFloat(2, point)
  var updates: seq[(int64, string, seq[float64])] = @[]
  while rows.step():
    let opportunities = rows.columnInt(1)
    let k = if removed >= 0: removed
            elif rows.columnIsNull(2): opportunities
            else: rows.columnInt(2)
    if k > 0:
      var sets = "error_expected = ?1, error_loaded = ?2"
      var values = @[
        (if rows.columnIsNull(5): 0.0 else: rows.columnFloat(5)) +
          relationExposure(opportunities.float64, opportunities, k).error,
        (if rows.columnIsNull(4): 0.0 else: rows.columnFloat(4)) +
          relationExposure(rows.columnFloat(3), opportunities, k).error]
      for i, m in MovedFigures:
        if not rows.columnIsNull(6 + 2 * i):
          let error = relationExposure(abs(rows.columnFloat(6 + 2 * i)), opportunities, k).error
          if error > 0:
            values.add (if rows.columnIsNull(7 + 2 * i): 0.0
              else: rows.columnFloat(7 + 2 * i)) + error
            sets.add ", " & m.err & " = ?" & $values.len
      updates.add (rows.columnInt(0), sets, values)
  rows.reset()
  for (id, sets, values) in updates:
    let put = db.prepare("UPDATE " & table & " SET " & sets & " WHERE id = ?" &
      $(values.len + 1))
    for i, v in values: put.bindFloat(i + 1, v)
    put.bindInt(values.len + 1, id)
    discard put.step()

proc chargeSide(db: Database; side: RelationSide) =
  if not side.compared:
    db.chargeRow("job_source", "expected_receivers", "1 = 1", NaN, NaN, -1,
      "template_receivers")
    db.chargeRow("job_receiver", "expected_sources", "1 = 1", NaN, NaN, -1,
      "template_sources")
  for c in side.sources:
    db.chargeRow("job_source", "expected_receivers", "source_line = ?1 AND shot_point = ?2",
      c.line, c.point, c.removed, "template_receivers")
  for c in side.receivers:
    db.chargeRow("job_receiver", "expected_sources", "line = ?1 AND point = ?2",
      c.line, c.point, c.removed, "template_sources")

proc chargeRelations*(db: Database; change: RelationChange) =
  ## Takes `change`'s new identities, charging the counted side's errors when its
  ## identity is new to the store. Caller holds the transaction and calls this before
  ## the new plan totals are written, so an uncompared row's old total is read.
  let meta = db.prepare("SELECT gather_kind, x_identity, o_identity FROM job_meta " &
    "WHERE id = 1")
  doAssert meta.step()
  let kind = if meta.columnIsNull(0): "" else: meta.columnText(0)
  let held = [(if meta.columnIsNull(1): "" else: meta.columnText(1)),
    (if meta.columnIsNull(2): "" else: meta.columnText(2))]
  meta.reset()
  for (i, letter, side) in [(0, 'x', change.x), (1, 'o', change.o)]:
    if side.identity.len > 0:
      let counted = (letter == 'x' and kind == "shot") or (letter == 'o' and kind == "receiver")
      if held[i].len > 0 and counted and not db.accepted(letter, side.identity):
        db.chargeSide(side)
        db.exec "UPDATE job_meta SET count_revision = count_revision + 1 WHERE id = 1"
      let note = db.prepare("INSERT OR IGNORE INTO meta(key) VALUES(?1)")
      note.bindText(1, metaKey(letter, side.identity))
      discard note.step()
      let put = db.prepare("UPDATE job_meta SET " & letter & "_identity = ?1 WHERE id = 1")
      put.bindText(1, side.identity)
      discard put.step()
