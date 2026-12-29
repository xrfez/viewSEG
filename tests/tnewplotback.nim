## Ignoring a change to B alone lost the frozen window's reversal on reopening.
## Without restoring saved analysis windows, the spectrogram and frozen f-k are absent.
## Without retaining trace order and the f-k box, the restored request changes.
## Without matching the path, bounds and record, a different file can feed a frozen plot.
## With windows deleted on a count change, "reopen lost the frozen analysis window".
## Without waiting for edits, the restored analysis request misses a remembered kill.
## Without waiting for the archive, a frozen correlation cannot use its reference.
## Without opening a signature pick with its file, its roles are lost. With the force taken
## from the project profile instead of the frozen pick, its saved force and drive are lost.
## Without a waiting pick's guard, an option set on it asks for a closed file and says it is busy.
## Without the record's own reference in the project's entry, a correlation comes back against
## the project's.
## Without the accelerometer set in the entry, set A's followed window comes back on set B; with
## set A taken wherever its codes are, a pick of all a `.vib`'s traces moves off set B.
## Without the force owner on open, Details after closing a sweep changes settings.nif.
## Without checking that owner on a click, a sweep replaces the user's force and drive.
## Without it on repick, the next SEG-Y record inherits the sweep's force.
## Without reloading a returning sweep's profile, the typed drive disappears.
## Filling missing forces gives two frozen SEG-Y windows the same force.
## Merging a partial change leaves the user's mass in place after Reset.
## Omitting the button's resetOptions flag refuses force changes in both awaiting Resets.
## Asking for an awaiting spectrogram logs a busy file on a floor change.
## With queued plot reads released only by the reader destructors, shutdown leaves file holds.

import std/[assertions, importutils, math, options, os, sequtils, strutils]
from parseSEG import faMapped
from viewSEG/core/analysisreader import askStop
from viewSEG/core/filesystem import foMapped, setFsHook, setIoHook
from viewSEG/core/jobs import held
from viewSEG/core/spectrumreader import askStop
import viewSEG/core/[layouts, persist, plotoptions, project, settings, state]
from viewSEG/core/vibdocs import vibratorDocs
import utils/[faultyfs, fixtures, sigfiles, steps, vibfiles, waiting]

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

proc change(st: var AppState; w: int; params: AnalysisParams; frozen: bool; resetOptions = false) =
  # The command owns its options: `params` may be the window's own, which `apply` replaces.
  var cmd = Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotFrozen: frozen,
    resetOptions: resetOptions)
  cmd.plotParams = params
  st.apply cmd

proc answered(st: AppState): bool =
  st.plots.allIt(not it.waiting and it.result.gen > 0)

proc show(st: var AppState; path: string) =
  ## Shows `path` and waits for that file, not for any file: a follow needs it on show.
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle((let i = st.shownFile(st.findPanel(MainPanel));
    st.panel(MainPanel).laidOut and i >= 0 and st.sessions[i].path == path))

func user(st: AppState): VibratorOptions {.inline.} = st.settings.plotOptions.vibrator

func has(p: AnalysisParams | VibratorOptions; force, drive: float64): bool =
  p.forceHundredPct == force and p.targetPct == drive

func unset(p: AnalysisParams): bool = p.forceHundredPct.isNaN and p.targetPct.isNaN

proc details(st: var AppState; on: bool) =
  var params = st.plots[0].params
  params.details = on
  st.change(0, params, st.plots[0].frozen)
  doAssert st.plots[0].params.details == on, "Details was refused"

