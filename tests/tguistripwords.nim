## The words the Seismic window's strip says of the traces shown (their own
## filters, reversals and shifts, and which kinds the filters reach) are made
## once, not in every frame, and are those of now in the frame after a change.
##
## Each step changes one thing they are made of, in the running program, and
## at every later frame the strip's filter row must be what those words made
## anew give. While nothing changes, the mark "plot.filters words walks N"
## stays.
##
## Seen to fail: with `refresh` making them every frame, "the traces were walked again with
## nothing changed"; with `refresh` making them only once, or `shownWordsKey` leaving out
## `effectiveKey`, "an own filter: the strip says"; with `shownGen` left out, "component 2,
## as many traces: the strip says". The key's other two parts: `ttracerules`.
## Binding the borrowed tiles to `let` failed to compile because `seq[Tile]` cannot be copied.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[assertions, monotimes, options, os, strutils]
import viewSEG/core/[command, edits, optiondocs, processing, seismicdocs, state, tracerules]
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

const
  Land = currentSourcePath.parentDir.parentDir / "samples" / "land" / "shots.sgy"
  Walks = "plot.filters words walks "
  Idle = 8 ## frames with nothing changed, after each step's words are in

type Step = object
  name: string
  act: proc (f: FrameInfo)
  done: proc (st: AppState): bool

template panel(st: AppState): untyped = st.panels[st.findPanel(MainPanel)]

proc answered(st: AppState): bool =
  template p: untyped = st.panel
  template tiles: untyped = st.tiles(st.findPanel(MainPanel))
  if p.laidOut and tiles.len > 0:
    result = tiles[tiles.high].request == p.pending and p.pending.gen == p.requestGen

proc shows(st: AppState; path: string): bool =
  if st.panel.layers.len > 0:
    let i = st.findSession(st.panel.layers[0].source.file)
    if i >= 0:
      result = st.sessions[i].path == path and st.answered

proc saidNow(st: AppState): string =
  template p: untyped = st.panel
  result = st.ownLine(p)
  for line in [st.reverseLine(p), st.shiftLine(p)]:
    if line.len > 0:
      if result.len > 0: result.add "\n"
      result.add line

proc filterRow(rows: seq[OptionDoc]): string =
  for r in rows:
    if r.id == "seismic.filter": return r.explain

