## Without restoring saved analysis windows, the spectrogram and frozen f-k are absent.
## Without retaining trace order and the f-k box, the restored request changes.
## Without matching the path, bounds and record, a different file can feed a frozen plot.
## Without waiting for edits, the restored analysis request misses a remembered kill.
## Without waiting for the archive, a frozen correlation cannot use its reference.
## Without opening a signature pick with its file and project, its roles and force are lost.
## Without a waiting pick's guard, an option set on it asks for a closed file and says it is busy.
## Without the record's own reference in the project's entry, a correlation comes back against
## the project's.
## Without the accelerometer set in the entry, set A's followed window comes back on set B; with
## set A taken wherever its codes are, a pick of all a `.vib`'s traces moves off set B.
## Without leaving a sweep's force and drive out of the entry, or filling them from the settings,
## a window that was on a `.dat` measures a SEG-Y record with no force and 100 %.
## With every option of an empty window remembered, a click on Details puts the window's old
## values over the user's.

import std/[assertions, math, options, os, sequtils, strutils]
import viewSEG/core/[layouts, persist, plotoptions, project, settings, state]
import utils/[fixtures, sigfiles, steps, vibfiles, waiting]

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

proc open(config, project: string): AppState =
  ## The program started on `project`, with the settings of `config`.
  result = start(config)
  result.keepSettingsIn(config, loadSettings(config / SettingsFileName))
  result.openStartupProject(some(project), coWindow, @[])
  doAssert result.settle(result.project.dir == project and result.referencesLoaded)

proc create(config, project: string): AppState =
  result = start(config)
  result.keepSettingsIn(config, loadSettings(config / SettingsFileName))
  result.apply Command(kind: ckNewProject, projectPath: project)
  doAssert result.settle(result.project.dir == project)

proc change(st: var AppState; w: int; params: AnalysisParams; frozen: bool) =
  # The command owns its options: `params` may be the window's own, which `apply` replaces.
  var cmd = Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotFrozen: frozen)
  cmd.plotParams = params
  st.apply cmd

