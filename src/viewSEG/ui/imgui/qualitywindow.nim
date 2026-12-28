## The Trace quality window: the traces of the stations measured, as a table of one
## row per station (line and point) with a count for each problem, under the figures
## that sum it up. File and Folder open on problem rows, with a choice to show all.
## Three tabs: File, the file shown (computed when the window is drawn),
## Folder, the files of a folder the user chooses, computed only when Run is pressed (its
## subfolders only when the box says so), and Database, the whole job from the stored
## counts (`jobcountpages`). The window closes with its button.
##
## File and Folder read the job counts' shared preview (`requestJobCountPreview`): one scan
## for a selection Missing traces also looks at. The window reads a result only after its job
## is no longer running. File refreshes when its inputs change (`qualityInputsKey`).
## Folder shows the last run while its submitted folder and other scan inputs match
## (`qualityFolderMatches`). A different Minimum SNR hides its rows until the minimum
## matches again. With a folder selected and no scan yet, the tab prompts for its first Run.
## Withheld Folder results release the shared preview (`closeJobCounts`).
## Nothing here is looked up by a record number.

import std/[algorithm, options, os, strutils, tables]
import imguin/cimgui
from explainmenu import TipWidth
import ../../core/[edits, exporttaken, filesystem, jobs, qualityjobs, qualityreport, reportdocs,
  reportrun,
  settings, state]
import ../../core/app/jobcountexport
import ../../view/qualitywords
import focus, icons, jobcountbutton, jobcountpages, marks, overflow, windows

type
  ExportAsk* = object
    rows*: seq[StationRow]
    totals*: Totals
    minSnrDb*: Option[float64]        ## The scan minimum at the time the rows were selected.
    side*: StationSide
    taken*: ProtectedFiles            ## files the CSV must not replace
    withStats*, live*: bool
    database*: Option[DatabaseExport] ## the Database tab's rows instead of `rows`
    filter: string

  Scan = object
    ## One tab's job and what it answered.
    job: JobId = NoJob
    sink: QualitySink
    logs: int         ## the shot logs' revision the job subtotal was counted against
    key: string       ## what the File job or answer is for; "" for nothing asked
    running, have, capped: bool
    side: StationSide ## the stations this tab shows when its result holds both sides
    done, total: int64
    status: string

  FolderDisplay = enum
    fdCurrent, fdOtherInputs, fdOtherMinimum

  QualityUi* = object
    file, folder: Scan
    runAsked: bool
    seenRun: int                       ## the folder run shown: its `folderRun` serial
    chosen: string
    exportJob: JobId = NoJob
    exported: bool
    status: string
    withStats: bool
    ask: ExportAsk
    sort: SortSpec[StationSortColumn]
    sortsReady, sortDirty: bool
    focus: FocusClicks
    showAll: bool
    filter: array[2, array[128, char]] ## the box of each tab
    shown: array[2, seq[int]]
    shownKey: array[2, string]
    database: DatabaseTab

  QualityOutput* = object
    commands*: seq[Command]
    exportAsked*: bool
    exportPath*: string
    askFolder*: bool ## the Folder... button was clicked
    askAt*: string

proc setFolder*(ui: var QualityUi; path: string) =
  ## The folder dialog's answer: kept in the settings on the next draw.
  ui.chosen = path

proc shownPath(st: AppState): string =
  ## The disk path of the file shown in the main panel; "" for none.
  let panel = st.findPanel(MainPanel)
  let shown = if panel >= 0: st.shownFile(panel) else: -1
  if shown >= 0: st.sessions[shown].diskPath else: ""

proc shownIsSignature(st: AppState): bool =
  ## Whether the file shown is a vibrator signature file, which this window does not measure.
  let panel = st.findPanel(MainPanel)
  let shown = if panel >= 0: st.shownFile(panel) else: -1
  shown >= 0 and st.sessions[shown].signature.kind != sgNone

