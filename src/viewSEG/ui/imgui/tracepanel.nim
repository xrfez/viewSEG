## The trace panel: the plot window that shows a record, traces across and
## time down, as wiggles (with a positive fill by default) or density (in
## its colour map) on white "paper", with the display header along the top and the
## record flags below the header and the window's controls in a strip above it.
## Turned, time runs from left to right with traces stacked vertically and the
## header and flags in columns beside them (the orientation, a toggle in the strip). Everything
## the window places on the screen, and every gesture, goes through the
## plot's `Turn` (`core/orientation`): the axes and their values, the
## image, the header, the scroll bars, the cursor's line and boxes, a box
## zoom, the trace under the pointer; the mouse and keys act in the
## screen's directions.
##
## The window reads the panel from `core` and issues `Command`s; it never
## changes the state itself. ImPlot only draws the axes: the window handles
## the mouse and keys itself (docs/plot-window.md, "The plot") and moves the
## view with `core/zoom`: wheel zoom about the cursor (Ctrl: up and down
## only, Shift or the sideways wheel: across only), `+` / `-`, Ctrl + arrows
## for one axis, drag to pan (left or middle button), right drag to zoom to a
## box, arrows to pan, Ctrl + 0 to fit, Backspace for back (Alt + arrows
## step through the record's traces), Esc to cancel a drag, and the scroll
## bars (`plotbars`). Narrow views stay inside the record bounds. A few
## traces fit centred with blank space on both sides (`core/zoom`).
## In the wiggle modes no view is zoomed out past one pixel a
## trace (`viewLimits`), so every trace in view is drawn as a wiggle;
## density, which shows a whole large record at once, is drawn only in the
## modes that name it. Each new view goes to `core` (`ckView`), which
## decides what to read; the first view of a gesture is sent with
## `remember`, so back returns to the view before it.
##
## The scale boxes state the view as traces per inch and ms per inch (or per
## cm, or inches per second: `core/scales`), at the pixels per inch of the
## monitor the window is on (96 times its display scale unless it is
## calibrated, in the "more" popover). Typing a value sets the zoom; every
## other zoom updates them.
##
## The image comes from `gpu/plotimage`: the panel's tiles, uploaded once
## each, drawn into an image the size of the plot as density, wiggles or
## wiggles over density, shown with ImPlot's image item. Until a tile for
## the new view arrives, the plot keeps
## drawing the tiles it has, stretched. What lies under the mouse
## (`core/pick`) goes back to the caller for the status bar.
##
## **Highlighting.** The trace under the pointer is the selection's hover
## (`ckHover`), a click selects it (`ckSelect`; Ctrl + click adds it or
## takes it out, Shift + click selects every trace from the one clicked
## last, in the order shown) and Esc clears the selection, all as
## survey-wide trace ids,
## so another view (the map) shows the same traces. The hovered trace is
## drawn in the highlight colour and the selected ones in the selection
## colour, line and fill (under density alone, their columns are tinted):
## a uniform and a small texture of marks per tile, so a hover reads and
## uploads nothing. The traces recorded at the point under the map's pointer
## (`Selection.hoverTraces`) are drawn as the hovered trace is, through a bit
## of the same marks (a byte per trace uploaded when they change). `M` over
## a trace selects its station on the map (the receiver; in a receiver
## gather, the source), as does the plot's menu.
##
## **The cursor's time line** (a toggle in the strip, a setting): a thin
## line from the pointer across to the time axis and the pointer's time at
## the axis, and the display header's values of the trace under the
## pointer, each in a box over its row, drawn over the image each frame, so
## it reads and redraws nothing. The time axis's labels are all as wide as the record's longest
## (`view/timeaxis`), so the plot's left edge stays put as they change.
##
## Nothing about a plot sits in the main toolbar: the display mode and the
## fills, the trace overlap (a box, - and +, greyed in density), the
## gain (`plotgain`: the type and the amount in dB), the scales, zoom, fit,
## back, the record shown (previous, next, and "Go to record" by place or
## FFID; Page Up / Page Down, Home / End and Ctrl + G) and the trace order
## (`plotsort`: the sort buttons and Custom...) are in the strip, which
## wraps in a narrow window; the colours (a swatch for each of the six,
## always shown), the trace overlap again, the display
## header's fields and the scales in its gear popover, the display header's
## fields also in the header's own menu (a right click on it); what the
## popover holds is `plotgear`'s. The plot's
## own menu (right click) holds only functions on the data: the trace
## operations, on the trace under the pointer or the selection, the
## polarity of every trace, and the undo of the file's last edit and the
## clearing of all its edits.
##
## **Trace operations.** Reverse polarity (`R`) and Kill / Restore (`K`)
## act on the trace under the pointer, or on the whole selection when that
## trace is in it (`ckEdit`); Ctrl + Z undoes the file's last edit. The
## edited traces are marked in a row of the display header that is there
## only while the gather has an edit or an auxiliary trace marked for
## correlation (in the file or the project: the badge-only case, "CF" for
## the file's mark, "CP" for the project's): "K" killed, "R" reversed,
## "E" excluded from the plot's filters. A correlation-only CF/CP badge
## keeps the row. A right click on a mark opens a menu for that trace's
## edits (and, zoomed out, for the traces that share its pixel); a right
## click on a correlation-only CF/CP badge opens the header menu; a right
## click elsewhere is the plot's menu or the header's, as before. Killed
## traces are drawn blank, or left out of the plot (the gear popover's
## "Hide killed traces", a setting). New plot > FFT (`F`) opens the
## amplitude spectrum of the same traces (`ckSpectrum`, `spectrumwindow`).

import std/[algorithm, math, options, os, sequtils, sets, strutils, tables]
import imguin/cimgui
from parseSEG import index, TraceKeys, kind
import ../../core/[components, editmarks, explain, geometry, openchoice, state,
  tracerules, wiggle]
import ../../gpu/[plotimage, textures]
import ../../view/[areabands, breakbars, displayheader, editwait, flagrow, maplayers, plotink,
  theme, timeaxis]
from ../../core/app/pickstate import basisOf, emptyMarkRows, firstMark, markWords, staleOf
from ../../core/records/pickstore import PickMark, psUser
from ../../core/optiondocs import FilterOrder, OptionDoc
from ../../core/seismicdocs import seismicDocs
from plotfilters import filterKeys
from plotgain import gainKeys
from windows import awAux, beginClosable
import tracemenus, tracestrip, breakdraw, chrome, dpi, explainmenu, focus, fonts, icons, menus,
  paneloutput, plotbars, plotviews, shortcutkeys, style

export PaperBackground, PaperInk, PanelOutput, templateTip, templateCaption

const
  MinPlotLines = 10.0
    ## the plot's least height, in lines of text: the strip scrolls rather
    ## than take it
  burstSeconds = 0.6 ## wheel turns or key presses closer than this are one gesture
  boxMinPixels = 4'f32 ## a box zoom narrower than this zooms the other axis only

type
  DragKind = enum
    dkNone, dkPan, dkBox, dkPick

  Drag = object
    ## A mouse button held down over the plot.
    kind: DragKind
    button: cint
    press: ImVec2_c ## where it went down, in ImGui's coordinates
    start: Viewport ## the view then
    moved: bool     ## the pointer moved past ImGui's drag threshold
    source: uint64  ## the panel source where the pick began

  Gesture = enum
    gsNone, gsWheel, gsKeyZoom, gsKeyPan, gsPage, gsBarWheel

  ClickKind = enum
    clNone, clClick, clCtrlClick, clShiftClick, clPick

  TracePanelUi* = object
    ## The plot window's own state between frames: its GPU objects, the
    ## view it shows, the gesture in progress and what it drew last.
    renderer: PlotRenderer
    textures: seq[TileTextures] ## the GPU copies of the panel's tiles, in their order
    uploads: int ## tiles uploaded so far (for tests)
    plotted: bool ## the plot was drawn last frame (else nothing, or `instead`)
    instead: string ## what the window said last frame in place of the plot
    marks: int ## bumped whenever a tile's marks of selected traces change
    selected: seq[bool] ## scratch: a tile's selected rows
    markerKey: (int, seq[uint64], int) ## what `markerAt` was found for: revision, tiles, base
    markerAt: seq[int] ## the positions of the selected traces the tiles hold, sorted
    markerStep: int ## the smallest step between those (`closestStep`)
    lastKey: (int, seq[uint64]) ## what `lastAt` was found for: `lastTracesAsked`, tiles
    lastAt: seq[int] ## the positions of the traces selected last the tiles hold, sorted
    lit: seq[bool] ## scratch: a tile's rows the map's pointer lights up
    hovering: bool ## the selection's hover was set by this plot
    gpuError: string ## why it cannot draw; "" when it can
    started: bool
    maxTexture: int ## 0: the GPU's limit (tests set a small one)
    cur: Viewport ## the view the plot shows, with the plot's size last frame
    jumps: int ## the panel's `jumps` last followed
    drawn: Viewport ## the view of the last image
    labelChars: Table[uint64, int] ## per tile: the longest header label
    drag: Drag
    bars: ScrollBars
    gesture: Gesture ## the last wheel or key gesture, and when
    gestureAt: float64
    wanted: Viewport ## a view to give the plot next frame (`show`)
    want: bool
    stripUi: TraceStripUi
    stripHeight: float32 ## the strip's height as drawn last frame, all its lines
    auxMarks: AuxPlotCache
    flags: FlagRow
    flagHistory: Table[int, FlagHistory] ## by session ID, for reserving space across records
    flagKey: tuple[revision: int; source, shown: uint64; enabled: set[MapFilter]]
    editMarks: seq[EditMark] ## the edits row as drawn this frame
    editBand0, editBand1: float32 ## the row across the traces, this frame
    editAxis: ScreenAxis ## the traces' axis, this frame
    menus: TraceMenusUi ## the trace menu, the mark and header menus and what they open
    cursorText: string ## the time the cursor's time line showed last; "" for none
    cursorHeader: seq[string] ## the header values it showed over the rows; none for none
    focus: FocusClicks ## a click selects only in a window that had the focus
    turned: Orientation ## the orientation the plot was drawn in last frame
    textLine: float32 ## the height of a line of text last frame
    headerExtent: float32
      ## how much of the plot's length along time the display header took
      ## last frame (its rows, or its columns when time is across)
    fieldChars: Table[uint64, seq[int]] ## per tile: each header field's longest label
    bandChars: seq[int]
      ## time across: each header column's longest label so far, for the
      ## gather and fields `bandKey` names (they only grow, so the columns
      ## do not jump as the view pans)
    bandKey: (uint64, seq[HeaderRef])

func caption(h: HeaderRef): string =
  ## A header row's name as it stands left of the plot: short, so it fits
  ## beside the time axis; a vendor field's own name.
  case h.field
  of hfComponent: "comp"
  of hfChannel: "chan"
  of hfChannelSet: "set"
  of hfTraceId: "id"
  of hfSrcLine: "S line"
  of hfSrcPoint: "S point"
  of hfCrossline: "xline"
  else: $h

proc startGpu*(tp: var TracePanelUi; getProc: GetProcAddress; maxTexture = 0): string =
  ## Loads the GL functions and makes the density renderer, with the GL
  ## context current. "" when it can draw, else why not (the window then
  ## says so instead of drawing).
  tp.started = true
  tp.maxTexture = maxTexture
  let missing = initGpu(getProc)
  if missing.len > 0:
    tp.gpuError = "OpenGL functions missing: " & missing
    return tp.gpuError
  let (r, err) = newPlotRenderer(maxTexture)
  tp.renderer = r
  tp.gpuError = err
  err

proc stopGpu*(tp: var TracePanelUi) =
  ## Frees the GPU objects, with the GL context still current.
  for tt in tp.textures.mitems: tt.free()
  tp.textures.setLen 0
  if tp.renderer.ready: tp.renderer.free()

proc show*(tp: var TracePanelUi; v: Viewport) =
  ## Gives the plot the limits of `v` next frame, as a pan or zoom by the
  ## user would (its pixel size is the plot's own).
  tp.wanted = v
  tp.want = true

func drawnView*(tp: TracePanelUi): Viewport {.inline.} = tp.drawn
  ## The view of the last plot image (for tests).

func cursorText*(tp: TracePanelUi): lent string {.inline.} = tp.cursorText
  ## The time the cursor's time line showed at the axis last frame; "" when
  ## it was not drawn (for tests).

func cursorHeader*(tp: TracePanelUi): lent seq[string] {.inline.} = tp.cursorHeader
  ## The values the cursor's boxes showed over the display header's rows
  ## last frame, top row first ("" where the trace has none); empty when
  ## they were not drawn (for tests).

func menuTarget*(tp: TracePanelUi): lent string {.inline.} = tp.menus.menuTarget
  ## What the plot's menu said it acts on when it last opened: "Trace 12",
  ## "3 selected traces", "No trace here" (for tests).

func plotShown*(tp: TracePanelUi): bool {.inline.} = tp.plotted
  ## Whether the plot was drawn last frame: else its image is of an earlier
  ## one, not what the window shows (`instead` says what it showed).

