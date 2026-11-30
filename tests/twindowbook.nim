## The window book: the Files window's sort order and filter text, kept in `layout.nif`.
##
## A layout round-trips with its book. A child this version does not know is
## said and left out of the rewrite. A `(windows)` node over 64 KiB is
## skipped and the arrangement still loads. An unknown order word leaves the
## default. An agent's look or change does not write what a save keeps; keep
## does, and a flush reaches `layout.nif`. A read-only second program changes
## the live book and not the file. Opening a project takes the default book,
## not the user's sort; closing brings the user's back and does not rewrite
## the user's file. The start path is `loadLayoutFile` then `takeWindows`.
##
## Nothing chosen is its own state (`order` is `none`): Name upwards chosen is kept and written,
## and differs from nothing chosen. Seen to fail: with the writer leaving out an order equal to the default,
## `chosenIsNotNothing` found the chosen Name upwards gone after a round trip.
##
## No window is drawn here: the Files window's click is `tests/tguifilessort.nim`.
##
## Seen to fail: with `layoutDocument` not writing `(windows ...)`, a saved
## layout had no window book; with the cap not applied, a 70 KiB node was
## kept; with an agent's look writing `keptWindows`, the user's file changed;
## with a project close copying the live book into the kept one, "the kept
## book became a copy of the live one" and the user's file held
## `(ordermodified)`; with an agent's partial order decoded onto the default order, "a partial order reset the column"; with a patch of the filter writing the whole Files window,
## "a filter patch changed the order"; with the cut at 128 bytes dropped, "a long
## filter was not cut"; with the filter not written, "the filter did not round-trip".

import std/[json, options, os, sequtils, strutils]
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

proc book(column: FilesColumn; descending = false): WindowBook =
  result.apply(widFiles, WindowPatch(
    order: some(FilesOrder(column: column, descending: descending))))

proc setOrder(st: var AppState; column: FilesColumn; descending = false; origin = coWindow) =
  st.apply Command(kind: ckWindows, origin: origin, window: widFiles,
    windowPatch: WindowPatch(order: some(FilesOrder(column: column, descending: descending))))

proc setFilter(st: var AppState; text: string; origin = coWindow) =
  st.apply Command(kind: ckWindows, origin: origin, window: widFiles,
    windowPatch: WindowPatch(filter: some(text)))

