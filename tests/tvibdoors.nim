## Every door into a Vibrator window, one row each: whose 100 % force and drive the window
## holds there, and what a click in it writes to the user's settings (5000 / 70 % before).
## A sweep's window leaves them alone on every click; a SEG-Y window's clicks are the user's own.
## Without the owner taken where a window's numbers are asked, a sweep opened on a trace,
## moved to or restored frozen counts as the user's, and Details writes its values.
## Without the owner given where an empty window is named for a sweep, what is typed or
## reset in a window opened with no trace reaches settings.nif, also after a restart.
## With the owner taken before the file is held, a busy SEG-Y file leaves a sweep's values
## marked as the user's.
## Without protecting the weighted force on Reset, an empty sweep clears it in settings.nif.
## Without clearing the full force on open or follow, a sweep takes the user's weighted force.
## Without restoring the previous force after a refused follow, a busy file changes its source.
## Without keeping the force as held, a project restart loses the calibration's file and drive.
## Without updating the saved window on follow, a new profile force stays out of its layout.
## Without checking whether options changed, Freeze saves a temporary force set by a command.
##
## Field                    User window / settings.nif                 Sweep window
## forceHundredPct          Recorded GF box / typed, Reset clears      Sweep force or typed
## forceHundredWeighted     Made GF box / typed, Reset clears          Held if supplied by command
## targetPct                Target box / typed, Reset gives 100        Empty until set or seeded
## forceHundredUnit          Unit as given / axis on next new window   Unit as given
## forceHundredHow           Source note / window only                  Typed or Set from this sweep
## forceHundredFile          Source note / window only                  File where set
## forceHundredAtPct         Source note / window only                  Drive when set
## forceHundredVibrator      Source note / window only                  Vibrator where set, if known
## forceHundredSet           Set when given / window only              Set for pound-counts
## forceHundredSetKnown     Whether the set was recorded / window only Same
## forceHundredFromProfile   Source note / window only                  Whether seeded from profile
## reactionMassKg           Mass box / edit or Reset                   Shared, box where applicable
## baseplateMassKg           Mass box / edit or Reset                   Shared, box where applicable
## harmonics                Harmonics box / edit or Reset              Shared, or from project QC
## phaseShow                Phase choice / edit or Reset               Shared
## projectReference         Reference choice / edit or Reset           Shared
## rolesOpen                Roles toggle / edit or Reset               Shared
## details                  Details toggle / edit or Reset             Shared
## setupOpen                Legacy layout / command or Reset            Shared
## setupSet                 Legacy layout / command or Reset            Shared
## tops                     Reference top / edit or Reset              Shared plus project tops
## qcWindowMs               QC window / edit or Reset                  Shared, or from project QC
## qc.avgPhaseDeg           Average phase limit / edit or Reset        Shared, or from project QC
## qc.peakPhaseDeg          Peak phase limit / edit or Reset           Shared, or from project QC
## qc.avgDistortionPct      Average distortion limit / edit or Reset   Shared, or from project QC
## qc.peakDistortionPct     Peak distortion limit / edit or Reset      Shared, or from project QC
## qc.avgForcePct           Average force limit / edit or Reset        Shared, or from project QC
## qc.peakForcePct          Peak force limit / edit or Reset           Shared, or from project QC
## qc.sweepMatchPct         Same sweep limit / edit or Reset            Shared, or from project QC
## qc.sweepDelaySamples     Delay limit / edit or Reset                 Shared, or from project QC
##
## Details remembers the other shared options as held. An agent's command changes settings
## in effect for the run. A sweep's force, drive and provenance never enter settings.nif.
## Each row's held values and owner round-trip in the project layout. The project QC profile
## separately remembers edits from a live sweep and the weights and made force of converters.
## The sweep a window names follows its file at the same place. Taken before the file is held,
## a sweep's window held up by a busy SEG-Y file loses the clock in its title and the sweep an
## agent reads, and a SEG-Y window held up by a busy sweep gains them. Not taken where a
## correlation says why it draws nothing, that window never names its sweep.
## With the busy-file test hold left in place, the row's shutdown cannot close the file.

