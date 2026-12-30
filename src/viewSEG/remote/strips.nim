## The `screenshot` tool's `strip`: a picture of the Seismic window's plot cut to
## the strip around the first-break picks, the traces that have a pick and the
## time from the earliest pick less a margin to the latest plus one, so that an
## agent can judge the picks without a picture of the whole window. The frontend
## takes the pixels (`Frontend.shootStrip`: the same read-back as every
## screenshot, the first-break marks drawn in them); `pictureAnswer` scales and
## encodes them as for any other.
##
## Read only: nothing here changes the state.

import std/[algorithm, json, math]
import ../core/[firstbreaks, pickstrip, state]
from ../core/app/pickstate import handPickVisible
import protocol, tools

const
  DefaultStripSide* = 800  ## the longest side of a strip picture, unless asked
  DefaultMarginMs* = 100.0 ## the time shown beyond the earliest and the latest pick
  MaxMarginMs* = 5000.0

proc hasStrip*(arguments: string): bool =
  ## Whether a `screenshot` call asks for a strip.
  var n: JsonNode
  args(arguments, n).len == 0 and n.hasKey("strip")

proc stripShot*(state: AppState; fe: Frontend; arguments: string;
    picture: var Picture): string =
  ## The `screenshot` tool with a `strip`, on the UI thread: "" when `picture` holds what the
  ## frontend took, to be answered with `pictureAnswer`; else the answer (a refusal, or why
  ## there is no picture).
  var n: JsonNode
  let why = args(arguments, n)
  if why.len > 0: return refused([why])
  var problems: seq[string] = @[]
  for key, _ in n.pairs:
    if key notin ["strip", "maxSize"]:
      problems.add "no argument " & escapeJson(key.substr(0, 79)) & " beside strip"
  let side = intArg(n, "maxSize", DefaultStripSide, 64, MaxShotSide, problems)
  let strip = n["strip"]
  var (panel, margin, first, last) = (1, DefaultMarginMs, 0, high(int))
  if strip.kind != JObject: problems.add "strip: an object"
  else:
    for key, v in strip.pairs:
      case key
      of "panel":
        panel = intArg(strip, "panel", 1, 1, int.high, problems)
      of "windowMs":
        if v.kind notin {JInt, JFloat} or v.getFloat < 0 or v.getFloat > MaxMarginMs:
          problems.add "windowMs: from 0 to " & $int(MaxMarginMs)
        else: margin = v.getFloat
      of "traces":
        if v.kind != JArray or v.len != 2 or v[0].kind != JInt or v[1].kind != JInt or
            v[0].num < 0 or v[1].num < v[0].num:
          problems.add "traces: [first, last], survey-wide trace ids, first <= last"
        else: (first, last) = (int(v[0].num), int(min(v[1].num, int64(int.high))))
      else: problems.add "strip: no argument " & escapeJson(key.substr(0, 79))
  if problems.len > 0: return refused(problems)
  let k = state.findPanel(PanelId(panel))
  if k < 0: return textResult("there is no panel " & $panel, isError = true)
  let i = state.shownFile(k)
  if i < 0 or state.panels[k].layers.len == 0:
    return textResult("no record is shown in panel " & $panel &
      ": show a file first (command show file)", isError = true)
  template layer: untyped = state.panels[k].layers[0]
  if not layer.display.firstBreaks:
    return textResult("the first-break overlay is off in panel " & $panel & ": no picks are " &
      "drawn; turn it on (command display, firstBreaks true), call wait, and ask again",
      isError = true)
  if not layer.display.breakShowPicks:
    return textResult("the overlay does not draw the picks (display breakShowPicks is false)",
      isError = true)
  if not state.sessions[i].findsFirstBreaks:
    return textResult("panel " & $panel & " shows a derived file: the overlay draws no picks " &
      "on it", isError = true)
  if state.breaksIndex(k) < 0:
    return textResult("the first breaks of this record are not being made: call wait and " &
      "ask again", isError = true)
  let b = state.shownBreaks(k)
  case b.state
  of bkComputing:
    return textResult("the first breaks are being made: call wait, then ask again",
      isError = true)
  of bkFailed:
    return textResult("the first breaks could not be made: " & b.why, isError = true)
  of bkDone: discard
  let base = state.sessions[i].base
  let edits = state.editsOf(k)
  let killed = state.cachedEffective(k).killed
  let stored {.cursor.} = state.shownPickRows(k)
  let layout = state.panels[k].layout
  var ask = StripAsk(firstPos: high(int), lastPos: -1, loMs: Inf, hiMs: -Inf)
  var picks = 0
  let shown = state.panels[k].shown
  for pos, t in shown:
    let id = base + t
    let pick = b.pickOf(t)
    if id >= first and id <= last and not pick.isNaN and
        (layer.display.breakShowWeak or not b.faintOf(t) or
          handPickVisible(stored, t, edits, killed)):
      # where the plot draws the pick (`view/breakbars`)
      let drawn = pick + b.plotShift(t, layout.t0Ms) +
        displayShiftMs(edits, t, layout.dtMs, killed.binarySearch(t) >= 0)
      ask.firstPos = min(ask.firstPos, pos)
      ask.lastPos = max(ask.lastPos, pos)
      ask.loMs = min(ask.loMs, drawn)
      ask.hiMs = max(ask.hiMs, drawn)
      inc picks
  if picks == 0:
    return textResult("no trace of panel " & $panel & "'s record in the range has a pick made " &
      "by the program to show (the picker found none, or the weak picks are hidden: " &
      "display breakShowWeak)",
      isError = true)
  (ask.loMs, ask.hiMs) = (ask.loMs - margin, ask.hiMs + margin)
  if fe.shootStrip == nil:
    return textResult("there is no window to take a picture of", isError = true)
  var region: PixelRect
  var shot = fe.shootStrip(PanelId(panel), ask, b, region)
  if shot.error.len > 0: return textResult("no picture: " & shot.error, isError = true)
  if shot.width <= 0 or shot.height <= 0 or shot.pixels.len != shot.width * shot.height:
    return textResult("no picture: the frontend gave none", isError = true)
  # the traces the strip holds: the plot's positions firstPos .. lastPos, which a sort or a
  # filter may fill with traces outside the range asked for
  var inside: seq[int] = @[]
  for pos in ask.firstPos .. min(ask.lastPos, shown.high): inside.add base + shown[pos]
  var ids = ""
  for n, id in inside:
    if n < 12: ids.add (if n > 0: " " else: "") & $id
  if inside.len > 12: ids.add " ... (" & $inside.len & " traces)"
  var outside = 0
  for id in inside:
    if id < first or id > last: inc outside
  picture = Picture(shot: move shot, maxSide: side, target: "picks strip of panel " & $panel &
    " (plot time " & $ask.loMs & " to " & $ask.hiMs & " ms; positions " & $ask.firstPos &
    " to " & $ask.lastPos & ", trace ids " & ids &
    (if outside > 0: "; " & $outside & " of them outside the range asked for, the plot's " &
      "order puts them between" else: "") & "; plot image pixels from " & $region.x & "," &
    $region.y & ")")
  ""
