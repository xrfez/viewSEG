## The Output window's write choices (format, name filter, the eight ticks), kept in the
## window book (`layout.nif`, `(windows (output ...))`), with an open project only.
##
## Round trip of every choice through a saved layout; an untouched window writes nothing;
## a patch for one window never changes another's fields and a setting given in part
## changes only the field given; an agent's change below level keep lasts the session and
## is not written, keep is; a project keeps its own choices and carries none to another
## project or to the user's layout; with no project open nothing is written; the Processing
## tick is not in the book (it is off at the start of every session); an unknown name, a
## value that is not on or off and a second copy are refused in words.
##
## Seen to fail: with the gate in the `ckWindows` command removed, a session with no project
## kept its choices ("no project: the book would keep them"); with the writer leaving out
## `(output`, the round trip lost every choice; with the reader not checking its value,
## `(mirror maybe)` was taken as off; with the book's own defaults non-zero, a
## default-initialised book was not the untouched window and the round trip failed.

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

proc outputBook(patch: OutputPatch): WindowBook =
  result.apply(widOutput, WindowPatch(output: patch))

proc choose(st: var AppState; patch: OutputPatch; origin = coWindow) =
  st.apply Command(kind: ckWindows, origin: origin, window: widOutput,
    windowPatch: WindowPatch(output: patch))

func everyTick(on: bool): OutputPatch =
  OutputPatch(reversals: some(on), dropKilled: some(on), ownFilters: some(on),
    shifts: some(on), correlate: some(on), sortOn: some(on), keepOwn: some(on),
    mirror: some(on))

