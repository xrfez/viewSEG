## Clicking a grid on its first menu frame missed the Trace quality tick.
## View > Grids > Trace quality in the running frontend, headless: the menu item is always
## active; the window is closed at the start and then a tab beside the Seismic window;
## opening it computes nothing, not even on a listed folder; the File tab measures the
## file shown only, with the statistics lines on top and a table of one row per station
## (Line, Point, Lacks component, the counts: no Index, Component, File or Record column,
## no record number anywhere); a station with a component the data has but it has not is
## listed and counted; the Folder tab starts nothing until Run, takes the folder from the
## dialog, reads its subfolders only when the box says so (off by default; changing it
## drops the answer), counts a station over the files, exports the list, and the window
## closes by its tab's button and returns from the View menu. A folder of shot gathers and
## receiver gathers is not measured: the tab says how many files are of each kind.
##
## Seen to fail: with the Folder tab's job started as soon as a folder is chosen,
## "Folder... chooses the folder" found a folder job before Run; with the subfolders tick
## ignored by the walk, "Run: the folder without its subfolders" did not happen (2 files,
## not 1); with the station counts of the second file not added to the first's, "Run with
## subfolders" saw a row of 1 trace; with the menu item disabled without a folder,
## "View > Grids > Trace quality" found a disabled mark; with the mix measured as one side,
## "a folder of shot and receiver gathers is not measured" found figures.
## Folder keeps the last run and serves it at the scan's minimum when the other inputs match.
## With the old drop and restore, the warning was lost at 8 dB, a report reverted while hidden
## stayed hidden, a wider exclusion could show old noisy counts, and clearing the minimum
## could show a closed-window run's counts under the new folder.
## Omitting them from the File key left "File still shows the old noisy-trace count".
## Treating the first chosen folder as changed inputs hid its prompt to run.
## Skipping the station-moves revision on access downgrade left the old rows visible.
##
## Missing traces reads the same preview of the file shown (one scan), a shot log brings the
## job subtotal line, and the Database tab shows stored counts by component, with the mean RMS
## and its error, pages them, starts again at the first page on a new revision and exports
## the component shown. Seen to fail: with a stale page not restarted (`jobcounttabs.take`),
## "a new revision starts again from the first page" did not happen.
## Removing the empty database, first-page or last-page reason fails the Database option checks.
##
## Export CSV onto the records database (Folder tab) and onto the file a shot log was read
## from (Database tab) is refused as for a data file, and the file is unchanged. Seen to fail:
## with the records database left out of the files an export does not write over
## (`exportTaken`), "Export CSV... does not write over the records database" did not happen
## (the file seam still refused the write, in its own words); with the shot logs' files left
## out, "the CSV is not written over a shot-log file" replaced the shot log.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

## With paragraph spacing between each figure the fourth station dropped out of view.
## Without the SNR statistics, File lost the unchecked message. Omitting the check against
## the scan minimum left Folder without its warning on setting, changing or clearing it.
## Removing the noisy CSV comment fails the shared note assertion in either export.
## Bypassing the noisy rendering loses the wrapped explanation. Removing the height check
## makes the DC offset heading unreachable. An extra tooltip label beside an existing
## Noisy count fails the hover-target check.
## Leaving the SNR comments out of either CSV lost the applied limit or the reason.
## With the unfiltered station table, the File tab showed clean stations by default.
## Removing the mode from the cache key kept All from showing clean stations. Removing the
## clean result or its unmeasured counts lost the corresponding message. Removing the CSV
## scope check described an empty filter as a match. Without the close reset, All stayed on.
## With the worker's end shown before the inbox takes it, "the Folder counts appeared
## before the drain" fails.

import support/viewmenu
import std/[assertions, json, math, monotimes, options, os, sequtils, strutils, times]
import parseSEG
from processSEG/qc/amplitude import AmplitudeParams
import viewSEG/core/[geometry, jobs, noisearea, settings, state]
from viewSEG/core/qualityreport import InputsChanged
from viewSEG/core/reportdocs import QualityColumnNames
import viewSEG/core/records/schema
from viewSEG/core/stationmoves import len
import viewSEG/core/store/db
import viewSEG/remote/tools
import viewSEG/ui/imgui/app
import viewSEG/view/[qualitywords, theme]
import utils/[fixtures, kindfiles, noisefiles, waiting, jobseed]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc clearShots(path: string) =
  var d = db.open(path, RecordsAppId, Migrations)
  d.exec "DELETE FROM job_source"
  d.close()

proc writeTraceAt(w: var SeismicWriter; record, channel: int; line, point: float64;
    component: uint8; status: TraceStatus; samples: openArray[float32]; srcPoint = 1.0) =
  var k = initTraceKeys()
  k.record = float64(record)
  k.channel = float64(channel)
  k.srcLine = 1
  k.srcPoint = srcPoint
  k.srcIndex = 1
  k.rcvLine = line
  k.rcvPoint = point
  k.rcvIndex = 1
  k.intervalUs = 2000
  k.component = component
  k.sensorType = component
  k.status = status
  w.writeTrace(k, samples)

proc seismicFile(path: string; record: int; traces: openArray[tuple[line, point: float64;
    component: uint8; status: TraceStatus; samples: seq[float32]]]) =
  let n = if traces.len == 0: 1 else: traces[0].samples.len
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: n, time: 1_700_000_000.0))
  for i, t in traces:
    writeTraceAt(w, record, i + 1, t.line, t.point, t.component, t.status, t.samples)
  doAssert w.close().len == 0, "file was not written: " & path

proc zeros(n: int): seq[float32] = newSeq[float32](n)