import std/[assertions, json, math, options, os, sequtils, strutils]
import viewSEG/core/app/plotbook
from viewSEG/core/jobs import holdsLeft
import viewSEG/core/[compare, layouts, log, persist, plotoptions, project, settings, state,
    vibprofile]
from viewSEG/core/vibdocs import shownHundredValue
from viewSEG/remote/tools import Frontend, stateReport
import utils/[fixtures, sigfiles, steps, vibfiles, waiting]

type
  Door = enum
    traceSweep = "opened on a sweep's trace"
    traceVib = "opened on a .vib's trace"
    traceSegy = "opened on a SEG-Y trace"
    emptySweep = "opened empty on a sweep"
    emptySegy = "opened empty on SEG-Y"
    emptySweepFilled = "opened empty on a sweep, a trace selected"
    emptySegyToSweep = "opened empty on SEG-Y, a sweep shown"
    sweepToSegy = "moved from a sweep to SEG-Y"
    segyToSweep = "moved from SEG-Y to a sweep"
    sweepToSweep = "moved from a sweep to another"
    sweepRefused = "a sweep's, refused by a record without auxiliary traces"
    segyRefused = "a SEG-Y window refused by such a record"
    sweepBusy = "a sweep's, held up by a busy SEG-Y file"
    segyBusy = "a SEG-Y window held up by a busy sweep"
    sweepClosed = "a sweep's, its file closed"
    restoredSweep = "restored, a sweep's, no file yet"
    restoredSweepShown = "restored, its sweep shown"
    restoredSweepToSegy = "restored, a sweep's, SEG-Y shown"
    restoredFrozen = "restored frozen, its sweep opened"
    restoredSegy = "restored, a SEG-Y window, no file yet"
    restoredEmptySweep = "restored, opened empty on a sweep"

  Files = object
    four, noAux, sweep, other, vib: string

const
  Restored = {restoredSweep..restoredEmptySweep}
  Sweeps = {traceSweep, traceVib, emptySweep, emptySweepFilled, emptySegyToSweep, segyToSweep,
    sweepToSweep, sweepRefused, sweepBusy, sweepClosed, restoredSweep, restoredSweepShown,
    restoredFrozen, restoredEmptySweep} ## the doors behind which the window holds a sweep's
  UserOptions = VibratorOptions(forceHundredPct: 5000, forceHundredWeighted: 6000,
    targetPct: 70, reactionMassKg: 3100, baseplateMassKg: 1600, harmonics: 7,
    phaseShow: psSigned, projectReference: false, rolesOpen: true, details: true,
    setupOpen: true, setupSet: true, tops: @[TopFrequency(reference: "ref", hz: 82)],
    qcWindowMs: 450, qc: QcLimits(avgPhaseDeg: 6, peakPhaseDeg: 11, avgDistortionPct: 31,
      peakDistortionPct: 61, avgForcePct: 91, peakForcePct: 121, sweepMatchPct: 2,
      sweepDelaySamples: 3))

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)
  result.keepLayoutsIn(config, [])
  result.keepSettingsIn(config, loadSettings(config / SettingsFileName))

proc change(st: var AppState; params: AnalysisParams; frozen: bool; origin = coWindow;
    reset = false) =
  # The command owns its options: `params` may be the window's own, which `apply` replaces.
  var cmd = Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotFrozen: frozen, origin: origin,
    resetOptions: reset)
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

func same(a, b: VibratorOptions): bool =
  PlotOptions(vibrator: a) == PlotOptions(vibrator: b)

func calibration(p: AnalysisParams): AnalysisParams =
  AnalysisParams(forceHundredPct: p.forceHundredPct, forceHundredWeighted: p.forceHundredWeighted,
    targetPct: p.targetPct, forceHundredUnit: p.forceHundredUnit,
    forceHundredHow: p.forceHundredHow, forceHundredFile: p.forceHundredFile,
    forceHundredAtPct: p.forceHundredAtPct,
    forceHundredVibrator: p.forceHundredVibrator, forceHundredSet: p.forceHundredSet,
    forceHundredSetKnown: p.forceHundredSetKnown,
    forceHundredFromProfile: p.forceHundredFromProfile)

