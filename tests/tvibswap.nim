## A vibrator signature's roles chosen by hand (the swap of mass and baseplate, say)
## are remembered per file layout (the record's trace count and its code sequence): in
## the project, and applied to every later
## file of that layout without touching the window again; a different layout is not
## affected. "Roles from the codes" puts the codes' roles back and forgets the choice.
##
## On synthetic files: `vibFourSegy` (codes 21, 19, 18, 20), `vibFourAgainSegy` (the same
## layout), `vibOtherFourSegy` (21, 18, 19, 20) and `vibThirteenSegy`.
##
## - the window says who is who in one line, with the codes' words, and where the roles
##   came from;
## - in a project: swap, close the project, a new app state reopens it, another file of
##   the layout opens with the swapped roles ("remembered for this file layout"); the
##   other layouts keep the codes' roles;
## - "Roles from the codes" forgets it: a later file of the layout has the codes' roles;
## - the swap exchanges the two rows whole: a reversed baseplate is the reversed mass after
##   it, on the same trace, and the next file of the layout opens so;
## - a command from an agent is temporary.
##
## Seen to fail: with the choice kept nowhere (`rememberRoles` not called), the file of the
## same layout opened with the codes' roles ("remembered" not found);
## with every code read as Rev 1's, a Rev 2 trace was listed as "code 29 (optional use)".
## Swapping only traces left the reversal on B. Swapping under Automatic lost B's choice.
## Resetting B on a new record lost its reversal on the second gather.

import std/[assertions, os, strutils]
import viewSEG/core/[analysis, settings, state]
import utils/[fixtures, vibfiles, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); cond))

proc showFile(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  var at = -1
  doAssert st.settle((at = -1; (for i, s in st.sessions: (if s.path == path: at = i)); at >= 0) and
    st.panel(MainPanel).laidOut and st.shownFile(st.findPanel(MainPanel)) == at), path

proc open(st: var AppState; path: string): int =
  ## A vibrator signature opened on the first trace of the file shown.
  st.showFile(path)
  var base = 0
  for s in st.sessions:
    if s.path == path: base = s.base
  st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[base])
  result = st.plots.high
  doAssert st.settle(st.plots[result].result.gen > 0 and not st.plots[result].waiting)

func places(r: VibRoles): (int, int, int, int) =
  (r.reference, r.groundForce, r.mass, r.baseplate)

proc swap(st: var AppState; w: int; origin = coWindow) =
  ## What the button "Swap mass and baseplate" does.
  var p = st.plots[w].params
  p.roles.swapAccelerometers()
  st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p, origin: origin)
  doAssert st.settle(not st.plots[w].waiting)

proc rowsWhole() =
  # Seen to fail: with the traces alone exchanged (`swapAccelerometers` without its last
  # line), "the swap left the reversal on B's row"; with the polarities exchanged under
  # Automatic, "Automatic left the M row".
  var roles = VibRoles(baseplatePolarity: poReversed)
  roles.swapAccelerometers()
  doAssert roles.mass == 3 and roles.massPolarity == poReversed and roles.baseplate == 2 and
    roles.baseplatePolarity == poAsRecorded, "the swap left the reversal on B's row: " & $roles
  roles.swapAccelerometers()
  doAssert roles == VibRoles(baseplatePolarity: poReversed), "two swaps are none: " & $roles
  # Automatic is the pair's: it stays where it is chosen, and B's own polarity waits
  roles = VibRoles(massPolarity: poAutomatic, baseplatePolarity: poReversed)
  doAssert roles.accelerometerPolarities == (poAutomatic, poAutomatic)
  roles.swapAccelerometers()
  doAssert roles.mass == 3 and roles.baseplate == 2 and roles.massPolarity == poAutomatic and
    roles.baseplatePolarity == poReversed, "Automatic left the M row: " & $roles
  roles.massPolarity = poAsRecorded
  doAssert roles.accelerometerPolarities == (poAsRecorded, poReversed),
    "B's own polarity did not come back when Automatic was left"
  # Automatic in B's own field alone is no choice: as recorded, and the swap leaves none on M
  roles = VibRoles(massPolarity: poReversed, baseplatePolarity: poAutomatic)
  doAssert roles.accelerometerPolarities == (poReversed, poAsRecorded)
  roles.swapAccelerometers()
  doAssert roles.accelerometerPolarities == (poAsRecorded, poReversed), $roles

