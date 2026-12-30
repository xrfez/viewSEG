## The Vibrator window on a vibrator controller's signature file (a `.dat` or a `.vib`), headless,
## on made-up sweeps whose ground force is opposite to, or in phase with, the reference:
##
## - the ground force against the reference is reported in words ("opposite", mean phase near
##   180 degrees; "in phase"; "unclear" for a weak or absent drive) and the data is unchanged;
## - the explicit choice "Reverse the ground force for the analysis" is remembered for the file
##   layout in the project, is said in the roles line
##   and the polarity line, and "As recorded" takes it back; Automatic is not honoured;
## - a `.vib` judged on set A takes traces 5 to 7 of its record, and the choice is the
##   window's own: the next window and the remembered roles do not hold it;
## - the user's force scale (a `.dat`: counts per lbf; a `.vib`: the accelerometer constant)
##   turns the ground force into newtons for the display and the verdict, as the library's
##   `scaleOf` gives it for a `.vib`; the 100 % force comes from the controller's target force
##   (`.dat`) or the header's hold-down weight (`.vib`) when none is typed;
## - the controller's QC numbers are beside this window's (a `.vib`'s from its pair);
## - the header's weights and sensitivities of a `.vib`, and per vibrator across a folder, where
##   a vibrator whose weights differ is a finding in words and nothing is rescaled;
## - the four field recordings in samples/vib/field open as SEG-Y: roles from the codes and a
##   polarity line in words (the words are checked, not numbers).
##
## Seen to fail, each with the behaviour off: the ground force's phase not turned back by half a
## turn when reversed (`reversedAsRecorded` found "in phase as recorded"); the report always
## "opposite" (`inPhase`); Automatic let through in `showPlot` (`automatic` found the polarity
## changed); set A's traces not taken (`setA`); the force scale ignored (`scale`); the hold-down
## weight not used for 100 % (`hundred`); the controller's rows left out (`controller`); no weak
## limit on the phase consistency (`weak` found the noise sweep not unclear); the weights grouped
## by file instead of by vibrator (`fleet`).
## Also seen to fail: Reset options keeping the typed drive level and 100 % force
## (`resetKeepsNothing`); a signature window opening with the built-in 100 as if typed (`hundred`);
## its drive level remembered for the kind (`driveLevelNotTyped`); a window followed from a SEG-Y
## file keeping the SEG-Y drive level (the same test); a unit outside the four let through
## (`wrongUnit`); any unit converted to newtons, not only the file's own (`wrongUnit`,
## `followKinds`); pound-counts applied on the other accelerometer set, or the set not stamped
## when typed (`setSwitch`); the file's hold-down taking the place of a typed force not applied
## (`setSwitch`); the sets of weights listed only for two vibrators, and no sensitivity sets
## (`fleetCases`).
## With the profile note reset left out of project cleanup, the pending note and its
## comparison baseline survived the close or switch.
## Not mutated: that an agent's polarity is never saved (it is the existing `keeps` rule); the
## words of the three kinds of polarity beyond "opposite", "in phase" and "unclear".
## Averaging only the first phase changed the mean. The vector sum used to give cancelling
## phases a direction, and counting an infinite phase let seven points meet the minimum.
## Without the reset on opening a signature file, B kept a reversal. Explicit trace places
## also let a reversal through when only code-based opening reset the polarities.
## With scale changes handled only by Settings, a busy file kept its old numbers after
## release, including after typing a force and freezing the other window. Closing the new
## file before its answer arrived also left the previous sweep at its old scale.
## Without the scale comparison even the first window never settled. Ignoring an outstanding
## request asked twice. Dropping the force owner or plot checks asked an envelope or a window
## without numbers. Looking up a closed file without checking its index used -1.

import std/[assertions, importutils, json, math, monotimes, options, os, random, sequtils,
  strutils, times]
from processSEG/vibroseis/sweeptrack import wrapDeg
import parseSEG
import parseSSDAT
import parseSSVIB
import viewSEG/core/[analysis, appstate, openchoice, persist, plotoptions, settings, sigjudge,
  signatures, state, units, vendormaps, vibprofile, watch]
from viewSEG/core/state {.all.} import folderWatch, mailbox
import viewSEG/remote/tools
import utils/[fixtures, sigfiles, waiting]

var scaleGate, nextScaleGate: Gate

proc settleIt(st: var AppState; w: int): bool =
  st.settle(st.plots[w].result.gen > 0 and not st.plots[w].waiting and
    (st.plots[w].result.plots.len > 0 or st.plots[w].result.problem.len > 0))

proc started(dir: string): AppState =
  result = initAppState()
  result.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))

proc shown(st: var AppState; path: string): int =
  ## Opens `path` in the main panel; the index of its session.
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  var at = -1
  doAssert st.settle((at = -1; (for i, s in st.sessions: (if s.path == path: at = i)); at >= 0) and
    st.panel(MainPanel).laidOut and st.shownFile(st.findPanel(MainPanel)) == at), path
  at

proc window(st: var AppState; path: string; params = AnalysisParams()): int =
  ## Opens `path` and a Vibrator window on its first trace; the window's index.
  let i = st.shown(path)
  st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
    plotTraces: @[st.sessions[i].base], plotParams: params)
  result = st.plots.high
  doAssert st.settleIt(result), st.plots[result].result.problem
  doAssert st.plots[result].result.problem.len == 0, st.plots[result].result.problem

proc change(st: var AppState; w: int; p: AnalysisParams; origin = coWindow) =
  let before = st.plots[w].result.gen
  st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p, origin: origin)
  doAssert st.settle(st.plots[w].result.gen > before and not st.plots[w].waiting and
    (st.plots[w].result.plots.len > 0 or st.plots[w].result.problem.len > 0)),
    "the window was not worked out again"

proc setScale(st: var AppState; dat, vib: float64; origin = coWindow) =
  var s = st.settings
  s.forceScale = ForceScale(datCountsPerLbf: dat, vibAccMvPerCount: vib)
  st.apply Command(kind: ckSettings, settings: s, origin: origin)

proc holdScaleFile(st: var AppState; path: string): JobId =
  scaleGate.close()
  result = st.jobs.submit(JobSpec(title: "Hold the signature file", lane: jlBackground,
    exclusive: @[path]), proc(ctx: JobContext) {.gcsafe.} = scaleGate.waitAt(ctx))
  # A new source releases the Seismic reader's hold while the signature stays open.
  var filter = st.panel(MainPanel).layers[0].filter
  filter.templateOnly = not filter.templateOnly
  st.apply Command(kind: ckFilter, panel: MainPanel, filter: filter)
  doAssert waitUntil(st.jobs.info(result).get.state == jsRunning), "the file was not busy"

proc finishScaleJob(st: AppState; job: JobId; gate: var Gate) =
  gate.open()
  doAssert waitUntil(st.jobs.info(job).get.state == jsDone), "the exclusive job did not end"

proc freezePlot(st: var AppState; w: int; frozen: bool) =
  st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: st.plots[w].params,
    plotFrozen: frozen)

proc reopenFile(st: var AppState; path: string) =
  st.apply Command(kind: ckReopen, reopenPath: path, openChoice: OpenChoice())

func cell(r: AnalysisResult; signal, column: string): string =
  ## The table's cell of the row of `signal` under `column`.
  var at = -1
  for i, c in r.table[0]:
    if c == column: at = i
  for row in r.table[1 .. ^1]:
    if row[0] == signal and at >= 0: return row[at]
  doAssert false, signal & " / " & column & " is not in the table"

const NoWords = ["real", "true", "measured", "simulated"]

proc plainWords(text: string) =
  ## The user's rule: no ground force or accelerometer set is called real, true, measured or
  ## simulated.
  for w in text.toLowerAscii.split({' ', '\n', '\t', ',', '.', ';', ':', '(', ')'}):
    for bad in NoWords:
      doAssert w != bad, "\"" & bad & "\" in: " & text

proc sweepOf(sign, gain: float64): SynthVib =
  ## A `.vib` whose accelerations are the reference times `sign` times `gain` (set B twice set
  ## A's, so the two sets differ): the ground force is the weights times them, in phase when
  ## `sign` is 1 and opposite when it is -1. A zero `sign` has no drive.
  result = SynthVib()
  result.header.sensitivity1 = 20.0
  result.header.sensitivity2 = 25.0
  let ref0 = synthRef(result)
  result.data[vcReference] = ref0
  for c in [vcBaseplateA, vcMassA]:
    result.data[c] = newSeq[int16](ref0.len)
    for i, v in ref0: result.data[c][i] = int16(round(sign * gain * float64(v)))
  for c in [vcBaseplateB, vcMassB]:
    result.data[c] = newSeq[int16](ref0.len)
    for i, v in ref0: result.data[c][i] = int16(round(2 * sign * gain * float64(v)))

proc datOf(sign: float64; more = SynthDat(samples: 12000)): SynthDat =
  ## A `.dat` whose force channels are the reference times `sign` (a sweep).
  result = more
  let ref0 = parseDat(synthDat(SynthDat(samples: more.samples))).data[dcReference]
  result.data[dcReference] = ref0
  for (c, k) in [(dcMass, 0.25), (dcBaseplate, 0.125)]:
    result.data[c] = newSeq[int32](ref0.len)
    for i, v in ref0: result.data[c][i] = int32(round(sign * k * float64(v)))

