## Store as reference: the dialog the plot's menu opens.

import std/[math, strutils]
import imguin/cimgui
import ../../core/[refdocs, references, state]
import ../../view/theme
import marks, style
import refoutput

type
  StoreDialog* = object
    ask: bool
    wasOpen: bool
    trace: int
    name: string
    fromMs, toMs: float64
    samples: int    ## the whole trace's sample count
    dtMs: float64   ## and its interval
    sweep: bool
    phase: float64  ## 0 or 180 degrees
    clamped: string ## said when a typed "To" was brought back to the last sample
    message: string

proc openStore*(d: var StoreDialog; trace: int; name: string; fromMs, toMs: float64;
    samples: int; dtMs: float64; sweep: bool; phaseDeg = 0.0) =
  ## Asks for the dialog on trace `trace` of `samples` samples `dtMs` apart: the window is
  ## `fromMs` .. `toMs`, the times of the first and last sample taken.
  d.ask = true
  d.trace = trace
  setBuf(d.name, name)
  (d.fromMs, d.toMs, d.samples, d.dtMs, d.sweep) = (fromMs, toMs, samples, dtMs, sweep)
  d.phase = phaseDeg
  d.message = ""
  d.clamped = ""

proc drawStore*(d: var StoreDialog; st: AppState; t: Theme; marks: var Marks): seq[Command] =
  const id = "Store as reference###store-reference"
  if d.ask:
    igOpenPopup_Str(id.cstring, 0)
    d.ask = false
  let vp = igGetMainViewport() # centred on the main window, as it opens, never above it
  igSetNextWindowPos(ImVec2_c(x: vp.WorkPos.x + vp.WorkSize.x / 2,
    y: vp.WorkPos.y + vp.WorkSize.y / 2), ImGui_Cond_Appearing.cint, ImVec2_c(x: 0.5, y: 0.5))
  let open = igBeginPopupModal(id.cstring, nil, ImGui_WindowFlags_AlwaysAutoResize.cint)
  if d.wasOpen and not open:
    # The modal had the keys. Give them back to the plot, which this is drawn from.
    igSetWindowFocus_Nil()
  d.wasOpen = open
  if not open: return
  marks.markWindow("store")
  var applied = "stored as recorded"
  let ti = st.findTrace(d.trace)
  if ti >= 0:
    let s = st.sessions[ti]
    let local = d.trace - s.base
    let edits = st.traceEdits(d.trace) # (the file's own and a project rule's)
    if teReversed in edits: applied = "stored reversed (this trace is reversed)"
    if teKilled in edits:
      applied = "this trace is killed: it cannot be stored"
  igTextWrapped("%s", ("The trace is " & applied &
      ". No filter, reverse-all or gain is applied.").cstring)
  marks.mark("store.raw")
  marks.mark("store.applied:" & applied)
  igTextUnformatted(ReferenceWords[roStoreName].label.cstring, nil)
  igSameLine(igGetFontSize() * 8, -1)
  igSetNextItemWidth(igGetFontSize() * 22)
  if d.name.len < 160: setBuf(d.name, "")
  discard igInputText("##store.name", cast[cstring](addr d.name[0]), csize_t(d.name.len),
    0, nil, nil)
  marks.mark("store.name")
  tip(ReferenceWords[roStoreName].explain)
  igTextUnformatted(ReferenceWords[roPhase].label.cstring, nil)
  igSameLine(igGetFontSize() * 8, -1)
  igSetNextItemWidth(igGetFontSize() * 14)
  let phaseText = if d.phase == 180: "180 degrees (reversed)" else: "0 degrees"
  if igBeginCombo("##store.phase", phaseText.cstring, 0):
    for (deg, label) in [(0.0, "0 degrees"), (180.0, "180 degrees (reversed)")]:
      if igSelectable_Bool(label.cstring, deg == d.phase, 0, ImVec2_c(x: 0, y: 0)):
        d.phase = deg
      marks.mark("store.deg " & $int(deg))
    igEndCombo()
  marks.mark("store.phase")
  tip(ReferenceWords[roPhase].explain)
  igTextUnformatted(ReferenceWords[roFrom].label.cstring, nil)
  igSameLine(igGetFontSize() * 8, -1)
  discard igInputDouble("##store.from", addr d.fromMs, 0, 0, "%.9g", 0)
  marks.mark("store.from")
  tip(ReferenceWords[roFrom].explain)
  igTextUnformatted(ReferenceWords[roTo].label.cstring, nil)
  igSameLine(igGetFontSize() * 8, -1)
  let lastMs = if d.samples > 0 and d.dtMs > 0: float64(d.samples - 1) * d.dtMs else: Inf
  if igInputDouble("##store.to", addr d.toMs, 0, 0, "%.9g", 0):
    let (to, clamped) = clampedTo(d.toMs, lastMs, d.dtMs)
    d.toMs = to
    d.clamped = if clamped: "The trace's last sample is at " & msWords(lastMs) &
      " ms: To is brought back to it." else: ""
  marks.mark("store.to")
  tip(ReferenceWords[roTo].explain)
  if d.samples > 0 and d.dtMs > 0:
    let r = cutRange(d.samples, d.dtMs * 1000, d.fromMs, d.toMs)
    let taken = max(r.b - r.a + 1, 0)
    let words = if taken > 0: "Takes " & rangeWords(float64(r.a) * d.dtMs, float64(r.b) * d.dtMs,
                  taken, d.dtMs)
                else: "The window holds no sample"
    igTextWrapped("%s", words.cstring)
    marks.mark("store.taken:" & words)
  if d.clamped.len > 0:
    igTextWrapped("%s", d.clamped.cstring)
    marks.mark("store.clamped:" & d.clamped)
  let length = "The whole trace: " & lengthWords(d.samples, d.dtMs) &
    (if d.sweep: " (To is the last sample of the sweep, whose length the file's headers give; " &
      "the rest is listen time)"
      else: " (usually cut to the sweep length; the rest is listen time)")
  igTextWrapped("%s", length.cstring)
  marks.mark("store.length")
  if d.message.len > 0:
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
    igTextWrapped("%s", d.message.cstring)
    igPopStyleColor(1)
    marks.mark("store.message")
  let name = bufText(d.name).strip
  if igButton(ReferenceWords[roStore].label.cstring, ImVec2_c(x: 0, y: 0)):
    let problem = if st.referencesLoaded: st.references.nameProblem(name) else: ""
    if name.len == 0 or problem.len > 0:
      d.message = if name.len == 0: "a reference needs a name" else: problem
    else:
      result.add Command(kind: ckStoreReference, refStore: StoredReference(name: name,
        trace: d.trace, fromMs: d.fromMs, toMs: d.toMs, phaseDeg: d.phase))
      igCloseCurrentPopup()
  marks.mark("store.ok")
  tip(ReferenceWords[roStore].explain)
  igSameLine(0, -1)
  if igButton(ReferenceWords[roStoreCancel].label.cstring, ImVec2_c(x: 0,
      y: 0)): igCloseCurrentPopup()
  marks.mark("store.cancel")
  tip(ReferenceWords[roStoreCancel].explain)
  igEndPopup()
