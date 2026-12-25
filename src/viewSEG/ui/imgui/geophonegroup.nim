## A plot's choice to restore the low frequencies its geophones lost, as the plot window
## shows it: the group "Geophone" of the filters' drop-down, and what the strip says of the
## choice.
##
## What is counted over the traces shown is kept in a `LowEndView` and made again only when
## what it is made of changes (`refresh`): a frame where nothing changed walks no trace.
##
## While the panel waits for its reader (the next record, a new order) nothing is known of the
## traces: the view keeps what it said for the same file and choice. For another file or
## choice it is `silent`, and the strip keeps the room of the words it had (`roomText`).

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
    walks: int    ## the times the traces shown were tallied
    why: string
    label: string
    lines: seq[string]
    strip: string ## what the strip said of the traces known last; "" for nothing

func why*(v: LowEndView): lent string {.inline.} =
  ## Why the choice cannot run on the traces shown, as of the last `refresh`; "" when it can.
  v.why

func label*(v: LowEndView): lent string {.inline.} =
  ## The restoration in the filters' words (`lowEndLabel`); "" while it restores nothing.
  v.label

func silent*(v: LowEndView): bool {.inline.} =
  ## Whether nothing is known yet of the traces and nothing was said before that still holds:
  ## `why` and `label` are "" then, and mean neither that it runs nor that it cannot.
  v.key.run.waits

func restores*(v: LowEndView): bool {.inline.} =
  ## Whether the choice, on and not shown raw, would restore a trace shown.
  v.key.run.runs and v.tally.counts[gfRestored] > 0

func stripText*(v: LowEndView): string {.inline.} =
  ## What the strip says beside Raw: "Low end from 2 Hz" while the choice, on, would restore
  ## traces shown; else "".
  if v.silent: "" else: v.strip

func roomText*(v: LowEndView): string {.inline.} =
  ## While `silent`, the words the strip had, whose room it keeps; else "".
  if v.silent: v.strip else: ""

proc refresh*(v: var LowEndView; st: AppState; p: Panel) =
  ## Brings `v` up to date with `p`: the choice, the constants, the reference and the traces
  ## shown. The traces are walked again only when one of those changed. While they are not
  ## known, `v` stays as it is for the same file and choice, and is `silent` for another.
  var key = LowEndKey(panel: p.id, shownGen: p.shownGen, shown: p.shown.len,
    run: st.geophoneRun(p))
  if p.layers.len > 0: key.file = p.layers[0].source.file
  if key.run.waits:
    if key.file != v.key.file or not key.run.sameChoice(v.key.run):
      v.key = key
      v.tally = GeophoneTally()
      v.why = ""
      v.label = ""
      v.lines = @[]
  # nothing tallied of traces shown: their keys were not held yet (no walk then)
  elif key != v.key or (p.shown.len > 0 and v.tally.counts == default(GeophoneCounts)):
    if key != v.key: inc v.walks
    v.key = key
    v.tally = st.geophoneTally(p, key.run)
    v.why = key.run.why(v.tally)
    v.label = if v.why.len == 0 and v.tally.restored != {}: key.run.lowEndLabel(v.tally) else: ""
    v.lines = key.run.liftLines(v.tally)
    v.strip = if v.label.len == 0: ""
              else: "Low end from " & frequencyText(key.run.lowestHz) & " Hz"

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
