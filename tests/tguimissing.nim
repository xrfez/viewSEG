## Clicking a grid on its first menu frame missed the Missing traces tick.
## View > Grids > Missing traces in the running frontend, headless: the window is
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
## folder of shot and receiver gathers is not calculated: the tab says so. A stacked file
## beside a gather that is not in the plan is counted after the sentence for the gather.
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
## Seen to fail (export row): with the busy tooltip left off the File tab's CSV button, its PDF
## button or the Database tab's export, "the busy ... button says why it is dim" did not happen;
## with the statistics tick drawn after Export PDF, "the export row does not read ..." failed.
## Seen to fail (held export): with a held step's button clicked once only (no click again
## every 20 frames until the export is asked for), "a Folder PDF starts before switching to
## the Database tab" did not happen.
## Under heavy machine load the File tab steps can time out before these checks (seen 2026-12-24).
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
## With the PDF button omitted, the File tab had no PDF export control.
## With every nonempty filter sent to the PDF writer, an all-matching filter was printed.
## Without releasing the dismissed request, the next PDF dialog could not open.
## Without the PDF taken-path check, the export replaced the input file.
## Without the File and Folder export lock, PDF was offered during a CSV write.
## Without the Database export lock, its CSV was offered during a PDF write.
## Forcing the export controls onto one line clipped them at minimum width.
## The selected paper survives a restart. The export holds its snapshot when the window closes.
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import support/viewmenu
import std/[atomics, json, math, monotimes, options, os, strutils]
import parseSEG
import imguin/cimgui
import viewSEG/core/[filesystem, geometry, jobs, settings, state]
from viewSEG/core/flows/files import surveyBusy
from viewSEG/core/missingpdf import mppA4
from viewSEG/core/missingreport import NoRows, NothingMissing
from viewSEG/core/project import documentOf, ProjectDoc
from viewSEG/core/projectnif import projectDocument
import viewSEG/remote/tools
import viewSEG/ui/imgui/app
import viewSEG/view/[missingwords, theme]
import utils/[fixtures, jobseed, kindfiles, sigfiles, waiting]
from tmissingpdf import checkSinglePage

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

proc tap(f: FrameInfo; key: SimKey) =
  f.pressKey(key, true)
  f.pressKey(key, false)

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

var exportReached: Atomic[bool]
var exportGate: Gate

