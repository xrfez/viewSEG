## The display header over a trace panel: rows of header values (receiver
## line and point by default) labelling the traces, thinned so labels never
## overlap.
##
## Labels go on positions that are multiples of a step: the panel's stride
## times 1, 2 or 5 × 10^k, the smallest that leaves room for the widest
## label. Steps of that kind keep labels on round positions, and since they
## are multiples of the stride, a zoomed-out tile has a value for each.

import std/[math, tables]
import ../core/state
from ../core/readout import numberText
from shotlogwords import utcMicrosText
from ../core/panels import HeaderField, HeaderRef, hfChannelSet, hfStartTime, hfTraceId
from ../core/traceids import traceIdText
from ../core/sigtypes import headerName

func headerStep*(stride: int; pixelsPerPosition, labelPixels: float64): int =
  ## The step between labelled positions: `stride` times the smallest of 1,
  ## 2, 5, 10, 20, 50 ... that keeps labels `labelPixels` apart when
  ## positions are `pixelsPerPosition` apart.
  let s = max(stride, 1)
  if not (pixelsPerPosition > 0) or not (labelPixels > 0): return s
  var m = 1
  while float64(s * m) * pixelsPerPosition < labelPixels and m < high(int) div 10:
    let d = m div (10 ^ (int(log10(float64(m)))))
    m = if d == 1: m * 2 elif d == 2: m div 2 * 5 else: m * 2
  s * m

iterator labelled*(visible: Slice[int]; step: int): int =
  ## The positions of `visible` that get a label: the multiples of `step`.
  if step > 0 and visible.len > 0:
    var p = (visible.a + step - 1) div step * step
    while p <= visible.b:
      yield p
      p += step

func headerText*(v: float64): string =
  ## A header value as the header shows it: whole numbers without decimals,
  ## others with up to two; "" when unknown (as the status bar shows them).
  numberText(v)

proc headerLabel*(f: HeaderRef; v: float64; channelSet: string): string =
  ## What the header shows for value `v` of field `f`: `headerText`, except
  ## for the channel set (`channelSet`, its number and type in words, when the
  ## tile has it), the trace ID code (the code in words) and the start time
  ## (UTC microseconds as a UTC date and time to the microsecond, as the shot log
  ## shows a time). A vendor field is shown as a number, unknown ("") when absent.
  case f.field
  of hfChannelSet: (if channelSet.len > 0: headerName(channelSet) else: headerText(v))
  of hfTraceId:
    (if v.isNaN: "" elif channelSet.len > 0: headerName(channelSet) # (a signature file's own names)
      else: traceIdText(int(v)))
  of hfStartTime: (if v.isNaN or abs(v) > 1e17: "" else: utcMicrosText(int64(v)))
  else: headerText(v)

type
  AuxPlotMark* = enum
    ## The source of a trace's effective correlation mark.
    apmNone, apmFile, apmProject

  InForce* = object
    ## What decides whether an auxiliary position is correlated.
    marked*: bool
    ms*: float64
    byFile*: bool ## the file's entry decides (marked or not)

func inForce*(file, project: openArray[AuxMarkEntry]; position: int): InForce =
  ## The entry in force for `position`: the file's, else the project's, else none.
  for e in file:
    if e.position == position: return InForce(marked: e.marked, ms: e.ms, byFile: true)
  for e in project:
    if e.position == position and e.marked: return InForce(marked: true, ms: e.ms)

func rawPlotSource(st: AppState; source: int): Session =
  if source >= 0:
    let shown = st.sessions[source]
    if not shown.derived: return shown
    for raw in st.sessions:
      if raw.path == shown.origin: return raw

func auxPlotMarks*(st: AppState; source: int; tiles: openArray[Tile]): Table[int, AuxPlotMark] =
  ## Effective correlation marks keyed by the tile rows' file trace indices.
  ## A source of -1 means no file. Trace positions count in record order even if the
  ## plot is sorted, filtered or correlated. The raw file supplies the auxiliary
  ## classification and file marks.
  let raw = st.rawPlotSource(source)
  if raw.isNil: return
  let fileMarks = st.editsAt(raw.path).auxMarks
  let projectMarks = st.projectAuxMarks
  if fileMarks.len == 0 and projectMarks.len == 0: return
  for tile in tiles:
    for trace in tile.traces:
      let position = st.auxPositionOf(raw.base + trace)
      if position > 0:
        let mark = inForce(fileMarks, projectMarks, position)
        if mark.marked:
          result[trace] = if mark.byFile: apmFile else: apmProject