proc checkLayout(st: AppState; name: string) =
  var book: PlotBookState
  var log = initMessageLog()
  doAssert book.update(st.spectra, st.plots, none(CompareOptions), log)
  var problems: seq[string] = @[]
  let layout = readLayout(layoutDocument(Layout(plots: book.book)), "layout.nif", problems)
  let back = book.restore(layout.plots, startup = true).plots[0]
  let w = st.plots[0]
  doAssert problems.len == 0, name & ": " & $problems
  doAssert back.forces == w.forces, name & ": project force owner"
  doAssert back.params.calibration == w.params.calibration, name & ": project calibration"
  doAssert back.params.optionsOf(avVibrator) == w.params.optionsOf(avVibrator),
    name & ": project plot options"

proc openOn(st: var AppState; trace = true) =
  ## A Vibrator window on the first trace of the file on show, or with no trace.
  var cmd = Command(kind: ckOpenPlot, plotView: avVibrator)
  if trace: cmd.plotTraces = @[st.sessions[st.shownFile(st.findPanel(MainPanel))].base]
  st.apply cmd
  doAssert st.plots.len == 1
  if trace: doAssert st.settle(st.answered)
  else: doAssert st.plots[0].traces.len == 0 and st.plots[0].result.awaiting

proc agentSweep(st: AppState): JsonNode =
  ## The sweep an agent's state gives for the window; nil when it gives none.
  let answer = parseJson(st.stateReport(Frontend(), """{"parts":["plots"]}"""))
  parseJson(answer["content"][0]["text"].getStr)["plots"][0]{"sweep"}

proc holdUp(st: var AppState; path: string) =
  ## Unfreezes the window while a job needs `path`, the file on show, to itself. The window
  ## stays of the file it shows: its name, its title and the sweep an agent reads.
  doAssert st.jobs.hold(path)
  defer: discard st.jobs.release(path)
  discard st.jobs.submit(JobSpec(title: "Needs the file", exclusive: @[path],
    cancellable: true), proc (ctx: JobContext) {.gcsafe.} = discard)
  let (file, title, sweep) = (st.plots[0].file, st.plots[0].title, st.agentSweep)
  let force = st.plots[0].params.calibration
  doAssert sweep.isNil != ("04:05:" in title), "only a sweep's window names a sweep: " & title
  st.change(st.plots[0].params, frozen = false)
  doAssert st.plots[0].file == file and st.plots[0].traces.len > 0, "the busy file was taken"
  doAssert st.plots[0].title == title, "held up, the title became: " & st.plots[0].title
  doAssert st.agentSweep == sweep, "held up, an agent no longer reads the window's own sweep"
  doAssert st.plots[0].params.calibration == force, "the busy file changed the window's force"