proc pauseExport(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foWrite and (("held-pdf.pdf." in path and path.endsWith(".tmp")) or
      "held-csv.csv." in path):
    exportReached.store(true)
    if not waitUntil(exportGate.isOpen):
      raise newException(OSError, "the export gate did not open")

proc main*() =
  var wait = 0
  var since = getMonoTime()

  withFixtures fx:
    let projectFolder = fx.dir / "project"
    createDir(projectFolder)
    writeFile(documentOf(projectFolder), projectDocument(ProjectDoc(name: "Synthetic")))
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
    writeStackedSegy(untoldDir / "stack.sgy")
    let mixed = fx.dir / "mixed"
    createDir(mixed)
    shotFile(mixed / "shot.sgd", 1 .. 2)
    receiverGatherFile(mixed / "receiver.sgd")
    let strayDir = fx.dir / "stray" # its receiver is not in the plan
    createDir(strayDir)
    receiverGatherFile(strayDir / "receiver.sgd")
    writeStackedSegy(strayDir / "stack.sgy")
    let plan = fx.dir / "plan.x"
    writeFile(plan, "H00 SPS format version number   SPS 2.1;\n" & xRec(1, "1.00", 4, 1, 4) & "\n")
    let outCsv = fx.dir / "out" / "missing.csv"
    createDir(fx.dir / "out")
    createDir(fx.dir / "cache")
    createDir(fx.dir / "config")
    createDir(fx.dir / "logs")
    let shots = currentSourcePath().parentDir.parentDir / ".scratch" / "shots"
    createDir(shots)
    let evidence = getEnv("VIEWSEG_MISSING_PDF_EVIDENCE")
    if evidence.len > 0: createDir(evidence)
    defer:
      exportGate.open()
      setFsHook(nil)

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
    const ExportBusyText = "An export is in progress."
    proc tipOf(f: FrameInfo; mark: string): string =
      ## The words the tooltip of `mark` shows now; "" for none.
      let prefix = mark & ".tip:"
      for n in f.markNames(prefix): return n[prefix.len .. ^1]
    proc readsBefore(a, b: Rect): bool =
      ## `a` comes before `b` in reading order: left of it on one line, or on a line above.
      let tol = max(a.size.y, b.size.y) / 2
      if abs(a.pos.y - b.pos.y) <= tol: a.pos.x < b.pos.x else: a.pos.y < b.pos.y
    proc jobTitles(f: FrameInfo): seq[string] =
      for j in f.core.jobs.list(): result.add j.spec.title

    proc press(name: string): proc (f: FrameInfo) =
      result = proc (f: FrameInfo) = f.click(f.markOf(name).centre)

    proc pdfStep(name, dest, noun: string; width, height: float64; filter = ""; empty = "") =
      let pdf = if dest.endsWith(".pdf"): dest else: dest & ".pdf"
      var rows: seq[string] = @[]
      step(name, proc (f: FrameInfo) =
        for mark in f.markNames("missing.row "): rows.add mark["missing.row ".len..^1]
        asked.setLen 0
        answer = @[dest]
        f.click(f.markOf("missing.pdf").centre),
        proc (f: FrameInfo): bool =
        result = f.has("missing.exported Wrote the PDF.")
        if result:
          doAssert asked == @[dkExportMissingPdf], $asked
          checkSinglePage(readFile(pdf), noun, width, height, rows, filter, empty))

    proc changeFilter(text: string; backspaces: int; ready: proc (f: FrameInfo): bool) =
      step("edit the station filter", press("missing.filter"), proc (f: FrameInfo): bool =
        if wait == 3: f.tap(skEnd)
        if wait in 5..<5 + 3 * backspaces and (wait - 5) mod 3 == 0: f.tap(skBackspace)
        if wait == 6 + 3 * backspaces and text.len > 0: f.typeText(text)
        result = wait > 9 + 3 * backspaces and ready(f))

    proc startHeld(mark, path: string): proc (f: FrameInfo) =
      result = proc (f: FrameInfo) =
        exportReached.store(false)
        exportGate.close()
        setFsHook(pauseExport)
        asked.setLen 0
        answer = @[path]
        f.click(f.markOf(mark).centre)

    proc reachedDisk(mark: string): proc (f: FrameInfo): bool =
      ## Done when the held export reaches the disk. Until it is asked for a path, the
      ## button is clicked again every 20 frames: a click can land beside the button while
      ## the frame that shows "Wrote the PDF." moves it down.
      result = proc (f: FrameInfo): bool =
        if asked.len == 0 and wait mod 20 == 4 and not exportReached.load():
          f.click(f.markOf(mark).centre)
        result = exportReached.load()

    proc missingOptions(f: FrameInfo): JsonNode =
      let reply = parseJson(f.core.stateReport(f.frontend, """{"parts":["missingOptions"]}"""))
      parseJson(reply["content"][0]["text"].getStr)["missingOptions"]["options"]

    var beforeOpen: JsonNode
    step("closed at the start", noop, proc (f: FrameInfo): bool =
      # (survey work is refused, "try again in a moment", until the project's survey is checked)
      result = wait > 4 and f.core.projectDir == projectFolder and not f.core.surveyBusy
      if result:
        beforeOpen = f.missingOptions()
        doAssert awMissing in f.hiddenWindows, $f.hiddenWindows
        doAssert not f.windowPlace("missing").inSight)

    proc noTemplate(f: FrameInfo): bool =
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
    viewStep("No relations: one sentence and no table", "Grids", "menu.window.missing", noTemplate)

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
        doAssert readsBefore(f.markOf("missing.export"), f.markOf("missing.statsbox")) and
          readsBefore(f.markOf("missing.statsbox"), f.markOf("missing.pdf")),
          "the export row does not read Export CSV, the statistics tick, Export PDF"
        doAssert f.has("missing.pdf"), "the File tab has no PDF export control"
        doAssert f.has("missing.paper.current Letter"), "the File tab did not default to Letter"
        if evidence.len > 0: doAssert f.savePng(evidence / "missing-1920x1080.png")
        doAssert f.savePng(shots / "missing-file.png"), "file shot was not written"
    step("the File tab: statistics and the receiver line, point, Missing", showFile, fileStats)

    let letter = fx.dir / "out" / "file-letter.pdf"
    pdfStep("File makes a Letter PDF of the receiver rows", letter, "Receiver", 612, 792)
    step("the PDF paper choices appear", press("missing.paper"),
      proc (f: FrameInfo): bool = f.has("missing.paper Letter") and f.has("missing.paper A4"))
    step("A4 is selected", press("missing.paper A4"),
      proc (f: FrameInfo): bool =
      result = f.has("missing.paper.current A4")
      if not result and wait mod 8 == 4:
        let item = if f.has("missing.paper A4"): "missing.paper A4" else: "missing.paper"
        f.click(f.markOf(item).centre))
    pdfStep("File makes an A4 PDF of the receiver rows", fx.dir / "out" / "file-a4",
      "Receiver", 595.28, 841.89)

    step("closing the save dialog releases the PDF request", proc (f: FrameInfo) =
      asked.setLen 0
      answer.setLen 0
      f.click(f.markOf("missing.pdf").centre),
      proc (f: FrameInfo): bool = asked == @[dkExportMissingPdf])
    pdfStep("File can replace a PDF after a dismissed dialog", letter, "Receiver", 595.28, 841.89)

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

    const PdfRefused = "missing.exported The PDF was not written:"
    step("File refuses the open seismic file as a PDF destination", proc (f: FrameInfo) =
      answer = @[fileShown]
      f.click(f.markOf("missing.pdf").centre),
      proc (f: FrameInfo): bool =
      result = f.markNames(PdfRefused).len == 1 or readFile(fileShown) != fileBytes
      if result: doAssert readFile(fileShown) == fileBytes, "PDF replaced the input file")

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

    changeFilter("10", 0, proc (f: FrameInfo): bool =
      f.has("missing.row 10 3 1") and f.has("missing.row 10 4 2"))
    pdfStep("Folder omits a filter that hides no rows", fx.dir / "out" / "folder-all",
      "Receiver", 595.28, 841.89)
    changeFilter("", 2, proc (f: FrameInfo): bool = f.has("missing.row 10 3 1"))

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
    pdfStep("Folder PDF carries the filter and its one receiver row", fx.dir / "out" /
      "folder-filtered", "Receiver", 595.28, 841.89, filter = "4")
    changeFilter("999", 1, proc (f: FrameInfo): bool = f.has("missing.norows"))
    pdfStep("Folder PDF says why the filtered table is empty", fx.dir / "out" / "folder-empty",
      "Receiver", 595.28, 841.89, filter = "999", empty = NoRows)
    changeFilter("4", 3, proc (f: FrameInfo): bool = f.has("missing.row 10 4 2"))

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
      doAssert isDatabase(f.core.recordsFile)
      exportTo("missing.export", f.core.recordsFile)(f), refusedDatabase)

    var projectDoc, projectBytes: string
    step("Folder refuses the project document as a PDF destination",
      proc (f: FrameInfo) =
      projectDoc = documentOf(f.core.projectDir)
      projectBytes = readFile(projectDoc)
      exportTo("missing.pdf", projectDoc)(f),
      proc (f: FrameInfo): bool =
      result = f.markNames(PdfRefused).len == 1 or readFile(projectDoc) != projectBytes
      if result: doAssert readFile(projectDoc) == projectBytes, "PDF replaced the project file")

    let heldCsv = fx.dir / "out" / "held-csv.csv"
    let heldPdf = fx.dir / "out" / "held-pdf.pdf"
    let busyPdf = fx.dir / "out" / "busy.pdf"
    let busyCsv = fx.dir / "out" / "busy.csv"
    step("the CSV job is writing", startHeld("missing.export", heldCsv),
      reachedDisk("missing.export"))
    step("the busy CSV button says why it is dim", proc (f: FrameInfo) =
      f.moveMouse(f.markOf("missing.export").centre),
      proc (f: FrameInfo): bool = f.tipOf("missing.export") == ExportBusyText)
    step("the busy PDF button says why it is dim", proc (f: FrameInfo) =
      f.moveMouse(f.markOf("missing.pdf").centre),
      proc (f: FrameInfo): bool = f.tipOf("missing.pdf") == ExportBusyText)
    step("PDF waits while the CSV job is writing", exportTo("missing.pdf", busyPdf),
      proc (f: FrameInfo): bool =
      exportGate.open()
      doAssert asked == @[dkExportMissing], "PDF was offered while CSV was writing"
      result = f.has("missing.exported " & Written))
    step("the PDF job is writing", startHeld("missing.pdf", heldPdf), reachedDisk("missing.pdf"))
    step("CSV waits while the PDF job is writing", exportTo("missing.export", busyCsv),
      proc (f: FrameInfo): bool =
      doAssert asked == @[dkExportMissingPdf], "CSV was offered while PDF was writing"
      result = true)
    step("a second PDF waits while the PDF job is writing", exportTo("missing.pdf", busyPdf),
      proc (f: FrameInfo): bool =
      doAssert asked == @[dkExportMissingPdf], "a second PDF was offered while PDF was writing"
      result = true)
    step("a cancelled PDF is discarded", proc (f: FrameInfo) =
      var id = NoJob
      for job in f.core.jobs.list():
        if job.spec.title == "Export missing traces PDF" and job.state == jsRunning:
          id = job.id
      doAssert id != NoJob, "PDF export was missing from Jobs"
      f.apply Command(kind: ckCancelJob, job: id)
      exportGate.open(),
      proc (f: FrameInfo): bool =
      result = f.has("missing.exported PDF export cancelled.")
      if result:
        doAssert not fileExists(heldPdf) and not fileExists(busyPdf) and not fileExists(busyCsv)
        for part in walkFiles(fx.dir / "out" / "*.pdf.*.tmp"):
          doAssert false, "abandoned PDF part file: " & part)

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
    pdfStep("File PDF can show an empty source table", fx.dir / "out" / "file-source",
      "Source", 595.28, 841.89, empty = NothingMissing)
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
    step("a File PDF starts before the window closes", startHeld("missing.pdf", heldPdf),
      reachedDisk("missing.pdf"))
    step("the window's close button hides it", closeIt, closedDone)
    step("the File PDF finishes with the window closed",
      proc (f: FrameInfo) = exportGate.open(),
      proc (f: FrameInfo): bool =
      result = fileExists(heldPdf)
      if result:
        checkSinglePage(readFile(heldPdf), "Receiver", 595.28, 841.89, @["10 4 1"]))

    proc returned(f: FrameInfo): bool =
      f.windowPlace("missing").inSight and f.has("missing.tab File")
    viewStep("the View menu brings it back", "Grids", "menu.window.missing", returned)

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
          doAssert not (e.text.startsWith(sheet) and ".sgd is done" in e.text),
            "stepping through files is quiet: " & e.text
        for n in f.core.notices:
          doAssert not (n.text.startsWith(sheet) and ".sgd is done" in n.text),
            "a toast for a file stepped to: " & n.text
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
    step("View > Windows", noop, viewReady("Windows", "menu.window.plot"))
    proc hide(f: FrameInfo) =
      frames = 0
      hiddenBefore = f.fileScans("one.sgd")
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
    step("View > Grids", noop, viewReady("Grids", "menu.window.missing"))
    proc comeBack(f: FrameInfo) =
      back = 0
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

    proc chooseStray(f: FrameInfo) =
      answer = @[strayDir]
      f.click(f.markOf("missing.folderbutton").centre)
    proc strayChosen(f: FrameInfo): bool = f.has("missing.folderpath " & strayDir)
    step("Folder... chooses a gather the plan does not hold and a stack", chooseStray, strayChosen)
    proc runStray(f: FrameInfo) = f.click(f.markOf("missing.run").centre)
    proc straySaid(f: FrameInfo): bool =
      f.has("missing.ready") and f.has("missing.message " & NoTemplateRecord &
        " 1 stacked file was left out: a stacked section has no source or receiver.")
    step("the window says both that no record was found and that a stack was left out",
      runStray, straySaid)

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
        "and one source are taken as receiver gathers, as chosen.") and
        f.has("missing.message 1 stacked file was left out: a stacked section has no " &
          "source or receiver.")
      if result: doAssert f.has("missing.counts 2 files, 1 receiver"),
        $f.markNames("missing.counts")
    step("run again: they are checked as receiver gathers, and it says so", runAgain,
      takenAsReceivers)
    pdfStep("Folder PDF can show an empty source table", fx.dir / "out" / "folder-source",
      "Source", 595.28, 841.89, empty = NothingMissing)

    # The Database tab: the stored counts, whatever file is shown or folder run. Their files
    # are none of those opened here.
    let dbCsv = fx.dir / "out" / "database.csv"
    proc dbHas(f: FrameInfo; text: string): bool = f.has("missing.db." & text)
    proc dbRows(f: FrameInfo): seq[string] = f.markNames("missing.db.row|")
    step("a Folder PDF starts before switching to the Database tab",
      startHeld("missing.pdf", heldPdf), reachedDisk("missing.pdf"))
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
        doAssert not f.has("missing.pdf") and not f.has("missing.paper")
        doAssert f.dbRows == @["missing.db.row|10|1|-|10|7 \xC2\xB10.5|3 \xC2\xB10.5",
          "missing.db.row|10|3|-|10|7|3"], $f.dbRows
        doAssert f.savePng(shots / "missing-database.png"))
    step("the busy Database CSV button says why it is dim", proc (f: FrameInfo) =
      f.moveMouse(f.markOf("missing.db.export").centre),
      proc (f: FrameInfo): bool = f.tipOf("missing.db.export") == ExportBusyText)
    step("Database CSV waits while the PDF job is writing", exportTo("missing.db.export", busyCsv),
      proc (f: FrameInfo): bool =
      exportGate.open()
      doAssert asked == @[dkExportMissingPdf], "Database CSV was offered while PDF was writing"
      result = f.has("missing.exported Wrote the PDF."))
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

    step("the File tab before closing the project", press("missing.tab File"),
      proc (f: FrameInfo): bool =
      if not f.has("missing.pdf") and wait mod 8 == 4:
        f.click(f.markOf("missing.tab File").centre)
      result = f.has("missing.pdf"))
    pdfStep("File PDF carries its filtered receiver row", fx.dir / "out" / "file-filtered",
      "Receiver", 595.28, 841.89, filter = "4")

    var resized = false
    step("the narrow window fits the export controls", proc (f: FrameInfo) =
      let title = f.windowName("missing")
      let window = igFindWindowByName(title.cstring)
      doAssert window != nil
      igSetWindowDock(window, 0, ImGui_Cond_Always.cint),
      proc (f: FrameInfo): bool =
      let window = f.windowPlace("missing")
      if not window.docked and not resized:
        let title = f.windowName("missing")
        igSetWindowSize_Str(title.cstring, ImVec2_c(x: 1, y: 560), ImGui_Cond_Always.cint)
        igSetWindowPos_Str(title.cstring, ImVec2_c(x: 280, y: 100), ImGui_Cond_Always.cint)
        resized = true
      elif resized:
        result = window.inSight and f.has("missing.pdf")
        if result:
          doAssert window.rect.size.x < 320, "the window did not shrink to its minimum width"
          for name in ["missing.export", "missing.pdf", "missing.paper", "missing.statsbox"]:
            let control = f.markOf(name)
            doAssert control.size.x > 0 and
              control.pos.x + control.size.x <= window.rect.pos.x + window.rect.size.x,
              "clipped export control: " & name
          doAssert readsBefore(f.markOf("missing.export"), f.markOf("missing.statsbox")) and
            readsBefore(f.markOf("missing.statsbox"), f.markOf("missing.pdf")),
            "the narrow export row does not read Export CSV, the statistics tick, Export PDF"
          if evidence.len > 0: doAssert f.savePng(evidence / "missing-narrow.png"))

    let afterClose = fx.dir / "after-close"
    createDir(afterClose)
    let leavingPdf = afterClose / "held-pdf.pdf"
    step("a PDF starts before the project closes", startHeld("missing.pdf", leavingPdf),
      reachedDisk("missing.pdf"))
    step("closing the project leaves the PDF job its snapshot",
      proc (f: FrameInfo) = f.apply(Command(kind: ckCloseProject)),
      proc (f: FrameInfo): bool = f.core.projectDir != projectFolder)
    step("the PDF keeps its table after closing the project",
      proc (f: FrameInfo) = exportGate.open(),
      proc (f: FrameInfo): bool =
      result = fileExists(leavingPdf)
      if result:
        checkSinglePage(readFile(leavingPdf), "Receiver", 595.28, 841.89, @["10 4 1"],
          filter = "4"))

    var at = 0
    var started = false
    var failed = ""
    proc onFrame(f: FrameInfo) =
      if f.index == 0:
        f.moveMouse(vec2(4, 4))
        f.keepInMainWindow()
        if evidence.len > 0: f.resizeWindow(1920, 1080)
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
          failed = steps[at].name & " did not happen; window " & $f.windowPlace("missing") &
            ", messages " & $f.markNames("missing.message ")
          f.stop()
    var opts = RunOptions(windowSize: (1920, 1080), theme: forceDark, persist: true,
      openPaths: @[projectFolder],
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
      dialogs: hook, onFrame: onFrame)
    let code = run(opts)
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    var restarted = false
    opts.onFrame = proc (f: FrameInfo) =
      doAssert f.core.settings.missing.pdfPaper == mppA4, "PDF paper did not survive a restart"
      restarted = true
      f.stop()
    doAssert run(opts) == 0 and restarted
    echo "tguimissing: ", steps.len, " steps"

when isMainModule:
  main()
