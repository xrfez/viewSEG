## Trace edits that hold for one receiver from a record on, kept in the project and never
## written into the seismic file.
##
## A `TraceRule` names a receiver station (line, point, index: `StationKey`, rounded by
## `stationKey` to 1/100), one component of it, and an edit: reversed polarity, killed,
## excluded from the plot's filters, or a filter of its own (`OwnFilter`). It holds for the
## traces of that station and component whose time (`TraceKeys.time`, UTC POSIX seconds) is
## at or after `fromTime`. A rule always has a start: "from this record on".
##
## The rule in force for a trace is the entry of the same station, component and edit with
## the latest `fromTime` that is not after the trace's time. A later entry with `on` false
## ends the rule from its time on. Entries of the same station, component, edit kind and
## `fromTime` replace each other (an own filter's entry replaces another filter's at that
## time). The station is matched exactly, index included. A trace with no time, a station
## whose line or point is not a number, or an auxiliary trace is matched by no rule.
##
## A rule never removes an edit the file's own memory holds: the effective edit is the
## file's OR the rule's (`ruledEdits`). An own filter the file keeps on a trace wins over a
## rule's filter on it.
##
## Everything here is plain data and pure functions, so a copy of the list can go to a
## job's thread.

import std/[algorithm, math, options]
import parseSEG
import parseSEG/model/traceindex
import edits, stationindex

const MaxTraceRules* = 10_000 ## entries a project keeps

type
  RuleKind* = enum
    ## What a rule does to the traces it holds for.
    rkReversed = "reversed" ## polarity reversed
    rkKilled = "killed"     ## drawn blank, left out of the panel's levels
    rkExcluded = "excluded" ## never touched by the plot's filters
    rkFilter = "filter"     ## a filter of its own (`TraceRule.filter`)

  TraceRule* = object
    ## One entry of the project's trace rules.
    station*: StationKey ## the receiver; stored rounded by `stationKey`
    component*: int      ## the trace's component (`TraceKeys.component`); only that one
    kind*: RuleKind
    filter*: OwnFilter   ## rkFilter: the filter and where it runs; else unused
    on*: bool            ## false ends the rule of this kind from `fromTime` on
    fromTime*: float64   ## first trace time (UTC POSIX seconds) the entry holds for

  TraceRules* = object
    ## The project's rules, sorted by station, component, kind, then time.
    list: seq[TraceRule]

  RuledEdits* = object
    ## The lists a record's read request carries, with the rules folded in. Every list is
    ## ascending by file trace index.
    reversed*, killed*, excluded*: seq[int]
    own*: seq[FilterEntry] ## as `plotFiltersIn` gives them

func finite(x: float64): bool {.inline.} =
  x == x and x != Inf and x != -Inf

func cmpFloat(a, b: float64): int =
  if a < b: -1 elif a > b: 1 else: 0

func cmpKey(a, b: StationKey): int =
  result = cmpFloat(a.line, b.line)
  if result == 0: result = cmpFloat(a.point, b.point)
  if result == 0: result = cmp(a.index, b.index)

func cmpRule(a: TraceRule; station: StationKey; component: int; kind: RuleKind;
    fromTime: float64): int =
  result = cmpKey(a.station, station)
  if result == 0: result = cmp(a.component, component)
  if result == 0: result = cmp(ord(a.kind), ord(kind))
  if result == 0: result = cmpFloat(a.fromTime, fromTime)

func len*(rules: TraceRules): int {.inline.} =
  ## How many entries `rules` holds.
  rules.list.len

func `[]`*(rules: TraceRules; i: int): lent TraceRule {.inline.} =
  ## The entry at `i` (sorted order).
  rules.list[i]

iterator items*(rules: TraceRules): lent TraceRule =
  ## The entries in sorted order.
  for i in 0 ..< rules.list.len:
    yield rules.list[i]

func anyKill*(rules: TraceRules): bool =
  ## Whether an entry kills (a trace is killed only when the rule in force is `on`).
  for r in rules.list:
    if r.kind == rkKilled and r.on: return true

func slot(rules: TraceRules; station: StationKey; component: int; kind: RuleKind;
    fromTime: float64): int =
  ## Where an entry of these four sits, or would sit.
  var lo = 0
  var hi = rules.list.len
  while lo < hi:
    let mid = (lo + hi) shr 1
    if cmpRule(rules.list[mid], station, component, kind, fromTime) < 0: lo = mid + 1
    else: hi = mid
  lo

