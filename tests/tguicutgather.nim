## File > Slice by shot log, headless, driven by real clicks: the menu item does
## nothing while no log is loaded and opens the dialog once one is, with no file shown too (the
## dialog asks for one and its Choose file opens it); the dialog sums up the shots, the components and the size; a
## record length that is not a whole number of samples shows the sentence of
## `checkOptions` and Cut stays dim; with a good length a run writes the file and
## the dialog offers to open it.
##
## The record length typed is kept in the settings and offered by the next open (a new
## session too). Seen to fail: with the window never storing it, "the length is remembered"
## never comes; with `open` ignoring its argument, "the remembered length was not offered".
## With the menu item still dim for a missing file, "the dialog opened with no file shown" never
## comes. With the menu item always enabled, "the dialog opened with no
## file and no log". The row without a time is not in the shot table. With the summary
## counting the shots of a row without a time, "the summary names the wrong shots". With the summary counting every timed shot, including two
## whose record starts outside the recording, that same check (it said "5 shots" and did not
## say they are left out; the traces written were not that count). With the length sentence
## not marked, "the cut
## did not finish: a length that is not whole samples". With Cut left enabled on
## a bad length, "Cut started a job on a bad length". With the open button not
## drawn after a cut, "the cut did not finish: Cut".
##
## A whole folder: Choose folder, the window counts the files that can be sliced and names the
## others, and Slice the folder writes a file for the one that holds the shots and nothing for
## the rest. Seen to fail with the Slice the folder button doing nothing ("the cut did not
## finish: Slice the folder"). Reproduced from a 209-character TMPDIR: wrapped folder paths
## pushed the button below the dialog, so the click missed it. With the window not handing
## the units in force to the folder job, "the folder slice did not take the units in force:
## code 1". With that unit counted as written positions, "an X file alone changed the folder
## slice's unit: code 0".
## Single-file and folder slices take the start typed in the dialog. Forcing zero
## in its options lost the 200 ms of pre-shot samples in the written SEG-D.
## Ignoring Start's active state leaves Slice ready while Start is being edited.
## Removing the typing checks queued a count or folder check before Enter. Ignoring Start
## selected a sweep at 20.5 ms. Without the SEG-Y check the window accepted -4000.5, and
## without the folder warning a SEG-D slice lost headers without notice.
## VIEWSEG_SLICE_START_PICTURES saves the dialog at both starts and both scales.
##
## The menu item is clicked once: the dialog can open over the item's place, and a
## second click there can land on the dialog's shot log list, whose open
## list then eats the next click. Seen to fail with the click repeated until the dialog shows.
##
## With the project's pilot rule omitted, "the cut did not finish: the sweep and the pilot
## are stored in the project".
##
## Closing while the count runs cancels it (seen to fail: the job ends done, "the count was
## not cancelled"). A finished count is shown again after its job is cleared from the list
## (seen to fail: "the count was shown failed: the job is gone"), including when the list is
## cleared in the moment the count comes back, before the window has taken it.
##
## The Slice the folder button is dim, its tip the reason and a press starting nothing, with no
## source folder, an unusable record length and no shot log; enabled, with its own tip, when
## every condition is met, and a press then starts the folder job. Seen to fail: with the
## button's `igBeginDisabled(why.len > 0 or running)` changed to `igBeginDisabled(false)`, the
## press on the dim button started the folder job ("a press on the dim button started the
## folder job"). Removing the missing-log reason from `drawFolder` fails the missing-log tip
## check after the valid length is restored and the folder is checked.
## Swapping "shot log" to "log shot" in that tip also fails the text check.
## The enabled button's long tip must match the glyphs laid out at TipWidth.
## Not covered: a cut running (the file the cut needs is closed there).
##
## Seen to fail: with the index-width assert expecting 2 bytes, the compile
## stopped (static assertion failed: "ImDrawIdx is not 2 bytes").
##
## Needs a display: run under
## `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`.

import std/[assertions, atomics, importutils, monotimes, options, os, strutils]
import parseSEG
import viewSEG/core/[cutcorrelate, cutfolderjobs, geometry, outputbinary, outputtext, references,
  shotlog, slicedocs, state, threads, windowbook]
import viewSEG/ui/imgui/[app, shell]
import viewSEG/ui/imgui/cutgatherdialog {.all.}
from viewSEG/ui/imgui/explainmenu import TipWidth
import viewSEG/view/[cutwords, outputwords]
import imguin/cimgui

import utils/[faultyfs, fixtures, waiting]

const
  BaseUs = 1_772_323_200_000_000'i64 # 2026-03-01T00:00:00 UTC
  SegLen = 3000
  ItemName = "menu.Slice by shot log..."

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

var
  reviewMode: Atomic[int]
  reviewGate: Gate
  reviewWaiting: Atomic[bool]
  reviewCount: Atomic[int]

