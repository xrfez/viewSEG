## The Slice dialog's choices (start, alignment, format, trace order, the two header choices, the
## file name the user typed), kept in the window book (`layout.nif`, `(windows (slice ...))`),
## with an open project only.
##
## Round trip of every choice through a saved layout; an untouched dialog writes nothing and
## only departures from it are written; the correlated tick, the folders and the record length
## are not in the book; a patch for one window never changes another's fields and a setting
## given in part changes only the field given; an agent's change below level keep lasts the
## session and is not written, keep is; a project keeps its own choices and carries none to
## another project; with no project open nothing is written; an unknown name, a bad value, a
## name with a folder in it and a second copy are refused in words.
##
## An agent's name with `/` or `\` or over 255 bytes is refused in words, the book keeping its
## name.
##
## Seen to fail: with the refusal left out of the command, "the refusal was not in words";
## with the gate in the `ckWindows` command left at the Output window only, a
## session with no project kept the slice choices ("no project: the book would keep them");
## with a name holding a folder separator taken by the book (and not refused when read),
## "a name with a folder was taken".
## The start checks cover resetting an omitted patch field, accepting an infinite
## start, echoing an unasked field, and reading or writing a malformed start choice.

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

proc sliceBook(patch: SlicePatch): WindowBook =
  result.apply(widSlice, WindowPatch(slice: patch))

proc choose(st: var AppState; patch: SlicePatch; origin = coWindow) =
  st.apply Command(kind: ckWindows, origin: origin, window: widSlice,
    windowPatch: WindowPatch(slice: patch))

func everything(): SlicePatch =
  SlicePatch(startMs: some(-200.5), align: some(sakSinc), format: some(sfkSegy),
    order: some(sokComponent),
    useText: some(false), useBinary: some(false), name: some("shots one.sgy"))

