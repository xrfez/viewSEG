## `state`'s table parts for an agent, paged so that an answer stays small: the
## first-break picks and the geometry of the record shown, as tables of numbers
## (`picks` and `geometry`: a row per trace, as the program holds the values,
## with a `summary`), the flagged survey stations, and the trace rules and station
## moves in effect. Nothing here changes the state or reads a file.
##
## The row builders (`picksTable`, `geometryTable`) take plain data; `picksPart`
## and `geometryPart` take the values from the `AppState`, or say in a sentence why
## there are none: a table is never empty without saying why.
##
## - A value the program does not have (NaN, infinite) is `null`, never 0, and
##   the row's `why` says which are missing and why. A number is written as the
##   program holds it, to full precision.
## - A page is `limit` rows (at most `MaxRows`) from row `offset` of the rows the
##   `only` choice keeps; `total` counts those rows.
## - `pickMs`, `modelMs` and `residualMs` are ms in the record's file time, as
##   `core/firstbreaks` holds them. The plot draws a pick moved by its trace's header
##   alignment and edit shift (`alignMs`, `editShiftMs`: `drawnPickMs`) and the model moved by
##   the alignment only (`drawnModelMs`): plot time, which the strip picture is in.
## - Every trace of the record has a row, in file order, whether the panel's trace filter
##   shows it or not (`position` is its place in the panel, null when hidden). Trace ids are
##   survey-wide ids of the file shown (`firstTrace` plus the index): a derived file, such as a
##   receiver gather, is a file of its own with its own ids (the answer's `file` says which).
##   A receiver gather's rows also name the file and trace each was read from (`sourceFile`,
##   `sourceTrace`) and the shot's time (`shotTime`: UTC seconds, the time zero of the
##   trace's record, from the headers).
## - `snrDb` is each trace's signal-to-noise ratio (`core/snrwindows`), null with the reason in
##   `why`; the summary has the record's median (`snrMedianDb`) and what the number is.
## - `revision` changes when any value of the table does, so pages read at different times can
##   be told apart.
##
## The part `flaggedStations` (`flaggedStationsPart`) pages the station lines the latest
## Import survey report flags, in report order, with the same paging fields and the number
## of rows of each survey file.
##
## The parts `traceRules` (`traceRulesPart`) and `stationMoves` (`stationMovesPart`) page the
## project's two lists in the order it holds them (station first), with the same paging
## fields. `kept` says whether the list is "kept" in the project, "not kept" (its last write
## failed) or "session only", and `notes` why.

import std/[algorithm, hashes, json, math, options, strutils, times]
import parseSEG
import ../core/[edits, firstbreaks, geometryqc, mapkinds, recordqc, recordtime, rulewords, session,
  shotlog, state, stationmoves, tracerules]
import ../core/app/[jobcountpoll, listsync, shottable]
from ../core/app/pickstate import basisOf, firstMark, note, PickMarks, PickStanding, rows, staleOf,
    staleWords, standing, unknown, whyNot
from ../core/numbertext import toFloatGuarded
import ../core/records/jobcountread
from ../core/records/pickstore import PickMark

const
  DefaultRows* = 200   ## the rows a page has unless asked
  MaxRows* = 2000      ## the most rows a page may have
  PickColumns* = ["trace", "position", "srcLine", "srcPoint", "rcvLine", "rcvPoint",
    "sourceFile", "sourceTrace", "shotTime", "offset", "pickMs", "modelMs", "residualMs", "alignMs",
    "editShiftMs", "drawnPickMs", "drawnModelMs",
    "confidence", "snrDb", "flags", "why", "marks"]
  GeometryColumns* = ["trace", "position", "status", "srcLine", "srcPoint", "srcIndex", "srcX",
    "srcY",
    "rcvLine", "rcvPoint", "rcvIndex", "rcvX", "rcvY", "sourceFile", "sourceTrace", "shotTime",
    "offset", "offsetFromPositions", "positionError", "exceedsTolerance", "why"]
  PickRows* = ["all", "picked", "unpicked", "skipped", "offModel", "offNeighbours", "flagged",
    "marked"]
  GeometryRows* = ["all", "disagree", "noPosition", "notJudged"]
  SpreadOfMad = 1.4826 ## a normal distribution's standard deviation over its MAD

type
  Page* = object
    ## Which rows of the table to give.
    offset*, limit*: int

  TableAsk* = object
    ## What `state` was asked of a table part.
    panel*: int
    page*: Page
    only*: string ## one of `PickRows` or `GeometryRows`; "" for all

  PositionFacts* = object
    ## What the geometry check of the record found, as far as it ran.
    checked*: bool      ## the check ran for this record and judged positions
    why*: string        ## when no distance is given: why, in a sentence
    distance*: seq[float64]
      ## per trace of the record, a trace's header receiver position's distance from its
      ## position in force; NaN where not compared. Empty: none
    tolerance*: float64 ## in `unit`
    unit*: string
    judged*, notInSurvey*, receiversOff*, sourcesOff*: int

  RecordFile* = object
    ## Which file the rows are of.
    id*, firstTrace*, record*: int
    kind*: SeismicKind      ## its format, which says how its keys' time is read
    derived*: bool          ## a derived file (a receiver gather, a correlated view): ids are its own
    gathered*: bool         ## a gather: `sources` and `sourceTraces` say where each trace is from
    cmpGather*: bool        ## a gather of a single fold-map bin
    sources*: seq[string]
      ## a gather: per trace of the file, the name of the file it was read from
    sourceTraces*: seq[int] ## and its trace number there (-1: not known)

const
  GatherNote = "this is a receiver gather: one receiver's traces, each from another shot. Its " &
    "trace ids are its own; `sourceFile` and `sourceTrace` say which shot file and trace a row " &
    "was read from, `srcLine` and `srcPoint` its source station and `shotTime` its time (UTC " &
    "seconds, from the headers). The traces are picked as one record by offset: shot statics " &
    "are not removed"
  GatherPositionWhy = "the position check does not run on a receiver gather: it compares a " &
    "file's header positions with the survey imported for that file, and a gather's traces " &
    "are placed by the shot files they were read from (the rows hold the positions they gave)"
  CmpNote = "this is a CMP gather: one fold-map bin ordered by offset. Its trace ids are its " &
    "own; `sourceFile` and `sourceTrace` say which file and trace a row was read from. " &
    "Each row gives its own source and receiver positions. Shot statics are not removed"
  CmpPositionWhy = "the position check does not run on a CMP gather: the rows give the " &
    "positions of the source traces"
  DerivedNote = "this is a derived file (a correlated view): its trace ids are its own"

func fileJson(f: RecordFile): JsonNode =
  result = %*{"id": f.id, "firstTrace": f.firstTrace, "derived": f.derived,
    "receiverGather": f.gathered and not f.cmpGather}
  if f.cmpGather: result["cmpGather"] = %true