proc main*() =
  block filterRoundTrip:
    var l = Layout(name: "F", imgui: "[Window][x]\n", windows: book(fscSize, true))
    l.windows.apply(widFiles, WindowPatch(filter: some("shot \"1\" ö")))
    var problems: seq[string]
    let back = readLayout(layoutDocument(l), "x.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back == l, "the filter did not round-trip"
    doAssert back.windows.files.filter == "shot \"1\" ö"
    let text = squeezed(layoutDocument(l))
    doAssert "(ordersizedown)(filter" in text, text
    doAssert "(filter" notin squeezed(layoutDocument(Layout(imgui: "x"))),
      "an empty filter was written"
    let none = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (files (order size))))"
    problems.setLen 0
    doAssert readLayout(none, "none.nif", problems).windows == book(fscSize)
    doAssert problems.len == 0, "a file without a filter was said: " & $problems

  block patchesAreIndependent:
    var b = book(fscSize, true)
    b.apply(widFiles, WindowPatch(filter: some("abc")))
    doAssert b.files.order == some(FilesOrder(column: fscSize, descending: true)),
      "a filter patch changed the order"
    doAssert b.files.filter == "abc"
    b.apply(widFiles, WindowPatch(order: some(FilesOrder(column: fscType))))
    doAssert b.files.filter == "abc", "an order patch changed the filter"
    doAssert b.files.order.get.column == fscType and not b.files.order.get.descending
    b.apply(widFiles, WindowPatch())
    doAssert b.files.filter == "abc" and b.files.order.get.column == fscType,
      "an empty patch changed the book"
    b.apply(widFiles, WindowPatch(filter: some("")))
    doAssert b.files.filter == "" and b.files.order.get.column == fscType

  block chosenIsNotNothing:
    var chosen = WindowBook()
    chosen.apply(widFiles, WindowPatch(order: some(FilesOrder())))
    doAssert chosen != WindowBook(), "Name upwards chosen reads as nothing chosen"
    doAssert chosen.files.order == some(FilesOrder())
    var l = Layout(name: "N", imgui: "[Window][x]\n", windows: chosen)
    var problems: seq[string]
    let back = readLayout(layoutDocument(l), "x.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back.windows == chosen and back.windows.files.order.isSome,
      "Name upwards chosen did not round-trip as chosen"
    doAssert "(ordername)" in squeezed(layoutDocument(l)), "the chosen Name was not written"
    l.windows = WindowBook()
    doAssert "(order" notin squeezed(layoutDocument(l)), "nothing chosen wrote an order"
    let said = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (files (filter \"a\"))))"
    problems.setLen 0
    doAssert readLayout(said, "said.nif", problems).windows.files.order.isNone
    doAssert problems.len == 0, "a file without an order was said: " & $problems
    # an agent's partial order on nothing chosen starts from the default
    var b = WindowBook()
    let given = b.given(widFiles, WindowPatch(order: some(FilesOrder())))
    doAssert given.order == some(FilesOrder()), "the prefill is not the default order"
    b.apply(widFiles, WindowPatch(order: some(FilesOrder(column: fscSize))))
    doAssert b.files.order == some(FilesOrder(column: fscSize))

  block filterCut:
    var b = WindowBook()
    b.apply(widFiles, WindowPatch(filter: some(repeat('a', 200))))
    doAssert b.files.filter.len == FilterBytes, "a long filter was not cut"
    # two-byte characters: never cut through one
    b.apply(widFiles, WindowPatch(filter: some(repeat("ö", 100))))
    doAssert b.files.filter.len == FilterBytes and b.files.filter == repeat("ö", 64)
    b.apply(widFiles, WindowPatch(filter: some("a" & repeat("ö", 100))))
    doAssert b.files.filter == "a" & repeat("ö", 63), "cut through a character"
    var problems: seq[string]
    let long = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (files (filter \"" & repeat('b', 300) & "\"))))"
    let back = readLayout(long, "long.nif", problems)
    doAssert back.windows.files.filter == repeat('b', FilterBytes)
    doAssert problems.len == 1 and "cut" in problems[0], $problems
    problems.setLen 0
    let odd = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (files (filter 5))))"
    doAssert readLayout(odd, "odd.nif", problems).windows == WindowBook()
    doAssert problems.len == 1 and "(filter)" in problems[0], $problems

  block roundTrip:
    let l = Layout(name: "Wide", imgui: "[Window][x]\n", windows: book(fscSize, true))
    var problems: seq[string]
    let back = readLayout(layoutDocument(l), "x.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back == l
    let text = squeezed(layoutDocument(l))
    doAssert "(windows(files(order" in text, text
    doAssert "(ordersizedown)" in text, text
    let plain = squeezed(layoutDocument(Layout(imgui: "x")))
    doAssert "(order" notin plain and "down" notin plain, plain

  block unknownLeftOut:
    var problems: seq[string]
    let odd = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (files (order size down) (colour red)) (extra 1)))"
    let back = readLayout(odd, "odd.nif", problems)
    doAssert back.windows == book(fscSize, true), $back.windows
    doAssert back.imgui == "x"
    doAssert problems.len == 2, $problems
    let again = layoutDocument(back)
    doAssert "colour" notin again and "extra" notin again, again
    doAssert "(ordersizedown)" in squeezed(again), again

  block tooBig:
    var problems: seq[string]
    let pad = repeat("a", 70_000)
    let huge = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"kept\")\n" &
      "(windows (pad \"" & pad & "\")))"
    let back = readLayout(huge, "huge.nif", problems)
    doAssert back.imgui == "kept", "the arrangement was not loaded"
    doAssert back.windows == WindowBook(), "a node over 64 KiB was kept"
    doAssert problems.anyIt("64 KiB" in it), $problems

  block damaged:
    var problems: seq[string]
    let bad = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (files (order nope))))"
    doAssert readLayout(bad, "bad.nif", problems).windows == WindowBook()
    doAssert problems.len == 1 and "not a Files column" in problems[0], $problems
    problems.setLen 0
    let empty = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (files (order))))"
    doAssert readLayout(empty, "empty.nif", problems).windows == WindowBook()
    doAssert problems.len == 1 and "names no column" in problems[0], $problems
    problems.setLen 0
    let side = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (files (order size sideways))))"
    doAssert readLayout(side, "side.nif", problems).windows == book(fscSize)
    doAssert problems.len == 1 and "sideways" in problems[0], $problems
    problems.setLen 0
    let later = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (files (order size) (order name))))"
    doAssert readLayout(later, "later.nif", problems).windows == book(fscSize)
    doAssert problems.len == 1 and "already set" in problems[0], $problems
    problems.setLen 0
    let missing = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\"))"
    doAssert readLayout(missing, "none.nif", problems).windows == WindowBook()
    doAssert problems.len == 0, $problems

  let tmp = getTempDir() / ("viewseg_twindowbook_" & $getCurrentProcessId())
  removeDir(tmp)
  createDir(tmp)

  block agentLevels:
    let cfg = tmp / "agent"
    var st = start(cfg)
    st.agentLevel = alLook
    let rev = st.windowsRevision
    setOrder(st, fscName, origin = coAgent)
    doAssert st.windowsRevision != rev, "choosing Name upwards changed nothing"
    let chosen = st.windowsRevision
    setOrder(st, fscName, origin = coAgent)
    doAssert st.windowsRevision == chosen, "an unchanged order bumped the revision"
    setOrder(st, fscSize, true, coAgent)
    doAssert st.windows == book(fscSize, true)
    doAssert st.keptWindows == WindowBook(), "look wrote what a save keeps"
    st.agentLevel = alChange
    setOrder(st, fscModified, origin = coAgent)
    doAssert st.windows.files.order.get.column == fscModified
    doAssert st.keptWindows == WindowBook(), "change wrote what a save keeps"
    st.agentLevel = alKeep
    setOrder(st, fscSize, true, coAgent)
    doAssert st.keptWindows == book(fscSize, true), "keep did not write what a save keeps"
    st.flushFiles()
    let text = readFile(cfg / LayoutFileName)
    doAssert "(ordersizedown)" in squeezed(text), text
    st.shutdown()

  block filterLevels:
    let cfg = tmp / "filter"
    var st = start(cfg)
    let rev = st.windowsRevision
    setFilter(st, "")
    doAssert st.windowsRevision == rev, "an unchanged filter bumped the revision"
    st.agentLevel = alChange
    setFilter(st, "agent", coAgent)
    doAssert st.windows.files.filter == "agent"
    doAssert st.keptWindows == WindowBook(), "change wrote what a save keeps"
    st.agentLevel = alKeep
    setFilter(st, "user")
    doAssert st.keptWindows.files.filter == "user"
    st.agentLevel = alChange
    setFilter(st, "agent again", coAgent)
    st.flushFiles()
    let saved = squeezed(readFile(cfg / LayoutFileName))
    doAssert "(filter\"user\")" in saved and "agent" notin saved, saved
    st.agentLevel = alKeep
    setFilter(st, "kept", coAgent)
    st.flushFiles()
    doAssert "(filter\"kept\")" in squeezed(readFile(cfg / LayoutFileName))
    st.shutdown()

  block filterProject:
    let cfg = tmp / "fuser"
    let field = tmp / "ffield"
    let job = tmp / "FJob"
    createDir(field)
    var st = start(cfg)
    setFilter(st, "mine")
    st.flushFiles()
    st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
    doAssert settle(st, st.inProject), "the project did not open"
    doAssert st.windows.files.filter == "", "the user's filter was shown in the project"
    setFilter(st, "theirs")
    st.flushFiles()
    doAssert "(filter\"theirs\")" in squeezed(readFile(job / ProjectLayoutName))
    st.apply Command(kind: ckCloseProject)
    doAssert settle(st, not st.inProject), "the project did not close"
    doAssert st.windows.files.filter == "mine", "the user's filter did not come back"
    doAssert "(filter\"mine\")" in squeezed(readFile(cfg / LayoutFileName))
    st.shutdown()

  block agentPartialPatch:
    # an object given in part changes only the fields given
    let cfg = tmp / "partial"
    var st = start(cfg)
    st.agentLevel = alKeep
    let fe = Frontend()
    proc agent(st: var AppState; patch: JsonNode) =
      var applied = false
      let command = %*{"kind": "window settings", "window": "files", "windowPatch": patch}
      let answer = st.runCommand(fe, $command, applied)
      doAssert applied, $command & ": " & answer
    setOrder(st, fscSize, true)
    agent(st, %*{"order": {"descending": false}})
    doAssert st.windows == book(fscSize), "a partial order reset the column: " & $st.windows
    doAssert st.keptWindows == book(fscSize), $st.keptWindows
    agent(st, %*{"order": {"column": "modified"}})
    doAssert st.windows == book(fscModified), "a partial order reset the direction"
    setOrder(st, fscModified, true)
    agent(st, %*{"order": {"column": "size"}})
    doAssert st.windows == book(fscSize, true), "a column alone dropped the direction"
    agent(st, %*{"filter": "abc"})
    doAssert st.windows.files.order == some(FilesOrder(column: fscSize, descending: true)),
      "a filter alone changed the order"
    agent(st, %*{"order": {"column": "type", "descending": false}})
    doAssert st.windows.files.order == some(FilesOrder(column: fscType)) and
      st.windows.files.filter == "abc"
    st.flushFiles()
    let saved = squeezed(readFile(cfg / LayoutFileName))
    doAssert "(ordertype)(filter\"abc\")" in saved, saved
    st.shutdown()

  block projectOpenClose:
    let cfg = tmp / "user"
    let field = tmp / "field"
    let job = tmp / "Job"
    createDir(field)
    var st = start(cfg)
    setOrder(st, fscSize, true)
    st.flushFiles()
    let userFile = readFile(cfg / LayoutFileName)
    doAssert "(ordersizedown)" in squeezed(userFile), userFile
    st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
    doAssert settle(st, st.inProject), "the project did not open"
    doAssert st.windows == WindowBook(), "the user's sort was shown in the project"
    setOrder(st, fscModified)
    doAssert st.windows.files.order.get.column == fscModified
    st.flushFiles()
    doAssert "(ordermodified)" in squeezed(readFile(job / ProjectLayoutName))
    st.apply Command(kind: ckCloseProject)
    doAssert settle(st, not st.inProject), "the project did not close"
    doAssert st.windows == book(fscSize, true), "the user's sort did not come back"
    doAssert readFile(cfg / LayoutFileName) == userFile, "closing rewrote the user's layout"
    st.shutdown()
    var again = start(cfg)
    again.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert settle(again, again.inProject), "the project did not reopen"
    doAssert again.windows == book(fscModified), "the project's sort did not come back"
    again.shutdown()

  block agentSortSurvivesClose:
    let cfg = tmp / "kept"
    let field = tmp / "field3"
    let job = tmp / "Kept"
    createDir(field)
    var st = start(cfg)
    setOrder(st, fscSize, true)
    st.flushFiles()
    let userFile = readFile(cfg / LayoutFileName)
    doAssert "(ordersizedown)" in squeezed(userFile), userFile
    st.agentLevel = alChange
    setOrder(st, fscModified, origin = coAgent)
    doAssert st.windows == book(fscModified)
    doAssert st.keptWindows == book(fscSize, true), "change wrote what a save keeps"
    st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
    doAssert settle(st, st.inProject), "the project did not open"
    st.apply Command(kind: ckCloseProject)
    doAssert settle(st, not st.inProject), "the project did not close"
    doAssert st.windows == book(fscModified), "the live book was not restored as itself"
    doAssert st.keptWindows == book(fscSize, true), "the kept book became a copy of the live one"
    st.apply Command(kind: ckLayout, arrangement: "[Window][moved]\n")
    st.flushFiles()
    let after = squeezed(readFile(cfg / LayoutFileName))
    doAssert "(ordersizedown)" in after, after
    doAssert "ordermodified" notin after, after
    st.shutdown()

  block readOnly:
    let cfg = tmp / "first"
    let cfg2 = tmp / "second"
    let field = tmp / "field2"
    let job = tmp / "Locked"
    createDir(field)
    var st = start(cfg)
    st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
    doAssert settle(st, st.inProject and not st.project.readOnly), "the project did not open"
    setOrder(st, fscSize, true)
    st.flushFiles()
    let doc = readFile(job / ProjectLayoutName)
    var other = start(cfg2)
    other.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert settle(other, other.inProject and other.project.readOnly),
      "the second program did not open it read-only: " & other.project.whyReadOnly
    setOrder(other, fscModified)
    doAssert other.windows == book(fscModified), "the live book did not change"
    other.flushFiles()
    doAssert readFile(job / ProjectLayoutName) == doc, "the read-only program wrote the layout"
    other.shutdown()
    st.shutdown()

  block startup:
    let cfg = tmp / "start"
    createDir(cfg)
    let l = Layout(imgui: "[Window][x]\n", windows: book(fscType))
    writeFile(cfg / LayoutFileName, layoutDocument(l))
    let loaded = loadLayoutFile(cfg / LayoutFileName)
    doAssert loaded.found and loaded.notes.len == 0, $loaded.notes
    var st = initAppState()
    st.takeWindows(loaded.layout.windows)
    doAssert st.windows == book(fscType)
    doAssert st.keptWindows == book(fscType)
    st.shutdown()

  removeDir(tmp)

when isMainModule: main()
