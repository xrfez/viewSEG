## Every door into a Vibrator window, one row each: whose 100 % force and drive the window
## holds there, and what a click in it writes to the user's settings (5000 / 70 % before).
## A sweep's window leaves them alone on every click; a SEG-Y window's clicks are the user's own.
## Without the owner taken where a window's numbers are asked, a sweep opened on a trace,
## moved to or restored frozen counts as the user's, and Details writes its values.
## Without the owner given where an empty window is named for a sweep, what is typed or
## reset in a window opened with no trace reaches settings.nif, also after a restart.
## With the owner taken before the file is held, a busy SEG-Y file leaves a sweep's values
## marked as the user's.
## The sweep a window names follows its file at the same place. Taken before the file is held,
## a sweep's window held up by a busy SEG-Y file loses the clock in its title and the sweep an
## agent reads, and a SEG-Y window held up by a busy sweep gains them. Not taken where a
## correlation says why it draws nothing, that window never names its sweep.

import std/[assertions, json, math, options, os, sequtils, strutils]
import viewSEG/core/[layouts, persist, plotoptions, project, settings, state]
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

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)
  result.keepLayoutsIn(config, [])
  result.keepSettingsIn(config, loadSettings(config / SettingsFileName))

proc change(st: var AppState; params: AnalysisParams; frozen: bool; origin = coWindow) =
  # The command owns its options: `params` may be the window's own, which `apply` replaces.
  var cmd = Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotFrozen: frozen, origin: origin)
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

func builtIn(o: VibratorOptions): bool = o.forceHundredPct.isNaN and o.targetPct == 100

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
  discard st.jobs.submit(JobSpec(title: "Needs the file", exclusive: @[path],
    cancellable: true), proc (ctx: JobContext) {.gcsafe.} = discard)
  let (file, title, sweep) = (st.plots[0].file, st.plots[0].title, st.agentSweep)
  doAssert sweep.isNil != ("04:05:" in title), "only a sweep's window names a sweep: " & title
  st.change(st.plots[0].params, frozen = false)
  doAssert st.plots[0].file == file and st.plots[0].traces.len > 0, "the busy file was taken"
  doAssert st.plots[0].title == title, "held up, the title became: " & st.plots[0].title
  doAssert st.agentSweep == sweep, "held up, an agent no longer reads the window's own sweep"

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
  doAssert st.user.has(5000, 70)
  st.arrive(door, f, config, project)
  let frozen = st.plots[0].frozen
  doAssert st.plots[0].forces == (if sweeps: foSignature else: foUser), name & ": the owner"
  let held = st.plots[0].params
  let unset = held.forceHundredPct.isNaN and held.targetPct.isNaN
  doAssert (if sweeps: unset else: held.has(5000, 70)), name & ": what the window holds"
  for origin in [coAgent, coWindow]:
    var params = st.plots[0].params
    params.details = not params.details
    st.change(params, frozen, origin)
    doAssert st.plots[0].params.details == params.details, name & ": Details was refused"
    doAssert st.user.has(5000, 70), name & ": Details from " & $origin
  var typed = st.plots[0].params
  (typed.forceHundredPct, typed.targetPct) = (900.0, 80.0)
  if sweeps and st.plots[0].traces.len > 0: typed.forceHundredUnit = "counts"
  st.change(typed, frozen)
  doAssert st.plots[0].params.has(900, 80), name & ": the typed values were refused"
  doAssert (if sweeps: st.user.has(5000, 70) else: st.user.has(900, 80)), name & ": typed"
  st.change(st.plots[0].builtin(st.plots[0].params), frozen)
  doAssert (if sweeps: st.user.has(5000, 70) else: st.user.builtIn), name & ": Reset options"
  st.shutdown()
  down = true
  let disk = loadSettings(settingsFile).settings.plotOptions.vibrator
  doAssert (if sweeps: disk.has(5000, 70) else: disk.builtIn), name & ": settings.nif"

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
      var params = st.plots[0].params
      (params.forceHundredPct, params.targetPct) = (5000.0, 70.0)
      st.change(params, frozen = false)
    let saved = readFile(config / SettingsFileName)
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