func instead*(tp: TracePanelUi): lent string {.inline.} = tp.instead
  ## What the window said last frame in place of the plot; "" when it
  ## showed the start screen or was not on screen.

proc plotImage*(tp: TracePanelUi): (seq[Rgba], int, int) =
  ## The last plot image, row by row from the top, and its size (for tests;
  ## with the GL context current).
  let (w, h) = tp.renderer.imageSize
  (tp.renderer.readImage, w, h)

func imagesDrawn*(tp: TracePanelUi): int {.inline.} = tp.renderer.imagesDrawn
  ## How many plot images were drawn: a frame in which nothing changed draws
  ## none (for tests).

func columnsDrawn*(tp: TracePanelUi): int {.inline.} = tp.renderer.columnsDrawn
  ## How many columns of the plot image the last drawing drew: all, or the
  ## stripes of the traces a hover left and reached (for tests).

func tilesUploaded*(tp: TracePanelUi): int {.inline.} = tp.uploads
  ## How many tiles were uploaded to the GPU: each once (for tests).

func textureLimit*(tp: TracePanelUi): int {.inline.} = tp.renderer.maxSize
  ## The largest texture side the renderer uses.

func sortShown*(tp: TracePanelUi): string {.inline.} = tp.stripUi.sortShown
  ## The sort drop-down's label, as drawn last (for tests).

proc seismicOptions*(tp: TracePanelUi; state: AppState; theme: Theme): seq[OptionDoc] =
  ## The current option rows, including the Seismic window's own inputs.
  var inputs = tp.stripUi.seismicInputs
  tp.menus.traceOptionInputs(inputs)
  let panel = state.findPanel(MainPanel)
  if panel >= 0 and state.panels[panel].layers.len > 0:
    inputs.plotColours = some(customOf(plotInk(theme, state.panels[panel].layers[0].display)))
  seismicDocs(state, inputs)

func scaleTexts*(tp: TracePanelUi): ScaleTexts {.inline.} = tp.stripUi.scaleTexts
  ## What the trace and time scale boxes hold (for tests).

proc sync(tp: var TracePanelUi; tiles: openArray[Tile]; base: int; sel: Selection;
    slots: array[256, uint8]; useSlots: bool) =
  ## Uploads the tiles the GPU does not have and frees the ones `core` no
  ## longer keeps, so `textures[i]` is the copy of `tiles[i]`; marks each
  ## one's hovered and selected traces, and those the map's pointer lights
  ## up (`base`: the survey-wide id of the file's first trace), when the
  ## selection or the map's hover has changed since. `slots` is each
  ## component's colour when `useSlots`.
  var kept: seq[TileTextures]
  for t in tiles:
    var found = -1
    for i in 0 ..< tp.textures.len:
      if tp.textures[i].id == t.id: found = i
    if found >= 0:
      kept.add move tp.textures[found]
      tp.textures.delete(found)
    else:
      kept.add tp.renderer.upload(t, slots, useSlots)
      inc tp.uploads
  for tt in tp.textures.mitems: tt.free()
  tp.textures = move kept
  for i in 0..<tiles.len:
    template t: untyped = tiles[i]
    template tt: untyped = tp.textures[i]
    if tt.hoverRevision != sel.revision:
      tt.hoverRow = t.hoverRow(base, sel.hover)
      tt.hoverRevision = sel.revision
    if tt.selectionRevision != sel.selectedRevision or
        tt.hoveredRevision != sel.hoveredRevision:
      t.selectedRowsInto(base, sel, tp.selected)
      t.hoveredRowsInto(base, sel, tp.lit)
      tt.setMarks(t, tp.selected, tp.lit, slots, useSlots)
      tt.selectionRevision = sel.selectedRevision
      tt.hoveredRevision = sel.hoveredRevision
      inc tp.marks
  var gone: seq[uint64]
  for id in tp.labelChars.keys:
    var live = false
    for t in tiles:
      if t.id == id: live = true
    if not live: gone.add id
  for id in gone:
    tp.labelChars.del id
    tp.fieldChars.del id

proc labelChars(tp: var TracePanelUi; t: Tile): int =
  ## The length of the longest header label of tile `t`.
  if t.id notin tp.labelChars:
    var n = 1
    for i, row in t.header:
      for r in 0 ..< row.len: n = max(n, headerLabel(t, i, r).len)
    tp.labelChars[t.id] = n
  tp.labelChars[t.id]

proc bandChars(tp: var TracePanelUi; tiles: openArray[Tile]; fields: openArray[HeaderRef];
    gen: uint64): seq[int] =
  ## Time across: the longest label of each of `fields` in `tiles`, never
  ## less than before for the same gather (`gen`: the panel's `sourceGen`)
  ## and fields, so the header's columns keep their widths as the view pans.
  let key = (gen, @fields)
  if key != tp.bandKey or tp.bandChars.len != fields.len:
    tp.bandKey = key
    tp.bandChars = newSeq[int](fields.len)
  for t in tiles:
    if t.fields == fields:
      if t.id notin tp.fieldChars:
        var chars = newSeq[int](t.header.len)
        for i, row in t.header:
          for r in 0 ..< row.len: chars[i] = max(chars[i], headerLabel(t, i, r).len)
        tp.fieldChars[t.id] = chars
      for i, n in tp.fieldChars[t.id]:
        if i < tp.bandChars.len: tp.bandChars[i] = max(tp.bandChars[i], n)
  tp.bandChars

func along(p: ImVec2_c; s: ScreenAxis): float32 {.inline.} =
  ## `p`'s coordinate along screen axis `s`.
  if s == saX: p.x else: p.y

func other(s: ScreenAxis): ScreenAxis {.inline.} =
  if s == saX: saY else: saX

func vec(s: ScreenAxis; a, b: float32): ImVec2_c {.inline.} =
  ## The point `a` along screen axis `s` and `b` along the other.
  if s == saX: ImVec2_c(x: a, y: b) else: ImVec2_c(x: b, y: a)

func ordered(a, b: ImVec2_c): (ImVec2_c, ImVec2_c) {.inline.} =
  ## The rectangle between `a` and `b` as its top-left and bottom-right.
  (ImVec2_c(x: min(a.x, b.x), y: min(a.y, b.y)), ImVec2_c(x: max(a.x, b.x), y: max(a.y, b.y)))

func traceAt(view: Viewport; m: Turn; plotPos, plotSize: ImVec2_c; position: float64): float32 =
  ## Where the centre of `position` lies on the screen along the traces'
  ## screen axis, for a plot at `plotPos`, `plotSize` showing `view` turned
  ## as `m` says.
  let s = m.along[axTraces]
  let perPos = plotSize.along(s) / max(view.traces.width, 1e-9)
  let d = float32((position - view.traces.lo) * perPos)
  if m.reversed[axTraces]: plotPos.along(s) + plotSize.along(s) - d else: plotPos.along(s) + d

type HeaderBands = object
  ## Where the display header's rows lie (its columns, when time is
  ## across): a band per field, then the edits band, along the screen axis
  ## time runs on, before the plot's start along it.
  axis: ScreenAxis ## the bands' axis: time's
  start: seq[float32] ## each band's start along it
  size: seq[float32] ## its thickness

proc inBand(b: HeaderBands; i: int; extent: float32): float32 =
  ## Where a label `extent` long along the bands' axis starts in band `i`:
  ## a row's top; a column's right end, less a gap (numbers in a column
  ## stand right-aligned).
  if b.axis == saY: b.start[i]
  else: b.start[i] + b.size[i] - extent - round(igGetFontSize() * 0.4)

proc shownLabel(tiles: openArray[Tile]; fields: openArray[HeaderRef]; row,
    position: int): string =
  ## What header row `row` says at `position` (`headerLabel`), from the newest
  ## tile that has it with these fields; "" when none has.
  for i in countdown(tiles.high, 0):
    let r = tiles[i].request
    if tiles[i].fields == fields and position >= r.first and position <= r.last and
        (position - r.first) mod r.stride == 0:
      return headerLabel(tiles[i], row, (position - r.first) div r.stride)
  ""

func headerJoined(tiles: openArray[Tile]; fields: openArray[HeaderRef]; row,
    position: int): bool =
  ## Whether the value of header row `row` at `position` (as `shownLabel`
  ## finds it) was given by a geometry join, not by the trace's header.
  for i in countdown(tiles.high, 0):
    let r = tiles[i].request
    if tiles[i].fields == fields and position >= r.first and position <= r.last and
        (position - r.first) mod r.stride == 0:
      return (tiles[i].joinedAt((position - r.first) div r.stride) *
        joinGroupsOf(fields[row].field)) != {}
  false

