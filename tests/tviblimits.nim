## Leaving limits out of the converter profile write fails "a limit of 9 set on c.sgy's
## window judges the folder". Without refreshing peer windows, the frozen
## window keeps its former limit. Writing the full window limits can replace a project limit
## that was only edited in another window. Reasking all windows also touches the envelope,
## asks the edited window twice, or skips the wait for a replacement file.

import std/[assertions, json, math, os]
import viewSEG/core/[agentlevel, analysis, project, session, settings, state, vibfolderconf,
  vibfolderjobs, vibfolderqc, vibjudge]
import viewSEG/core/app/reportruns
from viewSEG/core/flows/plots import askReopenedPlot, showPlot
import viewSEG/remote/tools
import utils/[fixtures, sigfiles, vibfiles, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); cond))

proc window(st: var AppState; path: string; view = avVibrator): int =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  let panel = st.findPanel(MainPanel)
  doAssert st.settle(block:
    let at = st.shownFile(panel)
    if at >= 0: st.panel(MainPanel).laidOut and st.sessions[at].path == path
    else: false)
  let base = st.sessions[st.shownFile(panel)].base
  st.apply Command(kind: ckOpenPlot, plotView: view, plotTraces: @[base])
  result = st.plots.high
  doAssert st.settle(st.plots[result].result.gen > 0 and not st.plots[result].waiting)

proc change(st: var AppState; w: int; p: AnalysisParams) =
  let before = st.plots[w].result.gen
  st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p, origin: coWindow,
    plotFrozen: st.plots[w].frozen)
  doAssert st.settle(st.plots[w].result.gen > before and not st.plots[w].waiting)

proc freeze(st: var AppState; w: int) =
  let p = st.plots[w].params
  st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p, origin: coWindow,
    plotFrozen: true)

