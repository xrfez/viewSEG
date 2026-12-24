## The display header over a trace panel: rows of header values (receiver
## line and point by default) labelling the traces, thinned so labels never
## overlap.
##
## Labels go on positions that are multiples of a step: the panel's stride
## times 1, 2 or 5 × 10^k, the smallest that leaves room for the widest
## label. Steps of that kind keep labels on round positions, and since they
## are multiples of the stride, a zoomed-out tile has a value for each.

import std/[math, tables]
from parseSEG import TraceCodeRev, index, isSeismic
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

proc headerLabel*(f: HeaderRef; v: float64; channelSet: string; rev: TraceCodeRev): string =
  ## What the header shows for value `v` of field `f`: `headerText`, except
  ## for the channel set (`channelSet`, its number and type in words, when the
  ## tile has it), the trace ID code (in the words of the revision `rev` it is
  ## numbered in: the trace's `traceCodeRev`) and the start time
  ## (UTC microseconds as a UTC date and time to the microsecond, as the shot log
  ## shows a time). A vendor field is shown as a number, unknown ("") when absent.
  case f.field
  of hfChannelSet: (if channelSet.len > 0: headerName(channelSet) else: headerText(v))
  of hfTraceId:
    (if v.isNaN: "" elif channelSet.len > 0: headerName(channelSet) # (a signature file's own names)
      else: traceIdText(int(v), rev))
  of hfStartTime: (if v.isNaN or abs(v) > 1e17: "" else: utcMicrosText(int64(v)))
  else: headerText(v)

proc headerLabel*(t: Tile; line, row: int): string =
  ## What line `line` of the display header says for row `row` of tile `t`, its trace ID
  ## code in the words of the trace's own file's revision.
  headerLabel(t.fields[line], t.header[line][row], (if row < t.sets.len: t.sets[row] else: ""),
    if row < t.keys.len: t.keys[row].traceCodeRev else: tcrCaller)

type
  AuxPlotMark* = enum
    ## The source of a trace's effective correlation mark.
    apmNone, apmFile, apmProject

  InForce* = object
    ## What decides whether an auxiliary position is correlated.
    marked*: bool ## whether the position is marked for correlation
    ms*: float64  ## the mark's shift in milliseconds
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

type AuxPlotCache* = object
  ## Effective correlation badges for the raw record shown by a Seismic panel.
  source: SessionId
  traces: Slice[int]
  keysRevision, editsRevision: int
  file, project: seq[AuxMarkEntry]
  marks: Table[int, AuxPlotMark]

func recordMarks(raw: Session; traces: Slice[int]; file, project: openArray[AuxMarkEntry]):
    Table[int, AuxPlotMark] =
  var wanted: Table[int, AuxPlotMark]
  for e in project: wanted[e.position] = apmProject
  for e in file:
    if e.marked: wanted[e.position] = apmFile
    else: wanted.del(e.position)
  if wanted.len == 0: return
  var position = 0
  for trace in traces:
    if not isSeismic(raw.file.index, trace):
      inc position
      let mark = wanted.getOrDefault(position)
      if mark != apmNone: result[trace] = mark

proc refreshAuxPlotMarks*(cache: var AuxPlotCache; st: AppState; source, gather: int) =
  ## Refreshes the badges for the displayed gather. The raw file supplies the
  ## auxiliary classification even when a sorted, filtered or correlated plot is shown.
  ## Source -1 represents an empty plot. Stable frames borrow the cached badges.
  let raw = st.rawPlotSource(source)
  if raw.isNil or gather notin 0 ..< raw.gathers.len:
    cache = AuxPlotCache()
    return
  let sourceChanged = cache.source != raw.id
  let revision = st.editsRevision
  var fileChanged = false
  if sourceChanged or cache.editsRevision != revision:
    let file = st.editsAt(raw.path).auxMarks
    fileChanged = cache.file != file
    cache.file = file
    cache.editsRevision = revision
  let traces = raw.gathers[gather].traces
  template project: untyped = st.projectAuxMarks
  if sourceChanged or cache.traces != traces or cache.keysRevision != raw.keysRevision or
      fileChanged or cache.project != project:
    cache.source = raw.id
    cache.traces = traces
    cache.keysRevision = raw.keysRevision
    cache.project = project
    cache.marks = recordMarks(raw, traces, cache.file, cache.project)

func auxPlotMarks*(cache: AuxPlotCache): lent Table[int, AuxPlotMark] {.inline.} =
  ## The current record's effective correlation marks keyed by file trace index.
  cache.marks

func hasAuxPlotMarks*(cache: AuxPlotCache; tiles: openArray[Tile]): bool =
  ## Whether the tiles display any of the cached badges.
  if cache.marks.len > 0:
    for tile in tiles:
      for trace in tile.traces:
        if trace in cache.marks: return true
