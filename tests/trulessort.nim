## The Trace rules window's sort order, kept in the window book (`layout.nif`,
## `(windows (rules (order column [down])))`).
##
## Round trip through a saved layout; nothing chosen is its own state (the table's
## default stands, nothing is written); a setting given in part changes only the
## field given; an agent's change below level keep lasts the session and is not
## written, keep is, and a flush reaches `layout.nif`; opening a project does not
## carry the user's sort over. Switching from one open project to another carries
## no sort across: each project shows its own, or none. No window is drawn here.
##
## Seen to fail: with the writer leaving out the `(rules ...)` node, a saved
## layout had no `(windows (rules (order`; with the reader skipping it, the
## round trip lost the order; with an agent's look writing `keptWindows`, the
## user's file changed. Seen: with the writer leaving it out, "a saved layout had no
## (windows (rules (order"; with the reader not knowing `(rules`, "(rules ...) in (windows)
## is not known".
## With ticks applied to the old row positions, reversing the sort changed the selected keys.
## Clearing on every revision sync also lost the ticks after reversing the sort.

import std/[assertions, json, options, os, strutils]
import parseSEG/model/traceindex
import viewSEG/core/[layouts, project, state]
from viewSEG/core/tracerules import TraceRule, TraceRules, put, rkKilled, ruleKey
import viewSEG/remote/tools
import viewSEG/view/ruleslist
import utils/waiting

func squeezed(s: string): string =
  for c in s:
    if c notin {' ', '\n', '\r', '\t'}: result.add c

proc start(dir: string): AppState =
  createDir(dir)
  result = initAppState()
  result.keepLayoutsIn(dir, [])

proc rulesBook(column: RulesColumn; descending = false): WindowBook =
  result.apply(widRules, WindowPatch(
    rulesOrder: some(RulesOrder(column: column, descending: descending))))

proc setOrder(st: var AppState; column: RulesColumn; descending = false;
    origin = coWindow) =
  st.apply Command(kind: ckWindows, origin: origin, window: widRules,
    windowPatch: WindowPatch(
      rulesOrder: some(RulesOrder(column: column, descending: descending))))