proc main*() =
  block untouched:
    let plain = squeezed(layoutDocument(Layout(imgui: "x")))
    doAssert "output" notin plain, "an untouched window wrote an output node: " & plain
    doAssert not compiles(OutputWindow().processingOn) and
      not compiles(OutputWindow().processing), "the Processing tick is in the book"
    var fresh: OutputWindow # a default-initialised book is the untouched window
    doAssert fresh.reversals and fresh.dropKilled and fresh.ownFilters and fresh.shifts and
      fresh.sortOn and fresh.mirror and not fresh.correlate and not fresh.keepOwn and
      fresh.format == okSegy and fresh.filter.len == 0, "an untouched window is not the default"

  block roundTrip:
    # every tick off or on against its default, the format and the filter
    for on in [false, true]:
      var patch = everyTick(on)
      patch.format = some(okSegd)
      patch.filter = some("shot 12")
      let l = Layout(name: "O", imgui: "[Window][x]\n", windows: outputBook(patch))
      var problems: seq[string]
      let back = readLayout(layoutDocument(l), "x.nif", problems)
      doAssert problems.len == 0, $problems
      doAssert back == l, "the Output choices did not round-trip (all " & $on & ")"
      doAssert back.windows.output.format == okSegd
      doAssert back.windows.output.filter == "shot 12"
      doAssert back.windows.output.keepOwn == on and back.windows.output.mirror == on and
        back.windows.output.correlate == on and back.windows.output.sortOn == on
    # one at a time: the others stay as they were
    for t in 0 .. 7:
      var patch: OutputPatch
      case t
      of 0: patch.reversals = some(false)
      of 1: patch.dropKilled = some(false)
      of 2: patch.ownFilters = some(false)
      of 3: patch.shifts = some(false)
      of 4: patch.correlate = some(true)
      of 5: patch.sortOn = some(false)
      of 6: patch.keepOwn = some(true)
      else: patch.mirror = some(false)
      let l = Layout(name: "T", imgui: "x", windows: outputBook(patch))
      var problems: seq[string]
      let back = readLayout(layoutDocument(l), "x.nif", problems)
      doAssert problems.len == 0, $problems
      doAssert back == l and back.windows.output != OutputWindow(), "tick " & $t & " was lost"
    let text = squeezed(layoutDocument(Layout(imgui: "x", windows: outputBook(
      OutputPatch(keepOwn: some(true), sortOn: some(false), format: some(okSegd))))))
    doAssert "(output(formatsegd)(sortoff)(keepOwnon))" in text, text

  block partial:
    var b = outputBook(OutputPatch(shifts: some(false), filter: some("a")))
    b.apply(widOutput, WindowPatch(output: OutputPatch(mirror: some(false))))
    doAssert not b.output.shifts and b.output.filter == "a" and not b.output.mirror,
      "a patch of one field changed another"
    b.apply(widOutput, WindowPatch())
    doAssert not b.output.shifts, "an empty patch changed the book"
    let given = b.given(widOutput, WindowPatch(output: OutputPatch(shifts: some(true))))
    doAssert given.output.shifts == some(false) and given.output.mirror.isNone and
      given.output.filter.isNone, "given prefilled what was not asked"
    # another window's patch never touches the Output choices, nor the reverse
    var c = outputBook(OutputPatch(keepOwn: some(true)))
    c.apply(widFiles, WindowPatch(filter: some("x")))
    c.apply(widRules, WindowPatch(rulesOrder: some(RulesOrder(column: rucRule))))
    doAssert c.output.keepOwn and c.files.filter == "x", "a patch for another window changed it"
    c.apply(widOutput, WindowPatch(output: OutputPatch(mirror: some(false)),
      order: some(FilesOrder())))
    doAssert c.files.order.isNone and c.rules.order.isSome and c.files.filter == "x",
      "an Output patch changed another window's fields"
    # an over-long filter is cut, not refused
    c.apply(widOutput, WindowPatch(output: OutputPatch(filter: some('x'.repeat(300)))))
    doAssert c.output.filter.len == FilterBytes

  block damaged:
    const head = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n"
    var problems: seq[string]
    let bad = head & "(windows (output (colour red) (mirror maybe) (shifts off) (shifts on) " &
      "(format segz) (keepOwn))))"
    let back = readLayout(bad, "bad.nif", problems)
    doAssert back.windows.output == OutputWindow(noShifts: true), $back.windows.output
    doAssert problems.len == 5, $problems
    doAssert "(colour" in problems[0] and "in (output) is not known" in problems[0], $problems
    doAssert "(mirror) is not on or off" in problems[1], $problems
    doAssert "(shifts) is already set" in problems[2], $problems
    doAssert "(format) is not segy or segd" in problems[3], $problems
    doAssert "(keepOwn) is not on or off" in problems[4], $problems
    problems.setLen 0
    let twice = head & "(windows (output (filter \"a\") (filter \"b\")) (output (mirror off))))"
    doAssert readLayout(twice, "twice.nif", problems).windows.output.filter == "a"
    doAssert problems.len == 2 and "(filter) is already set" in problems[0] and
      "(output) is already set" in problems[1], $problems

  let tmp = getTempDir() / ("viewseg_toutputbook_" & $getCurrentProcessId())
  removeDir(tmp)
  createDir(tmp)

  block noProject:
    # with no project open the choices last the session: nothing reaches layout.nif
    let cfg = tmp / "none"
    var st = start(cfg)
    st.choose(everyTick(false))
    st.choose(OutputPatch(format: some(okSegd), filter: some("q")))
    doAssert st.windows.output.format == okSegd and not st.windows.output.shifts,
      "the session did not show the choices"
    doAssert st.keptWindows.output == OutputWindow(), "no project: the book would keep them"
    st.flushFiles()
    doAssert not fileExists(cfg / LayoutFileName) or
      "output" notin squeezed(readFile(cfg / LayoutFileName)),
      "a session with no project wrote the Output choices"
    st.shutdown()

  block agentLevels:
    let cfg = tmp / "agent"
    let field = tmp / "agent-field"
    let job = tmp / "AgentJob"
    createDir(field)
    var st = start(cfg)
    st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
    doAssert settle(st, st.inProject), "the project did not open"
    st.agentLevel = alLook
    st.choose(OutputPatch(keepOwn: some(true)), coAgent)
    doAssert st.windows.output.keepOwn, "an agent's choice did not show"
    doAssert st.keptWindows.output == OutputWindow(), "look wrote what a save keeps"
    st.agentLevel = alChange
    st.choose(OutputPatch(mirror: some(false)), coAgent)
    doAssert st.keptWindows.output == OutputWindow(), "change wrote what a save keeps"
    st.flushFiles()
    doAssert not fileExists(job / ProjectLayoutName) or
      "output" notin squeezed(readFile(job / ProjectLayoutName)),
      "an agent below keep reached layout.nif"
    st.agentLevel = alKeep
    st.choose(OutputPatch(sortOn: some(false)), coAgent)
    doAssert not st.keptWindows.output.sortOn, "keep did not write the choice"
    # given in part: the field given only
    let fe = Frontend()
    var applied = false
    let command = %*{"kind": "window settings", "window": "output",
      "windowPatch": {"output": {"correlate": true}}}
    let answer = st.runCommand(fe, $command, applied)
    doAssert applied, $command & ": " & answer
    doAssert st.windows.output.correlate and st.windows.output.keepOwn and
      not st.windows.output.sortOn, "a partial patch reset another field"
    st.flushFiles()
    doAssert "(output(correlateon)(sortoff))" in
      squeezed(readFile(job / ProjectLayoutName)), readFile(job / ProjectLayoutName)
    st.shutdown()

  block project:
    # closing and reopening a project shows its choices; another project shows its own
    let cfg = tmp / "switch"
    let field = tmp / "switch-field"
    let jobA = tmp / "JobA"
    let jobB = tmp / "JobB"
    createDir(field)
    var st = start(cfg)
    st.choose(OutputPatch(reversals: some(false))) # the session's, no project
    st.apply Command(kind: ckNewProject, projectPath: jobA, dataFolders: @[field])
    doAssert settle(st, st.inProject and st.project.dir == jobA), "project A did not open"
    doAssert st.windows.output == OutputWindow(), "the session's choice was shown in A"
    var patch = everyTick(false)
    patch.format = some(okSegd)
    patch.filter = some("A only")
    st.choose(patch)
    st.flushFiles()
    doAssert "(output(formatsegd)(filter\"Aonly\")" in squeezed(readFile(
      jobA / ProjectLayoutName)), readFile(jobA / ProjectLayoutName)
    st.apply Command(kind: ckNewProject, projectPath: jobB, dataFolders: @[field])
    doAssert settle(st, st.inProject and st.project.dir == jobB), "project B did not open"
    doAssert st.windows.output == OutputWindow(), "A's choices were carried into B"
    st.flushFiles()
    if fileExists(jobB / ProjectLayoutName):
      doAssert "output" notin squeezed(readFile(jobB / ProjectLayoutName)),
        "switching wrote the Output choices into B"
    st.choose(OutputPatch(keepOwn: some(true)))
    st.flushFiles()
    doAssert "(output(keepOwnon))" in squeezed(readFile(jobB / ProjectLayoutName))
    st.apply Command(kind: ckOpenProject, projectPath: jobA)
    doAssert settle(st, st.inProject and st.project.dir == jobA), "project A did not reopen"
    doAssert st.windows.output.format == okSegd and st.windows.output.filter == "A only" and
      not st.windows.output.keepOwn and not st.windows.output.mirror,
      "A's choices did not come back, or B's were carried into A"
    st.apply Command(kind: ckCloseProject)
    doAssert settle(st, not st.inProject), "the project did not close"
    st.flushFiles()
    doAssert not fileExists(cfg / LayoutFileName) or
      "output" notin squeezed(readFile(cfg / LayoutFileName)),
      "closing a project wrote its choices into the user's layout"
    st.shutdown()
  removeDir(tmp)

when isMainModule:
  main()
