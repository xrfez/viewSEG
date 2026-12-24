## The Database tab of the Missing traces and Trace quality windows: the stored job counts of
## the receivers or the shots, a page at a time (`core/app/jobcounttabs`), and what its
## Export CSV... button writes (`core/app/jobcountexport`).

import std/options
import imguin/cimgui
from explainmenu import TipWidth
import ../../core/[reportdocs, state]
import ../../core/records/jobcountread
import ../../view/jobcountwords
import marks

type
  DatabaseTab* = object
    ## The choices of one window's Database tab.
    side: CountSide
    allRows: bool  ## Missing traces: every row, not only those with something missing
    sort: CountSort
    component: int ## Trace quality: 0 all traces, else the group plus 1

  DatabaseExport* = object
    ## The rows a click on Export CSV... asked for, as they were shown then.
    ask*: CountAsk
    dbPath*: string
    head*: string ## comment lines for the CSV

const
  tableFlags = ImGui_TableFlags_RowBg.cint or ImGui_TableFlags_ScrollY.cint or
    ImGui_TableFlags_ScrollX.cint or ImGui_TableFlags_Resizable.cint or
    ImGui_TableFlags_BordersInnerV.cint or ImGui_TableFlags_SizingFixedFit.cint
  ExportBusyTip* = "An export is in progress." ## the tooltip of a dimmed export button

proc tip(text: string; marks: ptr Marks = nil; markName = "") =
  let flags = ImGui_HoveredFlags_ForTooltip.cint or ImGui_HoveredFlags_AllowWhenDisabled.cint
  if igIsItemHovered(flags) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    if marks != nil: marks[].mark(markName & ".tip:" & text)
    igPopTextWrapPos()
    igEndTooltip()

proc say(text: string; marks: var Marks; mark: string) =
  igPushTextWrapPos(0)
  igTextUnformatted(text.cstring, nil)
  igPopTextWrapPos()
  marks.mark(mark)

proc radio(label, id: string; on: bool; marks: var Marks; mark: string): bool =
  result = igRadioButton_Bool((label & "##" & id).cstring, on)
  marks.mark(mark)

func askOf(tab: DatabaseTab; report: CountReport): CountAsk =
  CountAsk(side: tab.side, sort: tab.sort,
    rows: (if report == ctMissing and not tab.allRows: crMissing else: crAll),
    component: (if report == ctQuality: tab.component - 1 else: -1))

func columns(side: CountSide; report: CountReport): seq[string] =
  if side == cnSources: result = @["Time (UTC)", "Status", "Source line", "Source point"]
  else: result = @["Receiver line", "Receiver point"]
  case report
  of ctMissing:
    result.add ["Planned", "Expected", "Loaded", "Missing"]
  of ctQuality:
    result.add ["Traces", "Unusable"]
    result.add FaultNames
    result.add ["RMS sum", "RMS count", "Mean RMS", "RMS error", "SNR sum",
      "Measured units", "Mean SNR (dB)", "SNR error"]

proc cells(r: CountRow; side: CountSide; report: CountReport): seq[string] =
  if side == cnSources:
    result = @[timeCell(r.time), r.status]
  result.add [stationCell(r.line), stationCell(r.point)]
  case report
  of ctMissing:
    result.add [countCell(r.planned, r.errorPlanned), countCell(r.expected, r.errorExpected),
      countCell(r.loaded, r.errorLoaded), missingCell(r)]
  of ctQuality:
    result.add [countCell(r.traces, r.errorTraces), countCell(r.unusable, r.errorUnusable)]
    for f in CountFault: result.add countCell(r.faults[f], r.errorFaults[f])
    result.add [(if r.rmsSum.isSome: $r.rmsSum.get else: "-"),
      countCell(r.rmsCount, r.errorRmsCount), meanCell(r), meanErrorCell(r), snrSumCell(r),
      countCell(r.snrCount, r.errorSnrCount), meanSnrCell(r), meanSnrErrorCell(r)]

proc drawTable(rows: openArray[CountRow]; side: CountSide; report: CountReport;
    marks: var Marks; prefix: string) =
  let names = columns(side, report)
  if not igBeginTable("##counts", names.len.cint, tableFlags, ImVec2_c(x: 0, y: 0), 0): return
  for i, name in names:
    let w = igCalcTextSize(name.cstring, nil, false, -1).x + igGetFontSize() * 1.5
    igTableSetupColumn(name.cstring, ImGui_TableColumnFlags_WidthFixed.cint,
      (if i == 0 and side == cnSources: max(w, igGetFontSize() * 11) else: w), ImGuiID(i + 1))
  igTableSetupScrollFreeze(1, 1)
  igTableHeadersRow()
  let clipper = ImGuiListClipper_ImGuiListClipper()
  ImGuiListClipper_Begin(clipper, cint(rows.len), -1)
  while ImGuiListClipper_Step(clipper):
    for i in clipper.DisplayStart ..< clipper.DisplayEnd:
      igTableNextRow(0, 0)
      var line = prefix & ".row"
      for text in cells(rows[int(i)], side, report):
        if igTableNextColumn(): igTextUnformatted(text.cstring, nil)
        tip(CountColumnTip)
        if int(i) < 8: line.add "|" & text
      if int(i) < 8: marks.mark(line)
  ImGuiListClipper_End(clipper)
  ImGuiListClipper_destroy(clipper)
  igEndTable()

