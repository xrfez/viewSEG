## Window layouts: a layout survives a round trip, its text byte for byte;
## a document that is not a layout raises `NifError`; layout names that no
## system can hold are refused; the user's layouts are listed before the
## presets and hide a preset of their name; a damaged `layout.nif` is moved
## aside with a message, and one with thousands of unused nodes says the
## first and counts the rest; every shipped preset reads. `AppState` saves
## the arrangement a moment after it changes and at shutdown, saves it under
## a name, loads, exports and imports layouts, and says what failed. The arrangement
## is the open project's: `lastExit` runs in a project.
## A named layout moves the arrangement between projects while each project
## keeps its own window book. A project with a saved Phase spectrum placement restores
## the window book and layout without opening a plot or rewriting the document.
##
## Seen to fail: with `layoutDocument` not writing `(name ...)`, `roundTrip`
## lost the name; with `added` keeping the entries of the new one's name,
## `listing` still listed the preset of that name; with `ckLayout` not
## noting the change, `lastExit` found no `layout.nif` in the project; with every problem
## of a layout or an imported settings file said, `thousandsOfProblems` got
## 5 000 notes at start, and 5 001 lines logged by a load. With the writer
## always including `(windows ...)`, `acrossProjects` found a book in Save as.
## With the old call to `takeWindows` restored, loading a legacy layout
## changed the live window book.

import std/[assertions, options, os, strutils]
import viewSEG/core/state
from viewSEG/core/project import ProjectLayoutName
import utils/[projectsession, waiting]

func has(log: MessageLog; part: string; severity = sevInfo): bool =
  for e in log:
    if part in e.text and e.severity == severity: return true
  false

const ini = "[Window][###plot]\nPos=8,64\nSize=800,500\nCollapsed=0\nDockId=0x00000003,0\n\n" &
  "[Window][Headers (example)###headers]\nPos=820,64\n\n[Docking][Data]\n" &
  "DockSpace   ID=0x8B93E3BD Window=0xA787BDB4 Pos=0,47 Size=1280,729 Split=X\n" &
  "  DockNode  ID=0x00000001 Parent=0x8B93E3BD SizeRef=817,729 Split=Y\n"

proc appIn(dir: string; presets: openArray[string] = []): AppState =
  result = initAppState()
  result.keepSettingsIn(dir, loadSettings(dir / SettingsFileName))
  result.keepLayoutsIn(dir, presets)