proc arrive(st: var AppState; door: Door; f: Files; config, project: string) =
  ## Brings the one Vibrator window of `st` through `door`.
  template restart() =
    st.shutdown()
    st = start(config)
    st.openStartupProject(some(project), coWindow, @[])
    doAssert st.settle(st.project.dir == project and st.referencesLoaded)
    doAssert st.plots.len == 1 and st.plots[0].traces.len == 0
  case door
  of traceSweep, sweepToSegy, sweepToSweep, sweepRefused, sweepClosed, sweepBusy,
      restoredSweep, restoredSweepShown, restoredSweepToSegy, restoredFrozen:
    if door == sweepBusy: st.show(f.four)
    st.show(f.sweep)
    st.openOn()
    case door
    of sweepToSegy:
      st.show(f.four)
      doAssert st.settle(st.answered and not st.plots[0].sweep.given)
    of sweepToSweep:
      st.show(f.other)
      doAssert st.settle(st.answered and st.plots[0].file == f.other.extractFilename)
    of sweepRefused:
      st.show(f.noAux)
      doAssert st.settle(st.plots[0].traces.len == 0)
    of sweepClosed:
      st.apply Command(kind: ckClose, file: st.sessions[^1].id)
      doAssert st.sessions.len == 0 and st.plots[0].traces.len > 0
    of sweepBusy:
      st.change(st.plots[0].params, frozen = true)
      st.show(f.four)
      st.holdUp(f.four)
    of restoredSweep: restart()
    of restoredSweepShown, restoredSweepToSegy:
      restart()
      st.show(if door == restoredSweepShown: f.sweep else: f.four)
      doAssert st.settle(st.answered and st.plots[0].traces.len > 0)
    of restoredFrozen:
      st.change(st.plots[0].params, frozen = true)
      restart()
      st.show(f.sweep)
      doAssert st.settle(st.answered and st.plots[0].restore == srNone and
        st.plots[0].traces.len > 0)
    else: discard
  of traceVib:
    st.show(f.vib)
    st.openOn()
  of traceSegy, segyToSweep, segyRefused, segyBusy, restoredSegy:
    st.show(f.sweep) # a signature file is in play behind every door
    st.show(f.four)
    st.openOn()
    case door
    of segyToSweep:
      st.show(f.sweep)
      doAssert st.settle(st.answered and st.plots[0].sweep.given)
    of segyRefused:
      st.show(f.noAux)
      doAssert st.settle(st.plots[0].traces.len == 0)
    of segyBusy:
      st.change(st.plots[0].params, frozen = true)
      st.show(f.sweep)
      st.holdUp(f.sweep)
    of restoredSegy: restart()
    else: discard
  of emptySweep, emptySweepFilled, restoredEmptySweep:
    st.show(f.sweep)
    st.openOn(trace = false)
    if door == emptySweepFilled:
      st.apply Command(kind: ckSelect, traces: @[st.sessions[^1].base], mode: smReplace)
      doAssert st.settle(st.answered and st.plots[0].traces.len > 0)
    elif door == restoredEmptySweep: restart()
  of emptySegy, emptySegyToSweep:
    st.show(f.four)
    st.openOn(trace = false)
    if door == emptySegyToSweep:
      st.show(f.sweep)
      doAssert st.settle(st.answered and st.plots[0].traces.len > 0)