func finite(x: float64): bool {.inline.} = x.classify notin {fcNan, fcInf, fcNegInf}

func num(x: float64): JsonNode =
  ## The number, or `null` when the program has none.
  if x.finite: %x else: newJNull()

func at(s: openArray[bool]; i: int): bool {.inline.} = i < s.len and s[i]

func unavailable(why: string): JsonNode =
  %*{"available": false, "why": why}

func median(sorted: openArray[float64]): float64 =
  let n = sorted.len
  if n == 0: NaN
  elif n mod 2 == 1: sorted[n div 2]
  else: (sorted[n div 2 - 1] + sorted[n div 2]) / 2

func medianSpread(xs: openArray[float64]): tuple[median, spread: float64] =
  ## The median of `xs` and 1.4826 times their median absolute deviation (a standard
  ## deviation that outliers do not move); NaN for none.
  if xs.len == 0: return (NaN, NaN)
  var s = @xs
  s.sort()
  let m = median(s)
  var dev = newSeq[float64](s.len)
  for i, x in s: dev[i] = abs(x - m)
  dev.sort()
  (m, SpreadOfMad * median(dev))

func pageOf*(total: int; page: Page): Slice[int] =
  ## The rows (0-based among the `total`) a page holds.
  let first = min(page.offset, total)
  first ..< min(total, first + page.limit)

func paging*(total: int; page: Page; returned: int): JsonNode =
  ## The paging fields of a table part: `total`, `offset`, `limit`, `returned` and `next`.
  result = %*{"total": total, "offset": page.offset, "limit": page.limit,
    "returned": returned, "hardCap": MaxRows,
    "next": (if returned > 0 and page.offset + returned < total: %(page.offset + returned)
    else: newJNull())}

func flaggedStationsPart*(report: JoinReport; page: Page): JsonNode =
  ## The station lines `report` flags, in report order, `page` of them: each row has the survey
  ## file's imported `path` and the line as `words`. `total` counts every flagged row, `files`
  ## gives each file's `path` and its number of `rows`, and `revision` is the report's serial.
  ## A page limit of 0 gives no rows. `notes` says why a reply has none.
  var total = 0
  var files = newJArray()
  for file in report.flaggedStationRanges:
    total += file.rows.len
    files.add %*{"path": file.path, "rows": file.rows.len}
  let wanted = pageOf(total, page)
  var rows = newJArray()
  var first = 0 # the table row the file's first flagged line is
  for file in report.flaggedStationRanges:
    for r in max(wanted.a, first) .. min(wanted.b, first + file.rows.len - 1):
      rows.add %*{"path": file.path, "words": report.words[file.rows.a + r - first]}
    first += file.rows.len
  var notes: seq[string] = @[]
  if total == 0: notes.add "no station is flagged: no survey has been imported, or its " &
    "report flags none"
  elif page.limit == 0: notes.add "no rows are given unless the part is named in `parts`"
  elif rows.len == 0: notes.add "offset " & $page.offset & " is past the last row (" &
    $total & " rows)"
  result = %*{"files": files, "rows": rows, "revision": report.serial, "notes": notes}
  for k, v in paging(total, page, rows.len).pairs: result[k] = v

# ------------------------------------------- trace rules, station moves --

proc listPart(state: AppState; part: ListPart; total: int; changed: bool; page: Page;
    rows: JsonNode): JsonNode =
  ## The fields the two list parts share. `changed`: the list in effect is not the project's.
  var kept = "session only"
  var notes: seq[string] = @[]
  let unkept = state.listSync.unkept(part)
  let noId = noIdNotice(state.project.doc.id, state.inProject)
  if unkept.len > 0:
    kept = "not kept"
    notes.add "these " & $part & " were not kept in the project (" & unkept &
      "): they hold for this run, and the next change tries again"
  elif not state.inProject:
    notes.add "no project is open: these " & $part & " hold for this run only"
  elif noId.len > 0: notes.add noId
  elif changed:
    notes.add "changes made below the keep level are in this list for this run only: the " &
      "project's own " & $part & " are without them"
  else: kept = "kept"
  if state.listSync.opening: notes.add StillOpeningWords
  if total > 0 and page.limit == 0:
    notes.add "no rows are given unless the part is named in `parts`"
  elif total > 0 and rows.len == 0:
    notes.add "offset " & $page.offset & " is past the last row (" & $total & " rows)"
  result = %*{"kept": kept, "rows": rows, "notes": notes}
  for k, v in paging(total, page, rows.len).pairs: result[k] = v

proc traceRulesPart*(state: AppState; page: Page): JsonNode =
  ## The trace rules in effect, `page` of them, a row each as the Trace rules window words it
  ## (`from`: UTC seconds, null for all records), with the paging fields, `kept` and `notes`.
  ## A page limit of 0 gives no rows.
  let rules = state.traceRules
  var rows = newJArray()
  for i in pageOf(rules.len, page):
    let r = rules[i]
    rows.add %*{"line": r.station.line, "point": r.station.point, "index": int(r.station.index),
      "station": stationWords(r.station), "component": r.component, "kind": $r.kind,
      "on": r.on, "always": r.always, "from": (if r.always: newJNull() else: %r.fromTime),
      "rule": ruleWords(r), "applies": appliesWords(r)}
  state.listPart(lpRules, rules.len, rules != state.project.doc.traceRules, page, rows)

proc stationMovesPart*(state: AppState; page: Page): JsonNode =
  ## The station moves in effect, `page` of them, a row each with what the Project window
  ## shows: the receiver station, from when it holds (`from`: UTC seconds, null for every
  ## trace), the position moved to (`x`, `y` and `elev` in `unit`; `elev` null when not
  ## given) and the note. Then the paging fields, `kept` and `notes`. A page limit of 0 gives
  ## no rows.
  let moves = state.stationMoves
  let unit = state.stationMoveUnit.abbreviation
  var rows = newJArray()
  for i in pageOf(moves.len, page):
    let m = moves[i]
    rows.add %*{"line": m.station.line, "point": m.station.point,
      "index": int(m.station.index), "station": stationWords(m.station),
      "from": (if m.fromTime.isSome: %m.fromTime.get else: newJNull()),
      "applies": (if m.fromTime.isSome: "from " & utcWords(m.fromTime.get) else: "every trace"),
      "x": m.x, "y": m.y, "elev": (if m.elev.isSome: %m.elev.get else: newJNull()),
      "unit": unit, "note": m.note}
  state.listPart(lpMoves, moves.len, moves != state.project.doc.stationMoves, page, rows)

# ------------------------------------------------------------- shot table --