proc shownRevision(st: AppState): int =
  ## The revision of the shown file's edits, so a kill or an undo measures it again.
  let panel = st.findPanel(MainPanel)
  let shown = if panel >= 0: st.shownFile(panel) else: -1
  if shown >= 0: st.editsAt(st.sessions[shown].path).revision else: -1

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

proc statsBeside(path: string): string =
  let s = path.splitFile
  let ext = if s.ext.len == 0: ".csv" else: s.ext
  s.dir / (s.name & "-statistics" & ext)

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

func sortText(spec: SortSpec[StationSortColumn]): string =
  var parts: seq[string] = @[]
  for s in spec:
    parts.add QualityColumnNames[s.column] & (if s.descending: "-" else: "")
  parts.join(",")

func stationMark(r: StationRow): string =
  "quality.station " & r.lineText & " " & r.pointText &
    " " & $r.seen & " " & $r.killed & " " & $r.bad & " " & $r.counts[qfAllZero] & " " &
    (if r.lacking == {}: "-" else: componentList(r.lacking).replace(", ", ",")) & " " &
    $r.lackFiles

proc tip(text: string) =
  if text.len == 0: return
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

proc headerCell(name: string; place: int; marks: var Marks; sentence = ""): bool =
  result = igSelectable_Bool((name & "##h").cstring, false, 0, ImVec2_c(x: 0, y: 0))
  marks.mark("quality.header " & name)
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

proc setupColumns(names: openArray[string]) =
  ## Each column is as wide as its title and the sort number after it. A table wider than
  ## the window scrolls sideways; a title is never cut.
  let extra = igGetFontSize() * 1.5
  for i, name in names:
    let w = igCalcTextSize(name.cstring, nil, false, -1).x + extra
    igTableSetupColumn(name.cstring, ImGui_TableColumnFlags_WidthFixed.cint, w,
      ImGuiID(i + 1))
  igTableSetupScrollFreeze(1, 1)
  igTableNextRow(ImGui_TableRowFlags_Headers.cint, 0)

func filterText(buf: openArray[char]): string =
  result = ""
  for c in buf:
    if c == '\0': break
    result.add c

proc rightText(text: string) =
  let w = igCalcTextSize(text.cstring, nil, false, -1).x
  let avail = igGetContentRegionAvail().x
  if avail > w: igSetCursorPosX(igGetCursorPosX() + avail - w)
  igTextUnformatted(text.cstring, nil)

proc numberCell(text: string) =
  if igTableNextColumn(): rightText(text)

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

proc cancel(s: var Scan; st: var AppState; consumer: JobCountConsumer) =
  st.closeJobCounts(consumer)
  s = Scan()

func sideReport(r: ptr QualityJobResult; side: StationSide): ptr QualityReport =
  if side == ssReceivers: addr r.receivers else: addr r.sources

proc finish(ui: var QualityUi; s: var Scan; state: JobState; error: string) =
  s.running = false
  if s.sink != nil and s.sink.note != nil: s.capped = s.sink.note.capped
  if state == jsCancelled:
    s.status = Stopped
    return
  let failed = state == jsFailed or s.sink == nil or not s.sink.result.ok
  if failed:
    s.status =
      if s.sink != nil and s.sink.result.reason.len > 0: s.sink.result.reason
      elif error.len > 0: error
      else: ScanFailed
    return
  s.have = true
  s.status = Ready
  let answered = addr s.sink.result
  s.side = if answered.receivers.totals.traces >= answered.sources.totals.traces: ssReceivers
    else: ssSources
  ui.sortDirty = true
  ui.shownKey = ["", ""]

proc poll(ui: var QualityUi; s: var Scan; st: AppState) =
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

proc forcedKey(st: AppState; only = ""): string =
  ## The kinds of recording the user set in the Files window (those of file `only`, when
  ## given): a change of them makes an answer stale.
  var forced: seq[string] = @[]
  for path, kind in st.forcedKinds:
    if only.len == 0 or path == canonical(only): forced.add path & "=" & $kind
  forced.sort()
  forced.join(";")