const MarkerSize = 6'f32 ## a selection marker's height, in pixels (its bar's thickness)

proc selectedPositions(tp: var TracePanelUi; tiles: openArray[Tile]; base: int;
    sel: Selection): seq[int] =
  ## The positions of the selected traces the tiles hold, ascending, each
  ## once; found again only when the selection or the tiles change.
  var ids = newSeq[uint64](tiles.len)
  for i in 0..<tiles.len: ids[i] = tiles[i].id
  let key = (sel.selectedRevision, ids, base)
  if key != tp.markerKey:
    tp.markerKey = key
    tp.markerAt.setLen 0
    if base >= 0 and sel.selected.len > 0:
      for t in tiles:
        let r = t.request
        for row, trace in t.traces:
          if row < r.count and base + trace in sel.selected: tp.markerAt.add r.position(row)
      tp.markerAt.sort()
      var n = 0
      for p in tp.markerAt:
        if n == 0 or tp.markerAt[n - 1] != p:
          tp.markerAt[n] = p
          inc n
      tp.markerAt.setLen n
    tp.markerStep = closestStep(tp.markerAt)
  tp.markerAt

proc lastPositions(tp: var TracePanelUi; tiles: openArray[Tile]; st: AppState;
    k: int): seq[int] =
  ## The positions of the traces selected last that the tiles hold, as the record
  ## `panels[k]` shows has them (`lastTracesHere`), ascending, each once; found again only
  ## when an answer or the tiles change.
  if st.lastTracesKept == 0:
    tp.lastAt.setLen 0
  else:
    var ids = newSeq[uint64](tiles.len)
    for i in 0..<tiles.len: ids[i] = tiles[i].id
    let key = (st.lastTracesAsked, ids)
    if key != tp.lastKey:
      tp.lastKey = key
      tp.lastAt.setLen 0
      let found = st.lastTracesHere(k).traces.toHashSet
      if found.len > 0:
        for t in tiles:
          let r = t.request
          for row, trace in t.traces:
            if row < r.count and trace in found: tp.lastAt.add r.position(row)
        tp.lastAt.sort()
        tp.lastAt = tp.lastAt.deduplicate(isSorted = true)
  result = tp.lastAt

proc drawTraceMarkers(at: openArray[int]; last: bool; view: Viewport; layout: PanelLayout;
    m: Turn; plotPos, plotSize: ImVec2_c; flagSpace: float32; t: Theme; marks: var Marks) =
  ## A marker above (time down) or left of (time across) each trace at the positions `at`,
  ## in the selection colour, on the strip the display header's values stand
  ## in: a small triangle for a lone trace, a bar for traces so close that
  ## their markers meet. One draw list entry per run, never per trace beyond
  ## what is visible. The selected traces' markers are filled ("plot.selection marker");
  ## with `last`, those of the traces selected last, which the windows that follow are of
  ## while the record has no selection of its own, are outlines ("plot.last marker").
  ## `flagSpace` is what the flag row takes between that strip and the plot, 0 without a row.
  if at.len == 0: return
  let dl = igGetWindowDrawList()
  let ta = m.along[axTraces]
  let ba = m.along[axTime]
  let perPos = plotSize.along(ta) / max(view.traces.width, 1e-9)
  let vis = visiblePositions(layout, view)
  let colour = u32(readableOn(t.roles[rlSelected], t.roles[rlBackdrop]))
  let (t0, t1) = (plotPos.along(ta), plotPos.along(ta) + plotSize.along(ta))
  # The markers stand against the plot, or against the flag row: a flag mark would hide them.
  let edge = plotPos.along(ba) - flagSpace
  let (e0, e1) = (edge - MarkerSize, edge)
  let kind = if last: "last" else: "selection"
  var runs: seq[(float32, float32)] # the screen extent of each run along the traces
  var runLo, runHi = -1'f32
  for p in at:
    if p < vis.a or p > vis.b: continue
    let c = traceAt(view, m, plotPos, plotSize, float64(p))
    if runLo < 0: (runLo, runHi) = (c, c)
    elif c - runHi <= 6: runHi = c
    else:
      runs.add (runLo, runHi)
      (runLo, runHi) = (c, c)
  if runLo >= 0: runs.add (runLo, runHi)
  for i, (lo, hi) in runs:
    let (a, b) = (clamp(lo - 3, t0 - 3, t1 + 3), clamp(hi + 3, t0 - 3, t1 + 3))
    if hi - lo < 1: # a lone trace: a triangle pointing at it
      let c = (a + b) / 2
      if last:
        ImDrawList_AddTriangle(dl, vec(ta, c - 3.5, e0), vec(ta, c + 3.5, e0),
          vec(ta, c, e1), colour, 1)
      else:
        ImDrawList_AddTriangleFilled(dl, vec(ta, c - 3.5, e0), vec(ta, c + 3.5, e0),
          vec(ta, c, e1), colour)
    elif last:
      ImDrawList_AddRect(dl, vec(ta, a, e0 + 2), vec(ta, b, e1), colour, 0, 1, 0)
    else:
      ImDrawList_AddRectFilled(dl, vec(ta, a, e0 + 2), vec(ta, b, e1), colour, 0, 0)
    marks.markRect("plot." & kind & " marker " & $(i + 1), vec(ta, a, e0), vec(ta, b, e1))
  if runs.len > 0:
    marks.markRect("plot." & kind & " markers", vec(ta, t0, e0), vec(ta, t1, e1))

var
  axisEnds: TimeEnds # the time axis's end labels this frame, read by `axisLabel`
  axisChars: int

proc snprintf(buf: cstring; n: csize_t; fmt: cstring): cint {.importc, header: "<stdio.h>",
  varargs.}

proc axisLabel(v: cdouble; buf: cstring; size: cint; data: pointer): cint {.cdecl.} =
  ## ImPlot's formatter for the time axis: `%g` padded to the axis's width,
  ## blank where the tick gives way to an end label.
  if axisEnds.givesWay(v):
    snprintf(buf, csize_t(size), "%*s", cint(axisChars), "")
  else:
    snprintf(buf, csize_t(size), "%*g", cint(axisChars), v)

proc drawStartScreen(t: Theme; recent, folders: openArray[string]; marks: var Marks;
    res: var PanelOutput) =
  ## What the window shows with no file: the ways to open one, and the
  ## folders and files opened last.
  let avail = igGetContentRegionAvail()
  let big = ImVec2_c(x: round(igGetFontSize() * 14), y: round(igGetFontSize() * 2.6))
  let top = igGetCursorPos()
  igSetCursorPos(ImVec2_c(x: top.x + max(0, (avail.x - big.x) / 2),
    y: top.y + max(0, avail.y / 2 - big.y * 1.6)))
  if igButton((IconOpenFile & "  " & menuLabel(maOpenFile)).cstring, big):
    res.actions.incl maOpenFile
  marks.mark("plot.open file")
  tip(menuLabel(maOpenFile) & "\nShortcut: " & shortcutName(maOpenFile), t.roles[rlTextDim])
  igSetCursorPosX(top.x + max(0, (avail.x - big.x) / 2))
  if igButton((IconOpenFolder & "  " & menuLabel(maOpenFolder)).cstring, big):
    res.actions.incl maOpenFolder
  marks.mark("plot.open folder")
  tip(menuLabel(maOpenFolder) & "\nShortcut: " & shortcutName(maOpenFolder), t.roles[rlTextDim])
  let hint = "Ctrl+O opens a file, Ctrl+Alt+O a folder; files and folders can also be " &
    "dropped on the window."
  let w = igCalcTextSize(hint.cstring, nil, false, -1).x
  igSetCursorPosX(top.x + max(0, (avail.x - w) / 2))
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igTextUnformatted(hint.cstring, nil)
  igPopStyleColor(1)
  if folders.len > 0:
    igDummy(ImVec2_c(x: 0, y: igGetFontSize()))
    igSetCursorPosX(top.x + max(0, (avail.x - big.x) / 2))
    igTextDisabled("Recent folders")
    for i in 0 ..< min(folders.len, 4):
      igSetCursorPosX(top.x + max(0, (avail.x - big.x) / 2))
      igPushID_Int(cint(100 + i))
      let name = if folders[i].extractFilename.len > 0: folders[i].extractFilename
                 else: folders[i]
      if igSelectable_Bool((IconFolder & "  " & name).cstring, false, 0,
          ImVec2_c(x: big.x, y: 0)):
        res.commands.add Command(kind: ckBrowse, paths: @[folders[i]], showFirst: true)
      marks.mark("plot.recent folder " & $i)
      tip(folders[i] & "\nIts seismic files in the file list, the first one shown")
      igPopID()
  if recent.len > 0:
    igDummy(ImVec2_c(x: 0, y: igGetFontSize()))
    igSetCursorPosX(top.x + max(0, (avail.x - big.x) / 2))
    igTextDisabled("Recent files")
    for i in 0 ..< min(recent.len, 5):
      igSetCursorPosX(top.x + max(0, (avail.x - big.x) / 2))
      igPushID_Int(cint(i))
      if igSelectable_Bool((IconOpenFile & "  " & recent[i].extractFilename).cstring, false,
          0, ImVec2_c(x: big.x, y: 0)):
        res.commands.add Command(kind: ckShowFile, panel: MainPanel, path: recent[i],
          listFolder: true)
      marks.mark("plot.recent " & $i)
      tip(recent[i])
      igPopID()

proc centredText(text: string; colour: Rgba) =
  let avail = igGetContentRegionAvail()
  let w = igCalcTextSize(text.cstring, nil, false, -1).x
  let at = igGetCursorPos()
  igSetCursorPos(ImVec2_c(x: at.x + max(0, (avail.x - w) / 2), y: at.y + avail.y / 2 - 10))
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(colour))
  igTextUnformatted(text.cstring, nil)
  igPopStyleColor(1)

proc drawHeader(tp: var TracePanelUi; tiles: openArray[Tile]; fields: openArray[HeaderRef];
    stride: int; view: Viewport; layout: PanelLayout; m: Turn; bands: HeaderBands;
    top, plotPos, plotSize: ImVec2_c; t: Theme; marks: var Marks) =
  ## The display header between `top` and the plot: a band per field (a row
  ## above the plot, or a column left of it when time is across), the
  ## field's name before the plot's start along the traces (left of it, or
  ## above it), values at their traces.
  if fields.len == 0 or tiles.len == 0: return
  let dl = igGetWindowDrawList()
  let lineH = igGetTextLineHeight()
  let ink = u32(t.roles[rlText])
  let joinedInk = u32(t.roles[rlAccent]) # values a geometry join gave
  let dim = u32(t.roles[rlTextDim])
  let charW = igCalcTextSize("0", nil, false, -1).x
  let chars = tp.labelChars(tiles[tiles.high])
  let ta = m.along[axTraces] # where the traces run on the screen
  let perPos = plotSize.along(ta) / max(view.traces.width, 1e-9)
  # a label and the gap to the next, along the traces
  let room = if ta == saX: (float64(chars) + 2) * charW else: float64(lineH) + 2
  let step = headerStep(stride, perPos, room)
  let vis = visiblePositions(layout, view)
  let (t0, t1) = (plotPos.along(ta), plotPos.along(ta) + plotSize.along(ta))
  let (b0, b1) = (top.along(bands.axis), plotPos.along(bands.axis))
  let names = if ta == saX: 200'f32 else: 0'f32 # room for the names before the plot
  ImDrawList_PushClipRect(dl, vec(ta, top.along(ta) - names, b0), vec(ta, t1, b1), true)
  for i, f in fields:
    let (r0, r1) = ordered(vec(ta, t0, bands.start[i]), vec(ta, t1, bands.start[i] +
      bands.size[i]))
    marks.markRect("plot.header." & $f, r0, r1) # the band's values, for tests
    let name = caption(f)
    let ns = igCalcTextSize(name.cstring, nil, false, -1)
    let at = if ta == saX: vec(ta, t0 - ns.x - 6, bands.inBand(i, ns.y))
             else: vec(ta, t0 - lineH - 2, bands.inBand(i, ns.x))
    ImDrawList_AddText_Vec2(dl, at, dim, name.cstring, nil)
    ImDrawList_PushClipRect(dl, vec(ta, t0, b0), vec(ta, t1, b1), true)
    for pos in labelled(vis, step):
      let text = shownLabel(tiles, fields, i, pos)
      if text.len > 0:
        let c = traceAt(view, m, plotPos, plotSize, float64(pos))
        let ts = igCalcTextSize(text.cstring, nil, false, -1)
        let w = ts.along(ta)
        let left = round(c - w / 2)
        if left >= t0 and left + w <= t1: # whole labels only
          let colour = if headerJoined(tiles, fields, i, pos): joinedInk else: ink
          ImDrawList_AddText_Vec2(dl, vec(ta, left, bands.inBand(i, ts.along(bands.axis))),
            colour, text.cstring, nil)
    ImDrawList_PopClipRect(dl)
  ImDrawList_PopClipRect(dl)
func editColour*(has: set[TraceEdit]; shownFilter: bool; shownShift = false): Role =
  ## The colour of an edit mark: error when the trace is killed, accent when
  ## a reversal, a filter or a time shift is shown, dim when only a remembered
  ## edit is hidden.
  if teKilled in has: rlError
  elif has != {} or shownFilter or shownShift: rlAccent
  else: rlTextDim

func editStar*(has, kept: set[TraceEdit]; shownF, keptF: bool; shown, keptFilter: OwnFilter;
    shownShift = 0.0; keptShift = 0.0): bool =
  ## Whether the mark has a star: an edit shown but not remembered, a filter
  ## that differs from the one remembered with the file, or a time shift shown
  ## that differs from the one remembered. A shift only remembered, not shown,
  ## is not a star.
  (has - kept) != {} or (shownF and not keptF) or (shownF and keptF and shown != keptFilter) or
    (shownShift != 0.0 and shownShift != keptShift)

func holds(t: Tile; position: int): bool {.inline.} =
  ## Whether `t` has a row at `position`.
  let r = t.request
  r.count > 0 and position >= r.first and position <= r.last and
    (position - r.first) mod r.stride == 0