proc main*() =
  block converterLimits:
    withFixtures fx:
      let config = fx.dir / "config"
      let sweeps = fx.dir / "sweeps"
      let project = fx.dir / "limits-job"
      createDir(config)
      createDir(sweeps)
      let path = sweeps / "c.sgy"
      copyFile(fx.vibFourSegy(), path)
      var st = initAppState()
      defer: st.shutdown()
      st.keepLayoutsIn(config, [])
      st.keepSettingsIn(config, loadSettings(config / "settings.nif"))
      let outside = st.window(path)
      var p = st.plots[outside].params
      p.qc.avgPhaseDeg = 19
      p.qc.peakDistortionPct = NaN
      p.qcWindowMs = 450
      p.harmonics = 6
      st.change(outside, p)
      doAssert not st.project.doc.hasVibProfile, "a window without a project wrote a profile"
      doAssert st.plots[outside].params.qc.avgPhaseDeg == 19, "the project replaced a local limit"
      doAssert st.settings.plotOptions.vibrator.qc.avgPhaseDeg == 19

      st.apply Command(kind: ckNewProject, projectPath: project, projectName: "Limits")
      doAssert st.settle(st.inProject)
      let c = st.window(path)
      let peer = st.window(path)
      st.freeze(peer)
      let frozenTraces = st.plots[peer].traces
      let frozenGen = st.plots[peer].result.gen
      doAssert not st.project.doc.hasVibProfile, "opening or freezing stored a profile"
      let envelope = st.window(path, avEnvelope)
      let envRevision = st.plots[envelope].optionsRevision

      p = st.plots[c].params
      p.qc.avgPhaseDeg = 9
      let asks = st.plots[c].asks
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[c].id, plotParams: p, origin: coWindow)
      doAssert st.plots[envelope].optionsRevision == envRevision, "the envelope took a QC limit"
      doAssert st.plots[c].asks == asks + 1, "the edited window was measured twice"
      doAssert vibQcConfig(st).configured, "a limit of 9 set on c.sgy's window judges the folder"
      proc folder(st: var AppState): seq[FolderRow] =
        st.apply Command(kind: ckRunVibratorQc, vibFolder: sweeps)
        doAssert st.settle(st.folderRun(frVibrator).stage in {rsDone, rsFailed}),
          "folder QC did not finish"
        let run = st.folderRun(frVibrator)
        doAssert run.stage == rsDone, run.why
        result = FolderQcSink(run.sink).result.rows
      proc avgPhase(row: FolderRow): FolderMeasure =
        for limit in row.measures:
          if limit.limit == qlAvgPhase: return limit
        doAssert false, "the folder QC has no average phase limit for " & row.path
      let segy = st.folder()
      doAssert segy.len == 1 and segy[0].path == path
      doAssert segy[0].avgPhase.bound == 9 and segy[0].avgPhase.status == qsFail,
        "a limit of 9 set on c.sgy's window judges the folder"
      let first = st.project.doc.vibProfile
      doAssert first.fromFile == "c.sgy" and first.qcWindowMs == 450 and first.harmonics == 6,
        "the first profile lost the converter window's settings"
      doAssert st.settings.plotOptions.vibrator.qc.avgPhaseDeg == 9
      doAssert st.plots[peer].params.qc.avgPhaseDeg == 9, "the frozen window kept its old limit"
      doAssert st.plots[peer].frozen and st.plots[peer].traces == frozenTraces
      doAssert st.settle(st.plots[peer].result.gen > frozenGen and not st.plots[peer].waiting),
        "the frozen window's verdict was not refreshed"

      let deferred = st.window(path)
      let deferredAsks = st.plots[deferred].asks
      st.askReopenedPlot(deferred)
      p = st.plots[c].params
      p.qc.peakDistortionPct = 58
      # Check the display update before the command dispatcher follows the replacement file.
      st.showPlot Command(kind: ckPlotDisplay, plot: st.plots[c].id, plotParams: p,
        origin: coWindow)
      doAssert st.plots[deferred].params.qc.peakDistortionPct == 58
      doAssert st.plots[deferred].asks == deferredAsks, "limits asked for a replacement too soon"

      st.freeze(c)
      let dat = st.window(datFile(sweeps, "d.dat", SynthDat(samples: 12000)))
      st.freeze(dat)
      let vib = st.window(vibFile(sweeps, "v.vib"))
      st.freeze(vib)
      p = st.plots[dat].params
      p.qc.peakPhaseDeg = 31
      st.change(dat, p)
      doAssert st.plots[vib].params.qc.peakPhaseDeg == 31, "the .vib missed the .dat's limit"
      p = st.plots[vib].params
      p.qc.avgPhaseDeg = 12
      st.change(vib, p)
      doAssert st.plots[c].params.qc.avgPhaseDeg == 12, "the SEG-Y missed the .vib's limit"
      let mixed = st.folder()
      doAssert mixed.len == 3
      for row in mixed:
        doAssert row.avgPhase.bound == 12, row.path

      st.agentLevel = alKeep
      var applied = false
      let cmd = $(%*{"kind": "plot display", "plot": st.plots[c].id,
        "plotFrozen": true, "plotParams": {"qc": {"avgPhaseDeg": 17, "peakPhaseDeg": 42}}})
      let response = st.runCommand(Frontend(), cmd, applied)
      doAssert applied, response
      doAssert st.plots[c].params.qc.avgPhaseDeg == 17
      doAssert st.plots[peer].params.qc.avgPhaseDeg == 12, "the agent's limit reached a peer"
      doAssert st.project.doc.vibProfile.limits.avgPhaseDeg == 12,
        "the agent's limit reached the project"
      doAssert st.keptSettings.plotOptions.vibrator.qc.avgPhaseDeg == 12,
        "the agent's limit reached the saved defaults"

      var defaults = st.keptSettings
      defaults.plotOptions.vibrator.qc.peakPhaseDeg = 42
      st.apply Command(kind: ckSettings, settings: defaults, origin: coWindow)
      let fresh = st.window(path)
      p = st.plots[fresh].params
      doAssert p.qc.peakPhaseDeg == 42, "the new converter window lost its remembered limit"
      p.details = not p.details
      st.change(fresh, p)
      doAssert st.plots[fresh].params.qc.peakPhaseDeg == 42,
        "an unrelated edit reapplied the project limits"
      p = st.plots[fresh].params
      p.qc.avgPhaseDeg = NaN
      st.change(fresh, p)
      doAssert st.project.doc.vibProfile.limits.avgPhaseDeg.isNaN
      doAssert st.project.doc.vibProfile.limits.peakPhaseDeg == 31,
        "an untouched window limit replaced the project limit"
      doAssert st.plots[vib].params.qc.avgPhaseDeg.isNaN, "the cleared limit stayed on a peer"

      let off = QcLimits(avgPhaseDeg: NaN, peakPhaseDeg: NaN, avgDistortionPct: NaN,
        peakDistortionPct: NaN, avgForcePct: NaN, peakForcePct: NaN,
        sweepMatchPct: 2, sweepDelaySamples: 3)
      let on = QcLimits(avgPhaseDeg: 20, peakPhaseDeg: 40, avgDistortionPct: 35,
        peakDistortionPct: 70, avgForcePct: 85, peakForcePct: 130,
        sweepMatchPct: 3, sweepDelaySamples: 4)
      for limits in [on, off]:
        p = st.plots[c].params
        p.qc = limits
        st.change(c, p)
        for name, kept, expected in fieldPairs(st.project.doc.vibProfile.limits, limits):
          doAssert kept == expected or (kept.isNaN and expected.isNaN), name & " was not kept"
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      st.apply Command(kind: ckOpenProject, projectPath: project)
      doAssert st.settle(st.inProject)
      let kept = st.project.doc.vibProfile.limits
      for name, restored, expected in fieldPairs(kept, off):
        doAssert restored == expected or (restored.isNaN and expected.isNaN),
          name & " changed after reopening the project"

when isMainModule:
  main()
