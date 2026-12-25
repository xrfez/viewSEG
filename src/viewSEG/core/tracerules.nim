## Trace edits that hold for one receiver from a record on, kept in the project and never
## written into the seismic file.
##
## A `TraceRule` names a receiver station (line, point, index: `StationKey`, rounded by
## `stationKey` to 1/100), one component of it, and an edit: reversed polarity, killed, excluded
## from the plot's filters, or a filter of its own (`OwnFilter`). It holds for the traces of that
## station and component whose record's time zero (`recordtime.shotTime`, UTC POSIX seconds; "the
## trace's time" below) is at or after `fromTime`. A rule starts "from this record on", no further
## than `MaxKeptTime` from 1970, or is `always`: it holds in every record, a trace with no time
## included, and has no start.
##
## The rule in force for a trace is the entry of the same station, component and edit with
## the latest `fromTime` that is not after the trace's time. A later entry with `on` false
## ends the rule from its time on. Entries of the same station, component, edit kind and
## `fromTime` replace each other, and there is one `always` entry for each station, component
## and edit kind (an own filter's entry replaces another filter's at that
## time). An `always` entry is the base state: it holds from before every time, and a dated
## entry of the same station, component and kind still overrides it from its time on (`on`
## false ends it there, `on` true holds again), as two dated entries combine. A trace with no
## time is matched by the `always` entry alone. The station is matched exactly, index included.
## A station whose line or point is not a number, or an auxiliary trace, is matched by no rule.
##
## A group of entries, named by `RuleKey`, is switched on or off or removed by `changeGroup`
## in one pass, whole or not at all.
##
## A rule never removes an edit the file's own memory holds: the effective edit is the
## file's OR the rule's (`ruledEdits`). An own filter the file keeps on a trace wins over a
## rule's filter on it.
##
## Everything here is plain data and pure functions, so a copy of the list can go to a
## job's thread.

import std/[algorithm, math, options, sequtils]
import parseSEG
import parseSEG/model/traceindex
import edits, processing, stationindex
from recordtime import shotTime

const
  MaxTraceRules* = 10_000 ## entries a project keeps
  MaxFilterRules* = 1_000 ## of them, rules that carry a filter
  # The records database holds any list the caps allow.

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
    always*: bool        ## holds in all records, with no start (`fromTime` is then unused, 0)
    fromTime*: float64   ## first `shotTime` (UTC POSIX seconds) the entry holds for

  RuleKey* = object
    ## The identity of one entry: what `put` and `forget` find it by. The station is rounded
    ## by `ruleKey`; an `always` key has `fromTime` 0, so a dated zero is a different key.
    station*: StationKey ## Receiver line and point rounded to 1/100, plus the station index.
    component*: int ## Receiver component from 0 to 255 inclusive.
    kind*: RuleKind ## Edit to match, regardless of its filter settings or on state.
    always*: bool ## Selects the entry for all records.
    fromTime*: float64 ## Start in UTC POSIX seconds, or 0 for `always`.

  RuleAction* = enum
    ## What `changeGroup` does to every entry of a group.
    raRemove = "remove"  ## takes the entries out
    raSetOn = "set on"   ## sets `on` true, keeping the rest of each entry
    raSetOff = "set off" ## sets `on` false, keeping the rest of each entry

  GroupResult* = enum
    ## What `changeGroup` did.
    grRefused = "refused"     ## nothing changed: the group is empty or invalid, or a key is missing
    grUnchanged = "unchanged" ## every entry already had the requested `on`; nothing changed
    grApplied = "applied"     ## the list changed

  TraceRules* = object
    ## The project's rules, sorted by station, component, kind, then time.
    list: seq[TraceRule]

  RuleMark* = object
    ## A trace some rule holds an edit for, and since when (UTC POSIX seconds, per kind).
    trace*: int
    kinds*: set[RuleKind]
    since*: array[RuleKind, float64]
    everywhere*: set[RuleKind] ## the kinds whose rule in force holds in all records (no start)

  EffectiveEdits* = object
    ## What a read of a gather carries: the file's own edits with the rules' folded in. The
    ## one answer to "what are these traces' effective edits"; the plot's request, the words
    ## and the numbers read it. Every list is ascending by file trace index.
    reversed*, killed*, excluded*: seq[int]
    own*: seq[FilterEntry] ## as `plotFiltersIn` gives them
    ruled*: seq[RuleMark] ## the traces a rule edits, with the kinds and the start times

