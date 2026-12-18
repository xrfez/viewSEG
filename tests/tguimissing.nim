## Reports > Missing traces... in the running frontend, headless: the window is
## closed at the start and then a tab beside the Seismic window; with no
## relation records it says what to import and shows no table; with a file
## shown it computes only the File tab (no job lists a folder), and the tab
## has the statistics lines and the table of Receiver line, Receiver point, Missing (no record
## column); the Folder tab starts nothing until Run, takes the folder from the
## dialog, honours Include subfolders (off by default; changing it drops the
## answer), exports the list, the File tab follows the file shown, and the
## window closes by its tab's button and returns from the View menu. A file of one
## receiver and one source is not checked until its kind is set in the Files window (a
## receiver gather: its report is of the shots missing, with Source line and point), and a
## folder of shot and receiver gathers is not calculated: the tab says so.
##
## Seen to fail: with the Folder tab's job started as soon as a folder is chosen,
## "Folder... chooses the folder" found a folder job before Run; with the
## subfolders tick ignored by the walk, "Run: the folder without its subfolders"
## did not happen (3 files, not 2); "a reloaded survey is checked again" guards the survey
## key (a reload that reuses an address is not reproducible here); with the export taking every row whatever the filter,
## "Export CSV... writes the rows the filter shows" read both stations back; with
## the kind set in the Files window ignored, `tmissingcases` rejects the receiver figures of
## a file set as a receiver gather (the steps here, on the window, were not run broken).
##
## The File tab is quiet and sparing: stepping through three files leaves no "is done" line and
## no toast for them and never more than one job; a vibrator signature file starts no job and the
## tab says why; a window behind another tab starts no job, and computes for the file shown when
## it comes forward again.
##
## Seen to fail (second set): with the File job not marked `auto`, "stepping through files is
## quiet" found "one.sgd is done." in the log; with the signature check left out, "a signature
## file starts no job" found its job; with the job started before the window is known to be
## on screen, "a hidden window starts no job" found the job; with the kill sent while the file
## is still being checked, the edit is ignored once ("its edits wait") and "a killed trace counts
## as present and the window says so" did not happen; the same with the kind set while the file
## is being checked ("its choice waits"): "set as a receiver gather in the Files window" did
## not happen.
##
## The Database tab says when there are no counts (before the first, and after they are
## cleared), lists stored rows of files never opened, takes the shots' percentage from valid
## shots only, and exports the rows its filter keeps. Export CSV onto the open seismic file
## is refused, on the File tab and on the Database tab, and the file is unchanged. Seen to
## fail: with the totals taken from the filtered rows (`jobcounttabs.refresh`), "stored counts
## appear" did not happen; with the File export's open-file check left out, "the File tab
## does not write the CSV over the file shown" replaced the file; with the Database export's
## check left out, "the CSV is not written over an open data file" replaced the file.
## Export CSV onto the records database is refused the same way, on the Folder tab and on the
## Database tab, and it is still a database. Seen to fail: with the records database left out
## of the files an export does not write over (`exportTaken`), "the Folder tab does not write
## the CSV over the records database" did not happen, and with it left out for the Database
## tab alone, "the CSV is not written over the records database" did not happen (the file
## seam still refused the write, in its own words).
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[json, math, monotimes, options, os, strutils]
import parseSEG
import viewSEG/core/[geometry, jobs, settings, state]
import viewSEG/remote/tools
import viewSEG/ui/imgui/app
import viewSEG/view/[missingwords, theme]
import utils/[fixtures, jobseed, sigfiles, waiting]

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

proc put(line: var string; at: int; text: string) =
  let i = at - 1
  for j, c in text:
    if i + j < line.len: line[i + j] = c

proc xRec(record: int; srcPoint: string; toCh, fromR, toR: int): string =
  result = repeat(' ', 80)
  result[0] = 'X'
  put(result, 2, "T1")
  put(result, 8, align($record, 8))
  put(result, 16, "11")
  put(result, 18, align("1.00", 10))
  put(result, 28, align(srcPoint, 10))
  put(result, 38, "1")
  put(result, 39, align("1", 5))
  put(result, 44, align($toCh, 5))
  put(result, 49, "1")
  put(result, 50, align("10.00", 10))
  put(result, 60, align($fromR & ".00", 10))
  put(result, 70, align($toR & ".00", 10))
  put(result, 80, "1")

