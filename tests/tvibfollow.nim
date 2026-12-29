## Every direction the folder's Vibrator QC gives is followed here with the commands the windows
## send, on real files of the kind it stands beside: the row is then judged, or it names the next
## thing that is missing. The folder runs hold converted SEG-Y files only, `.dat` files, `.vib`
## files, or a mixture.
##
## Seen to fail: with a converted SEG-Y window's limits not kept for the project (`limitsMoved`
## in `keepSweepProfile`), "sgy: the direction starts no profile"; with the profile's
## direction sending to a `.dat` or `.vib` sweep, "the direction names a kind"; with the limits'
## direction removed, "a limit that makes no verdict is offered";
## with an entry's `missing` flag not asked (`referenceChoice`), "Run is offered without the
## reference's file"; with the run's own word on a lost file given no direction, "the row does not
## say where to choose another"; with one kind named for every row, "the row names another kind"; with no
## word on the target beside the `.dat`'s scale, "the scale alone"; with a
## measurement not asked for, "a dead ground force is told to set a force"; with the ground force's direction
## removed, "neither the role nor the masses"; with the mixed folder's advice removed, "the scales
## of both kinds"; with the report's bare sentence searched, "the filter hides"; with the
## limits' direction saying "change one", "a limit that makes no verdict is offered".
## With the force note always given, "both force limits are off". With the made force asked
## of the judge switch alone, "the force that is judged is not named". With the recorded-force
## prompt used for both, "the verdict asks for the recorded force".
## Without trace selection in the target setup instructions, "the target force direction left
## out selecting a trace".

import std/[assertions, math, os, strutils]
import parseSSDAT
import viewSEG/core/[analysis, reportrun, settings, state, units, vibdocs,
  vibfolderconf, vibfolderjobs, vibfolderqc, vibjudge]
import viewSEG/view/vibfolderwords
import utils/[chosenref, fixtures, gfsynth, sigfiles, vibsynth, waiting]

const Samples = 6000

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); cond))

proc sessionOf(st: AppState; path: string): int =
  result = -1
  for i, s in st.sessions:
    if s.path == path: result = i

proc started(dir: string): AppState =
  createDir(dir / "config")
  result = initAppState()
  result.keepSettingsIn(dir / "config", loadSettings(dir / "config" / "settings.nif"))
  result.apply Command(kind: ckNewProject, projectPath: dir / "job", projectName: "Job")
  doAssert result.settle(result.inProject)

proc window(st: var AppState; path: string): int =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessionOf(path) >= 0 and st.panel(MainPanel).laidOut and
    st.jobs.active.len == 0)
  st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
    plotTraces: @[st.sessions[st.sessionOf(path)].base], plotParams: AnalysisParams())
  result = st.plots.high
  doAssert st.settle(st.plots[result].result.gen > 0 and not st.plots[result].waiting and
    (st.plots[result].result.plots.len > 0 or st.plots[result].result.problem.len > 0))

proc change(st: var AppState; w: int; p: AnalysisParams) =
  ## Sends `p`; a window that already shows it measures nothing again.
  if p != st.plots[w].params:
    let before = st.plots[w].result.gen
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p, origin: coWindow)
    doAssert st.settle(st.plots[w].result.gen > before and not st.plots[w].waiting)

template edit(st: var AppState; path: string; body: untyped) =
  ## Opens a Vibrator window on `path`, changes its options `p` in `body` and closes it.
  block:
    let w = st.window(path)
    var p {.inject.} = st.plots[w].params
    body
    st.change(w, p)
    st.apply Command(kind: ckClosePlot, plot: st.plots[w].id)

proc enterTarget(st: var AppState; path: string) =
  st.edit(path):
    (p.targetPct, p.targetTyped) = (60.0, true)