type EffectiveCache* = object
  ## The `EffectiveEdits` last made for a panel and what they were made from.
  valid*: bool
  key*: array[7, int]
  data*: EffectiveEdits

var effectivePasses* {.threadvar.}: int
  ## Counts the passes `effectiveEdits` makes over a gather on this thread, for tests; a read
  ## may bump it.
var ruleLookups* {.threadvar.}: int
  ## Counts the traces' entries the lookups (`inForce`, `markOf`) have searched on this thread
  ## (a test's hook: what the screen asks every frame searches none); a read may bump it.

template looked() =
  {.cast(noSideEffect).}:
    inc ruleLookups

func finite(x: float64): bool {.inline.} =
  x == x and x != Inf and x != -Inf

func cmpFloat(a, b: float64): int =
  if a < b: -1 elif a > b: 1 else: 0

func cmpKey(a, b: StationKey): int =
  result = cmpFloat(a.line, b.line)
  if result == 0: result = cmpFloat(a.point, b.point)
  if result == 0: result = cmp(a.index, b.index)

func cmpRule(a: TraceRule; station: StationKey; component: int; kind: RuleKind;
    always: bool; fromTime: float64): int =
  result = cmpKey(a.station, station)
  if result == 0: result = cmp(a.component, component)
  if result == 0: result = cmp(ord(a.kind), ord(kind))
  if result == 0: result = cmp(ord(not a.always), ord(not always)) # the always entry first
  if result == 0 and not always: result = cmpFloat(a.fromTime, fromTime)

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
    always: bool; fromTime: float64): int =
  ## Where an entry of these sits, or would sit.
  var lo = 0
  var hi = rules.list.len
  while lo < hi:
    let mid = (lo + hi) shr 1
    if cmpRule(rules.list[mid], station, component, kind, always, fromTime) < 0: lo = mid + 1
    else: hi = mid
  lo

func sameSlot(rules: TraceRules; i: int; station: StationKey; component: int; kind: RuleKind;
    always: bool; fromTime: float64): bool =
  i < rules.list.len and
    cmpRule(rules.list[i], station, component, kind, always, fromTime) == 0

func rounded(station: StationKey): StationKey =
  stationKey(station.line, station.point, station.index)

func usable(station: StationKey): bool =
  finite(station.line) and finite(station.point)

func filterCount*(rules: TraceRules): int =
  ## How many entries carry a filter.
  rules.list.countIt(it.kind == rkFilter)

func put*(rules: var TraceRules; rule: TraceRule; limit = MaxTraceRules;
    filters = MaxFilterRules): bool =
  ## Puts `rule` in, in sorted order; the same station, component, kind and `fromTime` (or
  ## the same station, component and kind, for an `always` rule) replaces the entry there.
  ## False, and nothing changed, when the station's line or point is not a finite number,
  ## the `fromTime` of a dated rule is not a `keptTime`, the component is not 0 to
  ## 255, or the list already holds `limit` entries (`filters` of them with a filter, for a
  ## new filter rule) and this is a new one. The reader of a document passes `MaxTraceRules`
  ## for both: what was saved is read. An own filter is stored bounded (`bounded`); another
  ## kind stores no filter.
  var stored = rule
  stored.station = rounded(rule.station)
  if rule.always: stored.fromTime = 0
  if not usable(stored.station) or (not rule.always and not keptTime(rule.fromTime)) or
      rule.component notin 0 .. 255: return false
  stored.filter = if rule.kind == rkFilter: bounded(rule.filter) else: OwnFilter()
  let at = slot(rules, stored.station, stored.component, stored.kind, stored.always,
    stored.fromTime)
  if sameSlot(rules, at, stored.station, stored.component, stored.kind, stored.always,
      stored.fromTime):
    rules.list[at] = stored
    return true
  if rules.list.len >= limit: return false
  if stored.kind == rkFilter and rules.filterCount >= filters:
    return false
  rules.list.insert(stored, at)
  true