proc shotTimeText(us: int64): string =
  ## A shot's time as the Shot log window's Time (UTC) cell shows it.
  let secs = floorDiv(us, 1_000_000)
  fromUnix(secs).utc.format("yyyy-MM-dd HH:mm:ss") & "." &
    align($(us - secs * 1_000_000), 6, '0')

func shotProblemText(problems: ProblemList; row: int): string =
  ## The Shot log window's status tooltip for `row`: its problem texts, joined as that
  ## window joins them, or "" when the row has no warning.
  for p in problems.items:
    if p.row == row:
      if result.len > 0: result.add "; "
      result.add p.text

proc shotTablePart*(state: AppState; page: Page): JsonNode =
  ## The shot table the Shot log window lists, as that window holds it (nothing is read
  ## from disk): `columns`, every column but an ignored one, in catalogue order (the window
  ## may hide or move some), each with a `col` (what `edit shot log cell` takes) and a
  ## `name`; `rows`, `page` of them, each with its `row` (the number `select shot log rows`
  ## and `edit shot log cell` take), its `time` as the window shows it, `timeUs`, a `cells`
  ## text per column and `problems` (the window's status tooltip for that row, empty when it
  ## flags none). Then the paging fields and the table's `revision`. `rows` is empty when
  ## the table is not read yet or `page.limit` is 0; `notes` says why.
  let v = state.shotTableView
  var columns = newJArray()
  var rows = newJArray()
  var notes: seq[string] = @[]
  var total = 0
  var revision = -1
  if v == nil or v.view.rows.len == 0:
    notes.add "the shot table holds no shots: " &
      (if state.inProject: "import a shot log first" else: "open a project, then import a shot log")
  else:
    total = v.view.rows.len
    revision = int(v.revision)
    let map = state.shotTableMap
    let keys = v[].catalogueKeys
    var shown: seq[int] = @[]
    for c in 0 ..< v.columns.len:
      if c >= map.roles.len or map.roles[c] != crIgnored: shown.add c
    for c in shown: columns.add %*{"col": c, "name": keys[c]}
    for r in pageOf(total, page):
      var cells = newJArray()
      for c in shown:
        let role = roleOf(v.columns[c])
        cells.add %(if role == crTime: "" else: v[].shownCell(r, role, v.columns[c].name))
      let us = v.view.rows[r].timeUtcUs
      rows.add %*{"row": r, "time": (if us.isSome: shotTimeText(us.get) else: ""),
        "timeUs": (if us.isSome: %us.get else: newJNull()), "cells": cells,
        "problems": state.shotTableState.problems.shotProblemText(r)}
    if page.limit == 0: notes.add "no rows are given unless the part is named in `parts`"
    elif rows.len == 0: notes.add "offset " & $page.offset & " is past the last row (" &
      $total & " rows)"
  result = %*{"columns": columns, "rows": rows, "revision": revision, "notes": notes}
  for k, w in paging(total, page, rows.len).pairs: result[k] = w

# ---------------------------------------------------------------- picks --

type
  Skip = SkipReason

  PickContext* = object
    ## What the rows need beyond the result: where the file's traces are, how the panel
    ## shows them and what the plot adds to a time.
    file*: RecordFile
    offsetUnit*: string
    dtMs*: float64
    positions*: seq[int]
      ## per trace of the record, its place in the panel (-1 when the trace filter hides it);
      ## empty: not known
    ruleKilled*: seq[int] ## the traces a project rule kills, ascending (as the plot reads them)
    marks: PickMarks

func skipOf(b: FirstBreaks; i: int): Skip =
  ## Why the picker left trace `i` of the record out, as the picking job recorded it; `srNone`
  ## for a trace it looked at, and for any trace that has a pick.
  if i < b.skipped.len and b.pickOf(b.first + i).isNaN: b.skipped[i] else: srNone

func skipWords(s: Skip): string =
  case s
  of srNone: ""
  of srKilled: "killed: the picker left it out"
  of srInterval: "its sample interval differs from the record's: no pick is made"
  of srUnreadable: "its samples could not be read: no pick is made"
  of srUnit: "its offset is in another unit than the gather's and could not be converted: " &
    "no pick is made"

func sourceCells(f: RecordFile; t: int; k: TraceKeys): array[3, JsonNode] =
  ## `sourceFile`, `sourceTrace` and `shotTime` of file trace `t`: the first two for a
  ## gather only, the time wherever the headers give one.
  let there = f.gathered and t in 0 ..< f.sources.len
  [if there: %f.sources[t] else: newJNull(),
   if there and f.sourceTraces[t] >= 0: %f.sourceTraces[t] else: newJNull(),
   num(k.shotTime(f.kind))]

func keyAt(keys: openArray[TraceKeys]; t: int): TraceKeys =
  if t in 0 ..< keys.len: keys[t] else: initTraceKeys()

func offModelAt(b: FirstBreaks; i: int): bool =
  b.rule.offModel.at(i) or b.rule.farOff.at(i)

func matchesPick(b: FirstBreaks; skip: Skip; i: int; only: string): bool =
  let t = b.first + i
  case only
  of "picked": not b.pickOf(t).isNaN
  of "unpicked": b.pickOf(t).isNaN and skip == srNone
  of "skipped": skip != srNone
  of "offModel": b.offModelAt(i)
  of "offNeighbours": b.rule.offNeighbours.at(i)
  of "flagged": b.mismatched(t)
  else: true

func flagsOf(b: FirstBreaks; skip: Skip; i: int): JsonNode =
  result = newJArray()
  if skip == srKilled: result.add %"killed"
  if b.rule.offModel.at(i): result.add %"offModel"
  if b.rule.farOff.at(i): result.add %"farOff"
  if b.rule.offNeighbours.at(i): result.add %"offNeighbours"
  if b.rule.noBreak.at(i): result.add %"noBreak"
  if b.rule.beyond.at(i): result.add %"beyondRange"
  if not b.pickOf(b.first + i).isNaN and b.faintOf(b.first + i): result.add %"faint"

proc marksOf(marks: PickMarks; trace: int; basis: uint64; live: float64; gathered: bool): JsonNode =
  if marks.unknown.binarySearch(trace) >= 0: return newJNull()
  let rows {.cursor.} = marks.rows
  result = newJArray()
  var i = rows.firstMark(trace)
  while i < rows.len and rows[i].trace == trace:
    let m = rows[i]
    let stale = staleWords(m.staleOf(basis, live), gathered)
    result.add %*{"source": $m.source, "verdict": $m.verdict, "pickMs": num(m.pickMs.get(NaN)),
      "reason": m.reason, "judgedPickMs": num(m.algorithmMs.get(NaN)),
      "judgedModelMs": num(m.modelMs.get(NaN)), "residualMs": num(m.residualMs.get(NaN)),
      "madeAt": m.madeAt, "stale": (if stale.len == 0: newJNull() else: %stale)}
    inc i