proc main*() =
  block selectionFollowsSort:
    var rules: TraceRules
    for (point, component) in [(1.0, 1), (2.0, 1), (3.0, 1), (4.0, 2)]:
      doAssert rules.put(TraceRule(station: StationKey(line: 1, point: point, index: 1),
        component: component, kind: rkKilled, on: true, always: true))
    var rows = ruleRows(rules)
    rows.sortRows(rcComponent)
    let first = ruleKey(rows[0].rule)
    let third = ruleKey(rows[2].rule)
    let last = ruleKey(rows[3].rule)
    var selection: RuleSelection
    selection.syncRevision(1)
    selection.incl(third)
    selection.incl(last)
    selection.incl(first)
    doAssert selection.selectedKeys(rows) == @[first, third, last],
      "selected keys follow ascending rows and skip the unticked tie"
    rows.sortRows(rcComponent, descending = true)
    selection.syncRevision(1)
    doAssert selection.selectedKeys(rows) == @[last, first, third],
      "reversing the sort keeps the same ticks in the new row order"

  block roundTrip:
    let l = Layout(name: "R", imgui: "[Window][x]\n", windows: rulesBook(rucApplies, true))
    let text = squeezed(layoutDocument(l))
    doAssert "(windows(files)(rules(orderappliesdown)))" in text,
      "a saved layout had no (windows (rules (order: " & text
    var problems: seq[string]
    let back = readLayout(layoutDocument(l), "x.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back == l, "the Trace rules order did not round-trip"
    doAssert back.windows.rules.order ==
      some(RulesOrder(column: rucApplies, descending: true))

  block withRecords:
    # the two windows' sorts are separate settings, written and read side by side
    var l = Layout(name: "B", imgui: "x", windows: rulesBook(rucRule))
    l.windows.apply(widRecords, WindowPatch(
      recordsOrder: some(RecordsOrder(column: rscAux, descending: true))))
    var problems: seq[string]
    let back = readLayout(layoutDocument(l), "x.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back == l, "the Records and rules orders did not round-trip together"
    doAssert back.windows.records.order == some(RecordsOrder(column: rscAux, descending: true))
    doAssert back.windows.rules.order == some(RulesOrder(column: rucRule))
    var b = l.windows
    b.apply(widRules, WindowPatch(rulesOrder: some(RulesOrder(column: rucApplies))))
    doAssert b.records == l.windows.records, "a rules patch changed the Records order"

  block nothingChosen:
    let plain = squeezed(layoutDocument(Layout(imgui: "x")))
    doAssert "rules" notin plain, "nothing chosen wrote a rules node: " & plain
    let said = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (files (filter \"a\"))))"
    var problems: seq[string]
    doAssert readLayout(said, "said.nif", problems).windows.rules.order.isNone
    doAssert problems.len == 0, $problems
    # the station column upwards, chosen, is not nothing chosen
    let chosen = rulesBook(rucStation)
    doAssert chosen != WindowBook(), "station upwards chosen reads as nothing chosen"
    var l = Layout(name: "P", imgui: "x", windows: chosen)
    doAssert "(ordersplace)" notin squeezed(layoutDocument(l))
    doAssert "(rules(orderstation))" in squeezed(layoutDocument(l))
    let back = readLayout(layoutDocument(l), "x.nif", problems)
    doAssert back.windows.rules.order == some(RulesOrder()), "station upwards was lost"

  block partial:
    var b = rulesBook(rucRule, true)
    let given = b.given(widRules, WindowPatch(rulesOrder: some(RulesOrder())))
    doAssert given.rulesOrder == some(RulesOrder(column: rucRule, descending: true)),
      "a partial order was not prefilled from the book"
    let empty = WindowBook().given(widRules, WindowPatch(rulesOrder: some(RulesOrder())))
    doAssert empty.rulesOrder == some(RulesOrder()), "the prefill is not the default"
    doAssert b.given(widRules, WindowPatch()).rulesOrder.isNone
    b.apply(widRules, WindowPatch(rulesOrder: some(RulesOrder(column: rucRule))))
    doAssert not b.rules.order.get.descending
    b.apply(widRules, WindowPatch())
    doAssert b.rules.order.get.column == rucRule, "an empty patch changed the book"
    b.apply(widFiles, WindowPatch(filter: some("x")))
    doAssert b.rules.order.get.column == rucRule, "a Files patch changed the Trace rules order"

  block damaged:
    var problems: seq[string]
    let bad = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (rules (order nope))))"
    doAssert readLayout(bad, "bad.nif", problems).windows == WindowBook()
    doAssert problems.len == 1 and "not a Trace rules column" in problems[0], $problems
    problems.setLen 0
    let odd = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (rules (order applies) (colour red))))"
    doAssert readLayout(odd, "odd.nif", problems).windows == rulesBook(rucApplies)
    doAssert problems.len == 1 and "(rules)" in problems[0], $problems

  let tmp = getTempDir() / ("viewseg_trulessort_" & $getCurrentProcessId())
  removeDir(tmp)
  createDir(tmp)

  block agentLevels:
    let cfg = tmp / "agent"
    var st = start(cfg)
    st.agentLevel = alLook
    let rev = st.windowsRevision
    setOrder(st, rucRule, true, coAgent)
    doAssert st.windowsRevision != rev
    doAssert st.windows == rulesBook(rucRule, true)
    doAssert st.keptWindows == WindowBook(), "look wrote what a save keeps"
    st.agentLevel = alChange
    setOrder(st, rucComponent, false, coAgent)
    doAssert st.windows.rules.order.get.column == rucComponent
    doAssert st.keptWindows == WindowBook(), "change wrote what a save keeps"
    st.flushFiles()
    doAssert not fileExists(cfg / LayoutFileName) or
      "rules" notin squeezed(readFile(cfg / LayoutFileName)),
      "an agent below keep reached layout.nif"
    st.agentLevel = alKeep
    setOrder(st, rucRule, true, coAgent)
    doAssert st.keptWindows == rulesBook(rucRule, true), "keep did not write the order"
    st.flushFiles()
    doAssert "(rules(orderruledown))" in squeezed(readFile(cfg / LayoutFileName))
    st.shutdown()

  block agentPartial:
    # an order given in part (one field) changes only the field given
    var st = start(tmp / "partial")
    st.agentLevel = alKeep
    let fe = Frontend()
    proc agent(st: var AppState; patch: JsonNode) =
      var applied = false
      let command = %*{"kind": "window settings", "window": "rules", "windowPatch": patch}
      let answer = st.runCommand(fe, $command, applied)
      doAssert applied, $command & ": " & answer
    setOrder(st, rucComponent, true)
    agent(st, %*{"rulesOrder": {"descending": false}})
    doAssert st.windows == rulesBook(rucComponent), "a partial order reset the column"
    agent(st, %*{"rulesOrder": {"column": "rule"}})
    doAssert st.windows == rulesBook(rucRule), "a partial order reset the direction"
    setOrder(st, rucRule, true)
    agent(st, %*{"rulesOrder": {"column": "applies"}})
    doAssert st.windows == rulesBook(rucApplies, true), "a column alone dropped the direction"
    st.shutdown()

  block project:
    let cfg = tmp / "user"
    let field = tmp / "field"
    let job = tmp / "Job"
    createDir(field)
    var st = start(cfg)
    setOrder(st, rucRule, true)
    st.flushFiles()
    st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
    doAssert settle(st, st.inProject), "the project did not open"
    doAssert st.windows.rules.order.isNone, "the user's sort was shown in the project"
    setOrder(st, rucApplies)
    st.flushFiles()
    doAssert "(rules(orderapplies))" in squeezed(readFile(job / ProjectLayoutName))
    st.apply Command(kind: ckCloseProject)
    doAssert settle(st, not st.inProject), "the project did not close"
    doAssert st.windows.rules.order == some(RulesOrder(column: rucRule, descending: true)),
      "the project's sort was carried over / the user's did not come back"
    st.shutdown()

  block projectSwitch:
    # one open project to another: each shows its own order, or none
    let cfg = tmp / "switch"
    let field = tmp / "switch-field"
    let jobA = tmp / "JobA"
    let jobB = tmp / "JobB"
    createDir(field)
    var st = start(cfg)
    st.apply Command(kind: ckNewProject, projectPath: jobA, dataFolders: @[field])
    doAssert settle(st, st.inProject and st.project.dir == jobA), "project A did not open"
    setOrder(st, rucApplies, true)
    st.flushFiles()
    doAssert "(rules(orderappliesdown))" in squeezed(readFile(jobA / ProjectLayoutName))
    st.apply Command(kind: ckNewProject, projectPath: jobB, dataFolders: @[field])
    doAssert settle(st, st.inProject and st.project.dir == jobB), "project B did not open"
    doAssert st.windows.rules.order.isNone, "A's sort was carried into B"
    st.flushFiles()
    if fileExists(jobB / ProjectLayoutName):
      doAssert "rules" notin squeezed(readFile(jobB / ProjectLayoutName)),
        "switching wrote a rules sort into B"
    setOrder(st, rucRule)
    st.flushFiles()
    doAssert "(rules(orderrule))" in squeezed(readFile(jobB / ProjectLayoutName))
    st.apply Command(kind: ckOpenProject, projectPath: jobA)
    doAssert settle(st, st.inProject and st.project.dir == jobA), "project A did not reopen"
    doAssert st.windows.rules.order == some(RulesOrder(column: rucApplies, descending: true)),
      "B's sort was carried into A / A's did not come back"
    doAssert "(rules(orderappliesdown))" in squeezed(readFile(jobA / ProjectLayoutName))
    doAssert "orderrule" notin squeezed(readFile(jobA / ProjectLayoutName))
    st.apply Command(kind: ckOpenProject, projectPath: jobB)
    doAssert settle(st, st.inProject and st.project.dir == jobB), "project B did not reopen"
    doAssert st.windows.rules.order == some(RulesOrder(column: rucRule)),
      "A's sort was carried back into B"
    st.shutdown()
  removeDir(tmp)

when isMainModule:
  main()