func forget*(rules: var TraceRules; station: StationKey; component: int; kind: RuleKind;
    fromTime: float64; always = false): bool =
  ## Takes out the entry of these four (`always`: the always entry of the first three, and
  ## `fromTime` is not used). True when one was there.
  let key = rounded(station)
  if not usable(key) or (not always and not keptTime(fromTime)): return false
  let from0 = if always: 0.0 else: fromTime
  let at = slot(rules, key, component, kind, always, from0)
  if not sameSlot(rules, at, key, component, kind, always, from0): return false
  rules.list.delete(at)
  true

func ruleKey*(rule: TraceRule): RuleKey =
  ## The key of `rule`: its station rounded, and `fromTime` 0 for an `always` rule.
  RuleKey(station: rounded(rule.station), component: rule.component, kind: rule.kind,
    always: rule.always, fromTime: if rule.always: 0.0 else: rule.fromTime)

func ruleKey*(station: StationKey; component: int; kind: RuleKind; fromTime: float64;
    always = false): RuleKey =
  ## The key of the entry `forget` takes out for these arguments.
  RuleKey(station: rounded(station), component: component, kind: kind, always: always,
    fromTime: if always: 0.0 else: fromTime)

func valid(k: RuleKey): bool =
  usable(k.station) and k.component in 0 .. 255 and (k.always or keptTime(k.fromTime))

func cmpKeys(a, b: RuleKey): int =
  result = cmpKey(a.station, b.station)
  if result == 0: result = cmp(a.component, b.component)
  if result == 0: result = cmp(ord(a.kind), ord(b.kind))
  if result == 0: result = cmp(ord(not a.always), ord(not b.always))
  if result == 0 and not a.always: result = cmpFloat(a.fromTime, b.fromTime)

func changeGroup*(rules: var TraceRules; keys: openArray[RuleKey];
    action: RuleAction): GroupResult =
  ## Validates `keys` before merging them with the sorted list in one pass. Publishes the
  ## result only when every key matches. `raSetOn` and `raSetOff` change `on` alone.
  ## Returns `grRefused` for an empty group, an invalid station, component or time, a repeated
  ## key, or a missing entry. Returns `grUnchanged` when every entry already has the requested
  ## `on` value. A station in a key made by hand need not be rounded.
  ## The group never grows the list, so the caps do not apply.
  if keys.len == 0: return grRefused
  var sorted = newSeqOfCap[RuleKey](keys.len)
  for k in keys:
    let r = ruleKey(k.station, k.component, k.kind, k.fromTime, k.always)
    if not valid(r): return grRefused
    sorted.add r
  sorted.sort(cmpKeys)
  for i in 1 ..< sorted.len:
    if cmpKeys(sorted[i - 1], sorted[i]) == 0: return grRefused
  let on = action == raSetOn
  var candidate = newSeqOfCap[TraceRule](rules.len)
  var next = 0
  var changed = false
  for entry in rules:
    if next < sorted.len and cmpRule(entry, sorted[next].station, sorted[next].component,
        sorted[next].kind, sorted[next].always, sorted[next].fromTime) == 0:
      inc next
      case action
      of raRemove:
        changed = true
      of raSetOn, raSetOff:
        changed = changed or entry.on != on
        var updated = entry
        updated.on = on
        candidate.add(updated)
    else:
      candidate.add(entry)

  if next != sorted.len:
    return grRefused
  if not changed:
    return grUnchanged
  rules.list = candidate
  result = grApplied