proc marksStanding(marks: PickMarks): JsonNode =
  case marks.standing
  of pmReading: %*{"state": "reading"}
  of pmWhyNot: %*{"state": "whyNot", "whyNot": marks.whyNot}
  of pmReady: %*{"state": "ready"}

proc shiftsOf(b: FirstBreaks; e: FileEdits; c: PickContext; i: int): tuple[align, edit: float64] =
  let t = b.first + i
  (b.shiftOf(t), displayShiftMs(e, t, c.dtMs, c.ruleKilled.binarySearch(t) >= 0))

proc pickRow(b: FirstBreaks; keys: openArray[TraceKeys]; e: FileEdits; c: PickContext;
    skip: Skip; i: int; basis: uint64): JsonNode =
  let t = b.first + i
  let k = keyAt(keys, t)
  let (pick, model) = (b.pickOf(t), b.modelOf(t))
  let off = if i < b.offsetAbs.len: b.offsetAbs[i] else: NaN
  let (align, edit) = b.shiftsOf(e, c, i)
  var why: seq[string] = @[]
  if skip != srNone: why.add skip.skipWords
  elif pick.isNaN: why.add "no pick: the picker found no break"
  if model.isNaN: why.add "no model time"
  if pick.isNaN or model.isNaN: why.add "no residual"
  if not off.finite: why.add "no offset"
  let snr = b.snrOf(t)
  if snr.isNaN:
    let reason = b.snrWhyOf(t)
    why.add(if reason == snMeasured: "no SNR" else: "no SNR: " & $reason)
  let place = if i < c.positions.len and c.positions[i] >= 0: %c.positions[i] else: newJNull()
  let src = c.file.sourceCells(t, k)
  result = %*[c.file.firstTrace + t, place, num(k.srcLine), num(k.srcPoint), num(k.rcvLine),
    num(k.rcvPoint), src[0], src[1], src[2], num(off), num(pick), num(model), num(b.differenceMs(
        t)), num(align),
    num(edit), (if pick.isNaN: newJNull() else: num(pick + align + edit)),
    (if model.isNaN: newJNull() else: num(model + align)),
    (if pick.isNaN: newJNull() else: num(b.confidenceOf(t))), num(snr), flagsOf(b, skip, i),
    (if why.len > 0: %why.join("; ") else: newJNull()), marksOf(c.marks, t, basis, pick,
        c.file.gathered)]

proc revisionOf(b: FirstBreaks; e: FileEdits; c: PickContext;
    marks: seq[PickMark]; basis: uint64): int =
  ## A number that changes when any value or flag of the table does (the picks, the model's
  ## times, the flags, what the plot adds to a time, the guide, the file, record and marks).
  var h: Hash = 0
  h = h !& hash(c.file.id) !& hash(c.file.record) !& hash(b.first) !& hash(b.revision) !&
    hash(ord(b.guided)) !& hash(b.pickMs) !& hash(b.modelMs) !& hash(b.flagged) !&
    hash(b.key.killed) !& hash(c.ruleKilled) !& hash(c.positions) !& hash(b.snrDb)
  for r in b.skipped: h = h !& hash(ord(r))
  for i in 0 ..< b.pickMs.len:
    let (a, s) = b.shiftsOf(e, c, i)
    h = h !& hash(a) !& hash(s)
  # The marks themselves, not whether a read is under way: a refresh that finds the same marks
  # leaves the revision as it was.
  h = h !& hash(c.marks.whyNot) !& hash(basis)
  if c.marks.unknown.len > 0: h = h !& hash(c.marks.unknown)
  var i = marks.firstMark(b.first)
  while i < marks.len and marks[i].trace < b.first + b.pickMs.len:
    let m = marks[i]
    h = h !& hash((m.trace, ord(m.source), ord(m.verdict), m.reason, m.madeAt, m.basis))
    for value in [m.pickMs, m.algorithmMs, m.modelMs, m.residualMs]:
      h = h !& hash(value.isSome)
      if value.isSome: h = h !& hash(value.get)
    inc i
  result = int(!$h)

func countSkips(skips: openArray[Skip]): JsonNode =
  var n: array[Skip, int]
  for s in skips: inc n[s]
  %*{"killed": n[srKilled], "otherInterval": n[srInterval], "unreadable": n[srUnreadable],
    "otherUnit": n[srUnit]}

func picksSummary(b: FirstBreaks; skips: openArray[Skip]): JsonNode =
  ## The program's own counts under the program's names (those of `state`'s
  ## `panels[].firstBreaks`), and what this table counts besides, named apart.
  let n = b.pickMs.len
  var picked, modelled, unpicked, skipped = 0
  var residuals: seq[float64] = @[]
  for i in 0 ..< n:
    let t = b.first + i
    if not b.pickOf(t).isNaN: inc picked
    elif skips[i] == srNone: inc unpicked
    if skips[i] != srNone: inc skipped
    if not b.modelOf(t).isNaN: inc modelled
    let r = b.differenceMs(t)
    if not r.isNaN: residuals.add r
  let (med, spread) = medianSpread(residuals)
  result = %*{"traces": n, "picked": picked, "unpicked": unpicked, "skipped": countSkips(skips),
    "skippedTotal": skipped, "modelled": modelled, "comparableTraces": b.rule.nComparable,
    "noBreakFoundTraces": b.rule.nNoBreak, "beyondRangeTraces": b.rule.nBeyond,
    "farOffModelTraces": b.rule.nFarOff, "offModelTraces": b.rule.nOffModel,
    "offNeighbourTraces": b.rule.nOffNeighbours, "flaggedTraces": b.rule.nFlagged,
    "limitMs": num(b.rule.limitMs), "sigmaMs": num(b.rule.sigmaMs),
    "neighbourLimitMs": num(b.rule.stationLimitMs),
    "medianPickMinusModelMs": num(b.rule.medianMs),
    "medianPickMinusModelCovers": "the comparable traces (`comparableTraces`): the program's",
    "residualRows": residuals.len, "residualMedianAllMs": num(med),
    "residualSpreadAllMs": num(spread),
    "residualAllCovers": "every trace that has both a pick and a model time; the spread is " &
      "1.4826 times the median absolute deviation of pick less model",
    "offModelRows": b.rule.nOffModel + b.rule.nFarOff,
    "snrMedianDb": num(b.snr.medianDb), "snrMeasuredTraces": b.snr.measured,
    "snrGapMs": num(b.snrGapMs), "snrMeaning": SnrMeaning,
    "snrCovers": "snrMedianDb is the median of snrDb over the traces that have one " &
      "(snrMeasuredTraces of traces); an unrotated node's components share one value",
    "countingNote": "`only` offModel gives offModelTraces and farOffModelTraces together " &
      "(offModelRows); flaggedTraces counts a trace once whichever way it is flagged, " &
      "so do not add the others to it; picked + unpicked + skippedTotal is traces"}

