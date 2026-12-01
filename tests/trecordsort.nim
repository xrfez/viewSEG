## The Records window's sort order, kept in the window book (`layout.nif`,
## `(windows (records (order column [down])))`).
##
## Round trip through a saved layout; nothing chosen is its own state (the table's
## default stands, nothing is written); a setting given in part changes only the
## field given; an agent's change below level keep lasts the session and is not
## written, keep is, and a flush reaches `layout.nif`; opening a project does not
## carry the user's sort over. Switching from one open project to another carries
## no sort across: each project shows its own, or none. No window is drawn here.
##
## Seen to fail: with the writer leaving out the `(records ...)` node, a saved
## layout had no `(windows (records (order`; with the reader skipping it, the
## round trip lost the order; with an agent's look writing `keptWindows`, the
## user's file changed.

import std/[json, options, os, strutils]
import viewSEG/core/[layouts, project, state]
import viewSEG/remote/tools
import utils/waiting

func squeezed(s: string): string =
  for c in s:
    if c notin {' ', '\n', '\r', '\t'}: result.add c

proc start(dir: string): AppState =
  createDir(dir)
  result = initAppState()
  result.keepLayoutsIn(dir, [])

proc recordsBook(column: RecordsColumn; descending = false): WindowBook =
  result.apply(widRecords, WindowPatch(
    recordsOrder: some(RecordsOrder(column: column, descending: descending))))

proc setOrder(st: var AppState; column: RecordsColumn; descending = false;
    origin = coWindow) =
  st.apply Command(kind: ckWindows, origin: origin, window: widRecords,
    windowPatch: WindowPatch(
      recordsOrder: some(RecordsOrder(column: column, descending: descending))))