proc row(door: Door; f: Files; config, project: string) =
  ## One row of the table: through the door, then an agent's command, Details, a typed force
  ## and drive, and Reset options; the settings are read after each, and from disk at the end.
  let settingsFile = config / SettingsFileName
  let name = $door & (if project.len > 0: ", in a project" else: ", without a project")
  let sweeps = door in Sweeps
  var st = start(config)
  var down = false
  defer:
    if not down: st.shutdown()
  if project.len > 0:
    st.apply Command(kind: ckNewProject, projectPath: project)
    doAssert st.settle(st.project.dir == project)
  doAssert st.user.same(UserOptions), name & ": initial settings"
  st.arrive(door, f, config, project)
  let frozen = st.plots[0].frozen
  doAssert st.plots[0].forces == (if sweeps: foSignature else: foUser), name & ": the owner"
  let held = st.plots[0].params
  var expected = UserOptions
  if sweeps:
    (expected.forceHundredPct, expected.forceHundredWeighted, expected.targetPct) = (NaN, NaN, NaN)
  doAssert held.optionsOf(avVibrator).vibrator.same(expected), name & ": what the window holds"
  let expectedForce = PlotOptions(vibrator: expected).applied(avVibrator, AnalysisParams())
  doAssert held.calibration == expectedForce.calibration, name & ": initial calibration"
  for weighted in [false, true]:
    let shown = shownHundredValue(held, weighted, sweeps, NaN)
    doAssert (if sweeps: shown.isNaN else: shown == (if weighted: 6000.0 else: 5000.0)),
      name & ": force box"
  var wanted = UserOptions
  var kept = UserOptions
  for origin in [coAgent, coWindow]:
    var params = st.plots[0].params
    params.details = not params.details
    st.change(params, frozen, origin)
    expected.details = params.details
    wanted.details = params.details
    doAssert st.plots[0].params.optionsOf(avVibrator).vibrator.same(expected),
      name & ": Details changed another option"
    doAssert st.user.same(wanted), name & ": Details from " & $origin
    if origin == coWindow:
      if sweeps: kept.details = wanted.details
      else: kept = wanted
    doAssert st.keptSettings.plotOptions.vibrator.same(kept), name & ": saved Details"
    let n = if origin == coAgent: 1.0 else: 2.0
    if st.plots[0].traces.len == 0:
      # a force given to a window with no trace would be lost at its first one: refused
      let had = st.plots[0].params
      var given = had
      (given.forceHundredPct, given.forceHundredWeighted, given.targetPct) =
        (900 + n, 800 + n, 80 + n)
      st.change(given, frozen, origin)
      doAssert st.plots[0].params == had, name & ": a force given with no trace was taken"
    else:
      (expected.forceHundredPct, expected.forceHundredWeighted, expected.targetPct) =
        (900 + n, 800 + n, 80 + n)
      (params.forceHundredPct, params.forceHundredWeighted, params.targetPct) =
        (expected.forceHundredPct, expected.forceHundredWeighted, expected.targetPct)
      params.forceHundredUnit = if door == traceVib: "pound-counts" else: "counts"
      params.forceHundredHow = hhSweep
      st.change(params, frozen, origin)
      let w = st.plots[0]
      expected.forceHundredRecordedOrigin = HundredOrigin(how: hhSweep, file: w.file,
        atPct: params.targetPct, vibrator: st.vibratorOf(w))
      if not sweeps:
        wanted = expected
        if origin == coWindow: kept = expected
      doAssert w.params.optionsOf(avVibrator).vibrator.same(expected), name & ": typed options"
      (params.forceHundredFile, params.forceHundredAtPct, params.forceHundredVibrator) =
        (w.file, params.targetPct, st.vibratorOf(w))
      doAssert w.params.calibration == params.calibration, name & ": typed calibration"
      doAssert st.user.same(wanted), name & ": typed from " & $origin
      doAssert st.keptSettings.plotOptions.vibrator.same(kept), name & ": saved typed options"
      if project.len > 0: st.checkLayout(name)
  st.change(st.plots[0].builtin(st.plots[0].params), frozen, reset = true)
  var reset = AnalysisParams()
  wanted = VibratorOptions()
  if sweeps:
    reset.targetPct = NaN
    (wanted.forceHundredPct, wanted.forceHundredWeighted, wanted.targetPct) = (5000.0, 6000.0, 70.0)
  doAssert st.plots[0].params.calibration == reset.calibration, name & ": Reset calibration"
  doAssert st.plots[0].params.optionsOf(avVibrator) == reset.optionsOf(avVibrator),
    name & ": Reset window options"
  doAssert st.user.same(wanted), name & ": Reset options"
  if project.len > 0: st.checkLayout(name)
  st.shutdown(wait = Patience)
  down = true
  doAssert st.jobs.holdsLeft == 0, name & ": shutdown left file holds"
  let disk = loadSettings(settingsFile).settings.plotOptions.vibrator
  doAssert disk.same(wanted), name & ": settings.nif"