proc reviewHook(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  ## Holds a shot count: mode 1 at its first "counting", mode 2 once its work is back
  ## and before the runner lists it done.
  if not back and phase == "counting": reviewCount.store(int(id))
  let mode = reviewMode.load
  if mode == 1 and not back and phase == "counting":
    reviewMode.store(0)
    reviewWaiting.store(true)
    let deadline = getMonoTime() + Patience
    while not reviewGate.isOpen and getMonoTime() < deadline: sleep 1
    reviewWaiting.store(false)
  elif mode == 2 and back and reviewCount.load == int(id):
    reviewWaiting.store(true)
    let deadline = getMonoTime() + Patience
    while not reviewGate.isOpen and getMonoTime() < deadline: sleep 1
    reviewWaiting.store(false)

func centre(r: Rect): Vec2 = vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc hasMark(f: FrameInfo; name: string): bool =
  f.markOf(name).size.x > 0

type
  # aim: moving to the target; downQueued, upQueued: that half is sent; released: seen.
  PressPhase = enum
    aim, downQueued, upQueued, released
  Press = object
    phase: PressPhase
    at: Vec2

proc pointerFb(): Vec2 =
  let m = igGetMousePos()
  let s = igGetIO_Nil().DisplayFramebufferScale
  let o = igGetMainViewport().Pos
  vec2((m.x - o.x) * s.x, (m.y - o.y) * s.y)

proc mouseDown(): bool = igIsMouseDown_Nil(ImGui_MouseButton_Left.cint)

proc pressRelease(f: FrameInfo; live: Rect; p: var Press): bool =
  ## One observed press: true once the release has been seen. Presses only when this
  ## frame's pointer is inside `live`, and releases only once that press has been seen.
  if p.phase == aim:
    if live.size.x > 0 and live.contains(pointerFb()):
      f.pressMouse(p.at, true)
      p.phase = downQueued
    elif live.size.x > 0:
      f.moveMouse(p.at)
  elif p.phase == downQueued and mouseDown():
    f.pressMouse(p.at, false)
    p.phase = upQueued
  elif p.phase == upQueued and not mouseDown():
    p.phase = released
  result = p.phase == released

proc tooltipTextIs(window: ptr ImGuiWindow; text: string): bool =
  # ImGui's draw data contains positioned glyphs. Generate the expected glyphs
  # at the tooltip's text origin and compare them to its content, after the window border.
  let expected = ImDrawList_ImDrawList(igGetDrawListSharedData())
  defer: ImDrawList_destroy(expected)
  expected.ImDrawList_ResetForNewFrame()
  expected.ImDrawList_PushClipRectFullScreen()
  let fontSize = igGetFontSize()
  expected.ImDrawList_AddText_FontPtr(igGetFont(), fontSize, window.DC.CursorStartPos,
    high(ImU32), text.cstring, nil, fontSize * TipWidth, nil)
  let draw = window.DrawList
  let commands = cast[ptr UncheckedArray[ImDrawCmd]](draw.CmdBuffer.Data)
  # The binding's ImDrawIdx is cushort. imguin builds Dear ImGui with 32-bit
  # indices (-DImDrawIdx), so Nim's sizeof(ImDrawIdx) does not see that width.
  {.emit: """_Static_assert(sizeof(ImDrawIdx) == 4, "ImDrawIdx is not 4 bytes");""".}
  let indices = cast[ptr UncheckedArray[uint32]](draw.IdxBuffer.Data)
  let glyphs = cast[ptr UncheckedArray[ImDrawVert]](draw.VtxBuffer.Data)
  let want = cast[ptr UncheckedArray[ImDrawVert]](expected.VtxBuffer.Data)
  let clip = window.InnerClipRect
  let content = ImVec4_c(x: clip.Min.x, y: clip.Min.y, z: clip.Max.x, w: clip.Max.y)
  for i in 0..<draw.CmdBuffer.Size:
    let cmd = commands[i]
    if cmd.ClipRect == content and cmd.ElemCount > 0:
      let first = cmd.VtxOffset.int + indices[cmd.IdxOffset.int].int
      if draw.VtxBuffer.Size.int - first != expected.VtxBuffer.Size.int:
        return false
      for j in 0..<expected.VtxBuffer.Size:
        if glyphs[first + j].uv != want[j].uv or glyphs[first + j].pos != want[j].pos:
          return false
      return true

proc tipIs(text: string): bool =
  for i in 0 .. 3:
    let w = igFindWindowByName(("##Tooltip_0" & $i).cstring)
    if w != nil and w.Active and not w.Hidden and (w.Flags and ImGui_WindowFlags_Tooltip.cint) != 0:
      return tooltipTextIs(w, text)

block the_first_open_takes_the_remembered_length:
  # A new session: the settings hold the length the last session left, and the window
  # starts with it; with nothing remembered it is 10000 ms. A later open keeps what is typed.
  var ui: CutUi
  ui.open(DefaultRecordMs)
  doAssert ui.recordLengthMs == 10_000.0, "the default length is not 10000"
  var again: CutUi
  again.open(4000.5)
  doAssert again.recordLengthMs == 4000.5, "the remembered length was not offered"
  again.open(2000.0)
  doAssert again.recordLengthMs == 4000.5, "a later open dropped the length"

proc makeRecording(path: string; offsetS = 0) =
  ## Two components, two source traces each of 3000 samples at 2 ms, from `offsetS` seconds
  ## after BaseUs. Each component has its own trace code: SEG-Y keeps no line or station, and
  ## an uncoded channel that changes reads as a shot gather.
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  for seg in 0 .. 1:
    for comp in 0 .. 1:
      var samples = newSeq[float32](SegLen)
      for j in 0 ..< SegLen: samples[j] = float32(100_000 * comp + seg * SegLen + j)
      var k = initTraceKeys()
      k.status = tsLive
      k.record = float64(seg + 1)
      k.channel = float64(comp + 11)
      k.traceCode = [12'i16, 14][comp]
      k.intervalUs = 2000
      k.t0Ms = 0
      k.time = float64(BaseUs div 1_000_000 + offsetS) + float64(seg * SegLen) * 0.002
      k.rcvLine = 1
      k.rcvPoint = 7
      w.writeTrace(k, samples)
  discard w.close()

proc writeLog(path: string): ShotLogMap =
  ## Three timed shots inside the recording, two that start outside it, and one row without a time.
  var text = ""
  for (file, offsetUs) in [(100, -60_000_000'i64), (101, 1_000_000'i64), (102, 2_000_000),
      (103, 4_000_000), (105, 100_000_000'i64)]:
    text.add $file & "," & $(BaseUs + offsetUs) & "\n"
  text.add "104,\n"
  writeFile(path, text)
  result = initShotLogMap()
  result.hasHeader = false
  result.roles = @[crFileNumber, crTime]
  result.dateTimePattern = EpochMicros

proc sliceFixture*(recording, log: string): ShotLogMap =
  ## Writes a continuous recording and a matching shot log for the Slice window.
  makeRecording(recording)
  result = writeLog(log)

proc main*() =
  withFixtures fx:
    createDir(fx.dir / "cache")
    createDir(fx.dir / "config")
    createDir(fx.dir / "logs")
    createDir(fx.dir / "in")
    createDir(fx.dir / "out")
    createDir(fx.dir / "early")
    let rec = fx.dir / "in" / "rec.sgy"
    makeRecording(rec)
    let logPath = fx.dir / "shots.csv"
    let map = writeLog(logPath)
    let dest = fx.dir / "out" / "rec_slice.sgd"
    # a folder of recordings: one holds the shots, one is a day later, one is not a recording
    let many = fx.dir / "folder"
    createDir(many)
    makeRecording(many / "a.sgy")
    makeRecording(many / "b.sgy", 86_400)
    writeFile(many / "notes.txt", "not a recording\n")
    let before = readFile(many / "a.sgy")
    let sps = fx.surveySps()
    install()
    block closing_and_a_count_whose_job_is_gone:
      proc summaryOf(f: FrameInfo): string =
        let names = f.markNames("cut.summary ")
        if names.len > 0: names[0]["cut.summary ".len .. ^1] else: ""
      proc whyOf(f: FrameInfo): string =
        let names = f.markNames("cut.why ")
        if names.len > 0: names[0]["cut.why ".len .. ^1] else: ""
      proc countInfo(f: FrameInfo): Option[JobInfo] =
        for info in f.core.jobs.list:
          if info.spec.title.startsWith("Count shots"): return some(info)
      proc openCut(f: FrameInfo): bool =
        if f.hasMark("cut"): return true
        if f.hasMark(ItemName): f.click(f.markOf(ItemName).centre)
        elif f.hasMark("menu.File"): f.click(f.markOf("menu.File").centre)
        false
      proc play(name: string; steps: seq[Step]; config: string) =
        # A previous run left this thread marked as the UI thread. The next
        # run reads its settings before it marks the UI thread again.
        markWorkerThread()
        createDir(config)
        var at = 0
        var started = false
        var wait = 0
        var since = getMonoTime()
        var failed = ""
        proc onFrame(f: FrameInfo) =
          if at >= steps.len or failed.len > 0:
            f.stop()
            return
          if not started:
            steps[at].act(f)
            started = true
            (wait, since) = (0, getMonoTime())
          else:
            inc wait
            if wait >= 3 and steps[at].done(f):
              inc at
              started = false
            elif overdue(wait, 400, since):
              failed = steps[at].name & " [" & whyOf(f) & " | " & summaryOf(f) & "]"
              f.stop()
        var o = RunOptions(windowSize: (1920, 1080), theme: forceDark, persist: true,
          configDir: some(config), logDir: some(fx.dir / "logs"),
          indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
          assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
          dialogs: proc (kind: DialogKind; location: string): seq[string] =
          if kind == dkCutDest: @[fx.dir / "out"]
          elif kind == dkOpenFile: @[rec]
          else: @[],
          onFrame: onFrame)
        let code = run(o)
        doAssert code == 0, name & ": run() exit code " & $code
        doAssert failed.len == 0, name & " did not finish: " & failed
        doAssert at == steps.len, name & " stopped early"
      proc arm(mode: int) =
        reviewMode.store(mode)
        reviewCount.store(-1)
        reviewWaiting.store(false)
        reviewGate.close()
        setJobHook(reviewHook)
      proc addLog(steps: var seq[Step]) =
        proc importLog(f: FrameInfo) =
          f.apply Command(kind: ckImportShotLog, logPath: logPath, logMap: map, logMapped: true)
        proc logged(f: FrameInfo): bool = f.core.shotTableListed
        proc chooseFile(f: FrameInfo) =
          if f.hasMark("cut.chooseFile"): f.click(f.markOf("cut.chooseFile").centre)
        proc counting(f: FrameInfo): bool =
          whyOf(f).startsWith("Counting") or reviewWaiting.load
        steps.add Step(name: "a log", act: importLog, done: logged)
        steps.add Step(name: "the dialog", act: proc (f: FrameInfo) = discard, done: openCut)
        steps.add Step(name: "Choose file", act: chooseFile, done: counting)
      block closing_cancels_the_count:
        arm(1)
        defer:
          reviewGate.open()
          reviewMode.store(0)
          setJobHook(nil)
        var steps: seq[Step]
        addLog(steps)
        proc closedDone(f: FrameInfo): bool =
          # The click is taken on the next frame. The count stays held until the
          # dialog has closed, so the cancel is asked for before the count runs on.
          if f.hasMark("cut"):
            if f.hasMark("cut.close"): f.click(f.markOf("cut.close").centre)
            return false
          if not reviewGate.isOpen: reviewGate.open()
          let job = countInfo(f)
          if job.isNone or job.get.state in {jsQueued, jsRunning}: return false
          doAssert job.get.state == jsCancelled, "the count was not cancelled: " & $job.get.state
          true
        steps.add Step(name: "Close while counting", act: proc (f: FrameInfo) = discard,
          done: closedDone)
        play("closing cancels the count", steps, fx.dir / "config-cancel")
      # Closing drops the recording facts, so a close then a reopen starts a new count and
      # does not show "the job is gone". The failure is a finished count removed while the
      # dialog stays open: the facts are still ready and the held key still matches.
      block a_count_taken_after_its_job_was_cleared:
        arm(2)
        defer:
          reviewGate.open()
          reviewMode.store(0)
          setJobHook(nil)
        var steps: seq[Step]
        addLog(steps)
        var removed = false
        proc dropFinished(f: FrameInfo): bool =
          if removed: return true
          if not reviewWaiting.load: return false
          reviewGate.open()
          let deadline = getMonoTime() + Patience
          while getMonoTime() < deadline:
            var id = NoJob
            var running = false
            for info in f.core.jobs.list:
              if info.spec.title.startsWith("Count shots"):
                id = info.id
                if info.state in {jsQueued, jsRunning}: running = true
            if id != NoJob and not running:
              f.apply Command(kind: ckRemoveJob, job: id)
              removed = true
              return false
            sleep 1
          doAssert false, "the count did not finish"
          false
        proc usedCount(f: FrameInfo): bool =
          let w = whyOf(f)
          if "the job is gone" in w:
            doAssert false, "the count was shown failed: " & w
          let s = summaryOf(f)
          if s.len == 0: return false
          doAssert s.startsWith("3 shots"), "the summary names the wrong shots: " & s
          w.len == 0
        steps.add Step(name: "the finished count is dropped from the list",
          act: proc (f: FrameInfo) = discard, done: dropFinished)
        steps.add Step(name: "the summary uses that count",
          act: proc (f: FrameInfo) = discard, done: usedCount)
        play("a count taken after its job was cleared", steps, fx.dir / "config-held")
    markWorkerThread()
    var earlyDest = false
    let hook = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkCutDest: @[fx.dir / (if earlyDest: "early" else: "out")]
      elif kind == dkCutSourceFolder: @[many]
      elif kind == dkOpenFile: @[rec]
      else: @[]
    let opts = RunOptions(windowSize: (1920, 1080), theme: forceDark, persist: true,
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
      dialogs: hook)
    var steps: seq[Step]
    var wait = 0
    var since = getMonoTime()
    var clicks = 0
    var shownShots = 0
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc menuItem(f: FrameInfo) =
      ## The File menu open, the item under the pointer (a click comes next).
      if not f.hasMark(ItemName): f.click(f.markOf("menu.File").centre)
    proc summary(f: FrameInfo): string =
      let names = f.markNames("cut.summary ")
      if names.len > 0: names[0]["cut.summary ".len .. ^1] else: ""
    proc why(f: FrameInfo): string =
      let names = f.markNames("cut.why ")
      if names.len > 0: names[0]["cut.why ".len .. ^1] else: ""
    step("in the main window", proc (f: FrameInfo) = f.keepInMainWindow(),
      proc (f: FrameInfo): bool = true)
    step("File", proc (f: FrameInfo) = f.click(f.markOf("menu.File").centre),
      proc (f: FrameInfo): bool = f.hasMark(ItemName))
    proc noDialog(f: FrameInfo): bool =
      inc clicks
      doAssert not f.hasMark("cut"), "the dialog opened with no file and no log"
      clicks >= 5
    step("the item with no file and no log", proc (f: FrameInfo) =
      clicks = 0
      f.click(f.markOf(ItemName).centre), noDialog)
    proc logOnly(f: FrameInfo) =
      f.apply Command(kind: ckImportShotLog, logPath: logPath, logMap: map, logMapped: true)
    step("a log and no file", logOnly, proc (f: FrameInfo): bool =
      f.core.shotTableListed and f.core.jobs.active.len == 0 and
        f.core.shownFile(f.core.findPanel(MainPanel)) < 0)
    var at = 0
    var itemClickedAt = -1
    proc openItem(f: FrameInfo): bool =
      # one click for the step: the dialog opens over the item, and a second click would
      # land on what the dialog has there (its shot log list)
      if at != itemClickedAt and f.hasMark(ItemName) and not f.hasMark("cut"):
        itemClickedAt = at
        f.click(f.markOf(ItemName).centre)
      f.hasMark("cut")
    step("the item opens the dialog with no file shown", menuItem, openItem)
    step("the dialog says to choose a file", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      doAssert f.core.cutProblem == CutNeedFile, f.core.cutProblem
      f.hasMark("cut.needSource") and f.hasMark("cut.chooseFile"))
    step("Choose file", proc (f: FrameInfo) = f.click(f.markOf("cut.chooseFile").centre),
      proc (f: FrameInfo): bool =
      f.core.shownFile(f.core.findPanel(MainPanel)) >= 0 and f.core.jobs.active.len == 0 and
        not f.hasMark("cut.needSource"))
    var closeClicked = false
    step("Close the dialog", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      if why(f).startsWith("Counting"): return false
      if not closeClicked and f.hasMark("cut.close"):
        closeClicked = true
        f.click(f.markOf("cut.close").centre)
        return false
      not f.hasMark("cut"))
    step("the item opens the dialog", menuItem, openItem)
    proc summed(f: FrameInfo): bool =
      let s = f.summary
      if s.len == 0: return false
      doAssert f.hasMark("cut.format SEG-D Rev 3.on"), "the Format entry is not SEG-D Rev 3"
      doAssert f.hasMark("cut.order"), "the Trace order entry is not drawn"
      doAssert f.core.settings.cutGather.recordMs == 10_000.0, "the default length is not 10000"
      # the row without a time is not in the shot table, so the summary does not name it
      doAssert s.startsWith("3 shots (2 shots start outside the file and are left out), " &
        "2 components, about "),
        "the summary names the wrong shots: " & s
      let sp = s.find(' ')
      doAssert sp > 0, s
      shownShots = parseInt(s[0 ..< sp])
      true
    step("the summary", proc (f: FrameInfo) = discard, summed)
    proc clickLength(f: FrameInfo) =
      clicks = 0
      f.click(f.markOf("cut.length").centre)
    proc badLength(f: FrameInfo): bool =
      inc clicks
      if clicks == 4: f.typeText("1001")
      clicks > 8 and "whole number of samples" in f.why
    step("a length that is not whole samples", clickLength, badLength)
    step("a folder", proc (f: FrameInfo) = f.click(f.markOf("cut.changeFolder").centre),
      proc (f: FrameInfo): bool = f.hasMark("cut.folder " & (fx.dir / "out")))
    proc clickCut(f: FrameInfo) =
      clicks = 0
      f.click(f.markOf("cut.run").centre)
    proc stillDim(f: FrameInfo): bool =
      inc clicks
      doAssert not f.core.cutRunning and f.core.cutOutcome.len == 0 and not fileExists(dest),
        "Cut started a job on a bad length"
      clicks >= 6
    step("Cut on a bad length", clickCut, stillDim)
    proc leaveLength(f: FrameInfo) =
      let names = f.markNames("cut.folder ")
      if names.len > 0: f.click(f.markOf(names[0]).centre)
    proc goodLength(f: FrameInfo): bool =
      inc clicks
      if clicks == 4: f.typeText("1000")
      if clicks == 8: leaveLength(f)
      clicks > 14 and f.why.len == 0 and f.summary.len > 0
    step("a good length", clickLength, goodLength)
    proc remembered(f: FrameInfo): bool =
      f.core.settings.cutGather.recordMs == 1000.0
    step("the length is remembered", proc (f: FrameInfo) = discard, remembered)
    step("Close", proc (f: FrameInfo) = f.click(f.markOf("cut.close").centre),
      proc (f: FrameInfo): bool = not f.hasMark("cut"))
    step("the item opens the dialog again", menuItem, openItem)
    step("the dialog still has the length", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool = f.hasMark("cut.recordMs 1000.0"))
    var shot = false
    proc picture(f: FrameInfo) =
      let dir = getEnv("VIEWSEG_SCREENSHOTS")
      if dir.len > 0 and not shot:
        createDir(dir)
        doAssert f.savePng(dir / "cut-dialog.png"), "cannot save the dialog"
      shot = true
    step("the picture", picture, proc (f: FrameInfo): bool = true)
    privateAccess(FrameInfo)
    const BadStart = "A SEG-Y header cannot state a start of -4000.5 ms; the nearest it can " &
      "is -4001 ms."
    proc timingJobs(f: FrameInfo): seq[JobId] =
      result = @[]
      for job in f.core.jobs.list:
        if job.spec.title.startsWith("Count shots") or job.spec.title == "Check folder":
          result.add job.id
    proc editStart(value: string; edited: proc (f: FrameInfo): bool; checkTyping = false) =
      var before: seq[JobId] = @[]
      step("start " & value, proc (f: FrameInfo) =
        before = f.timingJobs
        clicks = 0
        f.click(f.markOf("cut.start").centre), proc (f: FrameInfo): bool =
        inc clicks
        if checkTyping and clicks in 3..8:
          doAssert f.timingJobs == before, "a count or check started while typing"
          if f.hasMark("cut.srcFolder " & many):
            doAssert f.hasMark("cut.folderWhy " & FolderBeingRead), "folder ready while typing"
          else:
            doAssert f.why == CountingShots, "Slice was ready while Start was active"
        if clicks == 4: f.typeText(value)
        if clicks == 8:
          f.pressKey(skEnter, true)
          f.pressKey(skEnter, false)
        clicks > 14 and edited(f))
    proc startPictures(name: string) =
      let folder = getEnv("VIEWSEG_SLICE_START_PICTURES")
      if folder.len > 0:
        step("the dialog at 100%", proc (f: FrameInfo) =
          f.moveMouse(vec2(5, 5))
          f.apply(Command(kind: ckUiSize, uiSize: ui100)), proc (f: FrameInfo): bool =
          if f.scale == 1:
            doAssert f.savePng(folder / ("slicestart-" & name & "-100.png"))
            result = true)
        step("the dialog at 200%", proc (f: FrameInfo) =
          f.apply(Command(kind: ckUiSize, uiSize: ui200)), proc (f: FrameInfo): bool =
          if f.scale == 2:
            doAssert f.savePng(folder / ("slicestart-" & name & "-200.png"))
            result = true)
        step("the dialog returns to 100%", proc (f: FrameInfo) =
          f.apply(Command(kind: ckUiSize, uiSize: ui100)),
          proc (f: FrameInfo): bool = f.scale == 1)
    step("the initial start is zero", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool = f.hasMark("cut.startMs 0.0"))
    startPictures("zero")
    proc format(f: FrameInfo; kind: SliceFormatKind) =
      f.apply Command(kind: ckWindows, window: widSlice,
        windowPatch: WindowPatch(slice: SlicePatch(format: some(kind))))
    step("SEG-Y start", proc (f: FrameInfo) = f.format(sfkSegy),
      proc (f: FrameInfo): bool = f.hasMark("cut.format SEG-Y.on"))
    editStart("-4000.5", proc (f: FrameInfo): bool =
      doAssert f.why == BadStart and f.summary.len == 0, "file accepted -4000.5: " & f.why
      true)
    step("back to SEG-D", proc (f: FrameInfo) = f.format(sfkSegd),
      proc (f: FrameInfo): bool = f.hasMark("cut.format SEG-D Rev 3.on"))
    editStart("-200", proc (f: FrameInfo): bool = f.core.windows.slice.startMs == -200 and
      f.hasMark("cut.startMs -200.0") and f.summary.len > 0 and f.why.len == 0, checkTyping = true)
    step("a SEG-Y recording has no headers to copy", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      doAssert not f.hasMark("cut.start.noCarry"), "the window speaks of copied headers"
      doAssert f.core.sliceDocs[slFormat].explain != StartNoCarry, "the agent reads of them"
      true)
    startPictures("minus200")
    step("the pre-shot destination", proc (f: FrameInfo) =
      earlyDest = true
      f.click(f.markOf("cut.changeFolder").centre), proc (f: FrameInfo): bool =
      f.hasMark("cut.folder " & (fx.dir / "early")) and not f.hasMark("cut.checking"))
    let earlyPath = fx.dir / "early" / "rec_slice.sgd"
    step("Slice with a pre-shot start", proc (f: FrameInfo) = f.click(f.markOf("cut.run").centre),
      proc (f: FrameInfo): bool = f.hasMark("cut.open") and fileExists(earlyPath))
    step("SEG-D holds the pre-shot samples", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      var sliced = openSeismic(earlyPath)
      defer: sliced.close()
      let trace = sliced.readTraces(0..0)
      for i in 0..<100:
        doAssert trace[0, i] == float32(400 + i), "the slice lost the 200 ms before the shot"
      true)
    step("the original destination", proc (f: FrameInfo) =
      earlyDest = false
      f.click(f.markOf("cut.changeFolder").centre), proc (f: FrameInfo): bool =
      f.hasMark("cut.folder " & (fx.dir / "out")))
    editStart("0", proc (f: FrameInfo): bool = f.core.windows.slice.startMs == 0 and
      f.summary.len > 0 and f.why.len == 0)
    # The tick that correlates each record with the project's stored sweep: dim with no
    # reference chosen and with a pilot, usable with a stored sweep, remembered, and the cut
    # that follows holds the listen time (500 samples of the record less the sweep's 16).
    proc dim(f: FrameInfo): bool =
      doAssert f.hasMark("cut.correlate.disabled"), "the tick is usable with no reference"
      f.markNames("cut.correlate.why " & CorrelatedNeedRef).len == 1
    step("the tick is dim with no reference", proc (f: FrameInfo) = discard, dim)
    proc projectRef(f: FrameInfo; name: string): string =
      for e in f.core.references.entries:
        if e.name == name: return e.id
    step("the sweep and the pilot are stored in the project", proc (f: FrameInfo) =
      f.apply(Command(kind: ckGenerateReference, refGenerate: GeneratedReference(
        name: "test sweep", law: rlLinear, f1Hz: 10, f2Hz: 80, durationMs: 32,
        dtMs: 2, amplitude: 1)))
      f.apply(Command(kind: ckPilotReference, refFromRecord: PilotRule(name: "a pilot",
        aux: true, trace: 1, startMs: 0.0, spanMs: 32.0))), proc (f: FrameInfo): bool =
      f.projectRef("test sweep").len > 0 and f.projectRef("a pilot").len > 0)
    step("a pilot is chosen", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelectReference, refId: f.projectRef("a pilot"))),
      proc (f: FrameInfo): bool =
      f.hasMark("cut.correlate.disabled") and
        f.markNames("cut.correlate.why " & CorrelatedPilotWhy).len == 1)
    step("a stored sweep is chosen", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelectReference, refId: f.projectRef("test sweep"))),
      proc (f: FrameInfo): bool =
      f.hasMark("cut.correlate") and not f.hasMark("cut.correlate.disabled"))
    step("the tick is ticked", proc (f: FrameInfo) = f.click(f.markOf("cut.correlate").centre),
      proc (f: FrameInfo): bool =
      let says = f.markNames("cut.correlate.says ")
      if says.len == 0: return false
      doAssert "'test sweep'" in says[0] and "(484 samples)" in says[0], says[0]
      doAssert f.core.settings.cutGather.correlated, "the tick was not remembered"
      doAssert not f.hasMark("cut.correlate.noCarry"), "a SEG-Y recording has no headers to carry"
      f.hasMark("cut.correlate.on"))
    step("a folder with a valid sweep", proc (f: FrameInfo) =
      f.click(f.markOf("cut.chooseFolder").centre), proc (f: FrameInfo): bool =
      f.hasMark("cut.srcFolder " & many) and f.markNames("cut.folderCheck ").len > 0 and
        f.ui.cut.options(f.core, false).sweepPath.len > 0)
    editStart("20.5", proc (f: FrameInfo): bool =
      doAssert f.ui.cut.options(f.core, false).sweepPath.len == 0, "off-shot sweep selected"
      doAssert f.hasMark("cut.folderRefused") and f.hasMark("cut.folderWhy " & CorrelatedStartWhy),
        "folder allowed correlation at 20.5"
      f.why == CorrelatedStartWhy and f.hasMark("cut.startMs 20.5") and
        f.core.settings.cutGather.correlated and not f.hasMark("cut.correlate.on"))
    step("clear the folder", proc (f: FrameInfo) = f.ui.cut.setSourceFolder(""),
      proc (f: FrameInfo): bool = f.hasMark("cut.srcFolder "))
    editStart("0", proc (f: FrameInfo): bool = f.hasMark("cut.correlate.on"))
    var corrShot = false
    proc corrPicture(f: FrameInfo) =
      let dir = getEnv("VIEWSEG_SCREENSHOTS")
      if dir.len > 0 and not corrShot:
        createDir(dir)
        doAssert f.savePng(dir / "slicecorr.png"), "cannot save the dialog"
      corrShot = true
    step("the picture of the tick", corrPicture, proc (f: FrameInfo): bool = true)
    # The tick on and a record no longer than the sweep (10 samples of 16): the tick cannot
    # be honoured, so Slice is dim with the sentence and nothing is written; the tick can be
    # cleared, and Slice is usable again. Broken to see it fail: `problem` not set from
    # `whyNotCorrelated` (Slice then cut an uncorrelated file) and the box disabled.
    const ShortWhy = "the record must be the sweep plus the listen time"
    step("a record no longer than the sweep", clickLength, proc (f: FrameInfo): bool =
      inc clicks
      if clicks == 4: f.typeText("20")
      clicks > 8 and ShortWhy in f.why)
    var refusedShot = false
    proc refusedPicture(f: FrameInfo) =
      let dir = getEnv("VIEWSEG_SCREENSHOTS")
      if dir.len > 0 and not refusedShot:
        createDir(dir)
        doAssert f.savePng(dir / "slicecorr-refused.png"), "cannot save the dialog"
      refusedShot = true
      clicks = 0
      f.click(f.markOf("cut.run").centre)
    step("Slice is dim with the sentence", refusedPicture, proc (f: FrameInfo): bool =
      inc clicks
      doAssert f.core.settings.cutGather.correlated and ShortWhy in f.why
      doAssert not f.core.cutRunning and not fileExists(dest), "a file was written"
      clicks >= 6)
    step("the tick is cleared", proc (f: FrameInfo) = f.click(f.markOf("cut.correlate").centre),
      proc (f: FrameInfo): bool =
      not f.core.settings.cutGather.correlated and f.why.len == 0 and f.summary.len > 0)
    step("the length restored", clickLength, proc (f: FrameInfo): bool =
      inc clicks
      if clicks == 4: f.typeText("1000")
      if clicks == 8: leaveLength(f)
      clicks > 14 and f.why.len == 0 and f.summary.len > 0)
    step("the tick, usable again", proc (f: FrameInfo) = f.click(f.markOf("cut.correlate").centre),
      proc (f: FrameInfo): bool =
      f.core.settings.cutGather.correlated and f.hasMark("cut.correlate.on"))
    step("Cut", proc (f: FrameInfo) = f.click(f.markOf("cut.run").centre),
      proc (f: FrameInfo): bool = f.hasMark("cut.open") and fileExists(dest))
    step("the cut file holds the listen time", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      var sliced = openSeismic(dest, keys = true)
      defer: sliced.close()
      doAssert sliced.len == shownShots * 2 and int(sliced.traceEntry(0).numSamples) == 484,
        $sliced.len & " traces of " & $sliced.traceEntry(0).numSamples &
        " samples; the summary said " & $shownShots & " shots"
      true)
    # The file now exists: the window says so and Cut stays dim (the check
    # looked at the disk again because the cut finished).
    step("the destination exists", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool = f.hasMark("cut.exists"))
    var existsShot = false
    proc existsPicture(f: FrameInfo) =
      let dir = getEnv("VIEWSEG_SCREENSHOTS")
      if dir.len > 0 and not existsShot:
        createDir(dir)
        doAssert f.savePng(dir / "cut-dialog-exists.png"), "cannot save the dialog"
      existsShot = true
      clicks = 0
      f.click(f.markOf("cut.run").centre)
    proc stillDimOver(f: FrameInfo): bool =
      inc clicks
      doAssert not f.core.cutRunning, "Cut started over an existing file"
      clicks >= 6
    step("Cut over the existing file", existsPicture, stillDimOver)
    step("open the cut file", proc (f: FrameInfo) = f.click(f.markOf("cut.open").centre),
      proc (f: FrameInfo): bool =
      let i = f.core.shownFile(f.core.findPanel(MainPanel))
      i >= 0 and f.core.sessions[i].path.endsWith("rec_slice.sgd"))
    # A destination on a drive that does not answer: the window goes on
    # drawing, Cut is dim and says it is checking, and the answer comes when the
    # drive does.
    step("a name on a drive that does not answer", proc (f: FrameInfo) =
      fault(fx.dir / "out", fkHang, {foStat})
      clicks = 0
      f.click(f.markOf("cut.name").centre),
      proc (f: FrameInfo): bool =
      inc clicks
      if clicks == 4: f.typeText("x")
      f.hasMark("cut.checking"))
    step("Cut is refused while it checks", proc (f: FrameInfo) =
      clicks = 0
      f.click(f.markOf("cut.run").centre),
      proc (f: FrameInfo): bool =
      inc clicks
      doAssert f.hasMark("cut.checking"), "the answer came from a drive that was hung"
      doAssert not f.core.cutRunning, "Cut started while the destination was unchecked"
      clicks >= 8)
    step("the drive answers", proc (f: FrameInfo) = release(fx.dir / "out"),
      proc (f: FrameInfo): bool = not f.hasMark("cut.checking") and not f.hasMark("cut.exists"))
    # The project's text header template and binary header set: offered for SEG-Y only, and
    # only when the project has chosen them.
    step("the Format entry opens", proc (f: FrameInfo) = f.click(f.markOf("cut.format").centre),
      proc (f: FrameInfo): bool = f.hasMark("cut.format SEG-Y"))
    step("SEG-Y", proc (f: FrameInfo) = f.click(f.markOf("cut.format SEG-Y").centre),
      proc (f: FrameInfo): bool = not f.hasMark("cut.format SEG-Y") and f.hasMark("cut.order"))
    # a new project has no reference: the tick still on would refuse every slice, so it is cleared
    step("the tick is cleared for the plain slices",
      proc (f: FrameInfo) = f.click(f.markOf("cut.correlate").centre),
      proc (f: FrameInfo): bool = not f.core.settings.cutGather.correlated)
    # the start's project (the default) is being opened: a project made meanwhile is refused
    step("the default project is open", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool = f.core.inProject)
    step("a new project", proc (f: FrameInfo) =
      f.apply(Command(kind: ckNewProject, projectPath: fx.dir / "job",
        dataFolders: @[fx.dir / "in"])),
      proc (f: FrameInfo): bool =
      f.core.project.dir == fx.dir / "job" and f.core.projectOpening.len == 0)
    # the project brings its own choices: the new project starts with SEG-D, SEG-Y is chosen in it
    step("a template and a set chosen", proc (f: FrameInfo) =
      f.apply Command(kind: ckWindows, window: widSlice,
        windowPatch: WindowPatch(slice: SlicePatch(format: some(sfkSegy))))
      f.apply Command(kind: ckOutputText, textAction: otaSave, textTemplate: OutputText(
        name: "Survey", encoding: teAscii, lines: @["SLICE {stem}", "RECORD {record}"]))
      f.apply Command(kind: ckOutputText, textAction: otaChoose,
        textTemplate: OutputText(name: "Survey"))
      f.apply Command(kind: ckOutputBinary, binaryAction: obaSave, binarySet: OutputBinary(
        name: "Job", entries: @[BinaryEntry(field: "jobId", value: "12")]))
      f.apply(Command(kind: ckOutputBinary, binaryAction: obaChoose,
        binarySet: OutputBinary(name: "Job"))),
      proc (f: FrameInfo): bool = f.hasMark("cut.useText") and f.hasMark("cut.useBinary"))
    var boxesShot = false
    proc boxesPicture(f: FrameInfo) =
      let dir = getEnv("VIEWSEG_SCREENSHOTS")
      if dir.len > 0 and not boxesShot:
        createDir(dir)
        doAssert f.savePng(dir / "cut-dialog-headers.png"), "cannot save the dialog"
      boxesShot = true
    step("the picture of the boxes", boxesPicture, proc (f: FrameInfo): bool = true)
    # A whole folder: the folder is chosen, the window says how many of its files can be
    # sliced and why the others cannot, and a run writes a file for the one that holds the shots.
    # a slice is not written into the folder of an open file: the sliced file is closed
    proc closeAll(f: FrameInfo) =
      for s in f.core.sessions: f.apply Command(kind: ckClose, file: s.id)
    step("the sliced file is closed", closeAll,
      proc (f: FrameInfo): bool = f.core.sessions.len == 0)
    step("the log again (making the project closed it)", logOnly, proc (f: FrameInfo): bool =
      f.core.shotTableListed and f.core.jobs.active.len == 0)
    # The Slice the folder button: dim for each reason its tip gives, and a press then starts
    # nothing; enabled with every condition met, and a press starts the folder job.
    var press = Press(phase: aim)
    var calm = 0
    var outcomeBefore: seq[string] = @[]
    proc inView(f: FrameInfo; mark: string): bool =
      const TopMargin = 40
      const BottomMargin = 8
      let w = f.markOf("cut")
      let r = f.markOf(mark)
      let c = r.centre
      let outOfView = c.y < w.pos.y + TopMargin or
        c.y > w.pos.y + w.size.y - BottomMargin
      if outOfView:
        f.moveMouse(w.centre)
        f.scrollWheel(w.centre, if c.y > w.pos.y + w.size.y - BottomMargin: -3 else: 3)
        return false
      true
    proc pressStep(name, mark: string; effect: proc (f: FrameInfo): bool) =
      step(name & ": in view", proc (f: FrameInfo) = discard,
        proc (f: FrameInfo): bool = f.inView(mark))
      step(name, proc (f: FrameInfo) = press = Press(phase: aim),
        proc (f: FrameInfo): bool =
        let live = f.markOf(mark)
        if press.phase == aim and live.size.x > 0: press.at = live.centre
        f.pressRelease(live, press) and effect(f))
    proc dimmed(label, reason: string; setup: proc (f: FrameInfo);
        ready: proc (f: FrameInfo): bool) =
      step(label, setup, ready)
      step(label & ": the button is in view", proc (f: FrameInfo) = discard,
        proc (f: FrameInfo): bool = f.inView("cut.runFolder"))
      step(label & ": the tip is the reason",
        proc (f: FrameInfo) = f.moveMouse(f.markOf("cut.runFolder").centre),
        proc (f: FrameInfo): bool = tipIs(reason))
      step(label & ": a press starts nothing", proc (f: FrameInfo) =
        press = Press(phase: aim)
        calm = 0
        outcomeBefore = f.markNames("cut.folderOutcome "),
        proc (f: FrameInfo): bool =
        let live = f.markOf("cut.runFolder")
        if press.phase == aim and live.size.x > 0: press.at = live.centre
        if f.pressRelease(live, press):
          inc calm
          doAssert not f.core.cutRunning and not f.hasMark("cut.folderRunning") and
            f.markNames("cut.folderOutcome ") == outcomeBefore,
            label & ": a press on the dim button started the folder job"
          calm >= 8
        else: false)
    dimmed("no source folder", NeedSourceFolder, proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      f.hasMark("cut.runFolder") and not f.hasMark("cut.srcFolder " & many))
    step("Choose folder", proc (f: FrameInfo) = f.click(f.markOf("cut.chooseFolder").centre),
      proc (f: FrameInfo): bool = f.hasMark("cut.srcFolder " & many))
    proc checked(f: FrameInfo): bool =
      let names = f.markNames("cut.folderCheck ")
      if names.len == 0: return false
      doAssert names[0].endsWith("1 recording of 3 files can be sliced (3 shots)."), names[0]
      doAssert f.hasMark("cut.folderSkip b.sgy: " & NoShotHeld), "b.sgy is not said to hold no shot"
      doAssert f.markNames("cut.folderSkip notes.txt: ").len == 1, "notes.txt is not skipped"
      true
    step("the folder is checked", proc (f: FrameInfo) = discard, checked)
    var folderShot = false
    proc folderPicture(f: FrameInfo) =
      let dir = getEnv("VIEWSEG_SCREENSHOTS")
      if dir.len > 0 and not folderShot:
        createDir(dir)
        doAssert f.savePng(dir / "slicefolder.png"), "cannot save the dialog"
      folderShot = true
    step("the picture of the folder", folderPicture, proc (f: FrameInfo): bool = true)
    # The recordings say metres. The unit said for the seismic files in Import survey wins.
    step("a unit for the seismic files", proc (f: FrameInfo) =
      f.apply(Command(kind: ckJoin, joinFile: NoSession,
        joinFiles: @[JoinFile(path: sps.x, kind: jkSps)],
        joinUnits: JoinUnits(surveyFromHeaders: true, file: suUsFeet))),
      proc (f: FrameInfo): bool = not f.core.importing and f.core.unitsInForce.file == suUsFeet)
    step("the enabled button is in view", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool = f.inView("cut.runFolder"))
    step("the tip of the enabled button says what it does",
      proc (f: FrameInfo) = f.moveMouse(f.markOf("cut.runFolder").centre),
      proc (f: FrameInfo): bool = tipIs("Slice every recording of the folder and write a file " &
        "for each in the folder above; nothing is replaced"))
    pressStep("Slice the folder", "cut.runFolder", proc (f: FrameInfo): bool =
      f.markNames("cut.folderOutcome Sliced 1 file").len == 1 and
        fileExists(fx.dir / "out" / "a_slice.sgy"))
    step("nothing else was written and the source is as it was", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      doAssert not fileExists(fx.dir / "out" / "b_slice.sgy"), "a file without a shot was sliced"
      doAssert readFile(many / "a.sgy") == before, "the source changed"
      let unit = readFile(fx.dir / "out" / "a_slice.sgy")[3254 .. 3255]
      doAssert unit == "\0\2", "the folder slice did not take the units in force: code " &
        $ord(unit[1])
      # Let the next check find a sliceable recording after the successful run.
      removeFile(fx.dir / "out" / "a_slice.sgy")
      true)
    pressStep("the length box is clicked", "cut.length", proc (f: FrameInfo): bool = true)
    dimmed("a record length that is not usable", "The record length is not usable.",
      proc (f: FrameInfo) = f.typeText("0"),
      proc (f: FrameInfo): bool = f.hasMark("cut.recordMs 0.0"))
    pressStep("the length box is clicked again", "cut.length",
      proc (f: FrameInfo): bool = true)
    step("the valid length is restored", proc (f: FrameInfo) = f.typeText("1000"),
      proc (f: FrameInfo): bool = f.hasMark("cut.recordMs 1000.0"))
    step("the folder is checked with the restored length", proc (f: FrameInfo) =
      f.pressKey(skEnter, true)
      f.pressKey(skEnter, false), checked)
    # An X file alone gives its unit and no position: the recordings' own metres stand.
    step("an X file alone, in US survey feet", proc (f: FrameInfo) =
      f.apply(Command(kind: ckJoin, joinFile: NoSession,
        joinFiles: @[JoinFile(path: sps.x, kind: jkSps)],
        joinUnits: JoinUnits(survey: suUsFeet, fileFromHeaders: true))),
      proc (f: FrameInfo): bool = not f.core.importing and
        f.core.unitsInForce.survey == suUsFeet and f.core.unitsInForce.fileFromHeaders)
    pressStep("Slice the folder with an X file alone", "cut.runFolder",
      proc (f: FrameInfo): bool = not f.core.cutRunning and
        fileExists(fx.dir / "out" / "a_slice.sgy"))
    step("the metre label stands", proc (f: FrameInfo) = discard, proc (f: FrameInfo): bool =
      let unit = readFile(fx.dir / "out" / "a_slice.sgy")[3254 .. 3255]
      doAssert unit == "\0\1", "an X file alone changed the folder slice's unit: code " &
        $ord(unit[1])
      removeFile(fx.dir / "out" / "a_slice.sgy")
      true)
    step("scroll to the start box", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool = f.inView("cut.start"))
    var checkedBefore: seq[JobId] = @[]
    step("remember the last folder check", proc (f: FrameInfo) = checkedBefore = f.timingJobs,
      proc (f: FrameInfo): bool = true)
    editStart("-4000.5", proc (f: FrameInfo): bool =
      doAssert f.hasMark("cut.folderRefused"), "folder accepted -4000.5"
      doAssert f.timingJobs == checkedBefore, "folder checked an invalid start"
      true)
    dimmed("inexact SEG-Y start", BadStart, proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool = true)
    step("SEG-D folder off the shot", proc (f: FrameInfo) = f.format(sfkSegd),
      proc (f: FrameInfo): bool =
      if f.hasMark("cut.format SEG-D Rev 3.on"):
        doAssert f.hasMark("cut.folder.noCarry"), "no folder header warning"
        result = true)
    step("back to SEG-Y", proc (f: FrameInfo) = f.format(sfkSegy),
      proc (f: FrameInfo): bool = f.hasMark("cut.format SEG-Y.on") and f.inView("cut.start"))
    editStart("-1200", proc (f: FrameInfo): bool =
      f.hasMark("cut.startMs -1200.0") and
      f.hasMark("cut.folderCheck 1 recording of 3 files can be sliced (2 shots)."))
    editStart("-200", proc (f: FrameInfo): bool =
      f.hasMark("cut.startMs -200.0") and
      f.hasMark("cut.folderCheck 1 recording of 3 files can be sliced (3 shots)."),
      checkTyping = true)
    pressStep("Slice the folder with a pre-shot start", "cut.runFolder",
      proc (f: FrameInfo): bool = fileExists(fx.dir / "out" / "a_slice.sgy"))
    step("the first trace holds the pre-shot samples", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      var sliced = openSeismic(fx.dir / "out" / "a_slice.sgy")
      defer: sliced.close()
      let trace = sliced.readTraces(0..0)
      for i in 0..<100:
        doAssert trace[0, i] == float32(400 + i), "the slice lost the 200 ms before the shot"
      true)
    dimmed("no shot log", "Load a shot log first.", proc (f: FrameInfo) =
      f.apply(Command(kind: ckClearShotLog)),
      proc (f: FrameInfo): bool = not f.core.shotTableListed and f.hasMark("cut.recordMs 1000.0"))
    var started = false
    var failed = ""
    proc onFrame(f: FrameInfo) =
      if at >= steps.len or failed.len > 0:
        f.stop()
        return
      if not started:
        steps[at].act(f)
        started = true
        (wait, since) = (0, getMonoTime())
      else:
        inc wait
        if wait >= 3 and steps[at].done(f):
          inc at
          started = false
        elif overdue(wait, 400, since):
          failed = steps[at].name & " (" & f.core.cutOutcome & ")"
          f.stop()
    var o = opts
    o.onFrame = onFrame
    let code = run(o)
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, "the cut did not finish: " & failed
    doAssert uiCalls().len == 0, "the UI thread called the file system:\n" & uiCalls().join("\n")
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

when isMainModule:
  main()