proc drawEditRow(tp: var TracePanelUi; e: FileEdits; tiles: openArray[Tile]; view: Viewport;
    layout: PanelLayout; m: Turn; bands: HeaderBands; plotPos, plotSize: ImVec2_c; t: Theme;
    marks: var Marks; filePath, slotAPath, slotBPath: string; slotATrace, slotBTrace: int;
    slotAOn, slotBOn: bool; ruled: EffectiveEdits; ruleWords: proc (
        t: float64): string {.nimcall.}) =
  ## Draws the marks in the last header band. A star means an edit is shown only,
  ## brackets mean it is hidden. Narrow trace spacing uses bars. Hover names the marks.
  const
    AuxLabels: array[AuxPlotMark, string] = ["", "CF", "CP"]
    AuxNotes: array[AuxPlotMark, string] = ["", "Marked for correlation in this file",
      "Marked for correlation in the project"]
  let dl = igGetWindowDrawList()
  let lineH = igGetTextLineHeight()
  let ta = m.along[axTraces]
  let i = bands.start.high
  let (bs, bz) = (bands.start[i], bands.size[i])
  let name = "edits"
  let ns = igCalcTextSize(name.cstring, nil, false, -1)
  let t0 = plotPos.along(ta)
  let (nlo, nhi) = if ta == saX:
      (vec(ta, t0 - ns.x - 6, bs), vec(ta, t0, bs + lineH))
    else: (vec(ta, t0 - lineH - 2, bands.inBand(i, ns.x)),
      vec(ta, t0 - 2, bands.inBand(i, ns.x) + ns.x))
  ImDrawList_AddText_Vec2(dl, nlo, u32(t.roles[rlTextDim]), name.cstring, nil)
  marks.markRect("plot.header.edits", nlo, nhi)
  let perPos = plotSize.along(ta) / max(view.traces.width, 1e-9)
  let vis = visiblePositions(layout, view)
  # Gather the marks first, so a hover can light the ones a click would take
  # before they are drawn.
  var badges: seq[string]
  var drawn: seq[tuple[text: string; colour: ImU32; lo, hi: ImVec2_c; bar, outlineBar,
    session, hidden, filter, shift: bool; aux: AuxPlotMark]]
  for k in countdown(tiles.high, 0):
    for row in 0 ..< min(tiles[k].request.count, tiles[k].traces.len):
      let pos = tiles[k].request.position(row)
      var newer = false
      for j in k + 1 .. tiles.high:
        if tiles[j].holds(pos): newer = true
      let trace = tiles[k].traces[row]
      let has = if pos in vis and not newer: e.editsOf(trace) else: {}
      var ruleSet: set[TraceEdit] # edits a project rule holds (not the file's: never "session")
      var ruleNote = ""
      var ruleFilter = false # a project rule gives it a filter of its own
      var aux = apmNone
      if pos in vis and not newer:
        aux = tp.auxMarks.auxPlotMarks.getOrDefault(trace)
        let rm = ruled.markAt(trace)
        if rm.isSome:
          ruleFilter = rkFilter in rm.get.kinds
          if rkReversed in rm.get.kinds: ruleSet.incl teReversed
          if rkKilled in rm.get.kinds: ruleSet.incl teKilled
          if rkExcluded in rm.get.kinds: ruleSet.incl teExcluded
          ruleNote = rm.get.markWords(ruleWords).join("; ")
      let kept = if pos in vis and not newer: e.keptOf(trace) else: {}
      let (shownF, shownFilter) = if pos in vis and not newer: e.ownOf(trace)
                                  else: (false, OwnFilter())
      let (keptF, keptFilter) = if pos in vis and not newer: e.keptFilter(trace)
                                else: (false, OwnFilter())
      let shownShift = if pos in vis and not newer: e.shiftOf(trace) else: 0.0
      let keptMs = if pos in vis and not newer: e.keptShift(trace) else: 0.0
      var badge = ""
      if pos in vis and not newer and filePath.len > 0:
        if slotAOn and filePath == slotAPath and trace + 1 == slotATrace: badge.add "A"
        if slotBOn and filePath == slotBPath and trace + 1 == slotBTrace: badge.add "B"
      let hasEdit = has != {} or ruleSet != {} or ruleFilter or kept != {} or shownF or keptF or
        shownShift != 0.0 or keptMs != 0.0 or badge.len > 0
      if hasEdit or aux != apmNone:
        func letters(s: set[TraceEdit]; filtered, shifted: bool): string =
          (if teKilled in s: "K" else: "") & (if teReversed in s: "R" else: "") &
            (if teExcluded in s: "E" else: "") &
            (if filtered: IconFilter else: "") & (if shifted: IconShift else: "")
        let session = has - kept # shown, not remembered
        let hidden = kept - has # remembered, not shown
        let hiddenShift = keptMs != 0.0 and shownShift == 0.0
        let starred = editStar(has, kept, shownF, keptF, shownFilter, keptFilter,
          shownShift, keptMs)
        var text = letters(has + ruleSet, shownF or ruleFilter, shownShift != 0.0)
        if starred: text.add "*"
        if hidden != {} or (keptF and not shownF) or hiddenShift:
          text.add "(" & letters(hidden, keptF and not shownF, hiddenShift) & ")"
        var colour = u32(if hasEdit: t.roles[editColour(has + ruleSet, shownF, shownShift != 0.0)]
                         else: t.roles[rlAccent])
        if text.len == 0 and badge.len > 0:
          colour = u32(if 'A' in badge: t.roles[rlAccent] else: t.series[1])
        text.add badge
        text.add AuxLabels[aux]
        badges.add badge
        let c = traceAt(view, m, plotPos, plotSize, float64(pos))
        let ts = igCalcTextSize(text.cstring, nil, false, -1)
        let w = ts.along(ta)
        var lo, hi: ImVec2_c
        let asBar = perPos < w + 2
        if not asBar:
          let b = bands.inBand(i, ts.along(bands.axis))
          lo = vec(ta, round(c - w / 2), b)
          hi = vec(ta, lo.along(ta) + w, b + ts.along(bands.axis))
        else:
          let half = max(0.5'f32, perPos / 2 - 0.5'f32)
          lo = vec(ta, c - half, bs + round(bz * 0.2))
          hi = vec(ta, c + half, bs + round(bz * 0.8))
        let note = if shownF: filterWords(shownFilter)
                   elif keptF: filterWords(keptFilter) else: ""
        let shifted = if shownShift != 0.0: shiftWords(shownShift)
                      elif keptMs != 0.0: shiftWords(keptMs) else: ""
        # A pixel of pad so the edge of a letter still counts as the mark.
        let pad = if asBar: 0'f32 else: 1'f32
        tp.editMarks.add EditMark(trace: trace, centre: c,
          lo: lo.along(ta) - pad, hi: hi.along(ta) + pad,
          cross0: if asBar: bs else: lo.along(bands.axis) - pad,
          cross1: if asBar: bs + bz else: hi.along(bands.axis) + pad,
          edits: has + ruleSet, hasFilter: shownF, outline: asBar, filterNote: note,
          shiftNote: shifted, ruleNote: ruleNote, auxNote: AuxNotes[aux])
        drawn.add (text, colour, lo, hi, asBar, hasEdit and (has == {} or session == has),
          session != {} or (shownF and not keptF) or starred, hidden != {} or hiddenShift,
          shownF or keptF, shownShift != 0.0 or keptMs != 0.0, aux)
  tp.editBand0 = bs
  tp.editBand1 = bs + bz
  tp.editAxis = ta
  let mouse = igGetIO_Nil().MousePos
  let rowLo = vec(ta, t0, bs)
  let rowHi = vec(ta, t0 + plotSize.along(ta), bs + bz)
  let rowHovered = igIsMouseHoveringRect(rowLo, rowHi, true)
  var hit = MarkHit()
  if rowHovered:
    hit = marksAt(tp.editMarks, mouse.along(ta), mouse.along(bands.axis), bs, bs + bz)
  ImDrawList_PushClipRect(dl, rowLo, rowHi, true)
  var marked = 0
  for n, span in tp.editMarks:
    let d = drawn[n]
    let lit = span.trace in hit.traces
    if lit:
      let (h0, h1) = ordered(vec(ta, span.lo, span.cross0), vec(ta, span.hi, span.cross1))
      ImDrawList_AddRectFilled(dl, h0, h1, u32(withAlpha(t.roles[rlHover], 160)), 2, 0)
      ImDrawList_AddRect(dl, h0, h1, u32(t.roles[rlHighlight]), 2, 1, 0)
    if d.bar:
      if d.outlineBar: ImDrawList_AddRect(dl, d.lo, d.hi, d.colour, 0, 1, 0)
      else: ImDrawList_AddRectFilled(dl, d.lo, d.hi, d.colour, 0, 0)
    else:
      ImDrawList_AddText_Vec2(dl, d.lo, d.colour, d.text.cstring, nil)
      if d.aux != apmNone and marked < 200: # for tests: the letters that were drawn
        marks.mark("plot.header.auxtext " & $(span.trace + 1) & " " & d.text)
    if marked < 200: # for tests
      marks.markRect("plot.header.edit " & $(span.trace + 1), d.lo, d.hi)
      if d.session: marks.markRect("plot.header.edit " & $(span.trace + 1) & " session", d.lo, d.hi)
      if d.hidden: marks.markRect("plot.header.edit " & $(span.trace + 1) & " hidden", d.lo, d.hi)
      if d.filter: marks.markRect("plot.header.filter " & $(span.trace + 1), d.lo, d.hi)
      if d.shift: marks.markRect("plot.header.shift " & $(span.trace + 1), d.lo, d.hi)
      if n < badges.len and 'A' in badges[n]:
        marks.markRect("plot.header.compareA " & $(span.trace + 1), d.lo, d.hi)
      if n < badges.len and 'B' in badges[n]:
        marks.markRect("plot.header.compareB " & $(span.trace + 1), d.lo, d.hi)
      if d.aux != apmNone:
        marks.markRect("plot.header.aux " & $(span.trace + 1) & " " & AuxLabels[d.aux], d.lo, d.hi)
      if lit: marks.markRect("plot.header.edit hover", d.lo, d.hi)
      inc marked
  if hit.traces.len > 0:
    let tip = markTip(hit, tp.editMarks)
    if tip.len > 0:
      setWrappedTooltip(tip.cstring)
      marks.mark("plot.header.edit tip " & tip.replace("\n", " | "))
  ImDrawList_PopClipRect(dl)
proc drawCursorLine(tp: var TracePanelUi; at, pos, size: ImVec2_c; m: Turn; tMs, dtMs: float64;
    ink: PlotInk; t: Theme; marks: var Marks) =
  ## The cursor's time line: a thin line from the pointer at `at`, along the
  ## traces (across, or down when time is across), to the edge of the plot
  ## at `pos`, `size` where the time axis's values are (its left edge, or
  ## its bottom edge), and the pointer's time there, over those values.
  ## Drawn over the plot's image, so nothing is read or drawn again for it.
  ## The line takes the theme's crosshair colour made readable on the plot's
  ## background, with a halo of the background around it, so it shows over
  ## wiggles and over density's black and white alike.
  let dl = igGetWindowDrawList()
  let ta = m.along[axTraces] # the line runs along the traces, at one time
  let ba = other(ta)
  let fb = igGetIO_Nil().DisplayFramebufferScale.along(ba)
  let px = 1 / max(fb, 0.01) # one framebuffer pixel
                             # the pointer's pixel, drawn as rectangles, so there is no blur
  let top = floor(at.along(ba) * fb) / fb
  # ImPlot writes the y axis's values left of the plot, the x axis's below it
  let edge = if ta == saX: pos.x else: pos.y + size.y
  let colour = readableOn(t.roles[rlCrosshair], ink.background)
  let (h0, h1) = ordered(vec(ta, edge, top - px), vec(ta, at.along(ta), top + 2 * px))
  ImDrawList_AddRectFilled(dl, h0, h1, u32(withAlpha(ink.background, 150)), 0, 0)
  let (l0, l1) = ordered(vec(ta, edge, top), vec(ta, at.along(ta), top + px))
  ImDrawList_AddRectFilled(dl, l0, l1, u32(colour), 0, 0)
  marks.markRect("plot.cursor line", l0, l1)
  let mid = top + px / 2
  tp.cursorText = cursorTimeText(tMs, dtMs)
  let ts = igCalcTextSize(tp.cursorText.cstring, nil, false, -1)
  let pad = ImPlot_GetStyle().LabelPadding
  var lo, hi, text: ImVec2_c
  if ta == saX: # right-aligned left of the plot, as the tick values are
    let right = pos.x - pad.x # where the tick values end
    lo = ImVec2_c(x: right - ts.x - 3, y: round(mid - ts.y / 2) - 1)
    hi = ImVec2_c(x: pos.x, y: lo.y + ts.y + 2)
    text = ImVec2_c(x: right - ts.x, y: lo.y + 1)
  else: # centred under the line, below the plot, over the tick values
    lo = ImVec2_c(x: round(mid - ts.x / 2) - 3, y: edge)
    hi = ImVec2_c(x: lo.x + ts.x + 6, y: edge + pad.y + ts.y + 2)
    text = ImVec2_c(x: lo.x + 3, y: edge + pad.y)
  ImDrawList_AddRectFilled(dl, lo, hi, u32(t.roles[rlWindow]), 0, 0)
  ImDrawList_AddRect(dl, lo, hi, u32(colour), 0, 1, 0)
  ImDrawList_AddText_Vec2(dl, text, u32(t.roles[rlText]), tp.cursorText.cstring, nil)
  marks.markRect("plot.cursor time", lo, hi)

proc drawCursorHeader(tp: var TracePanelUi; tiles: openArray[Tile];
    fields: openArray[HeaderRef]; position: int; view: Viewport; m: Turn;
    bands: HeaderBands; plotPos, plotSize: ImVec2_c; ink: PlotInk; t: Theme;
    marks: var Marks) =
  ## With the cursor's time line, the display header's value of each band
  ## for the trace at `position` (the pointer's), in a box over its row at
  ## the trace's column (in its column at the trace's row, when time is
  ## across), in the style of the time at the axis: the value is there when
  ## the band's labels are thinned because the traces are close. The trace's
  ## highlight marks the trace; no line is drawn. From the tiles' header
  ## values: nothing is read.
  let dl = igGetWindowDrawList()
  let ta = m.along[axTraces]
  let ba = bands.axis
  let colour = readableOn(t.roles[rlCrosshair], ink.background)
  let c = traceAt(view, m, plotPos, plotSize, float64(position))
  let (t0, t1) = (plotPos.along(ta), plotPos.along(ta) + plotSize.along(ta))
  let pad = if ta == saX: 6'f32 else: 2'f32 # around the text, along the traces
  for i, f in fields:
    let text = shownLabel(tiles, fields, i, position)
    tp.cursorHeader.add text
    if text.len > 0:
      let ts = igCalcTextSize(text.cstring, nil, false, -1)
      let w = ts.along(ta)
      let first = clamp(round(c - w / 2) - pad / 2, t0, t1 - w - pad)
      let b0 = bands.start[i] - 1
      let lo = vec(ta, first, b0)
      let hi = vec(ta, first + w + pad, b0 + bands.size[i] + 1)
      ImDrawList_AddRectFilled(dl, lo, hi, u32(t.roles[rlWindow]), 0, 0)
      ImDrawList_AddRect(dl, lo, hi, u32(colour), 0, 1, 0)
      let ink = if headerJoined(tiles, fields, i, position): t.roles[rlAccent] else: t.roles[rlText]
      let at = if ba == saY: vec(ta, first + pad / 2, b0 + 1)
               else: vec(ta, first + pad / 2, bands.inBand(i, ts.x))
      ImDrawList_AddText_Vec2(dl, at, u32(ink), text.cstring, nil)
      marks.markRect("plot.cursor header " & $f, lo, hi)

proc burst(tp: var TracePanelUi; g: Gesture): bool =
  ## Whether a wheel turn or key press of kind `g` starts a new gesture (for
  ## back): another kind, or a pause since the last one. Notes it.
  let now = igGetTime()
  result = tp.gesture != g or now - tp.gestureAt > burstSeconds
  tp.gesture = g
  tp.gestureAt = now

func wheelOf(io: ptr ImGuiIO; m: Turn): (float64, set[Axis]) =
  ## Wheel notches this frame and the data axes they zoom on a plot turned
  ## `m`: both; Ctrl, up and down only (time, or the traces when time is
  ## across); Shift or the sideways wheel, across only.
  if io.MouseWheel != 0:
    let axes = if io.KeyCtrl: m.axesAlong({saY}) elif io.KeyShift: m.axesAlong({saX})
               else: BothAxes
    (float64(io.MouseWheel), axes)
  elif io.MouseWheelH != 0: (float64(io.MouseWheelH), m.axesAlong({saX}))
  else: (0.0, {})