proc main*() =
  rowsWhole()
  withFixtures fx:
    let dir = fx.dir / "config"
    createDir(dir)
    let proj = fx.dir / "job"
    block inAProject:
      var st = initAppState()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      st.apply Command(kind: ckNewProject, projectPath: proj, projectName: "Job")
      doAssert st.settle(st.inProject)
      let w = st.open(fx.vibFourSegy())
      doAssert st.plots[w].params.roles.places == (0, 3, 1, 2), $st.plots[w].params.roles
      doAssert st.plots[w].params.roles.source == rsCodes
      let line = st.vibRolesLine(st.plots[w])
      doAssert line == "Ref: trace 1 (vibrator reference (21)) · Ground force: trace 4 " &
        "(vibrator estimated ground force (20)) · Mass: trace 2 (vibrator baseplate " &
        "(19)) · Baseplate: trace 3 (vibrator reaction mass (18)) — from the trace " &
        "identification codes; the baseplate-coded trace is taken as the reaction mass: " &
        "this layout's two force channels are in that order; Swap changes it", line
      st.swap(w)
      doAssert st.plots[w].params.roles.places == (0, 3, 2, 1)
      doAssert st.plots[w].params.roles.source == rsHand
      doAssert st.vibRolesLine(st.plots[w]).endsWith("chosen by hand")
      st.apply Command(kind: ckClosePlot, plot: st.plots[w].id)
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      discard st.shutdown()

    block reopened:
      var st = initAppState()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      st.apply Command(kind: ckOpenProject, projectPath: proj)
      doAssert st.settle(st.inProject)
      let w = st.open(fx.vibFourAgainSegy())
      let r = st.plots[w].params.roles
      doAssert r.places == (0, 3, 2, 1) and r.source == rsRemembered, $r
      doAssert st.vibRolesLine(st.plots[w]).endsWith("remembered for this file layout")
      st.apply Command(kind: ckClosePlot, plot: st.plots[w].id)
      # another layout, and the thirteen-trace one: the codes' roles, the swap not applied
      let o = st.open(fx.vibOtherFourSegy())
      doAssert st.plots[o].params.roles.places == (0, 3, 1, 2) and
        st.plots[o].params.roles.source == rsCodes, $st.plots[o].params.roles
      # (codes 21, 18, 19, 20: mass is trace 2 and baseplate trace 3 by the codes)
      st.apply Command(kind: ckClosePlot, plot: st.plots[o].id)
      let t = st.open(fx.vibThirteenSegy())
      doAssert st.plots[t].params.roles.places == (0, 3, 2, 1) and
        st.plots[t].params.roles.source == rsCodes, $st.plots[t].params.roles
      doAssert st.plots[t].traces.len == 13, "every trace of the record can be picked"
      doAssert st.vibTraceNames(st.plots[t])[4] == "trace 5 · code 29 (optional use)",
        $st.vibTraceNames(st.plots[t])
      # a Rev 2 file's code 29 has a name
      st.showFile(fx.rev2FieldsSegy())
      let rev2 = st.vibTraceNames(AnalysisWindow(traces: @[st.sessions[^1].base + 1]))
      doAssert rev2[0].endsWith(" · electric field, in-line (29)"), $rev2
      st.apply Command(kind: ckClosePlot, plot: st.plots[t].id)
      # "Roles from the codes" forgets the choice
      let a = st.open(fx.vibFourAgainSegy())
      var p = st.plots[a].params
      p.roles = st.codeRoles(a)
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[a].id, plotParams: p,
        origin: coWindow)
      doAssert st.settle(not st.plots[a].waiting)
      doAssert st.plots[a].params.roles.source == rsCodes and
        st.plots[a].params.roles.places == (0, 3, 1, 2)
      st.apply Command(kind: ckClosePlot, plot: st.plots[a].id)
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      discard st.shutdown()

    block forgotten:
      var st = initAppState()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      st.apply Command(kind: ckOpenProject, projectPath: proj)
      doAssert st.settle(st.inProject)
      let w = st.open(fx.vibFourSegy())
      doAssert st.plots[w].params.roles.source == rsCodes, "the choice was not forgotten"
      st.apply Command(kind: ckCloseProject)
      discard st.shutdown()

    block theSwapTakesThePolarity:
      let dir2 = fx.dir / "config2"
      createDir(dir2)
      var st = initAppState()
      st.keepSettingsIn(dir2, loadSettings(dir2 / "settings.nif"))
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job2", projectName: "Job")
      doAssert st.settle(st.inProject)
      let two = fx.dir / "two.sgy"
      writeFile(two, readFile(fx.vibFourSegy()) & readFile(fx.vibFourAgainSegy()).substr(3600))
      let w = st.open(two)
      var p = st.plots[w].params
      p.roles.baseplatePolarity = poReversed # trace 3, the baseplate by the codes' order
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p,
        origin: coWindow)
      doAssert st.settle(not st.plots[w].waiting)
      doAssert st.vibRoleChoices == @["4/21.19.18.20 0.3.1.2 a.a.r"], $st.vibRoleChoices
      let second = st.sessions[0].base + 4
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
      doAssert st.settle(st.plots[w].traces == @[second, second + 1, second + 2, second + 3] and
        not st.plots[w].waiting), "the window did not follow the next record"
      doAssert st.plots[w].params.roles.baseplatePolarity == poReversed,
        "the next record lost B's reversal"
      st.swap(w)
      let r = st.plots[w].params.roles
      doAssert r.places == (0, 3, 2, 1) and r.massPolarity == poReversed and
        r.baseplatePolarity == poAsRecorded, "trace 3 lost its reversal at the swap: " & $r
      doAssert st.vibRoleChoices == @["4/21.19.18.20 0.3.2.1 a.r.a"], $st.vibRoleChoices
      let next = st.open(fx.vibFourAgainSegy())
      let n = st.plots[next].params.roles
      doAssert n.places == (0, 3, 2, 1) and n.massPolarity == poReversed and
        n.baseplatePolarity == poAsRecorded and n.source == rsRemembered, $n
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      discard st.shutdown()

    block anAgentsChoiceIsNotKept:
      let dir3 = fx.dir / "config3"
      createDir(dir3)
      var st = initAppState()
      st.keepSettingsIn(dir3, loadSettings(dir3 / "settings.nif"))
      st.apply Command(kind: ckOpenProject, projectPath: proj)
      doAssert st.settle(st.inProject)
      let w = st.open(fx.vibFourSegy())
      st.swap(w, coAgent)
      doAssert st.plots[w].params.roles.source == rsHand # for this run
      doAssert st.project.doc.vibRoles.len == 0, "an agent's choice was saved"
      discard st.shutdown()
  echo "tvibswap: ok"

when isMainModule:
  main()