proc answered(st: AppState): bool =
  st.plots.allIt(not it.waiting and it.result.gen > 0)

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
      var waiting = st.plots[1].params
      waiting.floorDb = -48
      st.change(1, waiting, frozen = true)
      doAssert st.plots[1].asks == 0 and not toSeq(st.log.items).anyIt("busy" in it.text),
        "an option set on a waiting f-k asked for its file"
      keptOptions[1].fk.floorDb = -48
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
      doAssert st.plots[1].params.floorDb == -48, "the waiting f-k lost the option set on it"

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

    block ownReference:
      let project = fx.dir / "OwnReference"
      let four = fx.vibFourSegy
      var names: seq[string] = @[]
      block:
        var st = create(config, project)
        defer: st.shutdown()
        st.show(four)
        for own in [true, false]:
          for view in [avCorrelation, avEnvelope]:
            for frozen in [false, true]:
              let params = AnalysisParams(fileReference: own)
              st.apply Command(kind: ckOpenPlot, plotView: view, plotTraces: @[1],
                plotParams: params)
              st.change(st.plots.high, params, frozen)
        doAssert st.settle(st.answered)
        names = st.plots.mapIt(it.reference)
        doAssert names[0..3].allIt("auxiliary trace 1" in it) and
          names[4..7].allIt("auxiliary" notin it), $names
      doAssert readFile(project / ProjectLayoutName).count("(fileReference true)") == 4
      doAssert "fileReference" notin readFile(config / SettingsFileName)
      var st = open(config, project)
      defer: st.shutdown()
      doAssert st.plots.mapIt(it.params.fileReference) ==
        @[true, true, true, true, false, false, false, false],
        "the choice of the record's own reference did not come back"
      st.show(four)
      doAssert st.settle(st.answered)
      doAssert st.plots.mapIt(it.reference) == names, $st.plots.mapIt(it.reference)

    block accelerometerSet:
      let project = fx.dir / "Sets"
      let sweep = vibFile(fx.dir / "data", "0007.VIB")
      let layout = project / ProjectLayoutName
      const Sets = [asB, asA, asA, asB, asB]
      var tables: seq[seq[seq[string]]] = @[]
      block:
        var st = create(config, project)
        defer: st.shutdown()
        st.show(sweep)
        doAssert st.sessions[0].len == 13
        for traces in [toSeq(0..12), @[0], @[0], @[0], @[0, 4, 5, 6]]:
          st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: traces)
        for w, accelSet in Sets:
          var params = st.plots[w].params
          params.accelSet = accelSet
          st.change(w, params, frozen = w != 2)
        doAssert st.settle(st.answered)
        doAssert st.plots.mapIt(it.params.accelSet) == @Sets
        doAssert st.plots[0].traces.len == 13, "the window does not hold both sets"
        tables = st.plots.mapIt(it.result.table)
        doAssert tables[0] != tables[1], "the sets cannot be told apart"
      let saved = readFile(layout)
      doAssert saved.count("(accelSet A)") == 2 and saved.count("(accelSet B)") == 3
      block restored:
        var st = open(config, project)
        defer: st.shutdown()
        doAssert st.plots[2].params.accelSet == asA, "the followed window lost set A"
        st.show(sweep)
        doAssert st.settle(st.answered)
        doAssert st.plots.mapIt(it.params.accelSet) == @Sets, $st.plots.mapIt(it.params.accelSet)
        doAssert st.plots.mapIt(it.result.table) == tables
        st.show(datFile(fx.dir / "data", "0044_20010203T040508.789000000Z.dat"))
        doAssert st.settle(st.answered and st.plots[2].params.accelSet == asB)
        st.shutdown()
        doAssert readFile(layout).count("(accelSet A)") == 1,
          "the project kept set A for a window that moved to a `.dat`"
      block withoutTheSet:
        writeFile(layout, saved.multiReplace(("(accelSet A)", ""), ("(accelSet B)", "")))
        var st = open(config, project)
        defer: st.shutdown()
        st.show(sweep)
        doAssert st.settle(st.answered)
        doAssert st.plots.mapIt(it.params.accelSet) == @[asB, asA, asB, asB, asA],
          "an entry without the set took " & $st.plots.mapIt(it.params.accelSet)

    block forceSettings:
      let four = fx.vibFourSegy
      let sweep = datFile(fx.dir / "data", "0043_20010203T040507.789000000Z.dat")
      let settingsFile = config / SettingsFileName
      var saved = ""
      func user(st: AppState): VibratorOptions = st.settings.plotOptions.vibrator
      proc has(p: AnalysisParams; force, drive: float64): bool =
        p.forceHundredPct == force and p.targetPct == drive
      for frozen in [false, true]:
        let project = fx.dir / "Force" & $frozen
        let layout = project / ProjectLayoutName
        block:
          var st = create(config, project)
          defer: st.shutdown()
          st.show(four)
          st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[0])
          var params = st.plots[0].params
          params.harmonics = 9
          (params.forceHundredPct, params.targetPct, params.details) = (5000.0, 70.0, false)
          params.tops = @[TopFrequency(reference: "one", hz: 90)]
          st.change(0, params, frozen = false)
          st.apply Command(kind: ckClosePlot, plot: 1)
          st.show(sweep)
          st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
            plotTraces: @[st.sessions[^1].base])
          doAssert st.settle(st.answered)
          st.change(0, st.plots[0].params, frozen)
          doAssert st.user.forceHundredPct == 5000 and st.user.targetPct == 70
        saved = readFile(settingsFile)
        doAssert "(forceHundredPct 5000" in saved and "(targetPct 70" in saved
        let kept = readFile(layout)
        doAssert "(forceHundredPct" notin kept and "(targetPct" notin kept,
          "the project kept a sweep's force or drive as the user's"

        block unchanged:
          var st = open(config, project)
          defer: st.shutdown()
          doAssert st.plots[0].params.has(5000, 70), "the empty window lacks the user's values"
          st.shutdown()
          doAssert readFile(layout) == kept, "a start alone changed the project's entry"

        block click:
          # The user's settings moved on while the project was closed.
          writeFile(settingsFile, saved.multiReplace(("(harmonics 9)",
            "(harmonics 7) (setupOpen true) (reactionMassKg 3000.0)"),
            ("(peakPhaseDeg 10.0)", "(peakPhaseDeg 12.0)"),
            ("(top \"one\" 90.0)", "(top \"one\" 90.0) (top \"two\" 60.0)")))
          var st = open(config, project)
          defer: st.shutdown()
          let before = st.user
          doAssert before.harmonics == 7 and before.tops.len == 2 and before.setupOpen and
            before.reactionMassKg == 3000 and before.qc.peakPhaseDeg == 12
          doAssert st.plots[0].params.harmonics == 9 and not st.plots[0].params.setupOpen
          var params = st.plots[0].params
          params.details = true
          st.change(0, params, frozen)
          var expected = before
          expected.details = true
          doAssert PlotOptions(vibrator: st.user) == PlotOptions(vibrator: expected),
            "Details in the empty window changed other settings: " & $st.user
          params.tops = params.tops.withTop("one", 80)
          params.qc.avgPhaseDeg = 11
          (params.setupOpen, params.setupSet) = (false, true)
          st.change(0, params, frozen)
          expected.tops = expected.tops.withTop("one", 80)
          expected.qc.avgPhaseDeg = 11
          (expected.setupOpen, expected.setupSet) = (false, true)
          doAssert PlotOptions(vibrator: st.user) == PlotOptions(vibrator: expected), $st.user
          params.tops = params.tops.withTop("one", NaN)
          st.change(0, params, frozen)
          expected.tops = expected.tops.withTop("one", NaN)
          doAssert st.user.tops == expected.tops, "a cleared top frequency stayed"
          st.shutdown()
          let now = readFile(settingsFile)
          doAssert "(forceHundredPct 5000" in now and "(targetPct 70" in now and
            "(harmonics 7)" in now
          doAssert "(forceHundredPct" notin readFile(layout)

        block shown:
          doAssert "(accelSet B)" in kept
          writeFile(layout, kept.replace("(accelSet B)", "(accelSet A)")) # a `.dat` has no set A
          writeFile(settingsFile, saved.multiReplace(("5000", "6000")))
          var st = open(config, project)
          defer: st.shutdown()
          st.show(sweep)
          doAssert st.settle(st.answered)
          doAssert st.plots[0].params.forceHundredPct.isNaN and st.plots[0].params.targetPct.isNaN,
            "the sweep was judged by the user's SEG-Y force"
          doAssert st.plots[0].params.accelSet == asB, "a `.dat` was judged on set A"
          st.show(four)
          if frozen: st.change(0, st.plots[0].params, frozen = false)
          doAssert st.settle(st.answered and not st.plots[0].sweep.given)
          doAssert st.plots[0].params.has(6000, 70), "a SEG-Y record lacks the user's force"
          st.shutdown()
          doAssert "(forceHundredPct 6000" in readFile(layout),
            "the project lacks the force the SEG-Y record is measured with"
        writeFile(layout, kept)
        writeFile(settingsFile, saved)

      let project = fx.dir / "Forcefalse"
      let layout = project / ProjectLayoutName
      let kept = readFile(layout)
      block segyFirst:
        writeFile(settingsFile, saved.replace("(harmonics 9)", "(harmonics 7)"))
        var st = open(config, project)
        defer: st.shutdown()
        st.show(four)
        doAssert st.settle(st.answered)
        doAssert st.plots[0].params.has(5000, 70), "a first SEG-Y record lacks the user's force"
        var shown = st.plots[0].params
        shown.details = true
        st.change(0, shown, frozen = false)
        doAssert st.user.harmonics == 9 and st.user.details and
          st.user.forceHundredPct == 5000 and st.user.targetPct == 70,
          "a restored window with traces does not remember its options as any other"
        st.shutdown()
        doAssert "(forceHundredPct 5000" in readFile(layout),
          "the project lacks the force the SEG-Y record is measured with"

      block reusedId:
        writeFile(layout, kept)
        writeFile(settingsFile, saved)
        var st = open(config, project)
        defer: st.shutdown()
        st.show(four)
        st.apply Command(kind: ckClosePlot, plot: 1)
        st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
          plotParams: AnalysisParams(harmonics: 4, targetPct: 60))
        doAssert st.plots[0].id == 1 and st.plots[0].traces.len == 0
        var params = st.plots[0].params
        params.details = true
        st.change(0, params, frozen = false)
        doAssert st.user.harmonics == 4 and st.user.targetPct == 60,
          "a new window with a restored one's id was taken for it"

      block closedSweep:
        writeFile(layout, kept)
        writeFile(settingsFile, saved)
        var st = open(config, project)
        defer: st.shutdown()
        st.show(sweep)
        doAssert st.settle(st.answered)
        var params = st.plots[0].params
        (params.forceHundredPct, params.targetPct) = (900.0, 80.0)
        params.forceHundredUnit = "counts"
        st.change(0, params, frozen = false)
        doAssert st.settle(st.answered)
        st.apply Command(kind: ckClose, file: st.sessions[0].id)
        doAssert st.sessions.len == 0 and st.plots[0].traces.len > 0 and
          st.plots[0].params.has(900, 80)
        params = st.plots[0].params
        params.details = true
        st.change(0, params, frozen = false)
        doAssert st.user.details and st.user.forceHundredPct == 5000 and st.user.targetPct == 70,
          "a closed sweep's force went into the user's settings"

when isMainModule: main()
