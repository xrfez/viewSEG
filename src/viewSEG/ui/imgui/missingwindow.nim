## The Missing traces window: the stations the survey's relation records call
## for that a file does not hold, as a table of line, point and how many
## records lack it, under the figures that sum it up. Three tabs: File, the
## file shown (computed when the window is drawn), Folder, the files of a
## folder the user chooses, computed only when Run is pressed (its subfolders
## only when the box says so), and Database, the whole job from the stored
## counts (`jobcountpages`). The window closes with its button.
##
## File and Folder read the job counts' shared preview (`requestJobCountPreview`): one
## scan for a selection Trace quality also looks at. The window reads a sink only
## after its job is no longer running, and drops an answer that is no longer
## the one asked for (another file shown, another folder or the subfolders tick
## changed, another survey): it stops reading the preview (`closeJobCounts`), which
## cancels a scan nobody else reads.

import std/[algorithm, options, os, strutils, tables]
import parseSEG
import imguin/cimgui
from explainmenu import TipWidth
import ../../core/[edits, exporttaken, filelist, filesystem, jobs, missingjobs, missingpdf,
  missingreport, qualityjobs, reportdocs, reportrun, state]
import ../../core/app/[jobcountexport, missingpdfexport]
import ../../core/records as filerecs
import ../../view/missingwords
import focus, icons, jobcountbutton, jobcountpages, marks, overflow

type
  MissingTab* = enum
    mtFile, mtFolder, mtDatabase

  ExportAsk* = object
    rows*: seq[StationRow]
    stats*: MissingStats
    filter*: string                   ## the filter box text at the time of the request
    side*: StationSide                ## which stations the rows are: the CSV's header says
    withStats*, live*: bool
    database*: Option[DatabaseExport] ## the Database tab's rows instead of `rows`
    taken*: ProtectedFiles            ## normalised paths an export must not replace
    pdf, folder: bool
    paper: MissingPdfPaper
    project: string

  Scan = object
    ## One tab's job and what it answered.
    job: JobId = NoJob
    sink: QualitySink
    key: string ## what the job (or the answer) is for; "" for nothing asked
    running, have, capped: bool
    done, total: int64
    status: string

  MissingUi* = object
    file, folder: Scan
    tab: MissingTab
    runAsked: bool
    seenRun: int     ## the folder run shown: its `folderRun` serial
    wantFile: string ## the File tab's key for the file shown now; "" for none
    chosen: string
    exportJob: JobId = NoJob
    exportPdf: bool
    exported: bool
    status: string
    withStats: bool
    ask: ExportAsk
    sort: SortSpec[StationSortColumn]
    sortsReady, sortDirty: bool
    focus: FocusClicks
    filter: array[128, char]
    shown: seq[int]
    shownKey: string
    database: DatabaseTab

  MissingOutput* = object
    commands*: seq[Command]
    exportAsked*: bool
    exportPdf*: bool ## the save dialog offers PDF
    exportPath*: string
    askFolder*: bool ## the Folder... button was clicked
    askAt*: string
    close*: bool     ## the window's close button was clicked

const
  PdfButton = moExportPdf.missingLabel
  PdfName = "missing-traces.pdf"
  PdfWritten = "Wrote the PDF."
  PdfFailed = "The PDF could not be written."
  PdfCancelled = "PDF export cancelled."
  PdfIsData = "The PDF was not written: that file is one the scan read, " &
    "one that is open in viewSEG, or one of the project's own files."

proc setFolder*(ui: var MissingUi; path: string) =
  ## The folder dialog's answer: kept in the settings on the next draw.
  ui.chosen = path

proc surveyKey(st: AppState): string =
  ## Which survey, and which O records, and which kinds of recording the user set (the
  ## Files window), the answers are for: the layers by the id their load gave them (a
  ## reloaded file is another layer with a new id).
  let layer = st.relationsLayer
  if layer < 0: return ""
  result = $layer & "#" & $int(st.survey.layers[layer].id)
  let o = st.survey.listedLayer(rdReceiver)
  if o >= 0: result.add "|o" & $int(st.survey.layers[o].id)
  var forced: seq[string] = @[]
  for path, kind in st.forcedKinds: forced.add path & "=" & $kind
  forced.sort()
  if forced.len > 0: result.add "|" & forced.join(";")

proc shownPath(st: AppState): string =
  ## The disk path of the file shown in the main panel; "" for none.
  let panel = st.findPanel(MainPanel)
  let shown = if panel >= 0: st.shownFile(panel) else: -1
  if shown >= 0: st.sessions[shown].diskPath else: ""