proc setFromSweep(st: var AppState; path: string) =
  ## Target force (%) typed, then the button Set from this sweep, as the window sends them.
  let w = st.window(path)
  var p = st.plots[w].params
  if p.givenTarget(st.plots[w].forces).isNaN:
    (p.targetPct, p.targetTyped) = (60.0, true)
    st.change(w, p)
    p = st.plots[w].params
  let target = p.givenTarget(st.plots[w].forces)
  doAssert st.plots[w].setHundredWhyNot(target) == "", st.plots[w].setHundredWhyNot(target)
  let value = st.plots[w].hundredFromSweep(target)
  if st.plots[w].judgedWeighted:
    (p.forceHundredWeighted, p.forceHundredWeightedOrigin) = (value, HundredOrigin(how: hhSweep))
  else:
    (p.forceHundredPct, p.forceHundredUnit) = (value, unitOfLabel(st.plots[w].judgedForceAxis))
    (p.forceHundredHow, p.forceHundredFile) = (hhSweep, "")
  st.change(w, p)
  st.apply Command(kind: ckClosePlot, plot: st.plots[w].id)

proc setScale(st: var AppState; dat = NaN; vib = NaN) =
  ## The Force scale box of a `.dat` or `.vib` window.
  var s = st.settings
  if not dat.isNaN: s.forceScale.datCountsPerLbf = dat
  if not vib.isNaN: s.forceScale.vibAccMvPerCount = vib
  st.apply Command(kind: ckSettings, settings: s, origin: coWindow)

proc judged(st: var AppState; folder: string): FolderTable =
  ## The folder's run, listing and judging, with the configuration in force.
  let config = vibQcConfig(st)
  doAssert config.blocked.len == 0, config.blocked
  let serial = st.folderRun(frVibrator).serial
  st.apply Command(kind: ckRunVibratorQc, vibFolder: folder)
  doAssert st.settle(st.folderRun(frVibrator).serial > serial and
    st.folderRun(frVibrator).stage notin {rsListing, rsRunning})
  doAssert st.folderRun(frVibrator).stage == rsDone, $st.folderRun(frVibrator).stage
  FolderQcSink(st.folderRun(frVibrator).sink).result

proc rowOf(t: FolderTable; path: string): FolderRow =
  for row in t.rows:
    if row.path == path: return row
  doAssert false, "no row for " & path

proc rowOf(st: var AppState; path: string): FolderRow =
  ## The row of `path` in a run of its folder made now.
  st.judged(path.parentDir).rowOf(path)

proc said(row: FolderRow): string = sentenceOf(row)

proc complete(row: FolderRow): bool =
  ## Whether the row is judged, its force too, and no direction is left.
  row.outcome == foJudged and row.verdict != qvNotJudged and row.forceWhy.len == 0 and
    row.said == row.sentence

proc tone(gain: float64): seq[int32] =
  result = newSeq[int32](Samples)
  for i in 0 ..< Samples:
    let t = float64(i) / 1000.0
    result[i] = int32(gain * 6000.0 * sin(2 * PI * (8.0 * t + 12.0 * t * t)))

proc datSweep(dir, name: string; noQc = false): string =
  var s = SynthDat(samples: Samples, noQc: noQc)
  s.data[dcReference] = tone(1)
  s.data[dcMass] = tone(0.5)
  s.data[dcBaseplate] = tone(0.5)
  datFile(dir, name, s)