proc main*() =
  ## Checks that the Seismic strip updates its words after changes and reuses them between changes.
  withFixtures fx:
    let segd = fx.twoSetSegd()
    let three = fx.threeComponentSegd()
    var steps: seq[Step]
    proc step(name: string; done: proc (st: AppState): bool; act: proc (f: FrameInfo)) =
      steps.add Step(name: name, act: act, done: done)
    proc trace(f: FrameInfo; k: int): int =
      template st: untyped = f.core
      st.sessions[st.findSession(st.panel.layers[0].source.file)].base + st.panel.shown[k]
    proc own(on: bool; k: int; origin = coWindow): proc (f: FrameInfo) =
      result = proc (f: FrameInfo) =
        f.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[f.trace(k)], on: on,
          processing: Processing(band: pbHighCut, f3: 20, f4: 30), origin: origin)

    proc only(f: FrameInfo; off: set[uint8]) =
      var filter = f.core.panel.layers[0].filter
      filter.components = {}
      for c in off: filter.components.incl c
      f.apply Command(kind: ckFilter, panel: MainPanel, filter: filter)

    var walksAt: seq[string]
    step("the file",
      proc (st: AppState): bool = st.sessions.len == 1 and st.answered,
      proc (f: FrameInfo) = discard)
    step("an own filter",
      proc (st: AppState): bool = st.ownLine(st.panel).len > 0 and st.answered,
      own(true, 0))
    step("a second one, by the agent",
      proc (st: AppState): bool = "2 traces" in st.ownLine(st.panel) and st.answered,
      proc (f: FrameInfo) =
      f.apply Command(kind: ckAgentLevel, agentLevel: alChange)
      own(true, 1, coAgent)(f))
    step("one cleared",
      proc (st: AppState): bool = "1 trace has" in st.saidNow,
      own(false, 1))
    step("a reversal",
      proc (st: AppState): bool = st.reverseLine(st.panel).len > 0,
      proc (f: FrameInfo) =
      f.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed, edited: @[f.trace(2)],
        on: true))
    step("a shift",
      proc (st: AppState): bool = st.shiftLine(st.panel).len > 0,
      proc (f: FrameInfo) =
      f.apply Command(kind: ckTimeShift, panel: MainPanel, edited: @[f.trace(3)], on: true,
        ms: 8))
    step("undo",
      proc (st: AppState): bool = st.shiftLine(st.panel).len == 0,
      proc (f: FrameInfo) = f.apply Command(kind: ckUndoEdit, panel: MainPanel))
    step("redo",
      proc (st: AppState): bool = st.shiftLine(st.panel).len > 0,
      proc (f: FrameInfo) = f.apply Command(kind: ckRedoEdit, panel: MainPanel))
    step("hidden by the agent",
      proc (st: AppState): bool = st.shiftLine(st.panel).len == 0,
      proc (f: FrameInfo) =
      f.apply Command(kind: ckUndoEdit, panel: MainPanel, origin: coAgent))
    step("another record",
      proc (st: AppState): bool = st.saidNow.len == 0 and st.answered,
      proc (f: FrameInfo) =
      f.apply Command(kind: ckGather, panel: MainPanel, gather: 1))
    step("the record again",
      proc (st: AppState): bool = st.saidNow.len > 0 and st.answered,
      proc (f: FrameInfo) =
      f.apply Command(kind: ckGather, panel: MainPanel, gather: 0))
    step("edits cleared",
      proc (st: AppState): bool = st.saidNow.len == 0 and st.answered,
      proc (f: FrameInfo) =
      f.apply Command(kind: ckClearEdits, panel: MainPanel))
    step("a project",
      proc (st: AppState): bool = st.inProject and st.projectOpening.len == 0 and st.answered,
      proc (f: FrameInfo) =
      f.apply Command(kind: ckNewProject, projectPath: fx.dir / "job",
        dataFolders: @[fx.dir / "field"]))
    step("a project's rule",
      proc (st: AppState): bool = st.ownLine(st.panel).len > 0 and st.answered,
      proc (f: FrameInfo) =
      f.apply Command(kind: ckTraceRule, ruleLine: 1001, rulePoint: 101, ruleIndex: 1,
        ruleComponent: 12, ruleKind: rkFilter, ruleOn: true, ruleAlways: true,
        ruleProcessing: Processing(band: pbHighCut, f3: 20, f4: 30)))
    step("the three components",
      proc (st: AppState): bool = st.shows(three) and st.panel.shown.len == 36,
      proc (f: FrameInfo) =
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: three))
    step("component 1",
      proc (st: AppState): bool = st.panel.shown.len == 12 and st.answered,
      proc (f: FrameInfo) = f.only({2'u8, 3'u8}))
    step("an own filter on it",
      proc (st: AppState): bool = st.ownLine(st.panel).len > 0 and st.answered,
      own(true, 5))
    step("component 2, as many traces",
      proc (st: AppState): bool = st.ownLine(st.panel).len == 0 and st.answered,
      proc (f: FrameInfo) = f.only({1'u8, 3'u8}))
    step("another file",
      proc (st: AppState): bool = st.shows(segd),
      proc (f: FrameInfo) =
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: segd))
    step("auxiliary traces left out",
      proc (st: AppState): bool = st.filterReach(st.panel) == frNoTrace and st.answered,
      proc (f: FrameInfo) =
      var filter = f.core.panel.layers[0].filter
      filter.seismic = false
      filter.auxiliary = true
      f.apply Command(kind: ckFilter, panel: MainPanel, filter: filter)
      f.apply Command(kind: ckProcessing, panel: MainPanel,
        processing: Processing(band: pbHighCut, f3: 20, f4: 30)))
    step("closed",
      proc (st: AppState): bool = not st.shows(segd),
      proc (f: FrameInfo) =
      template st: untyped = f.core
      f.apply Command(kind: ckClose, file: st.panel.layers[0].source.file))
    step("reopened",
      proc (st: AppState): bool = st.shows(segd),
      proc (f: FrameInfo) =
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: segd))

    var at = 0
    var acted = false
    var waited, idle = 0
    var since = getMonoTime()
    var failed = ""
    proc onFrame(f: FrameInfo) =
      if at >= steps.len or failed.len > 0:
        f.stop()
        return
      template st: untyped = f.core
      let walks = f.markNames(Walks)
      # the strip drew this frame: what it said must be what is so now
      if acted and walks.len == 1 and st.panel.layers.len > 0:
        let drawn = filterRow(f.tracePanel.seismicOptions(st, f.theme))
        let fresh = filterRow(seismicDocs(st, SeismicInputs(filterEdits: st.saidNow,
          filterReach: st.filterReach(st.panel))))
        if drawn != fresh:
          failed = steps[at].name & ": the strip says \"" & drawn & "\", not \"" & fresh & "\""
      inc waited
      if not acted:
        steps[at].act(f)
        acted = true
        waited = 0
        idle = 0
        since = getMonoTime()
      elif steps[at].done(st) and
          (walks.len == 1 or st.panel.layers.len == 0):
        inc idle
        if idle == 3: walksAt = walks
        elif idle == 3 + Idle:
          if walks != walksAt:
            failed = steps[at].name & ": the traces were walked again with nothing changed: " &
              $walksAt & ", " & $walks
          inc at
          acted = false
      elif overdue(waited, 3000, since):
        failed = steps[at].name & ": never came"

    let code = run(RunOptions(openPaths: @[Land], theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"), indexCacheDir: some(fx.dir / "cache"),
      onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[at].name

when isMainModule:
  main()