proc wave(): seq[float32] =
  result = newSeq[float32](32)
  for i in 0 ..< 32:
    result[i] = sin(float32(i) * 0.4'f32) * 20

proc main*() =
  var wait = 0
  var since = getMonoTime()

  withFixtures fx:
    let folder = fx.dir / "line"
    createDir(folder / "sub")
    seismicFile(folder / "one.sgd", 7, @[
      (line: 40.0, point: 1.0, component: 1'u8, status: tsLive, samples: zeros(32)),
      (line: 90.0, point: 1.0, component: 1'u8, status: tsLive, samples: wave()),
      (line: 90.0, point: 1.0, component: 2'u8, status: tsLive, samples: wave()),
      (line: 91.0, point: 1.0, component: 1'u8, status: tsLive, samples: wave()),
      (line: 91.0, point: 1.0, component: 2'u8, status: tsLive, samples: wave())])
    seismicFile(folder / "sub" / "two.sgd", 8, @[
      (line: 40.0, point: 1.0, component: 1'u8, status: tsLive, samples: zeros(32)),
      (line: 100.0, point: 1.0, component: 1'u8, status: tsLive, samples: wave()),
      (line: 100.0, point: 1.0, component: 2'u8, status: tsLive, samples: wave()),
      (line: 101.0, point: 1.0, component: 1'u8, status: tsLive, samples: wave()),
      (line: 101.0, point: 1.0, component: 2'u8, status: tsLive, samples: wave())])
    writeFile(folder / "notes.txt", "not seismic\n")
    let untoldDir = fx.dir / "untold"
    createDir(untoldDir)
    for n in 1 .. 2:
      seismicFile(untoldDir / ("slice" & $n & ".sgd"), n, @[
        (line: 5.0, point: float64(n), component: 1'u8, status: tsLive, samples: zeros(32))])
    let both = fx.dir / "both"
    createDir(both)
    copyFile(currentSourcePath().parentDir.parentDir / "samples" / "impulsive" / "continuous" /
      "10_1001.sgd", both / "continuous.sgd")
    let stackDir = fx.dir / "stacks"
    createDir(stackDir)
    writeStackedSegy(stackDir / "stack.sgy")
    let mixed = fx.dir / "mixed"
    createDir(mixed)
    seismicFile(mixed / "shot.sgd", 1, @[
      (line: 10.0, point: 1.0, component: 1'u8, status: tsLive, samples: zeros(32)),
      (line: 10.0, point: 2.0, component: 1'u8, status: tsLive, samples: zeros(32)),
      (line: 10.0, point: 3.0, component: 1'u8, status: tsLive, samples: zeros(32))])
    let clean = fx.dir / "clean.sgd"
    seismicFile(clean, 1, @[
      (line: 90.0, point: 1.0, component: 1'u8, status: tsLive, samples: wave()),
      (line: 91.0, point: 1.0, component: 1'u8, status: tsLive, samples: wave()),
      (line: 92.0, point: 1.0, component: 1'u8, status: tsLive, samples: wave())])
    block receiverGather:
      # (also written to the folder of receiver gathers and a continuous recording)
      var w = openSeismicWriter(both / "receiver.sgd", SegdOutputOptions(
        sampleIntervalUs: 2000, numSamples: 32, time: 1_700_000_000.0, receiverGather: true))
      for shot in 1 .. 3:
        writeTraceAt(w, 2, shot, 10, 7, 1, tsLive, zeros(32), srcPoint = float64(shot))
      doAssert w.close().len == 0, "receiver gather was not written"
    block receiverGatherMixed:
      # one receiver (10 / 7) of three shots
      var w = openSeismicWriter(mixed / "receiver.sgd", SegdOutputOptions(
        sampleIntervalUs: 2000, numSamples: 32, time: 1_700_000_000.0, receiverGather: true))
      for shot in 1 .. 3:
        writeTraceAt(w, 2, shot, 10, 7, 1, tsLive, zeros(32), srcPoint = float64(shot))
      doAssert w.close().len == 0, "receiver gather was not written"
    let outCsv = fx.dir / "out" / "trace-quality.csv"
    let noiseFolder = fx.dir / "noise"
    createDir(noiseFolder)
    let noisy = fx.noisyShot("noise/shot.sgy")
    createDir(fx.dir / "out")
    createDir(fx.dir / "cache")
    createDir(fx.dir / "config")
    createDir(fx.dir / "logs")
    let shots = currentSourcePath().parentDir.parentDir / ".scratch" / "shots"
    createDir(shots)
    let pictures = getEnv("VIEWSEG_QUALITY_PICTURES")
    proc picture(f: FrameInfo; name: string) =
      if pictures.len > 0:
        doAssert f.savePng(pictures / ("quality-" & name & ".png"))

    var asked: seq[DialogKind]
    var answer: seq[string]
    let hook = proc (kind: DialogKind; location: string): seq[string] =
      asked.add kind
      answer

    var steps: seq[Step]
    const StaleMinimum = "Minimum SNR changed. Run again."
    const StaleInputs = "quality.message " & InputsChanged
    var folderFailures: seq[string] = @[]
    proc expectFolder(check: bool; message: string) =
      if not check: folderFailures.add message

    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc has(f: FrameInfo; name: string): bool = f.markOf(name).size.x > 0
    proc jobTitles(f: FrameInfo): seq[string] =
      for j in f.core.jobs.list(): result.add j.spec.title
    proc said(f: FrameInfo; text: string): bool =
      for e in f.core.log:
        if text in e.text: return true
    proc qualityJobs(f: FrameInfo): seq[string] =
      for t in f.jobTitles:
        if t.startsWith("Trace quality"): result.add t

    proc qualityRows(f: FrameInfo): JsonNode =
      let answer = f.core.stateReport(f.frontend, """{"parts":["qualityOptions"]}""")
      let text = parseJson(answer)["content"][0]["text"].getStr
      result = parseJson(text)["qualityOptions"]["options"]

    proc row(f: FrameInfo; id: string): JsonNode =
      for option in f.qualityRows:
        if option["id"].getStr == "quality." & id: return option
      doAssert false, "missing Trace quality row " & id

    var unopenedRows: JsonNode
    step("closed at the start", noop, proc (f: FrameInfo): bool =
      result = wait > 4
      if result:
        doAssert awQuality in f.hiddenWindows, $f.hiddenWindows
        doAssert not f.windowPlace("quality").inSight
        unopenedRows = f.qualityRows
        doAssert f.row("tab.file")["whyNot"].getStr == NeedFile)

    proc listFolder(f: FrameInfo) =
      f.apply Command(kind: ckBrowse, paths: @[folder], showFirst: false)
    proc folderListed(f: FrameInfo): bool =
      not f.core.fileList.scanning and f.core.fileList.folder.len > 0
    step("the folder is listed", listFolder, folderListed)

    proc noFile(f: FrameInfo): bool =
      result = f.has("quality.tab File") and f.has("quality.message " & NeedFile)
      if result:
        doAssert f.qualityRows == unopenedRows, "opening Trace quality changed its options"
        let (m, p) = (f.windowPlace("quality"), f.windowPlace("plot"))
        doAssert m.inSight and m.docked and not m.apart, "not in the centre dock: " & $m
        doAssert abs(m.rect.pos.x - p.rect.pos.x) <= 2 and abs(m.rect.pos.y - p.rect.pos.y) <= 2,
          "not a tab beside the Seismic window: " & $m.rect & " plot " & $p.rect
        doAssert f.qualityJobs.len == 0, "opening the window computed something: " &
          $f.qualityJobs
        doAssert f.markNames("quality.station ").len == 0
    viewStep("Trace quality opens without starting a scan", "Grids", "menu.window.quality", noFile)

    proc showFile(f: FrameInfo) =
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: folder / "one.sgd",
        listFolder: false)
    proc fileStats(f: FrameInfo): bool =
      result = f.has("quality.ready") and f.has("quality.header Line") and f.has("quality.addjob")
      if result:
        doAssert f.has("quality.stat Low SNR not checked. Set Minimum SNR (dB) " &
          "in Project > Project settings... > QC limits."),
          "unchecked File"
        for line in ["Receiver stations in the file: 3", "Traces: 5, 0 killed, 5 measured",
            "Bad traces: 1 (20% of the measured)",
            "Receiver stations with a bad trace: 1 of 3 (33.33%)",
            "Dead: 0, all zero: 1, constant: 0, clipped: 0, spiky: 0, DC offset: 0, " &
            "not finite: 0", "1 receiver station lacks a component (of 2 components)"]:
          doAssert f.has("quality.stat " & line), "no line " & line & " in " &
            $f.markNames("quality.stat ")
        doAssert f.has("quality.counts 5 traces"), $f.markNames("quality.counts ")
        doAssert not f.said("Trace quality in one.sgd is done"),
          "the File tab announced its own end"
        doAssert f.has("quality.station 40 1 1 0 1 1 2 1"), $f.markNames("quality.station ")
        doAssert not f.has("quality.station 90 1 2 0 0 0 - 0"),
          "File showed a clean station by default"
        doAssert f.has("quality.mode With a problem (1)") and f.has("quality.mode All (3)")
        var headers: seq[string] = @[]
        for n in f.markNames("quality.header "): headers.add n[len("quality.header ") .. ^1]
        for h in ["Line", "Point", "Lacks component", "Traces", "Killed", "Bad", "Dead",
            "All zero"]:
          doAssert h in headers, h & " missing from " & $headers
        for h in ["Index", "Component", "File", "Record", "Bad records"]:
          doAssert h notin headers, "a duplicated or record column: " & h
        doAssert not f.has("quality.tab Records") and not f.has("quality.tab Stations")
        doAssert f.qualityJobs == @["Trace quality in one.sgd"], $f.qualityJobs
        doAssert f.has("quality.statsbox")
        doAssert f.savePng(shots / "quality-file.png"), "file shot was not written"
        f.picture("problems-dark")
    step("the File tab: statistics and one row per station", showFile, fileStats)

    proc showAll(f: FrameInfo) =
      let all = f.markNames("quality.mode All (")
      doAssert all.len == 1, $all
      f.click(f.markOf(all[0]).centre)
    proc showProblems(f: FrameInfo) =
      let problems = f.markNames("quality.mode With a problem (")
      doAssert problems.len == 1, $problems
      f.click(f.markOf(problems[0]).centre)
    step("All shows clean stations", showAll, proc (f: FrameInfo): bool =
      doAssert f.has("quality.station 90 1 2 0 0 0 - 0"), "All must show clean stations"
      f.picture("all-dark")
      true)
    if pictures.len > 0:
      step("light theme with All", proc (f: FrameInfo) = f.chooseTheme("everforest-light"),
        proc (f: FrameInfo): bool =
        result = f.theme.mode == tmLight
        if result: f.picture("all-light"))
    step("With a problem hides clean stations again", showProblems, proc (f: FrameInfo): bool =
      doAssert f.has("quality.station 40 1 1 0 1 1 2 1") and
        not f.has("quality.station 90 1 2 0 0 0 - 0"), "With a problem must hide clean stations"
      f.picture("problems-light")
      true)
    proc showClean(f: FrameInfo) =
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: clean, listFolder: false)
    step("a fresh result with no problems shows its measured count", showClean,
        proc (f: FrameInfo): bool =
      result = f.has("quality.ready") and f.has("quality.counts 3 traces")
      if result:
        doAssert f.has("quality.norows 3 stations measured, none with a problem"),
          $f.markNames("quality.norows ") & " " & $f.markNames("quality.mode ")
        doAssert f.has("quality.mode With a problem (0)") and f.has("quality.mode All (3)")
        doAssert f.markNames("quality.station ").len == 0 and
          f.markNames("quality.header ").len == 0
        f.picture("none-light"))
    if pictures.len > 0:
      step("dark theme with no problems", proc (f: FrameInfo) = f.chooseTheme("everforest-dark"),
        proc (f: FrameInfo): bool =
        result = f.theme.mode == tmDark
        if result: f.picture("none-dark"))
    proc setMinimum(f: FrameInfo) =
      f.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 6)
    step("a limit reports stations with no SNR measurement", setMinimum, proc (f: FrameInfo): bool =
      result = f.has("quality.stat SNR not measured")
      if result:
        doAssert f.has("quality.norows 3 stations measured, none with a problem " &
          "(SNR not measured at 3 stations)"), $f.markNames("quality.norows "))
    proc clearMinimum(f: FrameInfo) =
      f.apply Command(kind: ckQcLimits, qcClearSnr: true)
    step("clear the limit", clearMinimum, proc (f: FrameInfo): bool =
      f.has("quality.norows 3 stations measured, none with a problem"))
    proc tightenDc(f: FrameInfo) =
      f.apply Command(kind: ckQcLimits, qcSetAmplitude: true,
        qcAmplitude: AmplitudeParams(dcRatio: 0.001))
    step("a tighter DC limit brings stations into the list", tightenDc,
      proc (f: FrameInfo): bool =
      f.has("quality.mode With a problem (3)") and f.has("quality.station 90 1 1 0 1 0 - 0"))
    proc clearAmplitude(f: FrameInfo) =
      f.apply Command(kind: ckQcLimits, qcClearAmplitude: true)
    step("clearing the DC limit removes the problem", clearAmplitude,
      proc (f: FrameInfo): bool = f.has("quality.norows 3 stations measured, none with a problem"))
    proc killClean(f: FrameInfo) =
      let shown = f.core.shownFile(f.core.findPanel(MainPanel))
      doAssert shown >= 0, "no file is shown"
      doAssert f.core.sessions[shown].diskPath == clean, f.core.sessions[shown].diskPath
      f.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, on: true,
        edited: @[f.core.sessions[shown].base])
    step("a station with only killed traces is counted as unmeasured", killClean,
      proc (f: FrameInfo): bool =
      result = f.has("quality.stat Traces: 3, 1 killed, 2 measured")
      if result:
        doAssert f.has("quality.norows 2 stations measured, none with a problem, 1 not measured"),
          $f.markNames("quality.norows "))

    proc folderTab(f: FrameInfo) = f.click(f.markOf("quality.tab Folder").centre)
    proc folderIdle(f: FrameInfo): bool =
      if not f.has("quality.folderbutton") and wait mod 8 == 4:
        f.click(f.markOf("quality.tab Folder").centre)
      result = f.has("quality.message " & NeedFolder) and f.has("quality.folderbutton")
      if result:
        doAssert not f.has("quality.scanning") and not f.has("quality.ready")
        for t in f.qualityJobs:
          doAssert t != "Trace quality in line", "a folder job before Run"
    step("the Folder tab starts nothing", folderTab, folderIdle)

    proc chooseFolder(f: FrameInfo) =
      asked.setLen 0
      answer = @[folder]
      f.click(f.markOf("quality.folderbutton").centre)
    proc folderChosen(f: FrameInfo): bool =
      result = f.has("quality.folderpath " & folder)
      if result:
        doAssert f.has("quality.message Press Run to measure this folder."),
          "a folder with no prior scan must prompt for its first run"
        doAssert asked == @[dkQualityFolder], $asked
        doAssert f.row("folder")["value"].getStr == folder
        doAssert f.row("subfolders")["value"].getStr == "off"
        doAssert f.core.settings.quality.folder == folder
        doAssert not f.core.settings.quality.subfolders, "subfolders is on by default"
        doAssert not f.has("quality.subfolderson")
        for t in f.qualityJobs:
          doAssert t != "Trace quality in line", "a folder job before Run"
    step("Folder... chooses the folder", chooseFolder, folderChosen)

    viewStep("open Jobs beside Trace quality", "Windows", "menu.window.jobs",
      proc (f: FrameInfo): bool = f.has("jobs"))
    proc run(f: FrameInfo) = f.click(f.markOf("quality.run").centre)
    const FolderJob = "Trace quality in line"
    const FolderDone = FolderJob & " is done."
    defer: holdFinished(0)
    proc runHoldingEnd(f: FrameInfo) =
      holdFinished(int.high)
      f.run()
    proc workerFinished(f: FrameInfo): bool =
      let job = f.core.jobs.info(f.core.folderRun(frQuality).job)
      result = false
      if job.isSome: result = job.get.state == jsDone
    proc takeFolderEnd(f: FrameInfo) =
      doAssert not f.has("quality.ready"), "the Folder counts appeared before the drain"
      doAssert f.has("jobs.running " & FolderJob),
        "Jobs shows the Folder run finished before it is announced"
      holdFinished(0)
    proc folderOff(f: FrameInfo): bool =
      result = f.has("quality.ready") and f.has("quality.counts 1 file, 5 traces")
      if result:
        doAssert f.said(FolderDone), "the Folder run is announced"
        doAssert f.core.notices.anyIt(it.text == FolderDone) and f.has("notice"),
          "the Folder run has a corner notice"
        doAssert f.has("jobs.finished " & FolderJob), "Jobs shows the Folder run finished"
        doAssert f.has("quality.stat Receiver stations in the files: 3"),
          $f.markNames("quality.stat ")
        doAssert f.has("quality.station 40 1 1 0 1 1 2 1"), $f.markNames("quality.station ")
        doAssert f.markNames("quality.station 100 ").len == 0, "the subfolder was read"
        doAssert f.savePng(shots / "quality-folder.png"), "folder shot was not written"
    step("the Folder worker returns", runHoldingEnd, workerFinished)
    step("Run: the folder without its subfolders", takeFolderEnd, folderOff)

    proc tick(f: FrameInfo) = f.click(f.markOf("quality.subfolders").centre)
    proc dropped(f: FrameInfo): bool =
      result = f.core.settings.quality.subfolders and not f.has("quality.ready") and
        f.has(StaleInputs)
    step("Include subfolders drops the answer", tick, dropped)

    proc withSub(f: FrameInfo): bool =
      result = f.has("quality.ready") and f.has("quality.counts 2 files, 10 traces")
      if result:
        # station 40:1 is in both files: one row with the counts of both
        doAssert f.has("quality.station 40 1 2 0 2 2 2 2"), $f.markNames("quality.station ")
        doAssert not f.has("quality.station 100 1 2 0 0 0 - 0"), $f.markNames("quality.station ")
        doAssert f.has("quality.mode With a problem (1)") and f.has("quality.mode All (5)")
        doAssert f.has("quality.stat Receiver stations in the files: 5"),
          $f.markNames("quality.stat ")
        doAssert f.has("quality.stat 1 receiver station lacks a component in at least one file " &
          "(of 2 components)"),
          $f.markNames("quality.stat ")
    step("Run with subfolders: a station counts over the files", run, withSub)

    var exportClicked = false
    proc exportCsv(f: FrameInfo) =
      asked.setLen 0
      answer = @[outCsv]
      f.click(f.markOf("quality.statsbox").centre)
    proc exported(f: FrameInfo): bool =
      if not exportClicked and wait >= 2:
        f.click(f.markOf("quality.export").centre)
        exportClicked = true
      let stats = fx.dir / "out" / "trace-quality-statistics.csv"
      if not fileExists(outCsv) or not fileExists(stats): return false
      let rows = readFile(outCsv).splitLines
      doAssert rows[0] == "# Receiver stations", rows[0]
      let totals = readFile(stats).splitLines
      let note = f.markNames("quality.stat Noisy: louder")
      doAssert note.len == 1, "missing Folder explanation"
      for csv in [rows, totals]:
        doAssert csv[1] == "# Minimum SNR (dB)," and
          csv[2] == "# Low SNR not checked. Set Minimum SNR (dB) " &
          "in Project > Project settings... > QC limits.",
          "SNR export comments"
        doAssert csv[3] == "# " & note[0]["quality.stat ".len..^1],
          "missing noisy CSV comment: " & csv[3]
      doAssert totals[5].endsWith(",,,") and rows[6].endsWith(",,")
      doAssert rows[4] == "# Station rows: all stations (no text filter)", rows[4]
      doAssert rows[5].startsWith("line,point,lacking components,files lacking,seen,killed,bad,"),
        rows[0]
      doAssert rows[6].startsWith("40,1,2,2,2,0,2,"), rows[6]
      doAssert rows[7].startsWith("90,1,,0,2,0,0,"), rows[7]
      doAssert rows.len == 12 and rows[11] == "", $rows
      doAssert asked == @[dkExportQuality], "asked for " & $asked
      true
    step("Export CSV... writes the stations", exportCsv, exported)

    var refused = false
    let dataSize = getFileSize(folder / "one.sgd")
    proc exportOnData(f: FrameInfo) =
      asked.setLen 0
      answer = @[folder / "one.sgd"]
      f.click(f.markOf("quality.export").centre)
    proc exportRefused(f: FrameInfo): bool =
      result = f.has("quality.exported " & ExportIsData)
      if result: doAssert getFileSize(folder / "one.sgd") == dataSize, "a data file was written"
    step("Export CSV... refuses a file of the scan", exportOnData, exportRefused)

    proc isDatabase(path: string): bool = readFile(path).startsWith("SQLite format 3")
    proc exportTo(mark, path: string): proc (f: FrameInfo) =
      result = proc (f: FrameInfo) =
        answer = @[path]
        f.click(f.markOf(mark).centre)
    let outAgain = fx.dir / "out" / "quality-again.csv"
    step("the Folder tab writes another CSV", exportTo("quality.export", outAgain),
      proc (f: FrameInfo): bool = fileExists(outAgain) and f.has("quality.exported " & Written))
    step("Export CSV... does not write over the records database",
      proc (f: FrameInfo) =
      doAssert isDatabase(f.core.recordsFile)
      exportTo("quality.export", f.core.recordsFile)(f),
      proc (f: FrameInfo): bool =
      result = f.has("quality.exported " & ExportIsData) or not isDatabase(f.core.recordsFile)
      if result:
        doAssert isDatabase(f.core.recordsFile), "the records database was replaced")

    proc sortColumn(name: string) =
      let column = "quality.header " & name
      step("sort problem rows by " & name, noop, proc (f: FrameInfo): bool =
        result = f.has("quality.sort " & name)
        if result:
          doAssert f.markNames("quality.station ") == @["quality.station 40 1 2 0 2 2 2 2"]
        elif wait mod 5 == 3:
          doAssert wait < 50, name & " sort was not reached: " & $f.markNames("quality.header ")
          let line = f.markOf("quality.header Line").centre
          let filter = f.markOf("quality.filter")
          let right = filter.pos.x + filter.size.x
          let at = f.markOf(column).centre
          if (at.x > line.x and at.x < right) or name == ColLine:
            f.click(at)
          else:
            let inside = vec2(filter.centre.x, line.y + 30)
            f.moveMouse(inside)
            f.scrollWheel(inside, 0, sideways = 4))
    for name in QualityColumnNames: sortColumn(name)

    var filterAt = vec2(0, 0)
    proc startFilter(f: FrameInfo) =
      filterAt = f.markOf("quality.filter").centre
      f.moveMouse(filterAt)
    proc filtered(f: FrameInfo): bool =
      if wait == 3: f.pressMouse(filterAt, true)
      if wait == 5: f.pressMouse(filterAt, false)
      if wait == 7: f.typeText("100")
      if wait < 14: return false
      f.has("quality.norows " & NoRows) and f.has("quality.mode With a problem (1)") and
        f.has("quality.mode All (5)")
    step("the text filter searches within problems", startFilter, filtered)
    step("All applies the same text filter", showAll, proc (f: FrameInfo): bool =
      result = wait >= 7
      if result:
        let rows = f.markNames("quality.station ")
        doAssert rows == @["quality.station 100 1 2 0 0 0 - 0"], $rows)
    let filteredCsv = fx.dir / "out" / "filtered.csv"
    step("problems mode still exports stations matching the text filter", showProblems,
      proc (f: FrameInfo): bool = f.has("quality.norows " & NoRows))
    step("the station CSV names the text filter", exportTo("quality.export", filteredCsv),
      proc (f: FrameInfo): bool =
      result = fileExists(filteredCsv) and f.has("quality.exported " & Written)
      if result:
        let rows = readFile(filteredCsv).splitLines
        doAssert rows[4] == "# Station rows: all stations matching \"100\"", $rows
        doAssert rows[6].startsWith("100,1,") and rows.len == 8, $rows)
    step("All stays on while looking at another result", showAll,
      proc (f: FrameInfo): bool =
      f.markNames("quality.station ") == @["quality.station 100 1 2 0 0 0 - 0"])

    proc fileTab(f: FrameInfo) =
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: folder / "sub" / "two.sgd",
        listFolder: false)
    proc followsFile(f: FrameInfo): bool =
      if not f.has("quality.stat Traces: 5, 0 killed, 5 measured") and wait mod 8 == 4:
        f.click(f.markOf("quality.tab File").centre)
      result = f.has("quality.ready") and f.has("quality.stat Traces: 5, 0 killed, 5 measured")
      if result:
        # (the Folder tab's filter box says 100; this tab's box is its own, empty)
        doAssert f.has("quality.station 100 1 2 0 0 0 - 0") and
          f.has("quality.station 40 1 1 0 1 1 2 1") and
          not f.has("quality.station 90 1 2 0 0 0 - 0"), $f.markNames("quality.station ")
        doAssert f.has("quality.counts 5 traces")
    step("the File tab follows the file shown", fileTab, followsFile)

    proc unreadButton(f: FrameInfo): bool = f.has("quality.unread")
    step("the Unread button is there", noop, unreadButton)

    var closed = false
    proc closeIt(f: FrameInfo) = discard
    proc closedDone(f: FrameInfo): bool =
      if not closed and wait >= 3:
        let at = f.tabCloseAt("quality")
        doAssert at.x > 0, "no tab close button"
        f.click(at)
        closed = true
      result = closed and awQuality in f.hiddenWindows and not f.windowPlace("quality").inSight
      if result:
        doAssert f.row("subfolders")["value"].getStr == "on"
        doAssert f.row("filter")["value"].getStr == "", "the user's filter leaked into state"
    step("the window's close button hides it", closeIt, closedDone)

    var jobsBefore = 0
    proc showOther(f: FrameInfo) =
      jobsBefore = f.qualityJobs.len
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: folder / "one.sgd",
        listFolder: false)
    proc hiddenIdle(f: FrameInfo): bool =
      result = wait >= 15
      if result:
        doAssert f.qualityJobs.len == jobsBefore, "a job started for the file shown while the " &
          "window was hidden: " & $f.qualityJobs
    step("hidden: no job starts for the file shown", showOther, hiddenIdle)

    proc returned(f: FrameInfo): bool =
      f.windowPlace("quality").inSight and f.has("quality.tab File")
    viewStep("the View menu brings it back", "Grids", "menu.window.quality", returned)

    proc measuresOnReturn(f: FrameInfo): bool =
      result = f.qualityJobs.len > jobsBefore and f.has("quality.ready")
    step("back in sight it measures the file then shown", noop, measuresOnReturn)

    proc backToFolder(f: FrameInfo) = f.click(f.markOf("quality.tab Folder").centre)
    proc folderKept(f: FrameInfo): bool =
      if not f.has("quality.counts 2 files, 10 traces") and wait mod 8 == 4:
        f.click(f.markOf("quality.tab Folder").centre)
      result = f.has("quality.counts 2 files, 10 traces")
      if result:
        doAssert f.has("quality.norows " & NoRows), "reopening must reset All to With a problem"
    step("hiding kept the Folder answer", backToFolder, folderKept)
    proc clearFolderFilter(f: FrameInfo) =
      f.click(f.markOf("quality.filter").centre)
      f.pressKey(skEnd, true)
      f.pressKey(skEnd, false)
      f.pressKey(skBackspace, true, {smCtrl})
      f.pressKey(skBackspace, false)
    step("clearing the Folder filter shows its problem row", clearFolderFilter,
      proc (f: FrameInfo): bool =
      f.markNames("quality.station ") == @["quality.station 40 1 2 0 2 2 2 2"])
    step("hidden and back: the finished Folder preview was let go",
      proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      f.core.jobCounts.previewStatus(jcQualityFolder) == psNone)

    proc mixedTab(f: FrameInfo) = f.click(f.markOf("quality.tab Folder").centre)
    proc mixedIdle(f: FrameInfo): bool =
      if not f.has("quality.folderbutton") and wait mod 8 == 4:
        f.click(f.markOf("quality.tab Folder").centre)
      result = f.has("quality.folderbutton")
    step("the Folder tab, to measure a mixed folder", mixedTab, mixedIdle)
    proc chooseMixed(f: FrameInfo) =
      answer = @[mixed]
      f.click(f.markOf("quality.folderbutton").centre)
    proc mixedChosen(f: FrameInfo): bool = f.core.settings.quality.folder == mixed
    step("Folder... chooses the mixed folder", chooseMixed, mixedChosen)
    proc runMixed(f: FrameInfo) = f.click(f.markOf("quality.run").centre)
    proc mixedSaid(f: FrameInfo): bool =
      let said = f.markNames("quality.message The files are not all of one kind")
      result = f.has("quality.ready") and said.len == 1
      if result:
        doAssert "1 is a shot gather" in said[0] and "1 is a receiver gather" in said[0] and
          "Files window" in said[0], said[0]
        doAssert f.markNames("quality.counts ").len == 0 and
          f.markNames("quality.row ").len == 0, "figures for a mix"
    step("a folder of shot and receiver gathers is not measured, and says so", runMixed,
      mixedSaid)

    proc chooseStack(f: FrameInfo) =
      answer = @[stackDir]
      f.click(f.markOf("quality.folderbutton").centre)
    proc stackChosen(f: FrameInfo): bool = f.core.settings.quality.folder == stackDir
    step("Folder... chooses a folder of one stacked file", chooseStack, stackChosen)
    proc runStack(f: FrameInfo) = f.click(f.markOf("quality.run").centre)
    proc stackSaid(f: FrameInfo): bool =
      f.has("quality.ready") and f.has("quality.message 1 stacked file was left out: " &
        "a stacked section has no source or receiver.")
    step("a stacked file is left out, and the window says so", runStack, stackSaid)

    proc chooseUntoldDir(f: FrameInfo) =
      answer = @[untoldDir]
      f.click(f.markOf("quality.folderbutton").centre)
    proc untoldDirChosen(f: FrameInfo): bool = f.core.settings.quality.folder == untoldDir
    step("Folder... chooses the folder of files that cannot be told", chooseUntoldDir,
      untoldDirChosen)
    proc runUntold(f: FrameInfo) = f.click(f.markOf("quality.run").centre)
    proc nothingMeasured(f: FrameInfo): bool =
      result = f.has("quality.ready") and
        f.markNames("quality.message 2 files were not measured").len == 1
      if result:
        doAssert f.markNames("quality.message 2 files of one receiver").len == 0
    step("files that cannot be told and no file told: not measured, and it says so",
      runUntold, nothingMeasured)
    proc chooseShot(f: FrameInfo) =
      f.click(f.markOf("quality.untold shot gathers").centre)
    proc untoldChosen(f: FrameInfo): bool =
      result = f.core.settings.quality.untold == ukShot and not f.has("quality.ready")
    step("the choice for them is taken, and drops the answer", chooseShot, untoldChosen)
    proc runAgain(f: FrameInfo) = f.click(f.markOf("quality.run").centre)
    proc takenAsShots(f: FrameInfo): bool =
      result = f.has("quality.ready") and f.markNames("quality.message 2 files of one " &
        "receiver and one source are taken as shot gathers, as chosen.").len == 1
      if result: doAssert f.has("quality.counts 2 files, 2 traces"), $f.markNames("quality.counts")
    step("run again: they are measured as shot gathers, and it says so", runAgain,
      takenAsShots)

    proc chooseBoth(f: FrameInfo) =
      answer = @[both]
      f.click(f.markOf("quality.folderbutton").centre)
    proc bothChosen(f: FrameInfo): bool = f.core.settings.quality.folder == both
    step("Folder... chooses the folder of a receiver gather and a continuous recording",
      chooseBoth, bothChosen)
    proc runBoth(f: FrameInfo) = f.click(f.markOf("quality.run").centre)
    proc bothSides(f: FrameInfo): bool =
      result = f.has("quality.ready") and f.has("quality.side receivers") and
        f.has("quality.side sources")
      if result:
        doAssert f.markNames("quality.stat Receiver stations").len > 0 and
          f.markNames("quality.stat Source stations").len == 0, "the side with more traces"
    step("traces on both sides: the choice appears, the side with more traces shows",
      runBoth, bothSides)
    proc chooseSources(f: FrameInfo) = f.click(f.markOf("quality.side sources").centre)
    proc sourcesShown(f: FrameInfo): bool =
      result = f.markNames("quality.stat Source stations").len > 0
      if result:
        doAssert f.has("quality.counts 1 file, 3 traces"), $f.markNames("quality.counts ")
        doAssert f.has("quality.mode With a problem (3)") and f.has("quality.mode All (3)"),
          $f.markNames("quality.mode ")
        doAssert f.markNames("quality.station ").len == 3, $f.markNames("quality.station ")
        let note = f.markNames("quality.stat Noisy: louder")
        doAssert note.len == 1 and "near the receiver" in note[0], $note
    step("the other side shows the receiver gather's sources", chooseSources, sourcesShown)
    let sourceCsv = fx.dir / "out" / "sources.csv"
    step("the source-side export explains its noisy count", exportTo("quality.export", sourceCsv),
      proc (f: FrameInfo): bool =
      result = fileExists(sourceCsv) and f.has("quality.exported " & Written)
      if result:
        let rows = readFile(sourceCsv).splitLines
        doAssert rows[0] == "# Source stations" and "near the receiver" in rows[3], $rows)
    step("set a minimum with the sources side selected", proc (f: FrameInfo) =
      f.apply(Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 6)),
      proc (f: FrameInfo): bool = f.has("quality.message " & StaleMinimum))
    step("clearing the minimum keeps the same report side", proc (f: FrameInfo) =
      f.apply(Command(kind: ckQcLimits, qcClearSnr: true)), proc (f: FrameInfo): bool =
      expectFolder(sourcesShown(f), "restoring the minimum must keep the selected side")
      true)

    proc showNoisyShot(f: FrameInfo) =
      var settings = f.core.settings
      settings.noise = NoiseSettings(choice: ncRadius, radius: 300)
      settings.quality.folder = noiseFolder
      f.apply Command(kind: ckSettings, settings: settings)
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: noisy, listFolder: false)
    step("the noise survey is ready to scan", showNoisyShot, proc (f: FrameInfo): bool =
      let shown = f.core.shownFile(f.core.findPanel(MainPanel))
      shown >= 0 and f.core.sessions[shown].diskPath == noisy and
        f.core.checkingWords(noisy).len == 0 and f.has("quality.folderpath " & noiseFolder) and
        f.has(StaleInputs))
    proc treatAsShot(f: FrameInfo) =
      # The fixture has no line and point, so name its recording kind for the reports.
      f.apply Command(kind: ckTreatAs, treatPath: noisy, treatKind: "shot")
    step("the file is treated as a shot gather", treatAsShot, proc (f: FrameInfo): bool =
      f.core.treatOf(noisy).kind.isSome)
    proc selectFileTab(f: FrameInfo) = f.click(f.markOf("quality.tab File").centre)
    proc noisyCountShown(f: FrameInfo): bool =
      var shown = false
      for name in f.markNames("quality.stat Noisy: "):
        if "tested (" in name: shown = true
      f.has("quality.ready") and shown
    step("File shows a noisy-trace count", selectFileTab, proc (f: FrameInfo): bool =
      if f.has("quality.folderbutton"):
        if wait mod 8 == 4: selectFileTab(f)
      elif f.has("quality.ready"):
        doAssert f.has("quality.counts 64 traces") and noisyCountShown(f),
          $f.markNames("quality.counts ") & " " & $f.markNames("quality.stat ") &
          " " & $f.markNames("quality.message ")
        doAssert f.has("quality.noisy full"), "missing wrapped File explanation"
        return true
      false)
    let fileCsv = fx.dir / "out" / "file.csv"
    step("the File export explains its noisy count", exportTo("quality.export", fileCsv),
      proc (f: FrameInfo): bool =
      result = fileExists(fileCsv) and f.has("quality.exported " & Written)
      if result:
        let rows = readFile(fileCsv).splitLines
        doAssert "within 300" in rows[3], $rows)
    var originalSize: (int, int)
    step("the noisy shot's table is available", proc (f: FrameInfo) =
      originalSize = f.windowSize
      showAll(f), proc (f: FrameInfo): bool = f.has("quality.header Line"))
    step("a short window keeps the noisy explanation in a tooltip", proc (f: FrameInfo) =
      f.resizeWindow(900, 780), proc (f: FrameInfo): bool =
      result = f.windowSize == (900, 780)
      if result:
        doAssert f.has("quality.noisy compact"), "missing compact noisy explanation"
        var count = ""
        for name in f.markNames("quality.stat Noisy: "):
          if "tested (" in name: count = name
        doAssert count.len > 0 and f.markOf(count) == f.markOf("quality.noisy compact"),
          "compact explanation must use the Noisy count as its hover target"
        doAssert f.has("quality.header Line") and f.markNames("quality.station ").len > 0,
          "small window lost the station table")
    step("the wrapped explanation returns when there is room", proc (f: FrameInfo) =
      f.resizeWindow(originalSize[0], originalSize[1]), proc (f: FrameInfo): bool =
      f.windowSize == originalSize and f.has("quality.noisy full"))
    step("restore the problem-station list", showProblems, proc (f: FrameInfo): bool =
      wait >= 4)
    step("switch to Folder to measure the same shot", folderTab, proc (f: FrameInfo): bool =
      if not f.has("quality.folderbutton") and wait mod 8 == 4: folderTab(f)
      f.has(StaleInputs) and f.has("quality.folderpath " & noiseFolder))
    step("Folder shows its noisy-trace count", run, proc (f: FrameInfo): bool =
      f.has("quality.counts 1 file, 64 traces") and noisyCountShown(f))

    proc agentQualityRun(f: FrameInfo): JsonNode =
      let reply = f.core.stateReport(f.frontend, """{"parts":["quality"],"rows":1}""")
      let content = parseJson(reply)["content"][0]["text"].getStr
      result = parseJson(content)["quality"]["run"]

    proc runsWithheld(f: FrameInfo): bool =
      result = not f.has("quality.ready") and not f.has("quality.scanning") and
        f.markNames("quality.counts ").len == 0 and f.markNames("quality.station ").len == 0

    proc stale(f: FrameInfo): bool =
      doAssert f.has("quality.message " & StaleMinimum) and
        f.runsWithheld, "stale Folder"
      doAssert f.has("quality.addjob.off"), "a stale Folder preview can still add job counts"
      let answer = f.agentQualityRun
      doAssert answer{"note"}.getStr == StaleMinimum and answer["rows"].len == 0 and
        not answer.hasKey("summary"), "stale quality.run"
      result = f.has("quality.run")
    step("set the minimum", proc (f: FrameInfo) =
      f.apply(Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: -100)), stale)
    step("run with the minimum", run, proc (f: FrameInfo): bool =
      result = f.has("quality.ready")
      if result:
        doAssert f.markNames("quality.stat Low SNR 0 of ").len == 1, "tested zero")
    step("change the minimum", proc (f: FrameInfo) =
      f.apply(Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 100)), stale)
    step("change the minimum from 100 to 8", proc (f: FrameInfo) =
      f.apply(Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 8)),
      proc (f: FrameInfo): bool =
      let answer = f.agentQualityRun
      expectFolder(f.has("quality.message " & StaleMinimum) and f.runsWithheld and
        answer{"note"}.getStr == StaleMinimum and not answer.hasKey("summary"),
        "both reads must stay stale at 8 dB")
      true)
    step("set the minimum back to the scan's", proc (f: FrameInfo) =
      f.apply(Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: -100)),
      proc (f: FrameInfo): bool =
      result = f.has("quality.ready")
      if result:
        let answer = f.agentQualityRun
        doAssert f.markNames("quality.stat Low SNR 0 of ").len == 1 and
          not f.has("quality.message " & StaleMinimum) and answer["rows"].len == 1 and
          answer["summary"]["minSnrDb"].getFloat == -100, "served again")
    step("change the minimum again", proc (f: FrameInfo) =
      f.apply(Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 100)), stale)
    proc subfoldersAndBack(f: FrameInfo) =
      var settings = f.core.settings
      settings.quality.subfolders = not settings.quality.subfolders
      f.apply Command(kind: ckSettings, settings: settings)
      f.apply(Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: -100))
    step("another folder reading is not the scan's even at its minimum", subfoldersAndBack,
      proc (f: FrameInfo): bool =
      result = f.has(StaleInputs)
      if result:
        doAssert not f.has("quality.ready"), "the report of other inputs was served")
    step("run again at the scan's minimum", run, proc (f: FrameInfo): bool =
      f.has("quality.ready") and f.markNames("quality.stat Low SNR 0 of ").len == 1)
    step("change the minimum a third time", proc (f: FrameInfo) =
      f.apply(Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 100)), stale)
    proc allLow(f: FrameInfo): bool =
      result = f.has("quality.ready")
      if result:
        let lines = f.markNames("quality.stat Low SNR ")
        doAssert lines.len == 1 and lines[0].endsWith(" tested (below 100 dB)") and
          "Low SNR 0 of " notin lines[0], "low traces"
    step("run with the higher minimum", run, allLow)
    step("File rescans at the higher minimum", selectFileTab, proc (f: FrameInfo): bool =
      if f.has("quality.folderbutton") and wait mod 8 == 4: selectFileTab(f)
      not f.has("quality.folderbutton") and allLow(f))
    step("return to the folder", folderTab, proc (f: FrameInfo): bool =
      if not f.has("quality.folderbutton") and wait mod 8 == 4: folderTab(f)
      f.has("quality.folderbutton") and allLow(f))
    step("clear the minimum", proc (f: FrameInfo) =
      f.apply(Command(kind: ckQcLimits, qcClearSnr: true)), stale)
    step("run without a minimum", run, proc (f: FrameInfo): bool =
      f.has("quality.ready") and f.markNames("quality.stat Low SNR not checked.").len == 1)

    step("make a temporary station move", proc (f: FrameInfo) =
      f.apply Command(kind: ckAgentLevel, agentLevel: alChange)
      f.apply(Command(kind: ckStationMove, origin: coAgent, moveLine: 100, movePoint: 101,
        moveIndex: 1, moveX: 200, moveY: 400)), proc (f: FrameInfo): bool =
      f.core.stationMoves.len == 1 and f.has(StaleInputs) and f.runsWithheld)
    step("scan with the temporary move", run, noisyCountShown)
    step("lower access and drop the temporary move", proc (f: FrameInfo) =
      f.apply(Command(kind: ckAgentLevel, agentLevel: alLook)), proc (f: FrameInfo): bool =
      if f.core.stationMoves.len != 0: return false
      expectFolder(f.has(StaleInputs) and f.runsWithheld,
        "the Folder tab must withhold the scan after a temporary move is dropped")
      true)
    step("restore agent access", proc (f: FrameInfo) =
      f.apply(Command(kind: ckAgentLevel, agentLevel: alKeep)), proc (f: FrameInfo): bool =
      f.core.agentLevel == alKeep)

    step("hide before a folder run", proc (f: FrameInfo) =
      f.click(f.tabCloseAt("quality")), proc (f: FrameInfo): bool =
      awQuality in f.hiddenWindows and not f.windowPlace("quality").inSight)
    proc runHidden(f: FrameInfo) =
      f.apply Command(kind: ckRunQuality, origin: coAgent)
    step("run while hidden", runHidden, proc (f: FrameInfo): bool =
      f.core.folderRun(frQuality).stage == rsDone)
    proc changeHidden(f: FrameInfo) =
      f.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 6)
    step("set a minimum before opening the report", changeHidden,
      proc (f: FrameInfo): bool = f.core.project.doc.qcLimits.minSnrDb == some(6.0))
    viewStep("reopen after the run", "Grids", "menu.window.quality", returned)
    step("a completed run first shown after the change is stale", folderTab,
      proc (f: FrameInfo): bool =
      if not f.has("quality.folderbutton") and wait mod 8 == 4: folderTab(f)
      f.has("quality.folderbutton") and stale(f))
    step("run with the new minimum", run, proc (f: FrameInfo): bool =
      f.has("quality.ready") and f.markNames("quality.stat Low SNR ").len == 1)

    step("hide a completed scan", proc (f: FrameInfo) =
      f.click(f.tabCloseAt("quality")), proc (f: FrameInfo): bool =
      awQuality in f.hiddenWindows and not f.windowPlace("quality").inSight)
    step("change the minimum and set it back while hidden", proc (f: FrameInfo) =
      f.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 100)
      f.apply(Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 6)), proc (f: FrameInfo): bool =
      f.core.project.doc.qcLimits.minSnrDb == some(6.0))
    viewStep("open the window at the scan's minimum", "Grids", "menu.window.quality", returned)
    step("both reads serve the report after the hidden changes", folderTab,
      proc (f: FrameInfo): bool =
      if not f.has("quality.folderbutton"):
        if wait mod 8 == 4: folderTab(f)
        return false
      let answer = f.agentQualityRun
      expectFolder(noisyCountShown(f) and answer.hasKey("summary") and answer["rows"].len == 1,
        "both reads must serve the scan after the minimum is restored while hidden")
      true)

    # Run again so the noise check starts with a fresh report on either implementation.
    step("refresh the report at 6 dB", run, noisyCountShown)
    step("clear the minimum before widening the noise exclusion", proc (f: FrameInfo) =
      f.apply(Command(kind: ckQcLimits, qcClearSnr: true)), stale)
    proc widenNoiseArea(f: FrameInfo) =
      f.apply Command(kind: ckNoiseOptions, origin: coAgent,
        noiseOptions: NoiseOptions(choice: nocRadius, radius: 2000))
      f.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 6)
    step("restore the minimum with a wider noise exclusion", widenNoiseArea,
      proc (f: FrameInfo): bool =
      doAssert f.core.noiseInEffect.radius == 2000
      let answer = f.agentQualityRun
      expectFolder(f.has(StaleInputs) and f.runsWithheld and
        not answer.hasKey("summary") and answer["rows"].len == 0,
        "both reads must withhold the report after widening the noise exclusion")
      true)

    step("hide the window before the agent scans the noise folder", proc (f: FrameInfo) =
      f.click(f.tabCloseAt("quality")), proc (f: FrameInfo): bool =
      awQuality in f.hiddenWindows and not f.windowPlace("quality").inSight)
    step("scan the noise folder without a minimum while closed", proc (f: FrameInfo) =
      f.apply Command(kind: ckQcLimits, qcClearSnr: true)
      runHidden(f), proc (f: FrameInfo): bool =
      f.core.folderRun(frQuality).stage == rsDone)
    step("select another folder and set a minimum while closed", proc (f: FrameInfo) =
      var settings = f.core.settings
      settings.quality.folder = mixed
      f.apply Command(kind: ckSettings, settings: settings)
      changeHidden(f), proc (f: FrameInfo): bool =
      f.core.settings.quality.folder == mixed and f.core.project.doc.qcLimits.minSnrDb.isSome)
    viewStep("open on the new folder", "Grids", "menu.window.quality", returned)
    step("check the new folder before clearing the minimum", folderTab,
      proc (f: FrameInfo): bool =
      if not f.has("quality.folderbutton"):
        if wait mod 8 == 4: folderTab(f)
        return false
      expectFolder(f.has(StaleInputs) and f.runsWithheld,
        "the new folder must show Press Run before the minimum is cleared")
      true)
    step("clear the minimum while viewing the new folder", proc (f: FrameInfo) =
      f.apply(Command(kind: ckQcLimits, qcClearSnr: true)), proc (f: FrameInfo): bool =
      let answer = f.agentQualityRun
      expectFolder(f.has("quality.folderpath " & mixed) and f.has(StaleInputs) and
        f.runsWithheld and not answer.hasKey("summary") and answer["rows"].len == 0,
        "the new folder must never show the closed-window scan's counts")
      true)
    step("File rescans with the wider noise exclusion", selectFileTab, proc (f: FrameInfo): bool =
      let folderOn = f.has("quality.folderbutton")
      if folderOn and wait mod 8 == 4: selectFileTab(f)
      result = not folderOn and f.has("quality.ready") and f.has("quality.counts 64 traces")
      if result:
        var percent = false
        for name in f.markNames("quality.stat Noisy: "):
          if "tested (" in name: percent = true
        doAssert not percent, "File still shows the old noisy-trace count"
        let notes = f.markNames("quality.stat Noisy: louder")
        doAssert notes.len == 1 and "0 noisy of 0 tested" in notes[0], $notes)

    # Missing traces and Trace quality share one preview of the file shown
    let planX = fx.dir / "plan.x"
    var record = ' '.repeat(80)
    proc put(at: int; text: string) = record[at - 1 ..< at - 1 + text.len] = text
    for (column, text) in [(1, "X"), (8, "1".align(8)), (18, "1.00".align(10)),
        (28, "1.00".align(10)), (38, "1"), (39, "1".align(5)), (44, "4".align(5)),
        (49, "1"), (50, "1.00".align(10)), (60, "1".align(10)), (70, "4".align(10)),
        (80, "1")]:
      put(column, text)
    writeFile(planX, "H00 SPS format version number   SPS 2.1;\n" & record & "\n")
    proc previewJobs(f: FrameInfo): int =
      for j in f.core.jobs.list():
        if j.spec.title.startsWith("Trace quality in ") or
            j.spec.title.startsWith("Missing traces in "): inc result
    var scans = 0
    step("a relation file, for both reports to have a File answer",
      proc (f: FrameInfo) = f.apply(Command(kind: ckLoadSurvey, paths: @[planX])),
      proc (f: FrameInfo): bool =
      result = f.core.survey.layers.len > 0 and f.core.jobs.active.len == 0 and
        f.has("quality.ready") and f.core.jobCounts.previewStatus(jcQuality) == psReady
      if result:
        scans = f.previewJobs
        doAssert f.markNames("quality.subtotal").len == 0, "a job subtotal with no shot log")
    viewStep("Missing traces reads the scan Trace quality made, and starts none",
      "Grids", "menu.window.missing", proc (f: FrameInfo): bool =
      result = f.has("missing.ready")
      if result:
        doAssert f.core.jobCounts.previewConsumers(jcQuality) == {jcMissing, jcQuality},
          $f.core.jobCounts.previewConsumers(jcQuality)
        doAssert f.previewJobs == scans, "a second scan of the same file")
    var closedMissing = false
    step("closing Missing traces leaves Trace quality its preview",
      proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      if not closedMissing and wait >= 3:
        let at = f.tabCloseAt("missing")
        if at.x > 0:
          f.click(at)
          closedMissing = true
      result = closedMissing and awMissing in f.hiddenWindows and wait > 12
      if result:
        doAssert f.core.jobCounts.previewStatus(jcQuality) == psReady and
          f.core.jobCounts.previewConsumers(jcQuality) == {jcQuality},
          $f.core.jobCounts.previewConsumers(jcQuality))

    # the job's share of what was measured, once there is a shot log to match
    let shotCsv = fx.dir / "shotlog.csv"
    writeFile(shotCsv, "Time,Line,Point\n2024-03-01 00:00:00,9,9\n")
    step("a shot log: the File tab says how much of the measured the job would count",
      proc (f: FrameInfo) = f.apply(Command(kind: ckImportShotLog, logPath: shotCsv)),
      proc (f: FrameInfo): bool =
      result = f.markNames("quality.subtotal Job subtotal: 0 of the 4 traces").len == 1
      if result: doAssert f.has("quality.counts 4 traces"))

    # The Database tab
    let dbCsv = fx.dir / "database.csv"
    proc dbHas(f: FrameInfo; text: string): bool = f.has("quality.db." & text)
    proc dbRows(f: FrameInfo): seq[string] = f.markNames("quality.db.row|")
    proc press(name: string): proc (f: FrameInfo) =
      result = proc (f: FrameInfo) = f.click(f.markOf(name).centre)
    step("the Database tab with nothing stored says so", press("quality.tab Database"),
      proc (f: FrameInfo): bool =
      if not f.dbHas("receivers") and wait mod 8 == 4:
        f.click(f.markOf("quality.tab Database").centre)
      result = f.dbHas("message No job counts yet.")
      if result:
        doAssert f.row("database.export"){"whyNot"}.getStr == "No job counts yet.",
          "Database export should give the empty database reason")
    step("stored counts appear",
      proc (f: FrameInfo) =
      clearShots(f.core.recordsFile)
      seedJobCounts(f.core.recordsFile),
      proc (f: FrameInfo): bool = f.dbRows.len == 4)
    for (name, count) in [("Hydrophone", "|-|-"), ("Inline", "|-|-"), ("Crossline", "|-|-")]:
      step("the " & name & " figures are its own", press("quality.db.component " & name),
        proc (f: FrameInfo): bool =
        f.dbRows.len == 4 and f.dbRows[0].startsWith("quality.db.row|10|1|-|-|"))
    step("the vertical figures, with the mean RMS and its error",
      press("quality.db.component Vertical"), proc (f: FrameInfo): bool =
      result = f.dbRows.len == 4 and f.dbRows[0].startsWith("quality.db.row|10|1|4|0|")
      if result:
        doAssert f.dbRows[0].endsWith("|8.0|4|2.0000|0.250|-|-|not measured|"), f.dbRows[0]
        doAssert f.row("database.component")["value"].getStr == ""
        doAssert f.row("database.previous"){"whyNot"}.getStr == "The first page is shown.",
          "Previous should give the first-page reason"
        doAssert f.row("database.next"){"whyNot"}.getStr == "There is no next page.",
          "Next should give the last-page reason"
        doAssert f.savePng(shots / "quality-database.png"))
    step("Export CSV... writes the Database tab's component",
      proc (f: FrameInfo) =
      answer = @[dbCsv]
      f.click(f.markOf("quality.db.export").centre),
      proc (f: FrameInfo): bool =
      result = fileExists(dbCsv)
      if result:
        let lines = readFile(dbCsv).strip.splitLines
        doAssert lines.len == 7, $lines
        doAssert lines[1] == "# component: Vertical", lines[1]
        doAssert ",8.0,4,2.0," in lines[3], lines[3])
    var shownBytes = ""
    var shownFile = ""
    step("the CSV is not written over an open data file",
      proc (f: FrameInfo) =
      shownFile = f.core.sessions[0].diskPath
      shownBytes = readFile(shownFile)
      answer = @[shownFile]
      f.click(f.markOf("quality.db.export").centre),
      proc (f: FrameInfo): bool =
      result = f.has("quality.exported " & ExportIsData) or readFile(shownFile) != shownBytes
      if result: doAssert readFile(shownFile) == shownBytes, "the data file was replaced")
    let dbAgain = fx.dir / "database-again.csv"
    let shotLogBytes = readFile(shotCsv)
    step("the Database tab writes another CSV", exportTo("quality.db.export", dbAgain),
      proc (f: FrameInfo): bool = fileExists(dbAgain) and f.has("quality.exported " & Written))
    step("the CSV is not written over a shot-log file", exportTo("quality.db.export", shotCsv),
      proc (f: FrameInfo): bool =
      result = f.has("quality.exported " & ExportIsData) or readFile(shotCsv) != shotLogBytes
      if result: doAssert readFile(shotCsv) == shotLogBytes, "the shot log was replaced")
    step("more than a page of receivers: the first page",
      proc (f: FrameInfo) = seedManyReceivers(f.core.recordsFile, 250),
      proc (f: FrameInfo): bool = f.dbHas("page Rows 1-200"))
    step("Next gives the rest", press("quality.db.next"),
      proc (f: FrameInfo): bool =
      result = f.dbHas("page Rows 201-254")
      if result: doAssert f.row("database.previous")["available"].getBool)
    step("Previous goes back", press("quality.db.previous"),
      proc (f: FrameInfo): bool = f.dbHas("page Rows 1-200"))
    step("on the second page again", press("quality.db.next"),
      proc (f: FrameInfo): bool = f.dbHas("page Rows 201-254"))
    step("a new revision starts again from the first page",
      proc (f: FrameInfo) = reviseJobCounts(f.core.recordsFile),
      proc (f: FrameInfo): bool = f.dbHas("page Rows 1-200"))

    var at = 0
    var started = false
    var failed = ""
    proc onFrame(f: FrameInfo) =
      if f.index == 0: f.moveMouse(vec2(4, 4))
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
        elif overdue(wait, 400, since):
          failed = steps[at].name & " did not happen"
          f.stop()
    let code = run(RunOptions(windowSize: (1920, 1080), theme: forceDark, persist: true,
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
      dialogs: hook, onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    doAssert folderFailures.len == 0, folderFailures.join("\n")
    echo "tguiquality: ", steps.len, " steps"

when isMainModule:
  main()
