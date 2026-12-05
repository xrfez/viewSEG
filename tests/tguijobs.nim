## The Jobs window in the running frontend, headless, with real pointer
## events: it starts as a tab behind Messages, and a click on the status
## bar's job field brings it forward; it lists the running jobs with their
## progress and the queued ones of both lanes; a click on a queued job's
## "down" button moves it in its lane, "remove" takes it off the list,
## "Cancel" stops a running job; when background jobs end, a notice shows
## in the corner, and the finished jobs are listed until "Clear the list".
##
## Seen to fail: with a click on the progress bar not asking for the
## window, "the job field did not bring the Jobs window forward"; with the
## down button sending the position the job has, "down did not move QC 1";
## with `drawNotices` not called, "no notice". Bringing a docked tab forward
## by focus alone showed it for one frame (`bringForward` now selects the
## tab): "Cancel did not stop Open". Drawing the controls for an ordered
## survey step exposed its cancel button or queue controls.
## Drawing the full two-line failure in the first finished row gave the
## clipper a taller row height: "a multiline failure increased the finished row height".
## Drawing the disabled bin showed a trash button on a required queued job.
## Offering it for any cancellable job also showed a trash button on QC 1.
## Removing queuedOnly from the Waiting bin's command erased its queued-only flag.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves jobs-window.png there.

import std/[math, monotimes, options, os]
import imguin/cimgui
import viewSEG/core/[geometry, state]
import viewSEG/view/theme
import viewSEG/ui/imgui/[app, jobswindow, marks]
import utils/waiting

var gates: array[2, Gate]

proc held(ctx: JobContext) {.gcsafe.} = gates[0].waitAt(ctx)

proc opening(ctx: JobContext) {.gcsafe.} =
  ctx.setPhase "indexing"
  discard ctx.progress(50, 100)
  gates[1].waitAt(ctx)

proc finished(ctx: JobContext) {.gcsafe.} = discard

proc refusedOpen(ctx: JobContext) {.gcsafe.} =
  raise newException(IOError, "Cannot open the project\nThe project folder is missing")

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc checkWaitingCommand() =
  var st = initAppState()
  defer: discard st.shutdown()
  gates[0].close()
  defer: gates[0].open()
  let blocker = st.jobs.submit(JobSpec(title: "Hold", lane: jlBackground), held)
  let id = st.jobs.submit(JobSpec(title: "Count grids", lane: jlBackground,
    showWaitingRemove: true), held)
  let ctx = igCreateContext(nil)
  defer: igDestroyContext(ctx)
  let io = igGetIO_Nil()
  io.IniFilename = nil
  io.DisplaySize = ImVec2_c(x: 800, y: 600)
  io.DeltaTime = 1.0 / 60
  io.BackendFlags = ImGui_BackendFlags_RendererHasTextures.cint
  var marks: Marks
  proc frame(): JobsOutput =
    marks.setLen 0
    igNewFrame()
    igSetNextWindowPos(ImVec2_c(x: 30, y: 30), ImGui_Cond_Always.cint, ImVec2_c())
    igSetNextWindowSize(ImVec2_c(x: 600, y: 450), ImGui_Cond_Always.cint)
    result = drawJobs("Jobs", st, EverforestDark, marks)
    igRender()
  doAssert waitUntil(st.jobs.info(blocker).get.state == jsRunning), "the lane was not held"
  doAssert st.jobs.info(id).get.state == jsQueued, "the grid count was not waiting"
  discard frame()
  discard frame()
  var at: Vec2
  for (name, rect) in marks:
    if name == "jobs.remove Count grids": at = rect.centre
  doAssert at.x > 0, "the Waiting trash button was not drawn"
  ImGuiIO_AddMousePosEvent(io, at.x, at.y)
  discard frame()
  ImGuiIO_AddMouseButtonEvent(io, 0, true)
  discard frame()
  ImGuiIO_AddMouseButtonEvent(io, 0, false)
  let output = frame()
  doAssert output.commands.len == 1 and output.commands[0].kind == ckRemoveJob and
    output.commands[0].job == id, "the Waiting trash button did not send a remove command"
  doAssert output.commands[0].queuedOnly,
    "the Waiting trash button did not send a queued-only remove command"

var
  stage = 0
  wait = 0             # frames since the stage began, at `since`
  since = getMonoTime()
  at: Vec2
  ids: array[6, JobId] # Hold, QC 1, Count grids, Open, Close, Survey
  reached: seq[string]
  hiddenFirst, shownAfterClick, moved, removed, cancelled, noticed, cleared, protected = false
  qcWithoutTrash = false
  saved = true
  surveyControlsHidden = false
  refused: JobId
  firstRowHeight, nextRowHeight: float32