proc shownIsSignature(st: AppState): bool =
  ## Whether the file shown in the main panel is a vibrator signature file, decoded in memory.
  let panel = st.findPanel(MainPanel)
  let shown = if panel >= 0: st.shownFile(panel) else: -1
  shown >= 0 and st.sessions[shown].isSignature

proc shownHasKilled(st: AppState): bool =
  ## Whether the file shown in the main panel has killed traces.
  let panel = st.findPanel(MainPanel)
  let shown = if panel >= 0: st.shownFile(panel) else: -1
  shown >= 0 and st.editsAt(st.sessions[shown].path).anyKilled

proc writeCsv(path, text: string) =
  ## `text` written to `path`: a temporary file beside it, then a rename.
  let tmp = path & "." & $getCurrentProcessId() & ".tmp"
  var f: syncio.File
  if not fs.open(f, tmp, fmWrite):
    raise newException(IOError, "cannot write " & tmp)
  try:
    if text.len > 0 and
        fs.writeBuffer(f, tmp, addr text[0], text.len) != text.len:
      raise newException(IOError, "the disk did not take " & tmp)
    flushFile(f)
  finally:
    close(f)
  try:
    fs.moveFile(tmp, path)
  except OSError as e:
    discard fs.tryRemoveFile(tmp)
    raise newException(IOError, e.msg)
  except IOError:
    discard fs.tryRemoveFile(tmp)
    raise

proc clickSort[C](spec: var SortSpec[C]; col: C; shift: bool) =
  if shift:
    var at = -1
    for i, s in spec:
      if s.column == col: at = i
    if at >= 0: spec[at].descending = not spec[at].descending
    else: spec.add (column: col, descending: false)
  elif spec.len == 1 and spec[0].column == col:
    spec[0].descending = not spec[0].descending
  else:
    spec.setLen 0
    spec.add (column: col, descending: false)

func placeOf[C](spec: SortSpec[C]; col: C): int =
  for i, s in spec:
    if s.column == col: return i + 1

proc tip(text: string; marks: ptr Marks = nil; markName = "") =
  if text.len == 0: return
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    if marks != nil: marks[].mark(markName & ".tip:" & text)
    igPopTextWrapPos()
    igEndTooltip()

proc headerCell(name: string; place: int; marks: var Marks; sentence = ""): bool =
  result = igSelectable_Bool((name & "##h").cstring, false, 0, ImVec2_c(x: 0, y: 0))
  marks.mark("missing.header " & name)
  if sentence.len > 0: tip(sentence)
  if place > 0:
    igSameLine(0, igGetStyle().ItemInnerSpacing.x)
    igPushFont(igGetFont(), igGetStyle().FontSizeBase * 0.72)
    igTextDisabled("%d", cint(place))
    igPopFont()

const
  tableFlags = ImGui_TableFlags_RowBg.cint or ImGui_TableFlags_ScrollY.cint or
    ImGui_TableFlags_ScrollX.cint or ImGui_TableFlags_Resizable.cint or
    ImGui_TableFlags_BordersInnerV.cint or ImGui_TableFlags_SizingFixedFit.cint
  tabFlags = ImGui_TabBarFlags_DrawSelectedOverline.cint

proc setupColumns(names: openArray[string]; wide: openArray[float32]) =
  ## Each column is as wide as its title and the sort number after it, or `wide[i]` font
  ## sizes when that is more (file names, point lists). A table wider than the window scrolls
  ## sideways; a title is never cut.
  let extra = igGetFontSize() * 1.5
  for i, name in names:
    let w = max(igCalcTextSize(name.cstring, nil, false, -1).x + extra,
      wide[i] * igGetFontSize())
    igTableSetupColumn(name.cstring, ImGui_TableColumnFlags_WidthFixed.cint, w,
      ImGuiID(i + 1))
  igTableSetupScrollFreeze(1, 1)
  igTableNextRow(ImGui_TableRowFlags_Headers.cint, 0)

func filterText(buf: openArray[char]): string =
  result = ""
  for c in buf:
    if c == '\0': break
    result.add c

func hasWord(text, word: string): bool =
  if word.len == 0: return true
  if text.len < word.len: return false
  for i in 0 .. text.len - word.len:
    var j = 0
    while j < word.len and text[i + j].toLowerAscii == word[j]: inc j
    if j == word.len: return true

func matchesWords(text: string; words: openArray[string]): bool =
  for w in words:
    if not hasWord(text, w): return false
  true

func shownRows(rows: openArray[StationRow]; filter: string): seq[StationRow] =
  ## The rows the box `filter` lets through, in their order; all of them for no words.
  let words = filterWords(filter)
  for r in rows:
    if words.len == 0 or matchesWords(
        filerecs.stationNumber(r.line) & " " & filerecs.stationNumber(r.point), words):
      result.add r