func inForce*(rules: TraceRules; station: StationKey; component: int; kind: RuleKind;
    time: float64): Option[TraceRule] =
  ## The entry of `kind` for `component` of `station` with the latest `fromTime` not after `time`
  ## (a trace's `shotTime`), else the `always` entry; its `on` says whether the edit holds (a
  ## later `on` false entry ends it). None when no entry applies. For a `time` that is not a
  ## number only the `always` entry applies; a station whose line or point is not a number has
  ## none.
  let key = rounded(station)
  if not usable(key): return none(TraceRule)
  let timed = finite(time)
  looked()
  var i = slot(rules, key, component, kind, true, 0.0)
  while i < rules.list.len and rules.list[i].station == key and
      rules.list[i].component == component and rules.list[i].kind == kind and
      (rules.list[i].always or (timed and rules.list[i].fromTime <= time)):
    result = some(rules.list[i])
    inc i

func alwaysOf*(rules: TraceRules; station: StationKey; component: int;
    kind: RuleKind): Option[TraceRule] =
  ## The `always` entry of `kind` for `component` of `station`, whether or not it is `on`.
  let key = rounded(station)
  if not usable(key): return none(TraceRule)
  let at = slot(rules, key, component, kind, true, 0.0)
  if sameSlot(rules, at, key, component, kind, true, 0.0): some(rules.list[at])
  else: none(TraceRule)

func holds*(rules: TraceRules; station: StationKey; component: int; kind: RuleKind;
    time: float64): bool =
  ## Whether the edit `kind` holds for that trace by a rule: the entry in force is `on`.
  let r = inForce(rules, station, component, kind, time)
  r.isSome and r.get.on

func ruleStation(k: TraceKeys): StationKey =
  StationKey(line: k.rcvLine, point: k.rcvPoint, index: k.rcvIndex)

func holdsFor*(rules: TraceRules; keys: TraceKeys; kind: RuleKind): bool =
  ## `holds` for the trace whose keys are `keys` (its receiver, component and
  ## `shotTime`).
  rules.holds(ruleStation(keys), int(keys.component), kind, keys.shotTime)

func ruleEntries(rules: TraceRules; keys: TraceKeys): array[RuleKind, Option[TraceRule]] =
  ## The entry in force of each kind for the trace with `keys`, in one walk of the entries of
  ## its station and component.
  let key = rounded(ruleStation(keys))
  if not usable(key): return
  let time = keys.shotTime
  let timed = finite(time)
  let comp = int(keys.component)
  looked()
  var i = slot(rules, key, comp, rkReversed, true, 0.0)
  while i < rules.list.len and rules.list[i].station == key and rules.list[i].component == comp:
    if rules.list[i].always or (timed and rules.list[i].fromTime <= time):
      result[rules.list[i].kind] = some(rules.list[i])
    inc i

func markOf*(rules: TraceRules; keys: TraceKeys): RuleMark =
  ## The kinds a rule holds for the trace with `keys` (`trace` is left 0) and since when.
  let en = rules.ruleEntries(keys)
  for kind in RuleKind:
    if en[kind].isSome and en[kind].get.on:
      result.kinds.incl kind
      result.since[kind] = en[kind].get.fromTime
      if en[kind].get.always: result.everywhere.incl kind

proc markWords*(m: RuleMark; utc: proc (t: float64): string {.nimcall.}): seq[string] =
  ## One sentence per edit the rule mark `m` holds, for the status bar and the headers:
  ## "killed from <time> on by a project rule", "polarity reversed from ...", "excluded from
  ## the plot's filters from ...", "filtered by its own filter from ...". A rule with no start
  ## says "in all records" instead of "from <time> on". `utc` writes a time.
  for kind in RuleKind:
    if kind in m.kinds:
      let what = case kind
        of rkReversed: "polarity reversed"
        of rkKilled: "killed"
        of rkExcluded: "excluded from the plot's filters"
        of rkFilter: "filtered by its own filter"
      result.add what & (if kind in m.everywhere: " in all records"
        else: " from " & utc(m.since[kind]) & " on") & " by a project rule"

