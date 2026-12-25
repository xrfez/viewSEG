## A map layer's size scale and show tick, kept in the window book (`layout.nif`,
## `(windows (map (layer ...)))`), with an open project only. A layer is named by the
## project-relative path, the role and the kind. Only a departure from untouched (scale 1,
## shown) is written. An entry whose layer is not loaded is kept. Group ticks, pan, zoom,
## filters, the ruler and underlay rows are not in the book.
##
## Seen to fail: with the gate in the `ckWindows` command left at the Output window and the
## Slice dialog, a session with no project kept the map choices ("no project: the book would
## keep them"); with the scale check left out of the command, "the refusal was not in words";
## with an outside path taken by the book, "a layer outside the project was written"; with a
## save that left a default book unwritten, `"(map" notin squeezed(readFile(jobA /
## ProjectLayoutName))` and the file still held the layer. With a map patch that only applied
## book entries still present, a loaded layer returned to untouched stayed at scale 2 ("stayed
## at 2.0") and a hidden one stayed hidden. With the shot layer named by the imported file,
## `unloadedShotLog` found a project-relative path; with the table's layer given no book
## name (`mapFileToken` without its `ShotTablePath` arm), "the table layer has no book name",
## and with that arm but no `adoptMapFile` when the table's layer appears, "the table layer's
## size did not survive reopen". With `setShotLayer` putting a loaded log's
## layer back while the table has rows, a remap left two shot layers ("a remap put the loaded
## log's layer beside the table's"). With every map tick cleared on project open, "opening a
## project cleared the highlight tick". With a map patch that reset only a loaded layer, a
## layer returned to untouched while unloaded was drawn at 2.0 again ("drawn at 2.0") and a
## hidden one stayed hidden ("stayed hidden"), both when a survey file was loaded again
## (`takeSurvey`) and when a shot log's layer was put back (`setShotLayer`).
##
## `marksSize`, the one size of the filters' marks, seen to fail with each of these removed
## alone: the range and the marks' refusals of `takeLayer`; the marks kept out of
## `clearMapLayerChoices`; the no-project guard and the reset of `adoptLoadedMap`; the two
## refusals of `mapLayersProblem`; the name checks of `putMap` and of the reader; the
## writer leaving out the file. The marks' own largest size, not a layer's, in each of
## `takeLayer` ("x3.1 was taken for the marks"), `setScale`, `mapLayersProblem` and the
## reader; a layer's kept at x8 ("x8 was refused for a layer"; in the reader "not the marks'
## x3.1 alone was refused"); the reader's words for marks with a file or as receivers, and
## its dropping of their tick.

import std/[json, math, options, os, strutils]
import viewSEG/core/[layouts, optiondocs, project, state]
import viewSEG/remote/tools
import viewSEG/view/maplayers
import utils/[fixtures, records, waiting]

func squeezed(s: string): string =
  for c in s:
    if c notin {' ', '\n', '\r', '\t'}: result.add c

proc start(dir: string): AppState =
  createDir(dir)
  result = initAppState()
  result.keepLayoutsIn(dir, [])

proc layer(file: string; role: MapBookRole; kind: MapBookKind; scale = 1'f32;
    shown = true): MapLayerPatch =
  result = MapLayerPatch(file: file, role: role, kind: kind)
  if scale != 1: result.scale = some(scale)
  if not shown: result.shown = some(false)

proc mapBook(layers: varargs[MapLayerPatch]): WindowBook =
  result.apply(widMap, WindowPatch(map: MapPatch(layers: @layers)))

proc setMap(st: var AppState; layers: seq[MapLayerPatch]; origin = coWindow) =
  st.apply Command(kind: ckWindows, origin: origin, window: widMap,
    windowPatch: WindowPatch(map: MapPatch(layers: layers)))

func drawnScale(st: AppState; key: MapLayerKey): float32 =
  result = -1
  for v in st.mapLayers(MapInk()):
    if v.key == key: return v.scale

func drawnOwn(st: AppState; key: MapLayerKey): bool =
  for v in st.mapLayers(MapInk()):
    if v.key == key: return v.own

func logText(st: AppState): string =
  for e in st.log: result.add e.text & " | "

func layerPath(st: AppState; origin: LayerOrigin): string =
  for l in st.survey.layers:
    if l.origin == origin: return l.path

const
  Src = "survey/files/a.rps"
  Rcv = "survey/files/b.rps"

