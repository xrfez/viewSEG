## A large Import survey report draws only the rows in view.
## Seen to fail with the whole table sent to wrapped text: the headless draw
## list reserved more than 1 MiB for 50,000 flagged stations. Submitting
## every row to the child list also exceeded its viewport's row budget.
## Repeating the heading omitted the final station's text at the bottom.
## Bypassing the child visibility check started the clipper when hidden.

import std/[algorithm, importutils, math, monotimes, strutils, times]
import imguin/cimgui
import viewSEG/core/[coordreport, state]
import viewSEG/core/app/joinreports
import viewSEG/ui/imgui/[joindialog, marks]
import viewSEG/view/theme

type ClipperAllocations = object
  alloc: ImGuiMemAllocFunc
  free: ImGuiMemFreeFunc
  userData: pointer
  count: int

# The C getter takes pointers to the callback variables it fills.
proc getAllocatorFunctions(alloc: var ImGuiMemAllocFunc; free: var ImGuiMemFreeFunc;
    userData: var pointer) {.cdecl, importc: "igGetAllocatorFunctions".}

proc countClipperAllocations(size: csize_t; data: pointer): pointer {.cdecl.} =
  let allocations = cast[ptr ClipperAllocations](data)
  if size == sizeof(ImGuiListClipper).csize_t: inc allocations.count
  allocations.alloc(size, allocations.userData)

proc freeAllocation(p, data: pointer) {.cdecl.} =
  let allocations = cast[ptr ClipperAllocations](data)
  allocations.free(p, allocations.userData)

proc checkSubmittedRows(marks: Marks; table: ptr ImGuiWindow; rowHeight: cfloat) =
  const Prefix = "join.report rows "
  var submitted = -1
  for (name, _) in marks:
    if name.startsWith(Prefix): submitted = parseInt(name.substr(Prefix.len))
  let visibleHeight = table.InnerClipRect.Max.y - table.InnerClipRect.Min.y
  # Allow both partially visible rows and one extra clipper row.
  let limit = int(ceil(visibleHeight / rowHeight)) + 3
  doAssert submitted in 1..limit, $submitted & " submitted rows, viewport limit " & $limit

proc drawsText(draw: ptr ImDrawList; text: string): bool =
  # The glyphs' atlas coordinates are independent of their position and colour.
  let reference = igGetForegroundDrawList_ViewportPtr(igGetMainViewport())
  let first = reference.VtxBuffer.Size.int
  ImDrawList_AddText_Vec2(reference, ImVec2_c(x: 20, y: 20), 0xffffffff'u32,
    text.cstring, nil)
  let count = reference.VtxBuffer.Size.int - first
  doAssert count > 0
  let expected = cast[ptr UncheckedArray[ImDrawVert]](reference.VtxBuffer.Data)
  let actual = cast[ptr UncheckedArray[ImDrawVert]](draw.VtxBuffer.Data)
  for i in 0 .. draw.VtxBuffer.Size.int - count:
    var matches = true
    for j in 0 ..< count:
      if actual[i + j].uv != expected[first + j].uv:
        matches = false
        break
    if matches: return true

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
  st.survey.joinReports.publish(JoinReport(session: NoSession, outcome: joJoined, words: words),
    replacesImport = true)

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
  var allocations: ClipperAllocations
  getAllocatorFunctions(allocations.alloc, allocations.free, allocations.userData)
  igSetAllocatorFunctions(countClipperAllocations, freeAllocation, addr allocations)
  defer: igSetAllocatorFunctions(allocations.alloc, allocations.free, allocations.userData)
  igNewFrame()
  marks.setLen 0
  let beforeVisible = allocations.count
  discard ui.drawJoin("Import survey", st, EverforestDark, marks)
  doAssert allocations.count > beforeVisible, "The visible flagged-station table used no clipper"
  let last = "2050/" & $RowCount & " | ballpark | 16.75 | 56.75"
  doAssert drawsText(table.DrawList, last),
    "Final station text was missing at the bottom of the table"
  igRender()
  doAssert table.Scroll.y == table.ScrollMax.y
  checkSubmittedRows(marks, table, rowHeight)

  table.HiddenFramesCanSkipItems = 2
  igNewFrame()
  marks.setLen 0
  let beforeHidden = allocations.count
  discard ui.drawJoin("Import survey", st, EverforestDark, marks)
  igRender()
  doAssert table.SkipItems
  doAssert allocations.count == beforeHidden,
    "The hidden flagged-station table started its clipper"

when isMainModule:
  main()