proc main*() =
  block roundTrip:
    let l = Layout(name: "R", imgui: "[Window][x]\n", windows: recordsBook(rscMissing, true))
    let text = squeezed(layoutDocument(l))
    doAssert "(windows(files)(records(ordermissingdown)))" in text,
      "a saved layout had no (windows (records (order: " & text
    var problems: seq[string]
    let back = readLayout(layoutDocument(l), "x.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back == l, "the Records order did not round-trip"
    doAssert back.windows.records.order ==
      some(RecordsOrder(column: rscMissing, descending: true))

  block nothingChosen:
    let plain = squeezed(layoutDocument(Layout(imgui: "x")))
    doAssert "records" notin plain, "nothing chosen wrote a Records node: " & plain
    let said = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (files (filter \"a\"))))"
    var problems: seq[string]
    doAssert readLayout(said, "said.nif", problems).windows.records.order.isNone
    doAssert problems.len == 0, $problems
    # the place column upwards, chosen, is not nothing chosen
    let chosen = recordsBook(rscPlace)
    doAssert chosen != WindowBook(), "place upwards chosen reads as nothing chosen"
    var l = Layout(name: "P", imgui: "x", windows: chosen)
    doAssert "(ordersplace)" notin squeezed(layoutDocument(l))
    doAssert "(records(orderplace))" in squeezed(layoutDocument(l))
    let back = readLayout(layoutDocument(l), "x.nif", problems)
    doAssert back.windows.records.order == some(RecordsOrder()), "place upwards was lost"

  block partial:
    var b = recordsBook(rscDead, true)
    let given = b.given(widRecords, WindowPatch(recordsOrder: some(RecordsOrder())))
    doAssert given.recordsOrder == some(RecordsOrder(column: rscDead, descending: true)),
      "a partial order was not prefilled from the book"
    let empty = WindowBook().given(widRecords, WindowPatch(recordsOrder: some(RecordsOrder())))
    doAssert empty.recordsOrder == some(RecordsOrder()), "the prefill is not the default"
    doAssert b.given(widRecords, WindowPatch()).recordsOrder.isNone
    b.apply(widRecords, WindowPatch(recordsOrder: some(RecordsOrder(column: rscDead))))
    doAssert not b.records.order.get.descending
    b.apply(widRecords, WindowPatch())
    doAssert b.records.order.get.column == rscDead, "an empty patch changed the book"
    b.apply(widFiles, WindowPatch(filter: some("x")))
    doAssert b.records.order.get.column == rscDead, "a Files patch changed the Records order"

  block damaged:
    var problems: seq[string]
    let bad = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (records (order nope))))"
    doAssert readLayout(bad, "bad.nif", problems).windows == WindowBook()
    doAssert problems.len == 1 and "not a Records column" in problems[0], $problems
    problems.setLen 0
    let odd = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (records (order aux) (colour red))))"
    doAssert readLayout(odd, "odd.nif", problems).windows == recordsBook(rscAux)
    doAssert problems.len == 1 and "(records)" in problems[0], $problems

  let tmp = getTempDir() / ("viewseg_trecordsort_" & $getCurrentProcessId())
  removeDir(tmp)
  createDir(tmp)

  block agentLevels:
    let cfg = tmp / "agent"
    var st = start(cfg)
    st.agentLevel = alLook
    let rev = st.windowsRevision
    setOrder(st, rscSeismic, true, coAgent)
    doAssert st.windowsRevision != rev
    doAssert st.windows == recordsBook(rscSeismic, true)
    doAssert st.keptWindows == WindowBook(), "look wrote what a save keeps"
    st.agentLevel = alChange
    setOrder(st, rscRecord, false, coAgent)
    doAssert st.windows.records.order.get.column == rscRecord
    doAssert st.keptWindows == WindowBook(), "change wrote what a save keeps"
    st.flushFiles()
    doAssert not fileExists(cfg / LayoutFileName) or
      "records" notin squeezed(readFile(cfg / LayoutFileName)),
      "an agent below keep reached layout.nif"
    st.agentLevel = alKeep
    setOrder(st, rscSeismic, true, coAgent)
    doAssert st.keptWindows == recordsBook(rscSeismic, true), "keep did not write the order"
    st.flushFiles()
    doAssert "(records(orderseismicdown))" in squeezed(readFile(cfg / LayoutFileName))
    st.shutdown()

  block agentPartial:
    # an order given in part (one field) changes only the field given
    var st = start(tmp / "partial")
    st.agentLevel = alKeep
    let fe = Frontend()
    proc agent(st: var AppState; patch: JsonNode) =
      var applied = false
      let command = %*{"kind": "window settings", "window": "records", "windowPatch": patch}
      let answer = st.runCommand(fe, $command, applied)
      doAssert applied, $command & ": " & answer
    setOrder(st, rscSource, true)
    agent(st, %*{"recordsOrder": {"descending": false}})
    doAssert st.windows == recordsBook(rscSource), "a partial order reset the column"
    agent(st, %*{"recordsOrder": {"column": "dead"}})
    doAssert st.windows == recordsBook(rscDead), "a partial order reset the direction"
    setOrder(st, rscDead, true)
    agent(st, %*{"recordsOrder": {"column": "aux"}})
    doAssert st.windows == recordsBook(rscAux, true), "a column alone dropped the direction"
    st.shutdown()

  block project:
    let cfg = tmp / "user"
    let field = tmp / "field"
    let job = tmp / "Job"
    createDir(field)
    var st = start(cfg)
    setOrder(st, rscDead, true)
    st.flushFiles()
    st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
    doAssert settle(st, st.inProject), "the project did not open"
    doAssert st.windows.records.order.isNone, "the user's sort was shown in the project"
    setOrder(st, rscAux)
    st.flushFiles()
    doAssert "(records(orderaux))" in squeezed(readFile(job / ProjectLayoutName))
    st.apply Command(kind: ckCloseProject)
    doAssert settle(st, not st.inProject), "the project did not close"
    doAssert st.windows.records.order == some(RecordsOrder(column: rscDead, descending: true)),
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
    setOrder(st, rscAux, true)
    st.flushFiles()
    doAssert "(records(orderauxdown))" in squeezed(readFile(jobA / ProjectLayoutName))
    st.apply Command(kind: ckNewProject, projectPath: jobB, dataFolders: @[field])
    doAssert settle(st, st.inProject and st.project.dir == jobB), "project B did not open"
    doAssert st.windows.records.order.isNone, "A's sort was carried into B"
    st.flushFiles()
    if fileExists(jobB / ProjectLayoutName):
      doAssert "records" notin squeezed(readFile(jobB / ProjectLayoutName)),
        "switching wrote a Records sort into B"
    setOrder(st, rscDead)
    st.flushFiles()
    doAssert "(records(orderdead))" in squeezed(readFile(jobB / ProjectLayoutName))
    st.apply Command(kind: ckOpenProject, projectPath: jobA)
    doAssert settle(st, st.inProject and st.project.dir == jobA), "project A did not reopen"
    doAssert st.windows.records.order == some(RecordsOrder(column: rscAux, descending: true)),
      "B's sort was carried into A / A's did not come back"
    doAssert "(records(orderauxdown))" in squeezed(readFile(jobA / ProjectLayoutName))
    doAssert "orderdead" notin squeezed(readFile(jobA / ProjectLayoutName))
    st.apply Command(kind: ckOpenProject, projectPath: jobB)
    doAssert settle(st, st.inProject and st.project.dir == jobB), "project B did not reopen"
    doAssert st.windows.records.order == some(RecordsOrder(column: rscDead)),
      "A's sort was carried back into B"
    st.shutdown()
  removeDir(tmp)

when isMainModule:
  main()