proc main*() =
  block untouched:
    let plain = squeezed(layoutDocument(Layout(imgui: "x")))
    doAssert "(map" notin plain, "an untouched book wrote a map node: " & plain
    doAssert not compiles(WindowBook().hiddenGroups) and not compiles(WindowBook().view) and
      not compiles(WindowBook().ruler) and not compiles(WindowBook().underlays) and
      not compiles(MapLayerEntry().scale) and not compiles(MapLayerEntry().hidden) and
      not compiles(mbkHighlight), "a choice the book must not keep is in it"
    doAssert mapBook().mapLayers.len == 0
    doAssert mapBook(layer(Src, mbrSource, mbkSurvey)).mapLayers.len == 0,
      "an untouched layer was stored"

  block roundTrip:
    let kept = mapBook(layer(Src, mbrSource, mbkSurvey, 2, false),
      layer(Rcv, mbrReceiver, mbkTraces, 0.5))
    let l = Layout(name: "M", imgui: "[Window][x]\n", windows: kept)
    var problems: seq[string]
    let back = readLayout(layoutDocument(l), "x.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back == l, "the map choices did not round-trip"
    doAssert back.windows.mapLayers.len == 2
    doAssert back.windows.mapLayers[0].file == Src and
      back.windows.mapLayers[0].role == mbrSource and
      back.windows.mapLayers[0].kind == mbkSurvey and
      back.windows.mapLayers[0].scaleOf == 2 and not back.windows.mapLayers[0].shown
    doAssert back.windows.mapLayers[1].file == Rcv and
      back.windows.mapLayers[1].kind == mbkTraces and
      back.windows.mapLayers[1].scaleOf == 0.5 and back.windows.mapLayers[1].shown
    let text = squeezed(layoutDocument(l))
    doAssert "(map(layer(file(path\"" & Src & "\"))(rolesource)(kindsurvey)(scale2.0)" &
      "(shownoff))(layer(file(path\"" & Rcv & "\"))(rolereceiver)(kindtraces)(scale0.5)))" in
      text, text
    doAssert "absolute" notin text and "hiddenGroups" notin text
    # choosing the untouched state again removes the entry, and only that entry
    var b = kept
    b.apply(widMap, WindowPatch(map: MapPatch(layers: @[
      MapLayerPatch(file: Src, role: mbrSource, kind: mbkSurvey, scale: some(1'f32),
        shown: some(true))])))
    doAssert b.mapLayers.len == 1 and b.mapLayers[0].file == Rcv, "back to untouched stayed"
    doAssert "(kindsurvey)" notin squeezed(layoutDocument(Layout(imgui: "x", windows: b)))

  block partial:
    var b = mapBook(layer(Src, mbrSource, mbkSurvey, 2, false),
      layer(Rcv, mbrReceiver, mbkSurvey, 3))
    b.apply(widMap, WindowPatch(map: MapPatch(layers: @[
      MapLayerPatch(file: Src, role: mbrSource, kind: mbkSurvey, scale: some(4'f32))])))
    doAssert b.mapLayers[0].scaleOf == 4 and not b.mapLayers[0].shown and
      b.mapLayers[1].scaleOf == 3, "a patch of one field changed another layer or field"
    b.apply(widMap, WindowPatch())
    doAssert b.mapLayers[0].scaleOf == 4, "an empty patch changed the book"
    let given = b.given(widMap, WindowPatch(map: MapPatch(layers: @[
      MapLayerPatch(file: Src, role: mbrSource, kind: mbkSurvey, shown: some(true))])))
    doAssert given.map.layers.len == 1 and given.map.layers[0].shown == some(false) and
      given.map.layers[0].scale.isNone, "given prefilled what was not asked"
    var c = mapBook(layer(Src, mbrSource, mbkSurvey, 2))
    c.apply(widSlice, WindowPatch(slice: SlicePatch(align: some(sakLinear))))
    c.apply(widOutput, WindowPatch(output: OutputPatch(mirror: some(false))))
    doAssert c.mapLayers[0].scaleOf == 2 and c.slice.align == sakLinear and not c.output.mirror,
      "a patch for another window changed the map"
    c.apply(widMap, WindowPatch(map: MapPatch(layers: @[layer(Rcv, mbrSource, mbkShotLog, 2)]),
      slice: SlicePatch(order: some(sokStation)),
      output: OutputPatch(keepOwn: some(true))))
    doAssert c.slice.order == sokSource and not c.output.keepOwn and c.mapLayers.len == 2,
      "a map patch changed another window's fields"

  block damaged:
    const head = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n"
    var problems: seq[string]
    let bad = head & "(windows (map (colour red) (layer (file (path \"" & Src &
      "\")) (role source) (kind survey) (scale 9) (shown off)) (layer (file (path \"" &
      Src & "\")) (role source) (kind survey) (scale 2.0)) (layer (file (path \"../out.rps\")) " &
      "(role source) (kind survey) (scale 2.0)) (layer (file (path \"" & Rcv &
      "\")) (role source) (kind no) (scale 2)))))"
    let back = readLayout(bad, "bad.nif", problems)
    doAssert back.windows.mapLayers.len == 1 and back.windows.mapLayers[0].scaleOf == 2,
      "a later good entry was dropped with the bad one: " & $back.windows.mapLayers
    doAssert problems.len >= 4, $problems
    doAssert "in (map) is not known" in problems[0], $problems
    doAssert "(scale) is not a size" in problems[1], $problems
    doAssert "project-relative" in problems[2], $problems
    doAssert "(kind) is not survey, traces, shotlog or marks" in problems[3], $problems
    problems.setLen 0
    let marked = head & "(windows (map (layer (file (path \"" & Src &
      "\")) (role source) (kind marks) (scale 2.5)) (layer (role receiver) (kind marks)" &
      " (scale 2.5)) (layer (role source) (kind marks) (scale 2.0) (shown off)))))"
    let marks = readLayout(marked, "marks.nif", problems)
    doAssert marks.windows.mapLayers.len == 1 and marks.windows.mapLayers[0].scaleOf == 2 and
      problems.len == 3, "marks with a file or as receivers were kept: " & $problems
    for i in 0 .. 1:
      doAssert "the marks name no file and are sources" in problems[i], $problems
    doAssert "the marks have no tick" in problems[2] and marks.windows.mapLayers[0].shown,
      "the marks' tick was kept: " & $problems
    problems.setLen 0
    # The marks' largest size is less than a layer's, wherever the kind stands.
    let large = head & "(windows (map (layer (scale 3.1) (role source) (kind marks))" &
      " (layer (role source) (kind marks) (scale 3.1)) (layer (role source) (kind marks)" &
      " (scale 3.0)) (layer (scale 8.0) (file (path \"" & Src & "\")) (role source)" &
      " (kind survey)))))"
    let sizes = readLayout(large, "large.nif", problems)
    doAssert problems.len == 2, "not the marks' x3.1 alone was refused: " & $problems
    for said in problems:
      doAssert "(scale) is not a size from 0.25 to 3.0" in said, said
    doAssert sizes.windows.mapLayers.len == 2 and sizes.windows.mapLayers[0].scaleOf == 3 and
      sizes.windows.mapLayers[1].scaleOf == 8, $sizes.windows.mapLayers
    problems.setLen 0
    let twice = head & "(windows (map (layer (file (path \"" & Src &
      "\")) (role source) (kind survey) (scale 2.0) (shown off)) (layer (file (path \"" &
      Src & "\")) (role source) (kind survey) (scale 3.0)))))"
    let kept = readLayout(twice, "twice.nif", problems)
    doAssert kept.windows.mapLayers.len == 1 and kept.windows.mapLayers[0].scaleOf == 2
    doAssert problems.len == 1 and "given twice" in problems[0], $problems
    problems.setLen 0
    var many = "(windows (map"
    for i in 0 .. MaxMapLayers:
      many.add " (layer (file (path \"survey/f" & $i & ".rps\")) (role source) (kind survey) " &
        "(scale 2.0))"
    many.add ")))"
    let over = readLayout(head & many, "over.nif", problems)
    doAssert over.windows.mapLayers.len == MaxMapLayers, $over.windows.mapLayers.len
    doAssert problems.len == 1 and "at most " & $MaxMapLayers in problems[0], $problems

  let tmp = getTempDir() / ("viewseg_tmapbook_" & $getCurrentProcessId())
  removeDir(tmp)
  createDir(tmp)

  block token:
    let dir = tmp / "tok"
    let inside = dir / "survey" / "files" / "a.rps"
    createDir(inside.parentDir)
    writeFile(inside, "x")
    doAssert mapFileToken(dir, inside) == "survey/files/a.rps", mapFileToken(dir, inside)
    doAssert mapFileToken(dir, tmp / "other.rps").len == 0
    doAssert mapFileToken("", inside).len == 0
    doAssert not "../x".isMapToken and not "/tmp/x".isMapToken and not "a\\b".isMapToken
    doAssert "survey/files/a.rps".isMapToken

  block noProject:
    let cfg = tmp / "none"
    var st = start(cfg)
    st.setMap(@[layer(Src, mbrSource, mbkSurvey, 2, false)])
    doAssert st.windows.mapLayers.len == 1 and st.windows.mapLayers[0].scaleOf == 2,
      "the session did not show the choice"
    doAssert st.keptWindows.mapLayers.len == 0, "no project: the book would keep them"
    st.setMap(@[layer("/tmp/outside.rps", mbrSource, mbkSurvey, 2)])
    doAssert st.windows.mapLayers.len == 1 and st.windows.mapLayers[0].file == Src,
      "a layer outside the project was written"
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
    st.setMap(@[layer(Src, mbrSource, mbkSurvey, 2)], coAgent)
    doAssert st.windows.mapLayers.len == 1, "an agent's choice did not show"
    doAssert st.keptWindows.mapLayers.len == 0, "look wrote what a save keeps"
    st.agentLevel = alChange
    st.setMap(@[layer(Src, mbrReceiver, mbkSurvey, 3)], coAgent)
    doAssert st.keptWindows.mapLayers.len == 0, "change wrote what a save keeps"
    st.flushFiles()
    doAssert not fileExists(job / ProjectLayoutName) or
      "(map" notin squeezed(readFile(job / ProjectLayoutName)),
      "an agent below keep reached layout.nif"
    st.agentLevel = alKeep
    st.setMap(@[layer(Src, mbrSource, mbkSurvey, 2, false)], coAgent)
    doAssert st.keptWindows.mapLayers.len == 1 and not st.keptWindows.mapLayers[0].shown,
      "keep did not write the choice"
    let fe = Frontend()
    var applied = false
    let command = %*{"kind": "window settings", "window": "map", "windowPatch": {"map": {
      "layers": [{"file": Src, "role": "source", "kind": "survey", "scale": 4}]}}}
    let answer = st.runCommand(fe, $command, applied)
    doAssert applied, $command & ": " & answer
    doAssert st.windows.mapLayers[0].scaleOf == 4 and not st.windows.mapLayers[0].shown,
      "a partial patch reset the tick"
    doAssert st.windows.slice == SliceDialog() and st.windows.output == OutputWindow(),
      "a map patch changed another window"
    st.flushFiles()
    doAssert "(scale4.0)(shownoff)" in squeezed(readFile(job / ProjectLayoutName)),
      readFile(job / ProjectLayoutName)
    # an entry for a layer that is not loaded survives the save
    doAssert st.survey.layers.len == 0
    doAssert st.keptWindows.mapLayers[0].file == Src
    st.shutdown()

  block refusedInWords:
    let cfg = tmp / "refuse"
    let field = tmp / "refuse-field"
    let job = tmp / "RefuseJob"
    createDir(field)
    var st = start(cfg)
    st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
    doAssert settle(st, st.inProject), "the project did not open"
    st.agentLevel = alKeep
    st.setMap(@[layer(Src, mbrSource, mbkSurvey, 2)], coAgent)
    let fe = Frontend()
    for (bad, words) in [
        (%*{"kind": "window settings", "window": "map", "windowPatch": {"map": {
          "layers": [{"file": Src, "role": "source", "kind": "survey", "scale": 9,
            "shown": false}]}}}, "outside"),
        (%*{"kind": "window settings", "window": "map", "windowPatch": {"map": {
          "layers": [{"file": Src, "role": "source", "kind": "survey", "scale": 2},
            {"file": Src, "role": "source", "kind": "survey", "scale": 3}]}}}, "given twice"),
        (%*{"kind": "window settings", "window": "map", "windowPatch": {"map": {
          "colour": "red", "layers": [{"file": Src, "role": "source", "kind": "survey",
            "scale": 3}]}}}, "no field")]:
      var applied = false
      let answer = st.runCommand(fe, $bad, applied)
      doAssert words in answer, "the refusal was not in words: " & answer
      doAssert st.windows.mapLayers.len == 1 and st.windows.mapLayers[0].scaleOf == 2 and
        st.windows.mapLayers[0].shown, "a refused command changed the book: " & answer
    var over = newJArray()
    for i in 0 .. MaxMapLayers:
      over.add %*{"file": "survey/f" & $i & ".rps", "role": "source", "kind": "survey",
        "scale": 2}
    var applied = false
    let tooMany = %*{"kind": "window settings", "window": "map",
      "windowPatch": {"map": {"layers": over}}}
    let answer = st.runCommand(fe, $tooMany, applied)
    doAssert "at most " & $MaxMapLayers in answer, "the refusal was not in words: " & answer
    doAssert st.windows.mapLayers.len == 1, "a list over the cap was taken"
    st.apply Command(kind: ckWindows, origin: coAgent, window: widMap,
      windowPatch: WindowPatch(map: MapPatch(layers: @[
        MapLayerPatch(file: Src, role: mbrSource, kind: mbkSurvey, scale: some(float32(NaN)))])))
    doAssert "not a number" in st.log[st.log.len - 1].text, st.log[st.log.len - 1].text
    doAssert st.windows.mapLayers[0].scaleOf == 2, "NaN was taken"
    st.shutdown()

  block project:
    let cfg = tmp / "switch"
    let field = tmp / "switch-field"
    let jobA = tmp / "JobA"
    let jobB = tmp / "JobB"
    createDir(field)
    var st = start(cfg)
    st.setMap(@[layer(Src, mbrSource, mbkSurvey, 4)])
    st.apply Command(kind: ckNewProject, projectPath: jobA, dataFolders: @[field])
    doAssert settle(st, st.inProject and st.project.dir == jobA), "project A did not open"
    doAssert st.windows.mapLayers.len == 0, "the session's choice was shown in A"
    st.setMap(@[layer(Src, mbrSource, mbkSurvey, 2, false), layer(Rcv, mbrReceiver, mbkSurvey, 3)])
    st.flushFiles()
    let written = squeezed(readFile(jobA / ProjectLayoutName))
    doAssert "(scale2.0)(shownoff)" in written and "(scale3.0)" in written, written
    let bytes = readFile(jobA / ProjectLayoutName)
    st.apply Command(kind: ckNewProject, projectPath: jobB, dataFolders: @[field])
    doAssert settle(st, st.inProject and st.project.dir == jobB), "project B did not open"
    doAssert st.windows.mapLayers.len == 0, "A's choices were carried into B"
    st.flushFiles()
    if fileExists(jobB / ProjectLayoutName):
      doAssert "(map" notin squeezed(readFile(jobB / ProjectLayoutName)),
        "switching wrote the map choices into B"
    doAssert readFile(jobA / ProjectLayoutName) == bytes, "opening B rewrote A's layout"
    st.setMap(@[layer(Src, mbrReceiver, mbkTraces, 0.5)])
    st.flushFiles()
    st.apply Command(kind: ckOpenProject, projectPath: jobA)
    doAssert settle(st, st.inProject and st.project.dir == jobA), "project A did not reopen"
    doAssert st.windows.mapLayers.len == 2 and st.windows.mapLayers[0].scaleOf == 2 and
      not st.windows.mapLayers[0].shown and st.windows.mapLayers[1].scaleOf == 3,
      "A's choices did not come back, or B's came"
    # scale 1 and shown is not a departure: post both, or the helper omits them
    st.apply Command(kind: ckWindows, window: widMap, windowPatch: WindowPatch(map: MapPatch(
      layers: @[MapLayerPatch(file: Src, role: mbrSource, kind: mbkSurvey, scale: some(1'f32),
        shown: some(true)),
        MapLayerPatch(file: Rcv, role: mbrReceiver, kind: mbkSurvey, scale: some(1'f32),
          shown: some(true))])))
    doAssert st.keptWindows.mapLayers.len == 0, "back to untouched left an entry"
    st.flushFiles()
    doAssert "(map" notin squeezed(readFile(jobA / ProjectLayoutName)),
      readFile(jobA / ProjectLayoutName)
    var s = st.settings
    s.map.hiddenGroups.incl mgPreplot
    st.apply Command(kind: ckSettings, settings: s)
    doAssert st.windows.mapLayers.len == 0 and mgPreplot in st.settings.map.hiddenGroups,
      "a group tick reached the window book"
    st.apply Command(kind: ckCloseProject)
    doAssert settle(st, not st.inProject), "the project did not close"
    doAssert st.windows.mapLayers.len == 0 and st.keptWindows.mapLayers.len == 0,
      "the project's choices stayed after it closed"
    st.shutdown()

  block liveFollowsBook:
    # A loaded layer the book returns to untouched is drawn that way, whoever sent the patch.
    withFixtures fx:
      let field = fx.dir / "field"
      createDir(field)
      let sps = fx.mapSps()
      var st = start(fx.dir / "cfg")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Job", dataFolders: @[field])
      doAssert settle(st, st.inProject), "the project did not open"
      let src = st.project.dir / "survey" / "map.s"
      createDir(src.parentDir)
      copyFile(sps.s, src)
      st.apply Command(kind: ckLoadSurvey, paths: @[src])
      doAssert settle(st, st.survey.layers.len == 1 and st.jobs.active.len == 0),
        "the survey was not loaded"
      let path = st.layerPath(loSurveyFile)
      let token = mapFileToken(st.project.dir, path)
      doAssert token.len > 0, "the loaded file is not in the project: " & path
      let key = MapLayerKey(kind: mlSurveyFile, path: path, role: prSource)
      st.apply Command(kind: ckMapLayer, mapLayer: key, shown: true, mapScale: 2)
      st.setMap(@[layer(token, mbrSource, mbkSurvey, 2)])
      doAssert st.map.scaleOf(key) == 2
      st.apply Command(kind: ckWindows, origin: coAgent, window: widMap,
        windowPatch: WindowPatch(map: MapPatch(layers: @[
          MapLayerPatch(file: token, role: mbrSource, kind: mbkSurvey, scale: some(1'f32),
            shown: some(true))])))
      doAssert st.windows.mapLayers.len == 0, "an untouched layer stayed in the book"
      doAssert st.map.scaleOf(key) == 1, "stayed at " & $st.map.scaleOf(key)
      doAssert st.map.shown(key), "a layer returned to untouched stayed hidden"
      doAssert st.drawnScale(key) == 1 and st.drawnOwn(key)
      st.apply Command(kind: ckMapLayer, mapLayer: key, shown: false)
      st.setMap(@[layer(token, mbrSource, mbkSurvey, shown = false)])
      doAssert not st.map.shown(key)
      st.apply Command(kind: ckWindows, origin: coAgent, window: widMap,
        windowPatch: WindowPatch(map: MapPatch(layers: @[
          MapLayerPatch(file: token, role: mbrSource, kind: mbkSurvey, scale: some(1'f32),
            shown: some(true))])))
      doAssert st.map.shown(key), "a hidden layer the book returned to shown stayed hidden"
      doAssert st.map.scaleOf(key) == 1 and st.drawnOwn(key)
      st.setMap(@[layer(token, mbrSource, mbkSurvey, 2)], coAgent)
      doAssert st.map.scaleOf(key) == 2 and st.drawnScale(key) == 2,
        "the book set a scale the map did not draw"
      let outKey = MapLayerKey(kind: mlSurveyFile, path: fx.dir / "other.r", role: prSource)
      st.apply Command(kind: ckMapLayer, mapLayer: outKey, shown: true, mapScale: 3)
      st.setMap(@[layer(token, mbrSource, mbkSurvey, 4)])
      doAssert st.map.scaleOf(outKey) == 3 and st.map.shown(outKey),
        "a layer the book does not name was reset"
      st.shutdown()

  block shotLogName:
    # The project keeps no copy of a shot log: the layout names no outside path (here the
    # project has no database, so the log fills a table for this run, named by the table's
    # stable name). Opening the project again brings no table for this run back.
    let sample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"
    withFixtures fx:
      let field = fx.dir / "field"
      createDir(field)
      var st = start(fx.dir / "cfg")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "JobS", dataFolders: @[field])
      doAssert settle(st, st.inProject and st.jobs.active.len == 0), "the project did not open"
      st.apply Command(kind: ckImportShotLog, logPath: sample)
      # this project has no database open: the log fills a table for this run only
      doAssert settle(st, st.shotTableView != nil and st.shotTableView.view.rows.len > 0 and
        st.layerPath(loShotLog).len > 0), "the shot log was not read"
      doAssert st.shotTableState.session and st.shotTableListed
      let path = st.layerPath(loShotLog)
      let token = mapFileToken(st.project.dir, path)
      let key = MapLayerKey(kind: mlShotLog, path: path, role: prSource)
      st.apply Command(kind: ckMapLayer, mapLayer: key, shown: true, mapScale: 2)
      if token.len > 0: st.setMap(@[layer(token, mbrSource, mbkShotLog, 2)])
      doAssert settle(st, st.jobs.active.len == 0), "the import did not finish"
      st.flushFiles()
      # the table's layer is named by its stable name, never by the file read from outside
      for l in st.keptWindows.mapLayers:
        doAssert l.file == ShotTablePath, "layout kept a layer the project does not hold: " &
          l.file
      let layoutFile = st.project.dir / ProjectLayoutName
      doAssert not fileExists(layoutFile) or sample notin readFile(layoutFile),
        "the outside path was written"
      let job = st.project.dir
      st.apply Command(kind: ckCloseProject)
      doAssert settle(st, not st.inProject and st.jobs.active.len == 0), "the project did not close"
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert settle(st, st.inProject and st.jobs.active.len == 0), "the project did not open"
      doAssert not st.shotTableListed, "the table for this run came back after a reopen"
      st.shutdown()

  block sessionTicks:
    # A hide of the highlight, and a size on a file the project does not hold, last the
    # session. A size on a file the book can name does not carry into a project that has none.
    withFixtures fx:
      let job = fx.dir / "JobH"
      let field = fx.dir / "field"
      createDir(field)
      let inside = job / "survey" / "files" / "a.rps"
      let outside = fx.dir / "other.rps"
      var st = start(fx.dir / "cfg")
      st.apply Command(kind: ckMapLayer, mapLayer: HighlightKey, shown: false)
      st.apply Command(kind: ckMapLayer, mapLayer: MapLayerKey(kind: mlSurveyFile,
        path: outside, role: prSource), shown: true, mapScale: 2)
      st.apply Command(kind: ckMapLayer, mapLayer: MapLayerKey(kind: mlSurveyFile,
        path: inside, role: prSource), shown: true, mapScale: 3)
      doAssert not st.map.shown(HighlightKey)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert settle(st, st.inProject), "the project did not open"
      doAssert not st.map.shown(HighlightKey), "opening a project cleared the highlight tick"
      doAssert st.map.scaleOf(MapLayerKey(kind: mlSurveyFile, path: outside, role: prSource)) == 2,
        "a layer the book does not keep lost its size"
      doAssert st.map.scaleOf(MapLayerKey(kind: mlSurveyFile, path: inside, role: prSource)) == 1,
        "a layer the book keeps carried a session size into the project"
      st.shutdown()

  block unloadedFollowsBook:
    # A window settings patch that returns a layer to untouched also clears what the session
    # remembers for that key, loaded or not, so a later load applies the book's absence.
    # takeSurvey applies the book when a survey file is loaded. setShotLayer applies it when
    # a shot log's layer is put back. Neither applied an absence.
    withFixtures fx:
      let field = fx.dir / "field"
      createDir(field)
      let sps = fx.mapSps()
      var st = start(fx.dir / "cfg")
      let job = fx.dir / "JobU"
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert settle(st, st.inProject), "the project did not open"
      let a = job / "survey" / "a.s"
      let b = job / "survey" / "b.s"
      let c = job / "survey" / "c.s"
      createDir(a.parentDir)
      copyFile(sps.s, a)
      copyFile(sps.s, b)
      copyFile(sps.s, c)
      st.agentLevel = alKeep
      st.apply Command(kind: ckLoadSurvey, paths: @[a])
      doAssert settle(st, st.jobs.active.len == 0 and st.layerPath(loSurveyFile).len > 0),
        "the survey was not loaded"
      let path = st.layerPath(loSurveyFile)
      let token = mapFileToken(st.project.dir, path)
      doAssert token.len > 0, "the loaded file is not in the project: " & path
      let key = MapLayerKey(kind: mlSurveyFile, path: path, role: prSource)
      let other = MapLayerKey(kind: mlSurveyFile, path: c, role: prSource)
      st.apply Command(kind: ckMapLayer, mapLayer: key, shown: true, mapScale: 2)
      st.setMap(@[layer(token, mbrSource, mbkSurvey, 2)])
      st.apply Command(kind: ckMapLayer, mapLayer: other, shown: true, mapScale: 3)
      doAssert st.map.scaleOf(key) == 2
      st.apply Command(kind: ckLoadSurvey, paths: @[b])
      doAssert settle(st, st.jobs.active.len == 0 and st.layerPath(loSurveyFile) != path),
        "the other source file did not replace it: " & st.layerPath(loSurveyFile)
      doAssert st.map.scaleOf(key) == 2, "the size was forgotten when the layer was unloaded"
      st.apply Command(kind: ckWindows, origin: coAgent, window: widMap,
        windowPatch: WindowPatch(map: MapPatch(layers: @[
          MapLayerPatch(file: token, role: mbrSource, kind: mbkSurvey, scale: some(1'f32),
            shown: some(true))])))
      doAssert st.windows.mapAt(token, mbrSource, mbkSurvey) < 0,
        "an untouched layer stayed in the book"
      doAssert st.map.scaleOf(other) == 3, "a patch of another layer cleared a session-only size"
      st.apply Command(kind: ckLoadSurvey, paths: @[path])
      doAssert settle(st, st.jobs.active.len == 0 and st.layerPath(loSurveyFile) == path),
        "the survey was not loaded again"
      doAssert st.map.scaleOf(key) == 1, "drawn at " & $st.map.scaleOf(key)
      doAssert st.drawnScale(key) == 1 and st.map.shown(key) and st.drawnOwn(key)
      doAssert st.windows.mapAt(token, mbrSource, mbkSurvey) < 0, "the later load wrote an entry"
      st.apply Command(kind: ckMapLayer, mapLayer: key, shown: false)
      st.setMap(@[layer(token, mbrSource, mbkSurvey, shown = false)])
      doAssert not st.map.shown(key)
      st.apply Command(kind: ckLoadSurvey, paths: @[b])
      doAssert settle(st, st.jobs.active.len == 0 and st.layerPath(loSurveyFile) != path),
        "the other source file did not replace it again"
      doAssert not st.map.shown(key), "the tick was forgotten when the layer was unloaded"
      st.apply Command(kind: ckWindows, origin: coAgent, window: widMap,
        windowPatch: WindowPatch(map: MapPatch(layers: @[
          MapLayerPatch(file: token, role: mbrSource, kind: mbkSurvey, scale: some(1'f32),
            shown: some(true))])))
      doAssert st.windows.mapAt(token, mbrSource, mbkSurvey) < 0
      st.apply Command(kind: ckLoadSurvey, paths: @[path])
      doAssert settle(st, st.jobs.active.len == 0 and st.layerPath(loSurveyFile) == path),
        "the survey was not loaded again"
      doAssert st.map.shown(key), "stayed hidden"
      doAssert st.map.scaleOf(key) == 1 and st.drawnOwn(key) and st.drawnScale(key) == 1
      st.shutdown()

  block unloadedShotLog:
    # The map's shot layer is the project's shot table, not a copy of the imported file.
    # The book names it "shot table": its size and tick are kept with the project and come
    # back after a close and open and after a restart.
    let sample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"
    withFixtures fx:
      let field = fx.dir / "field"
      createDir(field)
      var st = start(fx.dir / "cfg")
      st.rememberFilesIn(fx.dir / "cfg")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "JobL", dataFolders: @[field])
      doAssert settle(st, st.inProject and st.recordsReady and st.jobs.active.len == 0),
        "the project did not open"
      st.agentLevel = alKeep
      st.apply Command(kind: ckImportShotLog, logPath: sample)
      doAssert settle(st, st.shotTableListed and st.jobs.active.len == 0 and
        st.shotTableOnMap.layers == 1), "the shot table's layer was not listed"
      let on = st.shotTableOnMap
      doAssert on.layers == 1 and on.points > 0, "layers " & $on.layers & " points " & $on.points
      var path = ""
      var id = 0
      for l in st.survey.layers:
        if l.origin == loShotLog:
          path = l.path
          id = l.shotLog
      doAssert path == ShotTablePath and id == ShotTableLogId, path & " id " & $id
      doAssert mapFileToken(st.project.dir, path) == ShotTablePath,
        "the table layer has no book name: " & mapFileToken(st.project.dir, path)
      var listed = ""
      for v in st.mapLayers(MapInk()):
        if v.key.kind == mlShotLog: listed = v.name
      doAssert listed == "Shots of Shot table", listed
      let key = MapLayerKey(kind: mlShotLog, path: path, role: prSource)
      st.apply Command(kind: ckMapLayer, mapLayer: key, shown: false, mapScale: 2)
      st.setMap(@[layer(ShotTablePath, mbrSource, mbkShotLog, 2, shown = false)])
      doAssert st.map.scaleOf(key) == 2 and not st.map.shown(key)
      doAssert st.windows.mapAt(ShotTablePath, mbrSource, mbkShotLog) >= 0,
        "the table layer's size was not kept"
      st.apply Command(kind: ckCloseProject)
      doAssert settle(st, not st.inProject and st.jobs.active.len == 0),
        "the project did not close"
      st.apply Command(kind: ckOpenProject, projectPath: fx.dir / "JobL")
      doAssert settle(st, st.inProject and st.recordsReady and st.jobs.active.len == 0 and
        st.shotTableListed and st.shotTableOnMap.layers == 1 and
        st.shotTableOnMap.points > 0),
        "reopen did not bring the table and its layer back"
      doAssert st.layerPath(loShotLog) == "shot table", st.layerPath(loShotLog)
      doAssert st.map.scaleOf(key) == 2 and not st.map.shown(key),
        "the table layer's size did not survive reopen"
      st.flushFiles()
      doAssert "shottable" in squeezed(readFile(fx.dir / "JobL" / ProjectLayoutName)),
        "layout.nif does not name the table layer"
      st.shutdown()
      # A restart: a new session, nothing remembered but what the project keeps.
      var again2 = start(fx.dir / "cfg")
      again2.rememberFilesIn(fx.dir / "cfg")
      doAssert again2.map.scaleOf(key) == 1 and again2.map.shown(key)
      again2.apply Command(kind: ckOpenProject, projectPath: fx.dir / "JobL")
      doAssert settle(again2, again2.inProject and again2.recordsReady and
        again2.jobs.active.len == 0 and again2.shotTableOnMap.layers == 1),
        "the table layer did not come back after a restart: " & again2.logText
      doAssert again2.map.scaleOf(key) == 2 and not again2.map.shown(key) and
        again2.drawnScale(key) == 2 and not again2.drawnOwn(key),
        "the table layer's size or tick did not survive a restart: " &
        $again2.map.scaleOf(key) & " shown " & $again2.map.shown(key)
      again2.shutdown()

  block sessionOnlySurvives:
    # A size and a tick set by the map-layer command alone still survive the file being
    # unloaded and loaded again: with no project, and at a level that does not keep.
    withFixtures fx:
      let sps = fx.mapSps()
      let a = fx.dir / "a.s"
      let b = fx.dir / "b.s"
      copyFile(sps.s, a)
      copyFile(sps.s, b)
      var st = start(fx.dir / "cfg0")
      st.apply Command(kind: ckLoadSurvey, paths: @[a])
      doAssert settle(st, st.jobs.active.len == 0 and st.layerPath(loSurveyFile).len > 0),
        "the survey was not loaded"
      let path = st.layerPath(loSurveyFile)
      let key = MapLayerKey(kind: mlSurveyFile, path: path, role: prSource)
      st.apply Command(kind: ckMapLayer, mapLayer: key, shown: false, mapScale: 2)
      st.apply Command(kind: ckLoadSurvey, paths: @[b])
      doAssert settle(st, st.jobs.active.len == 0 and st.layerPath(loSurveyFile) != path),
        "the other source file did not replace it"
      st.apply Command(kind: ckLoadSurvey, paths: @[path])
      doAssert settle(st, st.jobs.active.len == 0 and st.layerPath(loSurveyFile) == path),
        "the survey was not loaded again"
      doAssert st.map.scaleOf(key) == 2 and not st.map.shown(key) and st.drawnScale(key) == 2,
        "a session-only size did not survive the reload: " & $st.map.scaleOf(key)
      st.shutdown()
      let field = fx.dir / "field"
      createDir(field)
      var kept = start(fx.dir / "cfg1")
      let job = fx.dir / "JobSess"
      kept.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert settle(kept, kept.inProject), "the project did not open"
      let inside = job / "survey" / "a.s"
      let other = job / "survey" / "b.s"
      createDir(inside.parentDir)
      copyFile(sps.s, inside)
      copyFile(sps.s, other)
      kept.agentLevel = alChange
      kept.apply Command(kind: ckLoadSurvey, paths: @[inside])
      doAssert settle(kept, kept.jobs.active.len == 0 and kept.layerPath(loSurveyFile).len > 0),
        "the survey was not loaded"
      let p2 = kept.layerPath(loSurveyFile)
      let key2 = MapLayerKey(kind: mlSurveyFile, path: p2, role: prSource)
      kept.apply Command(kind: ckMapLayer, origin: coAgent, mapLayer: key2, shown: false,
        mapScale: 2)
      doAssert kept.keptWindows.mapLayers.len == 0 and kept.windows.mapLayers.len == 0,
        "the map-layer command wrote the book"
      kept.apply Command(kind: ckLoadSurvey, paths: @[other])
      doAssert settle(kept, kept.jobs.active.len == 0 and kept.layerPath(loSurveyFile) != p2),
        "the other source file did not replace it"
      kept.apply Command(kind: ckLoadSurvey, paths: @[p2])
      doAssert settle(kept, kept.jobs.active.len == 0 and kept.layerPath(loSurveyFile) == p2),
        "the survey was not loaded again"
      doAssert kept.map.scaleOf(key2) == 2 and not kept.map.shown(key2) and
        kept.drawnScale(key2) == 2,
        "a size set below keep did not survive the reload: " & $kept.map.scaleOf(key2)
      kept.shutdown()

  block marksSize:
    # One size for all the filters' marks, kept like a layer's, as a layer of no file.
    let cfg = tmp / "marks"
    let field = tmp / "marks-field"
    let jobA = tmp / "MarksA"
    let jobB = tmp / "MarksB"
    createDir(field)
    var st = start(cfg)
    proc choose(st: var AppState; scale: float32) =
      st.apply Command(kind: ckMapLayer, mapLayer: MarksKey, shown: true, mapScale: scale)
    proc post(st: var AppState; scale: float32) =
      st.setMap(@[MapLayerPatch(file: "", role: mbrSource, kind: mbkMarks, scale: some(scale))])
    proc open(st: var AppState; kind: CommandKind; dir: string) =
      if kind == ckNewProject:
        st.apply Command(kind: ckNewProject, projectPath: dir, dataFolders: @[field])
      else:
        st.apply Command(kind: ckOpenProject, projectPath: dir)
      doAssert settle(st, st.inProject and st.project.dir == dir), dir & " did not open"

    st.choose(3) # the marks' largest
    st.setMap(@[layer(Src, mbrSource, mbkSurvey, 2)])
    doAssert st.map.scaleOf(MarksKey) == 3,
      "another layer's change, with no project, reset the marks' size"
    st.post(3)
    doAssert st.map.scaleOf(MarksKey) == 3 and st.keptWindows.mapLayers.len == 0,
      "no project: the size lasts the session and no book keeps it"
    st.open(ckNewProject, jobA)
    doAssert st.map.scaleOf(MarksKey) == 1, "the session's size was carried into a project"
    st.choose(2)
    st.post(2)
    doAssert st.map.scaleOf(MarksKey) == 2
    st.flushFiles()
    let written = squeezed(readFile(jobA / ProjectLayoutName))
    doAssert "(map(layer(rolesource)(kindmarks)(scale2.0)))" in written, written
    st.open(ckNewProject, jobB)
    doAssert st.map.scaleOf(MarksKey) == 1, "A's size was carried into B"
    st.open(ckOpenProject, jobA)
    doAssert st.map.scaleOf(MarksKey) == 2, "the size did not come back with its project"
    st.apply Command(kind: ckCloseProject)
    doAssert settle(st, not st.inProject), "the project did not close"
    doAssert st.map.scaleOf(MarksKey) == 1, "the size stayed after the project closed"
    st.open(ckOpenProject, jobA)
    st.shutdown()

    st = start(cfg)
    st.open(ckOpenProject, jobA)
    doAssert st.map.scaleOf(MarksKey) == 2, "the size did not survive a restart"
    let answer = st.stateReport(Frontend(), """{"parts":["map"]}""")
    let part = parseJson(parseJson(answer)["content"][0]["text"].getStr)["map"]
    doAssert part["marks"]["size"].getFloat == 2 and
      part["marks"]["mapLayer"]["kind"].getStr == "marks", $part["marks"]
    var doc = ""
    for d in st.layerDocs:
      if d.id == "map.layer.marks": doc = d.value
    doAssert doc == "size x2.0", "the option doc says " & doc

    for (key, shown) in [(MarksKey, false),
        (MapLayerKey(kind: mlMarks, role: prReceiver), true)]:
      let said = st.log.len
      st.apply Command(kind: ckMapLayer, mapLayer: key, shown: shown, mapScale: 2.5)
      doAssert st.map.scaleOf(key) != 2.5 and st.map.scaleOf(MarksKey) == 2 and
        st.log.len > said and "the marks are" in st.logText, "taken: " & $key & " " & $shown
    let before = st.log.len
    st.choose(3.1)
    doAssert st.map.scaleOf(MarksKey) == 2 and st.log.len > before and
      "the marks' size scale is from 0.25 to 3.0" in st.logText, "x3.1 was taken for the marks"
    var alone = st.map
    alone.setScale(MarksKey, 3.1)
    doAssert alone.scaleOf(MarksKey) == 2, "the map's state took x3.1 for the marks"
    let above = st.windows.mapLayersProblem(MapPatch(layers: @[layer("", mbrSource, mbkMarks,
      3.1)]))
    doAssert "size scale is outside 0.25 to 3.0" in above, "x3.1 kept for the marks: " & above
    let discs = MapLayerKey(kind: mlSurveyFile, path: field / "large.sps", role: prSource)
    st.apply Command(kind: ckMapLayer, mapLayer: discs, shown: true, mapScale: 8)
    doAssert st.map.scaleOf(discs) == 8, "x8 was refused for a layer: " & st.logText
    doAssert st.windows.mapLayersProblem(MapPatch(layers: @[layer(Src, mbrSource, mbkSurvey,
      8)])) == "", "x8 was not kept for a layer"
    st.apply Command(kind: ckMapLayer, mapLayer: discs, shown: true, mapScale: 8.1)
    doAssert st.map.scaleOf(discs) == 8 and "a layer's size scale is from 0.25 to 8.0" in
      st.logText, "x8.1 was taken for a layer"
    for bad in [layer("", mbrSource, mbkMarks, 3.1), layer(Src, mbrSource, mbkMarks, 2.5),
        layer("", mbrReceiver, mbkMarks, 2.5),
        MapLayerPatch(file: "", role: mbrSource, kind: mbkMarks, shown: some(false))]:
      doAssert st.windows.mapLayersProblem(MapPatch(layers: @[bad])).len > 0, $bad
      st.setMap(@[bad])
      doAssert st.windows.mapLayers.len == 1 and st.windows.mapLayers[0].scaleOf == 2, $bad

    st.post(1)
    doAssert st.windows.mapLayers.len == 0 and st.map.scaleOf(MarksKey) == 1,
      "a size put back to untouched stayed"
    st.shutdown()

  removeDir(tmp)

when isMainModule:
  main()