proc rightText(text: string) =
  let w = igCalcTextSize(text.cstring, nil, false, -1).x
  let avail = igGetContentRegionAvail().x
  if avail > w: igSetCursorPosX(igGetCursorPosX() + avail - w)
  igTextUnformatted(text.cstring, nil)

proc numberCell(text: string) =
  if igTableNextColumn(): rightText(text)


proc textWidth(label: string): float32 =
  igCalcTextSize(label.cstring, nil, false, -1).x

proc buttonWidth(label: string): float32 =
  textWidth(label) + igGetStyle().FramePadding.x * 2 + 8

proc checkWidth(label: string): float32 =
  igGetFrameHeight() + igGetStyle().ItemInnerSpacing.x + textWidth(label) + 8

proc minimumWidth(): float32 =
  let style = igGetStyle()
  checkWidth(WithStats) + style.WindowPadding.x * 2 + style.ScrollbarSize

proc fitsBeside(need: float32): bool =
  let edge = igGetCursorScreenPos().x + igGetContentRegionAvail().x
  edge - igGetItemRectMax().x >= need + igGetStyle().ItemSpacing.x

proc sameLineIfFits(need: float32) =
  if fitsBeside(need): igSameLine(0, -1)

proc pushRight(width: float32): bool =
  let spacing = igGetStyle().ItemSpacing.x
  let edge = igGetCursorScreenPos().x + igGetContentRegionAvail().x
  if edge - igGetItemRectMax().x >= width + spacing:
    igSameLine(0, 0)
    igSetCursorScreenPos(ImVec2_c(x: edge - width, y: igGetItemRectMin().y))
    return true
  if igGetContentRegionAvail().x >= width:
    igSetCursorPosX(igGetCursorPosX() + igGetContentRegionAvail().x - width)
    return true
  false

proc drawPopup(id, empty, markPrefix: string; lines: openArray[string]; marks: var Marks) =
  if not igBeginPopup(id.cstring, 0): return
  if lines.len == 0: igTextUnformatted(empty.cstring, nil)
  else:
    let h = min(8.0'f32 * igGetTextLineHeightWithSpacing(),
      float32(lines.len) * igGetTextLineHeightWithSpacing())
    if igBeginChild_Str("##list", ImVec2_c(x: 420, y: h), 0, 0):
      for line in lines:
        igTextUnformatted(line.cstring, nil)
        if markPrefix.len > 0: marks.mark(markPrefix & line)
    igEndChild()
  igEndPopup()

func statsBeside(path: string): string =
  let s = path.splitFile
  let ext = if s.ext.len == 0: ".csv" else: s.ext
  s.dir / (s.name & "-statistics" & ext)

func sortText(spec: SortSpec[StationSortColumn]): string =
  var parts: seq[string] = @[]
  for s in spec:
    let name = case s.column
      of scLine: ColLine
      of scPoint: ColPoint
      of scMissing: ColMissing
    parts.add name & (if s.descending: "-" else: "")
  parts.join(",")

proc cancel(s: var Scan; st: var AppState; consumer: JobCountConsumer) =
  st.closeJobCounts(consumer)
  s = Scan()

proc finish(ui: var MissingUi; s: var Scan; state: JobState; error: string) =
  s.running = false
  if s.sink != nil and s.sink.note != nil: s.capped = s.sink.note.capped
  if state == jsCancelled:
    s.status = Stopped
    return
  let failed = state == jsFailed or s.sink == nil or not s.sink.result.ok or
    not s.sink.result.missing.ok
  if failed:
    s.status =
      if s.sink != nil and s.sink.result.reason.len > 0: s.sink.result.reason
      elif s.sink != nil and s.sink.result.missing.reason.len > 0: s.sink.result.missing.reason
      elif error.len > 0: error
      else: ScanFailed
    return
  s.have = true
  s.status = Ready
  ui.sortDirty = true
  ui.shownKey = ""

proc poll(ui: var MissingUi; s: var Scan; st: AppState) =
  if s.job == NoJob: return
  let info = st.jobs.info(s.job)
  if info.isNone:
    s.job = NoJob
    s.running = false
  elif info.get.state in {jsQueued, jsRunning}:
    s.running = true
    s.done = info.get.progress.done
    s.total = info.get.progress.total
    let phase = info.get.progress.phase
    s.status = if phase.len > 0: phase else: Scanning
  else:
    ui.finish(s, info.get.state, info.get.error)
    s.job = NoJob