func guidedWords(b: FirstBreaks): string =
  case b.guided
  of gdOwn: "by this model"
  of gdMaking: "by another model, while this one's are made"
  of gdFailed: "by another model: this one's could not be made"

func picksTable*(b: FirstBreaks; keys: openArray[TraceKeys]; edits: FileEdits;
    ctx: PickContext; only: string; page: Page): JsonNode =
  ## The first breaks `b` of a record as a table, a row per trace in file order (`ctx.file`
  ## says which file, `keys` are its keys): `PickColumns`. `pickMs`, `modelMs` and `residualMs`
  ## are file time; `alignMs` (the header alignment) and `editShiftMs` (the trace's time shift
  ## edit) are what the plot adds to a time: `drawnPickMs` and `drawnModelMs` are plot time. The
  ## flags are `killed`, `offModel`, `farOff`, `offNeighbours`, `noBreak`, `beyondRange` and
  ## `faint` (a pick not compared with the model); `snrDb` is the trace's signal-to-noise ratio
  ## (`core/snrwindows`) and the summary has the record's median (`snrMedianDb`); when a
  ## number is `null`, `why` says why. `marks` lists the stored judgments and overrides for
  ## each trace, with a stale reason when the picker inputs or live pick changed.
  ## Only the rows `only` keeps (`PickRows`) are given, `page` of them. Without a result that is
  ## done, or with no model for a filter that needs one, a sentence says so instead.
  case b.state
  of bkComputing:
    return unavailable("the first breaks of this record are being made: call wait, then " &
      "ask again")
  of bkFailed:
    return unavailable("the first breaks of this record could not be made: " & b.why)
  of bkDone: discard
  if b.pickMs.len == 0: return unavailable("the record has no traces")
  if only in ["offModel", "offNeighbours", "flagged"] and not b.hasModel:
    return unavailable("no trace can be off the model: " & b.modelNote)
  var skips = newSeq[Skip](b.pickMs.len)
  var kept: seq[int] = @[]
  let marks {.cursor.} = ctx.marks.rows
  for i in 0 ..< b.pickMs.len:
    skips[i] = b.skipOf(i)
    if only != "marked" and b.matchesPick(skips[i], i, only): kept.add i
  if only == "marked":
    var i = marks.firstMark(b.first)
    while i < marks.len and marks[i].trace < b.first + b.pickMs.len:
      let trace = marks[i].trace
      kept.add int(trace) - b.first
      inc i
      if i < marks.len and marks[i].trace == trace: inc i
  let rows = pageOf(kept.len, page)
  let basis = if marks.len == 0: 0'u64 else: basisOf(b)
  var list = newJArray()
  for r in rows: list.add pickRow(b, keys, edits, ctx, skips[kept[r]], kept[r], basis)
  var notes: seq[string] = @[]
  if only == "marked" and ctx.marks.standing == pmReading:
    notes.add "stored marks are being read"
  elif only == "marked" and ctx.marks.standing == pmWhyNot:
    notes.add ctx.marks.whyNot
  elif kept.len == 0: notes.add "no trace of the record matches \"" & only & "\""
  elif page.limit == 0: notes.add "no rows are given unless the part is named in `parts`"
  elif rows.len == 0: notes.add "offset " & $page.offset & " is past the last row (" &
    $kept.len & " rows)"
  if ctx.marks.note.len > 0: notes.add ctx.marks.note
  if not b.hasModel: notes.add b.modelNote
  if ctx.file.cmpGather: notes.add CmpNote
  elif ctx.file.gathered: notes.add GatherNote
  elif ctx.file.derived: notes.add DerivedNote
  if b.guided != gdOwn: notes.add b.guideNote
  result = %*{"available": true, "file": fileJson(ctx.file),
    "record": ctx.file.record, "unit": {"time": "ms", "offset": ctx.offsetUnit},
    "timeBase": "pickMs, modelMs and residualMs are the record's file time; the plot draws a " &
      "pick at drawnPickMs = pickMs + alignMs + editShiftMs and the model at drawnModelMs = " &
      "modelMs + alignMs (plot time: what `screenshot` shows and its strip is in)",
    "only": (if only.len == 0: "all" else: only), "columns": PickColumns, "rows": list,
    "summary": picksSummary(b, skips), "model": (if b.isGiven: "given" else: "fitted"),
    "hasModel": b.hasModel, "picksGuided": guidedWords(b), "guideNote": b.guideNote,
    "revision": revisionOf(b, edits, ctx, marks, basis), "notes": notes,
    "nulls": {"pickMs": "no pick: the picker found none, or the trace was left out (`why`)",
      "modelMs": "no model time: the trace has no offset, or the record's model could not " &
      "be fitted", "residualMs": "needs both a pick and a model time",
      "offset": "the trace has no offset the model could use", "confidence": "no pick",
      "position": "the panel's trace filter hides the trace",
      "snrDb": "not measured: `why` says why (killed, dead, no model time, no room before " &
      "the break, constant samples before the first break, constant samples after the first " &
      "break, another component of its node is not measured, its node is not three " &
      "components, one on each axis, its node's components name no axis, ...)"}}
  if ctx.file.gathered:
    result["nulls"]["marks"] = %"the source trace's marks are unavailable or still being read"
  for k, v in paging(kept.len, page, rows.len).pairs: result[k] = v

func positionsOf(shown: openArray[int]; first, count: int): seq[int] =
  ## For the `count` traces of a record from file trace `first`, each one's place in `shown`
  ## (the panel's order): -1 when the trace filter leaves it out.
  result = newSeq[int](count)
  for i in 0 ..< count: result[i] = -1
  for p, t in shown:
    if t >= first and t < first + count: result[t - first] = p

proc fileFacts(state: AppState; i, record: int): RecordFile =
  let s = state.sessions[i]
  result = RecordFile(id: int(s.id), firstTrace: s.base, record: record,
    kind: s.filePtr[].kind, derived: s.derived,
    gathered: s.gathered, cmpGather: s.isCmpGather)
  if s.gathered:
    result.sources = newSeq[string](s.len)
    result.sourceTraces = newSeq[int](s.len)
    for t in 0 ..< s.len:
      result.sources[t] = s.gatherSource(t)
      result.sourceTraces[t] = s.gatherSourceTrace(t)