proc submit(ui: var QualityUi; s: var Scan; st: var AppState; consumer: JobCountConsumer;
    key: string; paths: seq[string]; title: string; untold: UntoldKind) =
  ## Reads the preview of the file `paths`: the scan already made or running for Missing
  ## traces of the same file, else a new one. A folder is run by `runQuality`.
  let (inputs, inputsKey) = st.appJobCountInputs
  s = Scan(key: key, running: true, status: Scanning, logs: st.shotLogsRevision)
  s.sink = st.requestJobCountPreview(consumer, inputs, inputsKey, paths, "", false,
    some(untold), title, auto = true) # started by the program: no end announced
  s.job = st.jobCounts.previewJob(consumer)
  if s.job == NoJob: ui.finish(s, jsDone, "")

proc submitFile(ui: var QualityUi; st: var AppState; key, path: string) =
  ui.submit(ui.file, st, jcQuality, key, @[path], "Trace quality in " & path.extractFilename,
    ukNotChecked)

proc adopt(ui: var QualityUi; s: var Scan; run: FolderRun; logs: int) =
  ## Shows the folder run started last, by the Run button or by an agent (`core/reportrun`):
  ## polled while it runs, read at once when it has ended.
  s = Scan(job: run.job, sink: QualitySink(run.sink), running: true,
    status: Scanning, logs: logs)
  ui.shownKey = ["", ""]
  if run.stage notin {rsListing, rsRunning} or s.job == NoJob:
    s.job = NoJob
    ui.finish(s, (case run.stage
      of rsCancelled: jsCancelled
      of rsFailed: jsFailed
      else: jsDone), run.why)

proc consider(ui: var QualityUi; st: var AppState): FolderDisplay =
  ## Polls the jobs, decides whether to show the Folder result, and starts the File scan for
  ## the file shown. Nothing here lists or reads a folder unless Run was pressed.
  if not ui.sortsReady:
    ui.sort = DefaultStationSort
    ui.sortsReady = true
  ui.poll(ui.file, st)
  ui.poll(ui.folder, st)
  let path = st.shownPath
  let fileKey = if path.len > 0 and not st.shownIsSignature:
      path & "|" & $st.shownRevision & "|" & st.forcedKey(path) & "|" & st.qualityInputsKey &
        "|" & $st.shotLogsRevision
    else: ""
  if fileKey != ui.file.key:
    ui.file.cancel(st, jcQuality)
    ui.shownKey = ["", ""]
    if fileKey.len > 0: ui.submitFile(st, fileKey, path)
  if ui.runAsked:
    ui.runAsked = false
    discard st.runQuality
  let run = st.folderRun(frQuality)
  if run.serial != ui.seenRun:
    ui.seenRun = run.serial
    ui.adopt(ui.folder, run, st.shotLogsRevision)
  result = if not st.qualityFolderMatches(run): fdOtherInputs
    elif ui.folder.have and st.qualitySnrChanged(ui.folder.sink.result): fdOtherMinimum
    else: fdCurrent
  if result != fdCurrent: st.closeJobCounts(jcQualityFolder)