proc drawDatabase*(tab: var DatabaseTab; st: var AppState; report: CountReport;
    marks: var Marks; prefix, exportLabel: string; canExport = true): Option[DatabaseExport] =
  ## The tab's contents, marked under `prefix`; what to export when its button was clicked.
  ## Disables the export button while the caller has an export in progress.
  result = none(DatabaseExport)
  if radio(ReceiverSide, "dbreceivers", tab.side == cnReceivers, marks, prefix & ".receivers"):
    tab.side = cnReceivers
  tip(if report == ctQuality: qoDbSide.qualityTip else: moDbSide.missingTip)
  igSameLine(0, -1)
  if radio(ShotSide, "dbshots", tab.side == cnSources, marks, prefix & ".shots"):
    tab.side = cnSources
  tip(if report == ctQuality: qoDbSide.qualityTip else: moDbSide.missingTip)
  case report
  of ctMissing:
    igSameLine(0, -1)
    discard igCheckbox((AllRowsBox & "##dbrows").cstring, addr tab.allRows)
    marks.mark(prefix & ".allrows")
    tip(AllRowsTip)
  of ctQuality:
    igTextUnformatted(ComponentLabel.cstring, nil)
    for i, name in ComponentNames:
      igSameLine(0, -1)
      if radio(name, "dbpart", tab.component == i, marks, prefix & ".component " & name):
        tab.component = i
      tip(qoDbComponent.qualityTip)
  igTextUnformatted(SortLabel.cstring, nil)
  let sorts = if report == ctMissing: {byStation, byMissing}
    else: {byStation, byFaults, byUnusable}
  for sort in sorts:
    igSameLine(0, -1)
    if radio(SortNames[sort], "dbsort", tab.sort == sort, marks,
        prefix & ".sort " & SortNames[sort]):
      tab.sort = sort
    tip(if report == ctQuality: qoDbSort.qualityTip else: moDbSort.missingTip)

  let ask = tab.askOf(report)
  if not st.refreshCountTab(report, ask):
    say(NoRecordsDb, marks, prefix & ".message " & NoRecordsDb)
    return
  template view: untyped = st.jobCounts.tabs[report]
  if view.why.len > 0:
    say(view.why, marks, prefix & ".message " & view.why)
    return
  if not view.have:
    say(ReadingCounts, marks, prefix & ".reading")
    return
  if view.page.state == cpEmpty:
    say(NoJobCounts, marks, prefix & ".message " & NoJobCounts)
    return
  let totals = view.totals
  if totals.isSome:
    let line = if report == ctMissing: missingTotalsLine(tab.side, totals.get)
      else: qualityTotalsLine(tab.side, totals.get)
    say(line, marks, prefix & ".totals " & line)
  igBeginDisabled(not canExport)
  if igButton(exportLabel.cstring, ImVec2_c(x: 0, y: 0)):
    var head = "# job counts, " & $ask.side & ", " &
      (if ask.rows == crAll: "all rows" else: "rows with missing") & "\n"
    if report == ctQuality:
      head.add "# component: " & ComponentNames[tab.component] & "\n"
    result = some(DatabaseExport(ask: ask, dbPath: st.recordsFile, head: head))
  marks.mark(prefix & ".export")
  igEndDisabled()
  tip(if not canExport: ExportBusyTip elif report == ctQuality: CountsExportTip
    else: moDbExport.missingTip, addr marks, prefix & ".export")
  igSameLine(0, -1)
  let (number, shown) = (view.pageNumber, view.page.rows.len)
  var turn = 0
  igBeginDisabled(number == 0)
  if igButton(PreviousPage.cstring, ImVec2_c(x: 0, y: 0)): turn = -1
  marks.mark(prefix & ".previous")
  igEndDisabled()
  if report == ctQuality:
    let why = qoDbPrevious.qualityPageWhy(view)
    tip(if why.len > 0: why else: qoDbPrevious.qualityTip)
  else:
    let why = moDbPrevious.missingDbWhy(view)
    tip(if why.len > 0: why else: moDbPrevious.missingTip)
  igSameLine(0, -1)
  igBeginDisabled(view.page.next.isNone)
  if igButton(NextPage.cstring, ImVec2_c(x: 0, y: 0)): turn = 1
  marks.mark(prefix & ".next")
  igEndDisabled()
  if report == ctQuality:
    let why = qoDbNext.qualityPageWhy(view)
    tip(if why.len > 0: why else: qoDbNext.qualityTip)
  else:
    let why = moDbNext.missingDbWhy(view)
    tip(if why.len > 0: why else: moDbNext.missingTip)
  if shown == 0:
    let none = if ask.rows == crMissing: NoMissingRows else: NoCountRows
    say(none, marks, prefix & ".message " & none)
  else:
    igSameLine(0, -1)
    let line = pageLine(number, CountPageRows, shown)
    igTextUnformatted(line.cstring, nil)
    marks.mark(prefix & ".page " & line)
    drawTable(view.page.rows, ask.side, report, marks, prefix)
  if turn != 0: st.turnCountTab(report, turn > 0)
