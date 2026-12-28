## Without restoring saved analysis windows, the spectrogram and frozen f-k are absent.
## Without retaining trace order and the f-k box, the restored request changes.
## Without matching the path, bounds and record, a different file can feed a frozen plot.
## Without waiting for edits, the restored analysis request misses a remembered kill.
## Without waiting for the archive, a frozen correlation cannot use its reference.
## Without opening a signature pick with its file and project, its roles and force are lost.

import std/[assertions, math, options, os, sequtils, strutils]
import viewSEG/core/[layouts, plotoptions, project, state]
import utils/[fixtures, sigfiles, steps, waiting]

const
  Spectrogram = AnalysisParams(windowMs: 256)
  Fk = AnalysisParams(floorDb: -42, fkFromMs: 48, fkToMs: 176)
  Local = @[15, 13, 11, 9, 7, 5]
  Filters = Processing(dc: dcMean)
  Views = [avSpectrogram, avFk, avEnvelope, avCorrelation, avVibrator, avOrientation]

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)
  result.keepLayoutsIn(config, [])

proc show(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.panel(MainPanel).laidOut and st.shownFile(st.findPanel(MainPanel)) >= 0)

proc main*() =
  installSteps()
  withFixtures fx:
    let config = fx.dir / "config"
    let project = fx.dir / "Project"
    let otherProject = fx.dir / "Other"
    let path = fx.manyTracesSegy(48, 512)
    let short = fx.manyTracesSegy(12, 512)
    let otherFile = fx.manyTracesSegy(20, 512)
    let layout = project / ProjectLayoutName
    let fileName = path.extractFilename
    var picks: seq[int] = @[]
    var keptOptions: seq[PlotOptions] = @[]
    var saved: string
    var title: string
    block makeOther:
      var st = start(config)
      defer: st.shutdown()
      st.apply Command(kind: ckNewProject, projectPath: otherProject)
      doAssert st.settle(st.project.dir == otherProject)
    block create:
      var st = start(config)
      defer: st.shutdown()
      st.apply Command(kind: ckNewProject, projectPath: project)
      doAssert st.settle(st.project.dir == project)
      st.show(path)
      doAssert st.settle(not st.editsChecking(path))
      st.apply Command(kind: ckProcessing, panel: MainPanel, processing: Filters)
      st.apply Command(kind: ckSort, panel: MainPanel,
        order: @[SortKey(field: hfChannel, descending: true)])
      doAssert st.settle(st.panel(MainPanel).laidOut and st.panel(MainPanel).shown.len == 48 and
        st.panel(MainPanel).shown[0] == 47)
      st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram, plotTraces: @[0],
        plotParams: Spectrogram, origin: coAgent)
      st.apply Command(kind: ckOpenPlot, plotView: avFk, plotTraces: Local, plotParams: Fk)
      st.apply Command(kind: ckPlotDisplay, plot: 2, plotParams: Fk, plotFrozen: true)
      st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[0])
      st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[0],
        plotParams: AnalysisParams(maxLagMs: 180))
      st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[0],
        plotParams: AnalysisParams(harmonics: 3, rolesOpen: true))
      st.apply Command(kind: ckOpenPlot, plotView: avOrientation, plotTraces: @[0])
      st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[0])
      st.apply Command(kind: ckClosePlot, plot: 7)
      doAssert st.plots.mapIt(it.view) == @Views
      picks = st.plots[1].traces
      doAssert picks == Local, "the fixture did not open its traces in reverse order"
      keptOptions = st.plots.mapIt(it.params.optionsOf(it.view))
      title = st.plots[1].title
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[Local[1]], on: true)
      doAssert teKilled in st.traceEdits(Local[1])

    block returnToProject:
      var st = start(config)
      defer: st.shutdown()
      st.openStartupProject(some(project), coWindow, @[])
      doAssert st.settle(st.project.dir == project)
      doAssert st.plots.mapIt(it.view) == @Views, "the six analysis plots did not come back"
      saved = readFile(layout)
      doAssert st.plots.mapIt(it.id) == @[1, 2, 3, 4, 5, 6], "a closed analysis plot came back"
      doAssert st.sessions.len == 0 and st.plots.allIt(it.asks == 0 and it.traces.len == 0),
        "startup read data for an analysis plot"
      doAssert st.plots.mapIt(it.params.optionsOf(it.view)) == keptOptions
      doAssert st.plots[0].params.windowMs == 256 and not st.plots[0].frozen
      doAssert st.plots[0].result.problem == awaitingWords(avSpectrogram)
      doAssert st.plots[1].frozen and st.plots[1].title == title and
        st.plots[1].result.problem == fileName & " is not open."
      doAssert st.plots[1].params.fkFromMs == 48 and st.plots[1].params.fkToMs == 176,
        "the frozen f-k lost its time box"

      let before = st.plots[1].revision
      st.show(otherFile)
      doAssert st.settle(st.plots[0].result.gen > 0)
      doAssert st.plots[1].asks == 0 and st.plots[1].revision == before,
        "another file changed the frozen f-k"
      const phase = "reading its first and last bytes"
      holdStep(phase)
      try:
        st.apply Command(kind: ckBrowse, paths: @[path], showFirst: true)
        doAssert st.settle(inStep(phase).len == 1 and st.editsChecking(path))
        doAssert st.plots[1].asks == 0 and "is being checked" in st.plots[1].result.problem,
          "the frozen f-k did not wait for edits"
      finally:
        releaseStep(phase)
      doAssert st.settle(st.plots[1].result.gen > 0)
      let base = st.sessions[st.findTrace(st.plots[1].traces[0])].base
      doAssert base > 0 and st.plots[1].traces == picks.mapIt(base + it) and st.plots[1].asks == 1
      doAssert st.plots[1].processing == Filters and st.plots[1].killed == @[Local[1]],
        "the frozen f-k lost its filters or today's edits"

      st.apply Command(kind: ckClosePlot, plot: 1)
      st.apply Command(kind: ckOpenProject, projectPath: otherProject)
      doAssert st.settle(st.project.dir == otherProject and st.plots.len == 0)
      st.apply Command(kind: ckOpenProject, projectPath: project)
      doAssert st.settle(st.project.dir == project)
      doAssert st.plots.mapIt(it.id) == @[2, 3, 4, 5, 6],
        "the project switch lost an analysis window close"

    block programClose:
      writeFile(layout, saved)
      let original = readFile(path)
      defer: writeFile(path, original)
      var st = start(config)
      defer: st.shutdown()
      st.openStartupProject(some(project), coWindow, @[path])
      doAssert st.settle(st.plots.len == 6 and st.plots[1].asks == 1)
      let traceBytes = original.len - readFile(short).len
      doAssert traceBytes > 0 and traceBytes mod (48 - 12) == 0
      var more: File
      doAssert open(more, path, fmAppend)
      let traceSize = traceBytes div (48 - 12)
      more.write(original[^traceSize..^1])
      more.close()
      st.apply Command(kind: ckReopen, reopenPath: path, openChoice: OpenChoice(verifyAll: true))
      doAssert st.settle(st.sessions.len == 1 and st.sessions[0].len == 49)
      doAssert 2 notin st.plots.mapIt(it.id), "reopen kept the analysis window of a changed file"
    doAssert "(plot 2 " notin readFile(layout), "reopen kept the deleted analysis window on disk"

    block changedFile:
      writeFile(layout, saved)
      let original = readFile(path)
      writeFile(path, readFile(short))
      defer: writeFile(path, original)
      var st = start(config)
      defer: st.shutdown()
      st.openStartupProject(some(project), coWindow, @[path])
      doAssert st.settle(st.project.dir == project and st.sessions.len == 1 and
        not st.editsChecking(path))
      doAssert st.plots[1].asks == 0 and st.plots[1].frozen and
        "has changed" in st.plots[1].result.problem, "the changed file fed the frozen f-k"

    block missingFileAndReset:
      writeFile(layout, saved)
      moveFile(path, path & ".gone")
      defer: moveFile(path & ".gone", path)
      block noFile:
        var st = start(config)
        defer: st.shutdown()
        st.openStartupProject(some(project), coWindow, @[])
        doAssert st.settle(st.project.dir == project and st.jobs.active.len == 0)
        doAssert st.sessions.len == 0 and st.plots[1].asks == 0 and
          st.plots[1].result.problem == fileName & " is not open."
      block reset:
        var st = start(config)
        defer: st.shutdown()
        st.openStartupProject(some(project), coWindow, @[], resetWindows = true)
        doAssert st.settle(st.project.dir == project)
        doAssert st.plots.len == 0
        doAssert toSeq(st.log.items).countIt("dropped 6 saved plot windows" in it.text) == 1
      doAssert "(plot " notin readFile(layout), "reset kept the analysis windows on disk"

    block referenceWait:
      block chooseReference:
        var st = start(config)
        defer: st.shutdown()
        st.openStartupProject(some(project), coWindow, @[])
        doAssert st.settle(st.project.dir == project and st.referencesLoaded)
        st.show(path)
        st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: "test sweep",
          trace: st.sessions[0].base, fromMs: 0, toMs: 192))
        doAssert st.settle(st.references.entries.anyIt(it.name == "test sweep"))
        st.apply Command(kind: ckSelectReference,
          refId: st.references.entries.filterIt(it.name == "test sweep")[0].id)
        st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[1])
        doAssert st.settle(st.plots[0].result.gen > 0 and not st.plots[0].waiting)
        doAssert st.plots[0].result.reference == "test sweep", st.plots[0].result.problem
        st.apply Command(kind: ckPlotDisplay, plot: 1, plotParams: st.plots[0].params,
          plotFrozen: true)
      var st = start(config)
      defer: st.shutdown()
      const phase = "reading the reference archive"
      doAssert st.settle(st.referencesLoaded)
      holdStep(phase)
      try:
        st.openStartupProject(some(project), coWindow, @[path])
        doAssert st.settle(inStep(phase).len == 1 and st.sessions.len == 1 and
          not st.editsChecking(path))
        doAssert st.plots[0].traces.len == 0 and "reference archive" in st.plots[0].result.problem,
          "the frozen correlation did not wait for its reference"
      finally:
        releaseStep(phase)
      doAssert st.settle(st.plots[0].result.gen > 0 and not st.plots[0].waiting)
      doAssert st.plots[0].result.reference == "test sweep" and st.plots[0].asks == 1

    block signature:
      let sweep = datFile(fx.dir / "data", "0042_20010203T040506.789000000Z.dat")
      var roles: VibRoles
      block keepSignature:
        var st = start(config)
        defer: st.shutdown()
        st.openStartupProject(some(otherProject), coWindow, @[])
        doAssert st.settle(st.project.dir == otherProject)
        st.show(sweep)
        st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[0])
        doAssert st.settle(st.plots.len == 1 and not st.plots[0].waiting)
        var params = st.plots[0].params
        roles = params.roles
        doAssert roles.source == rsCodes
        params.forceHundredPct = 900
        params.targetPct = 80
        st.apply Command(kind: ckPlotDisplay, plot: 1, plotParams: params, plotFrozen: true)
        doAssert st.project.doc.hasVibProfile
      var st = start(config)
      defer: st.shutdown()
      st.openStartupProject(some(otherProject), coWindow, @[])
      doAssert st.settle(st.project.dir == otherProject)
      doAssert st.plots[0].params.roles.source != rsCodes and
        st.plots[0].params.forceHundredPct.isNaN, "startup did work on the signature file"
      st.show(sweep)
      doAssert st.settle(st.plots[0].result.gen > 0 and not st.plots[0].waiting)
      doAssert st.plots[0].params.roles == roles, "the signature's roles were not worked out"
      doAssert st.plots[0].params.forceHundredPct == 900 and st.plots[0].params.targetPct == 80,
        "the signature lost its project's force or drive level"

when isMainModule: main()