proc sliceFile(path: string) =
  ## One trace: receiver 10 / 2 of the shot at source 1.00 / 1.00, one shot slice.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 1, time: 1_700_000_000.0))
  var k = initTraceKeys()
  k.record = 1
  k.channel = 1
  k.srcLine = 1
  k.srcPoint = 1
  k.srcIndex = 1
  k.rcvLine = 10
  k.rcvPoint = 2
  k.rcvIndex = 1
  k.intervalUs = 2000
  k.status = tsLive
  w.writeTrace(k, @[0'f32])
  doAssert w.close().len == 0, "slice file was not written: " & path

proc shotFile(path: string; receivers: Slice[int]) =
  ## One shot record (field record 1, source 1.00 / 1.00) with a trace at each receiver.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 1, time: 1_700_000_000.0))
  var ch = 1
  for point in receivers:
    var k = initTraceKeys()
    k.record = 1
    k.channel = float64(ch)
    k.srcLine = 1
    k.srcPoint = 1
    k.srcIndex = 1
    k.rcvLine = 10
    k.rcvPoint = float64(point)
    k.rcvIndex = 1
    k.intervalUs = 2000
    k.status = tsLive
    w.writeTrace(k, @[0'f32])
    inc ch
  doAssert w.close().len == 0, "shot file was not written: " & path

proc receiverGatherFile(path: string) =
  ## One receiver (10 / 7) of three shots: a receiver gather.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 1, time: 1_700_000_000.0, receiverGather: true))
  for shot in 1 .. 3:
    var k = initTraceKeys()
    k.record = 1
    k.channel = float64(shot)
    k.srcLine = 1
    k.srcPoint = float64(shot)
    k.srcIndex = 1
    k.rcvLine = 10
    k.rcvPoint = 7
    k.rcvIndex = 1
    k.intervalUs = 2000
    k.status = tsLive
    w.writeTrace(k, @[0'f32])
  doAssert w.close().len == 0, "receiver file was not written: " & path

proc main*() =
  var wait = 0
  var since = getMonoTime()

  withFixtures fx:
    let folder = fx.dir / "line"
    createDir(folder / "sub")
    shotFile(folder / "one.sgd", 1 .. 2)
    shotFile(folder / "two.sgd", 1 .. 3)
    shotFile(folder / "sub" / "three.sgd", 1 .. 4)
    writeFile(folder / "notes.txt", "not seismic\n")
    createDir(fx.dir / "slice")
    let slicePath = fx.dir / "slice" / "slice.sgd"
    sliceFile(slicePath)
    let untoldDir = fx.dir / "untold"
    createDir(untoldDir)
    sliceFile(untoldDir / "slice1.sgd")
    sliceFile(untoldDir / "slice2.sgd")
    let mixed = fx.dir / "mixed"
    createDir(mixed)
    shotFile(mixed / "shot.sgd", 1 .. 2)
    receiverGatherFile(mixed / "receiver.sgd")
    let plan = fx.dir / "plan.x"
    writeFile(plan, "H00 SPS format version number   SPS 2.1;\n" & xRec(1, "1.00", 4, 1, 4) & "\n")
    let outCsv = fx.dir / "out" / "missing.csv"
    createDir(fx.dir / "out")
    createDir(fx.dir / "cache")
    createDir(fx.dir / "config")
    createDir(fx.dir / "logs")
    let shots = currentSourcePath().parentDir.parentDir / ".scratch" / "shots"
    createDir(shots)

    var asked: seq[DialogKind]
    var answer: seq[string]
    let hook = proc (kind: DialogKind; location: string): seq[string] =
      asked.add kind
      answer

    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc has(f: FrameInfo; name: string): bool = f.markOf(name).size.x > 0
    proc jobTitles(f: FrameInfo): seq[string] =
      for j in f.core.jobs.list(): result.add j.spec.title

    proc missingOptions(f: FrameInfo): JsonNode =
      let reply = parseJson(f.core.stateReport(f.frontend, """{"parts":["missingOptions"]}"""))
      parseJson(reply["content"][0]["text"].getStr)["missingOptions"]["options"]

    var beforeOpen: JsonNode
    step("closed at the start", noop, proc (f: FrameInfo): bool =
      result = wait > 4
      if result:
        beforeOpen = f.missingOptions()
        doAssert awMissing in f.hiddenWindows, $f.hiddenWindows
        doAssert not f.windowPlace("missing").inSight)

    var opened = false
    proc openReport(f: FrameInfo) =
      if f.markOf("menu.Missing traces...").size.x == 0:
        f.click(f.markOf("menu.Reports").centre)
    proc noTemplate(f: FrameInfo): bool =
      if not opened:
        let it = f.markOf("menu.Missing traces...")
        if it.size.x > 0:
          doAssert not f.has("menu.Missing traces.disabled"), "the menu item is inactive"
          f.click(it.centre)
          opened = true
      result = f.has("missing.tab File") and f.has("missing.message " & NoTemplate)
      if result:
        doAssert f.missingOptions() == beforeOpen,
          "opening Missing traces without a file changed the application options"
        let (m, p) = (f.windowPlace("missing"), f.windowPlace("plot"))
        doAssert m.inSight and m.docked and not m.apart, "not in the centre dock: " & $m
        doAssert abs(m.rect.pos.x - p.rect.pos.x) <= 2 and abs(m.rect.pos.y - p.rect.pos.y) <= 2,
          "not a tab beside the Seismic window: " & $m.rect & " plot " & $p.rect
        doAssert f.markNames("missing.row ").len == 0 and not f.has("missing.header Receiver line"),
          "a table without relation records"
    step("no relation records: one sentence and no table", openReport, noTemplate)

    proc showFile(f: FrameInfo) =
      f.apply Command(kind: ckLoadSurvey, paths: @[plan])
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: folder / "one.sgd",
        listFolder: true)
    proc fileStats(f: FrameInfo): bool =
      result = f.has("missing.ready") and f.has("missing.header Missing")
      if result:
        for line in ["Receiver stations expected by the X records.",
            "Receiver stations in the template: 4", "Receiver stations found in the file: 2",
            "Receiver stations missing: 2", "Percent of the template missing: 50%"]:
          doAssert f.has("missing.stat " & line), "no line " & line & " in " &
            $f.markNames("missing.stat ")
        doAssert f.markNames("missing.stat Counted per record").len == 0,
          "per record figures for one record"
        doAssert f.has("missing.counts 1 record")
        doAssert f.has("missing.addjob"), "no Add job counts button"
        doAssert f.has("missing.row 10 3 1") and f.has("missing.row 10 4 1"),
          $f.markNames("missing.row ")
        var headers: seq[string] = @[]
        for n in f.markNames("missing.header "): headers.add n
        doAssert headers.len == 3 and "missing.header Receiver line" in headers and
          "missing.header Receiver point" in headers and "missing.header Missing" in headers,
          "columns: " & $headers
        for t in f.jobTitles:
          doAssert t != "Missing traces in line",
            "the window computes the file only, a job for the folder: " & t
        doAssert f.has("missing.statsbox")
        doAssert f.savePng(shots / "missing-file.png"), "file shot was not written"
    step("the File tab: statistics and the receiver line, point, Missing", showFile, fileStats)

    var fileBytes = ""
    var fileShown = ""
    step("the File tab does not write the CSV over the file shown",
      proc (f: FrameInfo) =
      fileShown = f.core.sessions[0].diskPath
      fileBytes = readFile(fileShown)
      answer = @[fileShown]
      f.click(f.markOf("missing.export").centre),
      proc (f: FrameInfo): bool =
      result = f.has("missing.exported " & ExportIsData) or readFile(fileShown) != fileBytes
      if result: doAssert readFile(fileShown) == fileBytes, "the data file was replaced")

    proc folderTab(f: FrameInfo) = f.click(f.markOf("missing.tab Folder").centre)
    proc folderIdle(f: FrameInfo): bool =
      if not f.has("missing.folderbutton") and wait mod 8 == 4:
        f.click(f.markOf("missing.tab Folder").centre)
      result = f.has("missing.message folder") and f.has("missing.folderbutton")
      if result:
        doAssert not f.has("missing.scanning") and not f.has("missing.ready")
        for t in f.jobTitles:
          doAssert t != "Missing traces in line", "a folder job before Run"
    step("the Folder tab starts nothing", folderTab, folderIdle)

    proc chooseFolder(f: FrameInfo) =
      asked.setLen 0
      answer = @[folder]
      f.click(f.markOf("missing.folderbutton").centre)
    proc folderChosen(f: FrameInfo): bool =
      result = f.has("missing.folderpath " & folder)
      if result:
        doAssert asked == @[dkMissingFolder], $asked
        doAssert f.core.settings.missing.folder == folder
        doAssert not f.core.settings.missing.subfolders, "subfolders is on by default"
        doAssert not f.has("missing.subfolderson")
        for t in f.jobTitles:
          doAssert t != "Missing traces in line", "a folder job before Run"
    step("Folder... chooses the folder", chooseFolder, folderChosen)

    proc run(f: FrameInfo) = f.click(f.markOf("missing.run").centre)
    proc folderOff(f: FrameInfo): bool =
      result = f.has("missing.ready") and f.has("missing.counts 2 files, 2 records")
      if result:
        for line in ["Receiver stations in the template: 4",
            "Receiver stations found in the files: 3",
            "Receiver stations missing: 2",
            "Counted per record, each station once for each record that calls for it: " &
            "8 expected, 5 present, 3 missing, 37.50% missing"]:
          doAssert f.has("missing.stat " & line), "no line " & line & " in " &
            $f.markNames("missing.stat ")
        doAssert f.has("missing.row 10 3 1") and f.has("missing.row 10 4 2"),
          $f.markNames("missing.row ")
        doAssert f.savePng(shots / "missing-folder.png"), "folder shot was not written"
    step("Run: the folder without its subfolders", run, folderOff)

    proc tick(f: FrameInfo) = f.click(f.markOf("missing.subfolders").centre)
    proc dropped(f: FrameInfo): bool =
      result = f.core.settings.missing.subfolders and not f.has("missing.ready") and
        f.has("missing.message folder")
    step("Include subfolders drops the answer", tick, dropped)

    proc withSub(f: FrameInfo): bool =
      result = f.has("missing.ready") and f.has("missing.counts 3 files, 3 records")
      if result:
        doAssert f.has("missing.stat Counted per record, each station once for each " &
          "record that calls for it: 12 expected, 9 present, 3 missing, 25% missing"),
          $f.markNames("missing.stat ")
    step("Run with subfolders", run, withSub)

    var exportClicked = false
    proc exportCsv(f: FrameInfo) =
      asked.setLen 0
      answer = @[outCsv]
    proc exported(f: FrameInfo): bool =
      if not exportClicked and wait >= 2:
        f.click(f.markOf("missing.export").centre)
        exportClicked = true
      if not fileExists(outCsv): return false
      let got = readFile(outCsv)
      doAssert got == "receiverLine,receiverPoint,missing\n10,3,1\n10,4,2\n", got
      doAssert asked == @[dkExportMissing], "asked for " & $asked
      true
    step("Export CSV... writes the receiver line, point and Missing", exportCsv, exported)

    let filtered = fx.dir / "out" / "filtered.csv"
    var filterClicked, boxClicked, secondExport = false
    proc typeFilter(f: FrameInfo) =
      asked.setLen 0
      answer = @[filtered]
      f.click(f.markOf("missing.filter").centre)
      filterClicked = true
    proc exportedFiltered(f: FrameInfo): bool =
      if filterClicked and not boxClicked and wait == 3:
        f.typeText("4")
      if filterClicked and not boxClicked and wait == 7:
        f.click(f.markOf("missing.statsbox").centre)
        boxClicked = true
      if boxClicked and not secondExport and wait >= 11:
        doAssert f.has("missing.row 10 4 2") and not f.has("missing.row 10 3 1"),
          $f.markNames("missing.row ")
        f.click(f.markOf("missing.export").centre)
        secondExport = true
      if not fileExists(filtered) or not fileExists(fx.dir / "out" / "filtered-statistics.csv"):
        return false
      doAssert readFile(filtered) == "receiverLine,receiverPoint,missing\n10,4,2\n",
        readFile(filtered)
      let stats = readFile(fx.dir / "out" / "filtered-statistics.csv")
      doAssert stats.splitLines[0].endsWith(",filter") and stats.splitLines[1].endsWith(",4"),
        stats
      true
    step("Export CSV... writes the rows the filter shows, and the filter", typeFilter,
      exportedFiltered)

    proc isDatabase(path: string): bool = readFile(path).startsWith("SQLite format 3")
    proc exportTo(mark, path: string): proc (f: FrameInfo) =
      result = proc (f: FrameInfo) =
        answer = @[path]
        f.click(f.markOf(mark).centre)
    proc refusedDatabase(f: FrameInfo): bool =
      result = f.has("missing.exported " & ExportIsData) or not isDatabase(f.core.recordsFile)
      if result:
        doAssert isDatabase(f.core.recordsFile), "the records database was replaced"
    step("the Folder tab does not write the CSV over the records database",
      proc (f: FrameInfo) =
      doAssert f.has("missing.exported " & Written) and isDatabase(f.core.recordsFile)
      exportTo("missing.export", f.core.recordsFile)(f), refusedDatabase)

    proc fileTab(f: FrameInfo) =
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: folder / "two.sgd",
        listFolder: false)
    proc followsFile(f: FrameInfo): bool =
      if not f.has("missing.row 10 4 1") and wait mod 8 == 4:
        f.click(f.markOf("missing.tab File").centre)
      result = f.has("missing.ready") and f.has("missing.stat Receiver stations found in the file: 3")
      if result:
        doAssert f.has("missing.stat Receiver stations missing: 1")
        doAssert f.has("missing.row 10 4 1") and not f.has("missing.row 10 3 1"),
          $f.markNames("missing.row ")
    step("the File tab follows the file shown", fileTab, followsFile)

    proc editsReady(f: FrameInfo): bool =
      let i = f.core.shownFile(f.core.findPanel(MainPanel))
      result = i >= 0 and not f.core.editsChecking(f.core.sessions[i].path)
    step("the file checked", noop, editsReady)
    proc killOne(f: FrameInfo) =
      doAssert not f.has("missing.message " & KilledNote), "the note without a killed trace"
      let shown = f.core.shownFile(f.core.findPanel(MainPanel))
      f.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, on: true,
        edited: @[f.core.sessions[shown].base])
    proc killedNote(f: FrameInfo): bool =
      result = f.has("missing.message " & KilledNote)
      if result:
        doAssert f.has("missing.stat Receiver stations found in the file: 3") and
          f.has("missing.stat Receiver stations missing: 1"),
          "a killed trace changed the figures: " & $f.markNames("missing.stat ")
    step("a killed trace counts as present and the window says so", killOne, killedNote)

    proc notChecked(f: FrameInfo): bool =
      for n in f.markNames("missing.message This file is not checked: one receiver and one source"):
        if "Files window" in n: return true
    proc showSlice(f: FrameInfo) =
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: slicePath, listFolder: false)
    proc sliceNotTold(f: FrameInfo): bool =
      result = f.notChecked and f.editsReady
      if result:
        doAssert not f.has("missing.counts 1 receiver") and
          f.markNames("missing.row ").len == 0, "figures for a file whose kind is not told"
    step("a file of one receiver and one source is not checked: set its kind", showSlice,
      sliceNotTold)
    proc forceSliced(f: FrameInfo) =
      f.apply Command(kind: ckTreatAs, treatPath: slicePath, treatKind: "sliced")
    proc sliceAsReceiver(f: FrameInfo): bool =
      result = f.has("missing.stat Source stations expected by the O records derived " &
        "from the X records.")
      if result:
        doAssert f.has("missing.counts 1 receiver"), $f.markNames("missing.counts ")
        doAssert not f.has("missing.header Receiver line")
    step("set as a receiver gather in the Files window, the report is of its shots",
      forceSliced, sliceAsReceiver)
    proc forceShot(f: FrameInfo) =
      f.apply Command(kind: ckTreatAs, treatPath: slicePath, treatKind: "shot")
    proc sliceAsShot(f: FrameInfo): bool =
      result = f.has("missing.stat Receiver stations expected by the X records.") and
        f.has("missing.header Receiver line")
      if result: doAssert not f.has("missing.header Source line")
    step("set as a shot gather, the report is of receivers again", forceShot, sliceAsShot)
    proc unforce(f: FrameInfo) =
      f.apply Command(kind: ckTreatAs, treatPath: slicePath, treatKind: "automatic")
    step("the kind taken off, the file is not checked again", unforce, sliceNotTold)
    proc backToTwo(f: FrameInfo) =
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: folder / "two.sgd",
        listFolder: false)
    proc twoAgain(f: FrameInfo): bool =
      result = f.has("missing.ready") and
        f.has("missing.stat Receiver stations found in the file: 3")
      if result: doAssert not f.notChecked
    step("a shot file again", backToTwo, twoAgain)

    var scans = 0
    proc scansOfTwo(f: FrameInfo): int =
      for j in f.core.jobs.list():
        if j.spec.title == "Missing traces in two.sgd": inc result
    proc reloadSurvey(f: FrameInfo) =
      scans = f.scansOfTwo
      f.apply Command(kind: ckLoadSurvey, paths: @[plan])
    proc scannedAgain(f: FrameInfo): bool =
      result = f.scansOfTwo > scans and f.has("missing.ready")
    step("a reloaded survey is checked again", reloadSurvey, scannedAgain)

    var closed = false
    var folderSettings: seq[JsonNode]
    proc closeIt(f: FrameInfo) =
      for row in f.missingOptions():
        if row["id"].getStr in ["missing.folder", "missing.subfolders", "missing.untold"]:
          folderSettings.add row
    proc closedDone(f: FrameInfo): bool =
      if not closed and wait >= 3:
        let at = f.tabCloseAt("missing")
        doAssert at.x > 0, "no tab close button"
        f.click(at)
        closed = true
      result = closed and awMissing in f.hiddenWindows and not f.windowPlace("missing").inSight
      if result:
        var afterClose: seq[JsonNode]
        for row in f.missingOptions():
          if row["id"].getStr in ["missing.folder", "missing.subfolders", "missing.untold"]:
            afterClose.add row
        doAssert folderSettings.len == 3 and afterClose == folderSettings,
          "closing Missing traces changed the saved settings"
    step("the window's close button hides it", closeIt, closedDone)

    var shownAgain = false
    proc showAgain(f: FrameInfo) =
      f.click(f.markOf("menu.View").centre)
    proc returned(f: FrameInfo): bool =
      let item = f.markOf("menu.window.missing")
      if not shownAgain:
        if item.size.x > 0:
          f.click(item.centre)
          shownAgain = true
        elif wait mod 12 == 0:
          f.click(f.markOf("menu.View").centre)
      result = shownAgain and f.windowPlace("missing").inSight and f.has("missing.tab File")
    step("the View menu brings it back", showAgain, returned)

    const sheet = "Missing traces in "
    proc fileScans(f: FrameInfo; name: string): int =
      for j in f.core.jobs.list():
        if j.spec.title == sheet & name: inc result
    var stepped = 0
    var most = 0
    proc stepFiles(f: FrameInfo) =
      stepped = 0
      most = 0
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: folder / "one.sgd",
        listFolder: false)
    proc quiet(f: FrameInfo): bool =
      var running = 0
      for j in f.core.jobs.list():
        if j.spec.title.startsWith(sheet) and j.spec.title.endsWith(".sgd") and
            j.state in {jsQueued, jsRunning}: inc running
      most = max(most, running)
      inc stepped
      if stepped == 2:
        f.apply Command(kind: ckShowFile, panel: MainPanel, path: folder / "two.sgd",
          listFolder: false)
      if stepped == 4:
        f.apply Command(kind: ckShowFile, panel: MainPanel,
          path: folder / "sub" / "three.sgd", listFolder: false)
      result = stepped > 12 and f.has("missing.ready") and
        f.has("missing.stat Receiver stations found in the file: 4")
      if result:
        doAssert most <= 1, "stepping left " & $most & " File jobs running at once"
        for e in f.core.log:
          doAssert ".sgd is done" notin e.text, "stepping through files is quiet: " & e.text
        for n in f.core.notices:
          doAssert ".sgd is done" notin n.text, "a toast for a file stepped to: " & n.text
    step("stepping through files is quiet", stepFiles, quiet)

    let sigDat = datFile(fx.dir / "sig", "0042_20010203T040506.789000000Z.dat")
    var before = 0
    proc sheets(f: FrameInfo): int =
      for j in f.core.jobs.list():
        if j.spec.title.startsWith(sheet): inc result
    proc showSignature(f: FrameInfo) =
      before = f.sheets
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: sigDat)
    proc signatureSaid(f: FrameInfo): bool =
      result = f.has("missing.message " & SignatureNote)
      if result:
        doAssert f.sheets == before, "a signature file starts no job"
        doAssert not f.has("missing.scanning") and not f.has("missing.ready")
    step("a signature file starts no job and the tab says why", showSignature, signatureSaid)

    var hiddenBefore = 0
    var frames = 0
    proc hide(f: FrameInfo) =
      frames = 0
      hiddenBefore = f.fileScans("one.sgd")
      f.click(f.markOf("menu.View").centre)
    proc hidden(f: FrameInfo): bool =
      inc frames
      let item = f.markOf("menu.window.plot")
      if frames == 3 and item.size.x > 0: f.click(item.centre)
      if frames > 6 and not f.windowPlace("missing").inSight and
          f.windowPlace("missing").shown:
        if frames == 8:
          f.apply Command(kind: ckShowFile, panel: MainPanel, path: folder / "one.sgd",
            listFolder: false)
        if frames > 30:
          doAssert f.fileScans("one.sgd") == hiddenBefore,
            "a window behind another tab started a job"
          return true
      elif frames > 60: doAssert false, "the Seismic window did not come forward"
    step("a hidden window starts no job", hide, hidden)

    var back = 0
    proc comeBack(f: FrameInfo) =
      back = 0
      f.click(f.markOf("menu.View").centre)
    proc computes(f: FrameInfo): bool =
      inc back
      let item = f.markOf("menu.window.missing")
      if back == 3 and item.size.x > 0: f.click(item.centre)
      result = back > 5 and f.windowPlace("missing").inSight and f.has("missing.ready") and
        f.fileScans("one.sgd") == hiddenBefore + 1
    step("shown again, it computes for the file then shown", comeBack, computes)

    proc mixedTab(f: FrameInfo) = f.click(f.markOf("missing.tab Folder").centre)
    proc mixedIdle(f: FrameInfo): bool =
      if not f.has("missing.folderbutton") and wait mod 8 == 4:
        f.click(f.markOf("missing.tab Folder").centre)
      result = f.has("missing.folderbutton")
    step("the Folder tab, to check a mixed folder", mixedTab, mixedIdle)
    proc chooseMixed(f: FrameInfo) =
      answer = @[mixed]
      f.click(f.markOf("missing.folderbutton").centre)
    proc mixedChosen(f: FrameInfo): bool = f.has("missing.folderpath " & mixed)
    step("Folder... chooses the mixed folder", chooseMixed, mixedChosen)
    proc runMixed(f: FrameInfo) = f.click(f.markOf("missing.run").centre)
    proc mixedSaid(f: FrameInfo): bool =
      let said = f.markNames("missing.message The files are not all of one kind")
      result = f.has("missing.ready") and said.len == 1
      if result:
        doAssert "1 is a shot gather" in said[0] and "1 is a receiver gather" in said[0] and
          "Files window" in said[0], said[0]
        doAssert f.markNames("missing.row ").len == 0 and
          f.markNames("missing.stat ").len == 0, "figures for a mix"
    step("a folder of shot and receiver gathers is not calculated, and says so", runMixed,
      mixedSaid)

    proc chooseUntoldDir(f: FrameInfo) =
      answer = @[untoldDir]
      f.click(f.markOf("missing.folderbutton").centre)
    proc untoldDirChosen(f: FrameInfo): bool = f.has("missing.folderpath " & untoldDir)
    step("Folder... chooses the folder of files that cannot be told", chooseUntoldDir,
      untoldDirChosen)
    proc runUntold(f: FrameInfo) = f.click(f.markOf("missing.run").centre)
    proc nothingChecked(f: FrameInfo): bool =
      result = f.has("missing.ready") and f.markNames("missing.message 2 files were not " &
        "checked, so there is nothing to show. A file of one receiver and one source").len == 1
      if result: doAssert not f.has("missing.message " & NoTemplateRecord)
    step("files that cannot be told and no file told: not checked, and it says so",
      runUntold, nothingChecked)
    proc chooseReceiver(f: FrameInfo) =
      f.click(f.markOf("missing.untold receiver gathers").centre)
    proc untoldChosen(f: FrameInfo): bool =
      result = f.core.settings.missing.untold == ukReceiver and not f.has("missing.ready")
    step("the choice for them is taken, and drops the answer", chooseReceiver, untoldChosen)
    proc runAgain(f: FrameInfo) = f.click(f.markOf("missing.run").centre)
    proc takenAsReceivers(f: FrameInfo): bool =
      result = f.has("missing.ready") and f.has("missing.message 2 files of one receiver " &
        "and one source are taken as receiver gathers, as chosen.")
      if result: doAssert f.has("missing.counts 2 files, 1 receiver"),
        $f.markNames("missing.counts")
    step("run again: they are checked as receiver gathers, and it says so", runAgain,
      takenAsReceivers)

    # The Database tab: the stored counts, whatever file is shown or folder run. Their files
    # are none of those opened here.
    let dbCsv = fx.dir / "out" / "database.csv"
    proc dbHas(f: FrameInfo; text: string): bool = f.has("missing.db." & text)
    proc dbRows(f: FrameInfo): seq[string] = f.markNames("missing.db.row|")
    proc press(name: string): proc (f: FrameInfo) =
      result = proc (f: FrameInfo) = f.click(f.markOf(name).centre)
    step("the Database tab with nothing stored says so", press("missing.tab Database"),
      proc (f: FrameInfo): bool =
      if not f.dbHas("receivers") and wait mod 8 == 4:
        f.click(f.markOf("missing.tab Database").centre)
      result = f.dbHas("message No job counts yet.")
      if result: doAssert not f.dbHas("export") and f.dbRows.len == 0)
    step("stored counts appear, the rows with something missing",
      proc (f: FrameInfo) = seedJobCounts(f.core.recordsFile),
      proc (f: FrameInfo): bool =
      result = f.dbHas("totals Receiver stations: 4   Expected: 30   Loaded: 24   " &
        "Missing: 6 (20.00%)")
      if result:
        doAssert f.dbRows == @["missing.db.row|10|1|-|10|7 \xC2\xB10.5|3 \xC2\xB10.5",
          "missing.db.row|10|3|-|10|7|3"], $f.dbRows
        doAssert f.savePng(shots / "missing-database.png"))
    step("the shots' percentage counts valid shots only", press("missing.db.shots"),
      proc (f: FrameInfo): bool =
      result = f.dbHas("totals Valid shots: 3   Expected: 40   Loaded: 35   " &
        "Missing: 5 (12.50%)") and f.dbRows.len == 1)
    step("All rows lists the invalid and the unmeasured shots", press("missing.db.allrows"),
      proc (f: FrameInfo): bool =
      result = f.dbRows.len == 4
      if result:
        doAssert "|void|5|2|-|20|0|-" in f.dbRows[1], $f.dbRows
        doAssert f.dbRows[3].endsWith("|-|-|-|-|-|-"), $f.dbRows)
    step("back to the receivers", press("missing.db.receivers"),
      proc (f: FrameInfo): bool = f.dbRows.len == 4)
    step("only the rows with missing", press("missing.db.allrows"),
      proc (f: FrameInfo): bool = f.dbRows.len == 2)
    step("Export CSV... writes the Database tab's rows as filtered",
      proc (f: FrameInfo) =
      answer = @[dbCsv]
      f.click(f.markOf("missing.db.export").centre),
      proc (f: FrameInfo): bool =
      result = fileExists(dbCsv)
      if result:
        let lines = readFile(dbCsv).strip.splitLines
        doAssert lines.len == 4, $lines
        doAssert lines[0] == "# job counts, receivers, rows with missing", lines[0]
        doAssert lines[1].startsWith("line,point,planned,expected,loaded,missing,"), lines[1]
        doAssert lines[2].startsWith("10.0,1.0,,10,7,3,") and
          lines[3].startsWith("10.0,3.0,,10,7,3,"), $lines)
    var shownBytes = ""
    var shownFile = ""
    step("the CSV is not written over an open data file",
      proc (f: FrameInfo) =
      shownFile = f.core.sessions[0].diskPath
      shownBytes = readFile(shownFile)
      answer = @[shownFile]
      f.click(f.markOf("missing.db.export").centre),
      proc (f: FrameInfo): bool =
      result = f.has("missing.exported " & ExportIsData) or readFile(shownFile) != shownBytes
      if result: doAssert readFile(shownFile) == shownBytes, "the data file was replaced")
    let dbAgain = fx.dir / "out" / "database-again.csv"
    step("the Database tab writes another CSV", exportTo("missing.db.export", dbAgain),
      proc (f: FrameInfo): bool = fileExists(dbAgain) and f.has("missing.exported " & Written))
    step("the CSV is not written over the records database",
      proc (f: FrameInfo) = exportTo("missing.db.export", f.core.recordsFile)(f),
      refusedDatabase)
    step("cleared counts are said to be none",
      proc (f: FrameInfo) = clearJobCounts(f.core.recordsFile),
      proc (f: FrameInfo): bool =
      result = f.dbHas("message No job counts yet.") and f.dbRows.len == 0)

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
    echo "tguimissing: ", steps.len, " steps"

when isMainModule:
  main()
