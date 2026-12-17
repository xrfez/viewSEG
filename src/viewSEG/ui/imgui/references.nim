## Analysis > References: the archive window, Generate a reference, and
## Store as reference (the plot's menu). The windows issue commands; they
## do not read a file.

import std/[math, strutils, tables]
import imguin/cimgui
import ../../core/[explain, references, state, viewport]
import ../../view/[curveplot, theme]
import curveplot as curves, explainmenu, icons, marks, placement, style
import refoutput, refstore
import refarchive, refgenerate
export ReferencesOutput, StoreDialog, openStore, drawStore
export RefSort

type
  ReferencesUi* = object ## The References window's own state between frames.
    archive: ArchiveUi
    askSeen: int         ## the state's `indexAskSerial` already asked about
    overwrite: Command   ## the store or generate "Overwrite index" sends again
    overwriteWhy: string ## why its archive's index cannot be read
    gen: GenerateUi
    fixed: StoreDialog   ## Store this pilot as a fixed reference, from a pilot's window
    viewPlots: Table[int, tuple[time, spec: CurvePlotUi, ys: seq[float32], rev: int]]



func shown*(ui: ReferencesUi): bool {.inline.} =
  ## Whether the archive window is open.
  ui.archive.shown

proc `shown=`*(ui: var ReferencesUi; value: bool) {.inline.} =
  ## Sets whether the archive window is open.
  ui.archive.shown = value

proc open*(ui: var ReferencesUi) {.inline.} =
  ## Opens the archive window and brings it to the front.
  ui.archive.open()

proc placeAgain*(ui: var ReferencesUi) {.inline.} =
  ## Asks the archive window to take its first place again next frame.
  ui.archive.placeAgain()

proc thinPair(xs, ys: seq[float64]): (seq[float64], seq[float64]) =
  ## At most about 4000 points that keep every peak and notch (`extremeBins`).
  if ys.len <= 4000: return (xs, ys)
  let step = (ys.len + 1999) div 2000
  for (lo, hi) in extremeBins(ys, step):
    if lo >= 0:
      result[0].add xs[min(lo, xs.high)]
      result[1].add ys[lo]
      if hi != lo:
        result[0].add xs[min(hi, xs.high)]
        result[1].add ys[hi]

proc pilotLine(w: RefView): string =
  ## What a pilot of the record's window says of where it is from: its length and its start.
  "From " & (if w.record.len > 0: w.record else: "the record on show") & ", " &
    pilotWords(w.pilot.aux, w.pilot.trace) & ", " & msWords(w.pilot.spanMs) & " ms from " &
    msWords(w.pilot.startMs) & " ms" &
    (if w.pilot.phaseDeg == 180: ", 180 deg phase" else: "") & ". Another record has its own."

proc openGenerate*(ui: var ReferencesUi; dtMs: float64) {.inline.} =
  ## Opens the Generate dialog with its settings reset; `dtMs` is the record's
  ## interval (0: none known).
  ui.gen.openGenerate(dtMs)