proc segySweep(dir, name: string; dead = false): string =
  createDir(dir)
  result = dir / name
  var c = converterOf()
  if dead:
    for x in c.record.mitems: x = 0
  writeVibSegy(result, [c.reference, c.mass, c.plate, c.record], 1.0, [21'i16, 19, 18, 20])

proc main*() =
  block profileOfAnySweep:
    # "open any sweep in Vibrator signature, choose Limits... and change one"
    for kind in ["dat", "vib", "sgy"]:
      withFixtures fx:
        let path = case kind
          of "dat": datSweep(fx.dir / "sweeps", "a.dat")
          of "vib": vibFile(fx.dir / "sweeps", "a.vib")
          else: segySweep(fx.dir / "sweeps", "a.sgy")
        var st = started(fx.dir)
        doAssert vibQcConfig(st).blocked == NeedLimit and "open any sweep" in NeedLimit and
          "Limits..." in NeedLimit, kind & ": the direction names a kind: " &
          vibQcConfig(st).blocked
        # the limits the window opens with are not the project's until one is changed
        st.edit(path): discard
        doAssert vibQcConfig(st).blocked == NeedLimit, kind & ": looking started a profile"
        for degrees in [40.0, 41.0]:
          st.edit(path): p.qc.avgPhaseDeg = degrees
          doAssert vibQcConfig(st).blocked == "" and
            vibQcConfig(st).profile.limits.avgPhaseDeg == degrees,
            kind & ": the direction starts no profile"
        doAssert st.rowOf(path).verdict != qvNotJudged, st.rowOf(path).said
        st.shutdown()

  block limitsOff:
    withFixtures fx:
      let folder = fx.dir / "sweeps"
      let paths = [datSweep(folder, "a.dat"), vibFile(folder, "b.vib"),
        segySweep(folder, "c.sgy")]
      const Off = QcLimits(avgPhaseDeg: NaN, peakPhaseDeg: NaN, avgDistortionPct: NaN,
        peakDistortionPct: NaN, avgForcePct: NaN, peakForcePct: NaN)
      var st = started(fx.dir)
      st.edit(paths[0]): p.qc = Off
      var t = st.judged(folder)
      for path in paths:
        let row = t.rowOf(path)
        doAssert "100 % force" notin row.sentence, "both force limits are off: " & row.sentence
        doAssert row.said.endsWith("change Average phase or another of the first six limits."),
          "a limit that makes no verdict is offered: " & t.rowOf(path).said
      st.edit(paths[2]):
        (p.qc.sweepMatchPct, p.qc.sweepDelaySamples) = (2.0, 3.0)
      t = st.judged(folder)
      for path in paths:
        doAssert t.rowOf(path).verdict == qvNotJudged and "QC limits are off" in t.rowOf(path).said
      for sweep in paths:
        st.edit(sweep): p.qc = Off
        st.edit(sweep): p.qc.avgPhaseDeg = 40
        t = st.judged(folder)
        for path in paths:
          let row = t.rowOf(path)
          doAssert row.verdict != qvNotJudged, row.said
          doAssert "100 % force" notin row.sentence, "both force limits are off: " & row.sentence
      st.shutdown()

  block referenceFileGone:
    withFixtures fx:
      let dat = datSweep(fx.dir / "sweeps", "a.dat")
      var st = started(fx.dir)
      st.edit(dat): p.qc.avgPhaseDeg = 40
      let w = st.window(dat)
      let trace = st.plots[w].traces[0]
      st.apply Command(kind: ckClosePlot, plot: st.plots[w].id)
      discard st.chooseStored(fx.dir / "refs", trace, "plan")
      doAssert vibQcConfig(st).referenceState == rfStored
      removeFile vibQcConfig(st).reference.path
      # the archive as it was last read: the run finds the file gone, and its rows say where
      let lost = st.rowOf(dat)
      doAssert lost.outcome == foProblem and
        "Choose another in View > Grids > Reference archive" in lost.said,
        "the row does not say where to choose another: " & lost.said
      # read again, the archive says so before a run
      st.apply Command(kind: ckListReferences)
      doAssert st.settle(st.jobs.active.len == 0 and st.references.entries[0].missing)
      doAssert vibQcConfig(st).blocked == ReferenceMissing,
        "Run is offered without the reference's file: " & vibQcConfig(st).blocked
      doAssert st.vibratorRunWhy(vibQcConfig(st)) == ReferenceMissing
      # "a trace of the record: each file's recorded reference"
      st.apply Command(kind: ckPilotReference, refFromRecord: PilotRule(name: "record pilot",
        aux: false, trace: 1, startMs: 0, spanMs: 200))
      doAssert st.settle(st.references.entries.len == 2)
      st.apply Command(kind: ckSelectReference, refId: st.references.entries[1].id)
      doAssert st.rowOf(dat).verdict != qvNotJudged, st.rowOf(dat).said
      # "choose another": a stored sweep
      st.apply Command(kind: ckSelectReference, refId: st.references.entries[0].id)
      doAssert vibQcConfig(st).blocked == ReferenceMissing
      let again = st.window(dat)
      discard st.chooseStored(fx.dir / "refs", st.plots[again].traces[0], "plan 2")
      doAssert st.rowOf(dat).outcome == foJudged, st.rowOf(dat).said
      st.shutdown()

  block datForce:
    withFixtures fx:
      let dat = datSweep(fx.dir / "scaled", "a.dat")
      var st = started(fx.dir)
      st.edit(dat): p.qc.avgPhaseDeg = 40
      let first = st.rowOf(dat).said
      doAssert "open a .dat sweep" in first and "Set from this sweep" in first,
        "the row names another kind: " & first
      doAssert first.find("enter Target force (%)") in 0 ..< first.find("counts per lbf"),
        "the scale alone: " & first
      # the scale, then what it says next
      st.setScale(dat = 8)
      let second = st.rowOf(dat).said
      doAssert "Set the target force: open a .dat sweep" in second, second
      doAssert "select a trace of the sweep, then enter Target force (%)" in second,
        "the target force direction left out selecting a trace: " & second
      st.enterTarget(dat)
      doAssert st.rowOf(dat).complete, st.rowOf(dat).said
      # a file with no target force of its own
      let bare = datSweep(fx.dir / "bare", "b.dat", noQc = true)
      doAssert "Set the 100 % force: open a .dat sweep" in st.rowOf(bare).said,
        st.rowOf(bare).said
      st.setFromSweep(bare)
      doAssert st.rowOf(bare).complete, st.rowOf(bare).said
      st.shutdown()
  block datForceNoScale:
    withFixtures fx:
      let dat = datSweep(fx.dir / "sweeps", "a.dat")
      var st = started(fx.dir)
      st.edit(dat): p.qc.avgPhaseDeg = 40
      st.setFromSweep(dat)
      doAssert st.rowOf(dat).complete, st.rowOf(dat).said
      st.shutdown()

  block vibForce:
    withFixtures fx:
      let vib = vibFile(fx.dir / "sweeps", "a.vib")
      var st = started(fx.dir)
      st.edit(vib): p.qc.avgPhaseDeg = 40
      let first = st.rowOf(vib).said
      doAssert "open a .vib sweep" in first and
        "set Force scale: accelerometer constant under Advanced" in first, first
      st.setScale(vib = 10)
      doAssert st.rowOf(vib).complete, st.rowOf(vib).said
      # a header with no hold-down weight
      var head = MadeUpHeader
      head.holdDownLb = 0
      let bare = vibFile(fx.dir / "bare", "b.vib", SynthVib(header: head))
      doAssert "Set the 100 % force: open a .vib sweep" in st.rowOf(bare).said,
        st.rowOf(bare).said
      st.setFromSweep(bare)
      doAssert st.rowOf(bare).complete, st.rowOf(bare).said
      st.shutdown()

  block segyForce:
    withFixtures fx:
      let sgy = segySweep(fx.dir / "sweeps", "c.sgy")
      let dat = datSweep(fx.dir / "other", "a.dat")
      var st = started(fx.dir)
      st.edit(dat): p.qc.avgPhaseDeg = 40
      let recorded = st.rowOf(sgy).said
      doAssert "open a converted SEG-Y sweep" in recorded, recorded
      st.setFromSweep(dat)
      doAssert st.rowOf(sgy).said == recorded, "a .dat's force judged the SEG-Y"
      st.setFromSweep(sgy)
      doAssert st.rowOf(sgy).complete, st.rowOf(sgy).said
      # the made ground force has its own
      st.edit(sgy):
        (p.reactionMassKg, p.baseplateMassKg) = (Wm, Wb)
        p.roles.judge = joWeighted
      let made = st.rowOf(sgy).said
      doAssert "made ground force's 100 % force: open a converted SEG-Y sweep" in made, made
      st.setFromSweep(sgy)
      doAssert st.rowOf(sgy).complete, st.rowOf(sgy).said
      st.shutdown()

  block mixedForce:
    # the project's one 100 % force, set on one kind, does not fit the other until both kinds
    # have their force scale
    withFixtures fx:
      let folder = fx.dir / "sweeps"
      let dat = datSweep(folder, "a.dat")
      let vib = vibFile(folder, "b.vib")
      var st = started(fx.dir)
      st.edit(dat): p.qc.avgPhaseDeg = 40
      st.setFromSweep(dat)
      var t = st.judged(folder)
      doAssert t.rowOf(dat).complete, t.rowOf(dat).said
      let other = t.rowOf(vib).said
      doAssert "open a .vib sweep" in other and "first set each kind's force scale" in other,
        "the scales of both kinds: " & other
      st.setScale(dat = 8, vib = 10)
      st.setFromSweep(vib)
      t = st.judged(folder)
      doAssert t.rowOf(dat).complete, t.rowOf(dat).said
      doAssert t.rowOf(vib).complete, t.rowOf(vib).said
      st.shutdown()

  block noGroundForce:
    withFixtures fx:
      let sgy = segySweep(fx.dir / "sweeps", "c.sgy")
      let dead = segySweep(fx.dir / "dead", "d.sgy", dead = true)
      let dat = datSweep(fx.dir / "other", "a.dat")
      var st = started(fx.dir)
      st.edit(dat): p.qc.avgPhaseDeg = 40
      let deadRow = st.rowOf(dead)
      doAssert deadRow.verdict == qvNotJudged and deadRow.forceWhy.len > 0, deadRow.sentence
      doAssert deadRow.said == deadRow.sentence,
        "a dead ground force is told to set a force: " & deadRow.said
      st.edit(sgy): p.roles.groundForce = -1
      let none = st.rowOf(sgy).said
      doAssert "assign GF in Roles" in none and "both masses in the settings wheel" in none,
        "neither the role nor the masses: " & none
      st.edit(sgy):
        (p.reactionMassKg, p.baseplateMassKg) = (Wm, Wb)
        p.forceHundredPct = 1000
      doAssert st.rowOf(sgy).verdict != qvNotJudged, st.rowOf(sgy).said
      # the force judged now is the made one, though "In the record" is still chosen: its
      # 100 % force is asked for, and no choice the window does not offer
      let made = st.rowOf(sgy)
      doAssert "made from mass and baseplate" in made.forceWhy,
        "the force that is judged is not named: " & made.forceWhy
      doAssert "100 % force for ground force made from M and B" in made.sentence and
        "the file's unit" notin made.sentence, "the verdict asks for the recorded force: " &
        made.sentence
      doAssert "Set the made ground force's 100 % force" in made.said and
        "choose Made" notin made.said, "the made force's direction: " & made.said
      st.edit(sgy): p.forceHundredWeighted = 1000
      doAssert st.rowOf(sgy).forceWhy == "", "the made 100 % force did not reach the judge"
      st.edit(sgy):
        p.forceHundredWeighted = NaN
        p.forceHundredPct = NaN
      st.edit(sgy): (p.reactionMassKg, p.baseplateMassKg) = (NaN, NaN)
      doAssert st.rowOf(sgy).said == none, st.rowOf(sgy).said
      st.edit(sgy): p.roles.groundForce = 3
      doAssert st.rowOf(sgy).verdict != qvNotJudged, st.rowOf(sgy).said
      st.shutdown()

  block noReference:
    withFixtures fx:
      let sgy = segySweep(fx.dir / "sweeps", "c.sgy")
      let dat = datSweep(fx.dir / "other", "a.dat")
      var st = started(fx.dir)
      st.edit(dat): p.qc.avgPhaseDeg = 40
      st.edit(sgy): p.roles.reference = -1
      let none = st.rowOf(sgy).said
      doAssert "assign Ref in Roles" in none and "Reference archive" in none, none
      st.edit(sgy): p.roles.reference = 0
      doAssert st.rowOf(sgy).verdict != qvNotJudged, st.rowOf(sgy).said
      # the other way: a stored sweep
      st.edit(sgy): p.roles.reference = -1
      let base = st.sessions[st.sessionOf(sgy)].base
      discard st.chooseStored(fx.dir / "refs", base, "plan")
      doAssert st.rowOf(sgy).verdict != qvNotJudged, st.rowOf(sgy).said
      st.shutdown()

  block filterOfTheShownSentence:
    let row = FolderRow(path: "a.dat", kind: sgDat, outcome: foJudged, verdict: qvPass,
      sentence: "PASS", forceWhy: "the force limits are not judged: no drive level is set",
      measures: @[FolderMeasure(limit: qlAvgPhase, measured: 1, bound: 5)])
    doAssert "Set the target force" in row.said
    doAssert filtered(FolderTable(rows: @[row]), "set the target FORCE",
      folderSentence).rows.len == 1, "the filter hides a row that shows the text"

when isMainModule:
  main()
  echo "tvibfollow: ok"
