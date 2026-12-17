## The rows of the Trace rules window (`view/ruleslist`): the words of each cell, the sorts
## (stations and components as numbers, "All records" before the dated rules, ties kept in
## the list's order, either way), the count line, the empty list, and that the remove command
## takes exactly the entry of its row away, an all-records entry and a dated one.
##
## Seen to fail: with the station column sorted as text, "stations sort as numbers" failed
## ("12/1007" before "2/5"); with `forgetCommand` leaving `ruleAlways` unset, "an
## all-records entry is removed" failed.
## With revision invalidation skipped, "a same-length replacement clears every tick" failed.
## With key membership ignored, "unselected rows are skipped" failed.

import std/[assertions, strutils]
import parseSEG/model/traceindex
import viewSEG/core/[state, tracerules]
import viewSEG/view/ruleslist

proc rule(line, point: float64; comp: int; kind: RuleKind; always: bool;
    at = 0.0; on = true): TraceRule =
  TraceRule(station: stationKey(line, point, 1), component: comp, kind: kind, on: on,
    always: always, fromTime: at)

proc build(): TraceRules =
  for r in [rule(12, 1007, 2, rkKilled, false, 1.7e9),
      rule(2, 5, 1, rkReversed, true),
      rule(2, 5, 2, rkExcluded, false, 1.6e9, on = false),
      rule(2, 5, 2, rkFilter, true)]:
    doAssert result.put(r)

proc main*() =
  block empty:
    let rows = ruleRows(TraceRules())
    doAssert rows.len == 0
    doAssert EmptyWords == "No trace rules in this project."

  block words:
    let rows = ruleRows(build())
    doAssert rows.len == 4
    doAssert rows[0].station == "2/5" and rows[0].component == "1"
    doAssert rows[0].what == "Reversed" and rows[0].applies == "All records"
    var found = false
    for r in rows:
      if r.what == "Ends excluded":
        found = true
        doAssert r.applies == "From " & utcWords(1.6e9) & " on", r.applies
      if r.rule.kind == rkFilter:
        doAssert r.what.startsWith("Filter: "), r.what
    doAssert found, "an entry that ends an edit says so"
    doAssert historyLabel("Undo rules", 0) == "Undo rules (0)"
    doAssert historyLabel("Undo rules", 2, "agent: kill 1001/101") ==
      "Undo rules: agent: kill 1001/101 (2)"
    doAssert historyLabel("Redo rules", 1, "Remove 3 rules") == "Redo rules: Remove 3 rules (1)"
    doAssert countWords(1) == "1 trace rule in this project."
    doAssert countWords(4) == "4 trace rules in this project."

  block sorting:
    var rows = ruleRows(build())
    rows.sortRows(rcStation)
    doAssert rows[^1].station == "12/1007", "stations sort as numbers"
    rows.sortRows(rcStation, descending = true)
    doAssert rows[0].station == "12/1007"
    rows.sortRows(rcComponent)
    doAssert rows[0].component == "1" and rows[^1].component == "2"
    rows.sortRows(rcApplies)
    doAssert rows[0].rule.always and rows[1].rule.always and not rows[2].rule.always
    doAssert rows[2].rule.fromTime == 1.6e9 and rows[3].rule.fromTime == 1.7e9
    rows.sortRows(rcApplies, descending = true)
    doAssert rows[0].rule.fromTime == 1.7e9
    rows.sortRows(rcRule)
    doAssert rows[0].rule.kind == rkReversed and rows[^1].rule.kind == rkFilter
    # ties keep the list's order, whichever way the sort runs
    var tied = ruleRows(build())
    tied.sortRows(rcComponent, descending = true)
    doAssert tied[0].rule.kind == rkExcluded and tied[1].rule.kind == rkFilter and
      tied[2].rule.kind == rkKilled, "ties keep the list's order"

  block forgetting:
    var rules = build()
    for row in ruleRows(rules):
      var left = rules
      let n = left.len
      doAssert left.forget(row.rule.station, row.rule.component, row.rule.kind,
        row.rule.fromTime, row.rule.always), "the entry of the row is there"
      doAssert left.len == n - 1
      let c = forgetCommand(row.rule)
      doAssert c.kind == ckTraceRule and c.ruleForget
      doAssert c.ruleAlways == row.rule.always, "an all-records entry is removed"
      doAssert c.ruleFrom == (if row.rule.always: 0.0 else: row.rule.fromTime)
      doAssert c.ruleKind == row.rule.kind and c.ruleComponent == row.rule.component

  block selecting:
    var rules: TraceRules
    doAssert rules.put(rule(2, 5, 1, rkKilled, true))
    doAssert rules.put(rule(2, 5, 1, rkKilled, false))
    let rows = ruleRows(rules)
    let all = ruleKey(rows[0].rule)
    let dated = ruleKey(rows[1].rule)
    var selection: RuleSelection
    selection.syncRevision(1)
    doAssert selection.len == 0
    doAssert selection.selectedKeys(rows).len == 0, "unselected rows are skipped"
    selection.incl(all)
    selection.incl(all)
    doAssert selection.len == 1, "selecting twice adds only one tick"
    doAssert all in selection and dated notin selection, "dated zero has its own tick"
    selection.excl(dated)
    doAssert selection.selectedKeys(rows) == @[all], "unselecting dated zero keeps All records"
    selection.incl(dated)
    selection.excl(all)
    doAssert selection.selectedKeys(rows) == @[dated], "unselecting removes only its key"
    selection.clear()
    doAssert selection.len == 0 and dated notin selection

  block replacement:
    var rules = build()
    let before = ruleRows(rules)
    let removed = before[0].rule
    let kept = ruleKey(before[1].rule)
    var selection: RuleSelection
    selection.syncRevision(1)
    selection.incl(ruleKey(removed))
    selection.incl(kept)
    doAssert rules.forget(removed.station, removed.component, removed.kind,
      removed.fromTime, removed.always)
    doAssert rules.put(rule(1, 1, 1, rkKilled, true))
    let after = ruleRows(rules)
    doAssert after.len == before.len
    selection.syncRevision(2)
    doAssert selection.len == 0 and kept notin selection and
      selection.selectedKeys(after).len == 0, "a same-length replacement clears every tick"

  echo "truleslist: ok"

when isMainModule:
  main()