proc picksPart*(state: AppState; ask: TableAsk): JsonNode =
  ## `state`'s `picks`: the first breaks and stored marks of the record panel `ask.panel` shows.
  let k = state.findPanel(PanelId(ask.panel))
  let marks = state.shownPickMarks(k)
  defer: result["marks"] = marksStanding(marks)
  if k < 0:
    return unavailable("there is no panel " & $ask.panel)
  let i = state.shownFile(k)
  if i < 0 or state.panels[k].layers.len == 0:
    return unavailable("no record is shown in panel " & $ask.panel &
      ": show a file first (command show file)")
  if not state.panels[k].layers[0].display.firstBreaks:
    return unavailable("the first-break overlay is off in panel " & $ask.panel &
      ", so no picks are made: turn it on (command display, firstBreaks true), call wait, " &
      "and ask again")
  if state.breaksIndex(k) < 0:
    return unavailable("the first breaks of this record are not being made: call wait and " &
      "ask again")
  let path = state.sessions[i].path
  if not state.jobs.hold(path):
    return unavailable("a job has the file to itself or is waiting to (a join changes its " &
      "keys): call wait, then ask again")
  defer: discard state.jobs.release(path)
  let b = state.shownBreaks(k) # one copy
  var ctx = PickContext(file: state.fileFacts(i, state.panels[k].layers[0].source.gather),
    offsetUnit: $state.breakOffsetUnit(k, b), dtMs: state.panels[k].layout.dtMs,
    ruleKilled: state.cachedEffective(k).killed, marks: marks)
  ctx.positions = positionsOf(state.panels[k].shown, b.first, b.pickMs.len)
  result = picksTable(b, state.sessions[i].filePtr[].index.keys, state.editsOf(k), ctx,
    ask.only, ask.page)
  if result["available"].getBool: result["panel"] = %ask.panel

# ------------------------------------------------------------- geometry --

type GeometryContext* = object
  file*: RecordFile
  lengths*: bool       ## the coordinates are lengths
  coordinateUnit*, offsetUnit*: string
  positions*: seq[int] ## as `PickContext.positions`

func usable(x, y: float64): bool {.inline.} =
  x.finite and y.finite and not (x == 0 and y == 0)

func matchesGeometry(k: TraceKeys; i: int; facts: PositionFacts; only: string): bool =
  let hasDistance = i < facts.distance.len and facts.distance[i].finite
  case only
  of "disagree": hasDistance and facts.distance[i] > facts.tolerance
  of "noPosition": not usable(k.rcvX, k.rcvY) or not usable(k.srcX, k.srcY)
  of "notJudged": not hasDistance
  else: true

func statusWords(s: TraceStatus): string =
  ## `tsUnknown` (the headers do not say) counts as live, as the checks take it.
  case s
  of tsLive, tsUnknown: "live"
  of tsDead: "dead"
  of tsAuxiliary: "auxiliary"

func geometryRow(k: TraceKeys; id, i: int; c: GeometryContext; facts: PositionFacts): JsonNode =
  let distance = if i < facts.distance.len: facts.distance[i] else: NaN
  let (haveSrc, haveRcv) = (usable(k.srcX, k.srcY), usable(k.rcvX, k.rcvY))
  var why: seq[string] = @[]
  if not haveSrc: why.add "no source position"
  if not haveRcv: why.add "no receiver position"
  if not k.offset.finite: why.add "no offset in the headers"
  let between = if c.lengths and haveSrc and haveRcv: hypot(k.rcvX - k.srcX, k.rcvY - k.srcY)
                else: NaN
  let place = if i < c.positions.len and c.positions[i] >= 0: %c.positions[i] else: newJNull()
  let src = c.file.sourceCells(id - c.file.firstTrace, k)
  result = %*[id, place, statusWords(k.status), num(k.srcLine), num(k.srcPoint), k.srcIndex,
    num(k.srcX), num(k.srcY), num(k.rcvLine), num(k.rcvPoint), k.rcvIndex, num(k.rcvX),
    num(k.rcvY), src[0], src[1], src[2], num(k.offset), num(between), num(distance),
    (if distance.finite: %(distance > facts.tolerance) else: newJNull()),
    (if why.len > 0: %why.join("; ") else: newJNull())]

func geometrySummary(keys: openArray[TraceKeys]; traces: Slice[int]; facts: PositionFacts):
    JsonNode =
  var live, dead, aux, withSrc, withRcv, withOffset, disagree = 0
  var errors: seq[float64] = @[]
  for i in 0 ..< traces.len:
    let k = keys[traces.a + i]
    case k.status
    of tsDead: inc dead
    of tsAuxiliary: inc aux
    of tsLive, tsUnknown: inc live
    if usable(k.srcX, k.srcY): inc withSrc
    if usable(k.rcvX, k.rcvY): inc withRcv
    if k.offset.finite: inc withOffset
    if i < facts.distance.len and facts.distance[i].finite:
      errors.add facts.distance[i]
      if facts.distance[i] > facts.tolerance: inc disagree
  errors.sort()
  result = %*{"traces": traces.len, "live": live, "dead": dead, "auxiliary": aux,
    "withSourcePosition": withSrc, "withReceiverPosition": withRcv,
    "withOffset": withOffset, "positionsJudged": facts.judged,
    "positionsJudgedIs": "the program's count of traces whose header position was compared",
    "positionErrors": errors.len, "positionDisagrees": disagree,
    "positionErrorMedian": num(median(errors)),
    "positionErrorMax": (if errors.len > 0: num(errors[^1]) else: newJNull())}

func geometryRevision(keys: openArray[TraceKeys]; traces: Slice[int]; facts: PositionFacts;
    c: GeometryContext): int =
  var h: Hash = 0
  h = h !& hash(c.file.id) !& hash(c.file.record) !& hash(traces.a) !& hash(facts.distance) !&
    hash(facts.tolerance) !& hash(c.positions)
  for i in traces:
    let k = keys[i]
    h = h !& hash(k.srcX) !& hash(k.srcY) !& hash(k.rcvX) !& hash(k.rcvY) !& hash(k.offset) !&
      hash(k.srcPoint) !& hash(k.rcvPoint) !& hash(ord(k.status)) !& hash(k.srcLine) !&
      hash(k.rcvLine) !& hash(k.srcIndex) !& hash(k.rcvIndex)
  result = int(!$h)