proc main*() =
  block untouched:
    let plain = squeezed(layoutDocument(Layout(imgui: "x")))
    doAssert "slice" notin plain, "an untouched dialog wrote a slice node: " & plain
    doAssert not compiles(SliceDialog().correlated) and not compiles(SliceDialog().folder) and
      not compiles(SliceDialog().recordMs), "a choice the book must not keep is in it"
    var fresh: SliceDialog # a default-initialised book is the untouched dialog
    doAssert fresh.startMs == 0 and fresh.align == sakNearest and fresh.format == sfkSegd and
      fresh.order == sokSource and
      fresh.useText and fresh.useBinary and fresh.name.len == 0,
      "an untouched dialog is not the default"
    doAssert sliceBook(SlicePatch()).slice == SliceDialog()

  block roundTrip:
    for align in SliceAlignKind:
      for format in SliceFormatKind:
        for order in SliceOrderKind:
          var patch = everything()
          patch.align = some(align)
          patch.format = some(format)
          patch.order = some(order)
          let l = Layout(name: "S", imgui: "[Window][x]\n", windows: sliceBook(patch))
          var problems: seq[string]
          let back = readLayout(layoutDocument(l), "x.nif", problems)
          doAssert problems.len == 0, $problems
          doAssert back == l, "the Slice choices did not round-trip"
          doAssert back.windows.slice.startMs == -200.5 and back.windows.slice.align == align and
            back.windows.slice.format == format and
            back.windows.slice.order == order and not back.windows.slice.useText and
            not back.windows.slice.useBinary and back.windows.slice.name == "shots one.sgy"
    # one at a time: the others stay as they were, and only the departure is written
    for t in 0..6:
      var patch: SlicePatch
      var word: string
      case t
      of 0: (patch.align, word) = (some(sakLinear), "(alignlinear)")
      of 1: (patch.format, word) = (some(sfkSegy), "(formatsegy)")
      of 2: (patch.order, word) = (some(sokStation), "(orderstation)")
      of 3: (patch.useText, word) = (some(false), "(textoff)")
      of 4: (patch.useBinary, word) = (some(false), "(binaryoff)")
      of 5: (patch.name, word) = (some("a.sgd"), "(name\"a.sgd\")")
      else: (patch.startMs, word) = (some(40.5), "(startMs40.5)")
      let l = Layout(name: "T", imgui: "x", windows: sliceBook(patch))
      var problems: seq[string]
      let back = readLayout(layoutDocument(l), "x.nif", problems)
      doAssert problems.len == 0, $problems
      doAssert back == l and back.windows.slice != SliceDialog(), "choice " & $t & " was lost"
      doAssert "(slice" & word & ")" in squeezed(layoutDocument(l)), word
    # choosing the default again writes nothing
    var b = sliceBook(SlicePatch(startMs: some(-200.0), align: some(sakCubic)))
    b.apply(widSlice, WindowPatch(slice: SlicePatch(startMs: some(0.0), align: some(sakNearest))))
    doAssert b.slice == SliceDialog() and
      "slice" notin squeezed(layoutDocument(Layout(imgui: "x", windows: b)))

  block partial:
    var b = sliceBook(SlicePatch(order: some(sokStation), name: some("a")))
    b.apply(widSlice, WindowPatch(slice: SlicePatch(align: some(sakLinear))))
    doAssert b.slice.order == sokStation and b.slice.name == "a" and
      b.slice.align == sakLinear, "a patch of one field changed another"
    b.apply(widSlice, WindowPatch())
    doAssert b.slice.align == sakLinear, "an empty patch changed the book"
    b.apply(widSlice, WindowPatch(slice: SlicePatch(startMs: some(-200.0))))
    b.apply(widSlice, WindowPatch(slice: SlicePatch(startMs: some(Inf))))
    doAssert b.slice.startMs == -200, "the book took a non-finite start"
    b.apply(widSlice, WindowPatch(slice: SlicePatch(order: some(sokSource))))
    doAssert b.slice.startMs == -200, "a patch without a start reset it"
    let given = b.given(widSlice, WindowPatch(slice: SlicePatch(align: some(sakCubic))))
    doAssert given.slice.startMs.isNone and given.slice.align == some(sakLinear) and
      given.slice.order.isNone and
      given.slice.name.isNone, "given prefilled what was not asked"
    # another window's patch never touches the Slice choices, nor the reverse
    var c = sliceBook(SlicePatch(format: some(sfkSegy)))
    c.apply(widFiles, WindowPatch(filter: some("x")))
    c.apply(widOutput, WindowPatch(output: OutputPatch(mirror: some(false))))
    doAssert c.slice.format == sfkSegy and c.files.filter == "x" and not c.output.mirror,
      "a patch for another window changed the Slice choices"
    c.apply(widSlice, WindowPatch(slice: SlicePatch(order: some(sokStation)),
      order: some(FilesOrder()), output: OutputPatch(keepOwn: some(true))))
    doAssert c.files.order.isNone and not c.output.keepOwn and c.output.mirror == false,
      "a Slice patch changed another window's fields"
    # the book never takes a name with a folder in it, nor cuts a long one
    c.apply(widSlice, WindowPatch(slice: SlicePatch(name: some('x'.repeat(300)))))
    doAssert c.slice.name != 'x'.repeat(SliceNameBytes) and c.slice.name.len <= SliceNameBytes
    c.apply(widSlice, WindowPatch(slice: SlicePatch(name: some("keep.sgy"))))
    c.apply(widSlice, WindowPatch(slice: SlicePatch(name: some("a/b.sgy"))))
    c.apply(widSlice, WindowPatch(slice: SlicePatch(name: some("a\\b.sgy"))))
    doAssert c.slice.name == "keep.sgy", "a name with a folder was taken: " & c.slice.name

  block damaged:
    const head = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n"
    var problems: seq[string]
    let bad = head & "(windows (slice (colour red) (align huge) (text maybe) (order station) " &
      "(order source) (name \"a/b\") (format segy) (binary))))"
    let back = readLayout(bad, "bad.nif", problems)
    doAssert back.windows.slice == SliceDialog(order: sokStation, format: sfkSegy),
      $back.windows.slice
    doAssert problems.len == 6, $problems
    doAssert "(colour" in problems[0] and "in (slice) is not known" in problems[0], $problems
    doAssert "(align) is not nearest" in problems[1], $problems
    doAssert "(text) is not on or off" in problems[2], $problems
    doAssert "(order) is already set" in problems[3], $problems
    doAssert "(name) holds a folder" in problems[4], $problems
    doAssert "(binary) is not on or off" in problems[5], $problems
    problems.setLen 0
    let twice = head & "(windows (slice (name \"a\") (name \"b\")) (slice (align sinc))))"
    doAssert readLayout(twice, "twice.nif", problems).windows.slice.name == "a"
    doAssert problems.len == 2 and "(name) is already set" in problems[0] and
      "(slice) is already set" in problems[1], $problems
    problems.setLen 0
    let long = head & "(windows (slice (name \"" & 'q'.repeat(400) & "\"))))"
    doAssert readLayout(long, "long.nif", problems).windows.slice.name.len == SliceNameBytes
    doAssert problems.len == 1 and "over 255 bytes" in problems[0], $problems
    problems.setLen 0
    let badStart = head & "(windows (slice (startMs -200 1))))"
    doAssert readLayout(badStart, "start.nif", problems).windows.slice.startMs == 0
    doAssert problems.len == 1, $problems
    doAssert "(startMs) needs one number" in problems[0], $problems
    problems.setLen 0
    let integerStart = head & "(windows (slice (startMs -200))))"
    doAssert readLayout(integerStart, "start.nif", problems).windows.slice.startMs == -200
    doAssert problems.len == 0, $problems

  let tmp = getTempDir() / ("viewseg_tslicebook_" & $getCurrentProcessId())
  removeDir(tmp)
  createDir(tmp)

  block noProject:
    # with no project open the choices last the session: nothing reaches layout.nif
    let cfg = tmp / "none"
    var st = start(cfg)
    st.choose(everything())
    doAssert st.windows.slice.format == sfkSegy and not st.windows.slice.useText,
      "the session did not show the choices"
    doAssert st.keptWindows.slice == SliceDialog(), "no project: the book would keep them"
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
    st.choose(SlicePatch(align: some(sakCubic)), coAgent)
    doAssert st.windows.slice.align == sakCubic, "an agent's choice did not show"
    doAssert st.keptWindows.slice == SliceDialog(), "look wrote what a save keeps"
    st.agentLevel = alChange
    st.choose(SlicePatch(format: some(sfkSegy)), coAgent)
    doAssert st.keptWindows.slice == SliceDialog(), "change wrote what a save keeps"
    st.flushFiles()
    doAssert not fileExists(job / ProjectLayoutName) or
      "slice" notin squeezed(readFile(job / ProjectLayoutName)),
      "an agent below keep reached layout.nif"
    st.agentLevel = alKeep
    st.choose(SlicePatch(order: some(sokStation)), coAgent)
    doAssert st.keptWindows.slice.order == sokStation, "keep did not write the choice"
    # given in part: the field given only
    let fe = Frontend()
    var applied = false
    let command = %*{"kind": "window settings", "window": "slice",
      "windowPatch": {"slice": {"useText": false, "startMs": -200.5}}}
    let answer = st.runCommand(fe, $command, applied)
    doAssert applied, $command & ": " & answer
    doAssert not st.windows.slice.useText and st.windows.slice.align == sakCubic and
      st.windows.slice.order == sokStation and st.windows.slice.startMs == -200.5,
      "a partial patch reset another field or dropped the start"
    st.flushFiles()
    doAssert "(slice(startMs-200.5)(orderstation)(textoff))" in
      squeezed(readFile(job / ProjectLayoutName)), readFile(job / ProjectLayoutName)
    st.shutdown()

  block refusedInWords:
    # an agent's name with a folder separator or over 255 bytes is refused in words, never
    # cut, and the book keeps the name it had
    let cfg = tmp / "refuse"
    let field = tmp / "refuse-field"
    let job = tmp / "RefuseJob"
    createDir(field)
    var st = start(cfg)
    st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
    doAssert settle(st, st.inProject), "the project did not open"
    st.agentLevel = alKeep
    st.choose(SlicePatch(name: some("keep.sgy")), coAgent)
    doAssert st.windows.slice.name == "keep.sgy"
    let fe = Frontend()
    for bad in ["a/b.sgy", "a\\b.sgy", 'q'.repeat(300), 'q'.repeat(SliceNameBytes + 1)]:
      var applied = false
      let command = %*{"kind": "window settings", "window": "slice",
        "windowPatch": {"slice": {"name": bad, "align": "linear"}}}
      let answer = st.runCommand(fe, $command, applied)
      doAssert "Ignored" in answer and "Slice file name" in answer,
        "the refusal was not in words: " & answer
      doAssert st.windows.slice.name == "keep.sgy" and st.keptWindows.slice.name == "keep.sgy",
        "a refused name changed the book"
      doAssert st.windows.slice.align == SliceDialog().align, "a refused command took a field"
    let longest = 'q'.repeat(SliceNameBytes)
    var applied = false
    let fine = %*{"kind": "window settings", "window": "slice",
      "windowPatch": {"slice": {"name": longest}}}
    discard st.runCommand(fe, $fine, applied)
    doAssert st.windows.slice.name == longest, "a name of 255 bytes was refused"
    st.shutdown()

  block project:
    # closing and reopening a project shows its choices; another project shows its own
    let cfg = tmp / "switch"
    let field = tmp / "switch-field"
    let jobA = tmp / "JobA"
    let jobB = tmp / "JobB"
    createDir(field)
    var st = start(cfg)
    st.choose(SlicePatch(align: some(sakLinear))) # the session's, no project
    st.apply Command(kind: ckNewProject, projectPath: jobA, dataFolders: @[field])
    doAssert settle(st, st.inProject and st.project.dir == jobA), "project A did not open"
    doAssert st.windows.slice == SliceDialog(), "the session's choice was shown in A"
    st.choose(everything())
    st.flushFiles()
    doAssert "(slice(startMs-200.5)(alignsinc)(formatsegy)(ordercomponent)(textoff)(binaryoff)" &
      "(name\"shotsone.sgy\"))" in squeezed(readFile(jobA / ProjectLayoutName)),
      readFile(jobA / ProjectLayoutName)
    st.apply Command(kind: ckNewProject, projectPath: jobB, dataFolders: @[field])
    doAssert settle(st, st.inProject and st.project.dir == jobB), "project B did not open"
    doAssert st.windows.slice == SliceDialog(), "A's choices were carried into B"
    st.flushFiles()
    if fileExists(jobB / ProjectLayoutName):
      doAssert "slice" notin squeezed(readFile(jobB / ProjectLayoutName)),
        "switching wrote the Slice choices into B"
    st.choose(SlicePatch(order: some(sokStation)))
    st.flushFiles()
    doAssert "(slice(orderstation))" in squeezed(readFile(jobB / ProjectLayoutName))
    st.apply Command(kind: ckOpenProject, projectPath: jobA)
    doAssert settle(st, st.inProject and st.project.dir == jobA), "project A did not reopen"
    doAssert st.windows.slice.startMs == -200.5 and st.windows.slice.align == sakSinc and
      st.windows.slice.name == "shots one.sgy" and
      st.windows.slice.order == sokComponent, "A's choices did not come back, or B's came"
    st.apply Command(kind: ckCloseProject)
    doAssert settle(st, not st.inProject), "the project did not close"
    st.shutdown()
  removeDir(tmp)

when isMainModule:
  main()
