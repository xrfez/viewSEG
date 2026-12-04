## A large Import survey report draws only the rows in view.
## Seen to fail with the whole table sent to wrapped text: the headless draw
## list reserved more than 1 MiB for 50,000 flagged stations. Submitting
## every row to the child list also exceeded its viewport's row budget.

import std/[algorithm, importutils, math, monotimes, strutils, times]
import imguin/cimgui
import viewSEG/core/[coordreport, state]
import viewSEG/ui/imgui/[joindialog, marks]
import viewSEG/view/theme

proc checkSubmittedRows(marks: Marks; table: ptr ImGuiWindow; rowHeight: cfloat) =
  const Prefix = "join.report rows "
  var submitted = -1
  for (name, _) in marks:
    if name.startsWith(Prefix): submitted = parseInt(name.substr(Prefix.len))
  let visibleHeight = table.InnerClipRect.Max.y - table.InnerClipRect.Min.y
  # Allow both partially visible rows and one extra clipper row.
  let limit = int(ceil(visibleHeight / rowHeight)) + 3
  doAssert submitted in 1..limit, $submitted & " submitted rows, viewport limit " & $limit

proc main*() =
  const
    RowCount = 50_000
    Samples = 21
    CapacityLimit = 1024 * 1024
  var report: CoordReport
  for i in 1..RowCount:
    report.ballparkStations.add "2050/" & $i
    report.ballparkInput.add FlaggedInput(x: 16.75, y: 56.75)
  report.buildFlaggedStationTable("points.s")
  var words = @["On the map."]
  words.moveFlaggedStationWords(report)
  var st = initAppState()
  defer: st.shutdown()
  privateAccess(AppState)
  st.joinReport = JoinReport(serial: 1, session: NoSession, outcome: joJoined, words: words)

  let ctx = igCreateContext(nil)
  defer: igDestroyContext(ctx)
  let io = igGetIO_Nil()
  io.IniFilename = nil
  io.DisplaySize = ImVec2_c(x: 1280, y: 900)
  io.DeltaTime = 1.0 / 60
  io.BackendFlags = ImGui_BackendFlags_RendererHasTextures.cint
  var ui = JoinUi(shown: true)
  var marks: Marks
  var timings: array[Samples, int64]
  var peakBytes = 0
  var table: ptr ImGuiWindow
  var rowHeight = 0.cfloat
  for frame in -5 ..< Samples:
    igNewFrame()
    marks.setLen 0
    rowHeight = igGetTextLineHeightWithSpacing()
    let start = getMonoTime()
    discard ui.drawJoin("Import survey", st, EverforestDark, marks)
    let elapsed = (getMonoTime() - start).inNanoseconds
    igRender()
    if frame >= 0:
      timings[frame] = elapsed
      let lists = igGetDrawData().CmdLists
      let drawLists = cast[ptr UncheckedArray[ptr ImDrawList]](lists.Data)
      for i in 0 ..< int(lists.Size):
        let list = drawLists[i]
        if "##flagged-stations" in $list.internal_OwnerName:
          table = igFindWindowByName(list.internal_OwnerName)
        let bytes = int(list.VtxBuffer.Capacity) * sizeof(ImDrawVert) +
          int(list.IdxBuffer.Capacity) * sizeof(ImDrawIdx)
        peakBytes = max(peakBytes, bytes)
      doAssert table != nil
      checkSubmittedRows(marks, table, rowHeight)
  timings.sort()
  echo "50,000 rows: ", timings[Samples div 2].float / 1_000_000,
    " ms median, ", peakBytes, " bytes peak vertex and index capacity"
  doAssert peakBytes > 0 and peakBytes < CapacityLimit, $peakBytes
  doAssert table != nil and table.ScrollMax.y > RowCount.cfloat * 10
  table.ScrollTarget.y = table.ScrollMax.y
  table.ScrollTargetCenterRatio.y = 0
  igNewFrame()
  marks.setLen 0
  discard ui.drawJoin("Import survey", st, EverforestDark, marks)
  igRender()
  doAssert table.Scroll.y == table.ScrollMax.y and table.DrawList.VtxBuffer.Size > 500
  checkSubmittedRows(marks, table, rowHeight)

when isMainModule:
  main()
