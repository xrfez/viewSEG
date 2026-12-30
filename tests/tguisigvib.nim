## The Vibrator window on a signature file in the running program, headless, on synthetic
## sweeps:
##
## - a `.dat` whose ground force is opposite to the reference: the polarity line is drawn under
##   the verdict ending with "Roles..."; it opens the roles, where the ground force's polarity
##   combo reverses it for the analysis (the line then says so); the controller's table is
##   drawn; the force scale box is in the settings wheel, and once a scale is set the 100 %
##   force says where it comes from;
## - a `.vib` with its `.dat`: in the wheel the accelerometer set choice (pressing A makes it
##   the window's set), the weights line and the sentence that the scaled reference depends on
##   the hold-down weight, the controller's table "from the .dat of this sweep";
## - a folder of `.vib` files of three vibrators, one of them with other weights: the
##   difference is told under the verdict and the wheel carries a warning mark, in a second
##   window too; the wheel lists the weights per vibrator. With an incompatible reference the
##   closed wheel skips the folder scan and drops any findings from the earlier verdict;
## - the identity line (trigger time, controller, vibrator) is drawn on each, and a `.dat` that
##   tripped controller limits tells them under the verdict with their probable meanings;
## - the wheel's groups are those that apply: a signature file has no Masses group (a muted
##   line says why), only a `.vib` has the accelerometer set and the weights;
## - Reset options (in the wheel) on a `.dat`'s window leaves no drive level and no 100 %
##   force typed;
## - the target force first (`targetFirst`): with none typed Set from this sweep does nothing and
##   the line beside it says so; 60 typed and the button pressed straight from the box gives the
##   average over 60 %; 50 typed leaves the value and a line says to press the button again,
##   which gives the average over 50 %; the next sweep in the window and a new window have
##   the 50. The controller reports 30 %: a line says so on the sweep the value was set from,
##   not on the next sweep and not for a typed value. In the roles M's polarity is greyed,
##   GF's is not;
## - the 100 % force box grows with a long number typed in it (uismall-counts.png): a small
##   one, as the box shows the number applied (nine digits, so a long run of decimals).
##
## With `VIEWSEG_SCREENSHOTS` set, a picture of each step is saved there (synthetic files only).
##
## Seen to fail: with the polarity line not drawn, "no polarity line"; with the polarity combo's
## choice not reaching the window, "reversed in the roles" did not finish; with the findings
## kept in one list for every window, the second window's "told in a second window" did not
## finish; with Reset not told the window is a signature file's, the drive level came back as
## 100 ("Reset options keeps nothing typed"); with the box's width fixed, "the 100 % force box
## did not grow". Calling vibFindings without a verdict failed with "the closed wheel scanned
## the folder without a verdict". Updating findings only while judged failed with
## "the wheel kept a warning after the verdict was lost". With M's polarity offered on a `.dat`,
## "M's polarity can be chosen on a .dat"; with the button active on an empty target, "nothing
## says to type the target first". With the line of a target changed not drawn, "100 % is the
## average over 60 %" did not finish; with the controller's line drawn whatever file the value
## was set on, "the next sweep's controller is held against a value set on another sweep";
## drawn for a typed value too, "a typed 100 % force is said to be set from this sweep".
## Without the scale warning, a busy file showed its old numbers without saying so.

import std/[assertions, importutils, math, monotimes, options, os, strutils, times]
import parseSSDAT
import parseSSVIB
import viewSEG/core/[analysis, filelist, geometry, references, settings, state, vibdocs]
import viewSEG/ui/imgui/[app, plotwindows, vibsettings]
import utils/[fixtures, sigfiles, vibfiles, waiting]

var scaleGate: Gate

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc shown(f: FrameInfo; mark: string): bool = f.markOf(mark).size.x > 0

proc click(f: FrameInfo; mark: string) =
  let c = f.markOf(mark).centre
  f.moveMouse(c)
  f.pressMouse(c, true)
  f.pressMouse(c, false)