proc startExport*(ui: var QualityUi; st: AppState; path: string) =
  ## Writes the CSV asked for when Export CSV... was clicked: all text-filter matches, and
  ## the statistics beside it when asked. Both files explain the noisy count and SNR result.
  ## `path` gains ".csv" when it has no extension.
  ## A file the scan read, one open in viewSEG, or one of the project's own (`exportTaken`)
  ## is not written: the window says so, and the file is left as it was.
  if not ui.ask.live: return
  let ask = ui.ask
  ui.ask.live = false
  var dest = path
  if dest.splitFile.ext.len == 0: dest.add ".csv"
  let beside = statsBeside(dest)
  if ui.exportJob != NoJob:
    discard st.jobs.cancel(ui.exportJob)
    ui.exportJob = NoJob
  let spec = JobSpec(title: "Export trace quality", lane: jlBackground, reads: @[])
  if ask.database.isSome:
    let d = ask.database.get
    if normalizedPath(dest) in ask.taken:
      ui.status = ExportIsData
    else:
      ui.exportJob = st.jobs.submit(spec, jobCountsCsv(d.dbPath, dest, d.head, d.ask))
    return
  ui.exportJob = st.jobs.submit(spec, proc (ctx: JobContext) {.gcsafe.} =
    ctx.checkCancelled()
    if normalizedPath(dest) in ask.taken or normalizedPath(beside) in ask.taken:
      raise newException(IOError, ExportIsData)
    let head = "# " & ask.side.stationNoun & " stations\n# Minimum SNR (dB)," &
      minimumText(ask.minSnrDb) & "\n# " & ask.totals.snrNote(ask.minSnrDb) & "\n# " &
      ask.totals.noisyNote(ask.side) & "\n"
    let scope = if ask.filter.isEmptyOrWhitespace: "all stations (no text filter)"
      else: "all stations matching " & escape(ask.filter)
    writeCsv(dest, head & "# Station rows: " & scope & "\n" & stationsCsv(ask.rows))
    if ask.withStats: writeCsv(beside, head & totalsCsv(ask.totals, ask.side, ask.minSnrDb)))

proc pollExport(ui: var QualityUi; st: AppState) =
  if ui.exportJob == NoJob: return
  let info = st.jobs.info(ui.exportJob)
  if info.isNone: ui.exportJob = NoJob
  elif info.get.state notin {jsQueued, jsRunning}:
    if info.get.state == jsDone:
      ui.exported = true
      ui.status = Written
    elif info.get.state == jsFailed:
      ui.status = if info.get.error.len > 0: info.get.error else: ExportFailed
    ui.exportJob = NoJob

proc applySort(ui: var QualityUi) =
  if not ui.sortDirty: return
  ui.sortDirty = false
  for s in [addr ui.file, addr ui.folder]:
    if s.sink == nil or not s.have: continue
    sortStations(s.sink.result.receivers.stations, ui.sort)
    sortStations(s.sink.result.sources.stations, ui.sort)

proc drawStationFilter(ui: var QualityUi; tab, problems, total: int; marks: var Marks) =
  let problemLabel = countLabel(WithProblem, problems)
  if igRadioButton_Bool((problemLabel & "###problems").cstring, not ui.showAll):
    ui.showAll = false
  marks.mark("quality.mode " & problemLabel)
  igSameLine(0, -1)
  let allLabel = countLabel(AllStations, total)
  if igRadioButton_Bool((allLabel & "###allstations").cstring, ui.showAll):
    ui.showAll = true
  marks.mark("quality.mode " & allLabel)
  igSameLine(0, -1)
  igSetNextItemWidth(-1)
  discard igInputTextWithHint("##filterstations", (IconFilter & "  " & FilterStations).cstring,
    cast[cstring](addr ui.filter[tab][0]), csize_t(ui.filter[tab].len), 0, nil, nil)
  marks.mark("quality.filter")
  tip(FilterStationsTip)