proc main*() =
  installSteps()
  withFixtures fx:
    let config = fx.dir / "config"
    let f = Files(four: fx.vibFourSegy, noAux: fx.manyTracesSegy(48, 512),
      sweep: datFile(fx.dir / "data", "0043_20010203T040507.789000000Z.dat"),
      other: datFile(fx.dir / "data", "0044_20010203T040607.789000000Z.dat"),
      vib: vibFile(fx.dir / "data", "0045_20010203T040707.789000000Z.vib"))
    block theUsersOwn:
      var st = start(config)
      defer: st.shutdown()
      st.apply Command(kind: ckOpenPlot, plotView: avVibrator)
      doAssert st.plots.len == 0, "a window opened with no file on show"
      st.show(f.four)
      st.openOn()
      let params = PlotOptions(vibrator: UserOptions).applied(avVibrator, st.plots[0].params)
      st.change(params, frozen = false)
    let saved = readFile(config / SettingsFileName)
    block resetEmptySweep:
      var st = start(config)
      defer: st.shutdown()
      st.show(f.sweep)
      st.openOn(trace = false)
      st.change(st.plots[0].builtin(st.plots[0].params), frozen = false, reset = true)
      doAssert st.user.forceHundredWeighted == 6000, "Reset in an empty sweep lost weighted force"
    block agentForceThenSweep:
      writeFile(config / SettingsFileName, saved)
      block edit:
        var st = start(config)
        defer: st.shutdown()
        st.show(f.four)
        st.openOn()
        var params = st.plots[0].params
        (params.forceHundredPct, params.forceHundredWeighted, params.targetPct) =
          (111.0, 222.0, 65.0)
        st.change(params, frozen = false, origin = coAgent)
        doAssert st.user.forceHundredWeighted == 222, "temporary user force was refused"
        st.change(st.plots[0].params, frozen = true)
        doAssert st.plots[0].frozen and st.keptSettings.plotOptions.vibrator.same(UserOptions),
          "Freeze saved the agent's temporary user force"
        st.change(st.plots[0].params, frozen = false)
        st.show(f.sweep)
        doAssert st.settle(st.answered and st.plots[0].forces == foSignature)
        params = st.plots[0].params
        params.details = not params.details
        st.change(params, frozen = false)
        doAssert st.user.forceHundredWeighted == 222, "Details changed the temporary force"
      let kept = loadSettings(config / SettingsFileName).settings.plotOptions.vibrator
      var expected = UserOptions
      expected.details = false
      doAssert kept.same(expected), "sweep Details saved the agent's temporary user force"
    block agentOpenSweep:
      writeFile(config / SettingsFileName, saved)
      var st = start(config)
      defer: st.shutdown()
      st.show(f.sweep)
      st.apply Command(kind: ckOpenPlot, plotView: avVibrator, origin: coAgent,
        plotTraces: @[st.sessions[^1].base], plotParams: AnalysisParams(forceHundredPct: 900,
          forceHundredUnit: "counts", forceHundredWeighted: 800, targetPct: 65))
      doAssert st.plots.len == 1 and st.plots[0].forces == foSignature
      let p = st.plots[0].params
      doAssert p.forceHundredPct == 900 and p.forceHundredWeighted == 800 and
        p.targetPct == 65 and p.forceHundredUnit == "counts", "explicit sweep force was lost"
      doAssert st.user.same(UserOptions)
    block followsProfile:
      let project = fx.dir / "FollowedProfile"
      block:
        var st = start(config)
        defer: st.shutdown()
        st.apply Command(kind: ckNewProject, projectPath: project)
        doAssert st.settle(st.project.dir == project)
        st.show(f.sweep)
        st.openOn()
        doAssert st.plots[0].params.forceHundredPct.isNaN
        st.apply Command(kind: ckVibProfile, vibProfile: VibQcProfile(forceHundredPct: 750,
          forceHundredUnit: "counts", hundredAtPct: 65, hundredFile: f.sweep.extractFilename))
        st.show(f.other)
        doAssert st.settle(st.answered and st.plots[0].file == f.other.extractFilename)
        doAssert st.plots[0].params.forceHundredPct == 750, "the window missed the profile force"
      let kept = readFile(project / ProjectLayoutName)
      doAssert "(forceHundredPct 750" in kept, "the following window's layout missed the profile"
    var projects = 0
    for door in Door:
      for inProject in [true, false]:
        if inProject or door notin Restored: # a window is restored with its project only
          writeFile(config / SettingsFileName, saved)
          inc projects
          row(door, f, config, if inProject: fx.dir / ("Project" & $projects) else: "")
    block theSweepNamed:
      # a correlation without a reference draws nothing, and is still of the file it names
      var st = start(config)
      defer: st.shutdown()
      st.show(f.sweep)
      st.apply Command(kind: ckOpenPlot, plotView: avCorrelation,
        plotTraces: @[st.sessions[^1].base])
      doAssert st.plots.len == 1 and st.plots[0].asks == 0 and st.plots[0].result.problem.len > 0
      doAssert st.plots[0].sweep.given and "04:05:" in st.plots[0].title,
        "a correlation of a sweep does not name it: " & st.plots[0].title
      st.show(f.four)
      doAssert st.plots[0].file == f.four.extractFilename and st.plots[0].asks == 0
      doAssert not st.plots[0].sweep.given, "a correlation of SEG-Y names the sweep it left"

when isMainModule: main()
