## Each was seen to fail:
## - with the limits, or the QC window, left out of what a converter's window writes, "a limit of
##   9 set on c.sgy's window judges the folder" and "the QC window typed on c.sgy";
## - with the window's own settings not taken as the ones before the edit, "an untouched window
##   limit replaced the project limit";
## - with the project's limits copied into the other open windows, "the edit reached another
##   window", for a frozen one, one on an ordinary record and the other sweeps' windows;
## - with Reset options writing only what moved in its window, "Reset options left the project";
##   without its call where nothing moved, the same for "nothing to move" on each kind of sweep;
##   with neither, "Reset options over remembered limits left" the project's peak phase limit.

import std/[assertions, json, math, os]
import viewSEG/core/[agentlevel, analysis, project, session, settings, state, vibfolderconf,
  vibfolderjobs, vibfolderqc, vibjudge]
import viewSEG/core/app/reportruns
from viewSEG/core/vibprofile import VibQcProfile, sameLimits
import viewSEG/remote/tools
import utils/[fixtures, sigfiles, vibfiles, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); cond))

proc window(st: var AppState; path: string): int =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  let panel = st.findPanel(MainPanel)
  doAssert st.settle(block:
    let at = st.shownFile(panel)
    if at >= 0: st.panel(MainPanel).laidOut and st.sessions[at].path == path
    else: false)
  let base = st.sessions[st.shownFile(panel)].base
  st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[base])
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

func held(w: AnalysisWindow): string =
  ## What a window is judged by, and the answers it has asked for and shows.
  $(w.params.qc, w.params.qcWindowMs, w.asks, w.result.gen, w.optionsRevision, w.frozen,
    w.traces)

func others(st: AppState; w: int): seq[string] =
  ## `held` of every window but `w`.
  for i, other in st.plots:
    if i != w: result.add other.held

proc edit(st: var AppState; w: int; p: AnalysisParams) =
  ## A user's edit in window `w`, which no other window may feel.
  let before = st.others(w)
  st.change(w, p)
  doAssert st.others(w) == before, "the edit reached another window: " & $st.others(w)

