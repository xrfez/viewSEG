## The rows of the Trace rules window: one per entry of the project's trace rules, worded
## as the trace menu words them, in the order a header asks for, and the command that takes
## an entry away. Drawing lives in the frontend; nothing here needs a toolkit.
## Selection keeps canonical keys through sorting and clears them on a revision change.

import std/[algorithm, hashes, options, sets, strutils]
import ../core/[rulewords, state, stationmoves, tracerules]
export rulewords

const
  ClearSelectionLabel* = "Clear selection"
    ## The button that clears the ticks without changing the rules.
  RemoveSelectedLabel* = "Remove selected"
    ## The button that takes every ticked rule away in one edit.
  SetOnLabel* = "Set on"
    ## The button that turns every ticked rule on in one edit.
  SetOffLabel* = "Set off"
    ## The button that turns every ticked rule off in one edit.
  UndoRulesLabel* = "Undo rules"
    ## The button that takes back the newest trace-rule edit.
  RedoRulesLabel* = "Redo rules"
    ## The button that puts back the newest undone trace-rule edit.
  EmptyWords* = "No trace rules in this project."
  RemoveLabel* = "Remove"
  RemoveTip* = "Take this rule away. The traces it held for go back to their own file edits, " &
    "or to the rule before it."
  RuleListTip* = "Every trace rule of the project: a receiver's component reversed, killed, " &
    "left out of the plot's filters or given a filter of its own, in all records or from a " &
    "record's time on. Rules are made in the plot's right-click menu."

  MovesEmptyWords* = "No receiver station is moved. Right-click a trace in the Seismic window " &
    "and choose a move under Map."
  MoveRemoveTip* = "Take this move away: the station's position from the survey or the " &
    "headers holds again"
  MoveColumns* = ["Receiver", "From", "Position", "Note"]
    ## The moves table's headers, before its Remove column.

type
  RuleColumn* = enum
    ## The columns, in the order the table shows them.
    rcStation = "Station", rcComponent = "Component", rcRule = "Rule", rcApplies = "Applies"

  RuleRow* = object
    rule*: TraceRule                              ## the entry
    station*, component*, what*, applies*: string ## the cells' words

  RuleSelection* = object ## A set of canonical rule keys for one rules revision.
    keys: HashSet[RuleKey]
    revision: int

proc incl*(selection: var RuleSelection; key: RuleKey) {.inline.} =
  ## Selects a key produced by `ruleKey` for the current list.
  selection.keys.incl(key)

proc excl*(selection: var RuleSelection; key: RuleKey) {.inline.} =
  ## Unselects a key. A key that is already unticked has no effect.
  selection.keys.excl(key)

proc clear*(selection: var RuleSelection) {.inline.} =
  ## Clears all ticks for the current revision.
  selection.keys.clear()

func len*(selection: RuleSelection): int {.inline.} =
  ## Returns the number of selected keys.
  selection.keys.len

func contains*(selection: RuleSelection; key: RuleKey): bool {.inline.} =
  ## Returns whether the canonical key is selected.
  key in selection.keys

proc syncRevision*(selection: var RuleSelection; revision: int) =
  ## Call with the current rules revision before using the selection with the list.
  ## A new revision clears every tick. Sorting uses the same revision.
  if selection.revision != revision:
    selection.clear()
    selection.revision = revision

proc ruleRows*(rules: TraceRules): seq[RuleRow] =
  ## One row for each entry, in the list's own order (station, component, kind, time).
  result = newSeqOfCap[RuleRow](rules.len)
  for r in rules:
    result.add RuleRow(rule: r, station: stationWords(r.station),
      component: $r.component, what: ruleWords(r), applies: appliesWords(r))

func cmpFloat(a, b: float64): int =
  if a < b: -1 elif a > b: 1 else: 0

func cmpRows(a, b: RuleRow; by: RuleColumn): int =
  ## Stations and components sort as numbers, the edit by kind then wording, the start with
  ## "All records" first, then by time.
  let (x, y) = (a.rule, b.rule)
  case by
  of rcStation:
    result = cmpFloat(x.station.line, y.station.line)
    if result == 0: result = cmpFloat(x.station.point, y.station.point)
    if result == 0: result = cmp(x.station.index, y.station.index)
  of rcComponent:
    result = cmp(x.component, y.component)
  of rcRule:
    result = cmp(ord(x.kind), ord(y.kind))
    if result == 0: result = cmp(ord(not x.on), ord(not y.on))
    if result == 0: result = cmp(a.what, b.what)
  of rcApplies:
    result = cmp(ord(not x.always), ord(not y.always))
    if result == 0: result = cmpFloat(x.fromTime, y.fromTime)

proc sortRows*(rows: var seq[RuleRow]; by: RuleColumn; descending = false) =
  ## Sorts `rows` by column `by`. Rows that tie keep the order they had (the sort is stable
  ## whichever way it runs).
  rows.sort(proc (a, b: RuleRow): int = cmpRows(a, b, by),
    if descending: Descending else: Ascending)

func selectedKeys*(selection: RuleSelection; rows: seq[RuleRow]): seq[RuleKey] =
  ## Returns the selected keys in the current display order of `rows`.
  result = newSeqOfCap[RuleKey](selection.len)
  for row in rows:
    let key = ruleKey(row.rule)
    if key in selection:
      result.add(key)

func countWords*(n: int): string =
  ## "1 trace rule in this project." or "3 trace rules in this project."
  $n & (if n == 1: " trace rule" else: " trace rules") & " in this project."

func selectedWords*(n: int): string =
  ## "No rules ticked." or "2 rules ticked."
  if n == 0: "No rules ticked." else: $n & (if n == 1: " rule" else: " rules") & " ticked."

func historyLabel*(label: string; count: int; said = ""): string =
  ## "Undo rules: Remove 3 rules (2)", or "Undo rules (0)" when nothing is named.
  if said.len == 0: label & " (" & $count & ")"
  else: label & ": " & said & " (" & $count & ")"

func forgetCommand*(rule: TraceRule): Command =
  ## The command that takes `rule` away: the one the trace menu's "Remove this rule" (and the
  ## ticked "All records" row) sends.
  Command(kind: ckTraceRule, ruleLine: rule.station.line, rulePoint: rule.station.point,
    ruleIndex: int(rule.station.index), ruleComponent: rule.component, ruleKind: rule.kind,
    ruleAlways: rule.always, ruleFrom: if rule.always: 0.0 else: rule.fromTime,
    ruleForget: true)

proc moveCells*(m: StationMove; unit: string): array[MoveColumns.len, string] =
  ## The cells of one station move: the receiver (line/point, and its index above 1), the time
  ## it holds from ("All records" or a UTC time), the position (with the survey's unit and the
  ## elevation when one was given) and the note.
  [stationWords(m.station),
    if m.fromTime.isSome: "From " & utcWords(m.fromTime.get) & " on" else: "All records",
    "X " & formatFloat(m.x, ffDecimal, 2) & ", Y " & formatFloat(m.y, ffDecimal, 2) &
      (if unit.len > 0: " " & unit else: "") &
      (if m.elev.isSome: ", elevation " & formatFloat(m.elev.get, ffDecimal, 2) else: ""),
    m.note]

func moveCountWords*(n: int): string =
  ## "1 station move in this project." or "3 station moves in this project."
  $n & (if n == 1: " station move" else: " station moves") & " in this project."
