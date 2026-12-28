## Without making the saved FFT windows on adoption, no FFT comes back.
## Without checking the saved trace bounds or record name, a changed file feeds the frozen FFT.
## Without waiting for the file's edits, the restored FFT misses a remembered kill.
## Without the restored window's generation floor, it can accept a prior window's answer.
## Without restoring the visible time or the choice of visible traces, the FFT range or title changes.
## Without updating the waiting message, an open file still looks closed while its edits wait.
## With restoration on the first New project, the open FFTs are lost.
## Without the reset notice, the discarded FFTs disappear silently.
## Without excluding derived sessions, an FFT tries to keep the correlated view's virtual path.

import std/[assertions, monotimes, options, os, osproc, sequtils, strutils, times]
import viewSEG/core/[layouts, project, references, state, viewport]
import utils/[fixtures, steps, waiting]

const Display = SpectrumDisplay(scale: ssLinear, time: stVisible, response: true)
const Filters = Processing(dc: dcMean, aux: true)
const AbruptExit = 17

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)
  result.keepLayoutsIn(config, [])

proc open(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.panel(MainPanel).laidOut and st.shownFile(st.findPanel(MainPanel)) >= 0)

proc makeProject(config, project: string) =
  var st = start(config)
  defer: st.shutdown()
  st.apply Command(kind: ckNewProject, projectPath: project)
  doAssert st.settle(st.project.dir == project)

proc exitAfterSave(config, project, path: string) =
  var st = start(config)
  st.apply Command(kind: ckOpenProject, projectPath: project)
  doAssert st.settle(st.project.dir == project)
  st.open(path)
  st.apply Command(kind: ckSpectrum, spectrumTraces: @[0], spectrumShow: Display)
  let layout = project / ProjectLayoutName
  doAssert st.settle((st.persist(getMonoTime() + SaveDelay); fileExists(layout) and
    "(fft 1" in readFile(layout))), "automatic save did not write the FFT window"
  quit(AbruptExit)

proc changedSource(config, project, path, prior: string; recordChanged: bool) =
  let layout = project / ProjectLayoutName
  let name = path.extractFilename
  let record = if recordChanged: "FFID 999" else: "FFID 1"
  writeFile(layout, if recordChanged: prior.replace("FFID 1", record) else: prior)
  var st = start(config)
  defer: st.shutdown()
  st.apply Command(kind: ckOpenProject, projectPath: project)
  doAssert st.settle(st.project.dir == project)
  # Trace 12 is still present in the shortened file. The end of the saved run is not.
  st.open(path)
  doAssert st.settle(not st.editsChecking(path))
  doAssert st.spectra.len == 3 and st.spectra[2].asks == 0 and
    st.spectra[2].frozen and st.spectra[2].traces.len == 0,
    "a changed file was accepted by the frozen FFT"
  doAssert st.spectra[2].spectrum.problem ==
    name & " has changed (" & record & " was at trace 12): not shown"