proc drawRows(ui: var QualityUi; report: ptr QualityReport; tab: int; side: StationSide;
    minSnrDb: Option[float64]; marks: var Marks) =
  let text = filterText(ui.filter[tab])
  let next = $side & "|" & text & "|" & sortText(ui.sort) & "|" & $ui.showAll
  if next != ui.shownKey[tab]:
    ui.shown[tab] = filterStations(report.stations, text, problemsOnly = not ui.showAll)
    ui.shownKey[tab] = next
  let n = ui.shown[tab].len
  if n == 0:
    let empty = if not ui.showAll and report.problemRows == 0:
        noProblemsLine(report[], minSnrDb)
      elif report.stations.len == 0: qualitywords.NoStations
      else: NoRows
    igPushTextWrapPos(0)
    igTextUnformatted(empty.cstring, nil)
    igPopTextWrapPos()
    marks.mark("quality.norows")
    marks.mark("quality.norows " & empty)
    return
  var names: seq[string]
  var keys: seq[StationSortColumn]
  for key, name in QualityColumnNames:
    if key notin {ssLacking, ssLackFiles} or report.totals.components > 1:
      names.add name
      keys.add key
  if not igBeginTable("##stations", names.len.cint, tableFlags, ImVec2_c(x: 0, y: 0), 0):
    return
  setupColumns(names)
  for c, name in names:
    if igTableSetColumnIndex(cint(c)):
      if headerCell(name, placeOf(ui.sort, keys[c]), marks, headerTip(name)):
        clickSort(ui.sort, keys[c], igGetIO_Nil().KeyShift)
        ui.sortDirty = true
        ui.shownKey = ["", ""]
  let clipper = ImGuiListClipper_ImGuiListClipper()
  ImGuiListClipper_Begin(clipper, cint(n), -1)
  while ImGuiListClipper_Step(clipper):
    for i in clipper.DisplayStart ..< clipper.DisplayEnd:
      let r = report.stations[ui.shown[tab][int(i)]]
      igTableNextRow(0, 0)
      igPushID_Int(cint(i))
      numberCell(r.lineText)
      numberCell(r.pointText)
      if report.totals.components > 1:
        if igTableNextColumn():
          igTextUnformatted(componentList(r.lacking).cstring, nil)
        numberCell($r.lackFiles)
      numberCell($r.seen)
      numberCell($r.killed)
      tip(KilledTip)
      numberCell($r.bad)
      tip(BadTip)
      numberCell($r.counts[qfHeaderDead])
      numberCell($r.counts[qfAllZero])
      numberCell($r.counts[qfConstant])
      numberCell($r.counts[qfClipped])
      numberCell($r.counts[qfSpiky])
      numberCell($r.counts[qfDcOffset])
      numberCell($r.counts[qfNonFinite])
      numberCell($r.noisyTested)
      tip(NoisyTestedTip)
      numberCell(noiseCell(r.noisyTested, r.noisy))
      tip(NoisyTip)
      numberCell($r.weakTested)
      tip(WeakTestedTip)
      numberCell(noiseCell(r.weakTested, r.weak))
      tip(WeakTip)
      numberCell(noiseCell(r.snrTested, r.snrTested))
      tip(QualitySnrTestedTip)
      numberCell(noiseCell(r.snrTested, r.lowSnr))
      tip(QualityLowSnrTip)
      if int(i) < 8: marks.mark(stationMark(r))
      igPopID()
  ImGuiListClipper_End(clipper)
  ImGuiListClipper_destroy(clipper)
  igEndTable()

proc drawProgress(s: Scan; option: QualityOption; commands: var seq[Command]; marks: var Marks) =
  igTextUnformatted(s.status.cstring, nil)
  let fraction = if s.total > 0: clamp(float32(s.done) / float32(s.total), 0, 1) else: 0'f32
  let overlay = scanProgressWords(s.done, s.total)
  igProgressBar(fraction, ImVec2_c(x: igGetFontSize() * 12, y: 0), overlay.cstring)
  marks.mark("quality.progress")
  if overlay.len > 0: marks.mark("quality.progress " & overlay)
  igSameLine(0, -1)
  if igButton(option.qualityLabel.cstring, ImVec2_c(x: 0, y: 0)) and s.job != NoJob:
    commands.add Command(kind: ckCancelJob, job: s.job)
  marks.mark("quality.stop")
  tip(option.qualityTip)