proc main*() =
  installSteps()
  block shutdownWithQueuedPlots:
    privateAccess(AppState)
    install()
    defer:
      setFsHook(nil)
      setIoHook(nil)
    withFixtures fx:
      let path = fx.manyTracesSegy(48, 512)
      var st = initAppState()
      st.apply Command(kind: ckReopen, reopenPath: path, openChoice: OpenChoice(access: acMapped))
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.jobs.active.len == 0)
      doAssert st.sessions[0].facts.opened.access == faMapped
      let base = st.sessions[0].base
      let panelHolds = st.jobs.held(path)
      fault(path, fkHang, {foMapped})
      try:
        st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[base])
        st.apply Command(kind: ckSpectrum, spectrumTraces: @[base])
        doAssert waitUntil(hung() == 2), "the analysis and FFT readers did not block"
        st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[base + 1])
        st.apply Command(kind: ckSpectrum, spectrumTraces: @[base + 1])
        doAssert st.jobs.held(path) == panelHolds + 4, "both readers need a queued hold"
        st.analysisReader.askStop()
        st.spectrumReader.askStop()
      finally:
        release(path)
      let stopped = st.shutdown()
      doAssert st.jobs.held(path) == 0, "shutdown left file holds for queued plot reads"
      doAssert stopped, "shutdown did not release the file"
      writeFile(path, "")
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
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[Local[1]],
        on: true)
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

      doAssert st.settings.plotOptions.fk == waiting.optionsOf(avFk).fk
      var envelope = st.plots[2].params
      envelope.phaseShow = psSigned
      st.change(2, envelope, frozen = false)
      var corr = st.plots[3].params
      corr.maxLagMs = 150
      st.change(3, corr, frozen = false)
      let changed = st.settings.plotOptions
      doAssert changed.envelope == envelope.optionsOf(avEnvelope).envelope
      doAssert changed.correlation == corr.optionsOf(avCorrelation).correlation
      st.change(5, st.plots[5].params, frozen = false)
      doAssert st.settings.plotOptions == changed, "orientation remembered options"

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
      doAssert st.settle(st.plots.len == 6 and st.plots[1].result.gen > 0)
      let frozenTraces = st.plots[1].traces
      let frozenTitle = st.plots[1].title
      let traceBytes = original.len - readFile(short).len
      doAssert traceBytes > 0 and traceBytes mod (48 - 12) == 0
      var more: File
      doAssert open(more, path, fmAppend)
      let traceSize = traceBytes div (48 - 12)
      more.write(original[^traceSize..^1])
      more.close()
      st.apply Command(kind: ckReopen, reopenPath: path, openChoice: OpenChoice(verifyAll: true))
      doAssert st.settle(st.sessions.len == 1 and st.sessions[0].len == 49)
      doAssert st.plots.len == 6 and st.plots[1].id == 2 and st.plots[1].frozen,
        "reopen lost the frozen analysis window"
      doAssert st.plots[1].traces == frozenTraces and st.plots[1].title == frozenTitle,
        "reopen changed the frozen analysis picture"
    doAssert "(plot 2 " in readFile(layout), "reopen lost the frozen analysis window on disk"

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

    block frozenPolarity:
      # Seen to fail: with B's polarity left out of what `showPlot` compares, the choice was
      # not kept and the window came back with B as recorded.
      let sweep = fx.vibFourSegy()
      block keepPolarity:
        var st = start(config)
        defer: st.shutdown()
        st.openStartupProject(some(otherProject), coWindow, @[])
        doAssert st.settle(st.project.dir == otherProject)
        st.show(sweep)
        st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
          plotTraces: @[st.sessions[0].base])
        doAssert st.settle(st.plots.len == 1 and not st.plots[0].waiting)
        var params = st.plots[0].params
        params.roles.baseplatePolarity = poReversed
        st.change(0, params, frozen = true)
      block restorePolarity:
        var st = start(config)
        defer: st.shutdown()
        st.openStartupProject(some(otherProject), coWindow, @[sweep])
        doAssert st.settle(st.plots.len == 1 and st.plots[0].result.gen > 0 and
          not st.plots[0].waiting)
        let w = st.plots[0]
        doAssert w.frozen and w.params.roles.massPolarity == poAsRecorded and
          w.params.roles.baseplatePolarity == poReversed and
          w.result.oneReversed == "B reversed",
          "a frozen window did not come back with the baseplate's own polarity"
        st.apply Command(kind: ckClosePlot, plot: w.id)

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
        params.forceHundredUnit = "counts"
        params.forceHundredHow = hhSweep
        params.targetPct = 65
        st.apply Command(kind: ckPlotDisplay, plot: 1, plotParams: params, plotFrozen: true)
        doAssert st.project.doc.hasVibProfile
        params = st.plots[0].params
        params.forceHundredPct = 950
        st.apply Command(kind: ckPlotDisplay, plot: 1, plotParams: params, plotFrozen: true,
          origin: coAgent)
        params = st.plots[0].params
        params.targetPct = 80 # (the force set on this sweep at 65 % stays as it was set)
        st.apply Command(kind: ckPlotDisplay, plot: 1, plotParams: params, plotFrozen: true,
          origin: coAgent)
        doAssert st.project.doc.vibProfile.forceHundredPct == 900
      var st = start(config)
      defer: st.shutdown()
      st.openStartupProject(some(otherProject), coWindow, @[])
      doAssert st.settle(st.project.dir == otherProject)
      doAssert st.plots[0].params.roles.source != rsCodes, "startup read the signature file"
      doAssert st.plots[0].params.has(950, 80), "the saved force and drive were lost on startup"
      st.show(sweep)
      doAssert st.settle(st.plots[0].result.gen > 0 and not st.plots[0].waiting)
      doAssert st.plots[0].params.roles == roles, "the signature's roles were not worked out"
      let p = st.plots[0].params
      doAssert p.has(950, 80), "the signature lost the frozen force or drive level"
      doAssert p.forceHundredFile == sweep.extractFilename and p.forceHundredAtPct == 65 and
        p.forceHundredHow == hhSweep and p.forceHundredUnit == "counts",
        "the signature lost where and at what drive the force was set"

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

    block spectrogramSame:
      let project = fx.dir / "Frames"
      proc floorClick(st: var AppState): SpectrogramOptions =
        doAssert st.settings.plotOptions.spectrogram.windowMs == 64
        var p = st.plots[0].params
        p.floorDb = -45
        st.change(0, p, frozen = false)
        result = st.settings.plotOptions.spectrogram

      var live: SpectrogramOptions
      block make:
        var st = create(config, project)
        defer: st.shutdown()
        st.show(path)
        st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram, plotTraces: @[0],
          plotParams: AnalysisParams(windowMs: 256, overlap: 50))
        st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram, plotTraces: @[1],
          plotParams: AnalysisParams(windowMs: 64, overlap: 25))
        let original = st.plots[0].params
        st.change(1, st.plots[1].params, frozen = false)
        live = st.floorClick()
        doAssert live == SpectrogramOptions(windowMs: 256, overlap: 50, floorDb: -45)
        st.change(0, original, frozen = false)
        st.change(1, st.plots[1].params, frozen = false)
        st.apply Command(kind: ckClosePlot, plot: 2)
      var st = open(config, project)
      defer: st.shutdown()
      doAssert st.plots.len == 1 and st.plots[0].traces.len == 0
      doAssert st.floorClick() == live, "a floor change was remembered differently after restart"
      doAssert not toSeq(st.log.items).anyIt("busy" in it.text), "an empty spectrogram asked"

    block frozenSpectrogram:
      let project = fx.dir / "Frozen Spectrogram"
      block save:
        var st = create(config, project)
        defer: st.shutdown()
        st.show(path)
        st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram, plotTraces: @[2, 3])
        st.change(0, st.plots[0].params, frozen = true)
      var st = open(config, project)
      defer: st.shutdown()
      st.show(path)
      doAssert st.settle(st.answered)
      let base = st.sessions[0].base
      doAssert st.plots[0].frozen and st.plots[0].traces == @[base + 2, base + 3] and
        st.plots[0].result.used == 2, "the project must restore the Spectrogram's kept traces"

    block forceSettings:
      let four = fx.vibFourSegy
      let sweep = datFile(fx.dir / "data", "0043_20010203T040507.789000000Z.dat")
      let settingsFile = config / SettingsFileName
      block twoFrozen:
        let project = fx.dir / "Two"
        block make:
          var st = create(config, project)
          defer: st.shutdown()
          st.show(four)
          for n in [3, 4]:
            st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[0],
              plotParams: AnalysisParams(harmonics: n))
          doAssert st.settle(st.answered)
          doAssert st.plots[0].params.forceHundredPct.isNaN
          st.change(0, st.plots[0].params, frozen = true)
          var params = st.plots[1].params
          params.forceHundredPct = 5000
          st.change(1, params, frozen = true)
        var st = open(config, project)
        defer: st.shutdown()
        doAssert st.user.forceHundredPct == 5000 and st.plots.len == 2
        st.show(four)
        doAssert st.settle(st.answered and st.plots.allIt(it.restore == srNone))
        doAssert st.plots[0].params.forceHundredPct.isNaN, "the unset force was filled"
        doAssert st.plots[1].params.forceHundredPct == 5000

      block resetEmpty:
        let project = fx.dir / "Reset"
        block make:
          var st = create(config, project)
          defer: st.shutdown()
          st.show(four)
          st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[0])
          var params = st.plots[0].params
          (params.forceHundredPct, params.targetPct) = (5000.0, 70.0)
          st.change(0, params, frozen = false)
        let saved = readFile(settingsFile)
        writeFile(settingsFile, saved.replace("(harmonics ", "(reactionMassKg 2500.0) (harmonics "))
        var st = open(config, project)
        defer: st.shutdown()
        doAssert st.user.reactionMassKg == 2500 and st.user.has(5000, 70)
        let w = st.plots[0]
        doAssert w.traces.len == 0 and w.forces == foUser and w.params.has(5000, 70)
        st.change(0, w.builtin(w.params), frozen = false, resetOptions = true)
        doAssert PlotOptions(vibrator: st.user) == PlotOptions(), "a partial Reset"

      for (frozen, typed) in [(false, false), (true, false), (false, true)]:
        let project = fx.dir / (if typed: "Typed" else: "Force" & $frozen)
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
          doAssert st.plots[0].forces == foSignature, "opened with the wrong owner"
          params = st.plots[0].params
          if typed:
            (params.forceHundredPct, params.targetPct) = (900.0, 80.0)
            params.forceHundredUnit = "counts"
          st.change(0, params, frozen)
          doAssert st.settle(st.answered)
          doAssert st.user.has(5000, 70)
          if typed:
            st.apply Command(kind: ckClose, file: st.sessions[^1].id)
            doAssert st.plots[0].params.has(900, 80) and st.plots[0].traces.len > 0
            st.details(true)
            doAssert st.user.has(5000, 70), "Details after closing a sweep changed the user force"
            st.details(false)
        let saved = readFile(settingsFile)
        doAssert loadSettings(settingsFile).settings.plotOptions.vibrator.has(5000, 70),
          "a closed sweep changed settings.nif"
        let kept = readFile(layout)
        doAssert "(forces signature)" in kept
        doAssert ("(forceHundredPct 900" in kept) == typed and ("(targetPct 80" in kept) == typed,
          "the project lost the signature window's force or drive"

        block unchanged:
          var st = open(config, project)
          defer: st.shutdown()
          doAssert st.plots[0].forces == foSignature
          doAssert (if typed: st.plots[0].params.has(900, 80) else: st.plots[0].params.unset)
          st.shutdown()
          doAssert readFile(layout) == kept, "a start alone changed the project's entry"

        block emptyClicks:
          writeFile(settingsFile, saved.replace("(harmonics 9)", "(harmonics 7)"))
          var st = open(config, project)
          defer: st.shutdown()
          doAssert st.user.harmonics == 7 and st.plots[0].traces.len == 0
          doAssert st.vibratorDocs.anyIt(it.id == "vibrator.1.reset" and
            "targetPct null" in it.refused), "Reset describes a drive on an empty sweep"
          st.details(true)
          let w = st.plots[0]
          var expected = w.params.optionsOf(avVibrator)
          (expected.vibrator.forceHundredPct, expected.vibrator.targetPct) = (5000.0, 70.0)
          doAssert PlotOptions(vibrator: st.user) == expected,
            "Details did not remember the window's options with the user's force"
          st.change(0, w.builtin(w.params), frozen, resetOptions = true)
          doAssert st.plots[0].params.unset, "Reset gave the sweep a drive"
          doAssert PlotOptions(vibrator: st.user) ==
            PlotOptions(vibrator: VibratorOptions(forceHundredPct: 5000, targetPct: 70))
          st.shutdown()
          doAssert loadSettings(settingsFile).settings.plotOptions.vibrator.has(5000, 70)
          doAssert "(forceHundredPct" notin readFile(layout)
        writeFile(layout, kept)

        block shown:
          doAssert "(accelSet B)" in kept
          writeFile(layout, kept.replace("(accelSet B)", "(accelSet A)")) # a `.dat` has no set A
          writeFile(settingsFile, saved.multiReplace(("5000", "6000")))
          var st = open(config, project)
          defer: st.shutdown()
          st.show(sweep)
          doAssert st.settle(st.answered)
          doAssert (if typed: st.plots[0].params.has(900, 80) else: st.plots[0].params.unset),
            "the sweep lost its project's force or drive"
          doAssert st.plots[0].params.accelSet == asB, "a `.dat` was judged on set A"
          st.show(four)
          if frozen: st.change(0, st.plots[0].params, frozen = false)
          doAssert st.settle(st.answered and not st.plots[0].sweep.given)
          doAssert st.plots[0].forces == foUser
          doAssert st.plots[0].params.has(6000, 70), "a SEG-Y record lacks the user's force"
          st.shutdown()
          doAssert "(forceHundredPct 6000" in readFile(layout),
            "the project lacks the force the SEG-Y record is measured with"
        writeFile(layout, kept)
        writeFile(settingsFile, saved)

        if not frozen:
          for close in [true, false]:
            var st = open(config, project)
            defer: st.shutdown()
            st.show(sweep)
            doAssert st.settle(st.answered)
            if close:
              st.apply Command(kind: ckClose, file: st.sessions[0].id)
              doAssert st.sessions.len == 0 and st.plots[0].traces.len > 0
            else:
              st.show(path)
              doAssert st.settle(st.plots[0].traces.len == 0)
            st.details(true)
            doAssert st.user.has(5000, 70), "a closed or empty sweep changed the user force"
            st.show(four)
            doAssert st.settle(st.answered and not st.plots[0].sweep.given)
            doAssert st.plots[0].forces == foUser, "the sweep still owns the SEG-Y force"
            doAssert st.plots[0].params.has(5000, 70), "the sweep's force went on to SEG-Y"
            st.details(false)
            doAssert st.user.has(5000, 70)
            st.shutdown()
            writeFile(layout, kept)
            writeFile(settingsFile, saved)

          block segyFirst:
            writeFile(settingsFile, saved.replace("(harmonics 9)", "(harmonics 7)"))
            var st = open(config, project)
            defer: st.shutdown()
            st.show(four)
            doAssert st.settle(st.answered)
            doAssert st.plots[0].params.has(5000, 70), "a first SEG-Y record lacks the user's force"
            st.details(true)
            doAssert st.user.harmonics == 9 and st.user.details and
              st.user.has(5000, 70),
              "a restored window with traces does not remember its options as any other"
            st.shutdown()
            let now = readFile(layout)
            doAssert "(forceHundredPct 5000" in now and "(forces" notin now,
              "the project lacks the force the SEG-Y record is measured with"

          block reusedId:
            writeFile(layout, kept)
            writeFile(settingsFile, saved)
            var st = open(config, project)
            defer: st.shutdown()
            st.show(four)
            st.apply Command(kind: ckClosePlot, plot: 1)
            st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
              plotParams: AnalysisParams(harmonics: 4))
            doAssert st.plots[0].id == 1 and st.plots[0].traces.len == 0
            st.details(true)
            doAssert st.user.harmonics == 4,
              "a new window with a restored one's id was taken for it"

when isMainModule: main()
