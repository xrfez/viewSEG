## A plot's choice to restore the low frequencies its geophones lost, as the plot window
## shows it: the group "Geophone" of the filters' drop-down, and what the strip says of the
## choice.
##
## What is counted over the traces shown is kept in a `LowEndView` and made again only when
## what it is made of changes (`refresh`): a frame where nothing changed walks no trace.

import imguin/cimgui
import ../../core/[geophonefix, seismicdocs, state]
import ../../view/theme
import marks, style

type
  LowEndKey = object
    panel: PanelId
    shownGen: uint64
    shown: int
    file: SessionId
    run: GeophoneRun

  LowEndView* = object
    ## What one plot window knows of its choice between frames.
    key: LowEndKey
    tally: GeophoneTally
    walks: int ## the times the traces shown were tallied
    why: string
    label: string
    lines: seq[string]

func why*(v: LowEndView): lent string {.inline.} =
  ## Why the choice cannot run on the traces shown, as of the last `refresh`; "" when it can.
  v.why

func label*(v: LowEndView): lent string {.inline.} =
  ## The restoration in the filters' words (`lowEndLabel`); "" while it restores nothing.
  v.label

func restores*(v: LowEndView): bool {.inline.} =
  ## Whether the choice, on and not shown raw, would restore a trace shown.
  v.key.run.runs and v.tally.counts[gfRestored] > 0

func startText*(v: LowEndView): string =
  ## What the strip says beside Raw while the choice restores traces: "Low end from 2 Hz".
  "Low end from " & frequencyText(v.key.run.lowestHz) & " Hz"

proc refresh*(v: var LowEndView; st: AppState; p: Panel) =
  ## Brings `v` up to date with `p`: the choice, the constants, the reference and the traces
  ## shown. The traces are walked again only when one of those changed.
  var key = LowEndKey(panel: p.id, shownGen: p.shownGen, shown: p.shown.len,
    run: st.geophoneRun(p))
  if p.layers.len > 0: key.file = p.layers[0].source.file
  # nothing tallied of traces shown: their keys were not held yet (no walk then)
  if key != v.key or (p.shown.len > 0 and v.tally.counts == default(GeophoneCounts)):
    if key != v.key: inc v.walks
    v.key = key
    v.tally = st.geophoneTally(p, key.run)
    v.why = key.run.why(v.tally)
    v.label = if v.why.len == 0 and v.tally.restored != {}: key.run.lowEndLabel(v.tally) else: ""
    v.lines = key.run.liftLines(v.tally)

proc wrapped(text: string; width: float32; dim = true) =
  igPushTextWrapPos(igGetCursorPosX() + width)
  if dim: igTextDisabled("%s", text.cstring)
  else: igTextUnformatted(text.cstring, nil)
  igPopTextWrapPos()

proc drawReason(v: LowEndView; t: Theme; width: float32; marks: var Marks;
    askSensors: var bool) =
  let asks = v.key.run.sensorsHelp(v.tally)
  igPushTextWrapPos(igGetCursorPosX() + width)
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
  igTextUnformatted(v.why.cstring, nil)
  igPopStyleColor(1)
  igPopTextWrapPos()
  marks.mark("plot.filters lowend why")
  marks.mark("plot.filters lowend why " & v.why)
  if asks:
    if igIsItemHovered(0): igSetMouseCursor(ImGui_MouseCursor_Hand.cint)
    if igIsItemClicked(ImGui_MouseButton_Left.cint):
      askSensors = true
      igCloseCurrentPopup()

proc drawTail*(v: LowEndView; t: Theme; width: float32; correlated: bool; on: bool;
    marks: var Marks; askSensors: var bool) =
  ## What stands under the group's boxes: why it cannot run, or what each geophone is raised
  ## by, the traces left as recorded and, while it is on, what is approximate on a
  ## correlated record.
  if v.why.len > 0:
    v.drawReason(t, width, marks, askSensors)
  else:
    for i, line in v.lines:
      wrapped(line, width, dim = false)
      marks.mark("plot.filters lowend line " & $i)
      marks.mark("plot.filters lowend says " & line)
    let left = v.tally.leftWords
    if left.len > 0:
      wrapped(left, width)
      marks.mark("plot.filters lowend left " & left)
    if on and v.restores:
      wrapped(v.key.run.firstMomentsNote(correlated), width)
      marks.mark("plot.filters lowend note")
  marks.mark("plot.filters lowend walks " & $v.walks)

func shownLowestHz*(v: LowEndView; typed: float64): float64 {.inline.} =
  ## What the "from" box holds: the typed frequency, else the reference's (0: none).
  if typed > 0: typed else: v.key.run.lowestHz

func fromReference*(v: LowEndView): bool {.inline.} =
  ## Whether the frequency restored from is the reference's.
  v.key.run.fromReference