func sameSlot(rules: TraceRules; i: int; station: StationKey; component: int; kind: RuleKind;
    fromTime: float64): bool =
  i < rules.list.len and cmpRule(rules.list[i], station, component, kind, fromTime) == 0

func rounded(station: StationKey): StationKey =
  stationKey(station.line, station.point, station.index)

func usable(station: StationKey): bool =
  finite(station.line) and finite(station.point)

func put*(rules: var TraceRules; rule: TraceRule): bool =
  ## Puts `rule` in, in sorted order; the same station, component, kind and `fromTime`
  ## replaces the entry there. False, and nothing changed, when the station's line or point
  ## or the `fromTime` is not a finite number, the component is not 0 to 255, or the list
  ## already holds `MaxTraceRules` entries and this is a new one. An own filter is stored
  ## bounded (`bounded`); another kind stores no filter.
  var stored = rule
  stored.station = rounded(rule.station)
  if not usable(stored.station) or not finite(rule.fromTime) or
      rule.component notin 0 .. 255: return false
  stored.filter = if rule.kind == rkFilter: bounded(rule.filter) else: OwnFilter()
  let at = slot(rules, stored.station, stored.component, stored.kind, stored.fromTime)
  if sameSlot(rules, at, stored.station, stored.component, stored.kind, stored.fromTime):
    rules.list[at] = stored
    return true
  if rules.list.len >= MaxTraceRules: return false
  rules.list.insert(stored, at)
  true

func forget*(rules: var TraceRules; station: StationKey; component: int; kind: RuleKind;
    fromTime: float64): bool =
  ## Takes out the entry of these four. True when one was there.
  let key = rounded(station)
  if not usable(key) or not finite(fromTime): return false
  let at = slot(rules, key, component, kind, fromTime)
  if not sameSlot(rules, at, key, component, kind, fromTime): return false
  rules.list.delete(at)
  true

func inForce*(rules: TraceRules; station: StationKey; component: int; kind: RuleKind;
    time: float64): Option[TraceRule] =
  ## The entry of `kind` for `component` of `station` with the latest `fromTime` not after
  ## `time`; its `on` says whether the edit holds (a later `on` false entry ends it). None
  ## when no entry applies, and always for a `time` that is not a number or a station whose
  ## line or point is not.
  let key = rounded(station)
  if not usable(key) or not finite(time): return none(TraceRule)
  var i = slot(rules, key, component, kind, low(float64))
  while i < rules.list.len and rules.list[i].station == key and
      rules.list[i].component == component and rules.list[i].kind == kind and
      rules.list[i].fromTime <= time:
    result = some(rules.list[i])
    inc i

func holds*(rules: TraceRules; station: StationKey; component: int; kind: RuleKind;
    time: float64): bool =
  ## Whether the edit `kind` holds for that trace by a rule: the entry in force is `on`.
  let r = inForce(rules, station, component, kind, time)
  r.isSome and r.get.on

func ruleStation(k: TraceKeys): StationKey =
  StationKey(line: k.rcvLine, point: k.rcvPoint, index: k.rcvIndex)

func holdsFor*(rules: TraceRules; keys: TraceKeys; kind: RuleKind): bool =
  ## `holds` for the trace whose keys are `keys` (its receiver, component and time).
  rules.holds(ruleStation(keys), int(keys.component), kind, keys.time)

proc ruleWords*(rules: TraceRules; keys: TraceKeys; utc: proc (t: float64): string {.nimcall.}):
    seq[string] =
  ## One sentence per edit a rule holds for the trace, for the status bar and the headers:
  ## "killed from <time> on by a project rule", "polarity reversed from ...", "excluded from
  ## the plot's filters from ...", "own filter from ...". `utc` writes a time in words.
  for kind in RuleKind:
    let r = rules.inForce(ruleStation(keys), int(keys.component), kind, keys.time)
    if r.isSome and r.get.on:
      let what = case kind
        of rkReversed: "polarity reversed"
        of rkKilled: "killed"
        of rkExcluded: "excluded from the plot's filters"
        of rkFilter: "filtered by its own filter"
      result.add what & " from " & utc(r.get.fromTime) & " on by a project rule"

