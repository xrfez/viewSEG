## What is set by hand in the Vibrator signature window survives a restart, in a project
## (temporary config folders, never the real one), headless, on the
## synthetic four-trace files of `utils/vibfiles` (codes 21, 19, 18, 20):
##
## - the polarity of GF, of M and of B, chosen by hand, is remembered with the roles for the
##   file layout: in the project. A later file of
##   that layout opens with it ("remembered for this file layout"), after a restart;
## - a choice kept before polarities were (no polarity in its text) loads as recorded;
## - a polarity set through the agent is for the session: nothing is saved (settings file
##   and project document alike);
## - the other boxes (masses, harmonics, Details, whether Setup is unfolded, the six pass or
##   fail limits, the window length, "100 % force =") are plot options, kept in the user's
##   settings whether or not a project is open; the top frequency typed per reference is kept
##   in the project too, so it travels with it (a second user's empty settings, the same
##   project: it is there).
##
## Seen to fail: with `rememberRoles` storing the places only (polarity dropped), "the polarity
## did not come back" in the project; with a polarity-only change not
## remembered (the places unchanged), the same. With B's letter never written
## (`choiceText`), "the polarity and the judged signal did not come back"; with a choice of
## one letter for M and B read as B Automatic under M's Automatic, the old text's assert.
##
## Which store holds what: the roles and polarity per layout `vibRole` (project),
## the plot options `plotOptions.vibrator.*` (settings); the typed top
## frequency `plotOptions.vibrator.tops` (settings) and `vibTop` (project).
## Dropping the letter count, width or value check accepted "a", "a.rr.r" or "a.a.x".

import std/[assertions, math, os, strutils]
import viewSEG/core/[analysis, persist, settings, state]
import utils/[fixtures, vibfiles, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); cond))

proc open(st: var AppState; path: string): int =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  var at = -1
  doAssert st.settle((at = -1; (for i, s in st.sessions: (if s.path == path: at = i)); at >= 0) and
    st.panel(MainPanel).laidOut and st.shownFile(st.findPanel(MainPanel)) == at), path
  var base = 0
  for s in st.sessions:
    if s.path == path: base = s.base
  st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[base])
  result = st.plots.high
  doAssert st.settle(st.plots[result].result.gen > 0 and not st.plots[result].waiting)

proc reverse(st: var AppState; w: int; origin = coWindow) =
  var p = st.plots[w].params
  p.roles.groundForcePolarity = poReversed
  p.roles.baseplatePolarity = poReversed # (B alone: M stays as recorded)
  p.roles.judge = joWeighted
  st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p, origin: origin)
  doAssert st.settle(not st.plots[w].waiting)

proc started(dir: string): AppState =
  result = initAppState()
  result.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))