proc submit(ui: var MissingUi; s: var Scan; st: var AppState; consumer: JobCountConsumer;
    key: string; paths: seq[string]; title: string; untold: UntoldKind) =
  ## Reads the preview of the file `paths`: the scan already made or running for Trace
  ## quality of the same file, else a new one. A folder is run by `runMissing`.
  let (inputs, inputsKey) = st.appJobCountInputs
  s = Scan(key: key, running: true, status: Scanning)
  s.sink = st.requestJobCountPreview(consumer, inputs, inputsKey, paths, "", false,
    some(untold), title, auto = true) # a file's end is not announced
  s.job = st.jobCounts.previewJob(consumer)
  if s.job == NoJob: ui.finish(s, jsDone, "")

proc submitFile(ui: var MissingUi; st: var AppState; key, path: string) =
  ui.submit(ui.file, st, jcMissing, key, @[path], "Missing traces in " & path.extractFilename,
    ukNotChecked)

proc adopt(ui: var MissingUi; s: var Scan; run: FolderRun; key: string) =
  ## Shows the folder run started last, by the Run button or by an agent (`core/reportrun`):
  ## polled while it runs, read at once when it has ended.
  s = Scan(key: key, job: run.job, sink: QualitySink(run.sink), running: true,
    status: Scanning)
  ui.shownKey = ""
  if run.stage notin {rsListing, rsRunning} or s.job == NoJob:
    s.job = NoJob
    ui.finish(s, (case run.stage
      of rsCancelled: jsCancelled
      of rsFailed: jsFailed
      else: jsDone), run.why)

proc startFile(ui: var MissingUi; st: var AppState) =
  ## Called while the File tab is on screen: starts the computation for the file shown, after
  ## cancelling the one for a file no longer shown. A vibrator signature file starts none and
  ## says why.
  if ui.wantFile == ui.file.key: return
  ui.file.cancel(st, jcMissing)
  ui.shownKey = ""
  if ui.wantFile.len == 0: return
  if st.shownIsSignature:
    ui.file = Scan(key: ui.wantFile, status: SignatureNote)
  else:
    ui.submitFile(st, ui.wantFile, st.shownPath)

proc consider(ui: var MissingUi; st: var AppState) =
  ## Polls the jobs, drops an answer that is stale, and notes the file the File
  ## tab wants (`startFile` starts it when the tab is shown). Nothing here lists or
  ## reads a folder unless Run was pressed.
  if not ui.sortsReady:
    ui.sort = DefaultStationSort
    ui.sortsReady = true
  ui.poll(ui.file, st)
  ui.poll(ui.folder, st)
  let survey = st.surveyKey
  let path = st.shownPath
  ui.wantFile = if survey.len > 0 and path.len > 0: path & "|" & survey else: ""
  let folder = st.settings.missing.folder
  let folderKey = if survey.len > 0 and folder.len > 0:
    folder & "|" & $st.settings.missing.subfolders & "|" & $st.settings.missing.untold & "|" &
      survey else: ""
  if ui.folder.key.len > 0 and ui.folder.key != folderKey:
    ui.folder.cancel(st, jcMissingFolder)
    ui.shownKey = ""
  if ui.runAsked:
    ui.runAsked = false
    if folderKey.len > 0: discard st.runMissing
  let run = st.folderRun(frMissing)
  if run.serial != ui.seenRun:
    ui.seenRun = run.serial
    ui.adopt(ui.folder, run, folderKey)

proc dropExport*(ui: var MissingUi) =
  ## Releases the snapshot when the save dialog closes without a destination.
  ui.ask = ExportAsk()

proc startExport*(ui: var MissingUi; st: AppState; path: string) =
  ## Queues the table captured when an export was requested. Adds the selected format's
  ## extension when `path` has none. Protected inputs and project files are refused.
  if not ui.ask.live: return
  let ask = move(ui.ask)
  var dest = path
  if dest.splitFile.ext.len == 0: dest.add (if ask.pdf: ".pdf" else: ".csv")
  ui.status = ""
  ui.exportPdf = ask.pdf
  let title = if ask.pdf: "Export missing traces PDF" else: "Export missing traces"
  let spec = JobSpec(title: title, lane: jlBackground)
  if ask.database.isSome:
    let d = ask.database.get
    if normalizedPath(dest) in ask.taken:
      ui.status = ExportIsData
    else:
      ui.exportJob = st.jobs.submit(spec, jobCountsCsv(d.dbPath, dest, d.head, d.ask))
    return
  ui.exportJob = st.jobs.submit(spec, proc (ctx: JobContext) {.gcsafe.} =
    ctx.checkCancelled()
    if ask.pdf:
      if normalizedPath(dest) in ask.taken:
        raise newException(IOError, PdfIsData)
      if ask.filter.len == 0:
        ctx.writePdfFile(dest, ask.rows, ask.stats, ask.folder, ask.project, ask.paper, "")
      else:
        let rows = shownRows(ask.rows, ask.filter)
        let filter = if rows.len < ask.rows.len: ask.filter else: ""
        ctx.writePdfFile(dest, rows, ask.stats, ask.folder, ask.project, ask.paper, filter)
    else:
      let beside = statsBeside(dest)
      if normalizedPath(dest) in ask.taken or normalizedPath(beside) in ask.taken:
        raise newException(IOError, ExportIsData)
      writeCsv(dest, stationsCsv(ask.rows, ask.side))
      if ask.withStats: writeCsv(beside, statsCsv(ask.stats, ask.filter)))

