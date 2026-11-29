## The first-break picks and the geometry of the record shown, as tables of
## numbers for an agent (`state`'s parts `picks` and `geometry`): a row per
## trace, as the program holds the values, with a `summary`, and paged so that
## an answer stays small. Nothing here changes the state or reads a file.
##
## The row builders (`picksTable`, `geometryTable`) take plain data; the two
## `...Part` procs take the values from the `AppState`, or say in a sentence why
## there are none: a table is never empty without saying why.
##
## - A value the program does not have (NaN, infinite) is `null`, never 0, and
##   the row's `why` says which are missing and why. A number is written as the
##   program holds it, to full precision.
## - A page is `limit` rows (at most `MaxRows`) from row `offset` of the rows the
##   `only` choice keeps; `total` counts those rows.
## - Times are ms in the record's file time, as `core/firstbreaks` holds them: the
##   plot draws a pick moved by its trace's header alignment and edit shift.

import std/[algorithm, json, math, strutils]
import parseSEG
import ../core/[firstbreaks, geometryqc, join, mapkinds, recordqc, session, state]

const
  DefaultRows* = 200   ## the rows a page has unless asked
  MaxRows* = 2000      ## the most rows a page may have
  PickColumns* = ["trace", "srcLine", "srcPoint", "rcvLine", "rcvPoint", "offset", "pickMs",
    "modelMs", "residualMs", "confidence", "flags", "why"]
  GeometryColumns* = ["trace", "status", "srcLine", "srcPoint", "srcIndex", "srcX", "srcY",
    "rcvLine", "rcvPoint", "rcvIndex", "rcvX", "rcvY", "offset", "offsetFromPositions",
    "positionError", "exceedsTolerance", "why"]
  PickRows* = ["all", "picked", "unpicked", "offModel", "offNeighbours", "flagged"]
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

func pageOf(total: int; page: Page): Slice[int] =
  ## The rows (0-based among the `total`) a page holds.
  let first = min(page.offset, total)
  first ..< min(total, first + page.limit)

func paging(total: int; page: Page; returned: int): JsonNode =
  result = %*{"total": total, "offset": page.offset, "limit": page.limit,
    "returned": returned, "hardCap": MaxRows,
    "next": (if page.offset + returned < total: %(page.offset + returned) else: newJNull())}

# ---------------------------------------------------------------- picks --

func matchesPick(b: FirstBreaks; i: int; only: string): bool =
  let t = b.first + i
  case only
  of "picked": not b.pickOf(t).isNaN
  of "unpicked": b.pickOf(t).isNaN
  of "offModel": b.rule.offModel.at(i) or b.rule.farOff.at(i)
  of "offNeighbours": b.rule.offNeighbours.at(i)
  of "flagged": b.mismatched(t)
  else: true

func flagsOf(b: FirstBreaks; i: int): JsonNode =
  result = newJArray()
  if b.rule.offModel.at(i): result.add %"offModel"
  if b.rule.farOff.at(i): result.add %"farOff"
  if b.rule.offNeighbours.at(i): result.add %"offNeighbours"
  if b.rule.noBreak.at(i): result.add %"noBreak"
  if b.rule.beyond.at(i): result.add %"beyondRange"
  if b.faintOf(b.first + i): result.add %"faint"

func pickRow(b: FirstBreaks; base: int; keys: openArray[TraceKeys]; i: int): JsonNode =
  let t = b.first + i
  let k = if t in 0 ..< keys.len: keys[t] else: initTraceKeys()
  let (pick, model) = (b.pickOf(t), b.modelOf(t))
  let off = if i < b.offsetAbs.len: b.offsetAbs[i] else: NaN
  var why: seq[string] = @[]
  if pick.isNaN: why.add "no pick"
  if model.isNaN: why.add "no model time"
  if pick.isNaN or model.isNaN: why.add "no residual"
  if not off.finite: why.add "no offset"
  result = %*[base + t, num(k.srcLine), num(k.srcPoint), num(k.rcvLine), num(k.rcvPoint),
    num(off), num(pick), num(model), num(b.differenceMs(t)),
    (if pick.isNaN: newJNull() else: num(b.confidenceOf(t))), flagsOf(b, i),
    (if why.len > 0: %why.join("; ") else: newJNull())]