func geometryTable*(keys: openArray[TraceKeys]; traces: Slice[int]; ctx: GeometryContext;
    facts: PositionFacts; only: string; page: Page): JsonNode =
  ## The geometry of `traces` (indices in the file, whose keys are `keys`) as a table, a row
  ## per trace: `GeometryColumns`, the trace's status (`live`, `dead`, `auxiliary`: `tsLive`
  ## and `tsUnknown` count as live), the source and the receiver (line, point, index, position
  ## as the keys hold them: the survey's when the file is joined to one), the offset the headers
  ## give, the distance between the two positions (`ctx.lengths`) and `positionError`, the
  ## receiver's header position's distance from its position in force, with whether it is more
  ## than `facts.tolerance`. A `null` says why in the row's `why` or, for `positionError`, in
  ## `positionCheck`.
  if traces.len == 0: return unavailable("the record has no traces")
  if only in ["disagree", "notJudged"] and facts.distance.len == 0:
    return unavailable(facts.why)
  var kept: seq[int] = @[]
  for i in 0 ..< traces.len:
    if keys[traces.a + i].matchesGeometry(i, facts, only): kept.add i
  let rows = pageOf(kept.len, page)
  var list = newJArray()
  for r in rows:
    let i = kept[r]
    list.add geometryRow(keys[traces.a + i], ctx.file.firstTrace + traces.a + i, i, ctx, facts)
  var notes: seq[string] = @[]
  if kept.len == 0: notes.add "no trace of the record matches \"" & only & "\""
  elif page.limit == 0: notes.add "no rows are given unless the part is named in `parts`"
  elif rows.len == 0: notes.add "offset " & $page.offset & " is past the last row (" &
    $kept.len & " rows)"
  if ctx.file.cmpGather: notes.add CmpNote
  elif ctx.file.gathered:
    notes.add GatherNote
    notes.add "the geometry is the source's position on each row and the receiver's, the same " &
      "on every row"
  elif ctx.file.derived: notes.add DerivedNote
  result = %*{"available": true, "file": fileJson(ctx.file), "record": ctx.file.record,
    "unit": {"coordinates": ctx.coordinateUnit, "offset": ctx.offsetUnit,
    "positionError": facts.unit}, "only": (if only.len == 0: "all" else: only),
    "columns": GeometryColumns, "rows": list, "summary": geometrySummary(keys, traces, facts),
    "revision": geometryRevision(keys, traces, facts, ctx), "notes": notes,
    "positionCheck": {"done": facts.distance.len > 0, "why": facts.why,
      "tolerance": (if facts.distance.len > 0: num(facts.tolerance) else: newJNull()),
      "notInSurvey": facts.notInSurvey, "receiversOff": facts.receiversOff,
      "sourcesOff": facts.sourcesOff},
    "nulls": {"positionError": if facts.why.len > 0: facts.why else:
      "this trace's receiver has no header position, or its station is not in the survey",
      "offsetFromPositions": "needs both positions, as lengths",
      "srcLine": "the headers name no source station", "rcvLine":
    "the headers name no receiver station",
    "position": "the panel's trace filter hides the trace"}}
  for k, v in paging(kept.len, page, rows.len).pairs: result[k] = v

proc geometryPart*(state: AppState; ask: TableAsk): JsonNode =
  ## `state`'s `geometry`: the geometry of the record panel `ask.panel` shows. The position
  ## check's results are given only while the map filter "header position disagrees with the
  ## survey" is on and the check the program holds is of this record: else `positionCheck.done`
  ## is false, `positionCheck.why` says why and no row has a `positionError`.
  let k = state.findPanel(PanelId(ask.panel))
  if k < 0:
    return unavailable("there is no panel " & $ask.panel)
  let i = state.shownFile(k)
  if i < 0 or state.panels[k].layers.len == 0:
    return unavailable("no record is shown in panel " & $ask.panel &
      ": show a file first (command show file)")
  let g = state.panels[k].layers[0].source.gather
  if g notin 0 ..< state.sessions[i].gathers.len:
    return unavailable("panel " & $ask.panel & " shows no record of its file")
  let traces = state.sessions[i].gathers[g].traces
  var facts = PositionFacts(why: NoSurveyWhy)
  let q = state.recordQc
  let positionOn = mfPositionOff in state.settings.map.filters
  let judged = positionOn and q.key.file == state.sessions[i].id and q.key.gather == g and
    q.geometry.ready
  if state.sessions[i].isCmpGather: facts.why = CmpPositionWhy
  elif state.sessions[i].gathered: facts.why = GatherPositionWhy
  elif not judged:
    facts.why = "the position check has not run for this record: it runs while the map shows " &
      "its filter \"" & $mfPositionOff & "\" (`state`'s map options name the command)"
  else:
    let s = q.geometry
    facts.why = s.positionWhy
    facts.tolerance = s.tolerance
    facts.unit = $s.positionUnit
    facts.judged = s.positionsJudged
    facts.notInSurvey = s.notInSurvey
    facts.receiversOff = s.receiversOff
    facts.sourcesOff = s.sourcesOff
    if s.positionWhy.len == 0 and s.positionDistance.len == traces.len:
      facts.checked = true
      facts.distance = s.positionDistance
  let units = state.geometryUnitsOf(i)
  let path = state.sessions[i].path
  if not state.jobs.hold(path):
    return unavailable("a job has the file to itself or is waiting to (a join changes its " &
      "keys): call wait, then ask again")
  defer: discard state.jobs.release(path)
  let ctx = GeometryContext(file: state.fileFacts(i, g), lengths: units.judged and
    not units.angles, coordinateUnit: $units.unit, offsetUnit: $state.offsetUnitInForce(i),
    positions: positionsOf(state.panels[k].shown, traces.a, traces.len))
  result = geometryTable(state.sessions[i].filePtr[].index.keys, traces, ctx, facts, ask.only,
    ask.page)
  if result["available"].getBool:
    result["panel"] = %ask.panel
    result["positionsFrom"] = %(if state.sessions[i].gathered:
      "the shot files the traces were read from (the survey's where they were joined to it, " &
      "else their headers)"
    elif state.joinedOf(state.sessions[i].id) >= 0: "the survey (the file is joined with it)"
    else: "the file's headers")

# ------------------------------------------------------------ job counts ---

const
  CountComponents* = ["all", "hydrophone", "vertical", "inline", "crossline"]
    ## `jobCounts`' `component`: all traces, or one component group
  CountAskKeys = ["side", "rows", "sort", "component", "limit", "after"]
  NoCountsWords* = "No job counts yet: nothing has been added to the job, or its counts " &
    "were cleared"
  StaleWords* = "the counts changed since that page: read again from the first page " &
    "(leave out `after`)"

func cursorToken*(ask: CountAsk; c: CountCursor): string =
  ## The `next` of a `jobCounts` page, given back as `after`. It binds the question
  ## (side, rows, sort, component) and the revision, so a later page cannot follow
  ## a cursor made for another question.
  [$ask.side, $ask.rows, $ask.sort, CountComponents[ask.component + 1],
    $c.revision.counts, $c.revision.shots, $c.value, $c.line, $c.point, $c.time,
    $c.id].join(":")