func clampTo(p: ImVec2_c; r: Rect): Vec2 =
  vec2(clamp(p.x, r.pos.x, r.pos.x + r.size.x), clamp(p.y, r.pos.y, r.pos.y + r.size.y))

proc handleMouse(tp: var TracePanelUi; after: var Viewport; view: Viewport; plot: Rect;
    m: Turn; lim: ViewLimits; hovered, held: bool; t: Theme; remember, menu: var bool;
    click: var ClickKind; p: Panel; sorting: bool) =
  ## The wheel and the buttons over the plot (the invisible button just
  ## drawn over it), turned as `m` says. A left press released where it went
  ## down is a click. A right press on the plot while its menu is open
  ## (`held`), which closes the menu, starts a right click there too, as on
  ## a desktop: released where it went down, the menu opens again there.
  let io = igGetIO_Nil()
  let mouse = io.MousePos
  if hovered:
    let (notches, axes) = wheelOf(io, m)
    if notches != 0 and axes.card > 0:
      after = after.zoomed(pow(WheelStep, notches),
        view.dataAt(plot, vec2(mouse.x, mouse.y), m), axes, lim)
      if tp.burst(gsWheel): remember = true
      if tp.drag.kind == dkPan: # go on dragging from here
        tp.drag.start = after
        tp.drag.press = mouse
  if igIsItemActivated():
    for b in [ImGui_MouseButton_Left, ImGui_MouseButton_Middle, ImGui_MouseButton_Right]:
      if tp.drag.kind == dkNone and igIsMouseClicked_Bool(b.cint, false):
        let plain = not (io.KeyCtrl or io.KeyShift or io.KeyAlt or io.KeySuper)
        if b == ImGui_MouseButton_Left and tp.stripUi.picking and plain:
          # The click that brings the window forward picks nothing.
          if tp.focus.acts and not sorting:
            tp.drag = Drag(kind: dkPick, button: b.cint, press: mouse, source: p.sourceGen)
        else:
          tp.drag = Drag(kind: (if b == ImGui_MouseButton_Right: dkBox else: dkPan),
            button: b.cint, press: mouse, start: after)
  elif held and tp.drag.kind == dkNone and
      igIsMouseClicked_Bool(ImGui_MouseButton_Right.cint, false) and
      igIsItemHovered(ImGui_HoveredFlags_AllowWhenBlockedByPopup.cint):
    tp.drag = Drag(kind: dkBox, button: ImGui_MouseButton_Right.cint, press: mouse, start: after)
  if tp.drag.kind == dkNone: return
  let moved = vec2(mouse.x - tp.drag.press.x, mouse.y - tp.drag.press.y)
  if not tp.drag.moved and max(abs(moved.x), abs(moved.y)) > io.MouseDragThreshold:
    tp.drag.moved = true
    if tp.drag.kind == dkPan:
      remember = true
      tp.gesture = gsNone
  let down = igIsMouseDown_Nil(tp.drag.button)
  case tp.drag.kind
  of dkNone: discard
  of dkPan:
    if tp.drag.moved:
      after = dragged(tp.drag.start, plot, moved, lim, m)
      igSetMouseCursor(ImGui_MouseCursor_ResizeAll.cint)
    if not down:
      if not tp.drag.moved and tp.drag.button == ImGui_MouseButton_Left.cint and hovered:
        # The click that brings the window forward selects nothing.
        click = if not tp.focus.acts: clNone
                elif io.KeyShift: clShiftClick
                elif io.KeyCtrl: clCtrlClick
                else: clClick
      tp.drag = Drag()
  of dkPick:
    if not down:
      if tp.stripUi.picking and not held and tp.drag.source == p.sourceGen:
        click = clPick
      tp.drag = Drag()
  of dkBox:
    let a = clampTo(tp.drag.press, plot)
    let b = clampTo(mouse, plot)
    if tp.drag.moved and down:
      let dl = igGetWindowDrawList()
      let (lo, hi) = (ImVec2_c(x: min(a.x, b.x), y: min(a.y, b.y)),
        ImVec2_c(x: max(a.x, b.x), y: max(a.y, b.y)))
      ImDrawList_AddRectFilled(dl, lo, hi, u32(withAlpha(t.roles[rlAccent], 40)), 0, 0)
      ImDrawList_AddRect(dl, lo, hi, u32(t.roles[rlAccent]), 0, 1.5, 0)
    if not down:
      if tp.drag.moved:
        var axes: set[Axis]
        if abs(a.x - b.x) >= boxMinPixels: axes.incl m.axisAlong(saX)
        if abs(a.y - b.y) >= boxMinPixels: axes.incl m.axisAlong(saY)
        if axes.card > 0:
          after = view.boxed(view.dataAt(plot, a, m), view.dataAt(plot, b, m), axes, lim)
          remember = true
          tp.gesture = gsNone
      elif hovered:
        menu = true # a right click: the context menu
      tp.drag = Drag()

proc handleKeys(tp: var TracePanelUi; after: var Viewport; view: Viewport; plot: Rect;
    m: Turn; lim: ViewLimits; hovered: bool; p: Panel; selected: bool; record: GatherPlace;
    sweep: bool; remember: var bool; res: var PanelOutput) =
  ## The plot's keys, while its window has the focus (docs/plot-window.md),
  ## in the screen's directions on a plot turned `m`.
  let io = igGetIO_Nil()
  if io.WantTextInput: return # typing into a box
  # A menu click can leave the focus on another window. A key while the
  # pointer is over the plot still acts on the plot.
  let route = if hovered and not igIsWindowFocused(ImGui_FocusedFlags_RootAndChildWindows.cint):
      ImGui_InputFlags_RouteGlobal.cint or ImGui_InputFlags_RouteOverFocused.cint
    else: 0
  template held(chord: cint): bool =
    igShortcut_Nil(chord, ImGui_InputFlags_Repeat.cint or route)
  template once(chord: cint): bool = igShortcut_Nil(chord, route)
  const
    ctrl = ImGui_Mod_Ctrl.cint
    shift = ImGui_Mod_Shift.cint
    alt = ImGui_Mod_Alt.cint
  let zoomIn = held(ImGui_Key_Equal.cint) or held(shift or ImGui_Key_Equal.cint) or
    held(ImGui_Key_KeypadAdd.cint)
  let zoomOut = held(ImGui_Key_Minus.cint) or held(ImGui_Key_KeypadSubtract.cint)
  let upIn = held(ctrl or ImGui_Key_UpArrow.cint)
  let upOut = held(ctrl or ImGui_Key_DownArrow.cint)
  let acrossIn = held(ctrl or ImGui_Key_RightArrow.cint)
  let acrossOut = held(ctrl or ImGui_Key_LeftArrow.cint)
  let at = if hovered: view.dataAt(plot, vec2(io.MousePos.x, io.MousePos.y), m)
           else: after.centre
  let (upDown, sideways) = (m.axesAlong({saY}), m.axesAlong({saX}))
  var zooms: seq[(float64, set[Axis])]
  if zoomIn: zooms.add (KeyStep, BothAxes)
  if zoomOut: zooms.add (1 / KeyStep, BothAxes)
  if upIn: zooms.add (KeyStep, upDown)
  if upOut: zooms.add (1 / KeyStep, upDown)
  if acrossIn: zooms.add (KeyStep, sideways)
  if acrossOut: zooms.add (1 / KeyStep, sideways)
  for (factor, axes) in zooms:
    after = after.zoomed(factor, at, axes, lim)
  if zooms.len > 0 and tp.burst(gsKeyZoom): remember = true
  var fx, fy = 0.0
  for (key, dx, dy) in [(ImGui_Key_LeftArrow, -1.0, 0.0), (ImGui_Key_RightArrow, 1.0, 0.0),
      (ImGui_Key_UpArrow, 0.0, -1.0), (ImGui_Key_DownArrow, 0.0, 1.0)]:
    if held(key.cint):
      fx += dx * PanStep
      fy += dy * PanStep
    if held(shift or key.cint):
      fx += dx
      fy += dy
  if fx != 0 or fy != 0:
    # the way the keys point, on the screen
    let (alongTraces, alongTime) = m.dataDelta(fx, fy)
    after = after.stepped(alongTraces, alongTime, lim)
    if tp.burst(gsKeyPan): remember = true
  if once(ctrl or ImGui_Key_0.cint) or once(ctrl or ImGui_Key_Keypad0.cint):
    after = fitted(lim, after.columns, after.rows)
    remember = true
    tp.gesture = gsNone
  if plotPressed("plot.back", hovered):
    res.commands.add Command(kind: ckBack, panel: p.id)
  # Alt + the arrows along the traces: the next or previous trace selected
  # (Left / Right, or Up / Down when time is across).
  for (key, dx, dy) in [(ImGui_Key_LeftArrow, -1.0, 0.0), (ImGui_Key_RightArrow, 1.0, 0.0),
      (ImGui_Key_UpArrow, 0.0, -1.0), (ImGui_Key_DownArrow, 0.0, 1.0)]:
    let (alongTraces, _) = m.dataDelta(dx, dy)
    if alongTraces != 0 and held(alt or key.cint):
      res.commands.add Command(kind: ckStepTrace, spectrumOf: p.id,
        stepBy: (if alongTraces > 0: 1 else: -1))
  # Records: Page Down / Up, Home / End, Ctrl+G.
  let (current, count) = if p.caps.stepsRecords: (record.current, record.count) else: (0, 0)
  var to = current
  if held(ImGui_Key_PageDown.cint): to = current + 1
  if held(ImGui_Key_PageUp.cint): to = current - 1
  if once(ImGui_Key_Home.cint): to = 0
  if once(ImGui_Key_End.cint): to = count - 1
  if count > 0 and clamp(to, 0, count - 1) != current:
    res.commands.add Command(kind: ckGather, panel: p.id, gather: clamp(to, 0, count - 1))
  elif sweep and to != current and (to > count - 1 or to < 0):
    res.stepFile = if to > current: 1 else: -1 # the last record's Page Down: the next sweep
  if p.caps.stepsRecords and plotPressed("plot.goto", hovered): tp.stripUi.askGoTo()
  gainKeys(p, hovered, res.commands)
  if p.caps.filters: filterKeys(p, hovered, res.commands)
  if once(ImGui_Key_Escape.cint): # innermost first: a drag, a thumb, the selection
    if tp.drag.kind != dkNone:
      if tp.drag.kind == dkPan and tp.drag.moved: after = tp.drag.start
      tp.drag = Drag()
    elif not tp.bars.cancel(after):
      if tp.stripUi.picking or tp.stripUi.refused: tp.stripUi.leavePicking()
      elif selected: res.commands.add Command(kind: ckClearSelection)

proc borrowedRows(st: AppState; k: int): lent seq[PickMark] =
  ## The shown record or gather's marks, one lookup for the frame; empty when the overlay is off.
  if st.panels[k].layers[0].display.firstBreaks: result = st.shownPickRows(k)
  else: result = emptyMarkRows()

proc refreshFlags(tp: var TracePanelUi; st: AppState; p: Panel; source: int): bool =
  template q: untyped = st.recordQc
  let layer = p.layers[0].source
  let enabled = st.settings.map.filters * TraceFilters
  let record = p.role == prSeismic and source >= 0 and layer.kind == lsRecord
  if record:
    let session = st.sessions[source]
    template history: untyped = tp.flagHistory.mgetOrPut(int(layer.file), FlagHistory())
    if (q.key.file, q.key.gather) == (layer.file, layer.gather):
      let key = (q.revision, p.sourceGen, p.shownGen, enabled)
      if key != tp.flagKey:
        let traces = session.gathers[layer.gather].traces
        let first = session.base + traces.a
        history.remember(layer.gather, enabled, q.hits)
        # The shared filter report excludes checks that do not apply to a signature.
        tp.flags = if session.isSignature: initFlagRow(first, traces.len, enabled, st.filterHits)
                   else: initFlagRow(first, traces.len, enabled, q.hits)
        tp.flagKey = key
      discard tp.flags.advance(q.hits, p.shown, session.base)
    else:
      tp.flagKey = default(typeof(tp.flagKey))
      tp.flags = FlagRow()
    result = history.hasFindings(enabled)
  else:
    tp.flagKey = default(typeof(tp.flagKey))
    tp.flags = FlagRow()
    result = false