proc main*() =
  withFixtures fx:
    block in_a_project:
      let dir = fx.dir / "config-a"
      createDir(dir)
      let proj = fx.dir / "job"
      var st = started(dir)
      st.apply Command(kind: ckNewProject, projectPath: proj, projectName: "Job")
      doAssert st.settle(st.inProject)
      let w = st.open(fx.vibFourSegy())
      st.reverse(w)
      doAssert st.plots[w].params.roles.groundForcePolarity == poReversed
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      discard st.shutdown()
      var back = started(dir)
      back.apply Command(kind: ckOpenProject, projectPath: proj)
      doAssert back.settle(back.inProject)
      let v = back.open(fx.vibFourAgainSegy())
      let r = back.plots[v].params.roles
      doAssert r.groundForcePolarity == poReversed and r.massPolarity == poAsRecorded and
        r.baseplatePolarity == poReversed and r.judge == joWeighted and
        r.source == rsRemembered,
        "the polarity and the judged signal did not come back: " & $r
      back.apply Command(kind: ckCloseProject)
      discard back.shutdown()

    block an_agents_polarity_is_for_the_session:
      let dir = fx.dir / "config-c"
      createDir(dir)
      let proj = fx.dir / "job-c"
      var st = started(dir)
      st.apply Command(kind: ckNewProject, projectPath: proj, projectName: "Job")
      doAssert st.settle(st.inProject)
      let w = st.open(fx.vibFourSegy())
      st.reverse(w, coAgent)
      doAssert st.plots[w].params.roles.groundForcePolarity == poReversed # for this run
      doAssert st.project.doc.vibRoles.len == 0, "an agent's polarity was kept"
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      discard st.shutdown()
      var back = started(dir)
      back.apply Command(kind: ckOpenProject, projectPath: proj)
      doAssert back.settle(back.inProject)
      let v = back.open(fx.vibFourAgainSegy())
      doAssert back.plots[v].params.roles.groundForcePolarity == poAsRecorded,
        "an agent's polarity was saved"
      back.apply Command(kind: ckCloseProject)
      discard back.shutdown()

    block an_older_choice_is_as_recorded:
      var places: array[4, int]
      var polarity = ChosenPolarity(gf: poReversed, mass: poReversed, judge: joWeighted)
      doAssert ["4/21.19.18.20 0.3.2.1"].choiceFor("4/21.19.18.20", places, polarity)
      doAssert places == [0, 3, 2, 1] and polarity == Recorded
      doAssert choiceText("4/21.19.18.20", [0, 3, 2, 1]) == "4/21.19.18.20 0.3.2.1"
      doAssert choiceText("4/21.19.18.20", [0, 3, 2, 1],
        ChosenPolarity(gf: poReversed, mass: poAutomatic)) == "4/21.19.18.20 0.3.2.1 r.u"
      doAssert choiceText("4/21.19.18.20", [0, 3, 2, 1],
        ChosenPolarity(gf: poReversed, mass: poAutomatic, judge: joWeighted)) ==
        "4/21.19.18.20 0.3.2.1 r.u.m"
      var back = Recorded
      doAssert ["4/21.19.18.20 0.3.2.1 r.u.m"].choiceFor("4/21.19.18.20", places, back)
      doAssert back.judge == joWeighted and back.mass == poAutomatic and
        back.baseplate == poAsRecorded, "B has no Automatic of its own: " & $back
      # one letter for M and B (every choice kept before B had its own): B's is M's
      doAssert ["4/21.19.18.20 0.3.2.1 a.r"].choiceFor("4/21.19.18.20", places, back)
      doAssert back == ChosenPolarity(mass: poReversed, baseplate: poReversed), $back
      doAssert choiceText("4/21.19.18.20", [0, 3, 2, 1], back) == "4/21.19.18.20 0.3.2.1 a.r"
      # B's own letter only when it is another, and what is written is read
      for (chosen, text) in {
          ChosenPolarity(baseplate: poReversed): "a.a.r",
          ChosenPolarity(mass: poReversed): "a.r.a",
          ChosenPolarity(gf: poReversed, baseplate: poReversed, judge: joWeighted): "r.a.r.m",
          ChosenPolarity(mass: poAutomatic, baseplate: poReversed): "a.u.r",
          ChosenPolarity(baseplate: poAutomatic): "a.a.u"}:
        let kept = choiceText("4/21.19.18.20", [0, 3, 2, 1], chosen)
        doAssert kept == "4/21.19.18.20 0.3.2.1 " & text, kept
        doAssert [kept].choiceFor("4/21.19.18.20", places, back), kept
        doAssert back == chosen, kept
      for bad in ["", "a", "m", "a.m", "a.a..m", "a.a.x", "a.a.a.a", "a.rr.r", "a.a.m.m"]:
        var layout: string
        doAssert not parseChoice("4/21.19.18.20 0.3.2.1 " & bad, layout, places, back), bad
      # a top typed for "the recorded trace" alone (before tops were kept per file layout)
      # is dropped, not migrated
      doAssert ["200.0 recorded trace"].topsOf.len == 0

    proc setBoxes(p: var AnalysisParams; key: string) =
      p.reactionMassKg = 3600
      p.baseplateMassKg = 1800
      p.harmonics = 7
      p.details = true
      (p.setupOpen, p.setupSet) = (false, true)
      p.qcWindowMs = 250
      p.qc.avgPhaseDeg = 4
      p.qc.peakForcePct = NaN
      p.forceHundredPct = 4000
      p.forceHundredWeighted = 9000
      p.tops = p.tops.withTop(key, 180)

    proc checkBoxes(p: AnalysisParams; key: string; what: string) =
      doAssert p.reactionMassKg == 3600 and p.baseplateMassKg == 1800, what & ": masses"
      doAssert p.harmonics == 7 and p.details and p.setupSet and not p.setupOpen,
        what & ": details, set-up folded"
      doAssert p.qcWindowMs == 250 and p.qc.avgPhaseDeg == 4 and p.qc.peakForcePct.isNaN and
        p.qc.peakDistortionPct == 60, what & ": pass or fail limits"
      doAssert p.forceHundredPct == 4000 and p.forceHundredWeighted == 9000,
        what & ": 100 % force (each signal's own)"
      doAssert p.tops.topOf(key) == 180, what & ": top frequency"

    block the_other_boxes_with_no_project:
      let dir = fx.dir / "config-d"
      createDir(dir)
      var st = started(dir)
      let w = st.open(fx.vibFourSegy())
      var p = st.plots[w].params
      p.setBoxes(st.vibTopKey(st.plots[w]))
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p,
        origin: coWindow)
      doAssert st.settle(not st.plots[w].waiting)
      discard st.shutdown()
      var back = started(dir)
      let v = back.open(fx.vibFourAgainSegy())
      back.plots[v].params.checkBoxes(back.vibTopKey(back.plots[v]), "no project")
      discard back.shutdown()

    block a_full_scale_taken_from_the_sweep_is_kept:
      # "Set from this sweep" puts the sweep's average force over the target's share in the
      # box of the signal judged: a hand change, kept like a typed value, after a restart
      let dir = fx.dir / "config-h"
      createDir(dir)
      var st = started(dir)
      let w = st.open(fx.vibFourSegy())
      var p = st.plots[w].params
      p.targetPct = 60
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p,
        origin: coWindow)
      doAssert st.settle(not st.plots[w].waiting)
      let average = st.plots[w].result.qc.stats.avgForce
      doAssert average > 0, "the sweep has an average force"
      p = st.plots[w].params
      p.forceHundredPct = average / 0.6
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p,
        origin: coWindow)
      doAssert st.settle(not st.plots[w].waiting)
      doAssert abs(st.plots[w].result.qc.stats.avgForcePct - 100) < 1e-6,
        "the average is the target's 100 %: " & $st.plots[w].result.qc.stats.avgForcePct
      discard st.shutdown()
      var back = started(dir)
      let v = back.open(fx.vibFourAgainSegy())
      doAssert abs(back.plots[v].params.forceHundredPct - average / 0.6) < 1e-6 * average and
        back.plots[v].params.targetPct == 60, "the value came back after a restart"
      discard back.shutdown()

    block an_older_single_full_scale_belongs_to_the_signal_judged_then:
      # a file with one value and the masses typed: it was GF (M, B)'s; with no masses: GF's
      let dir = fx.dir / "config-g"
      createDir(dir)
      var st = started(dir)
      let w = st.open(fx.vibFourSegy())
      var p = st.plots[w].params
      (p.reactionMassKg, p.baseplateMassKg, p.forceHundredPct) = (3600.0, 1800.0, 4000.0)
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p,
        origin: coWindow)
      doAssert st.settle(not st.plots[w].waiting)
      discard st.shutdown()
      var text = readFile(dir / "settings.nif")
      text = text.replace("(forceHundredScoped true)", "")
      writeFile(dir / "settings.nif", text)
      let loaded = loadSettings(dir / "settings.nif").settings.plotOptions.vibrator
      doAssert loaded.forceHundredWeighted == 4000 and loaded.forceHundredPct.isNaN,
        $(loaded.forceHundredPct, loaded.forceHundredWeighted)

    block the_other_boxes_in_a_project:
      let dir = fx.dir / "config-e"
      createDir(dir)
      let proj = fx.dir / "job-e"
      var st = started(dir)
      st.apply Command(kind: ckNewProject, projectPath: proj, projectName: "Job")
      doAssert st.settle(st.inProject)
      let w = st.open(fx.vibFourSegy())
      var p = st.plots[w].params
      p.setBoxes(st.vibTopKey(st.plots[w]))
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p,
        origin: coWindow)
      doAssert st.settle(not st.plots[w].waiting)
      doAssert st.project.doc.vibTops.len == 1, $st.project.doc.vibTops
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      discard st.shutdown()
      var back = started(dir)
      back.apply Command(kind: ckOpenProject, projectPath: proj)
      doAssert back.settle(back.inProject)
      let v = back.open(fx.vibFourAgainSegy())
      back.plots[v].params.checkBoxes(back.vibTopKey(back.plots[v]), "project")
      back.apply Command(kind: ckCloseProject)
      discard back.shutdown()
      # the top frequency travels with the project: other settings, the same project
      let other = fx.dir / "config-f"
      createDir(other)
      var fresh = started(other)
      fresh.apply Command(kind: ckOpenProject, projectPath: proj)
      doAssert fresh.settle(fresh.inProject)
      let u = fresh.open(fx.vibFourAgainSegy())
      doAssert fresh.plots[u].params.tops.topOf(fresh.vibTopKey(fresh.plots[u])) == 180,
        "the top frequency is not in the project"
      doAssert fresh.vibTyped(fresh.plots[u]) == 180
      # cleared on the window: gone from the project too
      var q = fresh.plots[u].params
      q.tops = q.tops.withTop(fresh.vibTopKey(fresh.plots[u]), NaN)
      fresh.apply Command(kind: ckPlotDisplay, plot: fresh.plots[u].id, plotParams: q,
        origin: coWindow)
      doAssert fresh.settle(not fresh.plots[u].waiting)
      doAssert fresh.project.doc.vibTops.len == 0, $fresh.project.doc.vibTops
      fresh.apply Command(kind: ckCloseProject)
      discard fresh.shutdown()
  echo "tvibpersist: ok"

when isMainModule:
  main()