proc cursorOf(token: string; ask: CountAsk; c: var CountCursor): string =
  ## "" when `token` is a `next` of `ask`. A token of another side, rows, sort or
  ## component, or one that is not a `next`, is refused in words. A revision that
  ## no longer stands is not refused here: the read says stale.
  const
    broken = "jobCounts.after: the `next` of an earlier page"
    other = "jobCounts.after: made under another side, rows, sort or component: " &
      "read again from the first page (leave out `after`)"
  let p = token.split(':')
  if p.len != 11 or ask.component notin -1 .. 3: return broken
  if p[0] != $ask.side or p[1] != $ask.rows or p[2] != $ask.sort or
      p[3] != CountComponents[ask.component + 1]:
    return other
  try:
    c = CountCursor(started: true, revision: CountRevision(counts: parseBiggestInt(p[4]),
      shots: parseBiggestInt(p[5])), value: parseBiggestInt(p[6]), line: toFloatGuarded(p[7]),
      point: toFloatGuarded(p[8]), time: parseBiggestInt(p[9]), id: parseBiggestInt(p[10]))
  except ValueError:
    return broken

proc wordOf[T: enum](n: JsonNode; key: string; default: T; problems: var seq[string]): T =
  result = default
  let v = n.getOrDefault(key)
  if v != nil:
    var names: seq[string]
    for e in T: names.add $e
    if v.kind != JString or v.str notin names:
      problems.add "jobCounts." & key & ": one of " & names.join(", ")
    else:
      result = parseEnum[T](v.str)

proc countAskOf*(n: JsonNode; problems: var seq[string]): CountAsk =
  ## The page `state`'s argument `jobCounts` asks for (an object; nil: the defaults:
  ## receivers with a positive missing count, by station, all traces, `DefaultRows` rows).
  result = CountAsk(side: cnReceivers, rows: crMissing, sort: byStation, component: -1,
    limit: DefaultRows)
  if n == nil: return
  if n.kind != JObject:
    problems.add "jobCounts: an object with " & CountAskKeys.join(", ")
    return
  for key, _ in n.pairs:
    if key notin CountAskKeys:
      problems.add "jobCounts: no argument " & escapeJson(key.substr(0, 79))
  result.side = wordOf(n, "side", cnReceivers, problems)
  result.rows = wordOf(n, "rows", crMissing, problems)
  result.sort = wordOf(n, "sort", byStation, problems)
  let c = n.getOrDefault("component")
  if c != nil:
    if c.kind != JString or c.str notin CountComponents:
      problems.add "jobCounts.component: one of " & CountComponents.join(", ")
    else:
      result.component = CountComponents.find(c.str) - 1
  let l = n.getOrDefault("limit")
  if l != nil:
    if l.kind != JInt or l.num notin 1..MaxCountPage:
      problems.add "jobCounts.limit: a whole number from 1 to " & $MaxCountPage
    else:
      result.limit = int(l.num)
  let a = n.getOrDefault("after")
  if a != nil:
    if a.kind != JString: problems.add "jobCounts.after: the `next` of an earlier page"
    else:
      let why = cursorOf(a.str, result, result.after)
      if why.len > 0: problems.add why

func cellJson(x: Option[int64]): JsonNode =
  if x.isSome: %x.get else: newJNull()

func cellJson(x: Option[float64]): JsonNode =
  if x.isSome: num(x.get) else: newJNull()

func countRowJson(side: CountSide; r: CountRow): JsonNode =
  ## One row in the order of `csvHeader`: the same values as the CSV line.
  result = newJArray()
  if side == cnSources:
    result.add %r.time
    result.add %r.valid
    result.add %r.status
  for x in [num(r.line), num(r.point), cellJson(r.planned), cellJson(r.expected),
      cellJson(r.loaded), cellJson(r.missing), cellJson(r.errorPlanned),
      cellJson(r.errorExpected), cellJson(r.errorLoaded), cellJson(r.traces),
      cellJson(r.unusable)]:
    result.add x
  for f in CountFault: result.add cellJson(r.faults[f])
  for x in [cellJson(r.rmsSum), cellJson(r.rmsCount), num(rmsMean(r)),
      cellJson(r.errorTraces), cellJson(r.errorUnusable)]:
    result.add x
  for f in CountFault: result.add cellJson(r.errorFaults[f])
  result.add cellJson(r.errorRmsSum)
  result.add cellJson(r.errorRmsCount)
  result.add cellJson(r.snrSum)
  result.add cellJson(r.snrCount)
  result.add num(snrMean(r))
  result.add cellJson(r.errorSnrSum)
  result.add cellJson(r.errorSnrCount)

func summaryJson(s: CountSummary): JsonNode =
  var faults = newJObject()
  for f in CountFault: faults[$f] = %s.faults[f]
  %*{"rows": s.rows, "expected": s.expected, "loaded": s.loaded, "missing": s.missing,
    "missingPercent": num(s.missingPercent), "traces": s.traces, "unusable": s.unusable,
    "faults": faults, "rmsSum": num(s.rmsSum), "rmsCount": s.rmsCount,
    "rmsMean": num(rmsMean(s.rmsSum, s.rmsCount)), "snrSum": num(s.snrSum),
    "snrCount": s.snrCount, "snrMean": num(snrMean(s.snrSum, s.snrCount))}

func jobCountsPart*(answer: CountPollAnswer; ask: CountAsk): JsonNode =
  ## The `jobCounts` part: the asked page of the stored counts as columns and rows
  ## (the CSV's columns and values), its revision, its summary (first page) and the
  ## `next` token; or the state of the read in words.
  result = %*{"state": $answer.state, "side": $ask.side, "rows": $ask.rows,
    "sort": $ask.sort, "component": CountComponents[ask.component + 1], "limit": ask.limit,
    "hardCap": MaxCountPage}
  case answer.state
  of cqPending:
    result["why"] = %"the page is being read from the project's database: ask again"
  of cqUnavailable, cqFailed:
    result["why"] = %answer.why
  of cqAnswered:
    let page = answer.page
    result["state"] = %($page.state)
    result["revision"] = %*{"counts": page.revision.counts, "shots": page.revision.shots}
    case page.state
    of cpEmpty: result["why"] = %NoCountsWords
    of cpStale: result["why"] = %StaleWords
    of cpPage:
      if ask.summaryOnly:
        if page.summary.isSome: result["summary"] = summaryJson(page.summary.get)
        result["notes"] = %["no rows are given unless the part is named in `parts`"]
      else:
        result["columns"] = %csvHeader(ask.side).split(',')
        var rows = newJArray()
        for r in page.rows: rows.add countRowJson(ask.side, r)
        result["table"] = rows
        result["returned"] = %page.rows.len
        if page.summary.isSome: result["summary"] = summaryJson(page.summary.get)
        result["next"] = if page.next.isSome: %cursorToken(ask, page.next.get) else: newJNull()

proc jobCountsPart*(state: var AppState; ask: CountAsk): JsonNode =
  ## The `jobCounts` part of the records database open now: sends the read when it is
  ## not under way (`pollJobCounts`); never waits for it.
  jobCountsPart(state.pollJobCounts(ask), ask)