proc onFrame(f: FrameInfo) =
  inc wait
  if f.index == 0:
    f.moveMouse(vec2(4, 4))
    ids[0] = f.core.jobs.submit(JobSpec(title: "Hold", lane: jlBackground, ordered: true), held)
    ids[1] = f.core.jobs.submit(JobSpec(title: "QC 1", lane: jlBackground), held)
    ids[2] = f.core.jobs.submit(JobSpec(title: "Count grids", lane: jlBackground,
      showWaitingRemove: true), held)
    ids[3] = f.core.jobs.submit(JobSpec(title: "Open", lane: jlInteractive), opening)
    ids[4] = f.core.jobs.submit(JobSpec(title: "Close", lane: jlBackground,
      cancellable: false), held)
    ids[5] = f.core.jobs.submit(JobSpec(title: "Survey", lane: jlBackground, ordered: true), held)
  proc click(f: FrameInfo; mark: string): bool =
    ## Moves to `mark`, presses and releases over the next frames; true once
    ## released.
    if wait == 1:
      at = f.markOf(mark).centre
      f.moveMouse(at)
    if wait == 3: f.pressMouse(at, true)
    if wait == 5: f.pressMouse(at, false)
    wait > 6
  proc next(name: string) =
    reached.add name
    inc stage
    wait = 0
    since = getMonoTime()
  case stage
  of 0:
    let open = f.core.jobs.info(ids[3]).get
    if open.state == jsRunning and open.progress.done == 50 and
        f.markOf("status.progress").size.x > 0 and wait > 3:
      hiddenFirst = f.markOf("jobs").size.x == 0
      next "running"
  of 1:
    if f.click("status.progress") and wait > 8:
      shownAfterClick = f.markOf("jobs.queued QC 1").size.x > 0 and
        f.markOf("jobs.running Open").size.x > 0 and f.markOf("jobs.running Hold").size.x > 0
      surveyControlsHidden = f.markOf("jobs.queued Survey").size.x > 0 and
        f.markOf("jobs.up Survey").size.x == 0 and f.markOf("jobs.down Survey").size.x == 0 and
        f.markOf("jobs.remove Survey").size.x == 0 and f.markOf("jobs.cancel Hold").size.x == 0
      if getEnv("VIEWSEG_SCREENSHOTS").len > 0:
        createDir(getEnv("VIEWSEG_SCREENSHOTS"))
        saved = f.savePng(getEnv("VIEWSEG_SCREENSHOTS") / "jobs-window.png")
      protected = f.markOf("jobs.queued Close").size.x > 0 and
        f.markOf("jobs.remove Close").size.x == 0
      qcWithoutTrash = f.markOf("jobs.remove QC 1").size.x == 0
      next "shown"
  of 2:
    if f.click("jobs.down QC 1"):
      moved = f.core.jobs.queued(jlBackground) == @[ids[2], ids[1], ids[4], ids[5]]
      next "down"
  of 3:
    if f.click("jobs.remove Count grids"):
      removed = f.core.jobs.info(ids[2]).isNone
      next "remove"
  of 4:
    if f.click("jobs.cancel Open"):
      if wait > 8 and f.core.jobs.info(ids[3]).get.state == jsCancelled:
        cancelled = true
        gates[0].open()
        next "cancel"
  of 5:
    if f.markOf("notice").size.x > 0 and f.markOf("jobs.finished QC 1").size.x > 0 and
        f.markOf("jobs.finished Close").size.x > 0 and
        f.markOf("jobs.finished Survey").size.x > 0:
      noticed = true
      next "notice"
  of 6:
    if f.click("jobs.clear"):
      var left = 0
      for j in f.core.jobs.list:
        if j.state in {jsDone, jsFailed, jsCancelled}: inc left
      cleared = left == 0
      next "clear"
  of 7:
    if wait == 1:
      for i in 1..48:
        discard f.core.jobs.submit(JobSpec(title: "Earlier " & $i, lane: jlBackground), finished)
      refused = f.core.jobs.submit(JobSpec(title: "Refused Open", lane: jlBackground), refusedOpen)
    if f.core.jobs.info(refused).get.state == jsFailed:
      let first = f.markOf("jobs.finished Refused Open")
      let second = f.markOf("jobs.finished Earlier 48")
      let third = f.markOf("jobs.finished Earlier 47")
      if first.size.y > 0 and second.size.y > 0 and third.size.y > 0:
        firstRowHeight = second.pos.y - first.pos.y
        nextRowHeight = third.pos.y - second.pos.y
        next "finished row height"
  else: f.stop()
  if overdue(f.index, 2000, since): f.stop()

proc main*() =

  checkWaitingCommand()
  gates[0].close()
  let tmp = getTempDir() / ("viewseg-tguijobs-" & $getCurrentProcessId())

  let code = run(RunOptions(windowSize: (1600, 1000), theme: forceDark,
    indexCacheDir: some(tmp / "cache"), userThemeDir: some(tmp / "no-user-themes"),
    onFrame: onFrame))
  removeDir(tmp)
  doAssert code == 0, "run() exit code " & $code
  doAssert hiddenFirst, "the Jobs window was in front from the start"
  doAssert shownAfterClick, "the job field did not bring the Jobs window forward"
  doAssert surveyControlsHidden, "the Jobs window showed controls for a survey step"
  doAssert protected, "a required queued job had a trash button"
  doAssert qcWithoutTrash, "a waiting QC job had a trash button"
  doAssert moved, "down did not move QC 1"
  doAssert removed, "remove did not take the grid count off the list"
  doAssert cancelled, "Cancel did not stop Open"
  doAssert noticed, "no notice"
  doAssert cleared, "Clear the list left finished jobs"
  doAssert reached.len == 8, "stopped after " & $reached
  doAssert abs(firstRowHeight - nextRowHeight) < 1,
    "a multiline failure increased the finished row height: " & $firstRowHeight &
    " instead of " & $nextRowHeight
  doAssert saved
  echo "tguijobs: ", reached

when isMainModule:
  main()