proc ruleWords*(rules: TraceRules; keys: TraceKeys; utc: proc (t: float64): string {.nimcall.}):
    seq[string] =
  ## `markWords` of the rules that hold for the trace with `keys`.
  rules.markOf(keys).markWords(utc)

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

func ruleCounts*(rules: TraceRules): array[RuleKind, int] =
  ## How many receivers' components each kind of rule holds for at some time: those with an
  ## entry of that kind that is `on`.
  var i = 0
  while i < rules.list.len:
    let first = rules.list[i]
    var on = false
    while i < rules.list.len and rules.list[i].station == first.station and
        rules.list[i].component == first.component and rules.list[i].kind == first.kind:
      on = on or rules.list[i].on
      inc i
    if on: inc result[first.kind]

func anyFilter*(rules: TraceRules): bool =
  ## Whether an entry gives an own filter (a read then keeps whole traces).
  for r in rules.list:
    if r.kind == rkFilter and r.on: return true

type FilterPatch = object
  trace: int
  setSpec, instead: bool
  filter: OwnFilter

proc effectiveEdits*(rules: TraceRules; file: SeismicFile; e: FileEdits;
    traces: Slice[int]): EffectiveEdits =
  ## The file's own edits (`e`) of `traces` with the rules' folded in: for the three flags
  ## the file's OR the rule's (a trace reversed by both is reversed once; reverse-all of the
  ## file then combines with it exactly as with a per-trace reversal of the file, both ways
  ## being as recorded, so a rule's reversal is never silent and never doubled). Own filters
  ## are those `plotFiltersIn` gives; a rule's filter is added on a trace the file keeps no
  ## filter on (the file's own wins), and a trace a rule excludes runs its filter instead of
  ## the plot's. With no entries, or a file without keys, nothing is walked. Otherwise one
  ## pass over `traces`, and the lists are merged, not inserted into.
  result.reversed = e.listIn(teReversed, traces)
  result.killed = e.listIn(teKilled, traces)
  result.excluded = e.listIn(teExcluded, traces)
  result.own = e.plotFiltersIn(traces)
  if rules.len == 0 or not file.hasKeys: return
  inc effectivePasses
  var rr, rk, rx: seq[int]
  var patches: seq[FilterPatch]
  for t in max(traces.a, 0) .. min(traces.b, file.len - 1):
    if isSeismic(file.index, t):
      let keys = file.traceKeys(t)
      var mark = rules.markOf(keys)
      if mark.kinds != {}:
        mark.trace = t
        result.ruled.add mark
        if rkReversed in mark.kinds: rr.add t
        if rkKilled in mark.kinds: rk.add t
        if rkExcluded in mark.kinds: rx.add t
        let setSpec = rkFilter in mark.kinds and not e.hasFilter(t)
        if setSpec or rkExcluded in mark.kinds:
          var p = FilterPatch(trace: t, setSpec: setSpec, instead: rkExcluded in mark.kinds)
          if setSpec:
            p.filter = rules.inForce(ruleStation(keys), int(keys.component), rkFilter,
              keys.shotTime).get.filter
          patches.add p
  result.reversed = sortedUnion(result.reversed, rr)
  result.killed = sortedUnion(result.killed, rk)
  result.excluded = sortedUnion(result.excluded, rx)
  if patches.len == 0: return
  var merged = newSeqOfCap[FilterEntry](result.own.len + patches.len)
  var i = 0
  var j = 0
  while i < result.own.len or j < patches.len:
    if j >= patches.len or (i < result.own.len and result.own[i].trace < patches[j].trace):
      merged.add result.own[i]
      inc i
    else:
      let p = patches[j]
      var entry = FilterEntry(trace: p.trace)
      var existed = false
      if i < result.own.len and result.own[i].trace == p.trace:
        entry = result.own[i]
        existed = true
        inc i
      if p.setSpec: # (an entry that existed is an exclusion's: it has no filter yet)
        entry.filter.spec = p.filter.spec
        if not existed: entry.filter.place = p.filter.place
      if p.instead: entry.filter.place = fpInstead
      merged.add entry
      inc j
  result.own = merged