proc reset(st: var AppState; w: int; origin = coWindow) =
  ## Reset options in window `w`, as its button sends it.
  st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, origin: origin,
    plotParams: st.plots[w].builtin(st.plots[w].params), plotFrozen: st.plots[w].frozen,
    resetOptions: true)
  doAssert st.settle(not st.plots[w].waiting)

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
      st.reset(outside)
      doAssert not st.project.doc.hasVibProfile, "Reset options without a project wrote a profile"
      st.change(outside, p)

      st.apply Command(kind: ckNewProject, projectPath: project, projectName: "Limits")
      doAssert st.settle(st.inProject)
      let record = st.window(fx.vibOtherFourSegy())
      p = st.plots[record].params
      (p.qc.avgPhaseDeg, p.qcWindowMs) = (150.0, 350.0)
      st.edit(record, p)
      st.reset(record)
      st.edit(record, p)
      doAssert not st.project.doc.hasVibProfile, "an ordinary record's limit stored a profile"
      st.freeze(record) # (else it follows to the next file shown)

      let c = st.window(path)
      let peer = st.window(path)
      st.freeze(peer)
      doAssert not st.project.doc.hasVibProfile, "opening or freezing stored a profile"
      p = st.plots[c].params
      p.qc.avgPhaseDeg = 9
      st.edit(c, p)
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
      doAssert first.fromFile == "c.sgy" and first.qcWindowMs == 350 and first.harmonics == 6,
        "the first profile lost the converter window's settings"
      doAssert st.settings.plotOptions.vibrator.qc.avgPhaseDeg == 9
      p = st.plots[c].params
      p.qcWindowMs = 250
      st.edit(c, p)
      doAssert st.project.doc.vibProfile.qcWindowMs == 250, "the QC window typed on c.sgy"
      doAssert st.project.doc.vibProfile.harmonics == 6

      st.freeze(c)
      let dat = st.window(datFile(sweeps, "d.dat", SynthDat(samples: 12000)))
      st.freeze(dat)
      let vib = st.window(vibFile(sweeps, "v.vib"))
      st.freeze(vib)
      p = st.plots[dat].params
      (p.qc.peakPhaseDeg, p.qcWindowMs) = (31.0, 300.0)
      st.edit(dat, p)
      doAssert st.project.doc.vibProfile.limits.peakPhaseDeg == 31 and
        st.project.doc.vibProfile.qcWindowMs == 300, "the project missed the .dat's limits"
      p = st.plots[vib].params
      p.qc.avgPhaseDeg = 12
      st.edit(vib, p)
      doAssert st.project.doc.vibProfile.limits.peakPhaseDeg == 31
      let mixed = st.folder()
      doAssert mixed.len == 3
      for row in mixed:
        doAssert row.avgPhase.bound == 12, row.path

      st.agentLevel = alKeep
      var applied = false
      let cmd = $(%*{"kind": "plot display", "plot": st.plots[c].id,
        "plotFrozen": true, "plotParams": {"qc": {"avgPhaseDeg": 17, "peakPhaseDeg": 42}}})
      let before = st.others(c)
      let response = st.runCommand(Frontend(), cmd, applied)
      doAssert applied, response
      doAssert st.plots[c].params.qc.avgPhaseDeg == 17
      doAssert st.others(c) == before, "the agent's limit reached another window"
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
      st.edit(fresh, p)
      doAssert st.project.doc.vibProfile.limits.avgPhaseDeg.isNaN
      doAssert st.project.doc.vibProfile.limits.peakPhaseDeg == 31,
        "an untouched window limit replaced the project limit"

      let off = QcLimits(avgPhaseDeg: NaN, peakPhaseDeg: NaN, avgDistortionPct: NaN,
        peakDistortionPct: NaN, avgForcePct: NaN, peakForcePct: NaN,
        sweepMatchPct: 2, sweepDelaySamples: 3)
      let on = QcLimits(avgPhaseDeg: 20, peakPhaseDeg: 40, avgDistortionPct: 35,
        peakDistortionPct: 70, avgForcePct: 85, peakForcePct: 130,
        sweepMatchPct: 3, sweepDelaySamples: 4)
      for limits in [on, off]:
        p = st.plots[c].params
        p.qc = limits
        st.edit(c, p)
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

  block resetOptions:
    withFixtures fx:
      let sweeps = fx.dir / "sweeps"
      createDir(sweeps)
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "reset-job")
      doAssert st.settle(st.inProject)
      proc builtIn(p: VibQcProfile): bool =
        sameLimits(p.limits, QcLimits()) and p.qcWindowMs == VibQcProfile().qcWindowMs
      block remembered:
        # limits remembered from another project: a new converter window opens with them
        let first = st.window(fx.vibFourSegy())
        var p = st.plots[first].params
        p.qc.peakPhaseDeg = 31
        st.change(first, p)
        var last = st.settings
        last.plotOptions.vibrator.qc = QcLimits(avgPhaseDeg: 17)
        st.apply Command(kind: ckSettings, settings: last, origin: coWindow)
        let w = st.window(fx.vibFourSegy())
        doAssert st.plots[w].params.qc.avgPhaseDeg == 17
        st.reset(w)
        doAssert st.project.doc.vibProfile.builtIn, "Reset options over remembered limits left " &
          $st.project.doc.vibProfile.limits
        for id in [st.plots[w].id, st.plots[first].id]:
          st.apply Command(kind: ckClosePlot, plot: id)
      for path in [fx.vibFourSegy(), datFile(sweeps, "d.dat", SynthDat(samples: 12000)),
          vibFile(sweeps, "v.vib")]:
        let name = path.extractFilename
        let w = st.window(path)
        let other = st.window(path)
        template inOther(peak: float64) =
          var p = st.plots[other].params
          (p.qc.peakPhaseDeg, p.qcWindowMs) = (peak, 200 + peak)
          st.edit(other, p)
          doAssert st.project.doc.vibProfile.limits.peakPhaseDeg == peak
        var p = st.plots[w].params
        p.qc.avgPhaseDeg = 17
        st.edit(w, p)
        inOther(31.0)
        let before = st.others(w)
        st.reset(w, coAgent)
        doAssert st.project.doc.vibProfile.limits.peakPhaseDeg == 31, "an agent's reset was kept"
        st.change(w, p)
        st.reset(w)
        doAssert st.project.doc.vibProfile.builtIn, "Reset options left the project " &
          $st.project.doc.vibProfile.limits & " on " & name
        doAssert st.others(w) == before, "Reset options reached another window"
        inOther(32.0)
        st.reset(w)
        doAssert st.project.doc.vibProfile.builtIn, "Reset options with nothing to move left " &
          $st.project.doc.vibProfile.limits & " on " & name
        # an agent's profile for this run judges the folder too: Reset ends its limits
        inOther(33.0)
        st.agentLevel = alChange
        var run = st.project.doc.vibProfile
        run.limits.avgPhaseDeg = 40
        st.apply Command(kind: ckVibProfile, origin: coAgent, vibProfile: run)
        doAssert vibQcConfig(st).profile.limits.avgPhaseDeg == 40
        st.reset(w)
        doAssert vibQcConfig(st).profile.builtIn, "Reset options left the folder " &
          $vibQcConfig(st).profile.limits & " on " & name
        doAssert st.project.doc.vibProfile.builtIn
        st.apply Command(kind: ckClosePlot, plot: st.plots[other].id)
        st.apply Command(kind: ckClosePlot, plot: st.plots[w].id)

when isMainModule:
  main()