func picksSummary(b: FirstBreaks): JsonNode =
  let n = b.pickMs.len
  var picked, modelled, compared, offModel, offNeighbours, flagged, noBreak, beyond,
    farOff = 0
  var residuals: seq[float64] = @[]
  for i in 0 ..< n:
    let t = b.first + i
    if not b.pickOf(t).isNaN: inc picked
    if not b.modelOf(t).isNaN: inc modelled
    let r = b.differenceMs(t)
    if not r.isNaN: residuals.add r
    if b.rule.comparable.at(i): inc compared
    if b.rule.offModel.at(i) or b.rule.farOff.at(i): inc offModel
    if b.rule.farOff.at(i): inc farOff
    if b.rule.offNeighbours.at(i): inc offNeighbours
    if b.mismatched(t): inc flagged
    if b.rule.noBreak.at(i): inc noBreak
    if b.rule.beyond.at(i): inc beyond
  let (med, spread) = medianSpread(residuals)
  result = %*{"traces": n, "picked": picked, "unpicked": n - picked, "modelled": modelled,
    "compared": compared, "offModel": offModel, "farOffModel": farOff,
    "offNeighbours": offNeighbours, "flagged": flagged, "noBreakFound": noBreak,
    "beyondRange": beyond, "withResidual": residuals.len, "residualMedianMs": num(med),
    "residualSpreadMs": num(spread),
    "residualSpreadIs": "1.4826 times the median absolute deviation of pick less model, " &
      "over the traces that have both",
    "limitMs": num(b.rule.limitMs), "sigmaMs": num(b.rule.sigmaMs),
    "neighbourLimitMs": num(b.rule.stationLimitMs)}

func picksTable*(b: FirstBreaks; base: int; keys: openArray[TraceKeys]; offsetUnit: string;
    only: string; page: Page): JsonNode =
  ## The first breaks `b` of a record as a table, a row per trace in the record's order;
  ## `base` is the survey-wide id of the file's trace 0 and `keys` the file's keys. A row is
  ## `PickColumns`: the survey-wide trace id, its source and receiver stations, the offset the
  ## model used, the pick, the model's time and their difference (pick less model), the pick's
  ## confidence, the flags (`offModel`, `farOff`, `offNeighbours`, `noBreak`, `beyondRange`,
  ## `faint`) and, when a number is `null`, why. Only the rows `only` keeps (`PickRows`) are
  ## given, `page` of them. Without a result that is done, or with no model for a filter that
  ## needs one, a sentence says so instead.
  case b.state
  of bkComputing:
    return unavailable("the first breaks of this record are being made: call wait, then ask again")
  of bkFailed:
    return unavailable("the first breaks of this record could not be made: " & b.why)
  of bkDone: discard
  if b.pickMs.len == 0: return unavailable("the record has no traces")
  let judging = only in ["offModel", "offNeighbours", "flagged"]
  if judging and not b.hasModel:
    return unavailable("no trace can be off the model: " & b.modelNote)
  var kept: seq[int] = @[]
  for i in 0 ..< b.pickMs.len:
    if b.matchesPick(i, only): kept.add i
  let rows = pageOf(kept.len, page)
  var list = newJArray()
  for r in rows: list.add pickRow(b, base, keys, kept[r])
  var notes: seq[string] = @[]
  if kept.len == 0: notes.add "no trace of the record matches \"" & only & "\""
  elif page.limit == 0: notes.add "no rows are given unless the part is named in `parts`"
  elif rows.len == 0: notes.add "offset " & $page.offset & " is past the last row (" &
    $kept.len & " rows)"
  if not b.hasModel: notes.add b.modelNote
  result = %*{"available": true, "unit": {"time": "ms", "offset": offsetUnit},
    "only": (if only.len == 0: "all" else: only), "columns": PickColumns, "rows": list,
    "summary": picksSummary(b), "model": (if b.isGiven: "given" else: "fitted"),
    "hasModel": b.hasModel, "notes": notes,
    "nulls": {"pickMs": "no pick: the picker found none", "modelMs": "no model time: " &
      "the trace has no offset, or the record's model could not be fitted", "residualMs":
    "needs both a pick and a model time", "offset": "the trace has no offset the model could use",
    "confidence": "no pick"}}
  for k, v in paging(kept.len, page, rows.len).pairs: result[k] = v

proc picksPart*(state: AppState; ask: TableAsk): JsonNode =
  ## `state`'s `picks`: the first breaks of the record panel `ask.panel` shows.
  let k = state.findPanel(PanelId(ask.panel))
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
  result = picksTable(state.shownBreaks(k), state.sessions[i].base,
    state.sessions[i].filePtr[].index.keys, $state.breakOffsetUnit(k), ask.only, ask.page)
  if result["available"].getBool:
    result["panel"] = %ask.panel
    result["record"] = %state.panels[k].layers[0].source.gather