proc drawFlags(tp: TracePanelUi; flags: openArray[FlagMark]; base: int; view: Viewport;
    m: Turn; pos, size: ImVec2_c; edge, band, uiScale: float32; t: Theme; marks: var Marks;
    cmds: var seq[Command]) =
  let ta = m.along[axTraces]
  let start = pos.along(ta)
  let extent = size.along(ta)
  let pixel = extent / float32(max(1, view.columns))
  let lo = vec(ta, start, edge - band)
  let hi = vec(ta, start + extent, edge)
  let spacing = float32(view.pixelsPerTrace)
  let half = min(9 * uiScale, max(1'f32, spacing) * pixel) / 2
  let reach = half + 4 * uiScale
  igSetCursorScreenPos(vec(ta, start - reach, edge - band))
  let clicked = igInvisibleButton("##recordflags", vec(ta, extent + 2 * reach, band), 0)
  marks.markRect("plot.flags", lo, hi)
  let reversed = m.reversed[axTraces]
  let background = t.roles[rlWindow]
  var colours: array[FlagFamily, ImU32]
  var used: set[FlagFamily]
  let dl = igGetWindowDrawList()
  ImDrawList_PushClipRect(dl, lo, hi, true)
  for flag in flags:
    let family = FilterMarks[flag.flag].family
    if family notin used:
      colours[family] = u32(filterInk(t, flag.flag, background))
      used.incl family
    let d = flag.centre * pixel
    let c = start + (if reversed: extent - d else: d)
    let a = vec(ta, c - half, edge - band)
    if spacing < 3:
      ImDrawList_AddRectFilled(dl, a, vec(ta, c + half, edge), colours[family], 0, 0)
    else:
      let b = vec(ta, c + half, edge - band)
      let tip = vec(ta, c, edge)
      # Convex fills use clockwise points in either orientation.
      if ta == saX: ImDrawList_AddTriangleFilled(dl, a, b, tip, colours[family])
      else: ImDrawList_AddTriangleFilled(dl, b, a, tip, colours[family])
  ImDrawList_PopClipRect(dl)
  if igIsItemHovered(0):
    let mouse = igGetIO_Nil().MousePos.along(ta) - start
    let d = if reversed: extent - mouse else: mouse
    let hit = nearestMark(flags, d / pixel, reach / pixel)
    if hit >= 0:
      let flag = flags[hit]
      if clicked and tp.focus.acts:
        cmds.add Command(kind: ckSelect, traces: @[flag.trace], mode: smReplace)
      if igBeginItemTooltip():
        var words = "trace " & $(flag.trace - base + 1) & ": "
        var reasons: seq[string]
        for f in FilterOrder:
          if f in flag.reasons: reasons.add $f
        words.add reasons.join("; ")
        igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
        igTextUnformatted(words.cstring, nil)
        marks.mark("plot.flags tip " & words)
        igPopTextWrapPos()
        igEndTooltip()

proc drawPlot(tp: var TracePanelUi; st: AppState; k: int; t: Theme; fonts: Fonts;
    marks: var Marks; res: var PanelOutput; ask: ViewAsk; ppi: float64;
    breaks: FirstBreaks; rows: seq[PickMark]; basis: uint64) =
  ## The display header and the plot of `panels[k]`, and the mouse and keys
  ## over it, turned as its display says.
  # Aliases, not copies: a `let` would copy the panel's tiles every frame.
  template p: untyped = st.panels[k]
  template layer: untyped = st.panels[k].layers[0]
  template tiles: untyped = st.tiles(k)
  let fields = p.shownFields
  let ink = plotInk(t, layer.display)
  let turn = layer.display.turn # the one mapping between the data and the screen
  let source = st.findSession(layer.source.file)
  let base = if source >= 0: st.sessions[source].base else: -1
  let lineH = igGetTextLineHeight()
  let hasFlags = tp.refreshFlags(st, p, source)
  let uiScale = igGetStyle().FontScaleDpi
  let band = if hasFlags: round(9 * uiScale) else: 0'f32
  let flagGap = if hasFlags: round(uiScale) else: 0'f32
  tp.editMarks.setLen 0
  let headerTop = igGetCursorScreenPos()
  tp.auxMarks.refreshAuxPlotMarks(st, (if p.role == prSeismic: source else: -1),
      layer.source.gather)
  let edited = st.gatherEdited(k) or st.compareOnGather(k) or tp.auxMarks.hasAuxPlotMarks(tiles)
  var bands = HeaderBands(axis: turn.along[axTime])
  var headerExtent = 0'f32 # what the header takes of the plot's length along time
  if bands.axis == saY:
    for i in 0 ..< fields.len + ord(edited):
      bands.start.add headerTop.y + float32(i) * lineH
      bands.size.add lineH
    igDummy(ImVec2_c(x: 1, y: float32(fields.len + ord(edited)) * lineH + 2))
    headerExtent = float32(fields.len + ord(edited)) * lineH
  else:
    let charW = igCalcTextSize("0", nil, false, -1).x
    let gap = round(igGetFontSize() * 0.8)
    # Each column as wide as its field's longest value over the gather (the
    # reader's count; a tile's own, if longer: keys a join changed), so the
    # columns, and the plot's start, stay put as the view pans.
    let chars = tp.bandChars(tiles, fields, p.sourceGen)
    var at = headerTop.x
    for i, f in fields:
      let caption = igCalcTextSize(caption(f).cstring, nil, false, -1).x
      bands.start.add at
      bands.size.add round(max(caption, float32(max(max(chars[i], p.widest[f.field]), 1)) *
          charW)) +
        gap
      at += bands.size[^1]
    if edited:
      bands.start.add at
      bands.size.add round(max(igCalcTextSize("edits", nil, false, -1).x, 2 * charW)) + gap
      at += bands.size[^1]
    igDummy(ImVec2_c(x: 1, y: lineH + 2)) # the columns' names
    igSetCursorScreenPos(ImVec2_c(x: at, y: igGetCursorScreenPos().y))
    headerExtent = at - headerTop.x
  let flagSpace = band + 2 * flagGap
  let plotAt = igGetCursorScreenPos()
  igSetCursorScreenPos(vec(bands.axis, plotAt.along(bands.axis) + flagSpace,
    plotAt.along(other(bands.axis))))
  headerExtent += flagSpace
  # This frame's view: what `core` set itself (back, a new gather), else
  # what a control or a test asked for, else last frame's.
  var remember = false
  if tp.jumps != p.jumps: # a drag or a held scroll bar does not undo it
    tp.cur = p.view
    tp.jumps = p.jumps
    tp.drag = Drag()
    tp.bars = ScrollBars()
  var next = tp.cur
  # A view from core can already have its sizes swapped after a turn.
  let lim = p.viewLimits(next.columns)
  if tp.want:
    next.traces = tp.wanted.traces
    next.timeMs = tp.wanted.timeMs
    tp.want = false
    remember = true
  let units = st.settings.scale
  case ask.kind
  of vaNone: discard
  of vaFit: next = fitted(lim, next.columns, next.rows)
  of vaZoomIn: next = next.zoomed(KeyStep, next.centre, BothAxes, lim)
  of vaZoomOut: next = next.zoomed(1 / KeyStep, next.centre, BothAxes, lim)
  of vaTraceScale: next = withTraceScale(next, ask.value, ppi, units, lim)
  of vaTimeScale: next = withTimeScale(next, ask.value, ppi, units, lim)
  case ask.kind
  of vaNone: discard
  of vaZoomIn, vaZoomOut: (if tp.burst(gsKeyZoom): remember = true)
  else:
    remember = true
    tp.gesture = gsNone
  next = kept(next, lim)
  ImPlot_PushStyleColor_Vec4(ImPlot_Col_PlotBg.cint, vec4(ink.background))
  # ImPlot only draws: the mouse and keys are handled below.
  const flags = ImPlot_Flags_NoTitle.cint or ImPlot_Flags_NoLegend.cint or
    ImPlot_Flags_NoMenus.cint or ImPlot_Flags_NoMouseText.cint or ImPlot_Flags_NoInputs.cint
  var menu = false
  let held = plotMenuOpen() # the plot's menu, opened by a right click
                            # Room for the scroll bars is always kept, so the plot does not move or
                            # change size when one appears.
  let avail = igGetContentRegionAvail()
  let room = barRoom()
  if ImPlot_BeginPlot("##traces", ImVec2_c(x: max(1, avail.x - room.x),
      y: max(1, avail.y - room.y)), flags):
    # ImPlot's x axis is the screen's width, its y axis the height (its
    # values growing upwards): each shows the data axis the turn puts there.
    var inverted: array[ScreenAxis, bool]
    for (implot, s) in [(ImAxis_X1.cint, saX), (ImAxis_Y1.cint, saY)]:
      let a = turn.axisAlong(s)
      inverted[s] = (s == saY) != turn.reversed[a]
      # Tick values only, for time: the unit is in the ms/in box and the
      # status bar; nothing drawn over the data. The traces: none.
      let flags = ImPlot_AxisFlags_NoMenus.cint or
        (if a == axTraces: ImPlot_AxisFlags_NoDecorations.cint
          else: ImPlot_AxisFlags_NoGridLines.cint or ImPlot_AxisFlags_NoTickMarks.cint) or
        (if inverted[s]: ImPlot_AxisFlags_Invert.cint else: 0)
      ImPlot_SetupAxis(implot, nil, flags)
    # Every label as wide as the longest the record can have, so the axis,
    # and the plot's left edge, stay put as the labels change length. The
    # first and last time in view are always labelled: a round tick near one
    # gives way to it (`timeEnds`).
    let timeAxis = if turn.along[axTime] == saY: ImAxis_Y1.cint else: ImAxis_X1.cint
    let chars = timeLabelChars(p.layout)
    let across = turn.along[axTime] == saX
    let ppm = (if across: max(1, avail.x - room.x) else: max(1, avail.y - room.y)) /
      max(1e-9, next.timeMs.hi - next.timeMs.lo)
    let gap = if across: float32(chars + 1) * igCalcTextSize("0", nil, false, -1).x
      else: 1.5 * lineH
    let ends = timeEnds(next.timeMs, lim[axTime].bounds, p.layout.dtMs, chars, ppm, gap)
    axisEnds = ends
    axisChars = chars
    ImPlot_SetupAxisFormat_PlotFormatter(timeAxis, axisLabel, nil)
    var endTimes = [ends.last, ends.first]
    var endTexts = [ends.lastText.cstring, ends.firstText.cstring]
    ImPlot_SetupAxisTicks_doublePtr(timeAxis, addr endTimes[0], (if ends.showFirst: 2 else: 1).cint,
      cast[ptr UncheckedArray[cstring]](addr endTexts[0]), true)
    let (xs, ys) = (next.span(turn.axisAlong(saX)), next.span(turn.axisAlong(saY)))
    ImPlot_SetupAxesLimits(xs.lo, xs.hi, ys.lo, ys.hi, ImPlot_Cond_Always.cint)
    ImPlot_SetupFinish()
    let lim2 = ImPlot_GetPlotLimits(ImAxis_X1.cint, ImAxis_Y1.cint)
    let pos = ImPlot_GetPlotPos()
    let size = ImPlot_GetPlotSize()
    let fb = igGetIO_Nil().DisplayFramebufferScale
    let view = next.sized(turn, int(round(size.x * fb.x)), int(round(size.y * fb.y)))
    marks.markRect("plot.data", pos, ImVec2_c(x: pos.x + size.x, y: pos.y + size.y))
    block endLabels:
      # where the time axis writes its first and last time
      let tw = igCalcTextSize(ends.lastText.cstring, nil, false, -1)
      for (name, t, shown) in [("plot.time end", ends.last, true),
          ("plot.time start", ends.first, ends.showFirst)]:
        if not shown: continue
        let at = if across: ImPlot_PlotToPixels_double(t, ys.lo, ImAxis_X1.cint, ImAxis_Y1.cint)
          else: ImPlot_PlotToPixels_double(xs.lo, t, ImAxis_X1.cint, ImAxis_Y1.cint)
        if across:
          marks.markRect(name, ImVec2_c(x: at.x - tw.x / 2, y: pos.y + size.y),
            ImVec2_c(x: at.x + tw.x / 2, y: pos.y + size.y + tw.y))
        else:
          marks.markRect(name, ImVec2_c(x: pos.x - tw.x, y: at.y - tw.y / 2),
            ImVec2_c(x: pos.x, y: at.y + tw.y / 2))
    # sets `markerStep` too
    let picked = tp.selectedPositions(tiles, base, st.selection)
    if tp.gpuError.len == 0 and tp.started:
      let faces = buttonFaces(p.componentCodes, p.componentSensors, p.componentCounts)
      let slots = componentSlots(faces)
      tp.sync(tiles, base, st.selection, slots, faces.len > 1)
      let d = layer.display
      let scale = displayScale(p.reference, d.appliedGainDb(p.kind))
      var shown = view # what ImPlot shows along each screen axis
      let (sx, sy) = (Span(lo: lim2.X.Min, hi: lim2.X.Max), Span(lo: lim2.Y.Min, hi: lim2.Y.Max))
      (shown.traces, shown.timeMs) = if turn.axisAlong(saX) == axTraces: (sx, sy) else: (sy, sx)
      # one pixel of line at 100 % (no more than a quarter of a trace spacing:
      # `styleFor`), two for a hovered or selected trace (selected ones close
      # together: bounded too)
      let width = max(1.0, round(float64(fb.x)))
      let multi = p.componentCodes.len > 1
      let cols = drawnComponentColours(st.settings.componentColours, ink.background)
      let tex = tp.renderer.render(PlotFrame(view: shown, turn: turn,
        background: ink.background, density: d.drawsDensity, colourMap: d.colourMap,
        wiggles: d.drawsWiggles, scale: scale,
        style: d.styleFor(shown, scale, width, 2 * width, tp.markerStep),
        ink: ink.wiggle,
        tint: DensityTint, marks: tp.marks, componentInk: multi and d.drawsWiggles,
        componentColours: cols,
        bandPx: (if multi and d.drawsDensity and not d.drawsWiggles: densityBandPx(fb.x)
        else: 0),
        bandEdge: (if turn.along[axTime] == saX: 1 else: 0)), tiles, tp.textures)
      tp.drawn = shown
      if tex != 0:
        # ImPlot puts uv0 at (x min, y max); the image's first row is the
        # plot's bottom, its first column the left
        let u0 = if inverted[saX]: 1'f32 else: 0'f32
        let v0 = if inverted[saY]: 0'f32 else: 1'f32
        ImPlot_PlotImage("##traces", ImTextureRef_c(internal_TexID: ImTextureID(tex)),
          ImPlotPoint_c(x: lim2.X.Min, y: lim2.Y.Min),
          ImPlotPoint_c(x: lim2.X.Max, y: lim2.Y.Max),
          ImVec2_c(x: u0, y: v0), ImVec2_c(x: 1 - u0, y: 1 - v0),
          ImVec4_c(x: 1, y: 1, z: 1, w: 1), ImPlot_ItemFlags_NoFit.cint)
    let stride = if p.pending.isEmpty: 1 else: p.pending.stride
    tp.drawHeader(tiles, fields, stride, view, p.layout, turn, bands, headerTop, pos, size, t,
      marks)
    drawTraceMarkers(picked, false, view, p.layout,
      turn, pos, size, flagSpace, t, marks)
    drawTraceMarkers(tp.lastPositions(tiles, st, k), true, view, p.layout, turn, pos, size,
      flagSpace, t, marks)
    # What stands over the traces by the panel's order is not drawn while a sort is on its
    # way: the order comes before its first tile, and until then the picture is the old one's.
    let sorting = st.sorting(k)
    block noiseArea:
      let q = st.recordQc
      if not sorting and q.noise.ready and st.settings.map.filters * NoiseFilters != {} and
          layer.source.kind == lsRecord and q.key.file == layer.source.file and
          q.key.gather == layer.source.gather:
        drawAreaBands(areaBands(q.noise, p.shown, p.layout, view, turn,
          Rect(pos: vec2(pos.x, pos.y), size: vec2(size.x, size.y))), ink, marks)
    block firstBreaks:
      let bi = st.breaksIndex(k)
      # Both the result lookup and borrowed marks require a shown session.
      # A hand pick is drawn with no result too (none asked for yet, `bi` < 0, or not done).
      if not sorting and layer.display.firstBreaks and (bi >= 0 or rows.len > 0) and source >= 0:
        let session {.cursor.} = st.sessions[source]
        if session.findsFirstBreaks:
          let g = breakGeometry(breaks, p.shown, p.layout, view, turn,
            Rect(pos: vec2(pos.x, pos.y), size: vec2(size.x, size.y)), layer.display.breakSize,
            max(1'f32, igGetFontSize() / 15), layer.display.breakShowWeak, st.editsOf(k),
            st.cachedEffective(k).killed, rows, session.file.index.keys, basis)
          drawBreakMarks(g, ink, layer.display, marks)
    if edited:
      let path = if source >= 0: st.sessions[source].path else: ""
      drawEditRow(tp, st.editsOf(k), tiles, view, p.layout, turn, bands, pos, size, t, marks,
        path, st.compareA.path, st.compareB.path, st.compareA.trace, st.compareB.trace,
        st.compareA.filled, st.compareB.filled, st.cachedEffective(k), utcWords)
    ImPlot_EndPlot()
    marks.markRect("plot.explain", pos, ImVec2_c(x: pos.x + size.x, y: pos.y + size.y))
    explainShow("plot.explain", marks, st.explainSeismic(k))
    # the bar along the width goes under the values of the axis there, if any
    let barsUnder = if turn.axisAlong(saX) == axTime:
                  igGetItemRectMax().y - ImPlot_GetStyle().PlotPadding.y
                else: pos.y + size.y
    if sorting: # the old order stays drawn until the new one comes
      let dl = igGetWindowDrawList()
      let text = if layer.order.len == 0: "Back to the file's order..."
                 else: "Sorting by " & describe(layer.order) & "..."
      let ts = igCalcTextSize(text.cstring, nil, false, -1)
      let pad = igGetStyle().FramePadding
      let at = ImVec2_c(x: pos.x + 6, y: pos.y + 6)
      ImDrawList_AddRectFilled(dl, at, ImVec2_c(x: at.x + ts.x + 2 * pad.x,
        y: at.y + ts.y + 2 * pad.y), u32(t.roles[rlPopup]), igGetStyle().FrameRounding, 0)
      ImDrawList_AddText_Vec2(dl, ImVec2_c(x: at.x + pad.x, y: at.y + pad.y),
        u32(t.roles[rlText]), text.cstring, nil)
      marks.markRect("plot.sorting", at, ImVec2_c(x: at.x + ts.x + 2 * pad.x,
        y: at.y + ts.y + 2 * pad.y))
    # The display header's own menu: a right click on its bands of values or
    # on their names (nothing else happens there): from the header's top-left
    # to the plot's start along time and its end along the traces.
    let ta = turn.along[axTraces]
    let edge = pos.along(other(ta)) - flagGap
    let corner = vec(ta, pos.along(ta) + size.along(ta), edge - band - flagGap)
    let headerSize = ImVec2_c(x: corner.x - headerTop.x, y: corner.y - headerTop.y)
    if headerSize.x >= 1 and headerSize.y >= 1:
      igSetCursorScreenPos(headerTop)
      if igInvisibleButton("##headerinput", headerSize,
          ImGui_ButtonFlags_MouseButtonRight.cint):
        let mouse = igGetIO_Nil().MousePos
        if tp.editMarks.len > 0 and base >= 0:
          let along = mouse.along(tp.editAxis)
          let cross = mouse.along(if tp.editAxis == saX: saY else: saX)
          let hit = marksAt(tp.editMarks, along, cross, tp.editBand0, tp.editBand1)
          if hit.traces.len > 0: tp.menus.openMarkMenu(st, k, base, hit, mouse)
        if not tp.menus.markAsked: openHeaderMenu()
      marks.mark("plot.header")
    if hasFlags and not sorting:
      let row {.cursor.} = tp.flags.project(view.traces, view.columns)
      tp.drawFlags(row, base, view, turn, pos, size, edge, band, uiScale, t, marks, res.commands)
    # The mouse and keys, over the plot's data area.
    let plot = Rect(pos: vec2(pos.x, pos.y), size: vec2(size.x, size.y))
    igSetCursorScreenPos(pos)
    discard igInvisibleButton("##plotinput", size, ImGui_ButtonFlags_MouseButtonLeft.cint or
      ImGui_ButtonFlags_MouseButtonRight.cint or ImGui_ButtonFlags_MouseButtonMiddle.cint)
    let hovered = igIsItemHovered(0)
    # A new plot size keeps the scale from the top left (the whole data where
    # the plot becomes larger than it), within the limits on the new size; a
    # turn keeps the traces and times shown or refits a fitted view. The
    # display header can change the plot's length along time with the
    # selected time span left in view; another text size is a new plot size,
    # whatever it does to the header.
    let limNow = p.viewLimits(view.columns)
    var after = if next.columns == 0 or turn.orientation != tp.turned:
        relimited(view, lim, limNow)
      elif headerExtent != tp.headerExtent and lineH == tp.textLine: keptFrom(view, limNow)
      elif view.columns != next.columns or view.rows != next.rows:
        next.resized(view.columns, view.rows, limNow)
      else: view
    tp.turned = turn.orientation
    tp.headerExtent = headerExtent
    tp.textLine = lineH
    var click = clNone
    tp.handleMouse(after, view, plot, turn, limNow, hovered, held, t, remember, menu, click,
      p, sorting)
    if tp.stripUi.picking and hovered and tp.drag.kind notin {dkPan, dkBox}:
      igSetMouseCursor(ImGuiMouseCursor_None.cint)
      let mouse = igGetIO_Nil().MousePos
      let dl = igGetForegroundDrawList_ViewportPtr(igGetWindowViewport())
      let r = 7 * uiScale
      for axis in [saX, saY]:
        let a = vec(axis, mouse.along(axis) - r, mouse.along(other(axis)))
        let b = vec(axis, mouse.along(axis) + r, mouse.along(other(axis)))
        ImDrawList_AddLine(dl, a, b, u32(t.roles[rlPopup]), 3 * uiScale)
        ImDrawList_AddLine(dl, a, b, u32(t.roles[rlText]), uiScale)
    case tp.bars.drawScrollBars(after, view, pos, size, barsUnder, limNow, turn, t, marks)
    of beNone, beDrag: discard
    of beGrab:
      remember = true
      tp.gesture = gsNone
    of bePage: (if tp.burst(gsPage): remember = true)
    of beWheel: (if tp.burst(gsBarWheel): remember = true)
    tp.handleKeys(after, view, plot, turn, limNow, hovered, p,
      st.selection.anySelected or st.lastTracesKept > 0, recordOf(st, p),
      shownSignature(st, p) and p.caps.stepsRecords,
      remember, res)
    if p.caps.breaks and not igGetIO_Nil().WantTextInput and plotPressed("plot.handPick", hovered):
      if tp.stripUi.picking or st.handPickWhy(k).len == 0:
        tp.stripUi.togglePicking(p, res.commands)
        # The key works over a window without the focus. Its next click is then a pick, not
        # the click that brings the window forward.
        if tp.stripUi.picking: igSetWindowFocus_Nil()
      else: tp.stripUi.toggleRefused()
    if p.caps.filters and st.chosenReference.len > 0 and not igGetIO_Nil().WantTextInput and
        plotPressed("plot.correlate", hovered):
      res.commands.add Command(kind: ckCorrelate, panel: p.id, correlate: not st.correlateOn)
    tp.cursorText = ""
    tp.cursorHeader.setLen 0
    # While the plot's menu is open, what was under the pointer at the right
    # click is held: its trace stays the hover, the read-outs (the status
    # bar, the cursor's time line and header values) say what they said
    # then, wherever the pointer goes over the menu.
    if hovered or held:
      let mouse = if held: tp.menus.heldMouse else: igGetIO_Nil().MousePos
      res.pick = if held: tp.menus.heldPick
                 else: pick(tiles, p.layout, view, plot, vec2(mouse.x, mouse.y), turn)
      # A held pick carries the last readout. Rebuild its first-break words.
      res.pick.breaks.setLen(0)
      res.pick.handBreak.setLen(0)
      res.pick.handRefusal.setLen(0)
      if layer.display.firstBreaks and res.pick.found and res.pick.trace >= 0:
        let trace = res.pick.trace
        if st.breaksIndex(k) >= 0:
          res.pick.breaks = breaks.readoutText(trace, st.editsOf(k),
            st.cachedEffective(k).killed.binarySearch(trace) >= 0)
        if layer.display.breakShowPicks:
          # A hand pick is read out whatever the program's picks are doing; an agent's mark
          # is a judgement of them and waits for them.
          var i = rows.firstMark(trace)
          while i < rows.len and rows[i].trace == trace:
            let mark {.cursor.} = rows[i]
            if mark.source == psUser and mark.pickMs.isSome:
              let dead = st.cachedEffective(k).killed.binarySearch(trace) >= 0 or
                st.editsOf(k).has(teKilled, trace)
              if not dead:
                res.pick.handBreak = "by hand " & formatFloat(mark.pickMs.get +
                  displayShiftMs(st.editsOf(k), trace, p.layout.dtMs), ffDecimal, 1) & " ms"
            elif breaks.state == bkDone:
              let stale = mark.staleOf(basis, breaks.pickOf(trace))
              res.pick.breaks.addSep("; ")
              res.pick.breaks.add mark.markWords(stale, gathered = breaks.receiverGather)
            inc i
        if res.pick.handBreak.len > 0:
          res.pick.breaks = res.pick.handBreak &
            (if res.pick.breaks.len > 0: "; " & res.pick.breaks else: "")
      if st.settings.cursorLine and res.pick.inside:
        tp.drawCursorLine(mouse, pos, size, turn, res.pick.at.tMs, p.layout.dtMs, ink, t, marks)
        if res.pick.found and res.pick.position >= 0:
          tp.drawCursorHeader(tiles, fields, res.pick.position, view, turn, bands, pos, size,
            ink, t, marks)
    # The trace under the pointer is the hover; a click selects it.
    let under = if res.pick.found and res.pick.trace >= 0 and base >= 0: base + res.pick.trace
                else: -1
    if held: discard # the menu's trace stays the hover until the menu closes
    elif hovered and under != st.selection.hover:
      res.commands.add Command(kind: ckHover, trace: under)
      tp.hovering = under >= 0
    elif not hovered and tp.hovering:
      res.commands.add Command(kind: ckHover, trace: -1)
      tp.hovering = false
    # A release off the plot has no trace. Selection and hand picking use the same
    # drawn row as the status bar, even when several traces share a pixel.
    if under >= 0:
      case click
      of clNone: discard
      of clClick: res.commands.add Command(kind: ckSelect, traces: @[under], mode: smReplace)
      of clCtrlClick: res.commands.add Command(kind: ckSelect, traces: @[under], mode: smToggle)
      of clShiftClick:
        res.commands.add Command(kind: ckSelect, mode: smRange,
          traces: p.rangeOf(base, st.selection.anchor, under, st.sorting(k)))
      of clPick:
        let killed = st.cachedEffective(k).killed.binarySearch(res.pick.trace) >= 0
        let time = res.pick.fileTime(st.editsOf(k), p.layout.dtMs, killed)
        res.commands.add Command(kind: ckHandPick, pickPanel: p.id,
          handPicks: @[HandPick(trace: under, fileMs: some(time))])
    editKeys(st, k, if hovered: under else: -1, res)
    if tp.stripUi.picking and hovered and under >= 0 and not igGetIO_Nil().WantTextInput and
        plotPressed("plot.removeHandPick", true):
      let cmd = st.removeHandPicks(k, under)
      if cmd.handPicks.len > 0: res.commands.add cmd
    if menu:
      tp.menus.openOn(st, k, under, res.pick, res.commands)
    if tp.stripUi.picking: # after the menu took the readout it holds
      res.pick.breaks.addSep("  ")
      res.pick.breaks.add "Pick: click, Delete, Esc"
    elif tp.stripUi.refused:
      res.pick.handRefusal = st.handPickWhy(k)
      res.pick.breaks.addSep("  ")
      res.pick.breaks.add res.pick.handRefusal
    tp.cur = after
    if after != p.view:
      res.commands.add Command(kind: ckView, panel: p.id, view: after, remember: remember)
  ImPlot_PopStyleColor(1)
  tp.menus.drawPopups(st, k, t, menu, marks, res, tp.stripUi)
  tp.stripUi.drawSortPopup(p, st, marks, res.commands)
  tp.stripUi.drawGoTo(st, p, marks, res)

proc drawWaiting(w: Waiting; panel: PanelId; t: Theme; marks: var Marks;
    res: var PanelOutput; centred: bool) =
  ## What the panel waits for that its drive does not answer, with Cancel
  ## and Retry: in the middle of an empty plot (`centred`), else as a line
  ## above the plot, which keeps what it showed: the buttons first, so a
  ## narrow window wraps the words, never the buttons.
  let text = IconWarning & "  " & w.words
  let colour = if w.kind == wkUnreadable and w.cause == ucFailed: t.roles[rlError]
               else: t.roles[rlWarning]
  template words() =
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(colour))
    igTextWrapped("%s", text.cstring)
    igPopStyleColor(1)
    marks.mark("plot.wait")
  template buttons() =
    if w.kind in {wkOpening, wkReading}:
      if igSmallButton("Cancel##wait"):
        res.commands.add(if w.kind == wkOpening: Command(kind: ckCancelJob, job: w.job)
                         else: Command(kind: ckStopReading, panel: panel))
      marks.mark("plot.wait.cancel")
      tip(if w.kind == wkOpening: "Stop opening the file: the plot stays as it was"
          else: "Stop waiting for this read: the plot keeps what it shows")
      igSameLine(0, -1)
    if igSmallButton((IconRefresh & " Retry##wait").cstring):
      res.commands.add Command(kind: ckRetry, panel: panel)
    marks.mark("plot.wait.retry")
    tip("Try the drive again")
  if centred:
    let avail = igGetContentRegionAvail()
    let at = igGetCursorPos()
    let width = min(avail.x, igCalcTextSize(text.cstring, nil, false, -1).x)
    igSetCursorPos(ImVec2_c(x: at.x + max(0, (avail.x - width) / 2), y: at.y + avail.y / 2 - 20))
    igPushTextWrapPos(igGetCursorPosX() + width)
    words()
    igPopTextWrapPos()
    igSetCursorPosX(at.x + max(0, avail.x / 2 - 4 * igGetFontSize()))
    buttons()
  else:
    buttons()
    igSameLine(0, -1)
    words()

proc drawTracePanel*(tp: var TracePanelUi; id: string; st: AppState; panel: PanelId;
    t: Theme; fonts: Fonts; marks: var Marks; dockspace: ImGuiID = 0): PanelOutput =
  ## The plot window of `panel`, titled for what it shows ("Seismic", "Aux":
  ## `windowTitle`) with the ImGui ID `id` (`"###" & id`), so that a new
  ## title keeps the window's place in the layout; marked as its title in
  ## lower case ("seismic"). Its controls, then the start screen, a note, or
  ## the plot. Returns the commands and actions it asks for, and what lies
  ## under the mouse. A desktop close brings Seismic to the front of `dockspace`
  ## only when no dialog, menu or list is open.
  tp.stripUi.resetGoToShown()
  result.pick = noPick()
  let name = st.windowTitle(panel)
  let pk = st.findPanel(panel)
  let shown = st.shownFile(pk)
  # Edits brought back on the file's size, ends and time are marked until
  # the hash of every byte confirms they are this file's.
  let checking = shown >= 0 and st.editsChecking(st.sessions[shown].path)
  let opened = if shown >= 0: st.sessions[shown].facts.opened.choice else: OpenChoice()
  let aux = pk >= 0 and st.panels[pk].role == prAux
  var hidden = ""
  if pk >= 0 and st.panels[pk].layers.len > 0 and not aux:
    let faces = buttonFaces(st.panels[pk].componentCodes, st.panels[pk].componentSensors,
      st.panels[pk].componentCounts)
    hidden = hiddenCaption(faces, st.panels[pk].layers[0].filter.components,
      st.panels[pk].layout.traces)
  let note = if pk >= 0 and not aux: templateCaption(st.templateView(pk)) else: ""
  var corr = ""
  if panel == MainPanel and not aux:
    if st.correlating: corr = "  \u00b7  correlating"
    elif shown >= 0 and st.sessions[shown].gathered: corr = "  \u00b7  edits go to its files"
    elif shown >= 0 and st.sessions[shown].derived: corr = "  \u00b7  correlated"
  let title = IconPlot & "  " & name & (if opened.isDefault: "" else: "  \u00b7  " &
    choiceMark(opened)) & (if hidden.len > 0: "  \u00b7  " & hidden else: "") &
    (if note.len > 0: "  \u00b7  " & note else: "") & corr &
    (if checking: "  " & EditsCheckingMark else: "") & "###" & id
  # Arrow keys pan the plot, so they do not move ImGui's keyboard focus here;
  # the wheel zooms, so it does not scroll the window.
  const windowFlags = ImGui_WindowFlags_NoNavInputs.cint or
    ImGui_WindowFlags_NoScrollWithMouse.cint or ImGui_WindowFlags_NoScrollbar.cint
  var plotted = false
  tp.instead = ""
  template say(text: string; colour: Rgba) =
    let words = text
    tp.instead = words
    centredText(words, colour)
  if dockspace != 0:
    let win = igFindWindowByName(title.cstring)
    if win != nil and win.Viewport != nil:
      let vp = addr win.Viewport.internal_ImGuiViewport
      if vp != igGetMainViewport() and vp.PlatformRequestClose and
          not igIsPopupOpen_Str("", ImGui_PopupFlags_AnyPopup.cint):
        # Taking focus or skipping a frame while docking can dismiss an unanswered dialog.
        igSetNextWindowDockID(dockspace, ImGui_Cond_Always.cint)
        igSetNextWindowFocus()
  let begun =
    if aux: beginClosable(awAux, title.cstring, windowFlags)
    else: igBegin(title.cstring, nil, windowFlags)
  if begun:
    tp.focus.watch()
    # The window never scrolls as a whole: the strip wraps and the plot fits.
    igSetScrollX_Float(0)
    igSetScrollY_Float(0)
    marks.markWindow(name.toLowerAscii)
    let k = st.findPanel(panel)
    if k < 0 or st.panels[k].layers.len == 0:
      if aux:
        say("Show a file in the Seismic window: its auxiliary traces appear here.",
          t.roles[rlTextDim])
      else:
        drawStartScreen(t, st.settings.recentFiles, st.settings.recentFolders, marks, result)
    else:
      template p: untyped = st.panels[k]
      let rows {.cursor.} = borrowedRows(st, k)
      let breaks = st.shownBreaks(k)
      let basis = if rows.len == 0: 0'u64 else: basisOf(breaks)
      let mon = monitorOf(igGetWindowViewport())
      let ppi = st.settings.ppiFor(mon.name, mon.displayScale)
      var ask = ViewAsk()
      # The strip wraps onto more lines as the window narrows; where they
      # would leave the plot less than `MinPlotLines`, they scroll in a
      # region of their own instead, so the plot keeps its room.
      let keep = round(igGetFontSize() * MinPlotLines)
      let room = igGetContentRegionAvail().y - keep
      let cramped = tp.stripHeight > room
      if cramped:
        discard igBeginChild_Str("##strip", ImVec2_c(x: 0,
          y: max(igGetFrameHeightWithSpacing(), room)), 0.ImGuiChildFlags, 0.ImGuiWindowFlags)
      let top = igGetCursorPosY()
      let shown {.cursor.} = p.layers[0].display
      if tp.stripUi.picking and
          (not (shown.firstBreaks and shown.breakShowPicks) or st.handPickWhy(k).len > 0):
        tp.stripUi.leavePicking() # a pick made now would not be drawn, or not be kept
      elif tp.stripUi.refused and st.handPickWhy(k).len == 0:
        tp.stripUi.leavePicking() # a pick can be kept again: no reason is left to say
      tp.stripUi.drawControls(st, p, t, marks, result, ask, ppi, mon, tp.cur, breaks, rows, basis)
      tp.stripHeight = igGetCursorPosY() - top
      if cramped:
        igEndChild()
        marks.mark("plot.strip scrolls")
      let source = p.layers[0].source
      let s = if source.kind == lsRecord: st.findSession(source.file) else: -1
      let name = if s >= 0: st.sessions[s].name else: "the file"
      if s >= 0 and not st.sessions[s].facts.opened.choice.isDefault:
        # Not read as the defaults read it: said above the plot, in full on hover.
        let c = st.sessions[s].facts.opened.choice
        igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
        igTextUnformatted(("Opened " & choiceMark(c)).cstring, nil)
        igPopStyleColor(1)
        marks.mark("plot.opened as")
        tip("Opened with options: " & choiceText(c) & ".\nFile > Reopen with options... changes them.")
      if s >= 0 and st.sessions[s].gathered:
        # Made in memory, from many files: its title, and where its edits are made.
        igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
        igTextUnformatted((name & " (its traces come from the listed files: an edit is made " &
          "there)").cstring, nil)
        igPopStyleColor(1)
        marks.mark("plot.gather title")
      let again = if s < 0: st.reopening(panel) else: ("", false)
      let wait = st.waiting(k)
      if tp.gpuError.len > 0:
        say("The plot cannot be drawn: " & tp.gpuError, t.roles[rlError])
      elif wait.kind != wkNone and not p.laidOut:
        drawWaiting(wait, panel, t, marks, result, centred = true)
      elif again.path.len > 0:
        let changed = again.path.extractFilename
        say(if not again.waiting: "Opening " & changed & " again..."
          elif st.brokenOnDisk(again.path): changed & " cannot be opened as it is now (see " &
            "Messages): it is shown again once it has changed and can be."
          else: changed & " is being changed by another program: it is shown again once it " &
            "stops changing.", t.roles[rlTextDim])
      elif not p.laidOut:
        say("Reading " & name & "...", t.roles[rlTextDim])
      elif s >= 0 and st.sessions[s].gathers.len == 0:
        say(name & " has no traces to show (see Messages).", t.roles[rlTextDim])
      elif p.layout.traces == 0 and aux:
        say(st.auxEmptyText(k), t.roles[rlTextDim])
      elif p.layout.traces == 0:
        let f = p.layers[0].filter
        let which = if f.seismic and not f.auxiliary: " (it shows seismic traces only)"
                    elif f.auxiliary and not f.seismic: " (it shows auxiliary traces only)"
                    else: ""
        say("The trace filter hides every trace of this gather" & which & ".",
          t.roles[rlTextDim])
      elif p.layout.samples == 0:
        say("The traces of this gather have no samples (see Messages).",
          t.roles[rlTextDim])
      else:
        if wait.kind != wkNone:
          drawWaiting(wait, panel, t, marks, result, centred = false)
        tp.drawPlot(st, k, t, fonts, marks, result, ask, ppi, breaks, rows, basis)
        plotted = true
  tp.focus.settle()
  igEnd()
  tp.plotted = plotted
  # No plot this frame (a new gather or file is being read, the window is
  # hidden): the trace this plot hovered is not shown, so it is not hovered.
  if not plotted and tp.hovering:
    result.commands.add Command(kind: ckHover, trace: -1)
    tp.hovering = false