func sortedUnion*(a, b: openArray[int]): seq[int] =
  ## The values of `a` and `b` (both ascending), ascending, each once.
  result = newSeqOfCap[int](a.len + b.len)
  var i, j = 0
  while i < a.len or j < b.len:
    let v = if j >= b.len or (i < a.len and a[i] <= b[j]): a[i] else: b[j]
    if result.len == 0 or result[^1] != v: result.add v
    if i < a.len and a[i] == v: inc i
    if j < b.len and b[j] == v: inc j

func ruleHolds*(rules: TraceRules; file: SeismicFile; t: int; kind: RuleKind): bool =
  ## Whether a rule of `kind` holds for file trace `t`; an auxiliary trace, a trace out of
  ## the file and a file without keys have none.
  rules.len > 0 and file.hasKeys and t in 0 ..< file.len and isSeismic(file.index, t) and
      rules.holdsFor(file.traceKeys(t), kind)

func ruleTraces*(rules: TraceRules; file: SeismicFile; traces: Slice[int];
    kind: RuleKind): seq[int] =
  ## The traces of `traces` (file indices) a rule of `kind` holds for, ascending. Nothing
  ## for a file without keys or a list without entries.
  if rules.len == 0 or not file.hasKeys: return
  for t in max(traces.a, 0) .. min(traces.b, file.len - 1):
    if rules.ruleHolds(file, t, kind): result.add t

func killedIn*(rules: TraceRules; file: SeismicFile; e: FileEdits;
    traces: Slice[int]): seq[int] =
  ## The traces of `traces` killed by the file's own edit or by a rule, ascending. The one
  ## place that says what is killed, for everything that leaves killed traces out.
  let own = e.listIn(teKilled, traces)
  if not rules.anyKill: return own
  sortedUnion(own, rules.ruleTraces(file, traces, rkKilled))

func ruledEdits*(rules: TraceRules; file: SeismicFile; e: FileEdits;
    traces: Slice[int]): RuledEdits =
  ## What a read of `traces` carries: the file's own edits (`e`) with the rules' folded in,
  ## OR for the three flags. Own filters are those `plotFiltersIn` gives; a rule's filter
  ## is added on a trace the file keeps no filter on, and a trace a rule excludes runs its
  ## filter instead of the plot's.
  result.reversed = e.listIn(teReversed, traces)
  result.killed = e.listIn(teKilled, traces)
  result.excluded = e.listIn(teExcluded, traces)
  result.own = e.plotFiltersIn(traces)
  if rules.len == 0 or not file.hasKeys: return
  result.reversed = sortedUnion(result.reversed, rules.ruleTraces(file, traces, rkReversed))
  result.killed = sortedUnion(result.killed, rules.ruleTraces(file, traces, rkKilled))
  let ruleExcl = rules.ruleTraces(file, traces, rkExcluded)
  result.excluded = sortedUnion(result.excluded, ruleExcl)
  var filtered: seq[FilterEntry]
  for t in max(traces.a, 0) .. min(traces.b, file.len - 1):
    if isSeismic(file.index, t):
      let k = file.traceKeys(t)
      let r = rules.inForce(ruleStation(k), int(k.component), rkFilter, k.time)
      if r.isSome and r.get.on and not e.hasFilter(t):
        filtered.add FilterEntry(trace: t, filter: r.get.filter)
  if filtered.len == 0 and ruleExcl.len == 0: return
  var byTrace: seq[FilterEntry] = result.own
  for f in filtered:
    let at = byTrace.lowerBound(f, proc (a, b: FilterEntry): int = cmp(a.trace, b.trace))
    if at < byTrace.len and byTrace[at].trace == f.trace:
      byTrace[at].filter.spec = f.filter.spec # an excluded-only entry: runs instead
    else: byTrace.insert(f, at)
  for t in ruleExcl:
    let probe = FilterEntry(trace: t)
    let at = byTrace.lowerBound(probe, proc (a, b: FilterEntry): int = cmp(a.trace, b.trace))
    if at < byTrace.len and byTrace[at].trace == t: byTrace[at].filter.place = fpInstead
    else: byTrace.insert(FilterEntry(trace: t, filter: OwnFilter(place: fpInstead)), at)
  result.own = byTrace
