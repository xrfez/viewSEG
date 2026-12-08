## The words a trace rule is listed in: the edit, and where it applies. The Trace rules
## window's cells and the agent's `traceRules` state say it the same way.

import std/strutils
import processing, state, tracerules

func ruleWords*(rule: TraceRule): string =
  ## The edit, as a cell says it: "Reversed", "Killed", "Excluded", "Filter: <the filter>";
  ## an entry that ends the edit from its time on says "Ends reversed", and so on.
  let name = case rule.kind
    of rkReversed: "reversed"
    of rkKilled: "killed"
    of rkExcluded: "excluded"
    of rkFilter: "filter"
  let tail = if rule.kind == rkFilter: ": " & filterWords(rule.filter) else: ""
  if rule.on: capitalizeAscii(name) & tail
  else: "Ends " & name & tail

proc appliesWords*(rule: TraceRule): string =
  ## "All records", or "From <the record's time, in UTC> on" as the trace menu words it.
  if rule.always: "All records" else: "From " & utcWords(rule.fromTime) & " on"