func exportBusy(ui: MissingUi): bool {.inline.} =
  ui.ask.live or ui.exportJob != NoJob

proc pollExport(ui: var MissingUi; st: AppState) =
  if ui.exportJob == NoJob: return
  let info = st.jobs.info(ui.exportJob)
  if info.isNone: ui.exportJob = NoJob
  elif info.get.state notin {jsQueued, jsRunning}:
    if info.get.state == jsDone:
      ui.exported = true
      ui.status = if ui.exportPdf: PdfWritten else: Written
    elif info.get.state == jsFailed:
      ui.status = if info.get.error.len > 0: info.get.error
        elif ui.exportPdf: PdfFailed else: ExportFailed
    elif info.get.state == jsCancelled and ui.exportPdf:
      ui.status = PdfCancelled
    ui.exportJob = NoJob

proc applySort(ui: var MissingUi) =
  if not ui.sortDirty: return
  ui.sortDirty = false
  for s in [addr ui.file, addr ui.folder]:
    if s.sink == nil or not s.have: continue
    sortStations(s.sink.result.missing.shot.rows, ui.sort)
    sortStations(s.sink.result.missing.receiver.rows, ui.sort)

proc drawRows(ui: var MissingUi; rows: openArray[StationRow]; side: StationSide; key: string;
    marks: var Marks) =
  let words = filterWords(filterText(ui.filter))
  let next = key & "|" & filterText(ui.filter) & "|" & sortText(ui.sort) & "|" & $rows.len
  if words.len > 0 and next != ui.shownKey:
    ui.shown.setLen 0
    for i, r in rows:
      if matchesWords(filerecs.stationNumber(r.line) & " " & filerecs.stationNumber(r.point),
          words): ui.shown.add i
    ui.shownKey = next
  let n = if words.len == 0: rows.len else: ui.shown.len
  if n == 0:
    let empty = if rows.len == 0: NothingMissing else: NoRows
    igTextDisabled(empty.cstring)
    marks.mark("missing.norows")
    return
  let options = if side == ssReceivers: [moReceiverLine, moReceiverPoint, moMissing]
    else: [moSourceLine, moSourcePoint, moMissing]
  let names = columnNames(side)
  const keys = [scLine, scPoint, scMissing]
  if not igBeginTable("##stations", names.len.cint, tableFlags, ImVec2_c(x: 0, y: 0), 0):
    return
  setupColumns(names, [0'f32, 0, 0])
  for c, name in names:
    if igTableSetColumnIndex(cint(c)):
      let clicked = headerCell(name, placeOf(ui.sort, keys[c]), marks,
        options[c].missingTip)
      if clicked:
        clickSort(ui.sort, keys[c], igGetIO_Nil().KeyShift)
        ui.sortDirty = true
        ui.shownKey = ""
  let clipper = ImGuiListClipper_ImGuiListClipper()
  ImGuiListClipper_Begin(clipper, cint(n), -1)
  while ImGuiListClipper_Step(clipper):
    for i in clipper.DisplayStart ..< clipper.DisplayEnd:
      let at = if words.len == 0: int(i) else: ui.shown[int(i)]
      let r = rows[at]
      igTableNextRow(0, 0)
      igPushID_Int(cint(i))
      numberCell(filerecs.stationNumber(r.line))
      numberCell(filerecs.stationNumber(r.point))
      numberCell($r.missing)
      if int(i) < 8:
        marks.mark("missing.row " & filerecs.stationNumber(r.line) & " " &
          filerecs.stationNumber(r.point) & " " & $r.missing)
      igPopID()
  ImGuiListClipper_End(clipper)
  ImGuiListClipper_destroy(clipper)
  igEndTable()

proc drawExports(ui: var MissingUi; st: AppState; report: StationReport; folder: bool;
    paths: seq[string]; marks: var Marks; out0: var MissingOutput) =
  let paper = st.settings.missing.pdfPaper
  let padding = igGetStyle().FramePadding.x * 2
  let buttonSize = ImVec2_c(x: 0, y: 0)
  igBeginDisabled(ui.exportBusy)
  let csv = igButton(ExportButton.cstring, buttonSize)
  tip(if ui.exportBusy: ExportBusyTip else: MissingExportTip, addr marks, "missing.export")
  marks.mark("missing.export")
  igEndDisabled()
  sameLineIfFits(checkWidth(WithStats))
  discard igCheckbox((WithStats & "##stats").cstring, addr ui.withStats)
  marks.mark("missing.statsbox")
  tip(StatsTip)
  sameLineIfFits(buttonWidth(PdfButton))
  igBeginDisabled(ui.exportBusy)
  let pdf = igButton(PdfButton.cstring, buttonSize)
  tip(if ui.exportBusy: ExportBusyTip else: moExportPdf.missingTip, addr marks, "missing.pdf")
  marks.mark("missing.pdf")
  igEndDisabled()
  let paperWidth = textWidth(PdfPaperLabels[mppLetter]) +
    padding + igGetFrameHeight()
  sameLineIfFits(paperWidth)
  igSetNextItemWidth(paperWidth)
  if igBeginCombo("##pdfPaper", PdfPaperLabels[paper].cstring, 0):
    for choice in MissingPdfPaper:
      if igSelectable_Bool(PdfPaperLabels[choice].cstring, paper == choice, 0, buttonSize):
        var settings = st.settings
        settings.missing.pdfPaper = choice
        out0.commands.add Command(kind: ckSettings, settings: settings)
      marks.mark("missing.paper " & PdfPaperLabels[choice])
    igEndCombo()
  marks.mark("missing.paper")
  marks.mark("missing.paper.current " & PdfPaperLabels[paper])
  tip(moPdfPaper.missingTip)
  if csv or pdf:
    let filter = filterText(ui.filter)
    let dir = if folder and st.settings.missing.folder.len > 0: st.settings.missing.folder
      else: st.shownPath.parentDir
    # A value copy keeps the order at the click if another scan or sort follows.
    let rows = if pdf: report.rows else: shownRows(report.rows, filter)
    ui.ask = ExportAsk(rows: rows, stats: report.stats, side: report.stats.side, filter: filter,
      withStats: ui.withStats, taken: exportTaken(st, paths), live: true, pdf: pdf, folder: folder,
      paper: paper, project: st.project.doc.name)
    out0.exportAsked = true
    out0.exportPdf = pdf
    out0.exportPath = dir / (if pdf: PdfName else: SuggestedName)

proc drawScan(ui: var MissingUi; st: AppState; folderTab: bool; marks: var Marks;
    out0: var MissingOutput) =
  ## What a tab shows below its own controls: a sentence for what is missing, the
  ## job in progress, or the figures and the table.
  st.drawAddJobCounts(marks, "missing", folderTab, jcMissing, jcMissingFolder, out0.commands)
  template s: untyped = (if folderTab: ui.folder else: ui.file)
  if st.relationsLayer < 0:
    igPushTextWrapPos(0)
    igTextUnformatted(NoTemplate.cstring, nil)
    igPopTextWrapPos()
    marks.mark("missing.message " & NoTemplate)
    return
  if not folderTab and ui.file.key.len == 0:
    igTextUnformatted(NeedFile.cstring, nil)
    marks.mark("missing.message " & NeedFile)
    return
  if folderTab and ui.folder.key.len == 0:
    igTextUnformatted((if st.settings.missing.folder.len == 0: NeedFolder
      else: "Press Run to check " & st.settings.missing.folder & ".").cstring, nil)
    marks.mark("missing.message folder")
    return
  if s.running:
    marks.mark("missing.scanning")
    igTextUnformatted(s.status.cstring, nil)
    let fraction = if s.total > 0: clamp(float32(s.done) / float32(s.total), 0, 1) else: 0'f32
    igProgressBar(fraction, ImVec2_c(x: igGetFontSize() * 12, y: 0), "")
    marks.mark("missing.progress")
    igSameLine(0, -1)
    if igButton(StopButton.cstring, ImVec2_c(x: 0, y: 0)) and s.job != NoJob:
      out0.commands.add Command(kind: ckCancelJob, job: s.job)
    marks.mark("missing.stop")
    tip((if folderTab: moFolderStop else: moFileStop).missingTip)
    return
  if not s.have:
    igPushTextWrapPos(0)
    igTextUnformatted(s.status.cstring, nil)
    igPopTextWrapPos()
    marks.mark("missing.message " & s.status)
    return
  marks.mark("missing.ready")
  let scan = if folderTab: addr ui.folder else: addr ui.file
  if scan.sink == nil: return
  let r = addr scan.sink.result.missing
  var status = ""
  if s.capped: status = CappedNote
  if status.len > 0: igTextUnformatted(status.cstring, nil)
  if r.taken.len > 0 and r.mixed.len == 0:
    igPushTextWrapPos(0)
    igTextUnformatted(r.taken.cstring, nil)
    igPopTextWrapPos()
    marks.mark("missing.message " & r.taken)
  if r.mixed.len > 0:
    igPushTextWrapPos(0)
    igTextUnformatted(r.mixed.cstring, nil)
    igPopTextWrapPos()
    marks.mark("missing.message " & r.mixed)
  elif r.notChecked.len > 0 and not folderTab:
    let note = fileNotChecked(r.notChecked[0].why)
    igPushTextWrapPos(0)
    igTextUnformatted(note.cstring, nil)
    igPopTextWrapPos()
    marks.mark("missing.message " & note)
  if r.mixed.len > 0:
    discard
  elif r.shot.stats.records == 0 and r.receiver.stats.records == 0:
    if not (r.notChecked.len > 0 and not folderTab):
      let note = if r.notChecked.len > 0: nothingChecked(r.notChecked) else: NoTemplateRecord
      igPushTextWrapPos(0)
      igTextUnformatted(note.cstring, nil)
      igPopTextWrapPos()
      marks.mark("missing.message " & note)
  else:
    # the folder's figures, and the stacked files they leave out
    let stacked = stackedNote(r.notChecked, judged = true)
    if folderTab and stacked.len > 0:
      igPushTextWrapPos(0)
      igTextUnformatted(stacked.cstring, nil)
      igPopTextWrapPos()
      marks.mark("missing.message " & stacked)
    let side = if r.shot.stats.records > 0: addr r.shot else: addr r.receiver
    marks.mark("missing.sort " & sortText(ui.sort))
    let counts = countsLine(side.stats, folderTab)
    igTextUnformatted(counts.cstring, nil)
    marks.mark("missing.counts " & counts)
    for line in statisticLines(side.stats, folderTab):
      igTextUnformatted(line.cstring, nil)
      marks.mark("missing.stat " & line)
      tip(FiguresTip)
    if not folderTab and st.shownHasKilled:
      igTextUnformatted(KilledNote.cstring, nil)
      marks.mark("missing.message " & KilledNote)
    ui.drawExports(st, side[], folderTab, scan.sink.result.paths, marks, out0)
  var skippedLines: seq[string] = @[]
  for row in r.skipped: skippedLines.add row.path & " — " & row.why
  var unmatchedLines: seq[string] = @[]
  for row in r.unmatched: unmatchedLines.add row.path & " " & $row.record & ": " & row.why
  var notCheckedLines: seq[string] = @[]
  for row in r.notChecked: notCheckedLines.add row.path & " — " & row.why
  template popupButton(o: MissingOption; count: int; id, markName: string) =
    if igButton(countLabel(o.missingLabel, count).cstring, ImVec2_c(x: 0, y: 0)):
      igOpenPopup_Str(id.cstring, 0)
    marks.mark(markName)
    tip(o.missingTip)
    igSameLine(0, -1)
  popupButton(moSkipped, r.skipped.len, "##skipped", "missing.skipped")
  popupButton(moUnmatched, r.unmatched.len, "##unmatched",
    "missing.unmatched")
  if folderTab:
    popupButton(moNotChecked, r.notChecked.len, "##notchecked",
      "missing.notchecked")
  igNewLine()
  drawPopup("##skipped", NoneSkipped, "missing.skippedline ", skippedLines, marks)
  drawPopup("##unmatched", NoneUnmatched, "", unmatchedLines, marks)
  drawPopup("##notchecked", NoneNotChecked, "missing.notcheckedline ", notCheckedLines, marks)
  if r.mixed.len == 0 and (r.shot.stats.records > 0 or r.receiver.stats.records > 0):
    let side = if r.shot.stats.records > 0: addr r.shot else: addr r.receiver
    igSetNextItemWidth(-1)
    discard igInputTextWithHint("##filterstations", (IconFilter & "  " & FilterStations).cstring,
      cast[cstring](addr ui.filter[0]), csize_t(ui.filter.len), 0, nil, nil)
    marks.mark("missing.filter")
    tip(FilterStationsTip)
    ui.drawRows(side.rows, side.stats.side, (if folderTab: "folder" else: "file") &
      $side.stats.side, marks)

proc drawFolderControls(ui: var MissingUi; st: AppState; marks: var Marks;
    out0: var MissingOutput) =
  if igButton(FolderButton.cstring, ImVec2_c(x: 0, y: 0)):
    out0.askFolder = true
    out0.askAt = st.settings.missing.folder
  tip(MissingFolderTip)
  marks.mark("missing.folderbutton")
  igSameLine(0, -1)
  let chosen = st.settings.missing.folder
  igTextUnformatted((if chosen.len > 0: chosen else: NoFolderChosen).cstring, nil)
  marks.mark("missing.folderpath " & chosen)
  var sub = st.settings.missing.subfolders
  if igCheckbox((SubfoldersBox & "##subfolders").cstring, addr sub) and ui.focus.acts:
    var s = st.settings
    s.missing.subfolders = sub
    out0.commands.add Command(kind: ckSettings, settings: s)
  marks.mark("missing.subfolders")
  if sub: marks.mark("missing.subfolderson")
  tip(SubfoldersTip)
  igSameLine(0, -1)
  let why = rwMissing.runWhy(st)
  igBeginDisabled(why.len > 0)
  if igButton(RunButton.cstring, ImVec2_c(x: 0, y: 0)): ui.runAsked = true
  igEndDisabled()
  tip(if why.len > 0: why else: MissingRunTip)
  marks.mark("missing.run")
  igTextUnformatted(UntoldLabel.cstring, nil)
  for choice in UntoldKind:
    igSameLine(0, -1)
    if igRadioButton_Bool((UntoldNames[choice] & "##untold" & $ord(choice)).cstring,
        st.settings.missing.untold == choice) and ui.focus.acts:
      var s = st.settings
      s.missing.untold = choice
      out0.commands.add Command(kind: ckSettings, settings: s)
    marks.mark("missing.untold " & UntoldNames[choice])
    tip(UntoldTip)

proc closed*(ui: var MissingUi; st: var AppState) =
  ## The window is not open: it lets go of the previews whose scan is over. The tab still
  ## holds the sink, not a second copy of the result; a scan still running goes on.
  for consumer in [jcMissing, jcMissingFolder]:
    if st.jobCounts.previewStatus(consumer) in {psReady, psFailed}:
      st.closeJobCounts(consumer)

proc drawMissing*(ui: var MissingUi; title: string; st: var AppState;
    marks: var Marks): MissingOutput =
  ## Draws the window titled `title`. Export jobs own their input after submission.
  if ui.chosen.len > 0:
    var s = st.settings
    s.missing.folder = ui.chosen
    ui.chosen = ""
    result.commands.add Command(kind: ckSettings, settings: s)
  ui.consider(st)
  ui.pollExport(st)
  ui.applySort()
  var open = true
  var fileShown = false
  igSetNextWindowSizeConstraints(ImVec2_c(x: minimumWidth(), y: 0),
    ImVec2_c(x: high(cfloat), y: high(cfloat)), nil, nil)
  if igBegin(title.cstring, addr open, 0):
    ui.focus.watch()
    marks.markWindow("missing")
    if ui.status.len > 0:
      igTextUnformatted(ui.status.cstring, nil)
      marks.mark("missing.exported " & ui.status)
    if igBeginTabBar("##missingtabs", tabFlags):
      marks.mark("missing.tab")
      let fileOn = igBeginTabItem(FileTab.cstring, nil, 0)
      tip(MissingFileTabTip)
      marks.mark("missing.tab File")
      if fileOn:
        ui.tab = mtFile
        fileShown = true
        ui.startFile(st)
        ui.drawScan(st, false, marks, result)
        igEndTabItem()
      let folderOn = igBeginTabItem(FolderTab.cstring, nil, 0)
      tip(MissingFolderTabTip)
      marks.mark("missing.tab Folder")
      if folderOn:
        ui.tab = mtFolder
        ui.drawFolderControls(st, marks, result)
        ui.drawScan(st, true, marks, result)
        igEndTabItem()
      let databaseOn = igBeginTabItem(moDatabase.missingLabel.cstring, nil, 0)
      tip(moDatabase.missingTip)
      marks.mark("missing.tab Database")
      if databaseOn:
        ui.tab = mtDatabase
        let asked = ui.database.drawDatabase(st, ctMissing, marks, "missing.db", ExportButton,
          canExport = not ui.exportBusy)
        if asked.isSome:
          ui.ask = ExportAsk(database: asked, taken: exportTaken(st), live: true)
          result.exportAsked = true
          result.exportPath = st.projectDir / SuggestedName
        igEndTabItem()
      igEndTabBar()
    marks.markOverflow("missing")
  ui.focus.settle()
  igEnd()
  # Not on screen (a background tab, the Folder tab, collapsed): nothing runs for the file.
  if not fileShown and ui.file.running: ui.file.cancel(st, jcMissing)
  if not open:
    result.close = true
    ui.file.cancel(st, jcMissing)
    ui.folder.cancel(st, jcMissingFolder)