proc main*() =
  block phaseStatistics:
    var rng = initRand(4096)
    for n in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 1000]:
      for centre in [0, 90, 180]:
        var phases = newSeq[float64](n)
        for p in phases.mitems: p = float64(centre + rng.rand(-15..15))
        if n == 9: phases[1] = NaN
        var (sx, sy, count) = (0.0, 0.0, 0)
        for p in phases:
          if not p.isNaN:
            sx += cos(degToRad(p))
            sy += sin(degToRad(p))
            inc count
        for reversed in [false, true]:
          let r = polarityOf(phases, reversed, false, SignatureAsk())
          if count < 8:
            doAssert r.kind == pkUnclear and "no part of the sweep" in r.line
            doAssert r.meanPhaseDeg == 0 and r.consistency == 0
          else:
            var mean = radToDeg(arctan2(sy, sx))
            if reversed: mean += 180
            let expected = wrapDeg(mean)
            let length = sqrt(sx * sx + sy * sy) / float64(count)
            doAssert abs(r.meanPhaseDeg - expected) < 1e-10, "wrong mean phase"
            doAssert abs(r.consistency - length) < 1e-12, "wrong phase consistency"
            let kind = if length < 0.5: pkUnclear
                       elif abs(expected) <= 45: pkInPhase
                       elif abs(expected) >= 135: pkOpposite
                       else: pkOther
            doAssert r.kind == kind, r.line

  block cancellingPhases:
    let phases = [0.0, 180, 0, 180, 0, 180, 0, 180]
    for reversed in [false, true]:
      let r = polarityOf(phases, reversed, true, SignatureAsk())
      doAssert r.meanPhaseDeg.isNaN, "cancelling phases have no direction " & $r
      doAssert r.kind == pkUnclear and r.consistency < 1e-12
      doAssert "weakly" in r.line and "nan" notin r.line.toLowerAscii, r.line

  block infinitePhases:
    for infinite in [Inf, -Inf]:
      var phases = newSeqWith(7, 10.0)
      phases.add infinite
      let short = polarityOf(phases, false, false, SignatureAsk())
      doAssert short.kind == pkUnclear and "no part of the sweep" in short.line,
        "infinite phase counted toward minimum"
      phases.add 10.0
      let full = polarityOf(phases, false, false, SignatureAsk())
      doAssert full == polarityOf(newSeqWith(8, 10.0), false, false, SignatureAsk())

  block oppositeVib:
    block:
      withFixtures fx:
        var st = initAppState()
        let path = vibFile(fx.dir, "0007.VIB", sweepOf(-1, 0.3))
        let w = st.window(path)
        let r = st.plots[w].result
        doAssert r.polarity.kind == pkOpposite and abs(r.polarity.meanPhaseDeg) > 160,
          r.polarity.line & " " & $r.polarity.meanPhaseDeg
        doAssert r.polarity.line.startsWith("Ground force against the reference: opposite (mean phase "),
          r.polarity.line
        doAssert "°)" in r.polarity.line and r.polarity.consistency > 0.9
        doAssert "mean phase -" notin r.polarity.line and "\u2212" notin r.polarity.line,
          "an opposite ground force is told by its size: " & r.polarity.line
        doAssert st.plots[w].params.roles.groundForcePolarity == poAsRecorded
        doAssert r.cell("GF", "Polarity") == "as recorded"
        # the data is unchanged: trace 4 is the library's ground force of set B, sign as recorded
        let shot = parseVib(cast[seq[byte]](readFile(path)))
        let gf = groundForce(shot, vsB)
        let s = st.sessions[0]
        let x = s.filePtr[].readTraces(3 .. 3)
        for i in countup(0, gf.len - 1, 97):
          doAssert x[0, i] == gf[i], "sample " & $i
        plainWords(r.polarity.line)
        st.shutdown()

  block oppositeDat:
    block:
      withFixtures fx:
        var st = initAppState()
        let path = datFile(fx.dir, "a.dat", datOf(-1))
        let w = st.window(path)
        let r = st.plots[w].result
        doAssert r.polarity.kind == pkOpposite and abs(r.polarity.meanPhaseDeg) > 160,
          r.polarity.line
        doAssert st.plots[w].params.roles.groundForcePolarity == poAsRecorded
        var asked = st.plots[w].params
        asked.roles.baseplatePolarity = poReversed
        let explicit = st.window(path, asked)
        doAssert st.plots[explicit].params.roles.baseplatePolarity == poAsRecorded,
          "explicit trace places reversed B on a signature file"
        st.shutdown()

  block inPhase:
    block:
      withFixtures fx:
        var st = initAppState()
        let w = st.window(vibFile(fx.dir, "0007.VIB", sweepOf(1, 0.3)))
        let r = st.plots[w].result
        doAssert r.polarity.kind == pkInPhase and abs(r.polarity.meanPhaseDeg) < 20, r.polarity.line
        doAssert r.polarity.line.startsWith("Ground force against the reference: in phase ("),
          r.polarity.line
        let d = st.window(datFile(fx.dir, "a.dat", datOf(1)))
        doAssert st.plots[d].result.polarity.kind == pkInPhase, st.plots[d].result.polarity.line
        st.shutdown()

  block weak:
    block:
      withFixtures fx:
        var st = initAppState()
        # no drive at all, and a drive that is noise: unclear, never "opposite"
        let w = st.window(vibFile(fx.dir, "0007.VIB", sweepOf(0, 0.3)))
        let r = st.plots[w].result
        doAssert r.polarity.kind == pkUnclear and "unclear" in r.polarity.line, r.polarity.line
        plainWords(r.polarity.line)
        var noisy = sweepOf(1, 0.3)
        var seed = 12345'u32
        for c in [vcBaseplateA, vcMassA, vcBaseplateB, vcMassB]:
          for i in 0 ..< noisy.data[c].len:
            seed = seed * 1664525'u32 + 1013904223'u32
            noisy.data[c][i] = int16(int(seed shr 16) mod 2001 - 1000)
        let n = st.window(vibFile(fx.dir, "0008.VIB", noisy))
        doAssert st.plots[n].result.polarity.kind == pkUnclear and
          "follows the reference weakly" in st.plots[n].result.polarity.line,
          st.plots[n].result.polarity.line
        st.shutdown()

  block reversedAsRecorded:
    block:
      withFixtures fx:
        let dir = fx.dir / "config"
        createDir(dir)
        var st = started(dir)
        let asked = VibRoles(massPolarity: poAutomatic, baseplatePolarity: poReversed)
        let w = st.window(vibFile(fx.dir, "0007.VIB", sweepOf(-1, 0.3)),
          AnalysisParams(roles: asked))
        var p = st.plots[w].params
        doAssert p.roles.massPolarity == poAsRecorded and p.roles.baseplatePolarity == poAsRecorded,
          "a signature window opened with a polarity for M or B"
        p.roles.groundForcePolarity = poReversed
        (p.roles.massPolarity, p.roles.baseplatePolarity) = (poAutomatic, poReversed)
        st.change(w, p)
        # (a signature file's M and B have no polarity of their own: its force is GF's)
        doAssert st.plots[w].params.roles.massPolarity == poAsRecorded and
          st.plots[w].params.roles.baseplatePolarity == poAsRecorded,
          "a signature window kept a polarity for M or B"
        let r = st.plots[w].result
        # the phase is told as recorded (still opposite), and the choice is said
        doAssert r.polarity.kind == pkOpposite and abs(r.polarity.meanPhaseDeg) > 160,
          r.polarity.line
        doAssert r.polarity.reversed and
          "reversed for the analysis, as you chose" in r.polarity.line, r.polarity.line
        doAssert r.cell("GF", "Polarity") == "reversed"
        doAssert r.cell("GF", "Mean |phase| (°)").parseFloat < 20,
          "the analysis did not turn the ground force over"
        let roles = st.vibRolesLine(st.plots[w], long = true)
        doAssert "GF reversed for the analysis: your choice" in roles, roles
        # a later window of that layout opens with it
        let v = st.window(vibFile(fx.dir, "0008.VIB", sweepOf(-1, 0.3)))
        doAssert st.plots[v].params.roles.groundForcePolarity == poReversed
        doAssert "GF reversed for the analysis: your choice" in
          st.vibRolesLine(st.plots[v], long = true)
        # "As recorded" takes it back, and the memory with it
        var q = st.plots[v].params
        q.roles.groundForcePolarity = poAsRecorded
        st.change(v, q)
        doAssert not st.plots[v].result.polarity.reversed
        doAssert "reversed" notin st.plots[v].result.polarity.line
        doAssert "GF reversed" notin st.vibRolesLine(st.plots[v], long = true)
        discard st.shutdown()
        var back = started(dir)
        let u = back.window(vibFile(fx.dir, "0009.VIB", sweepOf(-1, 0.3)))
        doAssert back.plots[u].params.roles.groundForcePolarity == poAsRecorded
        discard back.shutdown()

  block remembered:
    # in the project after a restart
    block:
      withFixtures fx:
        let dir = fx.dir / "config-a"
        createDir(dir)
        let proj = fx.dir / "job"
        var st = started(dir)
        st.apply Command(kind: ckNewProject, projectPath: proj, projectName: "Job")
        doAssert st.settle(st.inProject)
        let w = st.window(datFile(fx.dir, "a.dat", datOf(-1)))
        var p = st.plots[w].params
        p.roles.groundForcePolarity = poReversed
        st.change(w, p)
        doAssert st.project.doc.vibRoles.len == 1, $st.project.doc.vibRoles
        st.apply Command(kind: ckCloseProject)
        doAssert st.settle(not st.inProject)
        discard st.shutdown()
        var back = started(dir)
        back.apply Command(kind: ckOpenProject, projectPath: proj)
        doAssert back.settle(back.inProject)
        let v = back.window(datFile(fx.dir, "b.dat", datOf(-1)))
        doAssert back.plots[v].params.roles.groundForcePolarity == poReversed,
          "the polarity did not come back in the project"
        back.apply Command(kind: ckCloseProject)
        discard back.shutdown()
        # a polarity an agent sets is for the run: nothing is kept
        let dir2 = fx.dir / "config-b"
        createDir(dir2)
        var agent = started(dir2)
        agent.apply Command(kind: ckNewProject, projectPath: fx.dir / "temporary")
        doAssert agent.settle(agent.inProject)
        let a = agent.window(datFile(fx.dir, "c.dat", datOf(-1)))
        var q = agent.plots[a].params
        q.roles.groundForcePolarity = poReversed
        agent.change(a, q, coAgent)
        doAssert agent.plots[a].params.roles.groundForcePolarity == poReversed
        doAssert agent.project.doc.vibRoles.len == 0, "an agent's polarity was kept"
        discard agent.shutdown()

  block project_profile_note:
    privateAccess(AppState)
    for close in [true, false]:
      withFixtures fx:
        var st = started(fx.dir)
        defer: discard st.shutdown()
        let first = fx.dir / "first"
        let second = fx.dir / "second"
        # Create the switch target before queuing a note in the first project.
        st.apply Command(kind: ckNewProject, projectPath: second, projectName: "Second")
        doAssert st.settle(st.project.dir == second)
        st.apply Command(kind: ckNewProject, projectPath: first, projectName: "First")
        doAssert st.settle(st.project.dir == first)
        let w = st.window(datFile(fx.dir, "a.dat", datOf(-1)))
        var p = st.plots[w].params
        p.targetPct = 70
        st.change(w, p)
        st.persist(getMonoTime() + initDuration(seconds = 10))
        p = st.plots[w].params
        p.targetPct = 80
        st.change(w, p)
        doAssert st.profileNoteAt != MonoTime(), "the profile edit did not queue a note"
        doAssert st.profileNoteBase.targetPct == 70, "the profile note has no baseline"
        let transition = if close: "closing" else: "switching"
        if close: st.apply Command(kind: ckCloseProject)
        else: st.apply Command(kind: ckOpenProject, projectPath: second)
        doAssert st.settle(st.project.dir == (if close: "" else: second))
        doAssert st.profileNoteAt == MonoTime(), transition & " left a profile note pending"
        doAssert st.profileNoteBase == VibQcProfile(), transition & " kept the profile baseline"

  block automatic:
    block:
      withFixtures fx:
        var st = initAppState()
        let w = st.window(datFile(fx.dir, "a.dat", datOf(-1)))
        var p = st.plots[w].params
        p.roles.groundForcePolarity = poAutomatic
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p)
        doAssert st.settle(not st.plots[w].waiting)
        doAssert st.plots[w].params.roles.groundForcePolarity == poAsRecorded,
          "Automatic was honoured for a signature file"
        doAssert not st.plots[w].result.polarity.reversed
        var found = false
        for e in st.log:
          if "Automatic polarity is not offered" in e.text: found = true
        doAssert found, "the refusal was not said"
        st.shutdown()

  block setA:
    block:
      withFixtures fx:
        let dir = fx.dir / "config"
        createDir(dir)
        var st = started(dir)
        let path = vibFile(fx.dir, "0007.VIB", sweepOf(-1, 0.3))
        let w = st.window(path)
        doAssert st.plots[w].traces.len == 4 and st.plots[w].params.accelSet == asB
        let peakB = st.plots[w].result.cell("GF", "Max peak").parseFloat
        let before = st.vibRoleChoices
        var p = st.plots[w].params
        p.accelSet = asA
        st.change(w, p)
        let base = st.sessions[0].base
        doAssert st.plots[w].params.accelSet == asA
        doAssert st.plots[w].traces == @[base, base + 4, base + 5, base + 6], $st.plots[w].traces
        let r = st.plots[w].result
        doAssert "set A" in r.cell("GF", "Trace") and "set A" in r.cell("M", "Trace") and
          "set A" in r.cell("B", "Trace"), $r.table
        doAssert "set B" notin r.cell("GF", "Trace")
        doAssert r.polarity.kind == pkOpposite
        let peakA = r.cell("GF", "Max peak").parseFloat
        doAssert abs(peakB / peakA - 2.0) < 0.05, "set A is half set B here: " & $(peakA, peakB)
        doAssert "accelerometer set A, by your choice" in st.vibRolesLine(st.plots[w], long = true)
        doAssert "following" notin r.controllerNote
        # The set stays out of the remembered roles and the next window.
        doAssert st.vibRoleChoices == before, $st.vibRoleChoices
        let v = st.window(path)
        doAssert st.plots[v].params.accelSet == asB and st.plots[v].traces.len == 4 and
          st.plots[v].traces[1] == base + 1, $st.plots[v].traces
        # back to set B
        var q = st.plots[w].params
        q.accelSet = asB
        st.change(w, q)
        doAssert st.plots[w].traces == @[base, base + 1, base + 2, base + 3]
        doAssert abs(st.plots[w].result.cell("GF", "Max peak").parseFloat - peakB) < 1e-6 * peakB
        discard st.shutdown()

  block scale:
    block:
      withFixtures fx:
        var st = initAppState()
        # a .dat: 8 counts per lbf
        let w = st.window(datFile(fx.dir, "a.dat", datOf(1)))
        doAssert st.plots[w].result.forceUnits.len > 0
        let counts = st.plots[w].result.cell("GF", "Max peak").parseFloat
        let unitBefore = st.plots[w].result.forceUnits[1]
        doAssert unitBefore == "counts", unitBefore
        st.setScale(8.0, NaN)
        doAssert st.settle(st.plots[w].result.forceUnits[1] == "N" and not st.plots[w].waiting)
        let r = st.plots[w].result
        let lbf = shownTable(r.table, r.forceUnits, usImperial)
        var at = -1
        for i, c in lbf[0]: (if c.startsWith("Max peak"): at = i)
        var got = NaN
        for row in lbf[1 .. ^1]:
          if row[0] == "GF": got = row[at].split(' ')[0].parseFloat
        doAssert abs(got - counts / 8) < 0.002 * (counts / 8) + 0.001,
          "the force does not read in lbf: " & $(got, counts / 8)
        doAssert "8 counts per lbf" in r.scaleWords and "8 counts per lbf" in r.note
        # the samples stay raw counts
        let raw = parseDat(cast[seq[byte]](readFile(fx.dir / "a.dat")))
        let x = st.sessions[0].filePtr[].readTraces(0 .. 0)
        doAssert x[0, 100] == float32(raw.data[dcReference][100])
        plainWords(r.scaleWords)
        st.shutdown()
    block:
      withFixtures fx:
        # a .vib: the accelerometer constant, with the header's sensitivity of the set judged
        var st = initAppState()
        let path = vibFile(fx.dir, "0007.VIB", sweepOf(1, 0.3))
        let w = st.window(path)
        let pounds = st.plots[w].result.cell("GF", "Max peak").parseFloat
        doAssert st.plots[w].result.forceUnits[1] == "pound-counts", st.plots[w].result.forceUnits[1]
        st.setScale(NaN, 12.5)
        doAssert st.settle(st.plots[w].result.forceUnits[1] == "N" and not st.plots[w].waiting)
        let shot = parseVib(cast[seq[byte]](readFile(path)))
        let k = VibScale(accMvPerCount: 12.5)
        let factorB = scaleOf(shot, vcBaseplateB, k, force = false) # (set B: the second sensitivity)
        let scaledB = st.plots[w].result.cell("GF", "Max peak").parseFloat
        doAssert abs(scaledB / pounds - factorB * NPerLbf) < 1e-4 * factorB * NPerLbf,
          $(scaledB / pounds, factorB * NPerLbf)
        # set A takes the first sensitivity
        var p = st.plots[w].params
        p.accelSet = asA
        st.change(w, p)
        let factorA = scaleOf(shot, vcBaseplateA, k, force = false)
        doAssert factorA != factorB
        let ratio = st.plots[w].result.cell("GF", "Max peak").parseFloat / (scaledB / 2.0)
        doAssert abs(ratio - factorA / factorB) < 0.05 * factorA / factorB, $(ratio, factorA / factorB)
        st.shutdown()

  block scaleAfterBusyFile:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      defer: scaleGate.open()
      let path = datFile(fx.dir, "busy.dat", datOf(1))
      let w = st.window(path)
      let asks = st.plots[w].asks
      let counts = st.plots[w].result.cell("GF", "Max peak").parseFloat
      let job = st.holdScaleFile(path)
      st.setScale(8, NaN)
      doAssert st.plots[w].asks == asks and st.plots[w].result.forceUnits[1] == "counts",
        "the old force should stay visible while its file is busy"
      doAssert st.scaleBehind(w), "the busy window did not report the old scale"
      st.finishScaleJob(job, scaleGate)
      discard st.drainInbox()
      doAssert st.plots[w].asks == asks + 1, "the window did not ask when the file became free"
      st.setScale(8, NaN)
      doAssert st.plots[w].asks == asks + 1, "a second request overtook the first"
      doAssert st.settleIt(w) and "8 counts per lbf" in st.plots[w].result.scaleWords,
        "the force was not worked out with the new scale"
      doAssert st.plots[w].result.gfToN == NPerLbf / 8 and not st.scaleBehind(w)
      let newtons = st.plots[w].result.cell("GF", "Max peak").parseFloat
      doAssert abs(newtons / (counts * NPerLbf / 8) - 1) < 0.002
      st.setScale(8, NaN)
      doAssert st.plots[w].asks == asks + 1, "the unchanged scale asked again"

      let resetJob = st.holdScaleFile(path)
      st.apply Command(kind: ckResetSettings)
      doAssert not st.plots[w].waiting and st.plots[w].asks == asks + 1,
        "reset asked while the file was busy"
      st.finishScaleJob(resetJob, scaleGate)
      discard st.drainInbox()
      doAssert st.plots[w].asks == asks + 2, "reset did not ask when the file became free"
      doAssert st.settleIt(w) and st.plots[w].result.forceUnits[1] == "counts",
        "the reset scale was not applied"

      let saved = fx.dir / "scale.nif"
      var settings = st.settings
      settings.forceScale.datCountsPerLbf = 16
      writeFile(saved, settingsDocument(settings))
      let importJob = st.holdScaleFile(path)
      st.apply Command(kind: ckImportSettings, docPath: saved)
      doAssert st.settle(st.settings.forceScale.datCountsPerLbf == 16)
      doAssert not st.plots[w].waiting and st.plots[w].asks == asks + 2,
        "import asked while the file was busy"
      st.finishScaleJob(importJob, scaleGate)
      discard st.drainInbox()
      doAssert st.plots[w].asks == asks + 3, "import did not ask when the file became free"
      doAssert st.settleIt(w) and "16 counts per lbf" in st.plots[w].result.scaleWords

  block scaleFreeSettings:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      let w = st.window(datFile(fx.dir, "free.dat", datOf(1)))
      st.setScale(8, NaN)
      doAssert st.settleIt(w)
      let saved = fx.dir / "scale.nif"
      writeFile(saved, settingsDocument(st.settings))
      st.apply Command(kind: ckResetSettings)
      doAssert st.settleIt(w) and st.plots[w].result.forceUnits[1] == "counts", "reset missed"
      st.apply Command(kind: ckImportSettings, docPath: saved)
      doAssert st.settle(st.settings.forceScale.datCountsPerLbf == 8)
      doAssert st.settleIt(w) and "8 counts per lbf" in st.plots[w].result.scaleWords,
        "import missed"

  block scaleAcrossTwoJobs:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      defer:
        scaleGate.open()
        nextScaleGate.open()
      let path = datFile(fx.dir, "twice.dat", datOf(1))
      st.setScale(8, NaN)
      let w = st.window(path)
      let other = st.window(path)
      let asks = [st.plots[w].asks, st.plots[other].asks]
      let job = st.holdScaleFile(path)
      nextScaleGate.close()
      let next = st.jobs.submit(JobSpec(title: "Hold the signature again", lane: jlBackground,
        exclusive: @[path]), proc(ctx: JobContext) {.gcsafe.} = nextScaleGate.waitAt(ctx))
      st.setScale(16, NaN, coAgent)
      doAssert st.settings.forceScale.datCountsPerLbf == 16 and
        st.keptSettings.forceScale.datCountsPerLbf == 8
      doAssert not (st.plots[w].waiting or st.plots[other].waiting),
        "a busy file started a wait"
      st.finishScaleJob(job, scaleGate)
      doAssert waitUntil(st.jobs.info(next).get.state == jsRunning), "the second job did not run"
      discard st.drainInbox()
      st.setScale(8, NaN)
      doAssert [st.plots[w].asks, st.plots[other].asks] == asks and
        not (st.plots[w].waiting or st.plots[other].waiting), "changing back started a wait"
      doAssert not (st.scaleBehind(w) or st.scaleBehind(other)), "changing back left a scale due"
      st.setScale(16, NaN, coAgent)
      st.finishScaleJob(next, nextScaleGate)
      discard st.drainInbox()
      for i, k in [w, other]:
        doAssert st.plots[k].asks == asks[i] + 1, "each window must ask once when both jobs end"
        doAssert st.settleIt(k) and "16 counts per lbf" in st.plots[k].result.scaleWords,
          "the scale set while waiting was not used"

  block scaleWhileWindowsChange:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      defer: scaleGate.open()
      let path = datFile(fx.dir, "first.dat", datOf(1))
      let other = datFile(fx.dir, "second.dat", datOf(-1))
      let w = st.window(path)
      let frozen = st.window(path)
      let closing = st.window(path)
      let closedId = st.plots[closing].id
      let job = st.holdScaleFile(path)
      st.setScale(8, NaN)
      let pick = st.plots[frozen].result.pick
      let frozenAsks = st.plots[frozen].asks
      st.apply Command(kind: ckClosePlot, plot: closedId)
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[frozen].id,
        plotParams: st.plots[frozen].params, plotFrozen: true)
      discard st.shown(other)
      doAssert st.settle(st.plots[w].result.pick.path == other and not st.plots[w].waiting)
      doAssert not st.plots[frozen].waiting and st.plots[frozen].asks == frozenAsks,
        "freezing started a wait on a busy file"
      let followedAsks = st.plots[w].asks
      st.finishScaleJob(job, scaleGate)
      discard st.drainInbox()
      doAssert st.findPlot(closedId) < 0 and st.plots[w].asks == followedAsks,
        "completion of the old file asked a closed or switched window again"
      doAssert st.plots[frozen].asks == frozenAsks + 1, "the frozen window did not ask again"
      doAssert st.settleIt(frozen) and st.plots[frozen].result.pick.traces == pick.traces and
        st.plots[frozen].result.pick.path == path and
        "8 counts per lbf" in st.plots[frozen].result.scaleWords

      scaleGate.close()
      let closeJob = st.jobs.submit(JobSpec(title: "Hold the frozen file", lane: jlBackground,
        exclusive: @[path]), proc(ctx: JobContext) {.gcsafe.} = scaleGate.waitAt(ctx))
      doAssert waitUntil(st.jobs.info(closeJob).get.state == jsRunning)
      st.setScale(16, NaN)
      doAssert not st.plots[frozen].waiting
      let file = st.sessions[st.findTrace(pick.traces[0])].id
      st.apply Command(kind: ckClose, file: file)
      scaleGate.open()
      doAssert st.settle(st.findSession(file) < 0 and not st.jobBusy())
      doAssert not st.plots[frozen].waiting and st.plots[frozen].asks == frozenAsks + 1 and
        "8 counts per lbf" in st.plots[frozen].result.scaleWords,
        "closing the file must keep the last answer and clear the wait"

  block scaleFreezeOnClosedAnswer:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      defer: scaleGate.open()
      let path = datFile(fx.dir, "next.dat", datOf(1))
      let previous = datFile(fx.dir, "previous.dat", datOf(-1))
      let keeper = st.window(path)
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[keeper].id,
        plotParams: st.plots[keeper].params, plotFrozen: true)
      let w = st.window(previous)
      let oldFile = st.sessions[st.findTrace(st.plots[w].traces[0])].id
      # Switch to an already open file without taking in its analysis answer.
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.plots[w].path == path and st.plots[w].result.pick.path == previous
      doAssert st.findSession(oldFile) < 0, "the previous file should close after the switch"
      let job = st.holdScaleFile(path)
      let asks = st.plots[w].asks
      st.setScale(8, NaN)
      st.freezePlot(w, true)
      doAssert st.plots[w].result.pick.path == previous and st.plots[w].asks == asks,
        "freeze asked for the closed file"
      st.finishScaleJob(job, scaleGate)
      doAssert st.settleIt(w) and st.plots[w].result.pick.path == path and
        "8 counts per lbf" in st.plots[w].result.scaleWords,
        "the open file's answer stayed at the old scale"

  block scaleOverReopen:
    # `held`: the refresh waits for a busy file as the file is swapped; else its answer is
    # on its way.
    for held in [true, false]:
      withFixtures fx:
        var st = initAppState(watchEvery = initDuration(hours = 1))
        defer: st.shutdown()
        defer: scaleGate.open()
        let path = datFile(fx.dir, "again.dat", datOf(1))
        let frozen = st.window(path)
        let live = st.window(path)
        st.freezePlot(frozen, true)
        let old = st.sessions[0].id
        if held:
          let job = st.holdScaleFile(path)
          st.setScale(16, NaN)
          st.reopenFile(path)
          st.finishScaleJob(job, scaleGate)
          doAssert waitUntil(st.jobs.active.len == 0), "the reread did not finish"
        else:
          st.reopenFile(path)
          doAssert waitUntil(st.jobs.active.len == 0), "the reread did not finish"
          st.setScale(16, NaN)
        doAssert st.settle(st.findSession(old) < 0 and st.sessions.len == 1 and
          not st.jobBusy())
        for k in [frozen, live]:
          doAssert st.settleIt(k) and "16 counts per lbf" in st.plots[k].result.scaleWords,
            "the reopen lost the new scale: " & $(held, k)
          doAssert st.plots[k].traces[0] == st.sessions[0].base and
            st.plots[k].result.pick.traces == st.plots[k].traces
        # answered: the next reopen asks the frozen window nothing
        let asks = st.plots[frozen].asks
        let now = st.sessions[0].id
        st.reopenFile(path)
        doAssert st.settle(st.findSession(now) < 0 and st.sessions.len == 1 and
          st.panel(MainPanel).laidOut and not st.jobBusy())
        doAssert st.plots[frozen].frozen and st.plots[frozen].asks == asks and
          not st.plots[frozen].waiting,
          "a frozen window without a pending refresh was asked again"
        doAssert "16 counts per lbf" in st.plots[frozen].result.scaleWords

  block scaleReopenThenFreeze:
    # Frozen, or let go, after the file was swapped and before the new force is there.
    for freeze in [true, false]:
      withFixtures fx:
        var st = initAppState(watchEvery = initDuration(hours = 1))
        defer: st.shutdown()
        let path = datFile(fx.dir, "turn.dat", datOf(1))
        let w = st.window(path)
        if not freeze: st.freezePlot(w, true)
        let old = st.sessions[0].id
        st.reopenFile(path)
        doAssert waitUntil(st.jobs.active.len == 0), "the reread did not finish"
        st.setScale(16, NaN)
        discard st.drainInbox()
        doAssert st.findSession(old) < 0, "the file was not replaced"
        doAssert st.plots[w].waiting or st.scaleBehind(w), "the refresh was dropped"
        st.freezePlot(w, freeze)
        doAssert st.settle(st.sessions.len == 1 and not st.jobBusy())
        doAssert st.settleIt(w) and "16 counts per lbf" in st.plots[w].result.scaleWords,
          "freezing or unfreezing lost the new scale: " & $freeze

  block scaleReopenOfTheFileLeft:
    # Frozen before the first answer of its new file, a window goes back to its old file's as
    # the new one is reopened. That file is closed: there is nothing to wait for.
    withFixtures fx:
      var st = initAppState(watchEvery = initDuration(hours = 1))
      defer: st.shutdown()
      let path = datFile(fx.dir, "next.dat", datOf(1))
      let previous = datFile(fx.dir, "previous.dat", datOf(-1))
      let keeper = st.window(path)
      st.freezePlot(keeper, true)
      let w = st.window(previous)
      let old = st.sessions[st.findTrace(st.plots[keeper].traces[0])].id
      st.reopenFile(path)
      doAssert waitUntil(st.jobs.active.len == 0), "the reread did not finish"
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      st.setScale(16, NaN)
      st.freezePlot(w, true)
      doAssert st.plots[w].path == path and st.plots[w].result.pick.path == previous
      doAssert st.settle(st.findSession(old) < 0 and not st.jobBusy())
      doAssert st.settleIt(keeper) and "16 counts per lbf" in st.plots[keeper].result.scaleWords
      doAssert st.plots[w].result.pick.path == previous and not st.plots[w].waiting,
        "the window waits for a file that is closed"

  block scaleReopenOfOtherTraces:
    # Another sweep took the file's name: nothing is carried to it. A frozen window keeps its
    # picture and waits for nothing, a following one shows the new sweep at the new scale.
    for watched in [false, true]:
      withFixtures fx:
        var st = initAppState(watchEvery = initDuration(hours = 1))
        defer: st.shutdown()
        let path = datFile(fx.dir, "name.dat", datOf(1))
        let other = datFile(fx.dir, "other.dat", datOf(-1))
        let w = st.window(path)
        let live = st.window(path)
        st.folderWatch.stop()
        st.freezePlot(w, true)
        let (old, traces) = (st.sessions[0].id, st.plots[w].traces)
        let modified = getLastModificationTime(path) + initDuration(seconds = 30)
        moveFile(other, path)
        setLastModificationTime(path, modified)
        if watched:
          st.mailbox.post Msg(kind: mkWatched, watched: @[WatchedFile(path: path, exists: true,
            kind: fkDat, size: getFileSize(path), modified: modified)])
        else:
          st.reopenFile(path)
          doAssert waitUntil(st.jobs.active.len == 0), "the reread did not finish"
        st.setScale(16, NaN)
        doAssert st.plots[w].waiting and st.plots[live].waiting
        doAssert st.settle(st.findSession(old) < 0 and st.sessions.len == 1 and
          st.panel(MainPanel).laidOut and not st.jobBusy())
        doAssert st.settleIt(live) and "16 counts per lbf" in st.plots[live].result.scaleWords and
          st.plots[live].traces[0] == st.sessions[0].base
        doAssert not st.plots[w].waiting and st.plots[w].traces == traces and
          "16 counts per lbf" notin st.plots[w].result.scaleWords,
          "a frozen window waits for, or took, another sweep's numbers"
        let asks = st.plots[live].asks
        st.apply Command(kind: ckResetSettings)
        doAssert st.plots[live].asks == asks + 1, "reset missed the replacement sweep"
        doAssert st.settleIt(live) and st.plots[live].result.forceUnits[1] == "counts"
        doAssert st.plots[w].traces == traces and not st.plots[w].waiting

  block scaleThenForceThenFreeze:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      defer: scaleGate.open()
      let path = datFile(fx.dir, "shared.dat", datOf(1))
      st.setScale(4, NaN)
      let w = st.window(path)
      let other = st.window(path)
      var p = st.plots[w].params
      (p.forceHundredPct, p.forceHundredUnit) = (500.0, "N")
      st.change(w, p)
      doAssert st.settleIt(other) and st.plots[other].result.qc.hundredPct == 500
      let job = st.holdScaleFile(path)
      st.setScale(8, NaN)
      p.forceHundredPct = 1000
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p)
      st.freezePlot(other, true)
      doAssert st.plots[other].frozen and st.plots[other].params.forceHundredPct == 1000,
        "freezing restored the old 100 % force"
      st.finishScaleJob(job, scaleGate)
      for k in [other, w]:
        doAssert st.settleIt(k) and "8 counts per lbf" in st.plots[k].result.scaleWords,
          "freezing left the old force scale"
        doAssert st.plots[k].params.forceHundredPct == 1000 and
          st.plots[k].result.qc.hundredPct == 1000, "freezing restored the old 100 % force"
      let asks = [st.plots[w].asks, st.plots[other].asks]
      for _ in 1..50: discard st.drainInbox()
      doAssert [st.plots[w].asks, st.plots[other].asks] == asks, "idle windows asked again"

  block scaleCloseSecondFile:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      let a = datFile(fx.dir, "first.dat", datOf(1))
      let b = datFile(fx.dir, "second.dat", datOf(-1))
      let keeper = st.window(b)
      st.freezePlot(keeper, true)
      let second = st.sessions[0].id
      let peer = st.window(a)
      st.freezePlot(peer, true)
      let w = st.window(a)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: b)
      doAssert st.plots[w].path == b and st.plots[w].result.pick.path == a
      st.setScale(16, NaN)
      st.freezePlot(w, true)
      st.apply Command(kind: ckClose, file: second)
      doAssert st.findSession(second) < 0
      for k in [peer, w]:
        doAssert st.settleIt(k) and st.plots[k].result.pick.path == a and
          "16 counts per lbf" in st.plots[k].result.scaleWords,
          "closing the second file left the first at the old scale"
      st.freezePlot(w, false)
      doAssert st.settleIt(w) and "16 counts per lbf" in st.plots[w].result.scaleWords

  block scaleFrozenVib:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      let path = vibFile(fx.dir, "0007.VIB", sweepOf(1, 0.3))
      let w = st.window(path)
      st.freezePlot(w, true)
      let asks = st.plots[w].asks
      st.setScale(8, NaN)
      doAssert st.plots[w].asks == asks, "the .dat scale asked a .vib window"
      st.setScale(8, 12.5)
      doAssert st.settleIt(w) and st.plots[w].asks == asks + 1 and
        "accelerometer constant 12.5" in st.plots[w].result.scaleWords,
        "the frozen window did not take the accelerometer constant once"

  block scaleOnlyOnForcePlots:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      var sweep = sweepOf(1, 0.3)
      sweep.header.baseplateLb = 3e15
      let i = st.shown(vibFile(fx.dir, "0007.VIB", sweep))
      for view in [avVibrator, avEnvelope]:
        st.apply Command(kind: ckOpenPlot, plotView: view, plotTraces: @[st.sessions[i].base])
        doAssert st.settleIt(st.plots.high)
      doAssert st.plots[0].result.plots.len == 0 and st.plots[0].result.problem.len > 0
      doAssert st.plots[1].result.plots.len > 0
      let asks = [st.plots[0].asks, st.plots[1].asks]
      st.setScale(NaN, 12.5)
      doAssert st.plots[0].asks == asks[0], "a window without numbers asked again"
      doAssert st.plots[1].asks == asks[1], "the envelope asked for a force scale"

  block scaleAfterRestart:
    withFixtures fx:
      let config = fx.dir / "config"
      createDir(config)
      let project = fx.dir / "job"
      let path = datFile(fx.dir, "back.dat", datOf(1))
      block:
        var st = started(config)
        st.keepLayoutsIn(config, [])
        st.apply Command(kind: ckNewProject, projectPath: project, projectName: "Job")
        doAssert st.settle(st.inProject)
        st.freezePlot(st.window(path), true)
        st.shutdown()
      var back = started(config)
      defer: back.shutdown()
      back.keepLayoutsIn(config, [])
      back.openStartupProject(some(project), coWindow, @[])
      doAssert back.settle(back.inProject and back.plots.len == 1)
      back.setScale(8, NaN)
      doAssert back.plots[0].frozen and back.plots[0].asks == 0 and back.plots[0].traces.len == 0
      discard back.shown(path)
      doAssert back.settleIt(0) and "8 counts per lbf" in back.plots[0].result.scaleWords
      back.apply Command(kind: ckResetSettings)
      doAssert back.settleIt(0) and back.plots[0].result.forceUnits[1] == "counts",
        "reset missed the restored window"

  block hundred:
    block:
      withFixtures fx:
        var st = initAppState()
        let w = st.window(datFile(fx.dir, "a.dat", datOf(1)))
        doAssert st.plots[w].result.qc.hundredPct.isNaN, "no scale: no 100 % force"
        st.setScale(8.0, NaN)
        # no drive level typed: the default 100 gives no 100 % force, and the words say what to type
        doAssert st.settle(st.plots[w].result.scaleWords.len > 0 and not st.plots[w].waiting)
        doAssert st.plots[w].result.qc.hundredPct.isNaN and st.plots[w].result.hundredWords == "",
          "a drive level nobody typed gave a 100 % force"
        doAssert "type the drive level" in st.plots[w].result.hundredHint,
          st.plots[w].result.hundredHint
        let target = float64(parseDat(cast[seq[byte]](readFile(fx.dir /
            "a.dat"))).qc.targetForceLbf)
        doAssert target > 0
        # the drive level typed (even 100): 100 % is the controller's target force at that level
        var p = st.plots[w].params
        p.targetPct = 100.0
        st.change(w, p)
        let r = st.plots[w].result
        doAssert abs(r.qc.hundredPct - target * NPerLbf) < 1e-9 * target, $r.qc.hundredPct
        doAssert "controller's target force" in r.hundredWords and r.hundredHint == "",
          r.hundredWords
        p.targetPct = 60
        st.change(w, p)
        doAssert abs(st.plots[w].result.qc.hundredPct - target * 100 / 60 * NPerLbf) <
          1e-9 * target, $st.plots[w].result.qc.hundredPct
        # a 100 % force typed wins, and the words are gone
        (p.forceHundredPct, p.forceHundredUnit) = (1000.0, "N")
        st.change(w, p)
        doAssert st.plots[w].result.qc.hundredPct == 1000 and st.plots[w].result.hundredWords == ""
        st.shutdown()
    block:
      withFixtures fx:
        var st = initAppState()
        let w = st.window(vibFile(fx.dir, "0007.VIB", sweepOf(1, 0.3)))
        doAssert st.plots[w].result.hundredWords == ""
        st.setScale(NaN, 12.5)
        doAssert st.settle(st.plots[w].result.qc.hundredPct > 0 and not st.plots[w].waiting)
        let hold = float64(SynthVib().header.holdDownLb)
        doAssert abs(st.plots[w].result.qc.hundredPct - hold * NPerLbf) < 1e-9 * hold
        doAssert "hold-down weight" in st.plots[w].result.hundredWords
        st.shutdown()

  block typedHundred:
    # a typed 100 % force keeps its unit: it survives a scale given and taken away without
    # changing meaning, is not applied (and says so) when it cannot be converted, and is not
    # carried into the next window
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      var st = started(dir)
      let path = datFile(fx.dir, "a.dat", datOf(1))
      let w = st.window(path)
      var p = st.plots[w].params
      (p.forceHundredPct, p.forceHundredUnit) = (1000.0, "counts")
      st.change(w, p)
      doAssert st.plots[w].result.qc.hundredPct == 1000
      st.setScale(8.0, NaN)
      doAssert st.settle(st.plots[w].result.scaleWords.len > 0 and not st.plots[w].waiting)
      doAssert abs(st.plots[w].result.qc.hundredPct - 1000 * NPerLbf / 8) < 1e-9 and
        st.plots[w].result.hundredProblem == "", $st.plots[w].result.qc.hundredPct
      st.setScale(NaN, NaN)
      doAssert st.settle(st.plots[w].result.scaleWords.len == 0 and not st.plots[w].waiting)
      doAssert st.plots[w].result.qc.hundredPct == 1000 and st.plots[w].result.hundredProblem == "",
        "the typed value changed meaning"
      # typed in newtons, the scale taken away: not applied, and said
      st.setScale(8.0, NaN)
      doAssert st.settle(st.plots[w].result.scaleWords.len > 0 and not st.plots[w].waiting)
      p = st.plots[w].params
      (p.forceHundredPct, p.forceHundredUnit) = (5000.0, "N")
      st.change(w, p)
      doAssert st.plots[w].result.qc.hundredPct == 5000
      st.setScale(NaN, NaN)
      doAssert st.settle(st.plots[w].result.scaleWords.len == 0 and not st.plots[w].waiting)
      doAssert st.plots[w].result.qc.hundredPct.isNaN and
        "typed in N" in st.plots[w].result.hundredProblem and
        "type it again" in st.plots[w].result.hundredProblem, st.plots[w].result.hundredProblem
      # not carried into a new window of the kind, nor remembered for it
      doAssert st.settings.plotOptions.vibrator.forceHundredPct.isNaN
      let v = st.window(datFile(fx.dir, "b.dat", datOf(1)))
      doAssert st.plots[v].params.forceHundredPct.isNaN
      discard st.shutdown()

  block driveLevelNotTyped:
    # a signature file's window opens with no drive level (NaN, the box empty) even when one is
    # remembered for the kind; what is typed there is not remembered for the kind; a SEG-Y
    # window opens with the remembered one as before
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      var st = started(dir)
      var s = st.settings
      s.plotOptions.vibrator.targetPct = 70
      st.apply Command(kind: ckSettings, settings: s)
      let seg = st.window(currentSourcePath.parentDir.parentDir / "samples" / "vib" / "field" /
        "signature_4trace_a.sgy")
      doAssert st.plots[seg].params.targetPct == 70, $st.plots[seg].params.targetPct
      # (a SEG-Y window's drive level must still be a number)
      var q = st.plots[seg].params
      q.targetPct = NaN
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[seg].id, plotParams: q)
      doAssert st.plots[seg].params.targetPct == 70
      # (the SEG-Y window follows to the .dat: it takes no drive level from the SEG-Y file)
      let w = st.window(datFile(fx.dir, "a.dat", datOf(1)))
      doAssert st.plots[w].params.targetPct.isNaN, $st.plots[w].params.targetPct
      doAssert st.settle(st.plots[seg].file == "a.dat" and not st.plots[seg].waiting)
      doAssert st.plots[seg].params.targetPct.isNaN, $st.plots[seg].params.targetPct
      st.setScale(8.0, NaN)
      doAssert st.settle(st.plots[w].result.scaleWords.len > 0 and not st.plots[w].waiting)
      doAssert st.plots[w].result.qc.hundredPct.isNaN and
        "type the drive level" in st.plots[w].result.hundredHint
      var p = st.plots[w].params
      p.targetPct = 60
      st.change(w, p)
      doAssert st.plots[w].result.qc.hundredPct > 0
      doAssert st.settings.plotOptions.vibrator.targetPct == 70,
        "a signature window's drive level was remembered for the kind"
      # cleared: not typed again, and the file's 100 % goes with it
      p.targetPct = NaN
      st.change(w, p)
      doAssert st.plots[w].result.qc.hundredPct.isNaN and
        "type the drive level" in st.plots[w].result.hundredHint
      discard st.shutdown()

  block resetKeepsNothing:
    # Reset options on a signature file's window: no drive level, no 100 % force, no unit
    withFixtures fx:
      var st = initAppState()
      let w = st.window(datFile(fx.dir, "a.dat", datOf(1)))
      st.setScale(8.0, NaN)
      doAssert st.settle(st.plots[w].result.scaleWords.len > 0 and not st.plots[w].waiting)
      var p = st.plots[w].params
      (p.targetPct, p.forceHundredPct, p.forceHundredUnit) = (70.0, 1000.0, "counts")
      st.change(w, p)
      doAssert st.plots[w].result.qc.hundredPct > 0
      st.change(w, builtin(avVibrator, st.plots[w].params, signature = true))
      let q = st.plots[w].params
      doAssert q.targetPct.isNaN and q.forceHundredPct.isNaN and q.forceHundredUnit == "", $q
      doAssert st.plots[w].result.qc.hundredPct.isNaN and st.plots[w].result.hundredWords == "" and
        "type the drive level" in st.plots[w].result.hundredHint, st.plots[w].result.hundredWords
      # any other window's Reset is as before: the built-in 100
      doAssert builtin(avVibrator, q).targetPct == 100
      st.shutdown()

  block wrongUnit:
    # an agent's unit outside "", counts, pound-counts and N is refused; "" or another unit than
    # the file's own raw one is not converted
    withFixtures fx:
      var st = initAppState()
      let w = st.window(datFile(fx.dir, "a.dat", datOf(1)))
      st.setScale(8.0, NaN)
      doAssert st.settle(st.plots[w].result.scaleWords.len > 0 and not st.plots[w].waiting)
      var applied = false
      let answer = st.runCommand(Frontend(), $(%*{"kind": "plot display", "plot": st.plots[w].id,
        "plotParams": {"forceHundredPct": 1000, "forceHundredUnit": "kg"}}), applied)
      doAssert st.settle(not st.plots[w].waiting)
      doAssert st.plots[w].params.forceHundredPct.isNaN and st.plots[w].params.forceHundredUnit ==
        "", answer
      doAssert "forceHundredUnit must be one of" in answer, answer
      doAssert settingProblem(AnalysisParams(forceHundredUnit: "lbf"), avVibrator,
        signature = true).len > 0
      doAssert settingProblem(AnalysisParams(forceHundredUnit: "N"), avVibrator,
        signature = true).len == 0
      for (unit, why) in [("pound-counts", "typed in pound-counts"), ("", "typed with no unit")]:
        var p = st.plots[w].params
        (p.forceHundredPct, p.forceHundredUnit) = (1000.0, unit)
        st.change(w, p)
        doAssert st.plots[w].result.qc.hundredPct.isNaN and
          why in st.plots[w].result.hundredProblem and
          "type it again" in st.plots[w].result.hundredProblem, st.plots[w].result.hundredProblem
      st.shutdown()

  block followKinds:
    # a window that follows from a .vib to a .dat (and back) does not read the number typed on
    # the one in the other's unit
    withFixtures fx:
      var st = initAppState()
      let datPath = datFile(fx.dir / "d", "a.dat", datOf(1))
      let vibPath = vibFile(fx.dir / "v", "0007.VIB", sweepOf(1, 0.3))
      let w = st.window(vibPath)
      st.setScale(8.0, 12.5)
      doAssert st.settle(st.plots[w].result.scaleWords.len > 0 and not st.plots[w].waiting)
      proc follow(st: var AppState; path: string) =
        let before = st.plots[w].result.gen
        discard st.shown(path)
        doAssert st.settle(st.plots[w].file == path.extractFilename and
          st.plots[w].result.gen > before and not st.plots[w].waiting and
          st.plots[w].result.plots.len > 0), st.plots[w].file
      var p = st.plots[w].params
      (p.forceHundredPct, p.forceHundredUnit) = (1000.0, "pound-counts")
      st.change(w, p)
      doAssert st.plots[w].result.qc.hundredPct > 1000 and st.plots[w].result.hundredProblem == ""
      st.follow(datPath)
      doAssert st.plots[w].result.qc.hundredPct.isNaN and
        "typed in pound-counts" in st.plots[w].result.hundredProblem and
        "type it again" in st.plots[w].result.hundredProblem, st.plots[w].result.hundredProblem
      p = st.plots[w].params
      (p.forceHundredPct, p.forceHundredUnit) = (500.0, "counts")
      st.change(w, p)
      doAssert abs(st.plots[w].result.qc.hundredPct - 500 * NPerLbf / 8) < 1e-9
      st.follow(vibPath)
      doAssert st.plots[w].result.qc.hundredPct.isNaN and
        "typed in counts" in st.plots[w].result.hundredProblem and
        st.plots[w].result.hundredWords == "", st.plots[w].result.hundredProblem
      st.shutdown()

  block setSwitch:
    # pound-counts are those of the accelerometer set they were typed on: on the other set the
    # value is not applied (not converted by the sensitivities), and back on its set it is
    withFixtures fx:
      var st = initAppState()
      let w = st.window(vibFile(fx.dir, "0007.VIB", sweepOf(1, 0.3)))
      var p = st.plots[w].params
      (p.forceHundredPct, p.forceHundredUnit) = (1000.0, "pound-counts")
      st.change(w, p)
      doAssert st.plots[w].result.qc.hundredPct == 1000 and
        st.plots[w].params.forceHundredSet == asB
      p = st.plots[w].params
      p.accelSet = asA
      st.change(w, p)
      doAssert st.plots[w].result.qc.hundredPct.isNaN and
        "set B" in st.plots[w].result.hundredProblem and
        "type it again" in st.plots[w].result.hundredProblem, st.plots[w].result.hundredProblem
      # with a scale: not applied either, and the hold-down does not take its place unseen
      st.setScale(NaN, 12.5)
      doAssert st.settle(st.plots[w].result.scaleWords.len > 0 and not st.plots[w].waiting)
      doAssert st.plots[w].result.qc.hundredPct.isNaN and st.plots[w].result.hundredWords == "" and
        "set B" in st.plots[w].result.hundredProblem, st.plots[w].result.hundredProblem
      # typed again on set A: set A's
      p = st.plots[w].params
      p.forceHundredPct = 900
      st.change(w, p)
      doAssert st.plots[w].params.forceHundredSet == asA and st.plots[w].result.qc.hundredPct > 900
      st.shutdown()

  block fleetCases:
    # the weights per vibrator, on the pure function: two that differ, a sensitivity-only
    # difference, vibrators not known, and the wording
    let base = VibWeights(holdDownLb: 40000, baseplateLb: 6000, massLb: 4000,
      sensitivity1: 20, sensitivity2: 20)
    var big = base
    big.holdDownLb = 60000
    var sens = base
    sens.sensitivity1 = 21
    sens.sensitivity2 = 21
    let two = perVibrator([(11, base), (11, base), (12, big)])
    doAssert two.weightSets.len == 2 and two.flagged and not two.vibrators[0].unlike and
      not two.vibrators[1].unlike
    let said = setsWords(two)
    doAssert said.len == 3 and "The vibrators state 2 different sets of weights" in said[0] and
      "do not say which" in said[0], $said
    doAssert said[1].startsWith("Vibrator 11: Hold-down 40 000 lb") and
      said[2].startsWith("Vibrator 12: Hold-down 60 000 lb"), $said
    doAssert "wrong vibrator type" notin vibratorWords(two.vibrators[1])
    # three all different, and two and two: no odd one named, the sets are the finding
    var third = base
    third.holdDownLb = 50000
    let three = perVibrator([(11, base), (12, big), (13, third)])
    doAssert three.flagged and three.weightSets.len == 3 and
      not (three.vibrators[0].unlike or three.vibrators[1].unlike or three.vibrators[2].unlike)
    doAssert "3 different sets of weights" in setsWords(three)[0]
    let halves = perVibrator([(11, base), (12, base), (13, big), (14, big)])
    doAssert halves.flagged and halves.weightSets.len == 2, $halves.weightSets.len
    let h = setsWords(halves)
    doAssert h[1].startsWith("Vibrators 11 and 12: ") and h[2].startsWith("Vibrators 13 and 14: "),
      $h
    for v in halves.vibrators: doAssert not v.unlike and "vibrator type" notin vibratorWords(v)
    # two odd ones among four: neither is the single odd one
    let twoOdd = perVibrator([(11, base), (12, base), (13, big), (14, third)])
    doAssert twoOdd.weightSets.len == 3 and not twoOdd.vibrators[2].unlike and
      not twoOdd.vibrators[3].unlike
    doAssert "Vibrators 11 and 12: " in setsWords(twoOdd)[1]
    # one odd one among three is named, and the sets are not listed
    let oneOdd = perVibrator([(11, base), (12, base), (13, big)])
    doAssert oneOdd.vibrators[2].unlike and oneOdd.weightSets.len == 0 and oneOdd.flagged
    # two vibrators differing only in sensitivity: in the sensitivity wording
    let twoSens = perVibrator([(11, base), (12, sens)])
    doAssert twoSens.flagged and twoSens.weightSets.len == 0 and twoSens.sensSets.len == 2
    let ts = setsWords(twoSens)
    doAssert "2 different sets of accelerometer sensitivities" in ts[0] and
      "Vibrator 12: accelerometer sensitivities 21.000 and 21.000" == ts[2], $ts
    for l in ts: doAssert "vibrator type" notin l, l
    plainWords(said.join(" ") & h.join(" ") & ts.join(" "))
    let onlySens = perVibrator([(11, base), (12, base), (13, sens)])
    doAssert onlySens.vibrators[2].sensUnlike and not onlySens.vibrators[2].unlike and
      onlySens.weightSets.len == 0 and onlySens.sensSets.len == 0 and onlySens.flagged
    let words = vibratorWords(onlySens.vibrators[2])
    doAssert "sensitivities differ" in words and "wrong vibrator type" notin words, words
    let aloneSens = perVibrator([(11, base), (11, sens)])
    doAssert aloneSens.vibrators[0].sensDiffers and not aloneSens.vibrators[0].differs and
      "wrong vibrator type" notin vibratorWords(aloneSens.vibrators[0])
    # vibrators not known are listed, never grouped or compared
    let unknown = perVibrator([(0, base), (0, big), (11, base), (12, base)])
    doAssert unknown.unknown == 2 and unknown.vibrators.len == 2 and not unknown.flagged
    doAssert "not known" in unknownWords(unknown.unknown) and "not compared" in
      unknownWords(unknown.unknown)
    # the count wording
    var small = base
    small.holdDownLb = 30000
    let one = perVibrator([(11, base), (11, base), (11, small), (12, base), (13, base)])
    let l = vibratorWords(one.vibrators[0])
    doAssert "2 sweeps state one set, 1 sweep states the other" in l and "1 of one" notin l, l

  block targetSeventy:
    # the controller's force numbers and this window's are on one base (% of the 100 % force):
    # a sweep driven at 70 % of the full scale, the drive level typed as 70, agrees in both
    withFixtures fx:
      var st = initAppState()
      var d = datOf(1)
      (d.forceMax, d.forceMin, d.forceAvg) = (70, 70, 70)
      let w = st.window(datFile(fx.dir, "a.dat", d))
      let target = float64(parseDat(cast[seq[byte]](readFile(fx.dir /
          "a.dat"))).qc.targetForceLbf)
      let peak = st.plots[w].result.cell("GF", "Max peak").parseFloat # counts
                                                                      # a scale that makes the sweep's peak the target force: 100 % is then target / 0.7
      st.setScale(peak / target, NaN)
      doAssert st.settle(st.plots[w].result.scaleWords.len > 0 and not st.plots[w].waiting)
      var p = st.plots[w].params
      p.targetPct = 70.0
      st.change(w, p)
      let rows = st.plots[w].result.controller
      doAssert rows[0].label.contains("% of hold-down") and rows[0].controller == "70 %"
      let mx = rows[0].viewseg.replace(" %", "").parseFloat
      let av = rows[2].viewseg.replace(" %", "").parseFloat
      doAssert abs(mx - 70) < 3, "max " & rows[0].viewseg
      doAssert abs(av - 70) < 10, "average " & rows[2].viewseg & " (on the target's base: " & $(av /
          0.7) & ")"
      doAssert "hold-down weight" in rows[0].tip
      st.shutdown()

  block neither:
    # a ground force a quarter turn from the reference is neither in phase nor opposite
    withFixtures fx:
      var st = initAppState()
      var s = SynthVib()
      let ref0 = synthRef(s)
      s.data[vcReference] = ref0
      let n = ref0.len
      for c in [vcBaseplateA, vcMassA, vcBaseplateB, vcMassB]: s.data[c] = newSeq[int16](n)
      for i in 0 ..< n:
        let tf = float64(i) - s.preTrigger
        var v = 0.0
        if tf > 0:
          let t = tf * s.intervalUs / 1e6
          let ph = s.startHz * t + 0.5 * s.rateHzPerS * t * t
          let e = min(1.0, tf / float64(s.taperFrames)) *
            min(1.0, max(0.0, (float64(s.afterTrigger) - tf) / float64(s.taperFrames)))
          v = 0.3 * float64(s.amplitude) * e * sin(2 * PI * ph + PI / 2)
        for c in [vcBaseplateA, vcMassA, vcBaseplateB, vcMassB]: s.data[c][i] = int16(round(v))
      let w = st.window(vibFile(fx.dir, "0007.VIB", s))
      let r = st.plots[w].result
      doAssert r.polarity.kind == pkOther and abs(abs(r.polarity.meanPhaseDeg) - 90) < 15,
        r.polarity.line
      doAssert "neither in phase nor opposite (mean phase " in r.polarity.line, r.polarity.line
      st.shutdown()

  block controller:
    block:
      withFixtures fx:
        var st = initAppState()
        var d = datOf(1)
        d.corr = newSeq[int8](128)
        d.corr[64] = -117
        let w = st.window(datFile(fx.dir, "a.dat", d))
        var r = st.plots[w].result
        doAssert r.controller.len == 7, $r.controller.len
        doAssert r.controller[0].label.startsWith("Force, max") and r.controller[0].controller == "61 %"
        doAssert r.controller[1].controller == "58 %" and r.controller[2].controller == "59 %"
        doAssert r.controller[3].controller == "9 %" and r.controller[4].controller == "4 %"
        # force compares only once 100 % is the controller's target force
        doAssert r.controller[0].viewseg == "—" and "target force" in r.controller[0].tip
        doAssert "THD" in r.controller[3].label and "within about 1 percentage point" in
            r.controller[3].tip
        doAssert "this file" in r.controllerNote
        st.setScale(8.0, NaN)
        doAssert st.settle(st.plots[w].result.scaleWords.len > 0 and not st.plots[w].waiting)
        # a scale alone is not enough for a .dat: the drive level must be typed
        doAssert st.plots[w].result.controller[0].viewseg == "—"
        doAssert "type the drive level" in st.plots[w].result.controller[0].tip
        var q = st.plots[w].params
        q.targetPct = 100.0
        st.change(w, q)
        r = st.plots[w].result
        doAssert r.controller[0].viewseg.endsWith(" %") and "hold-down" in r.controller[0].tip
        # the controller's own correlation, for an in-phase sweep: said without a claim
        doAssert "peak at lag 0 negative (−117)" in r.polarity.line, r.polarity.line
        plainWords(r.controllerNote)
        st.shutdown()
    block:
      withFixtures fx:
        # opposite, with the controller's negative lag 0: it records the same relation
        var st = initAppState()
        var d = datOf(-1)
        d.corr = newSeq[int8](128)
        d.corr[64] = -117
        let w = st.window(datFile(fx.dir, "a.dat", d))
        doAssert "it records the same relation and counts it as in phase" in
          st.plots[w].result.polarity.line, st.plots[w].result.polarity.line
        st.shutdown()
    block:
      withFixtures fx:
        # a .vib has none of its own: its pair's, said so; set B notes which set the report follows
        let dir = fx.dir / "pair"
        discard datFile(dir, "4321_0.dat", datOf(1, SynthDat(samples: 12000)))
        let vibPath = vibFile(dir, "0007.VIB", sweepOf(1, 0.3))
        var st = initAppState(indexCache = fx.dir / "cache", watchEvery = initDuration(hours = 1))
        st.apply Command(kind: ckBrowse, paths: @[dir])
        doAssert st.settle(not st.fileList.scanning and st.fileList.entries.len == 2)
        let i = st.shown(vibPath)
        doAssert st.sessions[i].signature.pair.endsWith("4321_0.dat"), "no pair"
        st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[st.sessions[i].base])
        doAssert st.settleIt(0)
        let r = st.plots[0].result
        doAssert r.controller.len == 7 and r.controller[0].controller == "61 %", $r.controller.len
        doAssert "the .dat of this sweep" in r.controllerNote and
          "follows set A (probable)" in r.controllerNote, r.controllerNote
        # the shot block of the .vib in memory holds its pair's file number
        let maps = currentSourcePath.parentDir.parentDir / "vendormaps"
        let load = loadVendorFolders([VendorFolder(dir: maps, origin: voProgram)])
        let blocks = vendorBlocks(st.sessions[i].filePtr[], -1, load.registry)
        doAssert blocks.blocks.len == 1 and blocks.blocks[0].name == "parseSSVIBShot"
        var datNumber = ""
        for f in blocks.blocks[0].fields:
          if f.name == "datFileNumber": datNumber = f.value
        doAssert datNumber == "7001", "the shot block's .dat file number: " & datNumber
        var p = st.plots[0].params
        p.accelSet = asA
        st.change(0, p)
        doAssert "follows set A" notin st.plots[0].result.controllerNote
        doAssert "the .dat of this sweep" in st.plots[0].result.controllerNote
        st.shutdown()
    block:
      withFixtures fx:
        # a .vib with no pair has no controller numbers
        var st = initAppState()
        let w = st.window(vibFile(fx.dir, "0007.VIB", sweepOf(1, 0.3)))
        doAssert st.plots[w].result.controller.len == 0 and st.plots[w].result.controllerNote == ""
        st.shutdown()

  block weights:
    block:
      withFixtures fx:
        var st = initAppState()
        let w = st.window(vibFile(fx.dir, "0007.VIB", sweepOf(1, 0.3)))
        let wt = st.vibWeights(w)
        doAssert wt.holdDownLb == 40000 and wt.baseplateLb == 6000 and wt.massLb == 4000 and
          wt.sensitivity1 == 20 and wt.sensitivity2 == 25, $wt
        let words = weightsText(wt)
        for part in ["Hold-down 40 000 lb", "baseplate 6 000 lb", "reaction mass 4 000 lb",
            "sensitivities 20.000 and 25.000"]:
          doAssert part in words, part & " is not in: " & words
        doAssert "depends on the hold-down weight" in WeightsDepend and
          "Nothing is corrected or rescaled" in WeightsDepend
        plainWords(words & WeightsDepend)
        st.shutdown()

  block fleet:
    block:
      withFixtures fx:
        # three vibrators: 11 and 12 state one set of weights, 13 another; vibrator 11's second
        # sweep states a third: its controller changed between sweeps
        let dir = fx.dir / "fleet"
        var small = SynthVib()
        small.header.holdDownLb = 30000
        var other = SynthVib()
        other.header.holdDownLb = 25000
        other.header.baseplateLb = 5000
        var k = 0
        let usual = SynthVib().header
        let headers = [(11, usual), (11, small.header), (12, usual), (12, usual),
          (13, other.header), (13, other.header)]
        for (vibrator, header) in headers:
          inc k
          let secs = 10 * k
          var dat = SynthDat(samples: 600, vibrator: vibrator, serial: 4321)
          dat.trigger = DatTime(year: 2001, month: 2, day: 3, hour: 4, minute: 5 + secs div 60,
            second: secs mod 60, nanosecond: 500_000_000)
          discard datFile(dir, "d" & $k & ".dat", dat)
          var v = SynthVib()
          v.header = header
          v.start = VibTime(year: 2001, month: 2, day: 3, hour: 4, minute: 5 + secs div 60,
            second: secs mod 60)
          discard vibFile(dir, intToStr(k, 4) & ".VIB", v)
        var st = initAppState(indexCache = fx.dir / "cache", watchEvery = initDuration(hours = 1))
        st.apply Command(kind: ckBrowse, paths: @[dir])
        doAssert st.settle(not st.fileList.scanning and st.fileList.entries.len == 12)
        let found = st.vibWeightFindings().vibrators
        doAssert found.len == 3, $found.len
        doAssert found[0].vibrator == 11 and found[0].differs and found[0].kinds.len == 2
        doAssert found[1].vibrator == 12 and not found[1].differs and not found[1].unlike
        doAssert found[2].vibrator == 13 and found[2].unlike and not found[2].differs,
          "vibrator 13's weights differ from the others': " & $found[2]
        let l11 = vibratorWords(found[0])
        doAssert "different sets of weights" in l11 and "changed between sweeps" in l11, l11
        let l13 = vibratorWords(found[2])
        doAssert "may be set up for the wrong vibrator type" in l13, l13
        doAssert "may be set up" notin vibratorWords(found[1])
        plainWords(l11 & l13)
        # a finding is words only: the sweep of vibrator 13 judges as it did
        st.shutdown()

  block fieldRecordings:
    # the four recordings are ordinary SEG-Y files: roles come from the codes, and the
    # polarity line gives words (not numbers: they are the field's)
    for name in ["signature_4trace_a.sgy", "signature_13trace_a.sgy"]:
      withFixtures fx:
        var st = initAppState()
        let path = currentSourcePath.parentDir.parentDir / "samples" / "vib" / "field" / name
        let w = st.window(path)
        let roles = st.plots[w].params.roles
        doAssert roles.source == rsCodes, name & ": " & $roles
        let line = st.plots[w].result.polarity.line
        doAssert line.startsWith("Ground force against the reference: "), name & ": " & line
        var said = false
        for part in ["in phase", "opposite", "unclear", "neither in phase nor opposite"]:
          if part in line: said = true
        doAssert said, name & ": " & line
        plainWords(line)
        st.shutdown()

  block meanPhaseWrap:
    # the mean phase is in (-180, 180]: a half turn stays +180, a full turn is 0, and NaN phases are left out (too few left: unclear)
    let ask = SignatureAsk()
    let zero = newSeq[float64](8) # eight points: the least a verdict needs
    doAssert polarityOf(zero, true, false, ask).meanPhaseDeg == 180.0
    doAssert polarityOf(zero, false, false, ask).meanPhaseDeg == 0.0
    doAssert abs(polarityOf(newSeqWith(8, 180.0), true, false,
        ask).meanPhaseDeg) < 1e-9
    doAssert polarityOf(newSeqWith(8, NaN), false, false,
        ask).kind == pkUnclear

  block unclearReversed:
    # an unclear polarity of a ground force reversed for the analysis still says it was reversed,
    # and by whom; one not reversed says nothing of it (seen to fail: the two unclear lines left
    # without the reversal)
    let ask = SignatureAsk()
    var weak = newSeq[float64](40)
    for i in 0 ..< weak.len: weak[i] = float64(i * 97 mod 360)
    for (phases, why) in [(newSeqWith(8, NaN), "no part of the sweep"), (weak, "weakly")]:
      let mine = polarityOf(phases, true, true, ask)
      doAssert mine.kind == pkUnclear and why in mine.line, mine.line
      doAssert mine.line.endsWith("; reversed for the analysis, as you chose"), mine.line
      let auto = polarityOf(phases, true, false, ask)
      doAssert auto.line.endsWith("; reversed for the analysis by the Automatic polarity"),
        auto.line
      doAssert "reversed" notin polarityOf(phases, false, false, ask).line

  echo "tsigvib: ok"

when isMainModule:
  main()