# ------------------------------------------------------------- geometry --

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

func geometryRow(k: TraceKeys; id, i: int; lengths: bool; facts: PositionFacts): JsonNode =
  let distance = if i < facts.distance.len: facts.distance[i] else: NaN
  let (haveSrc, haveRcv) = (usable(k.srcX, k.srcY), usable(k.rcvX, k.rcvY))
  var why: seq[string] = @[]
  if not haveSrc: why.add "no source position"
  if not haveRcv: why.add "no receiver position"
  if not k.offset.finite: why.add "no offset in the headers"
  let between = if lengths and haveSrc and haveRcv: hypot(k.rcvX - k.srcX, k.rcvY - k.srcY)
                else: NaN
  result = %*[id, statusWords(k.status), num(k.srcLine), num(k.srcPoint), k.srcIndex, num(k.srcX),
    num(k.srcY), num(k.rcvLine), num(k.rcvPoint), k.rcvIndex, num(k.rcvX), num(k.rcvY),
    num(k.offset), num(between), num(distance),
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
    "withOffset": withOffset, "positionsJudged": errors.len, "positionDisagrees": disagree,
    "positionErrorMedian": num(median(errors)),
    "positionErrorMax": (if errors.len > 0: num(errors[^1]) else: newJNull())}

func geometryTable*(keys: openArray[TraceKeys]; traces: Slice[int]; base: int; lengths: bool;
    coordinateUnit, offsetUnit: string; facts: PositionFacts; only: string; page: Page): JsonNode =
  ## The geometry of `traces` (indices in the file, whose keys are `keys`; its trace 0 is
  ## survey-wide `base`) as a table, a row per trace: `GeometryColumns`, the trace's status
  ## (`live`, `dead`, `auxiliary`: `tsLive` and `tsUnknown` count as live), the source and the
  ## receiver (line, point, index, position), the offset the headers give, the distance between
  ## the two positions (`lengths`: the coordinates are lengths) and `positionError`, the
  ## receiver's header position's distance from its position in force, with whether it is
  ## more than `facts.tolerance`. A `null` says why in the row's `why` or, for
  ## `positionError`, in `positionCheck`.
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
    list.add geometryRow(keys[traces.a + i], base + traces.a + i, i, lengths, facts)
  var notes: seq[string] = @[]
  if kept.len == 0: notes.add "no trace of the record matches \"" & only & "\""
  elif page.limit == 0: notes.add "no rows are given unless the part is named in `parts`"
  elif rows.len == 0: notes.add "offset " & $page.offset & " is past the last row (" &
    $kept.len & " rows)"
  result = %*{"available": true, "unit": {"coordinates": coordinateUnit,
    "offset": offsetUnit, "positionError": facts.unit},
    "only": (if only.len == 0: "all" else: only), "columns": GeometryColumns, "rows": list,
    "summary": geometrySummary(keys, traces, facts), "notes": notes,
    "positionCheck": {"done": facts.distance.len > 0, "why": facts.why,
      "tolerance": (if facts.distance.len > 0: num(facts.tolerance) else: newJNull()),
      "notInSurvey": facts.notInSurvey, "receiversOff": facts.receiversOff,
      "sourcesOff": facts.sourcesOff},
    "nulls": {"positionError": if facts.why.len > 0: facts.why else:
      "this trace's receiver has no header position, or its station is not in the survey",
      "offsetFromPositions": "needs both positions, as lengths",
      "srcLine": "the headers name no source station", "rcvLine":
    "the headers name no receiver station"}}
  for k, v in paging(kept.len, page, rows.len).pairs: result[k] = v

proc geometryPart*(state: AppState; ask: TableAsk): JsonNode =
  ## `state`'s `geometry`: the geometry of the record panel `ask.panel` shows.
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
  let judged = q.key.file == state.sessions[i].id and q.key.gather == g and q.geometry.ready
  if not judged:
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
  result = geometryTable(state.sessions[i].filePtr[].index.keys, traces,
    state.sessions[i].base, units.judged and not units.angles, $units.unit,
    $offsetUnitOf(state.sessions[i].crs), facts, ask.only, ask.page)
  if result["available"].getBool:
    result["panel"] = %ask.panel
    result["record"] = %g
    result["positionsFrom"] = %(if state.joinedOf(state.sessions[i].id) >= 0:
      "the survey (the file is joined with it)" else: "the file's headers")