func markAt*(e: EffectiveEdits; trace: int): Option[RuleMark] =
  ## The rule mark of file trace `trace`, when a rule edits it.
  var lo = 0
  var hi = e.ruled.high
  while lo <= hi:
    let mid = (lo + hi) shr 1
    if e.ruled[mid].trace == trace: return some(e.ruled[mid])
    elif e.ruled[mid].trace < trace: lo = mid + 1
    else: hi = mid - 1

func ownFilterAt*(e: EffectiveEdits; trace: int): tuple[has: bool; filter: OwnFilter] =
  ## The own filter file trace `trace` runs (`e.own`'s entry), found by halving: none when
  ## it has none.
  var lo = 0
  var hi = e.own.high
  while lo <= hi:
    let mid = (lo + hi) shr 1
    if e.own[mid].trace == trace: return (true, e.own[mid].filter)
    elif e.own[mid].trace < trace: lo = mid + 1
    else: hi = mid - 1

type FoldedEdits* = object
  ## The file's own edits with the rules' folded in, for a writer that takes a `FileEdits`.
  edits*: FileEdits ## as shown: every effective edit of `effectiveEdits` is in it
  ruleKilled*, ruleReversed*: seq[int]
    ## the traces a rule kills or reverses that the file's own edits do not, ascending
  ruleFiltered*, ruleExcluded*: seq[int]
    ## the traces a rule gives its filter (the file gives them none) or excludes from the
    ## plot's filters that the file's own edits do not, ascending

proc foldedEdits*(rules: TraceRules; file: SeismicFile; e: FileEdits): FoldedEdits =
  ## `e` with the rules' edits made the file's own, on a copy (the history of the copy is
  ## nothing to keep): what `effectiveEdits` says of all of `file`'s traces, in the form
  ## the writers and the name makers read (`has`, `effectivelyReversed`, `plotFiltersIn`).
  ## Without entries, or a file without keys, `e` itself.
  result.edits = e
  if rules.len == 0 or not file.hasKeys: return
  let eff = rules.effectiveEdits(file, e, 0 ..< file.len)
  if eff.ruled.len == 0: return
  for m in eff.ruled:
    if rkKilled in m.kinds and not e.has(teKilled, m.trace): result.ruleKilled.add m.trace
    if rkReversed in m.kinds and not e.has(teReversed, m.trace):
      result.ruleReversed.add m.trace
    if rkFilter in m.kinds and not e.hasFilter(m.trace): result.ruleFiltered.add m.trace
    if rkExcluded in m.kinds and not e.has(teExcluded, m.trace):
      result.ruleExcluded.add m.trace
  discard result.edits.change(teReversed, eff.reversed, true, keep = false)
  discard result.edits.change(teKilled, eff.killed, true, keep = false)
  discard result.edits.change(teExcluded, eff.excluded, true, keep = false)
  var groups: seq[tuple[filter: OwnFilter; traces: seq[int]]]
  var j = 0
  for m in eff.ruled:
    if rkFilter in m.kinds and not e.hasFilter(m.trace):
      while eff.own[j].trace < m.trace: inc j
      let f = eff.own[j].filter
      var at = -1
      for k in 0 ..< groups.len:
        if groups[k].filter == f: at = k
      if at < 0:
        groups.add (f, @[m.trace])
      else:
        groups[at].traces.add m.trace
  for g in groups:
    discard result.edits.setOwnFilters(g.traces, g.filter, keep = false)