proc main*() =
  # The shared test binary dispatches on its first argument.
  let prefix = if paramCount() > 0 and paramStr(1) == "tfftback": @["tfftback"] else: @[]
  if paramCount() == prefix.len + 3:
    exitAfterSave(paramStr(prefix.len + 1), paramStr(prefix.len + 2), paramStr(prefix.len + 3))
    return
  installSteps()
  withFixtures fx:
    let config = fx.dir / "config"
    let project = fx.dir / "Project"
    let other = fx.dir / "Other"
    let path = fx.manyTracesSegy(48, 256)
    let short = fx.manyTracesSegy(20, 256)
    let layout = project / ProjectLayoutName
    let wrongFolder = fx.dir / "wrong"
    createDir(wrongFolder)
    let wrongFile = wrongFolder / path.extractFilename
    copyFile(short, wrongFile)
    makeProject(config, other)
    var savedTime: Span
    block firstRun:
      var st = start(config)
      defer: st.shutdown()
      st.apply Command(kind: ckNewProject, projectPath: project)
      doAssert st.settle(st.project.dir == project)
      doAssert not fileExists(layout) and st.spectra.len == 1
      st.open(path)
      st.apply Command(kind: ckProcessing, panel: MainPanel, processing: Filters)
      st.apply Command(kind: ckSpectrum, spectrumTraces: @[0], spectrumShow: SpectrumDisplay(),
        origin: coAgent)
      var view = st.panel(MainPanel).view
      view.timeMs = Span(lo: 40, hi: 120)
      st.apply Command(kind: ckView, panel: MainPanel, view: view)
      st.apply Command(kind: ckSpectrum, spectrumTraces: toSeq(11..39), spectrumShow: Display)
      st.apply Command(kind: ckSpectrumDisplay, spectrum: 2, spectrumShow: Display, frozen: true)
      doAssert st.settle(not st.editsChecking(path))
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[12], on: true)
      doAssert teKilled in st.traceEdits(12)
      st.apply Command(kind: ckSpectrum, spectrumTraces: @[1], spectrumShow: SpectrumDisplay())
      st.apply Command(kind: ckCloseSpectrum, spectrum: 3)
      doAssert st.spectra.len == 3 and st.spectra[2].frozen
      doAssert st.settle(st.spectra[2].spectrum.raw.len > 0 and not st.spectra[2].waiting)
      let spectrum = st.spectra[2].spectrum
      savedTime = Span(lo: spectrum.fromMs, hi: spectrum.toMs)
      doAssert savedTime.lo > 0 and savedTime.hi < 255, "the test FFT uses the whole trace"

    let prior = readFile(layout)
    block restart:
      var st = start(config)
      defer: st.shutdown()
      st.apply Command(kind: ckOpenProject, projectPath: project)
      doAssert st.settle(st.project.dir == project)
      doAssert st.spectra.len == 3, "the two open FFT windows did not come back"
      doAssert st.sessions.len == 0 and st.spectra[1].asks == 0 and st.spectra[2].asks == 0
      doAssert st.spectra[1].id == 1 and not st.spectra[1].frozen
      doAssert st.spectra[1].spectrum.problem == "the plot shows no file"
      doAssert st.spectra[2].id == 2 and st.spectra[2].frozen and st.spectra[2].display == Display
      doAssert st.spectra[2].processing == Filters and
        st.spectra[2].spectrum.problem == path.extractFilename & " is not open."

      # A different file fills only the following window and gives the kept file a new base.
      st.open(wrongFile)
      doAssert st.settle(st.spectra[1].spectrum.raw.len > 0)
      doAssert st.spectra[2].restore == srWaiting and st.spectra[2].asks == 0,
        "a file with the same name at another path affected the frozen window"
      st.apply Command(kind: ckBrowse, paths: @[path], showFirst: true)
      doAssert st.settle(st.spectra[2].spectrum.raw.len > 0)
      let base = st.sessions[st.findTrace(st.spectra[2].traces[0])].base
      doAssert base > 0 and st.spectra[2].traces == toSeq(base + 11..base + 39)
      doAssert st.spectra[2].asks == 1 and st.spectra[2].processing == Filters
      doAssert st.spectra[2].spectrum.killed == 1, "the restored FFT missed the remembered kill"
      let spectrum = st.spectra[2].spectrum
      doAssert Span(lo: spectrum.fromMs, hi: spectrum.toMs) == savedTime,
        "the restored FFT uses a different time range"

      let named = fx.dir / "Named.nif"
      let exported = fx.dir / "Exported.nif"
      let saved = layoutPath(config, "Saved")
      writeFile(named, "(layout (imgui \"named arrangement\") (plots (fft 12)))")
      let before = st.layoutLoads
      st.apply Command(kind: ckLoadLayout, docPath: named)
      doAssert st.settle(st.layoutLoads > before)
      doAssert st.spectra.mapIt(it.id) == @[0, 1, 2], "a named layout changed the FFT list"
      st.apply Command(kind: ckLayout, arrangement: st.loadedLayout.imgui)
      st.apply Command(kind: ckSaveLayout, layoutName: "Saved")
      st.apply Command(kind: ckExportLayout, docPath: exported)
      st.flushFiles()
      for f in [saved, exported]:
        doAssert fileExists(f) and "(plots" notin readFile(f), "a layout exported its FFT list"

      st.apply Command(kind: ckSpectrum, spectrumTraces: @[base + 11])
      doAssert st.spectra[^1].id == 3, "a restored id was reused"
      st.apply Command(kind: ckCloseSpectrum, spectrum: 3)
      st.apply Command(kind: ckCloseSpectrum, spectrum: 1)
      let oldAnswer = st.spectra[1].asked
      st.apply Command(kind: ckOpenProject, projectPath: other)
      doAssert st.settle(st.project.dir == other) and st.spectra.len == 1
      doAssert st.settle("(fft 1" notin readFile(layout)), "the in-place switch lost the close"
      st.apply Command(kind: ckOpenProject, projectPath: project)
      doAssert st.settle(st.project.dir == project) and st.spectra.mapIt(it.id) == @[0, 2]
      doAssert st.spectra[1].since > oldAnswer, "a restored id could take the old FFT's answer"

      st.relaunchOnProjectChange(true)
      st.apply Command(kind: ckOpenProject, projectPath: other)
      doAssert st.settle(st.relaunchWanted) and st.project.dir == project

    block noFile:
      writeFile(layout, prior)
      let gone = path & ".gone"
      moveFile(path, gone)
      defer: moveFile(gone, path)
      var st = start(config)
      defer: st.shutdown()
      st.openStartupProject(some(project), coWindow, @[])
      doAssert st.settle(st.project.dir == project and st.jobs.active.len == 0)
      doAssert st.spectra[2].restore == srWaiting and st.spectra[2].asks == 0
      doAssert st.spectra[2].spectrum.problem == path.extractFilename & " is not open."

    block fewerTraces:
      let original = readFile(path)
      writeFile(path, readFile(short))
      defer: writeFile(path, original)
      changedSource(config, project, path, prior, recordChanged = false)

    changedSource(config, project, path, prior, recordChanged = true)

    block checkingFile:
      writeFile(layout, prior)
      var st = start(config)
      defer: st.shutdown()
      st.openStartupProject(some(project), coWindow, @[])
      doAssert st.settle(st.project.dir == project)
      const phase = "reading its first and last bytes"
      holdStep(phase)
      try:
        st.open(path)
        doAssert st.settle(inStep(phase).len == 1 and st.spectra[2].restore == srBusy)
        doAssert "is being checked" in st.spectra[2].spectrum.problem,
          "the FFT says the file is closed while its edits are checked"
        let before = st.spectra[2].revision
        st.apply Command(kind: ckClose, file: st.sessions[0].id)
        doAssert st.settle(st.sessions.len == 0)
        doAssert st.spectra[2].restore == srWaiting and
          st.spectra[2].spectrum.problem == path.extractFilename & " is not open." and
          st.spectra[2].revision > before, "the FFT still says a closed file is being checked"
      finally:
        releaseStep(phase)

    block reset:
      writeFile(layout, prior)
      block resetRun:
        var st = start(config)
        defer: st.shutdown()
        st.openStartupProject(some(project), coWindow, @[], resetWindows = true)
        doAssert st.settle(st.project.dir == project) and st.spectra.len == 1
        doAssert toSeq(st.log.items).countIt("dropped 2 saved plot windows" in it.text) == 1,
          "reset did not report the discarded FFT windows"
      doAssert "(fft" notin readFile(layout), "reset kept the FFT windows on disk"

    block firstNew:
      let fresh = fx.dir / "First New"
      var title: string
      block creating:
        var st = start(fx.dir / "first-config")
        defer: st.shutdown()
        st.open(path)
        st.apply Command(kind: ckSpectrum, spectrumTraces: @[0])
        st.apply Command(kind: ckSelect, traces: @[1], mode: smReplace)
        st.apply Command(kind: ckClearSelection)
        doAssert st.spectra[1].chosen == soVisible, "the FFT did not pick visible traces"
        doAssert st.settle(st.spectra[1].spectrum.raw.len > 0 and not st.spectra[1].waiting)
        st.apply Command(kind: ckSpectrumDisplay, spectrum: 1, frozen: true)
        st.apply Command(kind: ckSpectrum, spectrumTraces: @[0])
        title = st.spectra[1].title
        st.apply Command(kind: ckNewProject, projectPath: fresh)
        doAssert st.settle(st.project.dir == fresh)
        doAssert st.sessions.len == 1 and st.spectra.len == 3,
          "the first New project closed the open FFTs"
      var st = start(config)
      defer: st.shutdown()
      st.openStartupProject(some(fresh), coWindow, @[])
      doAssert st.settle(st.project.dir == fresh)
      doAssert st.spectra.len == 3 and st.spectra[1].title == title,
        "the frozen visible-traces FFT title changed at startup"
      st.open(path)
      doAssert st.settle(st.spectra[1].spectrum.raw.len > 0)
      doAssert st.spectra[1].title == title, "the frozen visible-traces FFT title changed on attach"

    block correlated:
      writeFile(layout, prior)
      block withCorrelation:
        var st = start(config)
        defer: st.shutdown()
        st.openStartupProject(some(project), coWindow, @[], resetWindows = true)
        doAssert st.settle(st.project.dir == project and st.referencesLoaded)
        st.open(path)
        st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: "sweep",
          trace: st.sessions[0].base, fromMs: 0, toMs: 80))
        doAssert st.settle(st.references.entries.anyIt(it.name == "sweep"))
        st.apply Command(kind: ckSelectReference,
          refId: st.references.entries.filterIt(it.name == "sweep")[0].id)
        st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
        let panel = st.findPanel(MainPanel)
        doAssert st.settle(st.shownFile(panel) >= 0 and st.sessions[st.shownFile(panel)].derived)
        st.apply Command(kind: ckSpectrum, spectrumTraces: @[st.sessions[st.shownFile(panel)].base])
        st.apply Command(kind: ckSpectrumDisplay, spectrum: 1, frozen: true)
        doAssert st.spectra[1].path.len == 0, "the correlated FFT retained a virtual path"
        doAssert toSeq(st.log.items).countIt("cannot be kept frozen" in it.text) == 1
      var st = start(config)
      defer: st.shutdown()
      st.openStartupProject(some(project), coWindow, @[])
      doAssert st.settle(st.project.dir == project)
      doAssert st.spectra.len == 2 and not st.spectra[1].frozen

    block namedAtStartup:
      writeFile(layout, prior)
      var st = start(config)
      defer: st.shutdown()
      st.openStartupProject(some(project), coWindow, @[path])
      doAssert st.settle(st.project.dir == project and st.spectra.len == 3 and
        st.spectra[2].spectrum.raw.len > 0)
      doAssert st.spectra[2].asks == 1

    block abrupt:
      let job = fx.dir / "Crash recovery"
      makeProject(config, job)
      let child = startProcess(getAppFilename(), args = prefix & @[config, job, path],
        options = {poParentStreams})
      defer: child.close()
      let code = child.waitForExit(30_000)
      if code == -1:
        child.kill()
        discard child.waitForExit()
      doAssert code == AbruptExit, "the child did not exit just after the automatic save"
      var st = start(config)
      defer: st.shutdown()
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.project.dir == job)
      doAssert st.spectra.len == 2 and st.spectra[1].display == Display
      doAssert st.sessions.len == 0 and st.spectra[1].asks == 0

when isMainModule: main()