proc drawScan(ui: var QualityUi; st: AppState; folderTab: bool; display: FolderDisplay;
    marks: var Marks; out0: var QualityOutput) =
  ## What a tab shows below its own controls: a sentence for what is missing, the job in
  ## progress, or the figures and the table.
  st.drawAddJobCounts(marks, "quality", folderTab, jcQuality, jcQualityFolder, out0.commands)
  template s: untyped = (if folderTab: ui.folder else: ui.file)
  if not folderTab and ui.file.key.len == 0:
    if st.shownIsSignature:
      igTextUnformatted(SignatureNote.cstring, nil)
      marks.mark("quality.message " & SignatureNote)
      return
    igTextUnformatted(NeedFile.cstring, nil)
    marks.mark("quality.message " & NeedFile)
    return
  if display == fdOtherInputs:
    let status = if st.settings.quality.folder.len == 0: NeedFolder
      elif st.folderRun(frQuality).stage == rsNone: "Press Run to measure this folder."
      else: InputsChanged
    igTextUnformatted(status.cstring, nil)
    marks.mark("quality.message " & status)
    return
  if s.running:
    marks.mark("quality.scanning")
    drawProgress(s, (if folderTab: qoFolderStop else: qoFileStop), out0.commands, marks)
    return
  if not s.have or display == fdOtherMinimum:
    let status = if display == fdOtherMinimum: SnrChanged else: s.status
    igPushTextWrapPos(0)
    igTextUnformatted(status.cstring, nil)
    marks.mark("quality.message " & status)
    igPopTextWrapPos()
    return
  marks.mark("quality.ready")
  let scan = if folderTab: addr ui.folder else: addr ui.file
  if scan.sink == nil: return
  let r = addr scan.sink.result
  if s.capped: igTextUnformatted(CappedNote.cstring, nil)
  if r.mixed.len > 0:
    igPushTextWrapPos(0)
    igTextUnformatted(r.mixed.cstring, nil)
    igPopTextWrapPos()
    marks.mark("quality.message " & r.mixed)
    return
  if r.taken.len > 0:
    igPushTextWrapPos(0)
    igTextUnformatted(r.taken.cstring, nil)
    igPopTextWrapPos()
    marks.mark("quality.message " & r.taken)
  let notChecked = notCheckedNote(r.notChecked)
  if notChecked.len > 0:
    igPushTextWrapPos(0)
    igTextUnformatted(notChecked.cstring, nil)
    igPopTextWrapPos()
    marks.mark("quality.message " & notChecked)
  if r.receivers.totals.traces > 0 and r.sources.totals.traces > 0:
    if igRadioButton_Bool(ReceiversOption.cstring, scan.side == ssReceivers):
      scan.side = ssReceivers
      ui.shownKey = ["", ""]
    tip(QualitySideTip)
    marks.mark("quality.side receivers")
    igSameLine(0, -1)
    if igRadioButton_Bool(SourcesOption.cstring, scan.side == ssSources):
      scan.side = ssSources
      ui.shownKey = ["", ""]
    tip(QualitySideTip)
    marks.mark("quality.side sources")
    marks.mark("quality.side")
  let side = scan.side
  let report = r.sideReport(side)
  marks.mark("quality.sort " & sortText(ui.sort))
  let counts = countsLine(report.totals, folderTab)
  igTextUnformatted(counts.cstring, nil)
  marks.mark("quality.counts " & counts)
  if st.shotTableListed and s.logs == st.shotLogsRevision and r.jobCounted:
    let subtotal = jobSubtotalLine(r.jobCounts.traces,
      r.receivers.totals.traces + r.sources.totals.traces, r.jobCountsWhy)
    igPushTextWrapPos(0)
    igTextUnformatted(subtotal.cstring, nil)
    igPopTextWrapPos()
    marks.mark("quality.subtotal " & subtotal)
  # Keep the figures together as lines of one text block, leaving room for the table.
  igPushStyleVar_Vec2(ImGui_StyleVar_ItemSpacing.cint, ImVec2_c(x: igGetStyle().ItemSpacing.x))
  let lines = statisticLines(report.totals, side, folderTab, r.minSnrDb)
  let noisy = report.totals.noisyNote(side)
  let avail = igGetContentRegionAvail()
  # Leave room for the export and filter controls, the table header and several rows.
  let reserve = igGetTextLineHeight() * float32(lines.len - 1 + 12)
  for line in lines:
    if line == noisy:
      let height = igCalcTextSize(line.cstring, nil, false, max(1'f32, avail.x)).y
      if height + reserve <= avail.y:
        igPushTextWrapPos(0)
        igTextDisabled("%s", line.cstring)
        igPopTextWrapPos()
        marks.mark("quality.noisy full")
        marks.mark("quality.stat " & line)
      else:
        # Reuse the Noisy line as the hover target when it was drawn.
        if report.totals.noisyTested == 0:
          igTextDisabled("How the noisy count was made")
        marks.mark("quality.noisy compact")
        marks.mark("quality.stat " & line)
        tip(line)
    else:
      igTextUnformatted(line.cstring, nil)
      marks.mark("quality.stat " & line)
      tip(FiguresTip)
  igPopStyleVar(1)
  let exportWhy = if report.totals.traces == 0: QualityNoTraces else: ""
  igBeginDisabled(exportWhy.len > 0)
  if igButton(ExportButton.cstring, ImVec2_c(x: 0, y: 0)):
    let text = filterText(ui.filter[int(folderTab)])
    var rows: seq[StationRow] = @[]
    for i in filterStations(report.stations, text): rows.add report.stations[i]
    let taken = exportTaken(st, r.paths)
    ui.ask = ExportAsk(rows: rows, totals: report.totals, side: side, taken: taken,
      minSnrDb: r.minSnrDb, withStats: ui.withStats, live: true, filter: text)
    out0.exportAsked = true
    out0.exportPath = (if folderTab and st.settings.quality.folder.len > 0:
      st.settings.quality.folder else: st.shownPath.parentDir) / SuggestedName
  igEndDisabled()
  tip(if exportWhy.len > 0: exportWhy else: QualityExportTip)
  marks.mark("quality.export")
  igSameLine(0, -1)
  discard igCheckbox((WithStats & "##stats").cstring, addr ui.withStats)
  marks.mark("quality.statsbox")
  tip(StatsTip)
  var unreadLines: seq[string] = @[]
  for row in r.unread: unreadLines.add row.path & " — " & row.why
  igSameLine(0, -1)
  if igButton(countLabel(qoUnread.qualityLabel, r.unread.len).cstring, ImVec2_c(x: 0, y: 0)):
    igOpenPopup_Str("##unread", 0)
  marks.mark("quality.unread")
  tip(qoUnread.qualityTip)
  if r.unread.len > 0:
    let note = unreadNote(r.unread)
    igPushTextWrapPos(0)
    igTextUnformatted(note.cstring, nil)
    igPopTextWrapPos()
    marks.mark("quality.unreadnote " & note)
  drawPopup("##unread", NoneUnread, "quality.unreadline ", unreadLines, marks)
  let tab = int(folderTab)
  ui.drawStationFilter(tab, report.problemRows, report.stations.len, marks)
  ui.drawRows(report, tab, side, r.minSnrDb, marks)

proc drawFolderControls(ui: var QualityUi; st: AppState; marks: var Marks;
    out0: var QualityOutput) =
  if igButton(FolderButton.cstring, ImVec2_c(x: 0, y: 0)):
    out0.askFolder = true
    out0.askAt = st.settings.quality.folder
  tip(QualityFolderTip)
  marks.mark("quality.folderbutton")
  igSameLine(0, -1)
  let chosen = st.settings.quality.folder
  igTextUnformatted((if chosen.len > 0: chosen else: NoFolderChosen).cstring, nil)
  marks.mark("quality.folderpath " & chosen)
  var sub = st.settings.quality.subfolders
  if igCheckbox((SubfoldersBox & "##subfolders").cstring, addr sub) and ui.focus.acts:
    var s = st.settings
    s.quality.subfolders = sub
    out0.commands.add Command(kind: ckSettings, settings: s)
  marks.mark("quality.subfolders")
  if sub: marks.mark("quality.subfolderson")
  tip(SubfoldersTip)
  igSameLine(0, -1)
  let runWhy = if chosen.len == 0: NeedFolderWhy
    elif ui.folder.running: RunGoingWhy
    else: ""
  igBeginDisabled(runWhy.len > 0)
  if igButton(RunButton.cstring, ImVec2_c(x: 0, y: 0)): ui.runAsked = true
  igEndDisabled()
  tip(if runWhy.len > 0: runWhy else: QualityRunTip)
  marks.mark("quality.run")
  igTextUnformatted(UntoldLabel.cstring, nil)
  for choice in UntoldKind:
    igSameLine(0, -1)
    if igRadioButton_Bool((UntoldNames[choice] & "##untold" & $ord(choice)).cstring,
        st.settings.quality.untold == choice) and ui.focus.acts:
      var s = st.settings
      s.quality.untold = choice
      out0.commands.add Command(kind: ckSettings, settings: s)
    marks.mark("quality.untold " & UntoldNames[choice])
    tip(rwQuality.optionTip(roUntold))

proc closed*(ui: var QualityUi; st: var AppState) =
  ## The window is not open: it lets go of the previews whose scan is over. The tab still
  ## holds the sink, not a second copy of the result; a scan still running goes on. Resets the
  ## station list to problems for the next open.
  ui.showAll = false
  for consumer in [jcQuality, jcQualityFolder]:
    if st.jobCounts.previewStatus(consumer) in {psReady, psFailed}:
      st.closeJobCounts(consumer)

proc drawQuality*(ui: var QualityUi; title: string; st: var AppState;
    marks: var Marks): QualityOutput =
  ## The window titled `title`. While it is not open the caller calls `closed`.
  if ui.chosen.len > 0:
    var s = st.settings
    s.quality.folder = ui.chosen
    ui.chosen = ""
    result.commands.add Command(kind: ckSettings, settings: s)
  let folderDisplay = ui.consider(st)
  ui.pollExport(st)
  ui.applySort()
  if beginClosable(awQuality, title.cstring):
    ui.focus.watch()
    marks.markWindow("quality")
    if ui.status.len > 0:
      igTextUnformatted(ui.status.cstring, nil)
      marks.mark("quality.exported " & ui.status)
    if igBeginTabBar("##qualitytabs", tabFlags):
      marks.mark("quality.tab")
      let fileOn = igBeginTabItem(FileTab.cstring, nil, 0)
      tip(QualityFileTabTip)
      marks.mark("quality.tab File")
      if fileOn:
        ui.drawScan(st, false, fdCurrent, marks, result)
        igEndTabItem()
      let folderOn = igBeginTabItem(FolderTab.cstring, nil, 0)
      tip(QualityFolderTabTip)
      marks.mark("quality.tab Folder")
      if folderOn:
        ui.drawFolderControls(st, marks, result)
        ui.drawScan(st, true, folderDisplay, marks, result)
        igEndTabItem()
      let databaseOn = igBeginTabItem(qoDatabase.qualityLabel.cstring, nil, 0)
      tip(qoDatabase.qualityTip)
      marks.mark("quality.tab Database")
      if databaseOn:
        let asked = ui.database.drawDatabase(st, ctQuality, marks, "quality.db", ExportButton)
        if asked.isSome:
          ui.ask = ExportAsk(database: asked, taken: exportTaken(st), live: true)
          result.exportAsked = true
          result.exportPath = st.projectDir / SuggestedName
        igEndTabItem()
      igEndTabBar()
    marks.markOverflow("quality")
  ui.focus.settle()
  igEnd()