proc main*() =

  let tmp = getTempDir() / ("viewseg_tlayouts_" & $getCurrentProcessId())
  removeDir(tmp)
  createDir(tmp)

  block roundTrip:
    let l = Layout(name: "Wide plot", imgui: ini & "odd: \"quotes\" \\ (parens) é\r\n\t\x01")
    var problems: seq[string]
    let back = readLayout(layoutDocument(l), "x.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back == l
    doAssert "[Window]" notin layoutDocument(l), "brackets are escaped"
    doAssert "Pos=8,64\n" in layoutDocument(l), "line breaks stay"
    let crlf = layoutDocument(l).replace("\n", "\r\n")
    doAssert readLayout(crlf, "x.nif", problems).name == "Wide plot"
    for bad in ["", "(layout (name \"x\"))", "(settings (version 1))", "(layout (imgui 5))",
        "(layout (imgui \"a\"", "garbage"]:
      try:
        discard readLayout(bad, "x.nif", problems)
        doAssert false, "read " & bad
      except NifError:
        discard
    problems.setLen 0
    discard readLayout("(layout (version 9) (imgui \"a\") (colour red))", "x.nif", problems)
    doAssert problems.len == 2 and "(colour" in problems[0] and "newer viewSEG" in problems[1],
      $problems

  block names:
    for good in ["Mine", "Wide plot", "QC – night shift", "a.b"]:
      doAssert layoutNameProblem(good) == "", good
    for bad in ["", "  ", "a/b", "a\\b", "c:d", "x?", "CON", "nul.txt", ".hidden", "end.",
        repeat("x", MaxLayoutName + 1), "tab\there"]:
      doAssert layoutNameProblem(bad).len > 0, bad
    doAssert layoutPath("/c", " Mine ") == "/c" / LayoutsDirName / "Mine.nif"

  block listing:
    let cfg = tmp / "cfg"
    let assets = tmp / "assets"
    createDir(cfg / LayoutsDirName)
    createDir(assets / LayoutsDirName)
    for n in ["b", "A", "Shared"]: writeFile(cfg / LayoutsDirName / (n & ".nif"), "")
    for n in ["shared", "Preset"]: writeFile(assets / LayoutsDirName / (n & ".nif"), "")
    writeFile(cfg / LayoutsDirName / "notes.txt", "")
    let list = listLayouts(cfg, [assets, tmp / "missing"])
    var names: seq[string]
    for e in list: names.add e.name & (if e.preset: "*" else: "")
    doAssert names == @["A", "b", "Shared", "Preset*"], $names
    let more = list.added(SavedLayout(name: "preset", path: "/p"))
    names.setLen 0
    for e in more: names.add e.name & (if e.preset: "*" else: "")
    doAssert names == @["A", "b", "preset", "Shared"], $names

  block damagedLastLayout:
    let dir = tmp / "damaged"
    createDir(dir)
    writeFile(dir / ProjectLayoutName, "(layout (imgui \"[Window")
    let got = loadLayoutFile(dir / ProjectLayoutName)
    doAssert not got.found and not fileExists(dir / ProjectLayoutName)
    doAssert got.notes.len == 1 and "moved to" in got.notes[0].text, $got.notes
    doAssert not loadLayoutFile(dir / "none.nif").found

  block lastExit:
    var st = startInProject(tmp / "app1")
    let file = st.layoutFile
    st.apply Command(kind: ckLayout, arrangement: ini)
    st.shutdown()
    let got = loadLayoutFile(file)
    doAssert got.found and got.layout.imgui == ini

  block retiredPlotPlacement:
    let config = tmp / "retired-plot"
    var initial = startInProject(config)
    let file = initial.layoutFile
    let project = initial.project.dir
    initial.shutdown()
    let oldIni = ini & "\n[Window][  Phase spectrum 1: trace 1###newplot-1]\nPos=20,50\n"
    let book = WindowBook(files: FilesWindow(filter: "kept filter"))
    let stored = layoutDocument(Layout(imgui: oldIni, windows: book))
    writeFile(file, stored)
    var st = appIn(config)
    defer: st.shutdown()
    st.apply Command(kind: ckOpenProject, projectPath: project)
    doAssert st.settle(st.inProject and st.layoutLoads > 0), "the layout was not restored"
    doAssert st.plots.len == 0, "opening a project reopened the retired analysis window"
    doAssert st.windows == book and st.loadedLayout.imgui == oldIni,
      "the retired placement lost the other window settings"
    st.flushFiles()
    doAssert readFile(file) == stored, "opening the project rewrote its saved layout"

  block acrossProjects:
    let configA = tmp / "layout-a"
    var a = startInProject(configA)
    a.apply Command(kind: ckWindows, window: widFiles, windowPatch: WindowPatch(
      order: some(FilesOrder(column: fscSize)), filter: some("A")))
    a.apply Command(kind: ckLayout, arrangement: ini)
    a.apply Command(kind: ckSaveLayout, layoutName: "Mine")
    let legacyIni = ini & "\n; older arrangement"
    let legacy = tmp / "Legacy.nif"
    a.apply Command(kind: ckLayout, arrangement: legacyIni)
    a.apply Command(kind: ckExportLayout, docPath: legacy)
    a.shutdown()
    let named = layoutPath(configA, "Mine")
    doAssert "(windows" notin readFile(named), "Save as wrote a window book"
    let legacyText = readFile(legacy)
    let fromA = loadLayoutFile(legacy)
    doAssert fromA.found and fromA.layout.windows.files.order ==
      some(FilesOrder(column: fscSize)) and fromA.layout.windows.files.filter == "A"

    let configB = tmp / "layout-b"
    var b = startInProject(configB)
    defer: b.shutdown()
    b.apply Command(kind: ckWindows, window: widFiles, windowPatch: WindowPatch(
      order: some(FilesOrder(column: fscModified)), filter: some("B")))
    b.apply Command(kind: ckWindows, window: widOutput,
      windowPatch: WindowPatch(output: OutputPatch(keepOwn: some(true))))
    b.apply Command(kind: ckWindows, window: widSlice,
      windowPatch: WindowPatch(slice: SlicePatch(order: some(sokStation))))
    b.apply Command(kind: ckWindows, window: widMap, windowPatch: WindowPatch(
      map: MapPatch(layers: @[MapLayerPatch(file: "survey.rps", role: mbrSource,
        kind: mbkSurvey, scale: some(2'f32), shown: some(false))])))
    let book = b.windows
    let rev = b.windowsRevision
    doAssert book.files.order == some(FilesOrder(column: fscModified)) and book.files.filter == "B"
    doAssert book.output.keepOwn and book.slice.order == sokStation and book.mapLayers.len == 1
    b.flushFiles()
    for (cmd, expectedIni) in [
        (Command(kind: ckLoadLayout, docPath: legacy), legacyIni),
        (Command(kind: ckLoadLayout, docPath: named), ini),
        (Command(kind: ckImportLayout, docPath: legacy), legacyIni),
        (Command(kind: ckImportLayout, docPath: named), ini)]:
      let label = $cmd.kind & " " & cmd.docPath.extractFilename
      let loads = b.layoutLoads
      b.apply(cmd)
      doAssert b.settle(b.layoutLoads == loads + 1), label & " did not load"
      doAssert b.loadedLayout.imgui == expectedIni, label & " lost the arrangement"
      doAssert b.windows == book, label & " changed the live window book"
      doAssert b.keptWindows == book, label & " changed the kept window book"
      doAssert b.windowsRevision == rev, label & " bumped the window book revision"
      doAssert b.loadedLayout.windows == WindowBook(), label & " returned a window book"
      # The frontend reports the arrangement once it has shown it.
      b.apply Command(kind: ckLayout, arrangement: b.loadedLayout.imgui)
      b.flushFiles()
      let saved = loadLayoutFile(b.layoutFile)
      doAssert saved.found and saved.layout.imgui == expectedIni, label & " was not saved"
      doAssert saved.layout.windows == book, label & " changed the window book on disk"
    doAssert "(windows" notin readFile(layoutPath(configB, "Legacy")),
      "Import kept the old window book in the named layout"
    doAssert readFile(legacy) == legacyText, "Import rewrote the chosen file"

  block saveAs:
    let dir = tmp / "app2"
    var st = appIn(dir)
    st.apply Command(kind: ckSaveLayout, layoutName: "Mine")
    doAssert st.log.has("the window layout is not known yet", sevWarning)
    st.apply Command(kind: ckLayout, arrangement: ini)
    st.apply Command(kind: ckSaveLayout, layoutName: "a/b")
    doAssert st.log.has("cannot hold", sevWarning)
    st.apply Command(kind: ckSaveLayout, layoutName: " Mine ")
    st.apply Command(kind: ckLayout, arrangement: ini & "\n; second")
    st.apply Command(kind: ckSaveLayout, layoutName: "Mine")
    st.flushFiles()
    doAssert st.settle(st.log.has("Layout \"Mine\" saved in "))
    doAssert st.layouts.len == 1 and st.layouts[0].name == "Mine", $st.layouts
    var problems: seq[string]
    let saved = readLayout(readFile(layoutPath(dir, "Mine")), "Mine.nif", problems)
    doAssert saved.name == "Mine" and saved.imgui == ini & "\n; second"
    # Load it: the frontend sees a new load.
    let loads = st.layoutLoads
    st.apply Command(kind: ckLoadLayout, docPath: layoutPath(dir, "Mine"))
    doAssert st.settle(st.layoutLoads == loads + 1)
    doAssert st.loadedLayout.imgui == ini & "\n; second" and st.loadedLayout.name == "Mine"
    doAssert st.log.has("Layout \"Mine\" loaded.")
    # Export, then import under the same name: kept as "Mine 2".
    let exported = tmp / "out" / "Mine.nif"
    st.apply Command(kind: ckExportLayout, docPath: exported)
    st.flushFiles()
    doAssert st.settle(st.log.has("Layout exported to " & exported & "."))
    st.apply Command(kind: ckImportLayout, docPath: exported)
    doAssert st.settle(st.layoutLoads == loads + 2)
    st.flushFiles()
    doAssert fileExists(layoutPath(dir, "Mine 2"))
    doAssert st.layouts.len == 2 and st.layouts[1].name == "Mine 2", $st.layouts
    # Failures are said, and change nothing.
    st.apply Command(kind: ckLoadLayout, docPath: tmp / "missing.nif")
    doAssert st.settle(st.log.has("Cannot load the layout in " & tmp / "missing.nif", sevError))
    writeFile(tmp / "bad.nif", "(layout")
    st.apply Command(kind: ckLoadLayout, docPath: tmp / "bad.nif")
    doAssert st.settle(st.log.has("Cannot load the layout: ", sevError))
    doAssert st.layoutLoads == loads + 2
    st.shutdown()

  block thousandsOfProblems:
    # A layout file can hold thousands of nodes this version does not use:
    # the first ones are said one by one, the rest counted, at start and at
    # an import alike.
    let dir = tmp / "noisy"
    createDir(dir)
    let text = "(layout (imgui \"[Window][x]\n\")" & repeat(" (gadget 1)", 5000) & ")"
    writeFile(dir / ProjectLayoutName, text)
    let got = loadLayoutFile(dir / ProjectLayoutName)
    doAssert got.found
    doAssert got.notes.len == MaxProblemLines + 1, $got.notes.len & " notes"
    doAssert "4980 more problems" in got.notes[^1].text, got.notes[^1].text
    var st = appIn(tmp / "noisyApp")
    let before = st.log.len
    st.apply Command(kind: ckLoadLayout, docPath: dir / ProjectLayoutName)
    doAssert st.settle(st.log.has("loaded."))
    doAssert st.log.len - before <= MaxProblemLines + 2, $(st.log.len - before) & " lines logged"
    writeFile(dir / "noisy settings.nif", "(settings (version 1)" & repeat(" (gadget 1)", 5000) &
      ")")
    st.apply Command(kind: ckImportSettings, docPath: dir / "noisy settings.nif")
    doAssert st.settle(st.log.has("Settings imported from"))
    doAssert st.log.len - before <= 2 * (MaxProblemLines + 2), $(st.log.len - before) &
      " lines logged"
    st.shutdown()

  block notKept:
    var st = initAppState() # no folder: layouts are not saved
    st.apply Command(kind: ckLayout, arrangement: ini)
    st.apply Command(kind: ckSaveLayout, layoutName: "Mine")
    doAssert st.log.has("layouts are not kept in this run", sevWarning)
    st.shutdown()

  block shippedPresets:
    # Every preset that ships reads, and arranges the dockspace (the frontend
    # builds the default arrangement when a layout holds none).
    let dir = currentSourcePath().parentDir.parentDir / "assets"
    var names: seq[string]
    for e in listLayouts("", [dir]):
      doAssert e.preset
      var problems: seq[string]
      let l = readLayout(readFile(e.path), e.path, problems)
      doAssert problems.len == 0, $problems
      doAssert l.name == e.name, l.name & " in " & e.path
      doAssert "[Docking][Data]" in l.imgui and "DockSpace" in l.imgui, e.path
      for id in ["[Window][plot]", "[Window][headers]", "[Window][Messages]",
          "[Window][files]", "[Window][records]", "[Window][jobs]", "[Window][map]"]:
        doAssert id in l.imgui, id & " not in " & e.path
      names.add e.name
    doAssert names == @["Plot and map", "Side by side", "Wide plot"], $names

  removeDir(tmp)

when isMainModule:
  main()