proc drawRefViews*(ui: var ReferencesUi; st: AppState; t: Theme; scale: float32;
    marks: var Marks): seq[Command] =
  ## Each reference opened with View, in its own dockable window. The file
  ## under QC is not touched.
  var ids: seq[int] = @[]
  for w in st.refViews:
    ids.add w.id
    placeNext(w.id + 8, (640'f32, 720'f32), scale)
    var open = true
    let title = IconReference & "  Reference: " & w.name & "###refview-" & $w.id
    if igBegin(title.cstring, addr open, 0):
      marks.markWindow("reference.view")
      if w.gone:
        igTextWrapped("%s", w.note.cstring)
        marks.mark("reference.view.gone")
      elif w.waiting:
        igTextUnformatted("Reading...", nil)
      elif w.note.len > 0 and w.ys.len == 0:
        if w.pilot.trace > 0:
          igTextWrapped("%s", pilotLine(w).cstring)
          marks.mark("reference.view.record")
        igTextWrapped("%s", w.note.cstring)
        marks.mark("reference.view.note")
      else:
        if w.pilot.trace > 0:
          igTextWrapped("%s", pilotLine(w).cstring)
          marks.mark("reference.view.record")
          if w.pilotTrace >= 0 and igButton("Store this cut as a fixed reference",
              ImVec2_c(x: 0, y: 0)):
            ui.fixed.openStore(w.pilotTrace, w.name & " (" & w.record & ")", w.pilotFrom,
              w.pilotTo, (if w.dtMs > 0: int(round(w.pilotTraceMs / w.dtMs)) else: 0), w.dtMs,
              false, w.pilot.phaseDeg)
          marks.mark("reference.view.fix")
          tip("Saves this record's cut as an ordinary stored waveform, as the " &
            "rule gives it for this record: the recorded trace, reversed when the " &
            "trace is, the cut, and the rule's phase. No filter, nothing of the plot's.")
        if w.pilotNote.len > 0:
          igTextWrapped("%s", ("From the record: " & w.pilotNote).cstring)
          marks.mark("reference.view.recordnote")
        var uis = ui.viewPlots.getOrDefault(w.id)
        let ink = t.roles[rlAccent]
        if uis.rev != w.revision + 1 or uis.ys.len != w.ys.len:
          uis.rev = w.revision + 1
          uis.ys = newSeq[float32](w.ys.len)
          for i, v in w.ys: uis.ys[i] = float32(v)
        let dt = if w.dtMs > 0: w.dtMs else: 1.0
        let env = columnEnvelope(uis.ys, w.fromMs, dt, 1024)
        var time = CurvePlot(xLabel: "Time (ms)", xUnit: "ms", yLabel: "Amplitude",
          xs: env.xs, curves: @[Curve(name: w.name, colour: ink, ys: env.ys)], legend: false,
          roomRight: true)
        if uis.ys.len > 1:
          time.dense = DenseSignal(values: cast[ptr UncheckedArray[float32]](addr uis.ys[0]),
            count: uis.ys.len, x0: w.fromMs, dx: dt)
        let ot = curves.drawCurvePlot(uis.time, "reference.view.time", time, t,
          ImVec2_c(x: -1, y: igGetFontSize() * 12), $w.revision, marks)
        let mark = "reference.view " & $w.id & "."
        marks.markRect(mark & "signal", ot.plotPos,
          ImVec2_c(x: ot.plotPos.x + ot.plotSize.x, y: ot.plotPos.y + ot.plotSize.y))
        explainMenu("reference.view.explain", ot.plotPos, t, marks,
          explain(pkReferenceSignal, refViewFacts(w)))
        let (hx, hy) = thinPair(w.hz, w.amps)
        var spec = CurvePlot(xLabel: "Frequency (Hz)", xUnit: "Hz", yLabel: "Amplitude",
          xs: hx, curves: @[Curve(name: "amplitude", colour: ink, ys: hy)], legend: false,
          roomRight: true)
        if hy.len == 0: spec.note = "No spectrum."
        let os = curves.drawCurvePlot(uis.spec, "reference.view.spectrum", spec, t,
          ImVec2_c(x: -1, y: igGetFontSize() * 12), "s" & $w.revision, marks)
        marks.markRect(mark & "spectrum", os.plotPos,
          ImVec2_c(x: os.plotPos.x + os.plotSize.x, y: os.plotPos.y + os.plotSize.y))
        explainMenu("reference.view.explain 2", os.plotPos, t, marks,
          explain(pkReferenceSpectrum, refViewFacts(w)))
        ui.viewPlots[w.id] = uis
    igEnd()
    if not open: result.add Command(kind: ckCloseRefView, refWindow: w.id)
  var gone: seq[int] = @[]
  for id in ui.viewPlots.keys:
    if id notin ids: gone.add id
  for id in gone: ui.viewPlots.del id

func generateExplain*(ui: ReferencesUi): GenerateExplain {.inline.} =
  ## The Generate dialog's preview explanations from the last frame.
  ui.gen.generateExplain()

proc drawOverwrite(ui: var ReferencesUi; st: AppState; marks: var Marks): seq[Command] =
  ## Asks, when a store or generate from a window met an archive index that
  ## cannot be read or is damaged, whether to overwrite it. "Overwrite index"
  ## sends that command again, overwriting; Cancel changes nothing.
  const id = "Reference index###reference-index-overwrite"
  if st.indexAskSerial != ui.askSeen:
    ui.askSeen = st.indexAskSerial
    ui.overwrite = st.indexAsked
    ui.overwriteWhy = st.indexAskReason
    igOpenPopup_Str(id.cstring, 0)
  centreModal(id)
  igSetNextWindowSizeConstraints(ImVec2_c(x: igGetFontSize() * 30, y: 0),
    ImVec2_c(x: igGetFontSize() * 40, y: 4000), nil, nil)
  if not igBeginPopupModal(id.cstring, nil, ImGui_WindowFlags_AlwaysAutoResize.cint): return
  marks.markWindow("references.overwrite")
  let name = if ui.overwrite.kind == ckStoreReference: ui.overwrite.refStore.name.strip
             else: ui.overwrite.refGenerate.name.strip
  igTextWrapped("%s", "The reference archive's index cannot be read:".cstring)
  igTextWrapped("%s", ui.overwriteWhy.cstring)
  igTextWrapped("%s", ("Overwrite index starts a new index holding \"" & name &
    "\" alone. The references the old index listed leave the archive; their files " &
    "stay in the folder, and the old index is kept as index.nif.damaged.").cstring)
  if igButton("Overwrite index", ImVec2_c(x: 0, y: 0)):
    var again = ui.overwrite
    again.overwriteIndex = true
    result.add again
    igCloseCurrentPopup()
  marks.mark("references.overwrite.overwrite")
  igSameLine(0, -1)
  if igButton("Cancel", ImVec2_c(x: 0, y: 0)): igCloseCurrentPopup()
  marks.mark("references.overwrite.cancel")
  igEndPopup()

proc drawReferences*(ui: var ReferencesUi; title: string; st: AppState; t: Theme;
    marks: var Marks): ReferencesOutput =
  ## The archive window, the Generate dialog, and the question a broken archive
  ## index asks.
  result = ui.archive.drawArchive(title, st, t, marks)
  let gen = ui.gen.drawGenerate(st, t, marks)
  result.commands.add gen.commands
  result.commands.add drawStore(ui.fixed, st, t, marks)
  result.commands.add ui.drawOverwrite(st, marks)
