## The window book: the Files window's sort order, kept in `layout.nif`.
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
## No window is drawn here: the Files window's click is `tests/tguifilessort.nim`.
##
## Seen to fail: with `layoutDocument` not writing `(windows ...)`, a saved
## layout had no window book; with the cap not applied, a 70 KiB node was
## kept; with an agent's look writing `keptWindows`, the user's file changed;
## with a project close copying the live book into the kept one, "the kept
## book became a copy of the live one" and the user's file held
## `(ordermodified)`.

import std/[os, sequtils, strutils]
import viewSEG/core/[layouts, project, state]
import utils/waiting

func squeezed(s: string): string =
  for c in s:
    if c notin {' ', '\n', '\r', '\t'}: result.add c

proc start(dir: string): AppState =
  createDir(dir)
  result = initAppState()
  result.keepLayoutsIn(dir, [])

proc book(column: FilesColumn; descending = false): WindowBook =
  result.apply(widFiles, WindowPatch(order: FilesOrder(column: column, descending: descending)))

proc setOrder(st: var AppState; column: FilesColumn; descending = false; origin = coWindow) =
  st.apply Command(kind: ckWindows, origin: origin, window: widFiles,
    windowPatch: WindowPatch(order: FilesOrder(column: column, descending: descending)))

proc main*() =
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
    doAssert "(ordername)" in plain and "down" notin plain, plain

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
    let rev = st.windowsRevision
    st.apply Command(kind: ckWindows, window: widFiles,
      windowPatch: WindowPatch(order: FilesOrder(column: fscName)))
    doAssert st.windowsRevision == rev, "an unchanged order bumped the revision"
    st.agentLevel = alLook
    setOrder(st, fscSize, true, coAgent)
    doAssert st.windows == book(fscSize, true)
    doAssert st.keptWindows == WindowBook(), "look wrote what a save keeps"
    st.agentLevel = alChange
    setOrder(st, fscModified, origin = coAgent)
    doAssert st.windows.files.order.column == fscModified
    doAssert st.keptWindows == WindowBook(), "change wrote what a save keeps"
    st.agentLevel = alKeep
    setOrder(st, fscSize, true, coAgent)
    doAssert st.keptWindows == book(fscSize, true), "keep did not write what a save keeps"
    st.flushFiles()
    let text = readFile(cfg / LayoutFileName)
    doAssert "(ordersizedown)" in squeezed(text), text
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
    doAssert st.windows.files.order.column == fscModified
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