proc clickAtLeft(f: FrameInfo; mark: string) =
  ## A click at the left end of `mark`, away from a popover the settings wheel opens under
  ## the right (which grows with the groups it holds).
  let r = f.markOf(mark)
  let c = vec2(r.pos.x + 4, r.pos.y + r.size.y / 2)
  f.moveMouse(c)
  f.pressMouse(c, true)
  f.pressMouse(c, false)

type Step = object
  name: string
  act: proc (f: FrameInfo)
  done: proc (f: FrameInfo): bool

template step(list: var seq[Step]; stepName: string; actBody, doneBody: untyped) =
  ## One step: `actBody` runs once (`f` is the frame), `doneBody` is true when it is done.
  list.add Step(name: stepName,
    act: proc (f {.inject.}: FrameInfo) = actBody,
    done: proc (f {.inject.}: FrameInfo): bool = doneBody)

proc steps(file: string; tmp: string; list: seq[Step]; browse = ""; persist = false) =
  ## Runs `list` in order, each acting once when it is reached and done when its condition
  ## holds for a few frames; `file` is shown first (after `browse`, a folder, is listed).
  var at = 0
  var acted = false
  var wait = 0
  var browsed = browse.len == 0
  var shownFile = false
  let since = getMonoTime()
  var failed = ""
  proc onFrame(f: FrameInfo) =
    inc wait
    if f.index == 0: f.moveMouse(vec2(4, 4))
    if not browsed:
      f.apply Command(kind: ckBrowse, paths: @[browse])
      f.apply Command(kind: ckSubfolders, subfolders: true)
      browsed = true
    elif not shownFile:
      if browse.len == 0 or (not f.core.fileList.scanning and f.core.fileList.entries.len > 1):
        f.apply Command(kind: ckShowFile, panel: MainPanel, path: file)
        shownFile = true
    elif at < list.len:
      let s = list[at]
      if f.core.sessions.len > 0 and wait > 5:
        if not acted:
          if s.act != nil: s.act(f)
          (acted, wait) = (true, 0)
        elif wait > 10 and s.done(f):
          (at, acted, wait) = (at + 1, false, 0)
    else:
      f.stop()
    if overdue(f.index, 4000, since):
      failed = (if at < list.len: "step \"" & list[at].name & "\" did not finish; marks " &
        $[f.markOf("new plot 1.polarity"), f.markOf("new plot 1.fleet header"), f.markOf(
            "new plot 1.wheel"), f.markOf("new plot 1.controller"), f.markOf("new plot 1.reverse"),
          f.markOf("new plot 1.roles popover"), f.markOf("new plot 1.polarity GF")] &
        (if f.core.plots.len > 0:
          "; force target " & $f.markOf("new plot 1.force target") & ", waiting " &
          $f.core.plots[0].waiting & ", typed " & $f.core.plots[0].params.forceHundredPct &
          ", applied " & $f.core.plots[0].result.qc.hundredPct & ", problem \"" &
          f.core.plots[0].result.hundredProblem & "\" / \"" & f.core.plots[0].result.problem &
          "\"" else: "") else: "end")
      f.stop()
  let code = run(RunOptions(windowSize: (1500, 1000), theme: forceDark,
    userThemeDir: some(tmp / "no-user-themes"), indexCacheDir: some(tmp / "cache"),
    openPaths: (if browse.len == 0: @[file] else: @[]), onFrame: onFrame, persist: persist,
    configDir: some(tmp / "config"), logDir: some(tmp / "logs")))
  doAssert code == 0 and failed.len == 0, failed

