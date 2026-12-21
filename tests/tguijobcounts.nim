## The job counts in the Project window, the Project menu and the toolbar's project button,
## in the running frontend, headless, driven by real clicks:
##
## - the section says none are stored, then, with counts in the records database, that they
##   are and of which gathers;
## - Clear job counts (the section's button, the menu, the toolbar) asks, naming the project:
##   Cancel keeps every count, the confirming button zeros them;
## - the other gather kind asks, warning of mixing: Cancel keeps the kind and the counts,
##   confirming sets it and zeros the counts, and gives the switches back to the default;
## - the R and S switches are kept for the adds to come, with their warnings;
## - before the first add, with no gathers counted yet, a switch not chosen is shown as left
##   to that add's files, a choice as chosen, and a warning names the gathers it holds for;
## - an agent's clear that confirms itself is refused and keeps the counts;
## - while counts are being written, no button or item offers a clear or another kind;
## - the question closes unanswered when another project is open by then.
##
## Seen to fail: without the dialog's project check, "the question closes with its project"
## did not happen. Without the reset of the switches at a kind change, "a kind change kept
## the switches". Without the reset on leaving, "another project kept the switches". With
## a button left on while writing, "the question's button is off", "the section's button is
## off", "the other kind is off" or "the menu's item is off".
##
## With an unset kind drawn as shot gathers, "an unset kind showed the receivers switch of
## shot gathers".
## Leaving the stored SNR sum error out of the cell hid the 7 dB error on a zero-count row.
## Showing zero errors put an error beside the zero SNR sum.
## Leaving Mean SNR out of the shot summary failed the check for its pooled −40 dB.
## Formatting the SNR sum error with `$` showed a stored 0.1+0.2 dB as ±0.30000000000000004.
##
## Screenshots go to the folder named by VIEWSEG_SCREENSHOTS when it is set.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[math, monotimes, options, os, strutils]
import viewSEG/core/[geometry, state]
import viewSEG/core/app/jobcountcommit
import viewSEG/core/records/schema
import viewSEG/core/store/db
import viewSEG/ui/imgui/[app, projectwindow]
import viewSEG/view/theme
import utils/[fixtures, jobseed, steps, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

var wait = 0
var since = getMonoTime()

proc runSteps(steps: seq[Step]; opts: RunOptions) =
  var at = 0
  var started = false
  var failed = ""
  var o = opts
  o.onFrame = proc (f: FrameInfo) =
    if at >= steps.len or failed.len > 0:
      f.stop()
      return
    if not started:
      steps[at].act(f)
      started = true
      wait = 0
      since = getMonoTime()
    else:
      inc wait
      if wait >= 3 and steps[at].done(f):
        inc at
        started = false
      elif overdue(wait, 900, since):
        failed = steps[at].name & " did not happen"
        for e in f.core.log: echo "  log: ", e.text
        discard f.savePng(getTempDir() / "tguijobcounts-failed.png")
        f.stop()
  let code = run(o)
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc stored(path: string): tuple[started: int64; kind: string; traces: int64] =
  ## The job's state as the records database holds it.
  var d = db.open(path, RecordsAppId, Migrations, dmReadOnly)
  block:
    let meta = d.prepare("SELECT counts_started, gather_kind FROM job_meta WHERE id = 1")
    doAssert meta.step()
    result.started = meta.columnInt(0)
    if not meta.columnIsNull(1): result.kind = meta.columnText(1)
    let sum = d.prepare("SELECT COALESCE(SUM(traces), 0) FROM job_receiver")
    doAssert sum.step()
    result.traces = sum.columnInt(0)
  d.close()

proc seed(path: string) =
  ## Counts of shot gathers, over whatever an earlier seed left (a clear keeps the rows).
  var d = db.open(path, RecordsAppId, Migrations)
  d.exec "DELETE FROM job_receiver"
  d.exec "DELETE FROM job_source"
  d.close()
  seedJobCounts(path)
  d = db.open(path, RecordsAppId, Migrations)
  d.exec "UPDATE job_meta SET gather_kind = 'shot'"
  d.close()

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    if shots.len > 0: createDir(shots)
    let job = fx.dir / "jobs" / "job"
    let other = fx.dir / "jobs" / "other"
    createDir(fx.dir / "field")

    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc shown(f: FrameInfo; mark: string): bool = f.markOf(mark).size.x > 0
    proc reach(f: FrameInfo; mark: string): bool =
      ## Brings `mark` into view in the Project window by the wheel; true when it is.
      let w = f.markOf("project")
      let r = f.markOf(mark)
      if w.size.x <= 0 or r.size.x <= 0: return false
      let c = r.centre
      if c.y > w.pos.y + w.size.y - 8 or c.y < w.pos.y + 40:
        if wait mod 4 == 1:
          f.moveMouse(w.centre)
          f.scrollWheel(w.centre, if c.y > w.pos.y + w.size.y - 8: -3 else: 3)
        return false
      true
    proc clickUntil(mark: string; then: proc (f: FrameInfo): bool; inProject = true) =
      step("click " & mark, noop, proc (f: FrameInfo): bool =
        result = then(f)
        if not result:
          let there = if inProject: f.reach(mark) else: f.shown(mark)
          if there and wait mod 8 == 3: f.click(f.markOf(mark).centre))
    proc see(name: string; cond: proc (f: FrameInfo): bool) = step(name, noop, cond)
    proc dialog(f: FrameInfo): bool = f.shown("jobcounts.clear.confirm")
    proc asks(bit: string) =
      see("the question says " & bit, proc (f: FrameInfo): bool =
        for m in f.markNames("jobcounts.clear.question:"):
          if bit in m: return true)
    proc cancel() =
      clickUntil("jobcounts.clear.cancel", proc (f: FrameInfo): bool = not f.dialog,
        inProject = false)
    proc confirm() =
      clickUntil("jobcounts.clear.confirm", proc (f: FrameInfo): bool = not f.dialog,
        inProject = false)
    proc settledSeed() =
      step("counts are stored", proc (f: FrameInfo) = seed(f.core.recordsFile),
        proc (f: FrameInfo): bool =
        f.shown("project.job.started") and f.shown("project.job.kind is shot"))
    proc kept(name: string; kind = "shot") =
      step(name, noop, proc (f: FrameInfo): bool =
        if wait < 20: return false # (a clear sent by mistake would have run by now)
        let s = stored(f.core.recordsFile)
        doAssert s.started == 1 and s.traces > 0 and s.kind == kind,
          name & ": " & $s
        true)
    proc cleared(name, kind: string) =
      see(name, proc (f: FrameInfo): bool =
        let s = stored(f.core.recordsFile)
        s.started == 0 and s.traces == 0 and s.kind == kind and
          f.shown("project.job.empty"))

    see("the program is up", proc (f: FrameInfo): bool = f.shown("menu.Project"))
    see("the default project is open", proc (f: FrameInfo): bool = f.core.inProject)
    proc makeJob(f: FrameInfo) =
      f.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[fx.dir / "field"])
    step("a project is made", makeJob, proc (f: FrameInfo): bool =
      f.core.inProject and f.core.project.dir == job and
        f.core.recordsStatus.path.len > 0 and fileExists(f.core.recordsFile))
    step("Project > Project settings...", proc (f: FrameInfo) = f.click(f.markOf(
        "menu.Project").centre),
      proc (f: FrameInfo): bool =
      let it = f.markOf("menu.Project settings...")
      if it.size.x > 0 and not f.projectWindows.shown and wait mod 5 == 0: f.click(it.centre)
      f.projectWindows.shown and f.shown("project.job"))
    clickUntil("project.job", proc (f: FrameInfo): bool = f.shown("project.job.empty"))

    # before the first add no gathers are counted: a switch not chosen is left to the files
    step("an unset kind leaves the switches to the files", noop, proc (f: FrameInfo): bool =
      if not f.reach("project.job.sources.append") or wait < 12: return false
      doAssert not f.shown("project.job.kind is shot") and
        not f.shown("project.job.kind is receiver"), "a new project counts gathers already"
      for side in ["receivers", "sources"]:
        doAssert f.shown("project.job." & side & " is by the files") and
          not f.shown("project.job." & side & " is append") and
          not f.shown("project.job." & side & " is overwrite"),
          "an unset kind showed the " & side & " switch of shot gathers"
      for m in f.markNames("project.job.warning"):
        doAssert false, "an unset kind with nothing chosen warns: " & m
      true)
    clickUntil("project.job.receivers.overwrite", proc (f: FrameInfo): bool =
      f.core.jobCounts.switchChoice.receivers == some(jswOverwrite) and
        f.shown("project.job.receivers is overwrite") and
        f.shown("project.job.sources is by the files") and
        f.shown("project.job.warning.overwrite.shot") and
        not f.shown("project.job.warning.overwrite.receiver"))
    clickUntil("project.job.receivers.files", proc (f: FrameInfo): bool =
      f.core.jobCounts.switchChoice == JobSwitchChoice() and
        f.shown("project.job.receivers is by the files"))
    settledSeed()
    see("a set kind shows both switches", proc (f: FrameInfo): bool =
      f.shown("project.job.receivers is append") and
        f.shown("project.job.sources is overwrite") and
        not f.shown("project.job.receivers.files"))

    # the section's button
    clickUntil("project.job.clear", dialog)
    asks("Clear the job counts of project job?")
    cancel()
    kept("Cancel kept the counts")
    clickUntil("project.job.clear", dialog)
    confirm()
    cleared("the button cleared the counts", "shot")

    # the Project menu, and the toolbar's project button
    settledSeed()
    clickUntil("menu.Project", proc (f: FrameInfo): bool =
      f.shown("menu.Clear job counts..."), inProject = false)
    clickUntil("menu.Clear job counts...", dialog, inProject = false)
    asks("project job")
    cancel()
    kept("the menu's Cancel kept the counts")
    clickUntil("tool.project", proc (f: FrameInfo): bool =
      f.shown("menu.Clear job counts..."), inProject = false)
    clickUntil("menu.Clear job counts...", dialog, inProject = false)
    confirm()
    cleared("the toolbar cleared the counts", "shot")

    # the switches
    settledSeed()
    clickUntil("project.job.sources.append", proc (f: FrameInfo): bool =
      f.core.jobCounts.switchChoice.sources == some(jswAppend) and
        f.shown("project.job.warning.append"))
    clickUntil("project.job.receivers.overwrite", proc (f: FrameInfo): bool =
      f.core.jobCounts.switchChoice.receivers == some(jswOverwrite) and
        f.shown("project.job.warning.overwrite"))

    # the other kind
    clickUntil("project.job.kind.receiver", dialog)
    asks("count receiver gathers? Mixing shot and receiver gathers is not supported")
    cancel()
    kept("Cancel kept the kind")
    clickUntil("project.job.kind.receiver", dialog)
    confirm()
    cleared("the kind changed and the counts went", "receiver")
    see("the section says receiver gathers", proc (f: FrameInfo): bool =
      f.shown("project.job.kind is receiver"))
    see("the switches follow the new kind", proc (f: FrameInfo): bool =
      doAssert f.core.jobCounts.switchChoice == JobSwitchChoice(),
        "a kind change kept the switches"
      f.shown("project.job.receivers is overwrite") and
        f.shown("project.job.sources is append"))

    # an agent cannot confirm itself
    step("counts again", proc (f: FrameInfo) = seed(f.core.recordsFile),
      proc (f: FrameInfo): bool = f.shown("project.job.started"))
    var serial = 0
    proc selfConfirmed(f: FrameInfo) =
      serial = f.core.log.nextSerial
      f.apply Command(kind: ckClearJobCounts, origin: coAgent, jobConfirmed: true)
    step("an agent confirms its own clear", selfConfirmed, proc (f: FrameInfo): bool =
      for e in f.core.log.since(serial):
        if "a clear is asked first" in e.text: return true)
    kept("the agent's own confirmation kept the counts")

    # while counts are being written nothing offers a clear
    clickUntil("project.job.clear", dialog)
    proc heldClear(f: FrameInfo) =
      holdStep(ClearPhase)
      f.apply Command(kind: ckClearJobCounts, jobConfirmed: true)
    step("a clear is being written", heldClear, proc (f: FrameInfo): bool =
      inStep(ClearPhase).len == 1 and f.core.jobCounts.writing)
    proc stays(name, mark: string; inProject: bool; open: bool) =
      step(name, noop, proc (f: FrameInfo): bool =
        let there = if inProject: f.reach(mark) else: f.shown(mark)
        if there and wait == 8: f.click(f.markOf(mark).centre)
        if wait < 30: return false
        doAssert f.dialog == open, name
        true)
    stays("the question's button is off", "jobcounts.clear.confirm", false, true)
    cancel()
    stays("the section's button is off", "project.job.clear", true, false)
    stays("the other kind is off", "project.job.kind.receiver", true, false)
    clickUntil("menu.Project", proc (f: FrameInfo): bool =
      f.shown("menu.Clear job counts..."), inProject = false)
    stays("the menu's item is off", "menu.Clear job counts...", false, false)
    proc release(f: FrameInfo) =
      f.pressKey(skEscape, true)
      f.pressKey(skEscape, false)
      releaseStep(ClearPhase)
    step("the clear ends", release, proc (f: FrameInfo): bool =
      not f.core.jobCounts.writing)
    settledSeed()

    # Trace quality's Database tab shows each row's mean SNR, and the shot summary
    # pools -80 dB and 0 dB over two measured units, leaving the unmeasured shot out.
    proc seedSnr(path: string) =
      var d = db.open(path, RecordsAppId, Migrations)
      d.exec "UPDATE job_receiver SET snr_sum = 13, snr_count = 0, error_snr_sum = 7 WHERE id = 1"
      d.exec "UPDATE job_receiver SET snr_sum = 0, snr_count = 0, error_snr_sum = 0 WHERE id = 2"
      d.exec "UPDATE job_receiver SET snr_sum = -68.2, snr_count = 1, " &
        "error_snr_sum = 0.1 + 0.2 WHERE id = 3"
      d.exec "UPDATE job_source SET source_line = 8, shot_point = 8, " &
        "snr_sum = -80.0, snr_count = 1 WHERE id = 1"
      d.exec "UPDATE job_source SET source_line = 8, shot_point = 8, " &
        "snr_sum = 100.0, snr_count = 1 WHERE id = 2"
      d.exec "UPDATE job_source SET source_line = 8, shot_point = 8, " &
        "snr_sum = 0.0, snr_count = 1 WHERE id = 3"
      d.exec "UPDATE job_source SET source_line = 8, shot_point = 8, " &
        "snr_sum = 13.0, snr_count = 0 WHERE id = 4"
      d.exec "UPDATE job_meta SET count_revision = count_revision + 1"
      d.close()
    step("SNR is stored", proc (f: FrameInfo) = seedSnr(f.core.recordsFile),
      proc (f: FrameInfo): bool = true)
    var openedQuality = false
    step("Reports > Trace quality", proc (f: FrameInfo) =
      if f.markOf("menu.Trace quality").size.x == 0:
        f.click(f.markOf("menu.Reports").centre),
      proc (f: FrameInfo): bool =
      if not openedQuality:
        let it = f.markOf("menu.Trace quality")
        if it.size.x > 0 and wait mod 5 == 0:
          f.click(it.centre)
          openedQuality = true
      f.shown("quality.tab Database"))
    step("receiver SNR sums show stored nonzero errors", noop, proc (f: FrameInfo): bool =
      if f.shown("quality.tab Database") and wait mod 5 == 0:
        f.click(f.markOf("quality.tab Database").centre)
      var first, second, third: string
      for m in f.markNames("quality.db.row|"):
        if m.startsWith("quality.db.row|10|1|"): first = m
        elif m.startsWith("quality.db.row|10|2|"): second = m
        elif m.startsWith("quality.db.row|10|3|"): third = m
      result = first.endsWith("|0|not measured|") and second.endsWith("|0|not measured|") and
        third.len > 0
      if result:
        doAssert first.endsWith("|13 \xC2\xB17|0|not measured|"),
          "zero-count receiver lost its stored 7 dB SNR sum error: " & first
        doAssert second.endsWith("|0|0|not measured|"), "zero SNR sum error was shown: " & second
        doAssert third.endsWith("|-68.2 \xC2\xB10.3|1|-68.200|0.300"),
          "stored 0.1+0.2 dB SNR sum error was not ±0.3: " & third)
    step("the Project window is out of the way", noop, proc (f: FrameInfo): bool =
      let w = f.markOf("project")
      if f.projectWindows.shown and w.size.x > 0 and wait mod 6 == 1:
        f.click(vec2(w.pos.x + w.size.x - 17, w.pos.y + 13))
      not f.projectWindows.shown)
    step("shots pool to -40 dB", noop, proc (f: FrameInfo): bool =
      if f.shown("quality.db.shots") and wait mod 8 == 3:
        f.click(f.markOf("quality.db.shots").centre)
      var totals = ""
      for m in f.markNames("quality.db.totals "): totals = m
      var blank = false
      for m in f.markNames("quality.db.row|"):
        if "not measured" in m: blank = true
      result = totals.startsWith("quality.db.totals Valid shots:") and blank
      if result:
        doAssert "Mean SNR: -40" in totals, "Trace quality shot summary expected -40 dB: " & totals)
    step("the Project window is back", noop, proc (f: FrameInfo): bool =
      if not f.projectWindows.shown and f.markOf("menu.Project settings...").size.x == 0 and
          wait mod 6 == 1:
        f.click(f.markOf("menu.Project").centre)
      let it = f.markOf("menu.Project settings...")
      if it.size.x > 0 and not f.projectWindows.shown and wait mod 5 == 0: f.click(it.centre)
      f.projectWindows.shown and f.shown("project.job"))

    # the question belongs to its project
    clickUntil("project.job.sources.append", proc (f: FrameInfo): bool =
      f.core.jobCounts.switchChoice.sources == some(jswAppend))
    clickUntil("project.job.clear", dialog)
    proc makeOther(f: FrameInfo) =
      f.apply Command(kind: ckNewProject, projectPath: other,
        dataFolders: @[fx.dir / "field"])
    step("the question closes with its project", makeOther, proc (f: FrameInfo): bool =
      f.core.project.dir == other and not f.dialog)
    see("the switches are the default again", proc (f: FrameInfo): bool =
      doAssert f.core.jobCounts.switchChoice == JobSwitchChoice(),
        "another project kept the switches"
      true)

    installSteps()
    let opts = RunOptions(windowSize: (1400, 900), theme: forceDark, persist: true,
      configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    runSteps(steps, opts)
  echo "tguijobcounts: done"

when isMainModule: main()