proc main*() =
  let shots = getEnv("VIEWSEG_SCREENSHOTS")
  if shots.len > 0: createDir(shots)
  proc shoot(f: FrameInfo; name: string) =
    if shots.len > 0: doAssert f.savePng(shots / name), name
  const W = "new plot 1"
  withFixtures fx:
    var shortBox = 0'f32
    block dat:
      var d = SynthDat(samples: 12000)
      let ref0 = parseDat(synthDat(SynthDat(samples: 12000))).data[dcReference]
      d.data[dcReference] = ref0
      for (c, k) in [(dcMass, -0.25), (dcBaseplate, -0.125)]:
        d.data[c] = newSeq[int32](ref0.len)
        for i, v in ref0: d.data[c][i] = int32(round(k * float64(v)))
      let path = datFile(fx.dir / "dat", "0042_20010203T040506.789000000Z.dat", d)
      var list: seq[Step] = @[]
      list.step "the window opened":
        f.apply Command(kind: ckOpenPlot, plotView: avVibrator,
          plotTraces: @[f.core.sessions[0].base])
      do:
        f.shown(W & ".polarity") and f.shown(W & ".reverse") and f.shown(W & ".controller") and
          f.shown(W & ".wheel") and f.shown(W & ".verdict")
      list.step "the polarity line":
        doAssert f.core.plots[0].result.polarity.kind == pkOpposite,
          f.core.plots[0].result.polarity.line
        f.shoot("sigvib-dat.png")
        doAssert not f.shown(W & ".scrolls") and not f.shown(W & ".plots scroll"),
          "the plots are in view without scrolling, a .dat"
      do: true
      list.step "the roles popover":
        f.click(W & ".roles")
      do: f.shown(W & ".roles popover")
      list.step "the roles popover's picture":
        f.shoot("sigvib-dat-roles.png")
      do: true
      list.step "the roles popover closed":
        f.click(W & ".verdict")
      do: not f.shown(W & ".roles popover")
      list.step "the roles opened by the link":
        f.click(W & ".reverse")
      do: f.shown(W & ".roles popover") and f.shown(W & ".polarity GF")
      list.step "the polarity combo opened":
        f.click(W & ".polarity GF")
      do: f.shown(W & ".polarity GF reversed")
      list.step "reversed in the roles":
        f.click(W & ".polarity GF reversed")
      do:
        f.core.plots[0].params.roles.groundForcePolarity == poReversed and
          f.core.plots[0].result.polarity.reversed and f.shown(W & ".reverse")
      list.step "the choice is said":
        doAssert "as you chose" in f.core.plots[0].result.polarity.line,
          f.core.plots[0].result.polarity.line
        f.shoot("sigvib-dat-reversed.png")
      do: true
      list.step "the roles closed, the wheel opened":
        f.click(W & ".verdict")
      do: not f.shown(W & ".roles popover")
      list.step "the wheel opened":
        f.click(W & ".wheel")
      do:
        f.shown(W & ".advanced") and not f.shown(W & ".force scale") and
          f.shown(W & ".group Force") and
          f.shown(W & ".masses note") and not f.shown(W & ".group Masses") and
          not f.shown(W & ".set A") and not f.shown(W & ".group Weights from the header") and
          f.shown(W & ".identity") and f.shown(W & ".tripped")
      list.step "the force in pounds opened":
        f.click(W & ".advanced")
      do: f.shown(W & ".force scale") and f.shown(W & ".advanced note")
      list.step "the old scale is visible while the file is busy":
        scaleGate.close()
        discard f.core.jobs.submit(JobSpec(title: "Hold the sweep", lane: jlBackground,
          exclusive: @[path]), proc(ctx: JobContext) {.gcsafe.} = scaleGate.waitAt(ctx))
        var filter = f.core.panel(MainPanel).layers[0].filter
        filter.templateOnly = not filter.templateOnly
        f.apply Command(kind: ckFilter, panel: MainPanel, filter: filter)
        var s = f.core.settings
        s.forceScale.datCountsPerLbf = 4
        f.apply Command(kind: ckSettings, settings: s)
      do:
        scaleGate.open()
        doAssert f.shown(W & ".old scale"), "no warning about the old force scale"
        true
      list.step "the new numbers clear the warning":
        discard
      do:
        "4 counts per lbf" in f.core.plots[0].result.scaleWords
      list.step "a scale is set":
        doAssert not f.shown(W & ".old scale"), "warning remained after the refresh"
        var s = f.core.settings
        s.forceScale.datCountsPerLbf = 8
        f.apply Command(kind: ckSettings, settings: s)
        var q = f.core.plots[0].params
        q.targetPct = 70.0
        f.apply Command(kind: ckPlotDisplay, plot: f.core.plots[0].id, plotParams: q)
      do:
        f.shown(W & ".hundred words") and f.core.plots[0].result.hundredWords.len > 0
      list.step "the 100 % force says where it comes from":
        f.shoot("sigvib-dat-scale.png")
      do: true
      list.step "Reset options keeps nothing typed":
        f.click(W & ".reset")
      do:
        f.core.plots[0].params.targetPct.isNaN and f.core.plots[0].params.forceHundredPct.isNaN and
          not f.core.plots[0].waiting and f.core.plots[0].result.hundredWords.len == 0 and
          f.shown(W & ".hundred hint")
      list.step "a short 100 % force is typed":
        var q = f.core.plots[0].params
        (q.forceHundredPct, q.forceHundredUnit) = (5000.0, "counts")
        f.apply Command(kind: ckPlotDisplay, plot: f.core.plots[0].id, plotParams: q)
      do:
        f.shown(W & ".force target") and f.core.plots[0].params.forceHundredPct == 5000.0 and
          not f.core.plots[0].waiting # the short number is applied before the long one
      list.step "a long 100 % force is typed":
        shortBox = f.markOf(W & ".force target").size.x
        var q = f.core.plots[0].params
        (q.forceHundredPct, q.forceHundredUnit) = (1.23456789123e-7, "counts")
        f.apply Command(kind: ckPlotDisplay, plot: f.core.plots[0].id, plotParams: q)
      do:
        f.markOf(W & ".force target").size.x > shortBox and
          not f.core.plots[0].waiting
      list.step "the long number fits its box":
        let w = f.markOf(W & ".force target").size.x
        doAssert w > shortBox + 20, "the 100 % force box did not grow: " & $shortBox & " -> " & $w
        f.shoot("uismall-counts.png")
      do: true
      steps(path, fx.dir / "a", list)
    block targetFirst:
      # Set from this sweep with no target typed, the target typed after it, the next sweep, and
      # the Roles table's M row
      let dir = fx.dir / "target"
      # (both controllers report 30 %: far from either target typed here)
      let low = SynthDat(samples: 12000, forceAvg: 30)
      let first = datFile(dir, "0051_20010203T040506.789000000Z.dat", low)
      let next = datFile(dir, "0052_20010203T040606.789000000Z.dat", low)
      func params(f: FrameInfo): AnalysisParams = f.core.plots[0].params
      func settled(f: FrameInfo): bool =
        result = false
        if f.core.plots.len == 1:
          result = f.core.plots[0].result.gen > 0 and not f.core.plots[0].waiting
      proc average(f: FrameInfo): float64 = f.core.plots[0].result.qc.stats.avgForce
      proc open(f: FrameInfo) =
        f.apply Command(kind: ckOpenPlot, plotView: avVibrator,
          plotTraces: @[f.core.sessions[^1].base])
      proc retype(f: FrameInfo; mark, text: string) =
        f.click(mark)
        for key in [SimKey.skEnd, skBackspace, skBackspace, skBackspace]:
          f.pressKey(key, true)
          f.pressKey(key, false)
        f.typeText(text)
      var list: seq[Step] = @[]
      list.step "a project":
        f.apply Command(kind: ckNewProject, projectPath: fx.dir / "target-job")
      do: f.core.inProject
      list.step "the sweep shown":
        f.apply Command(kind: ckShowFile, panel: MainPanel, path: first)
      do: f.core.sessions.len > 0 and f.core.panel(MainPanel).laidOut
      list.step "the window on the sweep":
        f.open()
      do: f.settled and f.shown(W & ".roles")
      list.step "the roles of a signature file":
        f.click(W & ".roles")
      do: f.shown(W & ".roles popover")
      list.step "the M row's polarity pressed":
        f.shoot("target-roles.png")
        f.click(W & ".polarity M")
      do: true
      list.step "the M row's polarity is not offered":
        f.shoot("target-roles-hover.png")
        doAssert not f.shown(W & ".polarity M reversed"), "M's polarity can be chosen on a .dat"
        f.click(W & ".polarity GF")
      do: f.shown(W & ".polarity GF reversed")
      list.step "the roles closed":
        f.click(W & ".polarity GF as recorded")
      do: not f.shown(W & ".polarity GF reversed")
      list.step "the popover closed":
        f.click(W & ".verdict")
      do: not f.shown(W & ".roles popover")
      list.step "the wheel":
        f.click(W & ".wheel")
      do: f.shown(W & ".set hundred")
      list.step "Set from this sweep, no target typed":
        f.shoot("target-empty.png")
        f.click(W & ".set hundred")
      do: true
      list.step "the target is asked for":
        f.shoot("target-empty-pressed.png")
        doAssert f.params.targetPct.isNaN and f.params.forceHundredPct.isNaN,
          "no target typed, and the 100 % force became " & $f.params.forceHundredPct &
          " of an average of " & $f.average
        doAssert f.shown(W & ".target first"), "nothing says to type the target first"
        doAssert f.markOf(W & ".target force").pos.y < f.markOf(W & ".force target").pos.y,
          "the target's box stands under the 100 % force's"
        f.retype(W & ".target force", "60")
      do: true
      list.step "the button pressed straight from the target's box":
        f.click(W & ".set hundred")
      do: f.settled and not f.params.forceHundredPct.isNaN
      list.step "100 % is the average over 60 %":
        doAssert f.params.targetPct == 60 and
          abs(f.params.forceHundredPct - f.average / 0.6) < 1e-6 * f.average,
          $f.params.forceHundredPct & " of " & $f.average
        doAssert not f.shown(W & ".target first")
        doAssert f.shown(W & ".hundred guard"),
          "set at 60 % on a sweep its controller reports at 30 %, and no line says so"
        f.shoot("target-typed.png")
        f.retype(W & ".target force", "50")
        f.pressKey(skEnter, true)
        f.pressKey(skEnter, false)
      do: f.settled and f.params.targetPct == 50 and f.shown(W & ".hundred retarget")
      list.step "the value stays, and a line says how to set it for 50 %":
        doAssert abs(f.params.forceHundredPct - f.average / 0.6) < 1e-6 * f.average,
          "the target went from 60 to 50 and the 100 % force became " & $f.params.forceHundredPct
        f.shoot("target-changed-before.png")
        f.click(W & ".set hundred")
      do: f.settled and abs(f.params.forceHundredPct - f.average / 0.5) < 1e-6 * f.average
      list.step "pressed again: the average over 50 %":
        f.moveMouse(vec2(4, 4))
      do: not f.shown(W & ".hundred retarget")
      list.step "the next sweep":
        f.shoot("target-changed.png")
        f.apply Command(kind: ckShowFile, panel: MainPanel, path: next)
      do: f.settled and f.core.plots[0].file == next.extractFilename
      list.step "the next sweep has the target":
        doAssert f.params.targetPct == 50, "the next sweep's target is " & $f.params.targetPct
        doAssert f.shown(W & ".set hundred") and not f.shown(W & ".hundred guard"),
          "the next sweep's controller is held against a value set on another sweep"
        var q = f.params
        (q.forceHundredPct, q.forceHundredHow) = (1000.0, hhTyped)
        f.apply Command(kind: ckPlotDisplay, plot: f.core.plots[0].id, plotParams: q)
      do: f.settled and f.params.forceHundredPct == 1000
      list.step "a typed value is not held against the controller":
        doAssert f.params.forceHundredFile == next.extractFilename and
          f.shown(W & ".set hundred") and not f.shown(W & ".hundred guard"),
          "a typed 100 % force is said to be set from this sweep"
        f.apply Command(kind: ckClosePlot, plot: f.core.plots[0].id)
      do: f.core.plots.len == 0
      list.step "a new window":
        f.open()
      do: f.settled
      list.step "a new window has the target":
        doAssert f.params.targetPct == 50, "the new window's target is " & $f.params.targetPct
      do: true
      steps(first, fx.dir / "t", list)
    block vib:
      let dir = fx.dir / "pair"
      var s = SynthVib()
      s.header.sensitivity1 = 20
      s.header.sensitivity2 = 25
      let ref0 = synthRef(s)
      s.data[vcReference] = ref0
      for c in [vcBaseplateA, vcMassA, vcBaseplateB, vcMassB]:
        s.data[c] = newSeq[int16](ref0.len)
        for i, v in ref0: s.data[c][i] = int16(round(-0.3 * float64(v)))
      discard datFile(dir, "4321_0.dat", SynthDat(samples: 12000))
      let path = vibFile(dir, "0007.VIB", s)
      var list: seq[Step] = @[]
      list.step "the window opened":
        f.apply Command(kind: ckOpenPlot, plotView: avVibrator,
          plotTraces: @[f.core.sessions[0].base])
      do:
        f.shown(W & ".polarity") and f.shown(W & ".wheel") and f.shown(W & ".controller")
      list.step "the default window":
        # (the window does not scroll; with the controller's table, its tripped limits and the
        # verdict's words on the file's own pilot, the plots scroll in a region of their own)
        doAssert not f.shown(W & ".scrolls"),
          "the window scrolls, a .vib with its pair"
        doAssert f.shown(W & ".verdict") and f.shown(W & ".controller")
        f.shoot("sigvib-vib-default.png")
      do: true
      list.step "the controller's set is a finding, the weights are not":
        doAssert not f.core.vibWeightFindings().flagged, "a folder of one sweep"
        doAssert f.shown(W & ".findings") and f.shown(W & ".wheel warning"),
          "the controller's QC follows set A while B is judged: told, the wheel marked"
        f.click(W & ".wheel")
      do:
        f.shown(W & ".weights") and f.shown(W & ".set A") and f.shown(W & ".fleet header") and
          f.shown(W & ".group Accelerometer set") and not f.shown(W & ".group Masses") and
          f.shown(W & ".identity")
      list.step "set B":
        doAssert f.core.plots[0].params.accelSet == asB
        doAssert "the .dat of this sweep" in f.core.plots[0].result.controllerNote
        f.shoot("sigvib-vib-pair.png")
      do: true
      list.step "set A pressed":
        f.click(W & ".set A")
      do:
        f.core.plots[0].params.accelSet == asA and not f.core.plots[0].waiting and
          f.core.plots[0].result.plots.len > 0
      list.step "set A shown":
        doAssert not f.shown(W & ".findings") and not f.shown(W & ".wheel warning"),
          "on set A the controller's QC is compared like with like: no finding"
        f.shoot("sigvib-vib-setA.png")
      do: true
      list.step "a scale is set":
        var st = f.core.settings
        st.forceScale.vibAccMvPerCount = 12.5
        f.apply Command(kind: ckSettings, settings: st)
      do:
        f.shown(W & ".hundred words") and f.core.plots[0].result.hundredWords.len > 0
      list.step "the scale":
        f.shoot("sigvib-vib-scale.png")
      do: true
      steps(path, fx.dir / "b", list, browse = dir)
    block fleet:
      let dir = fx.dir / "fleet"
      var other = SynthVib()
      other.header.holdDownLb = 25000
      other.header.baseplateLb = 5000
      var k = 0
      var first = ""
      for (vibrator, header) in [(11, SynthVib().header), (11, SynthVib().header),
          (12, SynthVib().header), (12, SynthVib().header), (13, other.header),
          (13, other.header)]:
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
        let p = vibFile(dir, intToStr(k, 4) & ".VIB", v)
        if first.len == 0: first = p
      let plan = fx.vibFourSegy()
      var refId = ""
      var list: seq[Step] = @[]
      list.step "the incompatible reference stored":
        f.apply Command(kind: ckStoreReference, refStore: StoredReference(name: "2 ms plan",
          trace: f.core.sessions[0].base, fromMs: 0, toMs: -1))
      do:
        for entry in f.core.references.entries:
          if entry.name == "2 ms plan": refId = entry.id
        refId.len > 0
      list.step "the reference chosen":
        f.apply Command(kind: ckSelectReference, refId: refId)
      do: f.core.chosenReference == refId
      list.step "the fleet listed and its first sweep shown":
        f.apply Command(kind: ckBrowse, paths: @[dir])
        f.apply Command(kind: ckShowFile, panel: MainPanel, path: first)
      do:
        f.core.sessions.len == 1 and f.core.sessions[0].path == first and
          not f.core.fileList.scanning and f.core.fileList.entries.len == 12
      list.step "the unjudged window opened":
        f.apply Command(kind: ckOpenPlot, plotView: avVibrator,
          plotTraces: @[f.core.sessions[0].base])
      do:
        f.shown(W & ".wheel") and not f.core.plots[0].waiting and
          f.core.plots[0].result.problem.len > 0
      list.step "the closed wheel skips the scan without a verdict":
        privateAccess(PlotWindowsUi)
        privateAccess(VibSettingsUi)
        doAssert f.plotWindows.vib.weights.revision == -1,
          "the closed wheel scanned the folder without a verdict"
        doAssert not f.shown(W & ".findings") and not f.shown(W & ".wheel warning"),
          "the unjudged window showed findings"
        var p = f.core.plots[0].params
        p.projectReference = false
        f.apply Command(kind: ckPlotDisplay, plot: f.core.plots[0].id, plotParams: p)
      do:
        not f.core.plots[0].waiting and f.core.plots[0].result.vibJudged and
          f.shown(W & ".findings") and f.shown(W & ".wheel warning")
      list.step "the default window with the warning":
        f.shoot("sigvib-fleet.png")
      do: true
      list.step "the difference is said":
        let found = f.core.vibWeightFindings()
        doAssert found.vibrators.len == 3 and found.vibrators[2].unlike, $found.vibrators.len
        f.click(W & ".wheel")
      do: f.shown(W & ".fleet header") and f.shown(W & ".fleet")
      list.step "the wheel's picture":
        f.shoot("sigvib-fleet-wheel.png")
      do: true
      list.step "the wheel closed":
        f.clickAtLeft(W & ".verdict")
      do: not f.shown(W & ".fleet")
      list.step "the first window loses its verdict":
        var p = f.core.plots[0].params
        p.projectReference = true
        f.apply Command(kind: ckPlotDisplay, plot: f.core.plots[0].id, plotParams: p)
      do:
        not f.core.plots[0].waiting and not f.core.plots[0].result.vibJudged and
          f.core.plots[0].result.problem.len > 0 and f.shown(W & ".wheel")
      list.step "the old warning disappeared":
        doAssert not f.shown(W & ".findings") and not f.shown(W & ".wheel warning"),
          "the wheel kept a warning after the verdict was lost"
        f.moveMouse(f.markOf(W & ".wheel").centre)
      do:
        let id = "vibrator." & $f.core.plots[0].id & ".settings"
        var tipMatches = false
        for row in f.core.vibratorDocs():
          if row.id == id:
            tipMatches = f.shown(W & ".wheel tip " & row.explain.replace("\n", " | "))
        tipMatches
      list.step "told in a second window":
        var p = f.core.plots[0].params
        p.projectReference = false
        f.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotParams: p,
          plotTraces: @[f.core.sessions[0].base])
      do:
        f.core.plots.len == 2 and f.shown("new plot 2.findings") and
          f.shown("new plot 2.wheel warning")
      steps(plan, fx.dir / "c", list, persist = true)
  echo "tguisigvib: ok"

when isMainModule:
  main()
